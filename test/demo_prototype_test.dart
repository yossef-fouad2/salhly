import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:salahly/src/data/models/auth_session.dart';
import 'package:salahly/src/data/models/inspection_dispatch.dart';
import 'package:salahly/src/data/models/maintenance.dart';
import 'package:salahly/src/data/models/marketplace.dart';
import 'package:salahly/src/data/models/matching.dart';
import 'package:salahly/src/data/models/provider_profile.dart';
import 'package:salahly/src/data/models/service_request.dart';
import 'package:salahly/src/data/models/user_model.dart';
import 'package:salahly/src/data/repositories/auth_repository.dart';
import 'package:salahly/src/data/repositories/catalog_repository.dart';
import 'package:salahly/src/data/repositories/demo_auth_repository.dart';
import 'package:salahly/src/data/repositories/demo_inspection_dispatch_store.dart';
import 'package:salahly/src/data/repositories/demo_maintenance_store.dart';
import 'package:salahly/src/data/repositories/demo_marketplace_store.dart';
import 'package:salahly/src/data/repositories/inspection_dispatch_repository.dart';
import 'package:salahly/src/data/repositories/maintenance_repository.dart';
import 'package:salahly/src/data/repositories/marketplace_repository.dart';
import 'package:salahly/src/data/repositories/matching_repository.dart';
import 'package:salahly/src/data/repositories/provider_repository.dart';
import 'package:salahly/src/data/repositories/service_request_repository.dart';
import 'package:salahly/src/shared/wrappers/state_wrapper.dart';
import 'package:salahly/src/services/request_photo_picker.dart';
import 'package:salahly/src/ui/requests/service_request_form_cubit.dart';

import 'matching_fixtures.dart' as fixture;

final _now = DateTime.utc(2026, 11, 14, 12);
const _customerId = DemoMarketplaceStore.sampleCustomerId;
const _plumberId = DemoMarketplaceStore.sampleProviderId;
const _washerOne = 'demo-washer-one';
const _washerTwo = 'demo-washer-two';
const _acOne = 'demo-ac-one';
const _acTwo = 'demo-ac-two';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final city in ['Cairo', ' cairo ', 'القاهرة']) {
    testWidgets('startup plumbing Post Generate Accept in $city', (
      tester,
    ) async {
      final auth = await tester.runAsync(() async => DemoAuthRepository());
      if (auth == null) throw TestFailure('Missing demo auth');
      late MarketplaceRepository market;
      late ServiceRequestFormCubit form;
      await tester.pumpWidget(
        StateWrapper(
          authRepository: auth,
          child: Builder(
            builder: (context) {
              market = context.read<MarketplaceRepository>();
              form = ServiceRequestFormCubit(
                userId: _customerId,
                repository: context.read<ServiceRequestRepository>(),
                catalog: context.read<CatalogRepository>(),
                photoPicker: RequestPhotoPicker.instance,
                marketplaceRepository: market,
                initialCategoryId: 'demo-plumbing',
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await _login(
          auth,
          DemoAuthRepository.customerEmail,
        ).timeout(const Duration(seconds: 5));
        final store = market.demoStore;
        expect(store.prototypeSeededAt, isNotNull);
        final oldJobs = Map.of(store.jobs);
        final oldQuotes = Map.of(store.quotes);
        expect(store.canAcquireCapacity(_plumberId, DateTime.now()), isTrue);
        await form.load().timeout(const Duration(seconds: 5));
        form.updateTitle('Sample leaking tap');
        form.updateDescription('The sample kitchen tap keeps dripping.');
        form.updateCity(city);
        form.updateAddress('Sample building, unit 10');
        form.setConsent(true);
        await form.submit().timeout(const Duration(seconds: 5));
        expect(form.state.errorMessage, isNull);
        final request = form.state.submitted!;
        expect(store.listings[request.id], isNotNull);
        final book = await fixture.success(
          market.generateSampleOffers(request.id, userId: _customerId),
        );
        final quote = book.quotes.single;
        expect(QuoteDraft.fromQuote(quote).validate(), isNull);
        expect(quote.providerId, _plumberId);
        expect(quote.amountMinor, 35000);
        expect(
          (await fixture.success(
            market.generateSampleOffers(request.id, userId: _customerId),
          )).quotes,
          book.quotes,
        );
        final job = await fixture.success(
          market.acceptQuote(quote, userId: _customerId, consent: true),
        );
        expect(job.status, JobStatus.selected);
        expect(job.amountMinor, quote.amountMinor);
        expect(store.canAcquireCapacity(_plumberId, DateTime.now()), isFalse);
        expect(
          await fixture.success(
            market.acceptQuote(quote, userId: _customerId, consent: true),
          ),
          job,
        );
        await fixture.failure(
          market.generateSampleOffers(_requestId(3), userId: _customerId),
          'marketplace.sample_busy',
        );
        for (final entry in oldJobs.entries) {
          expect(store.jobs[entry.key], entry.value);
        }
        for (final entry in oldQuotes.entries) {
          expect(store.quotes[entry.key], entry.value);
        }
      });
      await form.close();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.runAsync(auth.dispose);
    });
  }

  group('Opt-in prototype graph', () {
    test(
      'ordinary stores and direct repositories retain empty transactions',
      () async {
        final store = DemoMarketplaceStore();
        final before = _marketplaceSnapshot(store);
        final inventory = DemoMaintenanceStore(marketplace: store, now: _now);
        expect(store.prototypeSeededAt, isNull);
        expect(store.requests, isEmpty);
        expect(store.listings, isEmpty);
        expect(store.quotes, isEmpty);
        expect(store.jobs, isEmpty);
        expect(inventory.appliances, isEmpty);
        expect(inventory.cards, hasLength(4));
        expect(inventory.versions, hasLength(4));
        expect(store.matchingProfiles.keys.toSet(), {
          _plumberId,
          'demo-matching-new',
          'demo-matching-experienced',
        });
        expect(store.providers.keys.toSet(), {
          _plumberId,
          _washerOne,
          _washerTwo,
          _acOne,
          _acTwo,
        });
        expect(_marketplaceSnapshot(store), before);

        final auth = DemoAuthRepository();
        final requests = ServiceRequestRepository(authRepository: auth);
        final market = MarketplaceRepository(authRepository: auth);
        final matching = MatchingRepository(authRepository: auth);
        final maintenance = MaintenanceRepository(null, auth: auth);
        final inspections = InspectionDispatchRepository(
          authRepository: auth,
          now: () => _now,
        );
        addTearDown(() async {
          await inspections.dispose();
          await maintenance.dispose();
          await auth.dispose();
        });
        final customer = await _login(auth, DemoAuthRepository.customerEmail);
        expect(customer.id, 'demo-customer');
        expect(requests.demoStore.prototypeSeededAt, isNull);
        expect(
          (await fixture.success(requests.loadRequests(userId: customer.id)))
              .items,
          isEmpty,
        );
        expect(
          (await fixture.success(market.loadJobs(userId: customer.id))).items,
          isEmpty,
        );
        expect(
          await fixture.success(maintenance.appliances(userId: customer.id)),
          isEmpty,
        );
        expect(
          await fixture.success(inspections.loadState(userId: customer.id)),
          InspectionDispatchState(serverTime: _now),
        );
        await fixture.failure(
          matching.loadMatches(
            MatchingQuery(requestId: _requestId(1)),
            userId: customer.id,
          ),
          'matching.errors.not_found',
        );
        expect(_marketplaceSnapshot(store), before);
      },
    );

    test(
      'equal anchors reproduce IDs and timestamps and a new store resets edits',
      () {
        final first = DemoMarketplaceStore.prototype(now: _now);
        final second = DemoMarketplaceStore.prototype(now: _now);
        final firstInventory = DemoMaintenanceStore(marketplace: first);
        final secondInventory = DemoMaintenanceStore(marketplace: second);
        final original = _marketplaceSnapshot(first);
        final originalInventory = _maintenanceSnapshot(firstInventory);
        expect(first.prototypeSeededAt, _now);
        expect(first.prototypeSeededAt!.isUtc, isTrue);
        expect(second, isNot(same(first)));
        expect(second.requests, isNot(same(first.requests)));
        expect(_marketplaceSnapshot(second), original);
        expect(_maintenanceSnapshot(secondInventory), originalInventory);

        first.requests.remove(_requestId(4));
        final quote = first.quotes[_quoteId(1)]!;
        first.quotes[quote.id] = quote.copyWith(
          status: QuoteStatus.withdrawn,
          updatedAt: _now,
        );
        first.jobs.clear();
        first.matchingProfiles.remove(_washerOne);
        first.matchingAvailability.remove(_washerOne);
        first.providers.remove(_washerOne);
        firstInventory.appliances.clear();
        firstInventory.cards.clear();
        firstInventory.versions.clear();
        expect(_marketplaceSnapshot(first), isNot(original));
        expect(_maintenanceSnapshot(firstInventory), isNot(originalInventory));
        expect(_marketplaceSnapshot(second), original);
        expect(_maintenanceSnapshot(secondInventory), originalInventory);

        final restarted = DemoMarketplaceStore.prototype(now: _now);
        expect(_marketplaceSnapshot(restarted), original);
        expect(
          _maintenanceSnapshot(DemoMaintenanceStore(marketplace: restarted)),
          originalInventory,
        );
      },
    );

    test('all requests and public snapshots use canonical categories and safe metadata', () {
      final store = DemoMarketplaceStore.prototype(now: _now);
      const scenarios = [
        (
          number: 1,
          category: 'demo-appliance-repair',
          age: Duration(hours: 4),
          status: ServiceRequestStatus.open,
        ),
        (
          number: 2,
          category: 'demo-air-conditioning',
          age: Duration(days: 1),
          status: ServiceRequestStatus.open,
        ),
        (
          number: 3,
          category: 'demo-plumbing',
          age: Duration(hours: 6),
          status: ServiceRequestStatus.open,
        ),
        (
          number: 4,
          category: 'demo-appliance-repair',
          age: Duration(hours: 1),
          status: ServiceRequestStatus.open,
        ),
        (
          number: 5,
          category: 'demo-appliance-repair',
          age: Duration(minutes: 45),
          status: ServiceRequestStatus.assigned,
        ),
        (
          number: 6,
          category: 'demo-air-conditioning',
          age: Duration(days: 10, hours: 3),
          status: ServiceRequestStatus.assigned,
        ),
        (
          number: 7,
          category: 'demo-plumbing',
          age: Duration(hours: 3),
          status: ServiceRequestStatus.assigned,
        ),
        (
          number: 8,
          category: 'demo-appliance-repair',
          age: Duration(days: 2, hours: 1),
          status: ServiceRequestStatus.cancelled,
        ),
      ];
      expect(
        store.requests.keys.toSet(),
        scenarios.map((row) => _requestId(row.number)).toSet(),
      );
      expect(store.listings.keys.toSet(), {
        for (final row in scenarios)
          if (row.number != 4) _requestId(row.number),
      });
      for (final row in scenarios) {
        final request = store.requests[_requestId(row.number)]!;
        final category = CatalogRepository.demoCategories.singleWhere(
          (category) => category.id == row.category,
        );
        expect(ServiceRequestDraft.validId(request.id), isTrue);
        expect(ServiceRequest.fromJson(request.toJson()), request);
        expect(request.customerId, _customerId);
        expect(request.categoryId, category.id);
        expect(request.categoryName('en'), category.nameEn);
        expect(request.categoryName('ar'), category.nameAr);
        expect(request.categoryIconKey, category.iconKey);
        expect(category.isActive, isTrue);
        expect(request.status, row.status);
        expect(request.createdAt, _now.subtract(row.age));
        expect(request.consentedAt, request.createdAt);
        expect(request.createdAt.isUtc, isTrue);
        expect(request.title, startsWith('Sample: '));
        expect(request.description, contains('Synthetic prototype scenario.'));
        expect(request.description, contains('No real customer'));
        expect(request.city, 'Cairo');
        expect(request.address, contains('not a real address'));
        // A manifest without repository-owned bytes would create broken photo reads.
        expect(request.photos, isEmpty);
        expect(request.toJson()['photos'], isEmpty);
        expect(
          request.preferredAt,
          row.number == 1 ? _now.add(const Duration(days: 1)) : isNull,
        );
        expect(
          request.cancelledAt,
          row.number == 8 ? _now.subtract(const Duration(days: 2)) : isNull,
        );
        final listing = store.listings[request.id];
        if (row.number == 4) {
          expect(listing, isNull);
          continue;
        }
        expect(listing, isNotNull);
        expect(MarketplaceListing.fromJson(_listingJson(listing!)), listing);
        expect(listing.requestId, request.id);
        expect(listing.categoryId, request.categoryId);
        expect(listing.categoryNameEn, request.categoryNameEn);
        expect(listing.categoryNameAr, request.categoryNameAr);
        expect(listing.categoryIconKey, request.categoryIconKey);
        expect(listing.requestStatus, request.status);
        expect(listing.city, request.city);
        expect(
          listing.publishedAt,
          request.createdAt.add(const Duration(minutes: 1)),
        );
        expect(listing.publishedAt.isAfter(_now), isFalse);
        expect(listing.summary, startsWith('Sample: '));
        expect(
          listing.summary,
          contains('synthetic request, not a real booking'),
        );
        expect(listing.summary, isNot(contains(request.address)));
      }
    });

    test(
      'quotes, closed competitors and job histories preserve original terms',
      () {
        final store = DemoMarketplaceStore.prototype(now: _now);
        const quotes = [
          (
            number: 1,
            request: 1,
            provider: _washerOne,
            amount: 65000,
            minute: 2,
            status: QuoteStatus.pending,
          ),
          (
            number: 2,
            request: 1,
            provider: _washerTwo,
            amount: 75000,
            minute: 3,
            status: QuoteStatus.pending,
          ),
          (
            number: 3,
            request: 2,
            provider: _acOne,
            amount: 95000,
            minute: 2,
            status: QuoteStatus.pending,
          ),
          (
            number: 4,
            request: 5,
            provider: _washerOne,
            amount: 45000,
            minute: 2,
            status: QuoteStatus.accepted,
          ),
          (
            number: 5,
            request: 5,
            provider: _washerTwo,
            amount: 50000,
            minute: 3,
            status: QuoteStatus.notSelected,
          ),
          (
            number: 6,
            request: 6,
            provider: _acTwo,
            amount: 80000,
            minute: 2,
            status: QuoteStatus.accepted,
          ),
          (
            number: 7,
            request: 6,
            provider: _acOne,
            amount: 90000,
            minute: 3,
            status: QuoteStatus.notSelected,
          ),
          (
            number: 8,
            request: 7,
            provider: _plumberId,
            amount: 35000,
            minute: 2,
            status: QuoteStatus.accepted,
          ),
          (
            number: 9,
            request: 8,
            provider: _washerTwo,
            amount: 40000,
            minute: 2,
            status: QuoteStatus.cancelled,
          ),
        ];
        expect(
          store.quotes.keys.toSet(),
          quotes.map((row) => _quoteId(row.number)).toSet(),
        );
        for (final row in quotes) {
          final quote = store.quotes[_quoteId(row.number)]!;
          final request = store.requests[_requestId(row.request)]!;
          expect(ProviderQuote.fromJson(_quoteJson(quote)), quote);
          expect(QuoteDraft.fromQuote(quote).validate(), isNull);
          expect(quote.requestId, request.id);
          expect(quote.providerId, row.provider);
          expect(
            quote.providerName,
            store.matchingProfiles[row.provider]!.providerName,
          );
          expect(quote.amountMinor, row.amount);
          expect(quote.currency, 'EGP');
          expect(quote.durationMinutes, 90);
          expect(quote.revision, 1);
          expect(quote.status, row.status);
          expect(
            quote.createdAt,
            request.createdAt.add(Duration(minutes: row.minute)),
          );
          final updated = switch (row.status) {
            QuoteStatus.pending => quote.createdAt,
            QuoteStatus.cancelled => request.cancelledAt!,
            _ => request.createdAt.add(const Duration(minutes: 4)),
          };
          expect(quote.updatedAt, updated);
          expect(quote.updatedAt.isAfter(_now), isFalse);
          expect(quote.notes, startsWith('SAMPLE service quote:'));
          expect(quote.notes, contains('separate agreed quote'));
          expect(quote.notes, contains('Not a market price.'));
          final registration = store.providers[quote.providerId]!;
          expect(registration.role, UserRole.provider);
          expect(registration.verified, isTrue);
          expect(registration.skillIds, contains(request.categoryId));
          expect(registration.serviceAreas, contains(request.city));
        }
        const jobs = [
          (
            number: 1,
            request: 5,
            quote: 4,
            provider: _washerOne,
            status: JobStatus.onTheWay,
          ),
          (
            number: 2,
            request: 6,
            quote: 6,
            provider: _acTwo,
            status: JobStatus.completed,
          ),
          (
            number: 3,
            request: 7,
            quote: 8,
            provider: _plumberId,
            status: JobStatus.awaitingConfirmation,
          ),
        ];
        const path = [
          JobStatus.selected,
          JobStatus.onTheWay,
          JobStatus.inProgress,
          JobStatus.awaitingConfirmation,
          JobStatus.completed,
        ];
        const minutes = [4, 5, 20, 75, 90];
        expect(
          store.jobs.keys.toSet(),
          jobs.map((row) => _jobId(row.number)).toSet(),
        );
        for (final row in jobs) {
          final job = store.jobs[_jobId(row.number)]!;
          final request = store.requests[_requestId(row.request)]!;
          final selected = store.quotes[_quoteId(row.quote)]!;
          expect(ServiceJob.fromJson(_jobJson(job)), job);
          _expectJobTerms(job, request, selected);
          expect(job.providerId, row.provider);
          expect(job.status, row.status);
          expect(request.status, ServiceRequestStatus.assigned);
          expect(selected.status, QuoteStatus.accepted);
          expect(selected.updatedAt, job.createdAt);
          expect(
            job.history.map((event) => event.status),
            path.take(path.indexOf(row.status) + 1),
          );
          for (final (index, event) in job.history.indexed) {
            expect(event.id, _seedId('73400000', row.number * 10 + index));
            expect(ServiceRequestDraft.validId(event.id), isTrue);
            expect(event.fromStatus, index == 0 ? isNull : path[index - 1]);
            expect(
              event.actorId,
              index == 0 || event.status == JobStatus.completed
                  ? _customerId
                  : job.providerId,
            );
            expect(
              event.createdAt,
              request.createdAt.add(Duration(minutes: minutes[index])),
            );
            expect(event.createdAt.isAfter(_now), isFalse);
          }
          expect(job.createdAt, job.history.first.createdAt);
          expect(job.updatedAt, job.history.last.createdAt);
          final competing = store.quotes.values.where(
            (quote) => quote.requestId == request.id,
          );
          expect(
            competing
                .where((quote) => quote.status == QuoteStatus.accepted)
                .map((quote) => quote.id),
            [selected.id],
          );
          for (final quote in competing.where(
            (quote) => quote.id != selected.id,
          )) {
            expect(quote.status, QuoteStatus.notSelected);
            expect(quote.updatedAt, job.createdAt);
          }
        }
        for (final request in store.requests.values) {
          final book = CustomerQuoteBook(
            requestId: request.id,
            customerId: request.customerId,
            requestStatus: request.status,
            listing: store.listings[request.id],
            quotes: store.quotes.values
                .where((quote) => quote.requestId == request.id)
                .toList(),
            hasMore: false,
            job: store.jobs.values
                .where((job) => job.requestId == request.id)
                .firstOrNull,
          );
          _expectValidBook(book);
          if (request.status == ServiceRequestStatus.cancelled) {
            expect(book.job, isNull);
            expect(book.quotes, hasLength(1));
            expect(book.quotes.single.status, QuoteStatus.cancelled);
            expect(book.quotes.single.updatedAt, request.cancelledAt);
            expect(book.listing!.requestStatus, ServiceRequestStatus.cancelled);
          }
        }
        final inventory = DemoMaintenanceStore(marketplace: store);
        final ids = [
          ...store.requests.keys,
          ...store.quotes.keys,
          ...store.jobs.keys,
          for (final job in store.jobs.values)
            ...job.history.map((event) => event.id),
          ...inventory.appliances.keys,
          ...inventory.cards.keys,
          ...inventory.versions.keys,
        ];
        expect(ids.toSet(), hasLength(ids.length));
        expect(ids.every(ServiceRequestDraft.validId), isTrue);
      },
    );

    test('inventory has two washers and two ACs with unknown dates and unchanged sample rates', () {
      final marketplace = DemoMarketplaceStore.prototype(now: _now);
      final store = DemoMaintenanceStore(marketplace: marketplace);
      final originalRates = DemoMaintenanceStore(
        marketplace: DemoMarketplaceStore(),
        now: _now,
      );
      expect(store.marketplace, same(marketplace));
      expect(store.appliances.keys.toSet(), {
        for (var number = 1; number <= 4; number++) _applianceId(number),
      });
      expect(store.cards, originalRates.cards);
      expect(store.versions, originalRates.versions);
      final today = DateTime.utc(2026, 11, 14);
      const dates = [
        (installed: 730, serviced: 120),
        (installed: null, serviced: null),
        (installed: 1095, serviced: 180),
        (installed: 500, serviced: 10),
      ];
      for (var index = 0; index < dates.length; index++) {
        final appliance = store.appliances[_applianceId(index + 1)]!;
        final date = dates[index];
        expect(CustomerAppliance.fromJson(appliance.toJson()), appliance);
        expect(
          ApplianceDraft.fromAppliance(appliance).validate(now: _now),
          isNull,
        );
        expect(appliance.customerId, 'demo-customer');
        expect(
          appliance.type,
          index < 2
              ? ApplianceType.washingMachine
              : ApplianceType.airConditioner,
        );
        expect(appliance.label, startsWith('Sample '));
        expect(appliance.brand, contains('sample'));
        expect(appliance.model, endsWith('Demo'));
        expect(appliance.revision, 1);
        expect(appliance.createdAt, _now.subtract(const Duration(days: 60)));
        expect(appliance.updatedAt, _now.subtract(const Duration(minutes: 1)));
        expect(appliance.archivedAt, isNull);
        expect(
          appliance.installedOn,
          date.installed == null
              ? isNull
              : today.subtract(Duration(days: date.installed!)),
        );
        expect(
          appliance.lastServicedOn,
          date.serviced == null
              ? isNull
              : today.subtract(Duration(days: date.serviced!)),
        );
      }
      expect(
        store.appliances[_applianceId(2)]!.toJson()['installed_on'],
        isNull,
      );
      expect(
        store.appliances[_applianceId(2)]!.toJson()['last_serviced_on'],
        isNull,
      );
      for (final (index, provider)
          in DemoMarketplaceStore.maintenanceProviders.indexed) {
        final card = store.cards[_seedId('91300000', index + 1)]!;
        final version = store.versions[_seedId('91400000', index + 1)]!;
        expect(ProviderRateCard.fromJson(card.toJson()), card);
        expect(ProviderRateVersion.fromJson(version.toJson()), version);
        expect(ProviderRateDraft.fromCard(card).validate(), isNull);
        expect(card.publishedVersion, version);
        expect(version.cardId, card.id);
        expect(card.providerId, provider.id);
        expect(version.providerId, provider.id);
        expect(card.type, provider.type);
        expect(version.type, provider.type);
        expect(card.currency, 'EGP');
        expect(card.inspectionFeeMinor, 20000 + index * 2500);
        expect(version.inspectionFeeMinor, card.inspectionFeeMinor);
        expect(card.isActive, isTrue);
        expect(card.revision, 2);
        expect(version.revision, 2);
        expect(card.hasUnpublishedChanges, isFalse);
        expect(card.createdAt, _now);
        expect(card.updatedAt, _now);
        expect(version.publishedAt, _now);
        expect(version.validUntil, _now.add(const Duration(days: 30)));
        expect(version.validAt(_now), isTrue);
        expect(version.validAt(version.validUntil), isFalse);
        expect(version.isSample, isTrue);
        expect(version.sourceKind, 'demo_sample');
        expect(card.inclusions, contains('SYNTHETIC SAMPLE'));
        expect(card.inclusions, contains('not market prices'));
        expect(card.exclusions, contains('separate approved quote'));
        expect(
          card.scopeRates.map((rate) => rate.scope).toSet(),
          provider.type.scopes.toSet(),
        );
        for (final (scopeIndex, scope) in provider.type.scopes.indexed) {
          final rate = card.scopeRates.singleWhere(
            (rate) => rate.scope == scope,
          );
          expect(RepairScopeRate.fromJson(rate.toJson()), rate);
          expect(
            rate.minAmountMinor,
            25000 + scopeIndex * 30000 + index * 2500,
          );
          expect(
            rate.maxAmountMinor,
            45000 + scopeIndex * 50000 + index * 2500,
          );
        }
      }
    });

    test(
      'matching signals extend only the four usable appliance sample accounts',
      () {
        final store = DemoMarketplaceStore.prototype(now: _now);
        final ordinary = DemoMarketplaceStore();
        expect(store.matchingProfiles, hasLength(7));
        expect(store.matchingAvailability, hasLength(7));
        expect(
          _registrations(store.providers),
          _registrations(ordinary.providers),
        );
        expect(
          _registrations(store.matchingProviders),
          _registrations(ordinary.matchingProviders),
        );
        expect(store.matchingRules, ordinary.matchingRules);
        expect(store.matchingRules.validate(), isNull);
        for (final id in ordinary.matchingProfiles.keys) {
          final profile = store.matchingProfiles[id]!;
          expect(
            ProviderMatchingProfile.fromJson(_profileJson(profile)),
            profile,
          );
          expect(_profileJson(profile), {
            ..._profileJson(ordinary.matchingProfiles[id]!),
            'consented_at': _now
                .subtract(const Duration(days: 30))
                .toIso8601String(),
            'updated_at': _now
                .subtract(const Duration(days: 1))
                .toIso8601String(),
          });
          expect(
            store.matchingAvailability[id],
            ordinary.matchingAvailability[id],
          );
        }
        for (final (index, sample)
            in DemoMarketplaceStore.maintenanceProviders.indexed) {
          final profile = store.matchingProfiles[sample.id]!;
          expect(
            ProviderMatchingProfile.fromJson(_profileJson(profile)),
            profile,
          );
          expect(profile.providerId, sample.id);
          expect(profile.providerName, sample.name);
          expect(profile.providerName, startsWith('Sample '));
          expect(profile.discoverable, isTrue);
          expect(profile.revision, 1);
          expect(profile.consentedAt, _now.subtract(const Duration(days: 30)));
          expect(profile.updatedAt, _now.subtract(const Duration(days: 1)));
          expect(profile.latitude, closeTo(30.04 + index * .01, .0000001));
          expect(profile.longitude, closeTo(31.24 + index * .01, .0000001));
          expect(profile.experienceYears, {
            DemoMaintenanceStore.categoryId(sample.type): 3 + index * 2,
          });
          final hours = store.matchingAvailability[sample.id]!;
          expect(hours.map((hour) => hour.weekday), [1, 2, 3, 4, 5, 6, 7]);
          for (final hour in hours) {
            expect(ProviderAvailability.fromJson(hour.toJson()), hour);
            expect(hour.startMinute, 540);
            expect(hour.endMinute, 1020);
          }
          expect(
            ProviderProfile(userId: sample.id, availability: hours).validate(),
            isNull,
          );
          expect(store.matchingProviders, isNot(contains(sample.id)));
        }
        expect(store.providers, isNot(contains('demo-provider')));
        expect(store.matchingProfiles, isNot(contains('demo-provider')));
      },
    );
  });

  group('Seeded inspection walkthrough', () {
    late DemoAuthRepository auth;
    late DemoInspectionDispatchStore store;
    late InspectionDispatchRepository inspections;
    late DateTime clock;

    setUp(() {
      clock = _now;
      auth = DemoAuthRepository();
      store = DemoInspectionDispatchStore.prototype(now: clock);
      inspections = InspectionDispatchRepository(
        authRepository: auth,
        demoStore: store,
        now: () => clock,
      );
    });

    tearDown(() async {
      await inspections.dispose();
      await auth.dispose();
    });

    test('both accounts see the same confirmed visit and frozen fee past every deadline', () async {
      final customer = await _login(auth, DemoAuthRepository.customerEmail);
      final client = await fixture.success(
        inspections.loadState(userId: customer.id),
      );
      final request = client.requests.single;
      final offer = client.offers.single;
      final visit = client.visits.single;
      final rate = store.maintenance.versions[offer.fee.rateVersionId]!;
      expect(request.customerId, customer.id);
      expect(request.applianceId, _applianceId(3));
      expect(request.summary, startsWith('Sample: '));
      expect(request.status, InspectionRequestStatus.confirmed);
      expect(request.candidateOfferId, offer.id);
      expect(offer.status, InspectionOfferStatus.accepted);
      expect(offer.providerId, _acTwo);
      expect(rate.providerId, _acTwo);
      expect(rate.validAt(offer.createdAt), isTrue);
      expect(offer.expiresAt.isBefore(clock), isTrue);
      expect(offer.reservationUntil!.isBefore(clock), isTrue);
      expect(visit.status, InspectionVisitStatus.confirmed);
      expect(visit.requestId, request.id);
      expect(visit.offerId, offer.id);
      expect(visit.fee, InspectionFeeSnapshot.fromRate(rate));
      expect(visit.fee.feeMinor, 27500);
      expect(visit.fee.isSample, isTrue);
      expect(visit.address, contains('not a real address'));
      expect(client.events.map((event) => event.kind), [
        'submitted',
        'wave_started',
        'sample_response',
        'visit_confirmed',
      ]);
      final market = store.marketplace;
      final claim = market.capacityClaims.values.single;
      expect(claim.providerId, _acTwo);
      expect(claim.source, DemoCapacitySource.inspectionVisit);
      expect(claim.sourceId, visit.id);
      expect(claim.token, visit.claimToken);
      expect(claim.expiresAt, isNull);
      expect(store.presence, isEmpty);
      expect(market.canAcquireCapacity(_washerTwo, clock), isTrue);
      expect(market.canAcquireCapacity(_acOne, clock), isTrue);
      expect(market.hasPhysicalJob(_washerOne), isTrue);
      expect(market.reviews, isEmpty);

      clock = rate.validUntil.add(const Duration(days: 1));
      final reloaded = await fixture.success(
        inspections.loadState(userId: customer.id),
      );
      expect(reloaded.toJson(), {
        ...client.toJson(),
        'server_time': clock.toIso8601String(),
      });
      final technician = await _login(auth, 'ac2@salahly.demo');
      final tech = await fixture.success(
        inspections.loadState(userId: technician.id),
      );
      expect(tech.requests, isEmpty);
      expect(tech.visits, [visit]);
      expect(tech.offers, [offer]);
      expect(tech.events.map((event) => event.kind), [
        'offer_sent',
        'sample_response',
        'visit_confirmed',
      ]);
      expect(tech.events.first.offerId, offer.id);
      expect(tech.events.last.visitId, visit.id);
      expect(tech.presence, isNull);
      expect(
        await fixture.success(
          inspections.respond(offer.id, userId: technician.id, accept: true),
        ),
        tech,
      );
      final cancelled = await fixture.success(
        inspections.cancel(request.id, userId: technician.id),
      );
      expect(cancelled.visits.single.status, InspectionVisitStatus.cancelled);
      expect(cancelled.visits.single.address, isNull);
      expect(cancelled.visits.single.description, isNull);
      expect(cancelled.events.last.kind, 'cancelled');
      expect(market.canAcquireCapacity(_acTwo, clock), isTrue);
      expect(
        await fixture.success(
          inspections.cancel(request.id, userId: technician.id),
        ),
        cancelled,
      );
      await _login(auth, DemoAuthRepository.customerEmail);
      final replay = await fixture.success(
        inspections.approve(request.id, offerId: offer.id, userId: customer.id),
      );
      expect(replay.visits.single.id, visit.id);
      expect(replay.visits.single.status, InspectionVisitStatus.cancelled);
      expect(replay.visits.single.address, visit.address);
      expect(replay.events.map((event) => event.kind), [
        ...client.events.map((event) => event.kind),
        'cancelled',
      ]);
      expect(market.capacityClaims, isEmpty);
    });

    test('unrelated technicians, onboarding accounts and new customers start clean', () async {
      final request = store.requests.values.single;
      final newProvider = await _register(auth, UserRole.provider);
      final newCustomer = await _register(auth, UserRole.customer);
      for (final email in [
        'ac1@salahly.demo',
        DemoAuthRepository.providerEmail,
        newProvider.email,
        newCustomer.email,
      ]) {
        final account = await _login(auth, email);
        expect(
          await fixture.success(inspections.loadState(userId: account.id)),
          InspectionDispatchState(serverTime: clock),
        );
        await fixture.failure(
          inspections.cancel(request.id, userId: account.id),
          'dispatch.errors.not_found',
        );
        await fixture.failure(
          inspections.loadState(userId: _customerId),
          'dispatch.errors.access',
        );
      }
      expect(
        store.visits.values.single.status,
        InspectionVisitStatus.confirmed,
      );
      expect(store.presence, isEmpty);
    });

    test(
      'a live repository cannot use the inspection prototype as a fallback',
      () async {
        final liveAuth = fixture.SessionAuth(demo: false);
        final live = InspectionDispatchRepository(
          authRepository: liveAuth,
          demoStore: store,
        );
        addTearDown(() async {
          await live.dispose();
          await liveAuth.dispose();
        });
        expect(live.demoStore, isNull);
        await fixture.failure(
          live.loadState(userId: _customerId),
          'dispatch.errors.unavailable',
        );
      },
    );
  });

  group('Prototype through real demo repositories', () {
    late DemoAuthRepository auth;
    late DemoMarketplaceStore store;
    late DemoMaintenanceStore inventory;
    late ProviderRepository providers;
    late ServiceRequestRepository requests;
    late MarketplaceRepository market;
    late MatchingRepository matching;
    late MaintenanceRepository maintenance;

    setUp(() {
      auth = DemoAuthRepository();
      store = DemoMarketplaceStore.prototype(now: _now);
      inventory = DemoMaintenanceStore(marketplace: store);
      providers = ProviderRepository(authRepository: auth);
      requests = ServiceRequestRepository(
        authRepository: auth,
        demoStore: store,
        now: () => _now,
      );
      market = MarketplaceRepository(
        authRepository: auth,
        demoStore: store,
        now: () => _now,
      );
      matching = MatchingRepository(
        authRepository: auth,
        demoStore: store,
        providerRepository: providers,
        now: () => _now,
      );
      maintenance = MaintenanceRepository(
        null,
        auth: auth,
        demoStore: inventory,
        providerRepository: providers,
        now: () => _now,
      );
    });

    tearDown(() async {
      await maintenance.dispose();
      await auth.dispose();
    });

    test('customer compares seeded offers and accepts exactly one with unchanged terms', () async {
      final customer = await _login(auth, DemoAuthRepository.customerEmail);
      final page = await fixture.success(
        requests.loadRequests(userId: customer.id),
      );
      expect(page.items, hasLength(8));
      expect(page.hasMore, isFalse);
      final book = await fixture.success(
        market.loadCustomerQuotes(_requestId(1), userId: customer.id),
      );
      _expectValidBook(book);
      expect(
        book.quotes.map((quote) => quote.amountMinor),
        unorderedEquals([65000, 75000]),
      );
      expect(
        book.quotes.map((quote) => quote.providerId),
        unorderedEquals([_washerOne, _washerTwo]),
      );
      expect(book.job, isNull);
      final selected = book.quotes.singleWhere(
        (quote) => quote.providerId == _washerTwo,
      );
      final competitor = book.quotes.singleWhere(
        (quote) => quote.providerId == _washerOne,
      );
      final before = _marketplaceSnapshot(store);
      await fixture.failure(
        market.acceptQuote(competitor, userId: customer.id, consent: true),
        'marketplace.errors.busy',
      );
      await fixture.failure(
        market.acceptQuote(selected, userId: customer.id, consent: false),
        'marketplace.errors.consent',
      );
      await fixture.failure(
        market.acceptQuote(
          selected.copyWith(revision: 2),
          userId: customer.id,
          consent: true,
        ),
        'marketplace.errors.conflict',
      );
      expect(_marketplaceSnapshot(store), before);

      final job = await fixture.success(
        market.acceptQuote(selected, userId: customer.id, consent: true),
      );
      expect(ServiceJob.fromJson(_jobJson(job)), job);
      _expectJobTerms(job, store.requests[book.requestId]!, selected);
      expect(job.status, JobStatus.selected);
      expect(job.createdAt, _now);
      expect(job.history.single.actorId, customer.id);
      expect(job.history.single.fromStatus, isNull);
      expect(
        store.requests[book.requestId]!.status,
        ServiceRequestStatus.assigned,
      );
      expect(
        store.listings[book.requestId]!.requestStatus,
        ServiceRequestStatus.assigned,
      );
      expect(store.quotes[selected.id]!.status, QuoteStatus.accepted);
      expect(store.quotes[competitor.id]!.status, QuoteStatus.notSelected);
      expect(store.quotes[competitor.id]!.revision, competitor.revision);
      expect(store.quotes[competitor.id]!.updatedAt, _now);
      expect(
        store.jobs.values.where((job) => job.requestId == book.requestId),
        [job],
      );
      expect(store.jobs, hasLength(4));
      expect(
        await fixture.success(
          market.acceptQuote(selected, userId: customer.id, consent: true),
        ),
        job,
      );
      await fixture.failure(
        market.acceptQuote(competitor, userId: customer.id, consent: true),
        'marketplace.errors.conflict',
      );
      final accepted = await fixture.success(
        market.loadCustomerQuotes(book.requestId, userId: customer.id),
      );
      _expectValidBook(accepted);
      expect(accepted.job, job);
      expect(
        accepted.quotes.where((quote) => quote.status == QuoteStatus.accepted),
        hasLength(1),
      );
      expect(store.jobs, hasLength(4));
    });

    test(
      'sample technician advances the washer and customer confirms the plumber',
      () async {
        final washer = await _login(auth, 'washer1@salahly.demo');
        final original = await fixture.success(
          market.loadJob(_jobId(1), userId: washer.id),
        );
        expect(original.status, JobStatus.onTheWay);
        final started = await fixture.success(
          market.transitionJob(
            original,
            JobStatus.inProgress,
            userId: washer.id,
          ),
        );
        final finished = await fixture.success(
          market.transitionJob(
            started,
            JobStatus.awaitingConfirmation,
            userId: washer.id,
          ),
        );
        expect(ServiceJob.fromJson(_jobJson(finished)), finished);
        _expectJobTerms(
          finished,
          store.requests[original.requestId]!,
          store.quotes[original.quoteId]!,
        );
        expect(
          finished.history.take(original.history.length),
          original.history,
        );
        expect(finished.history.last.actorId, washer.id);
        expect(finished.history.last.fromStatus, JobStatus.inProgress);
        expect(finished.history.last.createdAt, _now);
        await fixture.failure(
          market.transitionJob(
            finished,
            JobStatus.completed,
            userId: washer.id,
          ),
          'marketplace.errors.status',
        );
        await fixture.failure(
          market.loadJob(_jobId(3), userId: washer.id),
          'marketplace.errors.not_found',
        );

        final customer = await _login(auth, DemoAuthRepository.customerEmail);
        final plumber = await fixture.success(
          market.loadJob(_jobId(3), userId: customer.id),
        );
        expect(plumber.status, JobStatus.awaitingConfirmation);
        final completed = await fixture.success(
          market.transitionJob(
            plumber,
            JobStatus.completed,
            userId: customer.id,
          ),
        );
        expect(ServiceJob.fromJson(_jobJson(completed)), completed);
        _expectJobTerms(
          completed,
          store.requests[plumber.requestId]!,
          store.quotes[plumber.quoteId]!,
        );
        expect(completed.history.take(plumber.history.length), plumber.history);
        expect(completed.history.last.actorId, customer.id);
        expect(completed.history.last.createdAt, _now);
        expect(completed.status, JobStatus.completed);
        expect(
          await fixture.success(
            market.transitionJob(
              plumber,
              JobStatus.completed,
              userId: customer.id,
            ),
          ),
          completed,
        );
        expect(
          store.requests[plumber.requestId]!.status,
          ServiceRequestStatus.assigned,
        );
        expect(store.quotes[plumber.quoteId]!.status, QuoteStatus.accepted);
        expect(store.jobs[_jobId(2)]!.status, JobStatus.completed);
        expect(store.jobs, hasLength(3));
        expect(store.quotes, hasLength(9));
        expect(inventory.appliances, hasLength(4));
      },
    );

    for (final scenario in const [
      (
        id: _washerOne,
        email: 'washer1@salahly.demo',
        quotes: [1, 4],
        jobs: [1],
        openRequest: 1,
      ),
      (
        id: _washerTwo,
        email: 'washer2@salahly.demo',
        quotes: [2, 5, 9],
        jobs: <int>[],
        openRequest: 1,
      ),
      (
        id: _acOne,
        email: 'ac1@salahly.demo',
        quotes: [3, 7],
        jobs: <int>[],
        openRequest: 2,
      ),
      (
        id: _acTwo,
        email: 'ac2@salahly.demo',
        quotes: [6],
        jobs: [2],
        openRequest: 2,
      ),
      (
        id: _plumberId,
        email: DemoAuthRepository.marketplaceProviderEmail,
        quotes: [8],
        jobs: [3],
        openRequest: 3,
      ),
    ]) {
      test(
        '${scenario.id} sees only its own quotes/jobs and eligible public requests',
        () async {
          final before = _marketplaceSnapshot(store);
          final user = await _login(auth, scenario.email);
          expect(user.id, scenario.id);
          expect(user.role, UserRole.provider);
          expect(user.name, startsWith('Sample '));
          final ownQuotes = await fixture.success(
            market.loadMyQuotes(userId: user.id),
          );
          expect(
            ownQuotes.items.map((item) => item.quote!.id).toSet(),
            scenario.quotes.map(_quoteId).toSet(),
          );
          expect(ownQuotes.hasMore, isFalse);
          for (final opportunity in ownQuotes.items) {
            expect(opportunity.quote!.providerId, user.id);
            expect(opportunity.quote, store.quotes[opportunity.quote!.id]);
            expect(
              opportunity.listing,
              store.listings[opportunity.quote!.requestId],
            );
            expect(
              opportunity.canQuote,
              opportunity.quote!.status == QuoteStatus.pending,
            );
            expect(
              QuoteOpportunity.fromJson({
                'listing': _listingJson(opportunity.listing),
                'quote': _quoteJson(opportunity.quote!),
                'can_quote': opportunity.canQuote,
              }),
              opportunity,
            );
          }
          final jobs = await fixture.success(market.loadJobs(userId: user.id));
          expect(
            jobs.items.map((job) => job.id).toSet(),
            scenario.jobs.map(_jobId).toSet(),
          );
          expect(jobs.hasMore, isFalse);
          for (final job in jobs.items) {
            expect(job.providerId, user.id);
            expect(job.roleFor(user.id), UserRole.provider);
            expect(
              await fixture.success(market.loadJob(job.id, userId: user.id)),
              job,
            );
          }
          final otherJob = store.jobs.values.firstWhere(
            (job) => job.providerId != user.id,
          );
          await fixture.failure(
            market.loadJob(otherJob.id, userId: user.id),
            'marketplace.errors.not_found',
          );
          await fixture.failure(
            requests.loadRequests(userId: user.id),
            'requests.errors.access',
          );
          await fixture.failure(
            market.loadCustomerQuotes(_requestId(1), userId: user.id),
            'marketplace.errors.access',
          );
          await fixture.failure(
            market.loadMyQuotes(userId: _customerId),
            'marketplace.errors.access',
          );
          await fixture.failure(
            market.loadProviderRequest(_requestId(4), userId: user.id),
            'marketplace.errors.not_found',
          );
          final feed = await fixture.success(market.loadFeed(userId: user.id));
          expect(feed.eligible, isTrue);
          expect(feed.items.map((listing) => listing.requestId), [
            _requestId(scenario.openRequest),
          ]);
          expect(feed.items.single.requestStatus, ServiceRequestStatus.open);
          final profile = await fixture.success(providers.loadProfile(user.id));
          expect(
            profile.verification,
            isNull,
            reason: 'Synthetic eligibility must not fabricate credential-review evidence.',
          );
          if (user.id != _plumberId) {
            final rates = await fixture.success(
              maintenance.rateProfile(userId: user.id),
            );
            expect(rates.canPublish, isTrue);
            expect(rates.cards.single.providerId, user.id);
            expect(rates.cards.single.publishedVersion!.isSample, isTrue);
            expect(
              await fixture.success(matching.loadProfile(userId: user.id)),
              store.matchingProfiles[user.id],
            );
          }
          expect(_marketplaceSnapshot(store), before);
        },
      );
    }

    test('public washer and AC matching finds the correct samples without invented reviews', () async {
      await _login(auth, DemoAuthRepository.customerEmail);
      for (final scenario in const [
        (request: 1, providers: [_washerOne, _washerTwo]),
        (request: 2, providers: [_acOne, _acTwo]),
      ]) {
        final query = MatchingQuery(
          requestId: _requestId(scenario.request),
          latitude: '30.04',
          longitude: '31.24',
          locationConsent: true,
          weekday: _now.weekday,
          time: '12:00',
        );
        for (final mode in MatchMode.values) {
          final result = await fixture.success(
            matching.loadMatches(
              query.copyWith(mode: mode),
              userId: _customerId,
            ),
          );
          expect(
            result.items.map((item) => item.providerId).toSet(),
            scenario.providers.toSet(),
          );
          expect(result.hasMore, isFalse);
          expect(result.mode, mode);
          expect(
            MatchResults.fromJson({
              ...fixture.resultsJson(
                query: query.copyWith(mode: mode),
                rules: result.rules,
                items: result.items,
              ),
              'listing': _listingJson(result.listing),
            }),
            result,
          );
          for (final candidate in result.items) {
            expect(
              validProviderMatch(candidate, result.rules, query.requestId),
              isTrue,
            );
            expect(candidate.providerName, startsWith('Sample '));
            expect(candidate.available, isTrue);
            expect(candidate.distanceKm, greaterThanOrEqualTo(0));
            expect(
              candidate.experienceYears,
              store
                  .matchingProfiles[candidate.providerId]!
                  .experienceYears[result.listing.categoryId],
            );
            expect(candidate.evidenceBps, 7500);
            expect(candidate.reviewCount, 0);
            expect(candidate.averageRating, isNull);
            expect(
              candidate.factors
                  .singleWhere((factor) => factor.key == MatchFactorKey.rating)
                  .reason,
              'no_reviews',
            );
            expect(
              candidate.factors
                  .singleWhere(
                    (factor) => factor.key == MatchFactorKey.experience,
                  )
                  .reason,
              'self_reported',
            );
          }
        }
        final withoutSignals = await fixture.success(
          matching.loadMatches(
            MatchingQuery(requestId: query.requestId),
            userId: _customerId,
          ),
        );
        expect(
          withoutSignals.items.map((item) => item.providerId).toSet(),
          scenario.providers.toSet(),
        );
        for (final candidate in withoutSignals.items) {
          expect(candidate.distanceKm, isNull);
          expect(candidate.available, isNull);
          expect(candidate.evidenceBps, 2000);
        }
      }
      await fixture.failure(
        matching.loadMatches(
          MatchingQuery(requestId: _requestId(4)),
          userId: _customerId,
        ),
        'matching.errors.unpublished',
      );
      for (final number in [5, 6, 7, 8]) {
        await fixture.failure(
          matching.loadMatches(
            MatchingQuery(requestId: _requestId(number)),
            userId: _customerId,
          ),
          'matching.errors.status',
        );
      }
    });

    test('ordinary and newly registered providers stay unapproved despite populated samples', () async {
      final before = _marketplaceSnapshot(store);
      final beforeInventory = _maintenanceSnapshot(inventory);
      final ordinary = await _login(auth, DemoAuthRepository.providerEmail);
      final newcomer = await _register(auth, UserRole.provider);
      for (final account in [ordinary, newcomer]) {
        final user = await _login(auth, account.email);
        final empty = await fixture.success(providers.loadProfile(user.id));
        expect(empty.verification, isNull);
        final saved = await fixture.success(
          providers.saveProfile(
            empty.copyWith(
              bio: 'A new provider describing their own appliance experience.',
              skillIds: const [
                'demo-appliance-repair',
                'demo-air-conditioning',
              ],
              serviceAreas: const ['Cairo'],
              availability: fixture.hours,
            ),
          ),
        );
        expect(saved.verification, isNull);
        expect(
          (await fixture.success(matching.loadEligibility(userId: user.id)))
              .eligible,
          isFalse,
        );
        final feed = await fixture.success(market.loadFeed(userId: user.id));
        expect(feed.eligible, isFalse);
        expect(feed.items, isEmpty);
        expect(
          (await fixture.success(market.loadMyQuotes(userId: user.id))).items,
          isEmpty,
        );
        expect(
          (await fixture.success(market.loadJobs(userId: user.id))).items,
          isEmpty,
        );
        await fixture.failure(
          market.saveQuote(
            QuoteDraft(requestId: _requestId(1), amount: '650', duration: '90'),
            userId: user.id,
          ),
          'marketplace.errors.not_found',
        );
        final rates = await fixture.success(
          maintenance.rateProfile(userId: user.id),
        );
        expect(rates.canPublish, isFalse);
        expect(rates.cards, isEmpty);
        final discovery = await fixture.success(
          matching.loadProfile(userId: user.id),
        );
        expect(discovery.discoverable, isFalse);
        expect(discovery.revision, 0);
        await fixture.failure(
          matching.saveProfile(
            ProviderMatchingDraft(
              providerId: user.id,
              discoverable: true,
              consent: true,
            ),
            userId: user.id,
          ),
          'matching.errors.ineligible',
        );
        expect(store.providers, isNot(contains(user.id)));
        expect(store.matchingProfiles, isNot(contains(user.id)));
      }
      expect(_marketplaceSnapshot(store), before);
      expect(_maintenanceSnapshot(inventory), beforeInventory);
    });

    test('discovery-only fixtures remain unloginable and cannot acquire quote eligibility', () async {
      final before = _marketplaceSnapshot(store);
      final assumedAuth = fixture.SessionAuth(demo: true);
      final assumedMarket = MarketplaceRepository(
        authRepository: assumedAuth,
        demoStore: store,
      );
      addTearDown(assumedAuth.dispose);
      for (final id in store.matchingProviders.keys) {
        await fixture.failure(
          auth.login(
            email: '$id@salahly.demo',
            password: DemoAuthRepository.demoPassword,
          ),
          'auth.invalid_credentials',
        );
        expect(store.providers, isNot(contains(id)));
        assumedAuth.change(
          AuthSession(
            user: AppUser(
              id: id,
              email: '$id@example.test',
              name: 'Discovery Fixture',
              role: UserRole.provider,
            ),
          ),
        );
        final feed = await fixture.success(assumedMarket.loadFeed(userId: id));
        expect(feed.eligible, isFalse);
        expect(feed.items, isEmpty);
        expect(
          (await fixture.success(assumedMarket.loadMyQuotes(userId: id))).items,
          isEmpty,
        );
        expect(
          (await fixture.success(assumedMarket.loadJobs(userId: id))).items,
          isEmpty,
        );
        await fixture.failure(
          assumedMarket.saveQuote(
            QuoteDraft(requestId: _requestId(3), amount: '350', duration: '90'),
            userId: id,
          ),
          'marketplace.errors.not_found',
        );
      }
      await _login(auth, DemoAuthRepository.customerEmail);
      final plumbing = await fixture.success(
        matching.loadMatches(
          MatchingQuery(requestId: _requestId(3)),
          userId: _customerId,
        ),
      );
      expect(plumbing.items.map((item) => item.providerId).toSet(), {
        _plumberId,
        ...store.matchingProviders.keys,
      });
      expect(_marketplaceSnapshot(store), before);
    });

    test('new authenticated customer has empty private lists and cannot use sample ownership', () async {
      final before = _marketplaceSnapshot(store);
      final beforeInventory = _maintenanceSnapshot(inventory);
      final customer = await _register(auth, UserRole.customer);
      expect(customer.id, isNot(_customerId));
      expect(customer.role, UserRole.customer);
      expect(
        (await fixture.success(requests.loadRequests(userId: customer.id)))
            .items,
        isEmpty,
      );
      expect(
        (await fixture.success(market.loadJobs(userId: customer.id))).items,
        isEmpty,
      );
      expect(
        await fixture.success(maintenance.appliances(userId: customer.id)),
        isEmpty,
      );
      await fixture.failure(
        requests.loadRequest(_requestId(1), userId: customer.id),
        'requests.errors.not_found',
      );
      await fixture.failure(
        market.loadCustomerQuotes(_requestId(1), userId: customer.id),
        'marketplace.errors.not_found',
      );
      await fixture.failure(
        market.loadJob(_jobId(1), userId: customer.id),
        'marketplace.errors.not_found',
      );
      await fixture.failure(
        market.acceptQuote(
          store.quotes[_quoteId(1)]!,
          userId: customer.id,
          consent: true,
        ),
        'marketplace.errors.not_found',
      );
      await fixture.failure(
        matching.loadMatches(
          MatchingQuery(requestId: _requestId(1)),
          userId: customer.id,
        ),
        'matching.errors.not_found',
      );
      await fixture.failure(
        requests.loadRequests(userId: _customerId),
        'requests.errors.access',
      );
      await fixture.failure(
        maintenance.appliances(userId: _customerId),
        'maintenance.errors.access',
      );
      final sample = inventory.appliances[_applianceId(2)]!;
      await fixture.failure(
        maintenance.archiveAppliance(sample, userId: customer.id),
        'maintenance.errors.access',
      );
      await fixture.failure(
        maintenance.saveAppliance(
          ApplianceDraft.fromAppliance(sample),
          userId: customer.id,
        ),
        'maintenance.errors.not_found',
      );
      expect(_marketplaceSnapshot(store), before);
      expect(_maintenanceSnapshot(inventory), beforeInventory);
      await _login(auth, DemoAuthRepository.customerEmail);
      expect(
        (await fixture.success(requests.loadRequests(userId: _customerId)))
            .items,
        hasLength(8),
      );
      expect(
        await fixture.success(maintenance.appliances(userId: _customerId)),
        hasLength(4),
      );
    });

    test('edits, cancellation, withdrawals and archives survive reads, login and repository recreation', () async {
      await _login(auth, DemoAuthRepository.customerEmail);
      final unknown = inventory.appliances[_applianceId(2)]!;
      final edited = await fixture.success(
        maintenance.saveAppliance(
          ApplianceDraft.fromAppliance(unknown)
              .copyWith(label: 'Sample washer renamed locally'),
          userId: _customerId,
        ),
      );
      final archived = await fixture.success(
        maintenance.archiveAppliance(
          inventory.appliances[_applianceId(1)]!,
          userId: _customerId,
        ),
      );
      final cancelled = await fixture.success(
        requests.cancelRequest(_requestId(2), userId: _customerId),
      );
      expect(edited.revision, 2);
      expect(edited.installedOn, isNull);
      expect(edited.lastServicedOn, isNull);
      expect(archived.archivedAt, _now);
      expect(cancelled.cancelledAt, _now);
      expect(store.quotes[_quoteId(3)]!.status, QuoteStatus.cancelled);
      expect(store.quotes[_quoteId(3)]!.updatedAt, cancelled.cancelledAt);

      await _login(auth, 'washer1@salahly.demo');
      final withdrawnQuote = await fixture.success(
        market.withdrawQuote(store.quotes[_quoteId(1)]!, userId: _washerOne),
      );
      final originalCard = inventory.cards.values.singleWhere(
        (card) => card.providerId == _washerOne,
      );
      final changedCard = await fixture.success(
        maintenance.saveRateCard(
          ProviderRateDraft.fromCard(originalCard)
              .copyWith(inspectionFee: '225.00'),
          userId: _washerOne,
        ),
      );
      expect(changedCard.publishedVersion, originalCard.publishedVersion);
      expect(changedCard.hasUnpublishedChanges, isTrue);
      final withdrawnCard = await fixture.success(
        maintenance.withdrawRateCard(changedCard, userId: _washerOne),
      );
      final discovery = await fixture.success(
        matching.saveProfile(
          ProviderMatchingDraft.fromProfile(store.matchingProfiles[_washerOne]!)
              .copyWith(discoverable: false),
          userId: _washerOne,
        ),
      );
      expect(discovery.discoverable, isFalse);
      final after = _marketplaceSnapshot(store);
      final afterInventory = _maintenanceSnapshot(inventory);
      await fixture.success(auth.logout());
      await fixture.failure(
        requests.loadRequests(userId: _customerId),
        'requests.errors.access',
      );
      await _login(auth, DemoAuthRepository.customerEmail);
      final rebuiltRequests = ServiceRequestRepository(
        authRepository: auth,
        demoStore: store,
      );
      final rebuiltMarket = MarketplaceRepository(
        authRepository: auth,
        demoStore: store,
      );
      final rebuiltMatching = MatchingRepository(
        authRepository: auth,
        demoStore: store,
      );
      final rebuiltMaintenance = MaintenanceRepository(
        null,
        auth: auth,
        demoStore: inventory,
      );
      addTearDown(rebuiltMaintenance.dispose);
      for (var read = 0; read < 2; read++) {
        final items = await fixture.success(
          rebuiltMaintenance.appliances(userId: _customerId),
        );
        expect(items, hasLength(3));
        expect(items, contains(edited));
        expect(items.map((item) => item.id), isNot(contains(archived.id)));
        expect(inventory.appliances[archived.id], archived);
        expect(
          await fixture.success(
            rebuiltRequests.loadRequest(cancelled.id, userId: _customerId),
          ),
          cancelled,
        );
        final book = await fixture.success(
          rebuiltMarket.loadCustomerQuotes(cancelled.id, userId: _customerId),
        );
        _expectValidBook(book);
        expect(book.listing!.requestStatus, ServiceRequestStatus.cancelled);
        expect(book.quotes.single.status, QuoteStatus.cancelled);
        final matches = await fixture.success(
          rebuiltMatching.loadMatches(
            MatchingQuery(requestId: _requestId(1)),
            userId: _customerId,
          ),
        );
        expect(matches.items.map((item) => item.providerId), [_washerTwo]);
      }
      await _login(auth, 'washer1@salahly.demo');
      expect(
        (await fixture.success(rebuiltMarket.loadMyQuotes(userId: _washerOne)))
            .items
            .map((item) => item.quote),
        contains(withdrawnQuote),
      );
      expect(
        (await fixture.success(
          rebuiltMaintenance.rateProfile(userId: _washerOne),
        )).cards.single,
        withdrawnCard,
      );
      expect(
        await fixture.success(rebuiltMatching.loadProfile(userId: _washerOne)),
        discovery,
      );
      expect(_marketplaceSnapshot(store), after);
      expect(_maintenanceSnapshot(inventory), afterInventory);
      expect(store.prototypeSeededAt, _now);
    });

    test('live repositories with populated injections fail closed without any client', () async {
      final customer = await _login(auth, DemoAuthRepository.customerEmail);
      final liveAuth = fixture.SessionAuth(demo: false)
        ..session = AuthSession(user: customer);
      final liveRequests = ServiceRequestRepository(
        authRepository: liveAuth,
        demoStore: store,
      );
      final liveMarket = MarketplaceRepository(
        authRepository: liveAuth,
        demoStore: store,
      );
      final liveMatching = MatchingRepository(
        authRepository: liveAuth,
        demoStore: store,
      );
      final liveMaintenance = MaintenanceRepository(
        null,
        auth: liveAuth,
        demoStore: inventory,
      );
      addTearDown(() async {
        await liveMaintenance.dispose();
        await liveAuth.dispose();
      });
      final before = _marketplaceSnapshot(store);
      final beforeInventory = _maintenanceSnapshot(inventory);
      expect(liveRequests.isDemo, isFalse);
      expect(liveMarket.isDemo, isFalse);
      expect(liveMatching.isDemo, isFalse);
      expect(liveMaintenance.isDemo, isFalse);
      await fixture.failure(
        liveRequests.loadRequests(userId: customer.id),
        'errors.database_setup',
      );
      await fixture.failure(
        liveRequests.loadRequest(_requestId(1), userId: customer.id),
        'errors.database_setup',
      );
      await fixture.failure(
        liveRequests.cancelRequest(_requestId(1), userId: customer.id),
        'errors.database_setup',
      );
      await fixture.failure(
        liveMarket.loadCustomerQuotes(_requestId(1), userId: customer.id),
        'errors.database_setup',
      );
      await fixture.failure(
        liveMarket.loadJobs(userId: customer.id),
        'errors.database_setup',
      );
      await fixture.failure(
        liveMarket.acceptQuote(
          store.quotes[_quoteId(1)]!,
          userId: customer.id,
          consent: true,
        ),
        'errors.database_setup',
      );
      await fixture.failure(
        liveMatching.loadMatches(
          MatchingQuery(requestId: _requestId(1)),
          userId: customer.id,
        ),
        'errors.database_setup',
      );
      await fixture.failure(
        liveMaintenance.appliances(userId: customer.id),
        'maintenance.errors.unavailable',
      );
      await fixture.failure(
        liveMaintenance.archiveAppliance(
          inventory.appliances[_applianceId(1)]!,
          userId: customer.id,
        ),
        'maintenance.errors.unavailable',
      );
      expect(_marketplaceSnapshot(store), before);
      expect(_maintenanceSnapshot(inventory), beforeInventory);
    });
  });

  group('StateWrapper prototype composition', () {
    testWidgets(
      'default demo shares its graph and preserves changes across provider rebuilds',
      (tester) async {
        late _Composition current;
        late InspectionDispatchRepository Function() inspections;
        late StateSetter rebuild;
        await tester.pumpWidget(
          StatefulBuilder(
            builder: (context, setState) {
              rebuild = setState;
              return StateWrapper(
                child: Builder(
                  builder: (context) {
                    current = _Composition.read(context);
                    inspections = () =>
                        context.read<InspectionDispatchRepository>();
                    return const SizedBox.shrink();
                  },
                ),
              );
            },
          ),
        );
        await tester.pumpAndSettle();
        final initial = current;
        expect(initial.auth.isDemo, isTrue);
        expect(initial.requests.demoStore.prototypeSeededAt, isNotNull);
        late AppUser customer;
        late CustomerAppliance archived;
        late ServiceRequest cancelled;
        late InspectionVisit cancelledVisit;
        late Map<String, Object?> after;
        // Repository futures use real async; pumping and rebuilding stay in the test zone.
        await tester.runAsync(() async {
          customer = await _login(
            initial.auth,
            DemoAuthRepository.customerEmail,
          );
          // Opening the ordinary marketplace first must already see AC Two's slot taken.
          expect(
            initial.market.demoStore.capacityClaims[_acTwo]?.source,
            DemoCapacitySource.inspectionVisit,
          );
          final dispatch = inspections();
          expect(
            dispatch.demoStore!.maintenance,
            same(initial.maintenance.demoStore),
          );
          final visit = (await fixture.success(
            dispatch.loadState(userId: customer.id),
          )).visits.single;
          cancelledVisit = (await fixture.success(
            dispatch.cancel(visit.requestId, userId: customer.id),
          )).visits.single;
          expect(cancelledVisit.status, InspectionVisitStatus.cancelled);
          expect(
            (await fixture.success(
              initial.requests.loadRequests(userId: customer.id),
            )).items,
            hasLength(8),
          );
          expect(
            (await fixture.success(
              initial.market.loadJobs(userId: customer.id),
            )).items,
            hasLength(3),
          );
          expect(
            (await fixture.success(
              initial.market.loadCustomerQuotes(
                _requestId(1),
                userId: customer.id,
              ),
            )).quotes,
            hasLength(2),
          );
          expect(
            (await fixture.success(
              initial.matching.loadMatches(
                MatchingQuery(requestId: _requestId(1)),
                userId: customer.id,
              ),
            )).items.map((item) => item.providerId).toSet(),
            {_washerOne, _washerTwo},
          );
          final appliances = await fixture.success(
            initial.maintenance.appliances(userId: customer.id),
          );
          expect(appliances, hasLength(4));
          expect(
            appliances.every((item) => item.customerId == customer.id),
            isTrue,
          );
          archived = await fixture.success(
            initial.maintenance.archiveAppliance(
              appliances.first,
              userId: customer.id,
            ),
          );
          cancelled = await fixture.success(
            initial.requests.cancelRequest(_requestId(1), userId: customer.id),
          );
          final book = await fixture.success(
            initial.market.loadCustomerQuotes(
              cancelled.id,
              userId: customer.id,
            ),
          );
          expect(book.listing!.requestStatus, ServiceRequestStatus.cancelled);
          expect(
            book.quotes.every((quote) => quote.status == QuoteStatus.cancelled),
            isTrue,
          );
          await fixture.failure(
            initial.matching.loadMatches(
              MatchingQuery(requestId: cancelled.id),
              userId: customer.id,
            ),
            'matching.errors.status',
          );
          // Removing the unpublished row makes accidental reinsertion observable too.
          initial.requests.demoStore.requests.remove(_requestId(4));
          after = _marketplaceSnapshot(initial.requests.demoStore);
          await fixture.success(initial.auth.logout());
          await _login(initial.auth, 'washer1@salahly.demo');
        });
        rebuild(() {});
        await tester.pumpAndSettle();
        _expectSameComposition(current, initial);
        await tester.runAsync(() async {
          expect(
            (await fixture.success(current.market.loadJobs(userId: _washerOne)))
                .items
                .single
                .id,
            _jobId(1),
          );
          expect(
            (await fixture.success(
              current.maintenance.rateProfile(userId: _washerOne),
            )).cards.single.publishedVersion!.isSample,
            isTrue,
          );
          await fixture.success(current.auth.logout());
          await _login(current.auth, DemoAuthRepository.customerEmail);
        });
        rebuild(() {});
        await tester.pumpAndSettle();
        _expectSameComposition(current, initial);
        await tester.runAsync(() async {
          expect(
            (await fixture.success(
              current.requests.loadRequests(userId: customer.id),
            )).items,
            hasLength(7),
          );
          final retained = await fixture.success(
            current.maintenance.appliances(userId: customer.id),
          );
          expect(retained, hasLength(3));
          expect(retained.map((item) => item.id), isNot(contains(archived.id)));
          expect(
            await fixture.success(
              current.requests.loadRequest(cancelled.id, userId: customer.id),
            ),
            cancelled,
          );
          expect(
            (await fixture.success(
              inspections().loadState(userId: customer.id),
            )).visits,
            [cancelledVisit],
          );
          expect(initial.market.demoStore.capacityClaims[_acTwo], isNull);
        });
        expect(_marketplaceSnapshot(current.requests.demoStore), after);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'injected empty request repository is honored by every derived demo repository',
      (tester) async {
        final auth = DemoAuthRepository();
        final store = DemoMarketplaceStore();
        final revoked = DemoMarketplaceProvider(
          skillIds: const ['demo-appliance-repair'],
          serviceAreas: const ['Cairo'],
          verified: false,
        );
        store.providers[_washerOne] = revoked;
        final requests = ServiceRequestRepository(
          authRepository: auth,
          demoStore: store,
        );
        final before = _marketplaceSnapshot(store);
        late _Composition current;
        late InspectionDispatchRepository inspections;
        Widget build() => StateWrapper(
          authRepository: auth,
          serviceRequestRepository: requests,
          child: Builder(
            builder: (context) {
              current = _Composition.read(context);
              inspections = context.read<InspectionDispatchRepository>();
              return const SizedBox.shrink();
            },
          ),
        );
        await tester.pumpWidget(build());
        await tester.pumpAndSettle();
        final initial = current;
        expect(current.requests, same(requests));
        expect(current.requests.demoStore, same(store));
        expect(inspections.demoStore!.marketplace, same(store));
        expect(inspections.demoStore!.visits, isEmpty);
        expect(inspections.demoStore!.offers, isEmpty);
        await tester.runAsync(() async {
          await _login(auth, DemoAuthRepository.customerEmail);
          expect(
            (await fixture.success(
              current.requests.loadRequests(userId: _customerId),
            )).items,
            isEmpty,
          );
          expect(
            (await fixture.success(
              current.market.loadJobs(userId: _customerId),
            )).items,
            isEmpty,
          );
          expect(
            await fixture.success(
              current.maintenance.appliances(userId: _customerId),
            ),
            isEmpty,
          );
          await fixture.failure(
            current.market.loadCustomerQuotes(
              _requestId(1),
              userId: _customerId,
            ),
            'marketplace.errors.not_found',
          );
          await fixture.failure(
            current.matching.loadMatches(
              MatchingQuery(requestId: _requestId(1)),
              userId: _customerId,
            ),
            'matching.errors.not_found',
          );
          await _login(auth, 'washer1@salahly.demo');
          final rates = await fixture.success(
            current.maintenance.rateProfile(userId: _washerOne),
          );
          expect(rates.cards.single.publishedVersion!.isSample, isTrue);
          expect(rates.canPublish, isFalse);
        });
        await tester.pumpWidget(build());
        await tester.pumpAndSettle();
        _expectSameComposition(current, initial);
        expect(_marketplaceSnapshot(store), before);
        expect(store.providers[_washerOne], same(revoked));
        expect(store.prototypeSeededAt, isNull);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'app-owned seeding never replaces or populates injected marketplace or maintenance stores',
      (tester) async {
        final auth = DemoAuthRepository();
        final store = DemoMarketplaceStore();
        final inventory = DemoMaintenanceStore(marketplace: store, now: _now);
        final market = MarketplaceRepository(
          authRepository: auth,
          demoStore: store,
        );
        final matching = MatchingRepository(
          authRepository: auth,
          demoStore: store,
        );
        final maintenance = MaintenanceRepository(
          null,
          auth: auth,
          demoStore: inventory,
        );
        final before = _marketplaceSnapshot(store);
        final beforeInventory = _maintenanceSnapshot(inventory);
        late _Composition current;
        await tester.pumpWidget(
          StateWrapper(
            authRepository: auth,
            marketplaceRepository: market,
            matchingRepository: matching,
            maintenanceRepository: maintenance,
            child: Builder(
              builder: (context) {
                current = _Composition.read(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(current.market, same(market));
        expect(current.matching, same(matching));
        expect(current.maintenance, same(maintenance));
        expect(current.requests.demoStore, isNot(same(store)));
        expect(current.requests.demoStore.prototypeSeededAt, isNotNull);
        await tester.runAsync(() async {
          await _login(auth, DemoAuthRepository.customerEmail);
          expect(
            (await fixture.success(
              current.requests.loadRequests(userId: _customerId),
            )).items,
            hasLength(8),
          );
          expect(
            (await fixture.success(
              current.market.loadJobs(userId: _customerId),
            )).items,
            isEmpty,
          );
          expect(
            await fixture.success(
              current.maintenance.appliances(userId: _customerId),
            ),
            isEmpty,
          );
          await fixture.failure(
            current.market.loadCustomerQuotes(
              _requestId(1),
              userId: _customerId,
            ),
            'marketplace.errors.not_found',
          );
          await fixture.failure(
            current.matching.loadMatches(
              MatchingQuery(requestId: _requestId(1)),
              userId: _customerId,
            ),
            'matching.errors.not_found',
          );
        });
        expect(_marketplaceSnapshot(store), before);
        expect(_maintenanceSnapshot(inventory), beforeInventory);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  });
}

String _seedId(String prefix, int number) =>
    '$prefix-0000-4000-8000-${number.toString().padLeft(12, '0')}';
String _requestId(int number) => _seedId('73100000', number);
String _quoteId(int number) => _seedId('73200000', number);
String _jobId(int number) => _seedId('73300000', number);
String _applianceId(int number) => _seedId('73500000', number);

Future<AppUser> _login(AuthRepository auth, String email) => fixture.success(
  auth.login(email: email, password: DemoAuthRepository.demoPassword),
);

Future<AppUser> _register(DemoAuthRepository auth, UserRole role) async {
  final email = 'new-${role.name}@salahly.demo';
  expect(
    await fixture.success(
      auth.signUp(
        name: 'New ${role.name}',
        email: email,
        password: DemoAuthRepository.demoPassword,
        role: role,
      ),
    ),
    SignUpResult.confirmationRequired,
  );
  await fixture.failure(
    auth.login(email: email, password: DemoAuthRepository.demoPassword),
    'auth.email_not_confirmed',
  );
  await fixture.success(
    auth.confirmEmail(email: email, code: DemoAuthRepository.demoCode),
  );
  return _login(auth, email);
}

Map<String, Object?> _marketplaceSnapshot(DemoMarketplaceStore store) => {
  'seeded_at': store.prototypeSeededAt,
  'requests': {...store.requests},
  'listings': {...store.listings},
  'quotes': {...store.quotes},
  'jobs': {...store.jobs},
  'profiles': {...store.matchingProfiles},
  'availability': {
    for (final entry in store.matchingAvailability.entries)
      entry.key: [...entry.value],
  },
  'providers': _registrations(store.providers),
  'discovery_only': _registrations(store.matchingProviders),
  'rules': store.matchingRules,
};

Map<String, List<Object>> _registrations(
  Map<String, DemoMarketplaceProvider> providers,
) => {
  for (final entry in providers.entries)
    entry.key: [
      [...entry.value.skillIds],
      [...entry.value.serviceAreas],
      entry.value.verified,
      entry.value.role,
    ],
};

Map<String, Object?> _maintenanceSnapshot(DemoMaintenanceStore store) => {
  'appliances': {...store.appliances},
  'cards': {...store.cards},
  'versions': {...store.versions},
};

Map<String, dynamic> _listingJson(MarketplaceListing listing) => {
  'request_id': listing.requestId,
  'category_id': listing.categoryId,
  'category_name_en': listing.categoryNameEn,
  'category_name_ar': listing.categoryNameAr,
  'category_icon_key': listing.categoryIconKey,
  'summary': listing.summary,
  'city': listing.city,
  'published_at': listing.publishedAt.toIso8601String(),
  'request_status': listing.requestStatus.name,
};

Map<String, dynamic> _quoteJson(ProviderQuote quote) => {
  'id': quote.id,
  'request_id': quote.requestId,
  'provider_id': quote.providerId,
  'provider_name': quote.providerName,
  'amount_minor': quote.amountMinor,
  'currency': quote.currency,
  'duration_minutes': quote.durationMinutes,
  'notes': quote.notes,
  'revision': quote.revision,
  'status': quote.status.wireName,
  'created_at': quote.createdAt.toIso8601String(),
  'updated_at': quote.updatedAt.toIso8601String(),
};

Map<String, dynamic> _jobJson(ServiceJob job) => {
  'id': job.id,
  'request_id': job.requestId,
  'quote_id': job.quoteId,
  'quote_revision': job.quoteRevision,
  'customer_id': job.customerId,
  'provider_id': job.providerId,
  'provider_name': job.providerName,
  'amount_minor': job.amountMinor,
  'currency': job.currency,
  'duration_minutes': job.durationMinutes,
  'notes': job.notes,
  'status': job.status.wireName,
  'created_at': job.createdAt.toIso8601String(),
  'updated_at': job.updatedAt.toIso8601String(),
  'request_title': job.requestTitle,
  'request_description': job.requestDescription,
  'city': job.city,
  'address': job.address,
  'preferred_at': job.preferredAt?.toIso8601String(),
  'history': [
    for (final event in job.history)
      {
        'id': event.id,
        'from_status': event.fromStatus?.wireName,
        'status': event.status.wireName,
        'actor_id': event.actorId,
        'created_at': event.createdAt.toIso8601String(),
      },
  ],
};

Map<String, dynamic> _profileJson(ProviderMatchingProfile profile) => {
  'provider_id': profile.providerId,
  'provider_name': profile.providerName,
  'discoverable': profile.discoverable,
  'latitude': profile.latitude,
  'longitude': profile.longitude,
  'experience_years': {...profile.experienceYears},
  'revision': profile.revision,
  'consented_at': profile.consentedAt?.toIso8601String(),
  'updated_at': profile.updatedAt?.toIso8601String(),
};

void _expectJobTerms(
  ServiceJob job,
  ServiceRequest request,
  ProviderQuote quote,
) {
  expect(job.requestId, request.id);
  expect(job.customerId, request.customerId);
  expect(job.quoteId, quote.id);
  expect(job.quoteRevision, quote.revision);
  expect(job.providerId, quote.providerId);
  expect(job.providerName, quote.providerName);
  expect(job.amountMinor, quote.amountMinor);
  expect(job.currency, quote.currency);
  expect(job.durationMinutes, quote.durationMinutes);
  expect(job.notes, quote.notes);
  expect(job.requestTitle, request.title);
  expect(job.requestDescription, request.description);
  expect(job.city, request.city);
  expect(job.address, request.address);
  expect(job.preferredAt, request.preferredAt);
}

void _expectValidBook(CustomerQuoteBook book) {
  expect(
    CustomerQuoteBook.fromJson({
      'request_id': book.requestId,
      'customer_id': book.customerId,
      'request_status': book.requestStatus.name,
      'listing': book.listing == null ? null : _listingJson(book.listing!),
      'quotes': book.quotes.map(_quoteJson).toList(),
      'has_more': book.hasMore,
      'job': book.job == null ? null : _jobJson(book.job!),
    }),
    book,
  );
}

class _Composition {
  _Composition.read(BuildContext context)
    : auth = context.read<AuthRepository>(),
      requests = context.read<ServiceRequestRepository>(),
      market = context.read<MarketplaceRepository>(),
      matching = context.read<MatchingRepository>(),
      maintenance = context.read<MaintenanceRepository>();

  final AuthRepository auth;
  final ServiceRequestRepository requests;
  final MarketplaceRepository market;
  final MatchingRepository matching;
  final MaintenanceRepository maintenance;
}

void _expectSameComposition(_Composition actual, _Composition original) {
  expect(actual.auth, same(original.auth));
  expect(actual.requests, same(original.requests));
  expect(actual.market, same(original.market));
  expect(actual.matching, same(original.matching));
  expect(actual.maintenance, same(original.maintenance));
}
