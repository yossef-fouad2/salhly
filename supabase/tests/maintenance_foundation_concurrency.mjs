// Only run through run_local.mjs --concurrency. Reuse its isolated cluster,
// connections, and real lock-wait events; no DSN or existing-database mode.
// Committed synthetic evidence is retained for replay, then the cluster is dropped.
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';

const saveSql = 'select public.save_provider_rate_card($1,$2,$3,$4,$5,$6,$7,$8,$9::jsonb) as value';
const publishSql = 'select public.publish_provider_rate_card($1,$2,$3) as value';
const scopes = [{ scope_code: 'washing_machine_drain_service', min_amount_minor: 10000, max_amount_minor: 30000 }];

async function rpc(client, sql, parameters) {
  const { rows } = await client.query(sql, parameters);
  assert.equal(rows.length, 1);
  return rows[0].value;
}

async function begin(client, user) {
  await client.query('begin');
  if (user) {
    await client.query('select set_config($1,$2,true),set_config($3,$4,true)', [
      'request.jwt.claim.sub', user, 'request.jwt.claims', JSON.stringify({ sub: user, role: 'authenticated' }),
    ]);
    await client.query('set local role authenticated');
  }
}

async function actor(client, user, operation) {
  await begin(client, user);
  try {
    const result = await operation(client);
    await client.query('commit');
    return result;
  } catch (error) {
    await client.query('rollback');
    throw error;
  }
}

export async function runMaintenanceConcurrency({ connect, lockEvents, observer }) {
  const firstClient = await connect('maintenance-race-first');
  const secondClient = await connect('maintenance-race-second');
  assert.notEqual(firstClient.processID, secondClient.processID);
  assert.notEqual(firstClient.processID, observer.processID);
  assert.notEqual(secondClient.processID, observer.processID);
  const provider = randomUUID();
  let schedules = 0;

  const save = (card, operation, revision, fee = 12500) => ({ user: provider,
    run: (client) => rpc(client, saveSql, [card, operation, revision, 'washing_machine', 'Cairo', fee,
      'Synthetic inspection and travel only.', 'Parts excluded.', JSON.stringify(scopes)]),
  });
  const publish = (card, operation, revision) => ({ user: provider,
    run: (client) => rpc(client, publishSql, [card, operation, revision]),
  });
  const read = (card) => rpc(observer, 'select salahly_private.maintenance_rate_snapshot($1) as value', [card]);
  const fixture = async () => {
    const card = randomUUID();
    await actor(observer, provider, save(card, randomUUID(), 0).run);
    return card;
  };

  async function race(label, first, second, { error: expectedError, value: expectedValue } = {}) {
    let onWaiting;
    try {
      await begin(firstClient, first.user);
      const firstValue = await first.run(firstClient);
      await begin(secondClient, second.user);
      const blocked = new Promise((resolve) => {
        onWaiting = (pid) => { if (pid === secondClient.processID) resolve(); };
        lockEvents.on('waiting', onWaiting);
      });
      const secondResult = second.run(secondClient).then((value) => ({ value }), (error) => ({ error }));
      await Promise.race([blocked, secondResult.then((result) => {
        throw new Error(`${label}: no proven overlap: ${result.error?.message ?? 'success'}`);
      })]);
      const { rows: [waiting] } = await observer.query('select pg_blocking_pids($1) as blockers', [secondClient.processID]);
      assert(waiting.blockers.includes(firstClient.processID), `${label}: independent backend really holds the blocking lock`);
      await firstClient.query('commit');
      const result = await secondResult;
      if (expectedError) {
        assert(result.error, `${label}: loser must fail`);
        assert.equal(result.error.code, 'P0001', 'domain error, not deadlock, timeout, or constraint detail');
        assert.equal(result.error.message, expectedError);
        await secondClient.query('rollback');
      } else {
        if (result.error) throw result.error;
        await secondClient.query('commit');
        assert.deepEqual(result.value, expectedValue ?? firstValue, 'same operation returns ORIGINAL committed snapshot');
      }
      schedules += 1;
      console.log(`PASS maintenance concurrency ${label}: backend ${secondClient.processID} blocked by ${firstClient.processID}; ${expectedError ?? 'exact original retry'}`);
      return firstValue;
    } finally {
      if (onWaiting) lockEvents.off('waiting', onWaiting);
      await firstClient.query('rollback');
      await secondClient.query('rollback');
    }
  }

  try {
    const { rows: [{ id: category }] } = await observer.query('select id from public.service_categories where slug = $1 and is_active', ['appliance_repair']);
    await observer.query(`insert into auth.users(id,aud,role,email,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
      values($1,'authenticated','authenticated',$2,'{"provider":"email","providers":["email"]}',
        '{"full_name":"M9 Concurrency Fixture","role":"provider"}',now(),now())`, [provider, `m9-race-${provider}@example.invalid`]);
    await actor(observer, provider, (client) => rpc(client, `select public.save_provider_onboarding($1,
      'Synthetic provider for maintenance concurrency tests only.',$2::uuid[],array['Cairo'],
      '[{"weekday":1,"start_minute":480,"end_minute":1080}]') as value`, [provider, [category]]));
    const document = `${provider}/${randomUUID().replaceAll('-', '')}.jpg`;
    await observer.query(`insert into storage.objects(bucket_id,name,owner_id,metadata)
      values('provider-verification',$1,$2,'{"mimetype":"image/jpeg","size":1}')`, [document, provider]);
    const submitted = await actor(observer, provider, (client) => rpc(client,
      'select public.submit_provider_verification($1,$2,true) as value', [provider, document]));
    await rpc(observer, 'select public.review_provider_verification($1,$2,null,$3) as value',
      [submitted.verification.id, 'verified', 'isolated-m9-concurrency-fixture']);

    {
      const card = randomUUID();
      const operation = randomUUID();
      await race('duplicate FIRST save', save(card, operation, 0), save(card, operation, 0));
      const head = await read(card);
      assert.equal(head.revision, 1);
      assert.equal(head.published_version, null);
      const { rows: [{ count }] } = await observer.query('select count(*)::integer as count from public.maintenance_operations where owner_id = $1 and operation_id = $2', [provider, operation]);
      assert.equal(count, 1, 'first-save mutex prevents duplicate operation results');
    }
    {
      const card = randomUUID();
      await race('competing FIRST saves', save(card, randomUUID(), 0), save(card, randomUUID(), 0, 22500), { error: 'maintenance.errors.conflict' });
      assert.equal((await read(card)).inspection_fee_minor, 12500);
    }
    {
      const card = await fixture();
      await race('draft save / stale publish', save(card, randomUUID(), 1, 22500), publish(card, randomUUID(), 1), { error: 'maintenance.errors.conflict' });
      const head = await read(card);
      assert.equal(head.revision, 2);
      assert.equal(head.inspection_fee_minor, 22500);
      assert.equal(head.published_version, null, 'stale publication appends NO version');
    }
    {
      const card = await fixture();
      await race('publish / stale draft save', publish(card, randomUUID(), 1), save(card, randomUUID(), 1, 22500), { error: 'maintenance.errors.conflict' });
      const head = await read(card);
      assert.equal(head.revision, 2);
      assert.equal(head.inspection_fee_minor, 12500);
      assert.equal(head.published_version.inspection_fee_minor, 12500, 'published snapshot cannot consume a racing stale draft');
      assert.deepEqual(head.published_version.scope_rates, scopes);
    }
    let replay;
    let replayCard;
    let replayOperation;
    {
      replayCard = await fixture();
      replayOperation = randomUUID();
      replay = await race('duplicate publication', publish(replayCard, replayOperation, 1), publish(replayCard, replayOperation, 1));
      const { rows: [{ count, scopes: childCount }] } = await observer.query(`select count(*)::integer as count,
        (select count(*)::integer from public.provider_rate_version_scopes s join public.provider_rate_versions v on v.id = s.version_id where v.card_id = $1) as scopes
        from public.provider_rate_versions where card_id = $1`, [replayCard]);
      assert.equal(count, 1, 'duplicate publication appends exactly one version');
      assert.equal(childCount, 1, 'version children and operation result commit once together');
    }
    {
      const card = await fixture();
      await race('publish / stale withdrawal', publish(card, randomUUID(), 1), { user: provider,
        run: (client) => rpc(client, 'select public.withdraw_provider_rate_card($1,$2,$3) as value', [card, randomUUID(), 1]),
      }, { error: 'maintenance.errors.conflict' });
      assert.equal((await read(card)).is_active, true);
    }
    {
      const card = await fixture();
      await race('category disable / publication eligibility recheck', { run: (client) => client.query(
        'update public.service_categories set is_active = false where id = $1', [category]),
      }, publish(card, randomUUID(), 1), { error: 'maintenance.errors.ineligible' });
      assert.equal((await read(card)).published_version, null);
      await observer.query('update public.service_categories set is_active = true where id = $1', [category]);
    }
    await race('role loss / ORIGINAL publication retry', { run: (client) => client.query(
      'update public.profiles set role = $1 where id = $2', ['customer', provider]),
    }, publish(replayCard, replayOperation, 1), { value: replay });
    await observer.query('update public.profiles set role = $1 where id = $2', ['provider', provider]);
    assert.equal(schedules, 8);
    const { rows: [{ count }] } = await observer.query('select count(*)::integer as count from public.maintenance_write_commands');
    assert.equal(count, 0, 'no capability is left after committed commands or failed competitors');
    await observer.query('select salahly_private.validate_maintenance_integrity()');
    console.log('PASS maintenance concurrency invariants: first-save mutex, stale publication/save/withdrawal rejection, one immutable version, category recheck, and original retry after role loss.');
    return schedules;
  } finally {
    await firstClient.end();
    await secondClient.end();
  }
}
