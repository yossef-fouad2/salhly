#!/usr/bin/env node
// Explicitly synthetic hosted fixtures. Never run the SQL test bootstrap remotely.
// Admin keys stay in this process; all application writes use owner HTTP sessions.
import assert from 'node:assert/strict';
import { createHash, randomBytes, randomUUID } from 'node:crypto';
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseArgs } from 'node:util';
import { deflateSync } from 'node:zlib';
import { assertFixtureUsersOnly, prepareInspectionExample } from './inspection_walkthrough.mjs';

const target = 'uqhykebllzrwmjddbnlg';
const fixtureTag = 'salahly-hosted-test-v1';
const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const statePath = path.join(root, 'supabase/.temp/hosted-test-accounts.json');
const { values } = parseArgs({ options: {
  'project-ref': { type: 'string' },
  'confirm-test-data': { type: 'boolean', default: false },
  'configure-app': { type: 'boolean', default: false },
  walkthrough: { type: 'string' },
  'run-id': { type: 'string' },
  verify: { type: 'boolean', default: false },
  help: { type: 'boolean', default: false },
} });
if (values.help) {
  console.log('Set SUPABASE_SERVICE_ROLE_KEY and SUPABASE_ANON_KEY locally, then run:');
  console.log(`node supabase/scripts/seed_hosted_test.mjs --project-ref ${target} --confirm-test-data`);
  console.log('Add --verify to check existing fixtures without recreating them.');
  console.log('--walkthrough status reports what the existing customer and technicians can open. Only the public key is needed.');
  console.log('--walkthrough history|incoming|fee --confirm-test-data prepares a washer example in a fixture-only project.');
  console.log('Use --run-id <UUID> to name an example; retry with the same stage and ID to avoid starting another timer.');
  console.log('Add --configure-app to write only the target public URL/key and APP_MODE=live to the ignored .env after checks pass.');
  process.exit(0);
}
assert.equal(values['project-ref'], target, 'Explicit authorized project ref required.');
const walkthrough = values.walkthrough;
if (walkthrough !== undefined) {
  assert(['status', 'history', 'incoming', 'fee'].includes(walkthrough), 'Unknown walkthrough stage.');
  assert(!values.verify && !values['configure-app'], 'Walkthrough cannot be combined with baseline flags.');
}
if (values['run-id'] !== undefined) {
  assert(['history', 'incoming', 'fee'].includes(walkthrough) && /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(values['run-id']), 'A v4 UUID is required for a walkthrough run ID.');
}
assert(values.verify || walkthrough === 'status' || values['confirm-test-data'], 'Explicit synthetic test-data confirmation required.');
const base = `https://${target}.supabase.co`;
const adminKey = process.env.SUPABASE_SERVICE_ROLE_KEY;
const publicKey = process.env.SUPABASE_ANON_KEY;
assert(publicKey, 'SUPABASE_ANON_KEY is required in the local environment.');
assert(values.verify || walkthrough === 'status' || adminKey, 'SUPABASE_SERVICE_ROLE_KEY is required locally; never put it in Flutter .env.');

function id(label) {
  const bytes = createHash('sha256').update(`${fixtureTag}:${target}:${label}`).digest().subarray(0, 16);
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  const hex = bytes.toString('hex');
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
}
async function request(route, { token, method = 'GET', body, raw, admin = false } = {}) {
  const response = await fetch(`${base}${route}`, {
    method,
    headers: {
      apikey: admin ? adminKey : publicKey,
      Authorization: `Bearer ${token ?? (admin ? adminKey : publicKey)}`,
      ...(raw ? { 'Content-Type': 'image/png', 'x-upsert': 'false' }
        : { 'Content-Type': 'application/json' }),
      Prefer: 'return=representation',
    },
    body: raw ?? (body === undefined ? undefined : JSON.stringify(body)),
    signal: AbortSignal.timeout(30000),
  });
  const text = await response.text();
  let data;
  try { data = JSON.parse(text); } catch { data = null; }
if (!response.ok) {
    // Never echo error bodies, request payloads, keys, passwords or JWTs.
    const code = data?.code ?? data?.error_code ?? 'http_error';
    const error = new Error(`${method} ${route.split('?')[0]} failed (${response.status}, ${code}).`);
    error.status = response.status;
    throw error;
  }
  return data;
}
const rpc = (actor, name, body = {}) => request(`/rest/v1/rpc/${name}`, {
  method: 'POST', token: actor.token, body,
});
let state;
try {
  state = JSON.parse(await readFile(statePath, 'utf8'));
  assert.equal(state.projectRef, target);
  assert.equal(state.fixtureTag, fixtureTag);
} catch (error) {
  if (error.code !== 'ENOENT') throw error;
  assert(!values.verify && !walkthrough, 'Seed state does not exist; seed first.');
  state = { projectRef: target, fixtureTag, accounts: {} };
}
async function saveState() {
  await mkdir(path.dirname(statePath), { recursive: true });
  await writeFile(statePath, `${JSON.stringify(state, null, 2)}\n`, { mode: 0o600 });
}
const specs = [
  ['customer', 'customer', 'TEST Customer'],
  ['privacy', 'customer', 'TEST Privacy Customer'],
  ['washer1', 'provider', 'TEST Washer One'],
  ['washer2', 'provider', 'TEST Washer Two'],
  ['ac1', 'provider', 'TEST AC One'],
  ['ac2', 'provider', 'TEST AC Two'],
  ['plumber', 'provider', 'TEST Plumbing Provider'],
  ['pending', 'provider', 'TEST Unverified Provider'],
];
async function account([label, role, name]) {
  let saved = state.accounts[label];
  if (!saved) {
    assert(!values.verify && !walkthrough, `Missing local credentials for ${label}.`);
    saved = state.accounts[label] = {
      email: `salahly-test-${label}@example.test`,
      password: `Test!${randomBytes(18).toString('base64url')}9a`,
    };
    await saveState();
  }
  assert.equal(saved.email, `salahly-test-${label}@example.test`, 'Unexpected fixture login.');
  if (!saved.id && !values.verify && !walkthrough) {
    // Paginate to detect collisions, never replace an existing user's password.
    let existing;
    for (let page = 1; ; page++) {
      const listed = await request(`/auth/v1/admin/users?page=${page}&per_page=100`, { admin: true });
      const users = listed.users ?? [];
      existing = users.find(user => user.email?.toLowerCase() === saved.email);
      if (existing || users.length < 100) break;
      assert(page < 100, 'Too many existing accounts; refusing an unbounded scan.');
    }
    if (existing) {
      assert.equal(existing.app_metadata?.salahly_test_fixture, fixtureTag,
        'Existing email is not owned by this test seed; refusing modification.');
      saved.id = existing.id;
    } else {
      const created = await request('/auth/v1/admin/users', {
        admin: true, method: 'POST', body: {
          email: saved.email, password: saved.password, email_confirm: true,
          user_metadata: { full_name: name, role },
          app_metadata: { salahly_test_fixture: fixtureTag },
        },
      });
      saved.id = created.id ?? created.user?.id;
      assert(saved.id, 'Auth account creation returned no ID.');
    }
    await saveState();
  }
  const session = await request('/auth/v1/token?grant_type=password', {
    method: 'POST', body: { email: saved.email, password: saved.password },
  });
  assert.equal(session.user.id, saved.id);
  assert.equal(session.user.app_metadata?.salahly_test_fixture, fixtureTag);
  const actor = { ...saved, label, role, token: session.access_token };
  const profiles = await request('/rest/v1/profiles?select=id,full_name,role', { token: actor.token });
  assert.equal(profiles.length, 1, 'Profile RLS must return the account owner only.');
  assert.equal(profiles[0].id, saved.id);
  assert.equal(profiles[0].role, role);
  assert(profiles[0].full_name.startsWith('TEST '));
  const notifications = await request('/rest/v1/notifications?select=id,user_id', { token: actor.token });
  assert(notifications.length >= 1 && notifications.every(item => item.user_id === actor.id));
  console.log(`Authenticated ${label}: correct role, own profile and notifications.`);
  return actor;
}

// A real, small decodable PNG spelling TEST ONLY, not a forged qualification.
function testImage() {
  const glyphs = {
    T: ['11111', '00100', '00100', '00100', '00100', '00100', '00100'],
    E: ['11111', '10000', '10000', '11110', '10000', '10000', '11111'],
    S: ['01111', '10000', '10000', '01110', '00001', '00001', '11110'],
    O: ['01110', '10001', '10001', '10001', '10001', '10001', '01110'],
    N: ['10001', '11001', '11001', '10101', '10011', '10011', '10001'],
    L: ['10000', '10000', '10000', '10000', '10000', '10000', '11111'],
    Y: ['10001', '10001', '01010', '00100', '00100', '00100', '00100'],
  };
  const width = 280, height = 64, scale = 4;
  const scan = Buffer.alloc(height * (width * 3 + 1), 255);
  for (let y = 0; y < height; y++) scan[y * (width * 3 + 1)] = 0;
  [...'TEST ONLY'].forEach((char, index) => {
    for (let y = 0; y < 7; y++) for (let x = 0; x < 5; x++) {
      if (glyphs[char]?.[y][x] !== '1') continue;
      for (let dy = 0; dy < scale; dy++) for (let dx = 0; dx < scale; dx++) {
        const at = (16 + y * scale + dy) * (width * 3 + 1) + 1
          + (12 + index * 28 + x * scale + dx) * 3;
        scan[at] = 180; scan[at + 1] = 0; scan[at + 2] = 0;
      }
    }
  });
  const chunk = (type, data) => {
    const bytes = Buffer.concat([Buffer.from(type), data]);
    let crc = 0xffffffff;
    for (const byte of bytes) {
      crc ^= byte;
      for (let bit = 0; bit < 8; bit++) crc = (crc >>> 1) ^ (0xedb88320 & -(crc & 1));
    }
    const length = Buffer.alloc(4), checksum = Buffer.alloc(4);
    length.writeUInt32BE(data.length); checksum.writeUInt32BE((crc ^ 0xffffffff) >>> 0);
    return Buffer.concat([length, bytes, checksum]);
  };
  const header = Buffer.alloc(13);
  header.writeUInt32BE(width); header.writeUInt32BE(height, 4); header[8] = 8; header[9] = 2;
  return Buffer.concat([Buffer.from('89504e470d0a1a0a', 'hex'), chunk('IHDR', header),
    chunk('tEXt', Buffer.from('Description\0SYNTHETIC TEST ONLY. No qualification or real person.')),
    chunk('IDAT', deflateSync(scan)), chunk('IEND', Buffer.alloc(0))]);
}
async function provider(actor, categoryIds, verified) {
  let profile = await rpc(actor, 'get_provider_onboarding', { p_provider_id: actor.id });
  if (profile.bio === '' && !values.verify) {
    profile = await rpc(actor, 'save_provider_onboarding', {
      p_provider_id: actor.id,
      p_bio: 'TEST ONLY synthetic technician for Salahly acceptance testing. No real qualifications, service work or reviews are claimed.',
      p_skill_ids: categoryIds, p_service_areas: ['Cairo', '\u0627\u0644\u0642\u0627\u0647\u0631\u0629'],
      p_availability: Array.from({ length: 7 }, (_, day) => ({ weekday: day + 1, start_minute: 540, end_minute: 1020 })),
    });
  }
  assert(profile.bio.startsWith('TEST ONLY'));
  if (!verified) {
    assert.equal(profile.verification, null, 'Ordinary provider must remain unverified.');
    return;
  }
  if (!profile.verification && !values.verify) {
    const documentPath = `${actor.id}/${id(`document:${actor.label}`).replaceAll('-', '')}.png`;
    let uploaded;
    try {
      const found = await fetch(`${base}/storage/v1/object/authenticated/provider-verification/${documentPath}`, {
        headers: { apikey: publicKey, Authorization: `Bearer ${actor.token}` }, signal: AbortSignal.timeout(30000),
      });
      if (found.ok) {
        assert.deepEqual(Buffer.from(await found.arrayBuffer()), testImage(), 'Existing evidence bytes differ; refusing reuse.');
        uploaded = true;
      } else assert([400, 404].includes(found.status), 'Unexpected existing evidence response.');
    } catch (error) { throw new Error(`Evidence preflight failed for ${actor.label}: ${error.message}`); }
    if (!uploaded) await request(`/storage/v1/object/provider-verification/${documentPath}`, {
      token: actor.token, method: 'POST', raw: testImage(),
    });
    profile = await rpc(actor, 'submit_provider_verification', {
      p_provider_id: actor.id, p_document_path: documentPath, p_consent: true,
    });
  }
  if (profile.verification?.status === 'pending' && !values.verify) {
    // Review precisely the generated TEST ONLY bytes through the real private API.
    const image = await fetch(`${base}/storage/v1/object/authenticated/provider-verification/${profile.verification.document_path}`, {
      headers: { apikey: publicKey, Authorization: `Bearer ${actor.token}` }, signal: AbortSignal.timeout(30000),
    });
    assert(image.ok);
    assert.deepEqual(Buffer.from(await image.arrayBuffer()), testImage());
    profile = await request('/rest/v1/rpc/review_provider_verification', {
      admin: true, method: 'POST', body: {
        p_verification_id: profile.verification.id, p_decision: 'verified',
        p_review_note: 'TEST ONLY: generated TEST ONLY image reviewed for synthetic acceptance fixtures. Not a real credential or qualification.',
        p_reviewer: 'TEST-only-seed-operator',
      },
    });
  }
  assert.equal(profile.verification?.status, 'verified');
  assert(profile.verification.review_note.startsWith('TEST ONLY:'));
  const matching = await rpc(actor, 'get_provider_matching_profile');
  if (!matching.discoverable && !values.verify) await rpc(actor, 'save_provider_matching_profile', {
    p_discoverable: true, p_latitude: 30.04, p_longitude: 31.24,
    p_experience_years: Object.fromEntries(categoryIds.map(category => [category, 4])),
    p_expected_revision: matching.revision, p_consent: true,
  });
}
async function rate(actor, type, fee, scopeRates) {
  const cardId = id(`rate:${actor.label}:${type}`);
  let profile = await rpc(actor, 'get_provider_rate_profile');
  let card = profile.cards.find(item => item.id === cardId);
  if (!card && !values.verify) {
    card = (await rpc(actor, 'save_provider_rate_card', {
      p_id: cardId, p_operation_id: id(`save:${cardId}`), p_expected_revision: 0,
      p_appliance_type: type, p_city: 'Cairo', p_inspection_fee_minor: fee,
      p_inclusions: 'TEST ONLY synthetic labor prices for the explicitly selected scope.',
      p_exclusions: 'TEST ONLY. Parts and additional work excluded; no payment or real market rate implied.',
      p_scope_rates: scopeRates,
    })).item;
  }
  assert(card, 'Missing fixture rate card.');
  if (!card.is_active && !values.verify) card = (await rpc(actor, 'publish_provider_rate_card', {
    p_id: cardId, p_operation_id: id(`publish:${cardId}`), p_expected_revision: card.revision, p_valid_days: 30,
  })).item;
  assert(card.is_active, 'Fixture rate is not published.');
}
async function appliance(actor, type, label) {
  const applianceId = id(`appliance:${label}`);
  const owned = await rpc(actor, 'get_customer_appliances');
  if (!owned.items.some(item => item.id === applianceId)) {
    assert(!values.verify, 'Missing fixture appliance.');
    await rpc(actor, 'save_customer_appliance', {
      p_id: applianceId, p_operation_id: id(`save:${applianceId}`), p_expected_revision: 0,
      p_appliance_type: type, p_label: `TEST ${label}`,
      p_brand: 'TEST Brand', p_model: 'Synthetic model', p_installed_on: null, p_last_serviced_on: null,
    });
  }
  return applianceId;
}
async function serviceRequest(actor, category, label, applianceId = null) {
  const requestId = id(`request:${label}`);
  const owned = await request(`/rest/v1/service_requests?select=id,status&id=eq.${requestId}`, { token: actor.token });
  if (!owned.length) {
    assert(!values.verify, 'Missing fixture request.');
    await rpc(actor, 'submit_service_request', {
      p_request_id: requestId, p_category_id: category, p_title: `TEST ${label}`,
      p_description: `TEST ONLY synthetic ${label.toLowerCase()} issue for testing the app. No real service is requested.`,
      p_city: 'Cairo', p_address: 'TEST ONLY - fictional building 10, sample street, Cairo',
      p_preferred_at: null, p_photos: [], p_consent: true, p_appliance_id: applianceId,
    });
  }
  if (!values.verify) await rpc(actor, 'publish_request_listing', {
    p_request_id: requestId, p_summary: `TEST ONLY ${label}: synthetic issue, no real work requested.`, p_city: 'Cairo', p_consent: true,
  });
  return requestId;
}
async function quote(actor, requestId, amount) {
  if (values.verify) return;
  return rpc(actor, 'save_provider_quote', {
    p_request_id: requestId, p_amount_minor: amount, p_currency: 'EGP', p_duration_minutes: 60,
    p_notes: 'TEST ONLY synthetic offer. No real work, qualifications, payment or review implied.', p_expected_revision: 0,
  });
}
async function forbidden(action, description, codes = [400, 401, 403, 404]) {
  try { await action(); } catch (error) {
    assert(codes.includes(error.status), `${description}: unexpected status.`);
    return;
  }
  throw new Error(`${description}: unexpectedly permitted.`);
}

async function inspection(customer, technician, applianceId) {
  const requestId = id('inspection:TEST AC inspection');
  let dashboard = await rpc(customer, 'get_inspection_dispatch_state');
  let existing = dashboard.requests.find(item => item.id === requestId);
  if (!existing && !values.verify) {
    await rpc(technician, 'set_inspection_availability', {
      p_online: true, p_latitude: 30.04, p_longitude: 31.24, p_consent: true,
      p_operation_id: id('inspection:online'),
    });
    dashboard = await rpc(customer, 'submit_inspection_request', {
      p_request_id: requestId, p_operation_id: id('inspection:submit'), p_input: {
        appliance_id: applianceId, summary: 'TEST ONLY synthetic AC inspection',
        description: 'TEST ONLY fictional inspection details. No real inspection or service work requested.',
        city: 'Cairo', address: 'TEST ONLY fictional sample building 20, Cairo',
        latitude: 30.04, longitude: 31.24, location_consent: true, disclosure_consent: true,
      },
    });
    existing = dashboard.requests.find(item => item.id === requestId);
  }
  assert(existing, 'Missing TEST inspection request.');
  if (!dashboard.visits.some(item => item.request_id === requestId) && !values.verify) {
    const offer = dashboard.offers.find(item => item.request_id === requestId && item.provider_id === technician.id);
    assert(offer, 'Missing current TEST inspection offer; no synthetic replacement is created.');
    await rpc(technician, 'respond_inspection_offer', {
      p_offer_id: offer.id, p_accept: true, p_operation_id: id('inspection:respond'),
    });
    await rpc(customer, 'approve_inspection_fee', {
      p_request_id: requestId, p_offer_id: offer.id, p_operation_id: id('inspection:approve'),
    });
    await rpc(technician, 'set_inspection_availability', {
      p_online: false, p_latitude: null, p_longitude: null, p_consent: false,
      p_operation_id: id('inspection:offline'),
    });
    dashboard = await rpc(customer, 'get_inspection_dispatch_state');
  }
  const visit = dashboard.visits.find(item => item.request_id === requestId);
  assert(visit, 'Missing TEST inspection visit.');
  const providerState = await rpc(technician, 'get_inspection_dispatch_state');
  assert(providerState.visits.some(item => item.id === visit.id));
  return requestId;
}

async function configureApp() {
  if (!values['configure-app']) return;
  assert(!adminKey || publicKey !== adminKey, 'Cannot put an admin key in the app.');
  const claims = JSON.parse(Buffer.from(publicKey.split('.')[1] ?? '', 'base64url').toString('utf8'));
  assert.equal(claims.role, 'anon', 'Flutter requires a public anon key.');
  assert.equal(claims.ref, target, 'Public key belongs to a different project.');
  const envPath = path.join(root, '.env');
  let text = '';
  try { text = await readFile(envPath, 'utf8'); }
  catch (error) { if (error.code !== 'ENOENT') throw error; }
  const newline = text.includes('\r\n') ? '\r\n' : '\n';
  for (const [key, value] of Object.entries({ APP_MODE: 'live', SUPABASE_URL: base, SUPABASE_ANON_KEY: publicKey })) {
    const pattern = new RegExp(`^${key}=.*$`, 'gm');
    text = pattern.test(text) ? text.replace(pattern, `${key}=${value}`)
      : `${text}${text && !text.endsWith('\n') ? newline : ''}${key}=${value}${newline}`;
  }
  await writeFile(envPath, text, { mode: 0o600 });
  const saved = await readFile(envPath, 'utf8');
  assert(/^APP_MODE=live\r?$/m.test(saved));
  assert(saved.includes(`SUPABASE_URL=${base}`));
  assert(saved.includes(`SUPABASE_ANON_KEY=${publicKey}`));
  console.log(`App configuration verified: APP_MODE=live, project ${target}, public anon key only.`);
}

async function main() {
  if (!values.verify && walkthrough !== 'status') {
    // Dispatch ranks all eligible technicians, not just the ones in our manifest.
    await assertFixtureUsersOnly(page => request(`/auth/v1/admin/users?page=${page}&per_page=100`, { admin: true }), fixtureTag, { allowEmpty: !walkthrough });
  }
  if (walkthrough) {
    const [customer, washer, ac] = await Promise.all(['customer', 'washer1', 'ac2'].map(label => account(specs.find(spec => spec[0] === label))));
    if (walkthrough !== 'status') {
      const runId = values['run-id'] ?? (walkthrough === 'history' ? 'history-v1' : randomUUID());
      if (walkthrough !== 'history') console.log(`Walkthrough run ID: ${runId} (reuse with the same stage to inspect, not renew).`);
      const result = await prepareInspectionExample({ rpc, customer, technician: washer, stage: walkthrough,
        requestId: id(`inspection-walkthrough:${walkthrough}:${runId}`), applianceId: id('appliance:Laundry washer'),
        rateId: id('rate:washer1:washing_machine'), op: name => id(`inspection-walkthrough:${walkthrough}:${runId}:${name}`) });
      console.log(`Washer example: ${result}. No payment or completed inspection is implied.`);
    }
    const views = {};
    for (const actor of [customer, washer, ac]) {
      const view = await rpc(actor, 'get_inspection_dispatch_state');
      views[actor.label] = view;
      const mine = view.offers.filter(row => row.provider_id === actor.id);
      assert(view.requests.every(row => row.customer_id === actor.id));
      assert(view.visits.every(row => row.customer_id === actor.id || row.provider_id === actor.id));
      if (actor.role === 'provider') assert.equal(mine.length, view.offers.length);
      console.log(`${actor.label}: ${view.requests.length} inspection requests; ${view.offers.length} offer records; ${view.visits.filter(v => v.status === 'confirmed').length} confirmed and ${view.visits.filter(v => v.status === 'cancelled').length} cancelled visits.`);
    }
    const book = await rpc(customer, 'get_customer_quotes', { p_request_id: id('request:Washer drain problem') });
    console.log(`Customer's TEST washer repair: ${book.quotes.filter(q => q.status === 'pending').length} pending quotes.`);
    const shared = views.customer.visits.find(v => v.request_id === id('inspection:TEST AC inspection') && v.provider_id === ac.id);
    if (shared) {
      assert(views.ac2.visits.some(v => v.id === shared.id && v.offer_id === shared.offer_id && v.status === shared.status && v.fee_minor === shared.fee_minor));
      assert(views.ac2.offers.some(o => o.id === shared.offer_id && o.status === 'accepted'));
      console.log(`Same AC visit and accepted offer verified from both accounts: ${shared.status}, EGP ${(shared.fee_minor / 100).toFixed(2)}.`);
    } else console.log('The baseline shared AC inspection is missing.');
    return;
  }
  const actors = {};
  for (const spec of specs) actors[spec[0]] = await account(spec);
  const customer = actors.customer;
  const categories = await request('/rest/v1/service_categories?select=id,slug&is_active=eq.true', { token: customer.token });
  assert.equal(categories.length, 6, 'Expected the foundation taxonomy.');
  const category = Object.fromEntries(categories.map(item => [item.slug, item.id]));
  for (const label of ['washer1', 'washer2', 'ac1', 'ac2', 'plumber', 'pending']) {
    const skill = label.startsWith('washer') ? category.appliance_repair
      : label.startsWith('ac') ? category.air_conditioning : category.plumbing;
    await provider(actors[label], [skill], label !== 'pending');
  }
  for (const [index, label] of ['washer1', 'washer2', 'ac1', 'ac2'].entries()) {
    const washer = label.startsWith('washer');
    const offset = (index % 2) * 2500;
    await rate(actors[label], washer ? 'washing_machine' : 'air_conditioner', 20000 + offset, [
      { scope_code: washer ? 'washing_machine_drain_service' : 'air_conditioner_cleaning', min_amount_minor: (washer ? 25000 : 30000) + offset, max_amount_minor: (washer ? 45000 : 50000) + offset },
      { scope_code: washer ? 'washing_machine_pump_replacement' : 'air_conditioner_fan_repair', min_amount_minor: (washer ? 55000 : 60000) + offset, max_amount_minor: (washer ? 95000 : 100000) + offset },
    ]);
  }
  const washer = await appliance(customer, 'washing_machine', 'Laundry washer');
  const ac = await appliance(customer, 'air_conditioner', 'Living room AC');
  const washerRequest = await serviceRequest(customer, category.appliance_repair, 'Washer drain problem', washer);
  const acRequest = await serviceRequest(customer, category.air_conditioning, 'AC cooling problem', ac);
  const plumbing = await serviceRequest(customer, category.plumbing, 'Kitchen plumbing inspection');
  await quote(actors.washer1, washerRequest, 35000);
  await quote(actors.washer2, washerRequest, 42500);
  await quote(actors.ac1, acRequest, 40000);
  await quote(actors.ac2, acRequest, 47500);
  await quote(actors.plumber, plumbing, 30000);

  // Use a distinct request for a synthetic booking; retain open comparison examples.
  const bookedId = id('request:Booked washer service');
  const bookedRows = await request(`/rest/v1/service_requests?select=id&id=eq.${bookedId}`, { token: customer.token });
  let book = bookedRows.length ? await rpc(customer, 'get_customer_quotes', { p_request_id: bookedId }) : null;
  if (!book?.job && !values.verify) {
    await serviceRequest(customer, category.appliance_repair, 'Booked washer service', washer);
    const offered = await quote(actors.washer1, bookedId, 37500);
    const job = await rpc(customer, 'accept_provider_quote', { p_quote_id: offered.id, p_expected_revision: offered.revision, p_consent: true });
    await rpc(actors.washer1, 'transition_service_job', { p_job_id: job.id, p_expected_status: 'selected', p_status: 'in_progress' });
    await rpc(actors.washer1, 'transition_service_job', { p_job_id: job.id, p_expected_status: 'in_progress', p_status: 'awaiting_confirmation' });
  }
  book = await rpc(customer, 'get_customer_quotes', { p_request_id: bookedId });
  assert(book.job && book.job.provider_id === actors.washer1.id, 'Missing TEST booking.');
  const inspectionId = await inspection(customer, actors.ac2, ac);
  const preview = await rpc(customer, 'preview_grounded_estimate', {
    p_category_id: category.appliance_repair, p_appliance_type: 'washing_machine', p_city: 'Cairo', p_scope_code: 'washing_machine_drain_service',
  });
  assert.equal(preview.sources.length, 2);
  assert.equal(preview.min_amount_minor, 25000);
  assert.equal(preview.max_amount_minor, 47500);
  const acPreview = await rpc(customer, 'preview_grounded_estimate', {
    p_category_id: category.air_conditioning, p_appliance_type: 'air_conditioner', p_city: 'Cairo', p_scope_code: 'air_conditioner_cleaning',
  });
  assert.equal(acPreview.sources.length, 2);
  assert.equal(acPreview.min_amount_minor, 30000);
  assert.equal(acPreview.max_amount_minor, 52500);
  const foreign = await rpc(actors.privacy, 'get_customer_appliances');
  assert.deepEqual(foreign.items, []);
  assert.deepEqual(await request(`/rest/v1/service_requests?select=id&id=eq.${washerRequest}`, { token: actors.privacy.token }), []);
  assert.deepEqual(await request(`/rest/v1/service_requests?select=id&id=eq.${washerRequest}`, { token: actors.washer2.token }), []);
  assert.equal(await rpc(actors.privacy, 'get_service_request', { p_request_id: washerRequest }), null,
    'Foreign request RPC must return no private data.');
  await forbidden(() => rpc(actors.washer2, 'get_provider_onboarding', { p_provider_id: actors.washer1.id }), 'Foreign onboarding RPC');
  await forbidden(() => rpc(actors.pending, 'save_provider_quote', {
    p_request_id: plumbing, p_amount_minor: 10000, p_currency: 'EGP', p_duration_minutes: 60,
    p_notes: 'TEST denied attempt', p_expected_revision: 0,
  }), 'Unverified provider eligibility');
  const evidence = (await rpc(actors.washer1, 'get_provider_onboarding', { p_provider_id: actors.washer1.id })).verification.document_path;
  for (const token of [undefined, actors.privacy.token, actors.washer2.token]) {
    const denied = await fetch(`${base}/storage/v1/object/authenticated/provider-verification/${evidence}`, {
      headers: { apikey: publicKey, Authorization: `Bearer ${token ?? publicKey}` }, signal: AbortSignal.timeout(30000),
    });
    assert(!denied.ok, 'Foreign/anonymous evidence access must fail.');
    await denied.body?.cancel();
  }
  const dispatch = await rpc(customer, 'get_inspection_dispatch_state');
  assert(Array.isArray(dispatch.requests) && Array.isArray(dispatch.visits));
  const unrelatedDispatch = await rpc(actors.privacy, 'get_inspection_dispatch_state');
  assert(!unrelatedDispatch.requests.some(item => item.id === inspectionId));
  assert(!unrelatedDispatch.visits.some(item => item.request_id === inspectionId));
  await configureApp();
  console.log('PASS hosted Auth, owner RPCs, private evidence, cross-account privacy, eligibility and published estimates.');
  console.log('Synthetic fixtures: 8 accounts, 5 TEST-reviewed providers, 1 unverified provider, 2 appliances, 4 rates, 4 service requests, 6 quotes, 1 ordinary booking, 1 inspection visit.');
  console.log(`Test credentials are local only: ${statePath}`);
  console.log('Inspection providers must explicitly go online in-app; presence expires after 60 seconds.');
  console.log('No SMTP, device UI, payment, AI or full concurrency acceptance is claimed.');
}
main().catch(error => {
  console.error(error.message);
  process.exitCode = 1;
});
