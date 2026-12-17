import assert from 'node:assert/strict';

// A TEST email or pinned project ref alone does not isolate an ordinary dispatch wave.
export async function assertFixtureUsersOnly(listPage, tag, { allowEmpty = false } = {}) {
  assert(typeof tag === 'string' && tag.length > 0);
  for (let page = 1; page <= 100; page++) {
    const { users } = await listPage(page);
    assert(Array.isArray(users) && (allowEmpty || page > 1 || users.length > 0), 'Expected a provisioned test project.');
    if (users.length === 0) return;
    assert(users.every(u => u.app_metadata?.salahly_test_fixture === tag),
      'This project contains non-fixture accounts. No walkthrough was started; use the existing shared visit or local demo.');
  }
  throw new Error('Cannot establish fixture-only membership within the scan bound.');
}

export async function prepareInspectionExample({ rpc, customer, technician, stage, requestId, applianceId, rateId, op }) {
  assert(['history', 'incoming', 'fee'].includes(stage));
  const summary = `TEST ONLY washer inspection walkthrough (${stage})`;
  const findRequest = view => view.requests.find(r => r.id === requestId);
  const findOffers = view => view.offers.filter(o => o.request_id === requestId);
  let view = await rpc(customer, 'get_inspection_dispatch_state');
  const existing = findRequest(view);
  if (existing) {
    assert(existing.customer_id === customer.id && existing.appliance_id === applianceId && existing.summary === summary,
      'Walkthrough identity mismatch. Existing work was not changed.');
    if (stage !== 'history') return existing.status; // Retrying never restarts a real timer.
    const visit = view.visits.find(v => v.request_id === requestId && v.provider_id === technician.id);
    if (visit?.status === 'cancelled') return 'cancelled visit (already seeded)';
    if (visit?.status === 'confirmed') {
      // Resume only this dedicated history fixture if interrupted after approval.
      view = await rpc(customer, 'cancel_inspection_request', { p_request_id: requestId, p_operation_id: op('cancel') });
      assert(view.visits.some(v => v.id === visit.id && v.status === 'cancelled'));
      return 'cancelled visit';
    }
    throw new Error('This history fixture was interrupted or used. It was not overwritten. Finish any open search, then use a new --run-id.');
  }
  assert(!view.requests.some(r => ['searching', 'awaiting_fee', 'needs_retry'].includes(r.status)),
    'The test customer already has an open search. Finish it in the app before creating another example.');
  const provider = await rpc(technician, 'get_inspection_dispatch_state');
  assert(!provider.presence?.online && !provider.visits.some(v => v.status === 'confirmed') &&
    !provider.offers.some(o => ['pending','reserved'].includes(o.status)), 'The test technician is already online or busy.');
  const jobs = await rpc(technician, 'get_service_jobs', { p_limit: 50 });
  assert(!jobs.has_more && !jobs.items.some(j => ['selected','on_the_way','in_progress'].includes(j.status)), 'Cannot establish that the test technician is free of active repair work.');
  const appliances = await rpc(customer, 'get_customer_appliances');
  assert(appliances.items.some(a => a.id === applianceId && a.customer_id === customer.id && a.appliance_type === 'washing_machine' && a.label === 'TEST Laundry washer'),
    'The seeded test washer is missing.');
  const rates = await rpc(technician, 'get_provider_rate_profile');
  const rate = rates.cards.find(r => r.id === rateId);
  assert(rate?.is_active && rate.provider_id === technician.id && rate.city === 'Cairo' && rate.appliance_type === 'washing_machine' &&
    rate.published_version?.inclusions.startsWith('TEST ONLY') && Date.parse(rate.published_version.valid_until) > Date.parse(view.server_time) + 120000,
    'A current published TEST washer rate is required; do not extend an expired rate silently.');

  let keepTransient = false;
  try {
    await rpc(technician, 'set_inspection_availability', { p_online: true, p_latitude: 30.041, p_longitude: 31.24, p_consent: true, p_operation_id: op('online') });
    view = await rpc(customer, 'submit_inspection_request', { p_request_id: requestId, p_operation_id: op('submit'), p_input: {
      appliance_id: applianceId, summary, description: 'TEST ONLY: sample washer makes a noise on the spin cycle. No real visit requested.',
      city: 'Cairo', address: 'TEST ONLY fictional workshop, unit 3, Cairo', latitude: 30.05, longitude: 31.25,
      location_consent: true, disclosure_consent: true,
    } });
    const offers = findOffers(view);
    assert(offers.length === 1 && offers[0].provider_id === technician.id && offers[0].status === 'pending' &&
      offers[0].rate_version_id === rate.published_version.id, 'Expected one pending invitation to the test technician.');
    const offer = offers[0];
    if (stage === 'incoming') {
      const inbox = await rpc(technician, 'get_inspection_dispatch_state');
      assert(inbox.offers.some(o => o.id === offer.id && o.status === 'pending'), 'The provider has no live invitation.');
      keepTransient = true;
      return 'pending technician offer (30-second wave)';
    }
    const response = await rpc(technician, 'respond_inspection_offer', { p_offer_id: offer.id, p_accept: true, p_operation_id: op('respond') });
    assert(response.offers.some(o => o.id === offer.id && o.status === 'reserved'), 'The server did not reserve the offer.');
    if (stage === 'fee') {
      view = await rpc(customer, 'get_inspection_dispatch_state');
      assert(findRequest(view)?.status === 'awaiting_fee' && findRequest(view).candidate_offer_id === offer.id,
        'The customer has no live fee approval.');
      keepTransient = true;
      return 'waiting for customer fee approval (up to 90 seconds)';
    }
    view = await rpc(customer, 'approve_inspection_fee', { p_request_id: requestId, p_offer_id: offer.id, p_operation_id: op('approve') });
    const booked = view.visits.find(v => v.request_id === requestId && v.offer_id === offer.id && v.provider_id === technician.id);
    assert(booked?.status === 'confirmed', 'No fixture booking was confirmed.');
    view = await rpc(customer, 'cancel_inspection_request', { p_request_id: requestId, p_operation_id: op('cancel') });
    assert(view.visits.some(v => v.id === booked.id && v.status === 'cancelled'));
    return 'cancelled visit with an accepted offer on record';
  } catch (error) {
    // A timeout can happen after a commit. Reconcile before cleaning up and
    // never cancel a different search, or a visit a tester has already booked.
    const current = findRequest(await rpc(customer, 'get_inspection_dispatch_state'));
    if (current?.customer_id === customer.id && current.appliance_id === applianceId && current.summary === summary &&
        ['searching', 'awaiting_fee', 'needs_retry'].includes(current.status)) {
      await rpc(customer, 'cancel_inspection_request', { p_request_id: requestId, p_operation_id: op('cleanup') });
    }
    throw error;
  } finally {
    // A live example gets one normal presence window; no polling or keepalive.
    if (!keepTransient) await rpc(technician, 'set_inspection_availability', {
      p_online: false, p_latitude: null, p_longitude: null, p_consent: false, p_operation_id: op('offline'),
    });
  }
}
