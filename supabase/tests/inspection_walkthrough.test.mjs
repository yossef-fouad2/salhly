import assert from 'node:assert/strict';
import test from 'node:test';
import { assertFixtureUsersOnly, prepareInspectionExample } from '../scripts/inspection_walkthrough.mjs';

test('checks server-controlled fixture membership on every page before dispatch', async () => {
  const tagged = { app_metadata: { salahly_test_fixture: 'test-tag' } };
  const pages = [];
  await assertFixtureUsersOnly(async page => {
    pages.push(page);
    return { users: page === 1 ? Array(100).fill(tagged) : page === 2 ? [tagged] : [] };
  }, 'test-tag');
  assert.deepEqual(pages, [1, 2, 3]);
  await assert.rejects(assertFixtureUsersOnly(async page => ({
    users: page === 1 ? [tagged] : [{ user_metadata: tagged.app_metadata }],
  }), 'test-tag'), /non-fixture accounts/);
  await assert.rejects(assertFixtureUsersOnly(async () => ({}), 'test-tag'));
  await assert.rejects(assertFixtureUsersOnly(async () => ({ users: [] }), 'test-tag'));
  await assertFixtureUsersOnly(async () => ({ users: [] }), 'test-tag', { allowEmpty: true });
});

function fixture() {
  const customer = { id: 'sample-customer' }, technician = { id: 'sample-washer' };
  const data = { requests: [], offers: [], visits: [], online: false, extraOffer: false, busy: false, validUntil: '2026-12-19T00:00:00Z' };
  const writes = [];
  const view = actor => ({ server_time: '2026-11-27T10:00:00Z', requests: actor === customer ? data.requests : [],
    offers: data.offers.filter(o => actor === customer || o.provider_id === actor.id), visits: data.visits,
    presence: actor === technician ? { online: data.online } : null });
  async function rpc(actor, name, args) {
    switch (name) {
      case 'get_inspection_dispatch_state': return view(actor);
      case 'get_service_jobs': assert.equal(actor, technician); return { items: data.busy ? [{ status:'on_the_way' }] : [], has_more:false };
      case 'get_customer_appliances': assert.equal(actor, customer); return { items:[{ id:'washer', customer_id:customer.id, appliance_type:'washing_machine', label:'TEST Laundry washer' }] };
      case 'get_provider_rate_profile': assert.equal(actor, technician); return { cards:[{ id:'rate', provider_id:technician.id, is_active:true, city:'Cairo', appliance_type:'washing_machine',
        published_version:{ id:'version', inclusions:'TEST ONLY synthetic', valid_until:data.validUntil } }] };
    }
    writes.push(name);
    assert(args.p_operation_id);
    if (name === 'set_inspection_availability') {
      assert.equal(actor, technician); data.online = args.p_online;
    } else if (name === 'submit_inspection_request') {
      assert.equal(actor, customer); assert.equal(data.online, true);
      data.requests.push({ id:args.p_request_id, customer_id:customer.id, ...args.p_input, status:'searching' });
      data.offers.push({ id:'offer', request_id:args.p_request_id, provider_id:technician.id, rate_version_id:'version', status:'pending' });
      if (data.extraOffer) data.offers.push({ ...data.offers[0], id:'another', provider_id:'other-fixture' });
    } else if (name === 'respond_inspection_offer') {
      assert.equal(actor,technician); assert.equal(args.p_offer_id,'offer'); assert.equal(args.p_accept,true);
      data.offers[0].status='reserved'; data.requests[0].status='awaiting_fee'; data.requests[0].candidate_offer_id='offer';
    } else if (name === 'approve_inspection_fee') {
      assert.equal(actor,customer); assert.equal(args.p_offer_id,'offer'); assert.equal(data.offers[0].status,'reserved');
      data.offers[0].status='accepted'; data.requests[0].status='confirmed';
      data.visits.push({ id:'visit', request_id:args.p_request_id, offer_id:'offer', provider_id:technician.id, status:'confirmed' });
    } else if (name === 'cancel_inspection_request') {
      assert.equal(actor,customer); assert.equal(args.p_request_id,'example'); data.requests[0].status='cancelled';
      for (const visit of data.visits) visit.status='cancelled';
    } else assert.fail(`Unexpected mutation: ${name}`);
    return view(actor);
  }
  return { data, writes, run: stage => prepareInspectionExample({ customer, technician, stage, rpc,
    requestId:'example', applianceId:'washer', rateId:'rate', op:label=>`operation-${label}` }) };
}

test('durable history records both owner actions, releases capacity and is not recreated on replay', async () => {
  const f = fixture();
  await f.run('history');
  assert.deepEqual(f.writes, ['set_inspection_availability','submit_inspection_request','respond_inspection_offer',
    'approve_inspection_fee','cancel_inspection_request','set_inspection_availability']);
  assert.equal(f.data.online,false); assert.equal(f.data.offers[0].status,'accepted');
  assert.equal(f.data.visits[0].status,'cancelled');
  f.writes.length=0;
  await f.run('history'); assert.deepEqual(f.writes,[]);
});

for (const [stage,status] of [['incoming','pending'],['fee','reserved']]) {
  test(`${stage} stops at the actionable stage without booking or renewing on retry`, async () => {
    const f=fixture(); await f.run(stage);
    assert.equal(f.data.visits.length,0); assert.equal(f.data.offers[0].status,status);
    f.data.requests[0].status='needs_retry'; f.data.offers[0].status='expired'; f.writes.length=0;
    assert.equal(await f.run(stage),'needs_retry'); assert.deepEqual(f.writes,[]);
  });
}

test('refuses to displace an active search or busy provider or silently renew a stale rate', async () => {
  for (const overrides of [{ requests:[{id:'different', status:'needs_retry'}] }, {online:true}, {busy:true},
    {validUntil:'2026-10-01T00:00:00Z'}, {visits:[{status:'confirmed'}]}, {offers:[{provider_id:'sample-washer',status:'reserved'}]}]) {
    const f=fixture(); Object.assign(f.data,overrides);
    await assert.rejects(f.run('incoming')); assert.deepEqual(f.writes,[]);
  }
});

test('an unexpected recipient aborts before fee approval and closes only this example', async () => {
  const f=fixture(); f.data.extraOffer=true;
  await assert.rejects(f.run('history'), /one pending invitation/);
  assert.equal(f.data.requests[0].status,'cancelled'); assert.equal(f.data.online,false);
  assert(!f.writes.includes('respond_inspection_offer')); assert(!f.writes.includes('approve_inspection_fee'));
});
