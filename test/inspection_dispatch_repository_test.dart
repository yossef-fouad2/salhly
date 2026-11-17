import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:salahly/src/data/models/auth_session.dart';
import 'package:salahly/src/data/models/inspection_dispatch.dart';
import 'package:salahly/src/data/models/maintenance.dart';
import 'package:salahly/src/data/models/marketplace.dart';
import 'package:salahly/src/data/models/matching.dart';
import 'package:salahly/src/data/models/service_category.dart';
import 'package:salahly/src/data/models/service_request.dart';
import 'package:salahly/src/data/models/user_model.dart';
import 'package:salahly/src/data/repositories/catalog_repository.dart';
import 'package:salahly/src/data/repositories/demo_inspection_dispatch_store.dart';
import 'package:salahly/src/data/repositories/demo_maintenance_store.dart';
import 'package:salahly/src/data/repositories/demo_marketplace_store.dart';
import 'package:salahly/src/data/repositories/inspection_dispatch_repository.dart';
import 'package:salahly/src/data/repositories/marketplace_repository.dart';
import 'package:salahly/src/data/repositories/service_request_repository.dart';
import 'package:salahly/src/utils/typedefs.dart';

import 'maintenance_fixtures.dart' as fixture;
import 'marketplace_fixtures.dart' as market_fixture;
import 'matching_fixtures.dart' as shared;

const _washer = 'demo-washer-one';
const _otherWasher = 'demo-washer-two';
const _point = DispatchPoint(latitude: 30.041234, longitude: 31.235678);
final _requestId = fixture.id(900);

void main() {
  group('Transactional demo inspection dispatch', () {
    late _Harness h;
    setUp(() => h = _Harness());
    tearDown(() => h.close());

    test('default stores stay transaction-empty, sample points require explicit opt-in', () async {
      final state = await fixture.success(
        h.repo.loadState(userId: fixture.customerId),
      );
      expect(state.requests, isEmpty);
      expect(state.offers, isEmpty);
      expect(state.visits, isEmpty);
      expect(state.presence, isNull);
      expect(h.store.presence, isEmpty);
      expect(h.market.jobs, isEmpty);
      await fixture.failure(
        h.repo.enableSampleProviders(
          userId: fixture.customerId,
          consent: false,
        ),
        'dispatch.errors.consent',
      );
      expect(h.store.presence, isEmpty);
      final noMatch = await h.submit();
      expect(noMatch.requests.single.status, InspectionRequestStatus.noMatch);
      expect(noMatch.requests.single.wave, 1);
      expect(noMatch.offers, isEmpty);
      expect(noMatch.visits, isEmpty);
      await h.samples();
      expect(h.store.presence, hasLength(4));
      expect(h.store.offers, isEmpty);
      final retry = await h.submit(id: fixture.id(901));
      expect(retry.requests.last.status, InspectionRequestStatus.searching);
      expect(retry.offers, hasLength(2));
      expect(
        retry.offers.every(
          (offer) =>
              offer.fee.isSample && offer.providerName.startsWith('Sample '),
        ),
        isTrue,
      );
      expect(
        retry.offers.every(
          (offer) => offer.fee.inclusions.contains('SYNTHETIC SAMPLE'),
        ),
        isTrue,
      );
      expect(retry.presence, isNull);
    });

    test('prototype busy technician stays busy; awaiting confirmation is physically free', () async {
      final market = DemoMarketplaceStore.prototype(now: h.clock);
      final maintenance = DemoMaintenanceStore(
        marketplace: market,
        now: h.clock,
      );
      maintenance.appliances[fixture.applianceId] = CustomerAppliance.fromJson(
        fixture.applianceJson(),
      );
      final repo = InspectionDispatchRepository(
        authRepository: h.auth,
        maintenanceStore: maintenance,
        marketplaceStore: market,
        now: () => h.clock,
      );
      addTearDown(repo.dispose);
      final jobs = Map<String, ServiceJob>.of(market.jobs);
      expect(market.canAcquireCapacity(_washer, h.clock), isFalse);
      expect(
        market.canAcquireCapacity(
          DemoMarketplaceStore.sampleProviderId,
          h.clock,
        ),
        isTrue,
      );
      await fixture.success(
        repo.enableSampleProviders(userId: fixture.customerId, consent: true),
      );
      final state = await fixture.success(
        repo.submit(_draft(), userId: fixture.customerId),
      );
      expect(state.offers.map((offer) => offer.providerId), [_otherWasher]);
      expect(market.jobs, jobs);
      expect(
        market.jobs.values
            .where((job) => job.providerId == _washer)
            .single
            .status,
        JobStatus.onTheWay,
      );
    });

    test('appliances are owner-checked, archived appliances and a second active search fail', () async {
      final foreign = h.actor(fixture.otherCustomer);
      await fixture.failure(
        foreign.repo.submit(_draft(), userId: fixture.otherId),
        'dispatch.errors.appliance',
      );
      expect(h.store.requests, isEmpty);
      await h.samples();
      await h.submit();
      await fixture.failure(
        h.repo.submit(_draft(id: fixture.id(905)), userId: fixture.customerId),
        'dispatch.errors.active_search',
      );
      expect(h.store.requests, hasLength(1));
      final replay = await fixture.success(
        h.repo.submit(_draft(), userId: fixture.customerId),
      );
      expect(replay.requests, hasLength(1));
      expect(replay.offers, hasLength(2));
      await fixture.failure(
        h.repo.submit(
          _draft(summary: 'A different reviewed problem'),
          userId: fixture.customerId,
        ),
        'dispatch.errors.conflict',
      );
      await fixture.success(
        h.repo.cancel(_requestId, userId: fixture.customerId),
      );
      h.maintenance.appliances[fixture.applianceId] =
          CustomerAppliance.fromJson(
            fixture.applianceJson(archivedAt: h.clock, updatedAt: h.clock),
          );
      await fixture.failure(
        h.repo.submit(_draft(id: fixture.id(905)), userId: fixture.customerId),
        'dispatch.errors.appliance',
      );
    });

    test('one simultaneous responder reserves; only exact customer approval creates a visit', () async {
      await h.samples();
      final submitted = await h.submit();
      final first = h.actor(_provider(_washer));
      final second = h.actor(_provider(_otherWasher));
      final firstOffer = submitted.offers.singleWhere(
        (offer) => offer.providerId == _washer,
      );
      final secondOffer = submitted.offers.singleWhere(
        (offer) => offer.providerId == _otherWasher,
      );
      final pending = await fixture.success(
        first.repo.loadState(userId: _washer),
      );
      expect(pending.requests, isEmpty);
      expect(pending.visits, isEmpty);
      expect(pending.offers, [firstOffer]);
      final beforeJson = jsonEncode(pending.toJson());
      expect(beforeJson, isNot(contains(_draft().address)));
      expect(beforeJson, isNot(contains(_draft().description)));
      final results = await Future.wait([
        first.repo.respond(firstOffer.id, userId: _washer, accept: true),
        second.repo.respond(secondOffer.id, userId: _otherWasher, accept: true),
      ]);
      expect(results.where((result) => result.isRight()), hasLength(1));
      expect(h.store.visits, isEmpty);
      expect(h.market.capacityClaims, hasLength(1));
      final awaiting = await fixture.success(
        h.repo.loadState(userId: fixture.customerId),
      );
      final reserved = awaiting.offers.singleWhere(
        (offer) => offer.status == InspectionOfferStatus.reserved,
      );
      expect(awaiting.requests.single.candidateOfferId, reserved.id);
      expect(
        reserved.reservationUntil!.difference(h.clock),
        const Duration(seconds: 90),
      );
      expect(
        awaiting.offers.singleWhere((offer) => offer.id != reserved.id).status,
        InspectionOfferStatus.lost,
      );
      final original = submitted.offers.singleWhere(
        (offer) => offer.id == reserved.id,
      );
      expect(reserved.fee, original.fee);
      final confirmed = await fixture.success(
        h.repo.approve(
          _requestId,
          userId: fixture.customerId,
          offerId: reserved.id,
          operationId: fixture.id(906),
        ),
      );
      final visit = confirmed.visits.single;
      expect(visit.status, InspectionVisitStatus.confirmed);
      expect(visit.fee, original.fee);
      expect(visit.claimToken, reserved.claimToken);
      expect(visit.address, _draft().address);
      expect(
        h.market.capacityClaims.values.single.source,
        DemoCapacitySource.inspectionVisit,
      );
      final provider = visit.providerId == _washer ? first : second;
      final disclosed = await fixture.success(
        provider.repo.loadState(userId: visit.providerId),
      );
      expect(disclosed.requests, isEmpty);
      expect(disclosed.visits.single.address, _draft().address);
      expect(
        disclosed.visits.single.toJson().keys,
        isNot(contains('latitude')),
      );
    });

    test('stable receipts and late same-action retries never book, renew, or overwrite a newer claim', () async {
      await h.samples();
      await h.submit();
      final provider = h.actor(_provider(_washer));
      final offer = h.store.offers.values.singleWhere(
        (offer) => offer.providerId == _washer,
      );
      final responseOp = fixture.id(910);
      await fixture.success(
        provider.repo.respond(
          offer.id,
          userId: _washer,
          accept: true,
          operationId: responseOp,
        ),
      );
      final lease = h.store.offers[offer.id]!.reservationUntil;
      final confirmOp = fixture.id(911);
      final confirmed = await fixture.success(
        h.repo.approve(
          _requestId,
          userId: fixture.customerId,
          offerId: offer.id,
          operationId: confirmOp,
        ),
      );
      await fixture.success(
        h.repo.cancel(_requestId, userId: fixture.customerId),
      );
      await h.samples();
      await h.submit(id: fixture.id(912));
      final next = h.store.offers.values.singleWhere(
        (item) =>
            item.requestId == fixture.id(912) && item.providerId == _washer,
      );
      await fixture.success(
        provider.repo.respond(next.id, userId: _washer, accept: true),
      );
      final claim = h.market.capacityClaims[_washer]!;
      provider.auth.change(
        AuthSession(user: _provider(_washer, role: UserRole.customer)),
      );
      h.auth.change(
        const AuthSession(
          user: AppUser(
            id: fixture.customerId,
            email: 'customer@example.test',
            name: 'Customer',
            role: UserRole.provider,
          ),
        ),
      );
      h.clock = h.clock.add(const Duration(seconds: 20));
      await fixture.success(
        provider.repo.respond(
          offer.id,
          userId: _washer,
          accept: true,
          operationId: responseOp,
        ),
      );
      await fixture.success(
        provider.repo.respond(offer.id, userId: _washer, accept: true),
      );
      final replay = await fixture.success(
        h.repo.approve(
          _requestId,
          userId: fixture.customerId,
          offerId: offer.id,
          operationId: confirmOp,
        ),
      );
      await fixture.success(
        h.repo.approve(
          _requestId,
          userId: fixture.customerId,
          offerId: offer.id,
        ),
      );
      await fixture.success(
        h.repo.cancel(_requestId, userId: fixture.customerId),
      );
      expect(replay.visits.single.id, confirmed.visits.single.id);
      expect(replay.visits.single.status, InspectionVisitStatus.cancelled);
      expect(h.market.capacityClaims[_washer], same(claim));
      expect(h.store.offers[offer.id]!.reservationUntil, lease);
      expect(h.store.visits, hasLength(1));
      await fixture.failure(
        provider.repo.respond(
          offer.id,
          userId: _washer,
          accept: false,
          operationId: responseOp,
        ),
        'dispatch.errors.conflict',
      );
    });

    test('fee refusal releases only its reservation and requires explicit Find Another', () async {
      await h.samples();
      final initial = await h.submit();
      await fixture.success(
        h.repo.simulateResponse(_requestId, userId: fixture.customerId),
      );
      final reserved = h.store.offers.values.singleWhere(
        (offer) => offer.status == InspectionOfferStatus.reserved,
      );
      final declined = await fixture.success(
        h.repo.decline(
          _requestId,
          userId: fixture.customerId,
          offerId: reserved.id,
        ),
      );
      expect(
        declined.requests.single.status,
        InspectionRequestStatus.needsRetry,
      );
      expect(h.market.capacityClaims, isEmpty);
      expect(h.store.offers, hasLength(initial.offers.length));
      await fixture.success(h.repo.loadState(userId: fixture.customerId));
      expect(h.store.offers, hasLength(initial.offers.length));
      final advanced = await fixture.success(
        h.repo.advance(_requestId, userId: fixture.customerId),
      );
      final next = advanced.offers
          .where((offer) => offer.status == InspectionOfferStatus.pending)
          .single;
      expect(next.wave, 2);
      expect(next.providerId, isNot(reserved.providerId));
      expect(
        next.id,
        isNot(
          initial.offers
              .singleWhere((offer) => offer.providerId == next.providerId)
              .id,
        ),
      );
      await fixture.success(
        h.repo.simulateResponse(_requestId, userId: fixture.customerId),
      );
      await fixture.success(
        h.repo.decline(
          _requestId,
          userId: fixture.customerId,
          offerId: next.id,
        ),
      );
      final noMatch = await fixture.success(
        h.repo.advance(_requestId, userId: fixture.customerId),
      );
      expect(noMatch.requests.single.status, InspectionRequestStatus.noMatch);
      expect(noMatch.visits, isEmpty);
    });

    test('waves contain at most three offers and stop after three 30-second windows', () async {
      h.addProviders(10);
      var state = await h.submit();
      for (var wave = 1; wave <= 3; wave++) {
        expect(state.requests.single.wave, wave);
        expect(
          state.offers.where((offer) => offer.pendingAt(h.clock)),
          hasLength(3),
        );
        expect(
          state.offers.last.expiresAt.difference(h.clock),
          const Duration(seconds: 30),
        );
        h.clock = h.clock.add(const Duration(seconds: 30));
        final expired = await fixture.success(
          h.repo.loadState(userId: fixture.customerId),
        );
        expect(
          expired.offers.where(
            (offer) => offer.status == InspectionOfferStatus.pending,
          ),
          isEmpty,
        );
        expect(h.store.offers, hasLength(wave * 3));
        state = await fixture.success(
          h.repo.advance(_requestId, userId: fixture.customerId),
        );
      }
      expect(state.requests.single.status, InspectionRequestStatus.noMatch);
      expect(state.offers, hasLength(9));
      expect(
        state.offers.map((offer) => offer.providerId).toSet(),
        hasLength(9),
      );
      expect(h.market.capacityClaims, isEmpty);
      expect(h.store.visits, isEmpty);
    });

    test('a stale heartbeat fails closed even when the customer lease is unexpired', () async {
      await h.samples();
      h.clock = h.clock.add(const Duration(seconds: 60));
      final state = await h.submit();
      expect(state.offers, hasLength(2));
      final provider = h.actor(_provider(_washer));
      final offer = state.offers.singleWhere(
        (offer) => offer.providerId == _washer,
      );
      await fixture.success(
        provider.repo.respond(offer.id, userId: _washer, accept: true),
      );
      h.clock = h.clock.add(const Duration(microseconds: 1));
      final expired = await fixture.success(
        h.repo.approve(
          _requestId,
          userId: fixture.customerId,
          offerId: offer.id,
        ),
      );
      expect(
        expired.requests.single.status,
        InspectionRequestStatus.needsRetry,
      );
      expect(h.store.offers[offer.id]!.status, InspectionOfferStatus.expired);
      expect(h.market.capacityClaims, isEmpty);
      expect(h.store.visits, isEmpty);
      await fixture.success(
        provider.repo.setAvailability(
          userId: _washer,
          online: true,
          point: _point,
          consent: true,
        ),
      );
      await fixture.success(
        h.repo.approve(
          _requestId,
          userId: fixture.customerId,
          offerId: offer.id,
        ),
      );
      expect(h.store.visits, isEmpty);
      await h.samples();
      await fixture.success(
        h.repo.advance(_requestId, userId: fixture.customerId),
      );
      final next = await fixture.success(
        h.repo.simulateResponse(_requestId, userId: fixture.customerId),
      );
      final nextOffer = next.requests.single.candidateOfferId!;
      expect(nextOffer, isNot(offer.id));
      await fixture.success(
        h.repo.approve(
          _requestId,
          userId: fixture.customerId,
          offerId: nextOffer,
        ),
      );
      expect(h.store.visits, hasLength(1));
    });

    test('offline purges the latest provider point and old availability receipts never renew it', () async {
      final provider = h.actor(_provider(_washer));
      final operation = fixture.id(920);
      final original = await fixture.success(
        provider.repo.setAvailability(
          userId: _washer,
          online: true,
          point: _point,
          consent: true,
          operationId: operation,
        ),
      );
      h.clock = h.clock.add(const Duration(seconds: 10));
      await fixture.success(
        provider.repo.setAvailability(
          userId: _washer,
          online: false,
          consent: false,
        ),
      );
      final replay = await fixture.success(
        provider.repo.setAvailability(
          userId: _washer,
          online: true,
          point: _point,
          consent: true,
          operationId: operation,
        ),
      );
      expect(replay.presence!.online, isFalse);
      expect(replay.presence!.point, isNull);
      expect(replay.presence!.observedAt, isNot(original.presence!.observedAt));
      expect(h.store.presence, hasLength(1));
    });

    for (final change in [
      'withdrawal',
      'publication',
      'verification',
      'role',
      'type',
      'area',
      'category',
    ]) {
      test(
        '$change revocation blocks both reservation and fee approval without changing the snapshot',
        () async {
          await h.samples();
          final state = await h.submit();
          final offer = state.offers.singleWhere(
            (offer) => offer.providerId == _washer,
          );
          final provider = h.actor(_provider(_washer));
          final originalProvider = h.market.providers[_washer]!;
          final card = h.maintenance.cards.values.singleWhere(
            (card) => card.providerId == _washer,
          );
          void revoke() {
            switch (change) {
              case 'withdrawal':
                h.maintenance.cards[card.id] = ProviderRateCard.fromJson({
                  ...card.toJson(),
                  'is_active': false,
                  'revision': card.revision + 1,
                });
              case 'publication':
                final version = ProviderRateVersion.fromJson({
                  ...card.publishedVersion!.toJson(),
                  'id': fixture.id(930),
                  'revision': card.revision + 1,
                  'inspection_fee_minor': 99900,
                });
                h.maintenance.versions[version.id] = version;
                h.maintenance.cards[card.id] = ProviderRateCard.fromJson({
                  ...card.toJson(),
                  'revision': card.revision + 1,
                  'inspection_fee_minor': 99900,
                  'published_version': version.toJson(),
                });
              case 'verification':
                h.market.providers[_washer] = _eligible(verified: false);
              case 'role':
                h.market.providers[_washer] = _eligible(
                  role: UserRole.customer,
                );
              case 'type':
                h.market.providers[_washer] = DemoMarketplaceProvider(
                  skillIds: const ['demo-air-conditioning'],
                  serviceAreas: const ['Cairo'],
                );
              case 'area':
                h.market.providers[_washer] = DemoMarketplaceProvider(
                  skillIds: const ['demo-appliance-repair'],
                  serviceAreas: const ['Giza'],
                );
              case 'category':
                h.catalog.inactive = true;
            }
          }

          revoke();
          await fixture.failure(
            provider.repo.respond(offer.id, userId: _washer, accept: true),
            'dispatch.errors.ineligible',
          );
          expect(h.market.capacityClaims, isEmpty);
          h.market.providers[_washer] = originalProvider;
          h.maintenance.cards[card.id] = card;
          h.catalog.inactive = false;
          await fixture.success(
            provider.repo.respond(offer.id, userId: _washer, accept: true),
          );
          revoke();
          final invalidated = await fixture.success(
            h.repo.approve(
              _requestId,
              userId: fixture.customerId,
              offerId: offer.id,
            ),
          );
          expect(
            invalidated.requests.single.status,
            InspectionRequestStatus.needsRetry,
          );
          expect(
            h.store.offers[offer.id]!.status,
            InspectionOfferStatus.expired,
          );
          expect(h.market.capacityClaims, isEmpty);
          expect(h.store.offers[offer.id]!.fee, offer.fee);
          expect(h.store.visits, isEmpty);
          await fixture.success(
            h.repo.decline(
              _requestId,
              userId: fixture.customerId,
              offerId: offer.id,
            ),
          );
          expect(h.market.capacityClaims, isEmpty);
        },
      );
    }

    test(
      'different searches compete atomically for the same provider slot',
      () async {
        await h.samples();
        await h.submit();
        h.maintenance.appliances[fixture.id(940)] = CustomerAppliance.fromJson(
          fixture.applianceJson(id: fixture.id(940), customer: fixture.otherId),
        );
        final other = h.actor(fixture.otherCustomer);
        await fixture.success(
          other.repo.submit(
            _draft(id: fixture.id(941), appliance: fixture.id(940)),
            userId: fixture.otherId,
          ),
        );
        final offers = h.store.offers.values
            .where((offer) => offer.providerId == _washer)
            .toList();
        final one = h.actor(_provider(_washer));
        final two = h.actor(_provider(_washer));
        final results = await Future.wait([
          one.repo.respond(offers[0].id, userId: _washer, accept: true),
          two.repo.respond(offers[1].id, userId: _washer, accept: true),
        ]);
        expect(results.where((result) => result.isRight()), hasLength(1));
        expect(
          h.store.offers.values.where(
            (offer) => offer.status == InspectionOfferStatus.reserved,
          ),
          hasLength(1),
        );
        expect(h.market.capacityClaims, hasLength(1));
      },
    );

    test('an ordinary acceptance and inspection response cannot both acquire the worker', () async {
      await h.samples();
      final quote = await h.ordinaryQuote();
      await h.submit();
      final provider = h.actor(_provider(_washer));
      final offer = h.store.offers.values.singleWhere(
        (offer) => offer.providerId == _washer,
      );
      final outcomes = await Future.wait([
        h.marketRepo
            .acceptQuote(quote, userId: fixture.customerId, consent: true)
            .then((value) => value.isRight()),
        provider.repo
            .respond(offer.id, userId: _washer, accept: true)
            .then((value) => value.isRight()),
      ]);
      expect(outcomes.where((success) => success), hasLength(1));
      expect(
        h.market.jobs.length +
            h.store.offers.values
                .where(
                  (offer) => offer.status == InspectionOfferStatus.reserved,
                )
                .length,
        1,
      );
      expect(h.market.capacityClaims, hasLength(1));
    });

    test(
      'an inspection reservation blocks ordinary acceptance but not quoting',
      () async {
        await h.samples();
        await h.submit();
        final provider = h.actor(_provider(_washer));
        final offer = h.store.offers.values.singleWhere(
          (offer) => offer.providerId == _washer,
        );
        await fixture.success(
          provider.repo.respond(offer.id, userId: _washer, accept: true),
        );
        final claim = h.market.capacityClaims[_washer];
        final quote = await h.ordinaryQuote();
        expect(quote.status, QuoteStatus.pending);
        await fixture.failure(
          h.marketRepo.acceptQuote(
            quote,
            userId: fixture.customerId,
            consent: true,
          ),
          'marketplace.errors.busy',
        );
        expect(h.market.jobs, isEmpty);
        expect(
          h.market.requests[quote.requestId]!.status,
          ServiceRequestStatus.open,
        );
        expect(h.market.capacityClaims[_washer], same(claim));
        await fixture.success(
          h.repo.decline(
            _requestId,
            userId: fixture.customerId,
            offerId: offer.id,
          ),
        );
        final job = await fixture.success(
          h.marketRepo.acceptQuote(
            quote,
            userId: fixture.customerId,
            consent: true,
          ),
        );
        h.auth.change(
          const AuthSession(
            user: AppUser(
              id: fixture.customerId,
              email: 'customer@example.test',
              name: 'Customer',
              role: UserRole.provider,
            ),
          ),
        );
        h.market.providers[_washer] = _eligible(verified: false);
        expect(
          await fixture.success(
            h.marketRepo.acceptQuote(
              quote,
              userId: fixture.customerId,
              consent: true,
            ),
          ),
          job,
        );
      },
    );

    test('provider refusal is not a booking and does not silently open another wave', () async {
      await h.samples();
      final state = await h.submit();
      final provider = h.actor(_provider(_washer));
      final offer = state.offers.singleWhere(
        (offer) => offer.providerId == _washer,
      );
      await fixture.success(
        provider.repo.respond(offer.id, userId: _washer, accept: false),
      );
      expect(h.store.offers[offer.id]!.status, InspectionOfferStatus.declined);
      expect(h.market.capacityClaims, isEmpty);
      expect(h.store.requests[_requestId]!.wave, 1);
      expect(h.store.visits, isEmpty);
      await fixture.success(
        h.repo.simulateResponse(_requestId, userId: fixture.customerId),
      );
      final reserved = h.store.offers.values.singleWhere(
        (offer) => offer.status == InspectionOfferStatus.reserved,
      );
      expect(reserved.providerId, _otherWasher);
      expect(h.store.requests[_requestId]!.wave, 1);
    });

    test('a provider can withdraw its provisional response without losing stop rights', () async {
      await h.samples();
      await h.submit();
      final provider = h.actor(_provider(_washer));
      final offer = h.store.offers.values.singleWhere(
        (offer) => offer.providerId == _washer,
      );
      await fixture.success(
        provider.repo.respond(offer.id, userId: _washer, accept: true),
      );
      provider.auth.change(
        AuthSession(user: _provider(_washer, role: UserRole.customer)),
      );
      await fixture.success(
        provider.repo.respond(offer.id, userId: _washer, accept: false),
      );
      expect(
        h.store.requests[_requestId]!.status,
        InspectionRequestStatus.needsRetry,
      );
      expect(h.store.offers[offer.id]!.status, InspectionOfferStatus.declined);
      expect(h.market.capacityClaims, isEmpty);
      expect(h.store.visits, isEmpty);
      expect(h.store.requests[_requestId]!.wave, 1);
      final next = await fixture.success(
        h.repo.advance(_requestId, userId: fixture.customerId),
      );
      expect(
        next.offers
            .singleWhere(
              (offer) => offer.status == InspectionOfferStatus.pending,
            )
            .providerId,
        _otherWasher,
      );
    });

    test('stale presence cleanup never retains a route or refreshes its observation', () async {
      await h.samples();
      final observed = h.store.presence[_washer]!.observedAt;
      h.clock = h.clock.add(const Duration(seconds: 61));
      final provider = h.actor(_provider(_washer));
      final stale = await fixture.success(
        provider.repo.loadState(userId: _washer),
      );
      expect(stale.presence!.online, isFalse);
      expect(stale.presence!.point, isNull);
      expect(stale.presence!.observedAt, observed);
      expect(
        h.store.presence.values.every((presence) => presence.point == null),
        isTrue,
      );
      expect((await h.submit()).offers, isEmpty);
    });

    test('ordinary work releases at physical finish; late confirmation cannot free an inspection', () async {
      await h.samples();
      final quote = await h.ordinaryQuote();
      final selected = await fixture.success(
        h.marketRepo.acceptQuote(
          quote,
          userId: fixture.customerId,
          consent: true,
        ),
      );
      final provider = h.actor(_provider(_washer));
      final market = MarketplaceRepository(
        authRepository: provider.auth,
        demoStore: h.market,
        now: () => h.clock,
      );
      final started = await fixture.success(
        market.transitionJob(selected, JobStatus.inProgress, userId: _washer),
      );
      final finished = await fixture.success(
        market.transitionJob(
          started,
          JobStatus.awaitingConfirmation,
          userId: _washer,
        ),
      );
      expect(h.market.capacityClaims, isEmpty);
      await h.submit();
      final offer = h.store.offers.values.singleWhere(
        (offer) => offer.providerId == _washer,
      );
      await fixture.success(
        provider.repo.respond(offer.id, userId: _washer, accept: true),
      );
      final claim = h.market.capacityClaims[_washer];
      await fixture.success(
        h.marketRepo.transitionJob(
          finished,
          JobStatus.completed,
          userId: fixture.customerId,
        ),
      );
      provider.auth.change(
        AuthSession(user: _provider(_washer, role: UserRole.customer)),
      );
      await fixture.success(
        market.transitionJob(
          started,
          JobStatus.awaitingConfirmation,
          userId: _washer,
        ),
      );
      expect(h.market.capacityClaims[_washer], same(claim));
      expect(h.market.jobs[selected.id]!.history, hasLength(4));
    });

    test('legacy overlapping jobs block new acquisition and never invent cancellation or releases', () async {
      final legacy = ServiceJob.fromJson(market_fixture.job(provider: _washer));
      final second = ServiceJob.fromJson(
        market_fixture.job(
          id: fixture.id(950),
          request: fixture.id(951),
          provider: _washer,
        ),
      );
      h.market.jobs.addAll({legacy.id: legacy, second.id: second});
      await h.samples();
      final state = await h.submit();
      expect(state.offers.map((offer) => offer.providerId), [_otherWasher]);
      expect(h.market.jobs.values.toSet(), {legacy, second});
      h.market.releaseJobCapacity(legacy, h.clock);
      expect(h.market.hasPhysicalJob(_washer), isTrue);
      expect(h.market.capacityClaims, isEmpty);
    });

    test('expired old lease cleanup and late responses never release a replacement claim', () async {
      await h.samples();
      await h.submit();
      final provider = h.actor(_provider(_washer));
      final offer = h.store.offers.values.singleWhere(
        (offer) => offer.providerId == _washer,
      );
      await fixture.success(
        provider.repo.respond(offer.id, userId: _washer, accept: true),
      );
      h.clock = h.clock.add(const Duration(seconds: 90));
      final replacement = DemoProviderCapacityClaim(
        providerId: _washer,
        source: DemoCapacitySource.serviceJob,
        sourceId: fixture.id(960),
        token: fixture.id(961),
      );
      expect(h.market.acquireCapacity(replacement, h.clock), isTrue);
      final expired = await fixture.success(
        h.repo.loadState(userId: fixture.customerId),
      );
      expect(
        expired.requests.single.status,
        InspectionRequestStatus.needsRetry,
      );
      expect(h.store.offers[offer.id]!.status, InspectionOfferStatus.expired);
      expect(h.market.capacityClaims[_washer], same(replacement));
      await fixture.success(
        provider.repo.respond(offer.id, userId: _washer, accept: true),
      );
      await fixture.success(
        h.repo.cancel(_requestId, userId: fixture.customerId),
      );
      expect(h.market.capacityClaims[_washer], same(replacement));
      expect(h.store.visits, isEmpty);
    });

    test('cancellation is free, participant-owned and removes provider private details', () async {
      await h.samples();
      await h.submit();
      final reserved = await fixture.success(
        h.repo.simulateResponse(_requestId, userId: fixture.customerId),
      );
      final offerId = reserved.requests.single.candidateOfferId!;
      final confirmed = await fixture.success(
        h.repo.approve(
          _requestId,
          userId: fixture.customerId,
          offerId: offerId,
        ),
      );
      final visit = confirmed.visits.single;
      final stranger = h.actor(fixture.otherCustomer);
      await fixture.failure(
        stranger.repo.cancel(_requestId, userId: fixture.otherId),
        'dispatch.errors.not_found',
      );
      expect(
        (await fixture.success(
          stranger.repo.loadState(userId: fixture.otherId),
        )).requests,
        isEmpty,
      );
      await fixture.failure(
        stranger.repo.simulateResponse(_requestId, userId: fixture.otherId),
        'dispatch.errors.not_found',
      );
      final provider = h.actor(
        _provider(visit.providerId, role: UserRole.customer),
      );
      final cancelled = await fixture.success(
        provider.repo.cancel(_requestId, userId: visit.providerId),
      );
      expect(cancelled.visits.single.status, InspectionVisitStatus.cancelled);
      expect(cancelled.visits.single.address, isNull);
      expect(cancelled.visits.single.description, isNull);
      expect(cancelled.requests, isEmpty);
      expect(cancelled.presence!.online, isFalse);
      expect(cancelled.presence!.point, isNull);
      expect(h.market.capacityClaims, isEmpty);
      expect(
        (await fixture.success(h.repo.loadState(userId: fixture.customerId)))
            .visits
            .single
            .address,
        _draft().address,
      );
    });

    test(
      'auth changes during async catalog work cannot commit a stale demo owner',
      () async {
        final gate = Completer<List<ServiceCategory>>();
        final entered = Completer<void>();
        h.catalog.beforeLoad = () async {
          entered.complete();
          return right(await gate.future);
        };
        final task = h.repo.submit(_draft(), userId: fixture.customerId);
        await entered.future;
        h.auth.change(const AuthSession(user: fixture.otherCustomer));
        gate.complete(CatalogRepository.demoCategories);
        await fixture.failure(task, 'dispatch.errors.access');
        expect(h.store.requests, isEmpty);
        expect(h.repo.pendingIntent(userId: fixture.customerId), isNull);
      },
    );
  });

  group('Inspection dispatch RPC boundary', () {
    late shared.LoopbackBackend backend;
    late fixture.SessionAuth auth;
    late InspectionDispatchRepository repository;
    late Map<String, Object?> response;
    setUp(() async {
      backend = await shared.LoopbackBackend.start();
      auth = fixture.SessionAuth(demo: false);
      response = _liveState();
      backend.intercept = (call) => call.uri.path.startsWith('/rest/v1/rpc/')
          ? shared.Reply.json(response)
          : null;
      repository = InspectionDispatchRepository(
        authRepository: auth,
        client: backend.client,
        timeout: const Duration(seconds: 2),
      );
    });
    tearDown(() async {
      await repository.dispose();
      expect(auth.hasListeners, isFalse);
      await auth.dispose();
      await backend.close();
    });

    Future<void> actAs(AppUser user) async {
      auth.change(AuthSession(user: user));
      await backend.setSession(userId: user.id);
    }

    test('all writes use the agreed RPC payload and never tables, media or live sample simulation', () async {
      await fixture.success(repository.loadState(userId: fixture.customerId));
      response = _liveState(request: true);
      final operation = fixture.id(970);
      await fixture.success(
        repository.submit(
          _draft(),
          userId: fixture.customerId,
          operationId: operation,
        ),
      );
      expect(backend.rpc('submit_inspection_request').single.json, {
        'p_request_id': _requestId,
        'p_input': _draft().toInput(),
        'p_operation_id': operation,
      });
      await fixture.success(
        repository.advance(
          _requestId,
          userId: fixture.customerId,
          operationId: fixture.id(971),
        ),
      );
      expect(backend.rpc('advance_inspection_dispatch').single.json, {
        'p_request_id': _requestId,
        'p_operation_id': fixture.id(971),
      });
      response = _liveState(request: true, offer: true);
      await fixture.success(
        repository.decline(
          _requestId,
          userId: fixture.customerId,
          offerId: fixture.id(972),
          operationId: fixture.id(973),
        ),
      );
      expect(backend.rpc('decline_inspection_fee').single.json, {
        'p_request_id': _requestId,
        'p_offer_id': fixture.id(972),
        'p_operation_id': fixture.id(973),
      });
      response = _liveState(request: true, offer: true, visit: true);
      await fixture.success(
        repository.approve(
          _requestId,
          userId: fixture.customerId,
          offerId: fixture.id(972),
          operationId: fixture.id(974),
        ),
      );
      expect(backend.rpc('approve_inspection_fee').single.json, {
        'p_request_id': _requestId,
        'p_offer_id': fixture.id(972),
        'p_operation_id': fixture.id(974),
      });
      await fixture.success(
        repository.cancel(
          _requestId,
          userId: fixture.customerId,
          operationId: fixture.id(975),
        ),
      );
      expect(backend.rpc('cancel_inspection_request').single.json, {
        'p_request_id': _requestId,
        'p_operation_id': fixture.id(975),
      });
      await fixture.failure(
        repository.enableSampleProviders(
          userId: fixture.customerId,
          consent: true,
        ),
        'dispatch.errors.access',
      );
      await fixture.failure(
        repository.simulateResponse(_requestId, userId: fixture.customerId),
        'dispatch.errors.access',
      );
      await actAs(fixture.provider);
      response = _liveState(offer: true);
      await fixture.success(
        repository.respond(
          fixture.id(972),
          userId: fixture.providerId,
          accept: true,
          operationId: fixture.id(976),
        ),
      );
      expect(backend.rpc('respond_inspection_offer').single.json, {
        'p_offer_id': fixture.id(972),
        'p_accept': true,
        'p_operation_id': fixture.id(976),
      });
      response = _liveState(presence: true);
      await fixture.success(
        repository.setAvailability(
          userId: fixture.providerId,
          online: true,
          point: _point,
          consent: true,
          operationId: fixture.id(977),
        ),
      );
      expect(backend.rpc('set_inspection_availability').single.json, {
        'p_online': true,
        'p_latitude': _point.latitude,
        'p_longitude': _point.longitude,
        'p_consent': true,
        'p_operation_id': fixture.id(977),
      });
      expect(
        backend.calls.every(
          (call) => call.uri.path.startsWith('/rest/v1/rpc/'),
        ),
        isTrue,
      );
      expect(
        backend.rpcs.every(
          (call) => call.authorization!.startsWith('Bearer test-token-'),
        ),
        isTrue,
      );
      expect(repository.demoStore, isNull);
    });

    test('malformed command result preserves original IDs/input and blocks changed intent until replay', () async {
      response = {'server_time': 'invalid'};
      await fixture.failure(
        repository.submit(_draft(), userId: fixture.customerId),
        'dispatch.errors.uncertain',
      );
      final intent = repository.pendingIntent(userId: fixture.customerId)!;
      final original = backend.rpc('submit_inspection_request').single.json;
      expect(ServiceRequestDraft.validId(intent.operationId), isTrue);
      await fixture.failure(
        repository.submit(
          _draft(summary: 'A different public problem'),
          userId: fixture.customerId,
        ),
        'dispatch.errors.uncertain',
      );
      await fixture.failure(
        repository.cancel(_requestId, userId: fixture.customerId),
        'dispatch.errors.uncertain',
      );
      expect(backend.rpc('submit_inspection_request'), hasLength(1));
      response = _liveState(request: true);
      final resolved = await fixture.success(
        repository.retryPending(userId: fixture.customerId),
      );
      expect(resolved.requests.single.id, _requestId);
      expect(backend.rpc('submit_inspection_request').last.json, original);
      expect(repository.pendingIntent(userId: fixture.customerId), isNull);
    });

    test('same-account role change preserves pending intent for canonical receipt replay', () async {
      response = {'server_time': 'invalid'};
      await fixture.failure(
        repository.submit(_draft(), userId: fixture.customerId),
        'dispatch.errors.uncertain',
      );
      final original = repository.pendingIntent(userId: fixture.customerId)!;
      auth.change(
        const AuthSession(
          user: AppUser(
            id: fixture.customerId,
            email: 'customer@example.test',
            name: 'Customer',
            role: UserRole.provider,
          ),
        ),
      );
      expect(
        repository.pendingIntent(userId: fixture.customerId),
        same(original),
      );
      response = _liveState(request: true);
      final replay = await fixture.success(
        repository.retryPending(userId: fixture.customerId),
      );
      expect(replay.requests.single.id, _requestId);
      expect(
        backend.rpc('submit_inspection_request').last.json,
        original.params,
      );
      expect(repository.pendingIntent(userId: fixture.customerId), isNull);
    });

    test('in-flight role change hides the result without losing original retry intent', () async {
      final entered = Completer<void>();
      final reply = Completer<shared.Reply>();
      backend.intercept = (call) async {
        entered.complete();
        return reply.future;
      };
      final task = repository.submit(_draft(), userId: fixture.customerId);
      await entered.future;
      final original = repository.pendingIntent(userId: fixture.customerId)!;
      auth.change(
        const AuthSession(
          user: AppUser(
            id: fixture.customerId,
            email: 'customer@example.test',
            name: 'Customer',
            role: UserRole.provider,
          ),
        ),
      );
      reply.complete(shared.Reply.json(_liveState(request: true)));
      await fixture.failure(task, 'dispatch.errors.access');
      expect(
        repository.pendingIntent(userId: fixture.customerId),
        same(original),
      );
      backend.intercept = (call) =>
          shared.Reply.json(_liveState(request: true));
      await fixture.success(
        repository.retryPending(userId: fixture.customerId),
      );
      expect(
        backend.rpc('submit_inspection_request').last.json,
        original.params,
      );
    });

    test('transient errors never masquerade as a demo result; setup and recognized errors are safe', () async {
      backend.intercept = (call) =>
          shared.Reply.sqlError(shared.privateError, code: 'XX000');
      await fixture.failure(
        repository.submit(_draft(), userId: fixture.customerId),
        'dispatch.errors.uncertain',
      );
      expect(repository.pendingIntent(userId: fixture.customerId), isNotNull);
      backend.intercept = (call) =>
          shared.Reply.json(_liveState(request: true));
      await fixture.success(
        repository.retryPending(userId: fixture.customerId),
      );
      for (final code in ['42883', '42P01', 'PGRST202', 'PGRST205']) {
        backend.intercept = (call) =>
            shared.Reply.sqlError(shared.privateError, code: code);
        await fixture.failure(
          repository.loadState(userId: fixture.customerId),
          'dispatch.errors.unavailable',
        );
      }
      backend.intercept = (call) =>
          shared.Reply.sqlError('dispatch.errors.ineligible');
      await fixture.failure(
        repository.submit(_draft(), userId: fixture.customerId),
        'dispatch.errors.ineligible',
      );
      expect(repository.pendingIntent(userId: fixture.customerId), isNull);
      expect(repository.demoStore, isNull);
    });

    test(
      'owner, provider, point and sample-snapshot response leaks fail closed',
      () async {
        response = _liveState(request: true);
        (response['requests'] as List).single['customer_id'] = fixture.otherId;
        await fixture.failure(
          repository.loadState(userId: fixture.customerId),
          'dispatch.errors.access',
        );
        response = _liveState(presence: true);
        await fixture.failure(
          repository.loadState(userId: fixture.customerId),
          'dispatch.errors.access',
        );
        response = _liveState(request: true, offer: true);
        (response['offers'] as List).single['is_sample'] = true;
        await fixture.failure(
          repository.loadState(userId: fixture.customerId),
          'dispatch.errors.invalid',
        );
        response = _liveState(request: true, offer: true);
        (response['offers'] as List).single['address'] =
            'Private leaked address';
        await fixture.failure(
          repository.loadState(userId: fixture.customerId),
          'dispatch.errors.invalid',
        );
        await actAs(fixture.provider);
        response = _liveState(request: true, offer: true);
        await fixture.failure(
          repository.loadState(userId: fixture.providerId),
          'dispatch.errors.access',
        );
        response = _liveState(offer: true, visit: true, cancelled: true);
        (response['visits'] as List).single['address'] =
            'Private leaked address';
        await fixture.failure(
          repository.loadState(userId: fixture.providerId),
          'dispatch.errors.access',
        );
      },
    );

    for (final mode in [
      'account switch',
      'recovery',
      'logout',
      'same-user reauthentication',
      'stream failure',
    ]) {
      test(
        '$mode invalidates late private results and retained intent',
        () async {
          final entered = Completer<void>();
          final reply = Completer<shared.Reply>();
          backend.intercept = (call) async {
            entered.complete();
            return reply.future;
          };
          final task = repository.submit(_draft(), userId: fixture.customerId);
          await entered.future;
          switch (mode) {
            case 'account switch':
              await actAs(fixture.otherCustomer);
            case 'recovery':
              auth.change(
                const AuthSession(
                  user: fixture.customer,
                  needsPasswordUpdate: true,
                ),
              );
            case 'logout':
              auth.change(const AuthSession());
            case 'same-user reauthentication':
              await backend.setSession();
            case 'stream failure':
              auth.streamError();
          }
          reply.complete(shared.Reply.json(_liveState(request: true)));
          await fixture.failure(task, 'dispatch.errors.access');
          expect(repository.pendingIntent(userId: fixture.customerId), isNull);
          expect(backend.rpc('submit_inspection_request'), hasLength(1));
        },
      );
    }

    test(
      'SDK owner mismatch, bad IDs and absent explicit consent never write',
      () async {
        await backend.setSession(userId: fixture.otherId);
        await fixture.failure(
          repository.loadState(userId: fixture.customerId),
          'dispatch.errors.access',
        );
        expect(auth.checkCalls, 0);
        await backend.setSession();
        await fixture.failure(
          repository.advance('bad-id', userId: fixture.customerId),
          'dispatch.errors.invalid',
        );
        await fixture.failure(
          repository.submit(
            _draft(locationConsent: false),
            userId: fixture.customerId,
          ),
          'dispatch.errors.consent',
        );
        await fixture.failure(
          repository.setAvailability(
            userId: fixture.customerId,
            online: true,
            point: _point,
            consent: false,
          ),
          'dispatch.errors.consent',
        );
        expect(backend.rpcs, isEmpty);
      },
    );
  });
}

class _Harness {
  _Harness() {
    maintenance = DemoMaintenanceStore(marketplace: market, now: clock);
    maintenance.appliances[fixture.applianceId] = CustomerAppliance.fromJson(
      fixture.applianceJson(),
    );
    store = DemoInspectionDispatchStore(maintenance: maintenance);
    repo = _repository(auth);
    marketRepo = MarketplaceRepository(
      authRepository: auth,
      demoStore: market,
      now: () => clock,
    );
  }
  final auth = fixture.SessionAuth(demo: true);
  final market = DemoMarketplaceStore();
  final catalog = _Catalog();
  DateTime clock = fixture.instant;
  late final DemoMaintenanceStore maintenance;
  late final DemoInspectionDispatchStore store;
  late final InspectionDispatchRepository repo;
  late final MarketplaceRepository marketRepo;
  final _actors =
      <({fixture.SessionAuth auth, InspectionDispatchRepository repo})>[];
  InspectionDispatchRepository _repository(fixture.SessionAuth auth) =>
      InspectionDispatchRepository(
        authRepository: auth,
        demoStore: store,
        catalogRepository: catalog,
        now: () => clock,
      );
  ({fixture.SessionAuth auth, InspectionDispatchRepository repo}) actor(
    AppUser user,
  ) {
    final auth = fixture.SessionAuth(demo: true)
      ..change(AuthSession(user: user));
    final value = (auth: auth, repo: _repository(auth));
    _actors.add(value);
    return value;
  }

  Future<InspectionDispatchState> submit({String? id}) =>
      fixture.success(repo.submit(_draft(id: id), userId: fixture.customerId));
  Future<InspectionDispatchState> samples() => fixture.success(
    repo.enableSampleProviders(userId: fixture.customerId, consent: true),
  );

  Future<ProviderQuote> ordinaryQuote() async {
    final id = fixture.id(1000);
    final requests = ServiceRequestRepository(
      authRepository: auth,
      demoStore: market,
      now: () => clock,
    );
    await fixture.success(
      requests.submitRequest(
        ServiceRequestDraft(
          id: id,
          categoryId: 'demo-appliance-repair',
          title: 'Washer service request',
          description: 'The washer needs a separate ordinary repair quote.',
          city: 'Cairo',
          address: 'Private ordinary address',
          consent: true,
        ),
        userId: fixture.customerId,
      ),
    );
    await fixture.success(
      marketRepo.publishListing(
        id,
        userId: fixture.customerId,
        summary: 'Washer needs a separate ordinary repair.',
        city: 'Cairo',
        consent: true,
      ),
    );
    final provider = actor(_provider(_washer));
    final marketplace = MarketplaceRepository(
      authRepository: provider.auth,
      demoStore: market,
      now: () => clock,
    );
    return fixture.success(
      marketplace.saveQuote(
        QuoteDraft(
          requestId: id,
          amount: '250',
          duration: '60',
          notes: 'Separate ordinary repair.',
        ),
        userId: _washer,
      ),
    );
  }

  void addProviders(int count) {
    final base = maintenance.cards.values.first;
    for (var index = 0; index < count; index++) {
      final id = fixture.id(1100 + index);
      final cardId = fixture.id(1200 + index);
      final versionId = fixture.id(1300 + index);
      market.providers[id] = _eligible();
      market.matchingProfiles[id] = ProviderMatchingProfile(
        providerId: id,
        providerName: 'Fixture Provider $index',
      );
      final version = ProviderRateVersion.fromJson({
        ...base.publishedVersion!.toJson(),
        'id': versionId,
        'card_id': cardId,
        'provider_id': id,
      });
      maintenance.versions[versionId] = version;
      maintenance.cards[cardId] = ProviderRateCard.fromJson({
        ...base.toJson(),
        'id': cardId,
        'provider_id': id,
        'published_version': version.toJson(),
      });
      store.presence[id] = InspectionPresence(
        providerId: id,
        online: true,
        observedAt: clock,
        point: _point,
      );
    }
  }

  Future<void> close() async {
    await repo.dispose();
    await auth.dispose();
    for (final actor in _actors) {
      await actor.repo.dispose();
      await actor.auth.dispose();
    }
  }
}

class _Catalog extends CatalogRepository {
  bool inactive = false;
  FutureEither<List<ServiceCategory>> Function()? beforeLoad;
  @override
  FutureEither<List<ServiceCategory>> loadCategories() async =>
      beforeLoad != null
      ? await beforeLoad!()
      : right(
          CatalogRepository.demoCategories
              .where((item) => !inactive || item.id != 'demo-appliance-repair')
              .toList(),
        );
}

DemoMarketplaceProvider _eligible({
  bool verified = true,
  UserRole role = UserRole.provider,
}) => DemoMarketplaceProvider(
  skillIds: const ['demo-appliance-repair'],
  serviceAreas: const ['Cairo'],
  verified: verified,
  role: role,
);
AppUser _provider(String id, {UserRole role = UserRole.provider}) => AppUser(
  id: id,
  email: '$id@salahly.demo',
  name: 'Sample Provider',
  role: role,
);
DispatchDraft _draft({
  String? id,
  String appliance = fixture.applianceId,
  String summary = 'Washer needs fault assessment',
  bool locationConsent = true,
}) => DispatchDraft(
  id: id ?? _requestId,
  applianceId: appliance,
  summary: summary,
  description: 'Private household evidence about the washer problem.',
  city: 'Cairo',
  address: 'Private apartment 42',
  point: _point,
  locationConsent: locationConsent,
  disclosureConsent: true,
);

Map<String, Object?> _liveState({
  bool request = false,
  bool offer = false,
  bool visit = false,
  bool presence = false,
  bool cancelled = false,
}) {
  final fee = {
    'rate_version_id': fixture.versionId,
    'revision': 2,
    'fee_minor': 20000,
    'currency': 'EGP',
    'inclusions': fixture.inclusions,
    'exclusions': fixture.exclusions,
    'is_sample': false,
  };
  final timestamp = fixture.instant.toIso8601String();
  return {
    'server_time': timestamp,
    'requests': [
      if (request)
        {
          'id': _requestId,
          'customer_id': fixture.customerId,
          ..._draft().toInput(),
          'appliance_type': 'washing_machine',
          'category_id': fixture.washerCategoryId,
          'input_revision': 1,
          'config_revision': 1,
          'wave': 1,
          'status': cancelled
              ? 'cancelled'
              : visit
              ? 'confirmed'
              : 'searching',
          'candidate_offer_id': visit ? fixture.id(972) : null,
          'created_at': timestamp,
          'updated_at': timestamp,
          'cancelled_at': cancelled ? timestamp : null,
        },
    ],
    'offers': [
      if (offer)
        {
          'id': fixture.id(972),
          'request_id': _requestId,
          'provider_id': fixture.providerId,
          'provider_name': 'Provider',
          'appliance_type': 'washing_machine',
          'summary': _draft().summary,
          'city': 'Cairo',
          'status': visit ? 'accepted' : 'pending',
          'wave': 1,
          ...fee,
          'distance_km': .5,
          'expires_at': fixture.instant
              .add(const Duration(seconds: 30))
              .toIso8601String(),
          'reservation_until': visit
              ? fixture.instant
                    .add(const Duration(seconds: 90))
                    .toIso8601String()
              : null,
          'claim_token': visit ? fixture.id(980) : null,
          'created_at': timestamp,
          'updated_at': timestamp,
        },
    ],
    'visits': [
      if (visit)
        {
          'id': fixture.id(981),
          'request_id': _requestId,
          'offer_id': fixture.id(972),
          'customer_id': fixture.customerId,
          'provider_id': fixture.providerId,
          'provider_name': 'Provider',
          'status': cancelled ? 'cancelled' : 'confirmed',
          ...fee,
          'claim_token': fixture.id(980),
          'city': 'Cairo',
          'description': cancelled ? null : _draft().description,
          'address': cancelled ? null : _draft().address,
          'created_at': timestamp,
          'updated_at': timestamp,
          'cancelled_at': cancelled ? timestamp : null,
        },
    ],
    'events': <Object?>[],
    'presence': presence
        ? InspectionPresence(
            providerId: fixture.providerId,
            online: true,
            point: _point,
            observedAt: fixture.instant,
          ).toJson()
        : null,
  };
}
