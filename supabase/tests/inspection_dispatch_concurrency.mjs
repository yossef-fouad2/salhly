// Disposable native PostgreSQL only, called by run_local.mjs. Each race proves
// overlapping independent backend locks before releasing the first transaction.
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';

const respondSql = 'select public.respond_inspection_offer($1,$2,$3) as value';
const approveSql = 'select public.approve_inspection_fee($1,$2,$3) as value';
const cancelSql = 'select public.cancel_inspection_request($1,$2) as value';
const submitSql = 'select public.submit_inspection_request($1,$2::jsonb,$3) as value';
const acceptSql = 'select public.accept_provider_quote($1,1,true) as value';
const transitionSql = 'select public.transition_service_job($1,$2,$3) as value';
const quoteSql = 'select public.save_provider_quote($1,$2,\'EGP\',60,\'Synthetic separate repair terms\',$3) as value';

async function rpc(client, sql, params = []) {
  const { rows } = await client.query(sql, params);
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
async function actor(client, user, run) {
  await begin(client, user);
  try {
    const value = await run(client);
    await client.query('commit');
    return value;
  } catch (error) {
    await client.query('rollback');
    throw error;
  }
}
async function createPerson(client, id, role) {
  await client.query(`insert into auth.users(id,aud,role,email,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
    values($1,'authenticated','authenticated',$2,'{"provider":"email","providers":["email"]}',$3,now(),now())`,
  [id, `inspection-race-${id}@example.invalid`, JSON.stringify({ full_name: 'Synthetic Inspection Fixture', role })]);
}
async function providerSetup(client, provider, category, city, rate = false) {
  await actor(client, provider, (connection) => rpc(connection, `select public.save_provider_onboarding($1,
    'Synthetic provider, no real credential or customer.',$2::uuid[],$3::text[],
    '[{"weekday":1,"start_minute":480,"end_minute":1080}]') as value`, [provider, [category], [city]]));
  const document = `${provider}/${randomUUID().replaceAll('-', '')}.jpg`;
  await client.query(`insert into storage.objects(bucket_id,name,owner_id,metadata)
    values('provider-verification',$1,$2,'{"mimetype":"image/jpeg","size":1}')`, [document, provider]);
  const submitted = await actor(client, provider, (connection) => rpc(connection,
    'select public.submit_provider_verification($1,$2,true) as value', [provider, document]));
  await rpc(client, 'select public.review_provider_verification($1,\'verified\',null,\'isolated-inspection-race\') as value', [submitted.verification.id]);
  if (!rate) return null;
  const card = randomUUID();
  await actor(client, provider, async (connection) => {
    await rpc(connection, `select public.save_provider_rate_card($1,$2,0,'washing_machine',$3,12500,
      'Synthetic inspection only.','Separate parts and repair excluded.','[]') as value`, [card, randomUUID(), city]);
    await rpc(connection, 'select public.publish_provider_rate_card($1,$2,1) as value', [card, randomUUID()]);
  });
  return card;
}
async function createAppliance(client, owner) {
  const appliance = randomUUID();
  await actor(client, owner, (connection) => rpc(connection, `select public.save_customer_appliance($1,$2,0,
    'washing_machine','Synthetic race appliance') as value`, [appliance, randomUUID()]));
  return appliance;
}
async function ordinaryFixture(client, owner, provider, category, city) {
  const request = randomUUID();
  await actor(client, owner, async (connection) => {
    await rpc(connection, `select public.submit_service_request($1,$2,'Ordinary washer repair',
      'Synthetic ordinary repair, not an inspection fee.',$3,'Synthetic ordinary address',null,'[]',true) as value`, [request, category, city]);
    await rpc(connection, 'select public.publish_request_listing($1,\'Washer needs ordinary repair\',$2,true) as value', [request, city]);
  });
  const quote = await actor(client, provider, (connection) => rpc(connection, quoteSql, [request, 25000, 0]));
  return { request, quote, owner, provider };
}
const input = (appliance, city) => ({ appliance_id: appliance, summary: 'Washer has an intermittent noise',
  description: 'PRIVATE synthetic problem evidence, no image upload.', city, address: 'PRIVATE synthetic apartment 123',
  latitude: 30.041234, longitude: 31.241987, location_consent: true, disclosure_consent: true });
const requestIn = (state, request) => state.requests.find((entry) => entry.id === request);
const offerIn = (state, offer) => state.offers.find((entry) => entry.id === offer);

// This runs BEFORE the new migration, with the genuine historical M7 writers.
// It is not a post-upgrade trigger bypass or an invented migration cancellation.
export async function seedInspectionLegacyFixtures(client) {
  const category = (await client.query('select id from public.service_categories where slug = $1', ['appliance_repair'])).rows[0].id;
  const provider = randomUUID();
  const customers = [randomUUID(), randomUUID()];
  const city = `Legacy Dispatch ${randomUUID()}`;
  for (const id of customers) await createPerson(client, id, 'customer');
  await createPerson(client, provider, 'provider');
  const card = await providerSetup(client, provider, category, city, true);
  const appliance = await createAppliance(client, customers[0]);
  const jobs = [];
  for (const customer of customers) {
    const fixture = await ordinaryFixture(client, customer, provider, category, city);
    jobs.push(await actor(client, customer, (connection) => rpc(connection, acceptSql, [fixture.quote.id])));
  }
  const pending = await ordinaryFixture(client, customers[0], provider, category, city);
  const crossed = [randomUUID(), randomUUID()].sort();
  await createPerson(client, crossed[0], 'customer');
  await createPerson(client, crossed[1], 'provider');
  await providerSetup(client, crossed[1], category, city);
  const first = await ordinaryFixture(client, crossed[0], crossed[1], category, city);
  const crossedJobs = [await actor(client, crossed[0], (connection) => rpc(connection, acceptSql, [first.quote.id]))];
  await client.query('update public.profiles set role = case when id = $1 then \'provider\' else \'customer\' end where id = any($2::uuid[])', [crossed[0], crossed]);
  await providerSetup(client, crossed[0], category, city);
  const second = await ordinaryFixture(client, crossed[1], crossed[0], category, city);
  crossedJobs.push(await actor(client, crossed[1], (connection) => rpc(connection, acceptSql, [second.quote.id])));
  const ids = [...jobs, ...crossedJobs].map((job) => job.id);
  const rows = (await client.query('select to_jsonb(j) as row from public.service_jobs j where id = any($1::uuid[]) order by id', [ids])).rows.map((entry) => entry.row);
  assert.equal(rows.length, 4);
  console.log('PASS Phase2 PRE-migration fixtures: two genuinely overlapping ordinary jobs plus crossed historical participant roles; no rows rewritten.');
  return { category, provider, customers, city, card, appliance, jobs, pending, crossed, crossedJobs, rows };
}

export async function verifyInspectionLegacyInstallation(client, legacy) {
  const ids = [...legacy.jobs, ...legacy.crossedJobs].map((job) => job.id);
  const rows = (await client.query('select to_jsonb(j) as row from public.service_jobs j where id = any($1::uuid[]) order by id', [ids])).rows.map((entry) => entry.row);
  assert.deepEqual(rows, legacy.rows, 'installation preserves overlapping and crossed-role jobs byte-for-byte');
  const bindings = (await client.query('select * from public.service_job_capacity_bindings where job_id = any($1::uuid[])', [ids])).rows;
  assert.equal(bindings.length, 4);
  assert(bindings.every((binding) => binding.is_legacy && binding.claim_token === null), 'no fabricated singleton claims for overlapping inherited jobs');
  console.log('PASS Phase2 populated installation: all four original jobs unchanged and explicitly classified legacy without claims.');
}

// Called between old M7 and the remaining migrations of the full ordered rerun.
export async function verifyInspectionOldWriterGate(client, legacy) {
  await assert.rejects(client.query('select salahly_private.assert_inspection_runtime(false)'),
    (error) => error.code === 'P0001' && error.message === 'dispatch.errors.unavailable');
  const { pending } = legacy;
  for (const [name, user, sql, params] of [
    ['accept', pending.owner, acceptSql, [pending.quote.id]],
    ['save', pending.provider, quoteSql, [pending.request, 26000, 1]],
    ['withdraw', pending.provider, 'select public.withdraw_provider_quote($1,1) as value', [pending.quote.id]],
  ]) {
    await assert.rejects(actor(client, user, (connection) => rpc(connection, sql, params)),
      (error) => error.code === '42501' && error.message === 'marketplace.errors.access', `obsolete ${name} cannot bypass the surviving command gate`);
  }
  const { rows: [job] } = await client.query('select * from public.service_jobs where id = $1', [legacy.crossedJobs[0].id]);
  const target = { selected: 'in_progress', on_the_way: 'in_progress', in_progress: 'awaiting_confirmation', awaiting_confirmation: 'completed' }[job.status];
  assert(target, 'crossed fixture remains progressable for old-writer rejection');
  await assert.rejects(actor(client, target === 'completed' ? job.customer_id : job.provider_id,
    (connection) => rpc(connection, transitionSql, [job.id, job.status, target])),
  (error) => error.code === '42501' && error.message === 'marketplace.errors.access');
  console.log('PASS partial old-M7 replay: all four obsolete writers rejected; runtime acquisition gate fails closed until the complete sequence finishes.');
}

export async function retainInspectionFixtures(client) {
  const category = (await client.query('select id from public.service_categories where slug = $1', ['appliance_repair'])).rows[0].id;
  const customer = randomUUID();
  const provider = randomUUID();
  const city = `Inspection Replay ${randomUUID()}`;
  await createPerson(client, customer, 'customer');
  await createPerson(client, provider, 'provider');
  const appliance = await createAppliance(client, customer);
  await providerSetup(client, provider, category, city, true);
  for (const cancelled of [true, false]) {
    await actor(client, provider, (connection) => rpc(connection,
      'select public.set_inspection_availability(true,30.041234,31.241987,true,$1) as value', [randomUUID()]));
    const request = randomUUID();
    let state = await actor(client, customer, (connection) => rpc(connection, submitSql, [request, JSON.stringify(input(appliance, city)), randomUUID()]));
    const offer = state.offers.find((entry) => entry.request_id === request);
    assert(offer);
    await actor(client, provider, (connection) => rpc(connection, respondSql, [offer.id, true, randomUUID()]));
    state = await actor(client, customer, (connection) => rpc(connection, approveSql, [request, offer.id, randomUUID()]));
    assert.equal(state.visits.find((visit) => visit.request_id === request).status, 'confirmed');
    if (cancelled) await actor(client, customer, (connection) => rpc(connection, cancelSql, [request, randomUUID()]));
  }
  await client.query('select salahly_private.validate_inspection_integrity()');
  console.log('PASS Phase2 retained replay fixtures: confirmed and cancelled immutable visits, matching capacity token, frozen input/fees, point-free operation receipts and deduplicated events.');
}

export async function runInspectionConcurrency({ connect, lockEvents, observer, legacy }) {
  const firstClient = await connect('inspection-race-first');
  const secondClient = await connect('inspection-race-second');
  const probeClient = await connect('inspection-race-probe');
  assert.equal(new Set([firstClient.processID, secondClient.processID, probeClient.processID, observer.processID]).size, 4);
  const providers = [randomUUID(), randomUUID()];
  const customers = [randomUUID(), randomUUID()];
  const appliances = [];
  const cards = [];
  const city = `Inspection Race ${randomUUID()}`;
  const category = legacy.category;
  let schedules = 0;
  const availability = (provider, online = true) => actor(observer, provider, (client) => rpc(client,
    'select public.set_inspection_availability($1,$2,$3,true,$4) as value', [online, online ? 30.041234 : null, online ? 31.241987 : null, randomUUID()]));
  const respond = (offer, user, operation = randomUUID()) => ({ user, run: (client) => rpc(client, respondSql, [offer, true, operation]) });
  const approve = (fixture, operation = randomUUID()) => ({ user: fixture.owner, run: (client) => rpc(client, approveSql, [fixture.request, fixture.offer.id, operation]) });
  const cancel = (fixture, operation = randomUUID()) => ({ user: fixture.owner, run: (client) => rpc(client, cancelSql, [fixture.request, operation]) });
  const accept = (fixture) => ({ user: fixture.owner, run: (client) => rpc(client, acceptSql, [fixture.quote.id]) });
  const capacity = async (provider) => (await observer.query('select * from public.provider_work_capacity where provider_id = $1', [provider])).rows[0];
  const read = (owner) => actor(observer, owner, (client) => rpc(client, 'select public.get_inspection_dispatch_state() as value'));
  const configure = async (offerSeconds = 30, feeSeconds = 90, staleSeconds = 60) => {
    // Isolated synthetic versions, not a supported production policy override.
    // All deadlines still use real clock_timestamp() and native lock waits.
    await actor(observer, null, async (client) => {
      await client.query('select 1 from public.inspection_dispatch_settings where singleton for update');
      const { rows: [{ config_revision: revision }] } = await client.query('select config_revision from public.inspection_dispatch_settings');
      await client.query(`insert into public.inspection_dispatch_config select revision+1,3,$2,3,$3,$4,
        distance_weight,rating_weight,availability_weight,experience_weight,distance_scale_km,experience_cap_years,clock_timestamp()
        from public.inspection_dispatch_config where revision = $1`, [revision, offerSeconds, feeSeconds, staleSeconds]);
      await client.query('update public.inspection_dispatch_settings set config_revision = $1,enabled = true where singleton', [revision + 1]);
    });
  };
  async function cleanup() {
    const { rows: cases } = await observer.query(`select id,customer_id from public.inspection_requests
      where customer_id = any($1::uuid[]) and status in ('searching','awaiting_fee','needs_retry','confirmed')`, [customers]);
    for (const entry of cases) await actor(observer, entry.customer_id, (client) => rpc(client, cancelSql, [entry.id, randomUUID()]));
    const { rows: jobs } = await observer.query(`select id,provider_id,status from public.service_jobs
      where provider_id = any($1::uuid[]) and status in ('selected','on_the_way','in_progress')`, [providers]);
    for (const job of jobs) await actor(observer, job.provider_id, (client) => rpc(client, transitionSql,
      [job.id, job.status, job.status === 'in_progress' ? 'awaiting_confirmation' : 'cancelled']));
    for (const provider of providers) await availability(provider);
  }
  async function search(ownerIndex = 0) {
    const request = randomUUID();
    const owner = customers[ownerIndex];
    const state = await actor(observer, owner, (client) => rpc(client, submitSql,
      [request, JSON.stringify(input(appliances[ownerIndex], city)), randomUUID()]));
    const offers = state.offers.filter((offer) => offer.request_id === request);
    assert.equal(offers.length, 2);
    return { request, owner, offers, offer: offers.find((offer) => offer.provider_id === providers[0]) };
  }
  async function reserve(fixture, operation = randomUUID()) {
    const state = await actor(observer, providers[0], respond(fixture.offer.id, providers[0], operation).run);
    return offerIn(state, fixture.offer.id);
  }
  async function waitPast(deadline) {
    // Real server time, not a client clock mock or a guessed sleep/barrier.
    await observer.query('select pg_sleep(greatest(0,extract(epoch from ($1::timestamptz-clock_timestamp()))) + 0.08)', [deadline]);
  }
  async function race(label, first, second, { error: expectedError, verify, beforeCommit } = {}) {
    let listener;
    try {
      await begin(firstClient, first.user);
      const firstValue = await first.run(firstClient);
      await begin(secondClient, second.user);
      const blocked = new Promise((resolve) => {
        listener = (pid) => { if (pid === secondClient.processID) resolve(); };
        lockEvents.on('waiting', listener);
      });
      const next = second.run(secondClient).then((value) => ({ value }), (error) => ({ error }));
      await Promise.race([blocked, next.then((result) => {
        throw new Error(`${label}: no real lock overlap: ${result.error?.message ?? 'early success'}`);
      })]);
      const { rows: [{ blockers }] } = await observer.query('select pg_blocking_pids($1) as blockers', [secondClient.processID]);
      assert(blockers.includes(firstClient.processID), `${label}: distinct first backend actually blocks the second`);
      if (beforeCommit) await beforeCommit(firstValue);
      await firstClient.query('commit');
      const result = await next;
      if (expectedError) {
        assert(result.error, `${label}: expected a rejected conflicting operation`);
        assert.equal(result.error.code, 'P0001', 'domain error, never a deadlock/timeout/uniqueness error');
        assert.equal(result.error.message, expectedError);
        await secondClient.query('rollback');
      } else {
        if (result.error) throw result.error;
        await secondClient.query('commit');
      }
      if (verify) await verify(firstValue, result.value);
      schedules += 1;
      console.log(`PASS inspection concurrency ${label}: proven backend ${secondClient.processID} wait on ${firstClient.processID}; ${expectedError ?? 'canonical state verified'}`);
      return firstValue;
    } finally {
      if (listener) lockEvents.off('waiting', listener);
      await firstClient.query('rollback');
      await secondClient.query('rollback');
    }
  }

  try {
    for (const customer of customers) {
      await createPerson(observer, customer, 'customer');
      appliances.push(await createAppliance(observer, customer));
    }
    for (const provider of providers) {
      await createPerson(observer, provider, 'provider');
      cards.push(await providerSetup(observer, provider, category, city, true));
      await availability(provider);
    }

    {
      const request = randomUUID();
      const operation = randomUUID();
      const submit = { user: customers[0], run: (client) => rpc(client, submitSql,
        [request, JSON.stringify(input(appliances[0], city)), operation]) };
      await race('duplicate initial submission', submit, submit, { verify: (one, two) => {
        assert.deepEqual(one.requests, two.requests);
        assert.deepEqual(one.offers, two.offers);
        assert.deepEqual(one.events, two.events);
        assert.equal(requestIn(two, request).wave, 1);
      } });
    }
    await cleanup();
    {
      const fixture = await search();
      const operation = randomUUID();
      await race('duplicate provisional response', respond(fixture.offer.id, providers[0], operation), respond(fixture.offer.id, providers[0], operation), {
        verify: async (one, two) => {
          assert.deepEqual(offerIn(one, fixture.offer.id), offerIn(two, fixture.offer.id));
          assert.equal(two.visits.filter((visit) => visit.request_id === fixture.request).length, 0);
          assert.equal((await capacity(providers[0])).source_id, fixture.offer.id);
        },
      });
      const approvalOperation = randomUUID();
      await race('duplicate explicit fee approval', approve(fixture, approvalOperation), approve(fixture, approvalOperation), {
        verify: async (one, two) => {
          assert.deepEqual(one.visits, two.visits);
          assert.equal(two.visits.filter((visit) => visit.request_id === fixture.request).length, 1);
          assert.equal((await capacity(providers[0])).source_kind, 'inspection_visit');
        },
      });
      await race('same approved fee with distinct operation IDs', approve(fixture), approve(fixture), {
        verify: (one, two) => assert.deepEqual(one.visits, two.visits),
      });
      const cancellationOperation = randomUUID();
      await race('duplicate confirmed cancellation', cancel(fixture, cancellationOperation), cancel(fixture, cancellationOperation), {
        verify: async (one, two) => {
          assert.deepEqual(one.visits, two.visits);
          assert.equal((await capacity(providers[0])).source_id, null);
          assert.equal(two.visits.find((visit) => visit.request_id === fixture.request).status, 'cancelled');
        },
      });
    }
    await cleanup();
    for (const winner of [0, 1]) {
      const fixture = await search();
      const winnerOffer = fixture.offers.find((offer) => offer.provider_id === providers[winner]);
      const loserOffer = fixture.offers.find((offer) => offer.provider_id === providers[1 - winner]);
      await race(`two responders, provider ${winner + 1} wins`, respond(winnerOffer.id, providers[winner]), respond(loserOffer.id, providers[1 - winner]), {
        verify: async (_one, two) => {
          assert.equal(offerIn(two, loserOffer.id).status, 'lost');
          const state = await read(fixture.owner);
          assert.equal(requestIn(state, fixture.request).candidate_offer_id, winnerOffer.id);
          assert.equal(state.offers.filter((offer) => offer.request_id === fixture.request && offer.status === 'reserved').length, 1);
          assert.equal(state.visits.filter((visit) => visit.request_id === fixture.request).length, 0);
        },
      });
      await cleanup();
    }
    {
      const one = await search(0);
      const two = await search(1);
      await race('same worker, different inspection searches', respond(one.offer.id, providers[0]), respond(two.offer.id, providers[0]), {
        error: 'dispatch.errors.busy', verify: async () => assert.equal((await capacity(providers[0])).source_id, one.offer.id),
      });
    }
    await cleanup();
    {
      const firstJob = await ordinaryFixture(observer, customers[0], providers[0], category, city);
      const secondJob = await ordinaryFixture(observer, customers[1], providers[0], category, city);
      await race('one worker, two separate ordinary M7 requests', accept(firstJob), accept(secondJob), {
        error: 'marketplace.errors.busy', verify: async (job) => assert.equal((await capacity(providers[0])).source_id, job.id),
      });
    }
    await cleanup();
    {
      const fixture = await search();
      const ordinary = await ordinaryFixture(observer, customers[1], providers[0], category, city);
      await race('ordinary M7 selection wins over inspection response', accept(ordinary), respond(fixture.offer.id, providers[0]), {
        error: 'dispatch.errors.busy', verify: async () => assert.equal((await capacity(providers[0])).source_kind, 'service_job'),
      });
    }
    await cleanup();
    {
      const fixture = await search();
      const ordinary = await ordinaryFixture(observer, customers[1], providers[0], category, city);
      await race('inspection provisional response wins over M7 selection', respond(fixture.offer.id, providers[0]), accept(ordinary), {
        error: 'marketplace.errors.busy', verify: async () => assert.equal((await capacity(providers[0])).source_kind, 'inspection_offer'),
      });
    }
    await cleanup();
    {
      const fixture = await search();
      await reserve(fixture);
      await race('approval then explicit early cancellation', approve(fixture), cancel(fixture), { verify: async (_one, two) => {
        assert.equal(requestIn(two, fixture.request).status, 'cancelled');
        assert.equal(two.visits.find((visit) => visit.request_id === fixture.request).status, 'cancelled');
        assert.equal((await capacity(providers[0])).source_id, null);
      } });
    }
    await cleanup();
    {
      const fixture = await search();
      await reserve(fixture);
      await race('cancellation then stale approval', cancel(fixture), approve(fixture), { error: 'dispatch.errors.status', verify: async () => {
        assert.equal((await capacity(providers[0])).source_id, null);
        assert.equal((await read(fixture.owner)).visits.filter((visit) => visit.request_id === fixture.request).length, 0);
      } });
    }
    await cleanup();
    {
      const fixture = await search();
      await race('provider offline while response waits', { user: providers[0], run: (client) => rpc(client,
        'select public.set_inspection_availability(false,null,null,false,$1) as value', [randomUUID()]) }, respond(fixture.offer.id, providers[0]),
      { error: 'dispatch.errors.ineligible' });
    }
    await cleanup();
    {
      const fixture = await search();
      const { rows: [{ config_revision: revision }] } = await observer.query('select config_revision from public.inspection_dispatch_settings');
      await race('trusted disable serializes with new reservation', { run: (client) => rpc(client,
        'select salahly_private.configure_inspection_dispatch($1,false) as value', [revision]) }, respond(fixture.offer.id, providers[0]), {
        error: 'dispatch.errors.unavailable', verify: async () => assert.equal((await capacity(providers[0])).source_id, null),
      });
      await observer.query('select salahly_private.configure_inspection_dispatch($1,true)', [revision + 1]);
    }
    await cleanup();
    {
      const fixture = await search();
      await race('category revoked while response waits', { run: (client) => client.query(
        'update public.service_categories set is_active = false where id = $1', [category]) }, respond(fixture.offer.id, providers[0]),
      { error: 'dispatch.errors.ineligible' });
      await observer.query('update public.service_categories set is_active = true where id = $1', [category]);
    }
    await cleanup();
    {
      const fixture = await search();
      await reserve(fixture);
      await race('published fee withdrawn while approval waits', { user: providers[0], run: (client) => rpc(client,
        'select public.withdraw_provider_rate_card($1,$2,2) as value', [cards[0], randomUUID()]) }, approve(fixture), { verify: async (_one, two) => {
        assert.equal(requestIn(two, fixture.request).status, 'needs_retry');
        assert.equal((await capacity(providers[0])).source_id, null);
      } });
      await actor(observer, providers[0], (client) => rpc(client, 'select public.publish_provider_rate_card($1,$2,3) as value', [cards[0], randomUUID()]));
    }
    await cleanup();
    {
      const fixture = await search();
      const operation = randomUUID();
      await race('successful response receipt survives concurrent role loss', { user: providers[0], run: async (client) => {
        const state = await rpc(client, respondSql, [fixture.offer.id, true, operation]);
        await client.query('set local role postgres');
        await client.query('update public.profiles set role = \'customer\' where id = $1', [providers[0]]);
        return state;
      } }, respond(fixture.offer.id, providers[0], operation), { verify: (one, two) => {
        assert.deepEqual(offerIn(one, fixture.offer.id), offerIn(two, fixture.offer.id));
      } });
      await observer.query('update public.profiles set role = \'provider\' where id = $1', [providers[0]]);
    }
    await cleanup();

    // Remaining schedules exercise real clock expiry, legacy progress, and the
    // two-sided crossed-profile lock barrier below.
    await configure(1, 90, 60);
    {
      const fixture = await search();
      await race('offer deadline rechecked AFTER profile wait', { run: (client) => client.query('select id from public.profiles where id = $1 for update', [providers[0]]) },
        respond(fixture.offer.id, providers[0]), { beforeCommit: () => waitPast(fixture.offer.expires_at), verify: async (_one, two) => {
          assert.equal(offerIn(two, fixture.offer.id).status, 'expired');
          assert.equal((await capacity(providers[0])).source_id, null);
        } });
    }
    await cleanup();
    {
      const fixture = await search();
      const { rows: [{ config_revision: revision }] } = await observer.query('select config_revision from public.inspection_dispatch_settings');
      await race('offer deadline rechecked AFTER configuration-head wait', { run: (client) => rpc(client,
        'select salahly_private.configure_inspection_dispatch($1,true) as value', [revision]) }, respond(fixture.offer.id, providers[0]), {
        beforeCommit: () => waitPast(fixture.offer.expires_at), verify: async (_one, two) => {
          assert.equal(offerIn(two, fixture.offer.id).status, 'expired');
          assert.equal((await capacity(providers[0])).source_id, null);
        },
      });
    }
    await cleanup();
    await configure(30, 1, 60);
    {
      const fixture = await search();
      const reserved = await reserve(fixture);
      await race('fee lease rechecked AFTER approval wait', { run: (client) => client.query('select id from public.profiles where id = $1 for update', [providers[0]]) },
        approve(fixture), { beforeCommit: () => waitPast(reserved.reservation_until), verify: async (_one, two) => {
          assert.equal(requestIn(two, fixture.request).status, 'needs_retry');
          assert.equal(two.visits.filter((visit) => visit.request_id === fixture.request).length, 0);
          assert.equal((await capacity(providers[0])).source_id, null);
        } });
    }
    await cleanup();
    {
      const fixture = await search();
      const reserved = await reserve(fixture);
      const ordinary = await ordinaryFixture(observer, customers[1], providers[0], category, city);
      await waitPast(reserved.reservation_until);
      await race('new M7 claim then late old inspection approval', accept(ordinary), approve(fixture), { verify: async (job, two) => {
        assert.equal(requestIn(two, fixture.request).status, 'needs_retry');
        assert.equal((await capacity(providers[0])).source_id, job.id);
        assert.equal((await capacity(providers[0])).source_kind, 'service_job');
      } });
    }
    await cleanup();
    await configure(30, 90, 1);
    {
      const fixture = await search();
      const { rows: [{ observed_at: observed }] } = await observer.query('select observed_at from public.provider_inspection_presence where provider_id = $1', [providers[0]]);
      await race('presence freshness rechecked AFTER profile wait', { run: (client) => client.query('select id from public.profiles where id = $1 for update', [providers[0]]) },
        respond(fixture.offer.id, providers[0]), { error: 'dispatch.errors.ineligible', beforeCommit: () => waitPast(new Date(observed.getTime() + 1000)) });
    }
    await configure();
    await cleanup();

    // More schedules are appended here rather than exposing a standalone DSN.
    await runLegacyAndCrossed();
    await observer.query('select salahly_private.validate_inspection_integrity()');
    await observer.query('select salahly_private.validate_marketplace_integrity()');
    assert.equal((await observer.query('select count(*)::integer as count from public.work_write_commands')).rows[0].count, 0);
    console.log(`PASS inspection concurrency invariants: ${schedules} independent schedules, no duplicate visits, frozen fees, token-scoped releases, and no leaked capabilities.`);
    return schedules;
  } finally {
    await firstClient.end();
    await secondClient.end();
    await probeClient.end();
  }

  async function runLegacyAndCrossed() {
    // Both legacy overlaps must physically finish before any fresh acquisition.
    await availability(legacy.provider);
    const blockedSearch = randomUUID();
    const blockedState = await actor(observer, legacy.customers[0], (client) => rpc(client, submitSql,
      [blockedSearch, JSON.stringify(input(legacy.appliance, legacy.city)), randomUUID()]));
    assert.equal(requestIn(blockedState, blockedSearch).status, 'no_match', 'inherited active overlaps exclude even an online priced provider from dispatch');
    assert.equal(blockedState.offers.filter((offer) => offer.request_id === blockedSearch).length, 0);
    const third = await ordinaryFixture(observer, legacy.customers[0], legacy.provider, category, legacy.city);
    await assert.rejects(actor(observer, third.owner, accept(third).run),
      (error) => error.message === 'marketplace.errors.busy');
    for (const job of legacy.jobs) {
      await actor(observer, legacy.provider, (client) => rpc(client, transitionSql, [job.id, 'selected', 'in_progress']));
      await actor(observer, legacy.provider, (client) => rpc(client, transitionSql, [job.id, 'in_progress', 'awaiting_confirmation']));
      if (job.id === legacy.jobs[0].id) {
        await assert.rejects(actor(observer, third.owner, accept(third).run),
          (error) => error.message === 'marketplace.errors.busy', 'one remaining inherited overlap still blocks capacity');
      }
    }
    const firstLegacyJob = legacy.jobs[0];
    const thirdJob = await race('legacy late completion cannot release newer M7 claim', accept(third), { user: firstLegacyJob.customer_id,
      run: (client) => rpc(client, transitionSql, [firstLegacyJob.id, 'awaiting_confirmation', 'completed']) }, {
      verify: async (job) => {
        assert.equal((await capacity(legacy.provider)).source_id, job.id);
        const { rows } = await observer.query('select status from public.service_jobs where id = any($1::uuid[])', [legacy.jobs.map((entry) => entry.id)]);
        assert(rows.every((entry) => ['completed', 'awaiting_confirmation'].includes(entry.status)));
      },
    });
    const ordinaryToken = (await capacity(legacy.provider)).claim_token;
    await actor(observer, legacy.provider, (client) => rpc(client, transitionSql, [thirdJob.id, 'selected', 'in_progress']));
    await actor(observer, legacy.provider, (client) => rpc(client, transitionSql, [thirdJob.id, 'in_progress', 'awaiting_confirmation']));
    await availability(legacy.provider);
    const request = randomUUID();
    const state = await actor(observer, legacy.customers[0], (client) => rpc(client, submitSql,
      [request, JSON.stringify(input(legacy.appliance, legacy.city)), randomUUID()]));
    const offer = state.offers.find((entry) => entry.request_id === request);
    assert.equal(offer.provider_id, legacy.provider, 'all inherited physical overlaps finished before a fresh inspection is offered');
    await actor(observer, legacy.provider, (client) => rpc(client, respondSql, [offer.id, true, randomUUID()]));
    await race('bound M7 late completion cannot release newer inspection visit',
      approve({ owner: legacy.customers[0], request, offer }), { user: thirdJob.customer_id,
        run: (client) => rpc(client, transitionSql, [thirdJob.id, 'awaiting_confirmation', 'completed']) }, {
        verify: async (confirmed) => {
          const visit = confirmed.visits.find((entry) => entry.request_id === request);
          const slot = await capacity(legacy.provider);
          assert.equal(slot.source_kind, 'inspection_visit');
          assert.equal(slot.source_id, visit.id);
          assert.equal(slot.claim_token, visit.claim_token);
          assert.notEqual(slot.claim_token, ordinaryToken);
        },
      });
    await observer.query('update public.profiles set role = \'provider\' where id = $1', [third.owner]);
    const preservedSlot = await capacity(legacy.provider);
    const canonical = await actor(observer, third.owner, accept(third).run);
    assert.equal(canonical.status, 'completed', 'original M7 acceptance retry survives role loss and a newer busy inspection');
    assert.deepEqual(await capacity(legacy.provider), preservedSlot, 'historical retry changes no later capacity binding');
    await observer.query('update public.profiles set role = \'customer\' where id = $1', [third.owner]);

    // Barrier: hold the globally LOW profile. Neither crossed-role writer may
    // take HIGH first. A NOWAIT probe proves HIGH remains unlocked, then both
    // valid historical provider transitions finish without a lock-order cycle.
    const listeners = [];
    try {
      await observer.query('begin');
      await observer.query('select id from public.profiles where id = $1 for update', [legacy.crossed[0]]);
      const waits = [firstClient, secondClient].map((client) => new Promise((resolve) => {
        const listener = (pid) => { if (pid === client.processID) resolve(); };
        listeners.push(listener);
        lockEvents.on('waiting', listener);
      }));
      await begin(firstClient, legacy.crossedJobs[0].provider_id);
      await begin(secondClient, legacy.crossedJobs[1].provider_id);
      const results = [firstClient, secondClient].map((client, index) => rpc(client, transitionSql,
        [legacy.crossedJobs[index].id, 'selected', 'in_progress']).then(async (value) => {
        await client.query('commit');
        return { value };
      }, (error) => ({ error })));
      await Promise.race([Promise.all(waits), Promise.all(results).then(() => { throw new Error('crossed writers did not both wait on the LOW profile'); })]);
      const waitGraph = new Map();
      for (const client of [firstClient, secondClient]) {
        const { rows: [{ blockers }] } = await probeClient.query('select pg_blocking_pids($1) as blockers', [client.processID]);
        waitGraph.set(client.processID, blockers);
      }
      for (const client of [firstClient, secondClient]) {
        const blockers = waitGraph.get(client.processID);
        assert(blockers.includes(observer.processID) || blockers.some((pid) => waitGraph.get(pid)?.includes(observer.processID)),
          'each writer is causally blocked by the held LOW profile, directly or behind the first row-lock waiter');
      }
      await probeClient.query('begin');
      await probeClient.query('select id from public.profiles where id = $1 for update nowait', [legacy.crossed[1]]);
      await probeClient.query('rollback');
      await observer.query('commit');
      for (const result of await Promise.all(results)) {
        if (result.error) throw result.error;
        assert.equal(result.value.status, 'in_progress');
      }
      schedules += 1;
      console.log('PASS inspection concurrency crossed historical participant profiles: both wait on LOW, HIGH NOWAIT probe succeeds, both finish without deadlock.');
    } finally {
      for (const listener of listeners) lockEvents.off('waiting', listener);
      await observer.query('rollback');
      await probeClient.query('rollback');
      await firstClient.query('rollback');
      await secondClient.query('rollback');
    }
  }
}
