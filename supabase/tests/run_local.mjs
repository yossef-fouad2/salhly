#!/usr/bin/env node
// Native PostgreSQL only. Dependencies live outside the app; no DSN/env credentials
// are accepted. Every run creates and destroys its own loopback-only cluster.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { randomBytes, randomUUID } from 'node:crypto';
import { EventEmitter, once } from 'node:events';
import { createWriteStream } from 'node:fs';
import { mkdtemp, readFile, rm, stat, writeFile } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { createServer } from 'node:net';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { parseArgs } from 'node:util';

const testDirectory = path.dirname(fileURLToPath(import.meta.url));
const migrations = [
  '202610160001_salahly_foundation.sql',
  '202610180001_provider_onboarding.sql',
  '202610310001_service_requests.sql',
  '202611090001_quotes_and_jobs.sql',
  '202611110001_smart_matching.sql',
  '202611130001_maintenance_foundation.sql',
  '202611140001_inspection_dispatch.sql',
  '202611150001_customer_appliance_requests.sql',
  '202611160001_offer_provider_details.sql',
  '202611170001_grounded_estimates.sql',
  '202611200001_ai_assistance.sql',
  '202611210001_offer_reputation.sql',
  '202611270001_fraud_detection.sql',
  '202611280001_request_photo_upload.sql',
  '202612120001_secureguard.sql',
  '202612120002_secureguard_invariants.sql',
  '202612120003_secureguard_window_catchup.sql',
  '202612130001_secureguard_ai_containment.sql',
];
const suites = [
  ['foundation_rls.sql', 'PASS: all Salahly foundation checks passed'],
  ['provider_onboarding_rls.sql', 'PASS: all Salahly provider onboarding authorization/Storage SQL checks passed'],
  ['service_requests_rls.sql', 'PASS: all Salahly service request authorization/Storage SQL checks passed'],
  ['quotes_and_jobs_rls.sql', 'PASS: all Salahly quotes and jobs'],
  ['smart_matching_rls.sql', 'PASS: all Salahly smart matching'],
  ['maintenance_foundation_rls.sql', 'PASS: all Salahly maintenance foundation'],
  ['inspection_dispatch_rls.sql', 'PASS: all Salahly inspection dispatch'],
  ['customer_appliance_requests_rls.sql', 'PASS: all Salahly customer appliance request'],
  ['grounded_estimates_rls.sql', 'PASS: all Salahly grounded estimate'],
  ['ai_assistance_rls.sql', 'PASS: all Salahly AI assistance checks passed'],
  ['offer_reputation_rls.sql', 'PASS: all Salahly offer reputation'],
  ['fraud_detection_rls.sql', 'PASS: all Salahly fraud detection checks passed'],
  ['request_photo_upload.sql', 'PASS: request photo upload and publication verified'],
  ['security_guard_rls.sql', 'PASS: all SecureGuard authorization and detection checks passed'],
  ['security_ai_containment.sql', 'PASS: AI containment checks passed'],
];

// Deliberately a SQL stand-in, not an Auth/Storage service emulator. Generated
// path_tokens matters: BEFORE UPDATE triggers see its not-yet-computed NEW value.
const bootstrap = String.raw`
begin;
create role anon nologin noinherit;
create role authenticated nologin noinherit;
create role service_role nologin noinherit bypassrls;
create schema auth authorization postgres;
create schema storage authorization postgres;
revoke create on schema public from public;
grant usage on schema auth, storage, public to anon, authenticated, service_role;

create table auth.users (
  id uuid primary key,
  aud text,
  role text,
  email text,
  raw_app_meta_data jsonb,
  raw_user_meta_data jsonb,
  created_at timestamptz,
  updated_at timestamptz
);
create function auth.uid() returns uuid language sql stable as $function$
  select coalesce(
    nullif(current_setting('request.jwt.claim.sub', true), ''),
    nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub'
  )::uuid;
$function$;
create function auth.jwt() returns jsonb language sql stable as $function$
  select coalesce(
    nullif(current_setting('request.jwt.claim', true), ''),
    nullif(current_setting('request.jwt.claims', true), '')
  )::jsonb;
$function$;

create table storage.buckets (
  id text primary key,
  name text not null unique,
  owner uuid,
  owner_id text,
  created_at timestamptz default now(),
  updated_at timestamptz default now(),
  public boolean not null default false,
  avif_autodetection boolean default false,
  file_size_limit bigint,
  allowed_mime_types text[]
);
create table storage.objects (
  id uuid primary key default gen_random_uuid(),
  bucket_id text references storage.buckets(id),
  name text,
  owner uuid,
  owner_id text,
  created_at timestamptz default now(),
  updated_at timestamptz default now(),
  last_accessed_at timestamptz default now(),
  metadata jsonb,
  user_metadata jsonb,
  version text,
  path_tokens text[] generated always as (string_to_array(name, '/')) stored,
  unique (bucket_id, name)
);
alter table storage.buckets enable row level security;
alter table storage.objects enable row level security;
grant select, insert, update, delete on storage.buckets, storage.objects
  to anon, authenticated, service_role;
-- Model Supabase's broad defaults so missing application REVOKEs cannot hide.
alter default privileges for role postgres in schema public
  grant all on tables to anon, authenticated, service_role;
alter default privileges for role postgres in schema public
  grant all on functions to anon, authenticated, service_role;
commit;
`;

const identifier = (value) => `"${value.replaceAll('"', '""')}"`;

async function snapshot(client) {
  const { rows } = await client.query(`
    select n.nspname, c.relname from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname in ('auth', 'public', 'salahly_private', 'storage') and c.relkind = 'r'
    order by n.nspname, c.relname
  `);
  const result = {};
  for (const { nspname, relname } of rows) {
    const table = `${identifier(nspname)}.${identifier(relname)}`;
    const { rows: digest } = await client.query(`
      select count(*)::integer as count,
        md5(coalesce(jsonb_agg(to_jsonb(t) order by to_jsonb(t)::text)::text, '[]')) as hash
      from ${table} t
    `);
    result[table] = digest[0];
  }
  return result;
}

async function runSql(client, source, label, finalNotice, verbose) {
  const notices = [];
  const onNotice = (notice) => {
    notices.push(notice.message);
    if (verbose) console.log(`${label}: ${notice.message}`);
  };
  client.on('notice', onNotice);
  try {
    const results = await client.query(source);
    const last = Array.isArray(results) ? results.at(-1) : results;
    assert.equal(last.command, finalNotice ? 'ROLLBACK' : 'COMMIT', `${label}: transaction terminator`);
    if (finalNotice) {
      assert(notices.some((notice) => notice.startsWith(finalNotice)), `${label}: final PASS notice missing`);
    }
    const passes = notices.filter((notice) => /^PASS\b/.test(notice)).length;
    console.log(`PASS ${label}${finalNotice ? `: ${passes} PASS notices, ROLLBACK` : ': COMMIT'}`);
    return passes;
  } catch (error) {
    if (error.position) {
      const line = source.slice(0, Number(error.position) - 1).split('\n').length;
      console.error(`${label}:${line}`);
    }
    if (error.where) console.error(error.where);
    throw new Error(`${label}: ${error.code ?? 'assertion'}: ${error.message}`, { cause: error });
  } finally {
    client.off('notice', onNotice);
  }
}

async function availablePort() {
  const server = createServer();
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const { port } = server.address();
  await new Promise((resolve, reject) => server.close((error) => error ? reject(error) : resolve()));
  return port;
}

async function retainMaintenanceFixtures(client) {
  // These are explicitly synthetic, committed only in this disposable database.
  // Rollback-suite rows alone cannot prove retained publication/history replay.
  await client.query(String.raw`
    do $m9_replay$
    declare
      customer uuid := gen_random_uuid();
      provider uuid := gen_random_uuid();
      card uuid := gen_random_uuid();
      appliance uuid := gen_random_uuid();
      category_ids uuid[];
      document text;
      submitted jsonb;
    begin
      select array_agg(id order by id) into category_ids from public.service_categories
        where slug in ('appliance_repair','air_conditioning');
      insert into auth.users(id,aud,role,email,raw_app_meta_data,raw_user_meta_data,created_at,updated_at) values
        (customer,'authenticated','authenticated','m9-replay-' || customer || '@example.invalid',
          '{"provider":"email","providers":["email"]}', '{"full_name":"M9 Replay Customer","role":"customer"}',now(),now()),
        (provider,'authenticated','authenticated','m9-replay-' || provider || '@example.invalid',
          '{"provider":"email","providers":["email"]}', '{"full_name":"M9 Replay Provider","role":"provider"}',now(),now());
      perform set_config('request.jwt.claim.sub',provider::text,true);
      set local role authenticated;
      perform public.save_provider_onboarding(provider,'Synthetic maintenance replay fixture, not a live provider.',
        category_ids,array['Cairo'],'[{"weekday":1,"start_minute":480,"end_minute":1080}]');
      set local role postgres;
      document := provider || '/' || replace(gen_random_uuid()::text,'-','') || '.jpg';
      insert into storage.objects(bucket_id,name,owner_id,metadata)
        values('provider-verification',document,provider::text,'{"mimetype":"image/jpeg","size":1}');
      set local role authenticated;
      submitted := public.submit_provider_verification(provider,document,true);
      set local role postgres;
      perform public.review_provider_verification((submitted #>> '{verification,id}')::uuid,'verified',null,'isolated-m9-replay-fixture');
      set local role authenticated;
      perform public.save_provider_rate_card(card,gen_random_uuid(),0,'washing_machine',' cairo ',12500,
        'Synthetic inspection only.','Replacement parts excluded.',
        '[{"scope_code":"washing_machine_drain_service","min_amount_minor":10000,"max_amount_minor":30000}]');
      perform public.publish_provider_rate_card(card,gen_random_uuid(),1);
      perform public.save_provider_rate_card(card,gen_random_uuid(),2,'washing_machine','Cairo',22500,
        'Synthetic revised inspection.','Replacement parts excluded.',
        '[{"scope_code":"washing_machine_pump_replacement","min_amount_minor":20000,"max_amount_minor":50000}]');
      perform public.publish_provider_rate_card(card,gen_random_uuid(),3,365);
      perform public.withdraw_provider_rate_card(card,gen_random_uuid(),4);
      perform set_config('request.jwt.claim.sub',customer::text,true);
      perform public.save_customer_appliance(appliance,gen_random_uuid(),0,'washing_machine','Archived synthetic appliance',
        null,null,date '2020-01-01',date '2021-01-01');
      perform public.archive_customer_appliance(appliance,gen_random_uuid(),1);
      perform public.save_customer_appliance(gen_random_uuid(),gen_random_uuid(),0,'air_conditioner','Active synthetic appliance');
      set local role postgres;
      if (select count(*) from public.provider_rate_versions where card_id = card) <> 2
        or (select count(*) from public.provider_rate_version_scopes s join public.provider_rate_versions v on v.id = s.version_id where v.card_id = card) <> 2
        or (select count(*) from public.customer_appliances where customer_id = customer) <> 2
        or (select count(*) from public.maintenance_operations where owner_id in (provider,customer)) <> 8
        or exists(select 1 from public.maintenance_write_commands) then
        raise exception 'FAIL: populated M9 replay fixtures';
      end if;
    end; $m9_replay$;
  `);
  console.log('PASS M9 populated replay fixtures: active/archived appliances, two immutable versions/scope children, withdrawn head, eight retained operation results.');
}

async function verifyMaintenanceDrift(client, migration) {
  for (const [label, ddl] of [
    ['extra column', 'alter table public.provider_rate_versions add column unauthorized_terms text'],
    ['extra permissive policy', 'create policy unauthorized_rate_access on public.provider_rate_cards for all to public using(true) with check(true)'],
    ['weakened price constraint', 'alter table public.provider_rate_version_scopes drop constraint provider_rate_version_scopes_price_check; alter table public.provider_rate_version_scopes add constraint provider_rate_version_scopes_price_check check(true)'],
    ['missing owner FK', 'alter table public.customer_appliances drop constraint customer_appliances_customer_id_fkey'],
  ]) {
    const before = await snapshot(client);
    await client.query('begin');
    try {
      await client.query(ddl);
      let rejected;
      try { await client.query(migration.source); } catch (error) { rejected = error; }
      assert(rejected, `M9 whole-file replay must reject ${label}`);
      assert.equal(rejected.code, 'P0001', label);
      assert.equal(rejected.message, 'maintenance.errors.invalid', label);
    } finally {
      await client.query('rollback');
    }
    assert.deepEqual(await snapshot(client), before, `M9 ${label} rejection preserves every stored row`);
    console.log(`PASS M9 whole-file drift rejection: ${label}, no committed changes.`);
  }
}

async function verifyInspectionDrift(client, migration) {
  for (const [label, ddl] of [
    ['extra offer column', 'alter table public.inspection_offers add column unauthorized_terms text'],
    ['permissive presence policy', 'create policy unauthorized_presence on public.provider_inspection_presence for select to public using(true)'],
    ['weakened capacity binding', 'alter table public.provider_work_capacity drop constraint provider_work_capacity_binding_check; alter table public.provider_work_capacity add constraint provider_work_capacity_binding_check check(true)'],
    ['missing request owner FK', 'alter table public.inspection_requests drop constraint inspection_requests_customer_id_fkey'],
    ['disabled inspection guard', 'alter table public.inspection_offers disable trigger salahly_inspection_record_guard'],
  ]) {
    const before = await snapshot(client);
    await client.query('begin');
    try {
      await client.query(ddl);
      await assert.rejects(client.query(migration.source), (error) => error.code === 'P0001' && error.message === 'dispatch.errors.unavailable');
    } finally {
      await client.query('rollback');
    }
    assert.deepEqual(await snapshot(client), before, `Phase2 ${label} rejection preserves all rows`);
    console.log(`PASS Phase2 whole-file drift rejection: ${label}, no committed changes.`);
  }
}

async function verifyFraudConcurrency(observer, connect, lockEvents) {
  const customer = randomUUID();
  await observer.query(`insert into auth.users(id,aud,role,email,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
    values($1,'authenticated','authenticated',$2,'{}','{"role":"customer","full_name":"Synthetic scan race"}',now(),now())`,
  [customer, `${customer}@example.invalid`]);
  await observer.query(`insert into public.service_requests(id,customer_id,category_id,category_name_en,category_name_ar,
    category_icon_key,title,description,city,address,created_at,consented_at)
    select gen_random_uuid(),$1,c.id,c.name_en,c.name_ar,c.icon_key,'Test repair','Synthetic scan race','Cairo',
      'Test address',timestamptz '2019-01-01 12:00+00',timestamptz '2019-01-01 12:00+00'
    from public.service_categories c cross join generate_series(1,5) where c.slug='plumbing'`, [customer]);

  const [first, second] = await Promise.all([connect('fraud-first'), connect('fraud-retry')]);
  const scan = "select public.scan_fraud_signals(timestamptz '2019-01-01 12:00+00') as added";
  try {
    await first.query('begin');
    await first.query('set local role service_role');
    assert.equal((await first.query(scan)).rows[0].added, 1);
    await second.query('set role service_role');
    const waiting = once(lockEvents, 'waiting', { signal: AbortSignal.timeout(10000) });
    const retry = second.query(scan);
    const [pid] = await Promise.race([waiting, retry.then(() => { throw new Error('scan retry did not wait for the first insert'); })]);
    assert.equal(pid, second.processID);
    assert.deepEqual((await observer.query('select pg_blocking_pids($1) as pids', [pid])).rows[0].pids, [first.processID]);
    await first.query('commit');
    assert.equal((await retry).rows[0].added, 0);
  } finally {
    await first.end();
    await second.end();
  }
  // Keep the dismissal in the disposable database for the populated migration replay digest.
  assert.equal((await observer.query('update salahly_private.fraud_flags set dismissed_at=clock_timestamp() where customer_id=$1', [customer])).rowCount, 1);
  console.log('PASS overlapping service-role scans created one flag; dismissal retained for replay.');
}

async function main() {
  const { values } = parseArgs({ options: {
    deps: { type: 'string' },
    through: { type: 'string', default: 'photo-upload' },
    suite: { type: 'string', multiple: true },
    concurrency: { type: 'boolean', default: false },
    verbose: { type: 'boolean', default: false },
    help: { type: 'boolean', default: false },
  } });
  if (values.help) {
    console.log('Usage: node supabase/tests/run_local.mjs --deps <external npm prefix> [--through m6|m7|m8|m9|m10|m11|m12|ai|reputation|fraud|photo-upload] [--suite <filename> ...] [--concurrency] [--verbose]');
    console.log('External-only setup: npm install --prefix <external npm prefix> --ignore-scripts --no-audit --no-fund embedded-postgres@18.7.0-beta.19 pg@8.23.1');
    console.log('Default: request photo upload fix + ordered migration replay, all thirteen rollback suites in both phases.');
    console.log('--through m6/m7/m8 preserves the earlier three/four/five-migration prefixes.');
    console.log('--suite explicitly selects a subset of the known rollback suites; omitted means all.');
    console.log('--concurrency additionally commits synthetic fixtures inside the disposable local database.');
    console.log('No remote connection or existing-cluster mode. PostgreSQL children stop before exit.');
    return;
  }
  assert(values.deps, '--deps must name the external npm installation prefix');
  assert(['m6', 'm7', 'm8', 'm9', 'm10', 'm11', 'm12', 'ai', 'reputation', 'fraud', 'photo-upload', 'security'].includes(values.through), 'Unknown --through milestone; see --help');
  assert(!values.concurrency || values.through !== 'm6', '--concurrency requires M7 or later');
  const count = { m6: 3, m7: 4, m8: 5, m9: 6, m10: 7, m11: 8, m12: 9, ai: 10, reputation: 11, fraud: 12, 'photo-upload': 13, security: 17 }[values.through];
  const availableSuites = suites.slice(0, count);
  if (values.suite) {
    assert.equal(new Set(values.suite).size, values.suite.length, 'duplicate --suite argument');
    assert(values.suite.every((name) => availableSuites.some(([known]) => known === name)), 'unknown --suite argument');
    console.log(`EXPLICIT SUITE SUBSET: ${values.suite.join(', ')}`);
  }
  // Read complete files once. A missing selected milestone is never silently skipped.
  const migrationFiles = await Promise.all(migrations.slice(0, count >= 8 ? count + 1 : count).map(async (name) => ({
    name, source: await readFile(path.join(testDirectory, '..', 'migrations', name), 'utf8'),
  })));
  const suiteFiles = await Promise.all(availableSuites.filter(([name]) => !values.suite || values.suite.includes(name)).map(async ([name, finalNotice]) => ({
    name, finalNotice, source: await readFile(path.join(testDirectory, name), 'utf8'),
  })));
  const externalRequire = createRequire(path.join(path.resolve(values.deps), 'package.json'));
  const { Client } = externalRequire('pg');
  const platform = process.platform === 'win32' ? 'windows' : process.platform;
  const binaries = await import(pathToFileURL(externalRequire.resolve(`@embedded-postgres/${platform}-${process.arch}`)).href);
  const tempRoot = path.join(tmpdir(), 'kilo');
  assert((await stat(tempRoot)).isDirectory(), 'The existing OS temp/kilo parent is required');
  const runDirectory = await mkdtemp(path.join(tempRoot, 'salahly-sql-'));
  const dataDirectory = path.join(runDirectory, 'data');
  const passwordFile = path.join(runDirectory, 'init-password');
  const logPath = path.join(runDirectory, 'postgres.log');
  const log = createWriteStream(logPath);
  const lockEvents = new EventEmitter();
  const password = randomBytes(32).toString('hex');
  const port = await availablePort();
  const environment = { ...process.env, TEMP: runDirectory, TMP: runDirectory, TMPDIR: runDirectory, LC_MESSAGES: 'C' };
  // Do not inherit connection/service configuration from a developer shell.
  for (const key of Object.keys(environment)) if (/^PG/i.test(key)) delete environment[key];
  let postmaster;
  let postmasterExit;
  let administrator;
  const clients = new Set();
  const database = `salahly_verify_${randomUUID().replaceAll('-', '')}`;
  let databaseCreated = false;
  const cleanupErrors = [];

  const execute = (executable, args) => new Promise((resolve, reject) => {
    const child = spawn(executable, args, { env: environment, windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] });
    child.stdout.on('data', (chunk) => log.write(chunk));
    child.stderr.on('data', (chunk) => log.write(chunk));
    child.once('error', reject);
    child.once('close', (code) => code === 0 ? resolve() : reject(new Error(`${path.basename(executable)} exited ${code}; see ${logPath}`)));
  });

  const connect = async (name, target = database) => {
    const client = new Client({
      host: '127.0.0.1', port, user: 'postgres', password, database: target,
      ssl: false, application_name: `salahly-local-${name}`, connectionTimeoutMillis: 10000,
      options: '-c timezone=UTC -c client_min_messages=notice',
      statement_timeout: 30000, lock_timeout: 15000, idle_in_transaction_session_timeout: 30000,
    });
    clients.add(client);
    client.on('error', (error) => console.error(`PostgreSQL client ${name}: ${error.message}`));
    client.once('end', () => clients.delete(client));
    await client.connect();
    return client;
  };

  try {
    await writeFile(passwordFile, `${password}\n`, { mode: 0o600, flag: 'wx' });
    await execute(binaries.initdb, [
      '-D', dataDirectory, '-U', 'postgres', `--pwfile=${passwordFile}`,
      '--auth=scram-sha-256', '--encoding=UTF8', '--locale=C',
    ]);
    await rm(passwordFile);
    await new Promise((resolve, reject) => {
      postmaster = spawn(binaries.postgres, [
        '-D', dataDirectory, '-h', '127.0.0.1', '-p', String(port),
        '-c', 'unix_socket_directories=', '-c', 'log_line_prefix=salahly-pg[%p] ',
        '-c', 'log_lock_waits=on', '-c', 'deadlock_timeout=50ms',
      ], { env: environment, windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] });
      postmasterExit = new Promise((done) => postmaster.once('close', done));
      let pending = '';
      const onData = (chunk) => {
        log.write(chunk);
        pending += chunk.toString();
        const lines = pending.split('\n');
        pending = lines.pop();
        for (const line of lines) {
          if (line.includes('database system is ready to accept connections')) resolve();
          const match = /salahly-pg\[(\d+)\].*still waiting for/.exec(line);
          if (match) lockEvents.emit('waiting', Number(match[1]));
        }
      };
      postmaster.stdout.on('data', onData);
      postmaster.stderr.on('data', onData);
      postmaster.once('error', reject);
      postmaster.once('close', (code) => reject(new Error(`PostgreSQL exited ${code}; see ${logPath}`)));
    });
    administrator = await connect('administrator', 'postgres');
    const { rows: [version] } = await administrator.query('select version() as version, host(inet_server_addr()) as host');
    assert.equal(version.host, '127.0.0.1');
    console.log(`LOCAL ${version.version}; port ${port}; native independent connections`);
    await administrator.query(`create database ${identifier(database)}`);
    databaseCreated = true;
    const client = await connect('suites');
    await runSql(client, bootstrap, 'Supabase-shaped bootstrap', null, values.verbose);
    const results = [];
    let preserved;
    let races = 0;
    let inspectionLegacy;
    const inspection = count >= 7 ? await import('./inspection_dispatch_concurrency.mjs') : null;
    for (const phase of ['fresh', 'rerun']) {
      for (const [index, migration] of migrationFiles.entries()) {
        if (inspection && phase === 'fresh' && index === 6) inspectionLegacy = await inspection.seedInspectionLegacyFixtures(client);
        await runSql(client, migration.source, `${phase}/${migration.name}`, null, values.verbose);
        if (inspection && phase === 'fresh' && index === 6) await inspection.verifyInspectionLegacyInstallation(client, inspectionLegacy);
        if (inspection && phase === 'rerun' && index === 3) await inspection.verifyInspectionOldWriterGate(client, inspectionLegacy);
      }
      if (preserved) {
        assert.deepEqual(await snapshot(client), preserved, 'ordered migration replay must preserve every stored row');
        console.log('PASS rerun: all stored rows unchanged');
      }
      for (const suite of suiteFiles) {
        const before = await snapshot(client);
        const passes = await runSql(client, suite.source, `${phase}/${suite.name}`, suite.finalNotice, values.verbose);
        assert.deepEqual(await snapshot(client), before, `${suite.name}: rollback must restore all stored rows`);
        results.push({ phase, suite: suite.name, passes });
      }
      if (phase === 'fresh') {
        if (values.concurrency) {
          const { runConcurrency } = await import('./quotes_and_jobs_concurrency.mjs');
          races = await runConcurrency({ connect, lockEvents, observer: client });
          if (count >= 5) {
            // Reuse ONLY the committed synthetic M7 actors in this new database.
            // The existing digest now proves populated M8/config replay too.
            await client.query(`
              do $m8_replay$ declare fixture record; begin
                for fixture in select skill.user_id, skill.category_id from public.provider_skills skill
                  join public.service_categories category on category.id = skill.category_id where category.slug like 'm7_race_%' loop
                  perform pg_catalog.set_config('request.jwt.claim.sub', fixture.user_id::text, true);
                  set local role authenticated;
                  perform public.save_provider_matching_profile(true, 30.04, 31.24,
                    pg_catalog.jsonb_build_object(fixture.category_id::text, 4), 0, true);
                  set local role postgres;
                end loop;
                perform salahly_private.configure_matching_rules(1, 7, 5, 3, 2, 25, 8);
                if (select count(*) from public.provider_matching_profiles) <> 2
                  or not exists (select 1 from public.matching_rules where revision = 2 and distance_weight = 7
                    and rating_weight = 5 and availability_weight = 3 and experience_weight = 2
                    and distance_scale_km = 25 and experience_cap_years = 8) then
                  raise exception 'FAIL: populated M8 replay fixtures';
                end if;
              end; $m8_replay$;
            `);
            console.log('PASS M8 populated replay fixtures: two consented profiles and non-default versioned rules.');
          }
        }
        if (count >= 6) {
          await retainMaintenanceFixtures(client);
          await verifyMaintenanceDrift(client, migrationFiles[5]);
          if (values.concurrency) {
            const { runMaintenanceConcurrency } = await import('./maintenance_foundation_concurrency.mjs');
            races += await runMaintenanceConcurrency({ connect, lockEvents, observer: client });
          }
        }
        if (inspection) {
          if (values.concurrency) races += await inspection.runInspectionConcurrency({ connect, lockEvents, observer: client, legacy: inspectionLegacy });
          await inspection.retainInspectionFixtures(client);
          await verifyInspectionDrift(client, migrationFiles[6]);
        }
        if (values.concurrency && count >= 10) {
          const { runAiQuotaConcurrency } = await import('../functions/ai-diagnose/quota_concurrency.mjs');
          races += await runAiQuotaConcurrency({ connect });
          const customerId = randomUUID();
          await client.query(`
            insert into auth.users(id,aud,role,email,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
            values($1,'authenticated','authenticated',$2,'{}','{"full_name":"TEST AI quota replay","role":"customer"}',now(),now())
          `, [customerId, `${customerId}@example.invalid`]);
          for (let attempt = 0; attempt < 3; attempt++) {
            const { rows: [quota] } = await client.query('select public.consume_ai_assistance_quota($1) as allowed', [customerId]);
            assert.equal(quota.allowed, true, 'populate AI quota replay fixture');
          }
          console.log('PASS AI populated replay fixture: consumed counters and window timestamps retained for ordered rerun.');
        }
        if (values.concurrency && count >= 12) {
          await verifyFraudConcurrency(client, connect, lockEvents);
          races++;
        }
        preserved = await snapshot(client);
      }
    }
    console.log(`SUMMARY: ${migrationFiles.length} fresh migrations + ${migrationFiles.length} ordered reruns; ${results.length} rollback suite runs; ${results.reduce((sum, result) => sum + result.passes, 0)} PASS notices; ${races} deterministic concurrency schedules.`);
    console.log('LIMITS: SQL/JWT-GUC/Storage-metadata simulation only; not hosted Auth, PostgREST, uploaded bytes, signed URLs, or HTTP concurrency.');
  } finally {
    for (const client of [...clients].filter((client) => client !== administrator)) {
      try { await client.end(); } catch (error) { cleanupErrors.push(error); }
    }
    if (administrator) {
      if (databaseCreated) {
        try { await administrator.query(`drop database ${identifier(database)} with (force)`); }
        catch (error) { cleanupErrors.push(error); }
      }
      try { await administrator.end(); } catch (error) { cleanupErrors.push(error); }
    }
    if (postmaster?.pid && postmaster.exitCode === null) {
      try {
        await execute(binaries.pg_ctl, ['-D', dataDirectory, '-m', 'fast', '-w', '-t', '15', 'stop']);
      } catch (error) {
        cleanupErrors.push(error);
        if (process.platform === 'win32') await execute('taskkill', ['/pid', String(postmaster.pid), '/t', '/f']);
        else postmaster.kill('SIGKILL');
      }
      await postmasterExit;
    }
    try {
      await rm(passwordFile, { force: true });
      await rm(dataDirectory, { recursive: true, force: true });
    } catch (error) { cleanupErrors.push(error); }
    await new Promise((resolve) => log.end(resolve));
    console.log(`CLEANUP: ${cleanupErrors.length ? 'failed (see errors)' : 'isolated database/cluster removed; PostgreSQL stopped'}. Diagnostic log: ${logPath}`);
    if (cleanupErrors.length) throw new AggregateError(cleanupErrors, 'Local PostgreSQL cleanup failed');
  }
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
