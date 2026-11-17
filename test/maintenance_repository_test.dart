import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:salahly/src/data/models/auth_session.dart';
import 'package:salahly/src/data/models/maintenance.dart';
import 'package:salahly/src/data/models/marketplace.dart';
import 'package:salahly/src/data/models/provider_profile.dart';
import 'package:salahly/src/data/models/service_category.dart';
import 'package:salahly/src/data/models/service_request.dart';
import 'package:salahly/src/data/models/user_model.dart';
import 'package:salahly/src/data/models/verification_document.dart';
import 'package:salahly/src/data/repositories/catalog_repository.dart';
import 'package:salahly/src/data/repositories/demo_auth_repository.dart';
import 'package:salahly/src/data/repositories/demo_maintenance_store.dart';
import 'package:salahly/src/data/repositories/demo_marketplace_store.dart';
import 'package:salahly/src/data/repositories/maintenance_repository.dart';
import 'package:salahly/src/data/repositories/marketplace_repository.dart';
import 'package:salahly/src/data/repositories/provider_repository.dart';
import 'package:salahly/src/data/repositories/service_request_repository.dart';
import 'package:salahly/src/utils/failure.dart';
import 'package:salahly/src/utils/typedefs.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'maintenance_fixtures.dart' as fixture;

void main() {
  group('MaintenanceRepository demo', () {
    late fixture.SessionAuth auth;
    late DemoMarketplaceStore marketplace;
    late DemoMaintenanceStore store;
    late ProviderRepository providers;
    late _MutableCatalog catalog;
    late MaintenanceRepository repository;

    setUp(() {
      auth = fixture.SessionAuth(demo: true);
      marketplace = DemoMarketplaceStore();
      store = DemoMaintenanceStore(
        marketplace: marketplace,
        now: fixture.instant,
      );
      providers = ProviderRepository(authRepository: auth);
      catalog = _MutableCatalog();
      repository = MaintenanceRepository(
        null,
        auth: auth,
        providerRepository: providers,
        catalogRepository: catalog,
        demoStore: store,
        now: () => fixture.instant,
      );
    });

    tearDown(() async {
      await repository.dispose();
      expect(auth.hasListeners, isFalse);
      await auth.dispose();
    });

    test('two labelled synthetic providers per appliance type are usable registry entries', () async {
      expect(DemoMaintenanceStore.sampleProviders, hasLength(4));
      expect(store.cards, hasLength(4));
      expect(store.versions, hasLength(4));
      expect(store.appliances, isEmpty);
      expect(
        marketplace.providers,
        contains(DemoMarketplaceStore.sampleProviderId),
      );
      for (final type in ApplianceType.values) {
        final samples = DemoMaintenanceStore.sampleProviders.where(
          (sample) => sample.type == type,
        );
        expect(samples, hasLength(2));
        final items = store.cards.values
            .where((card) => card.type == type)
            .toList();
        expect(items, hasLength(2));
        expect(
          items.map((card) => card.inspectionFeeMinor).toSet(),
          hasLength(2),
        );
        for (final sample in samples) {
          expect(sample.name, startsWith('Sample '));
          final registration = marketplace.providers[sample.id]!;
          expect(registration.role, UserRole.provider);
          expect(registration.verified, isTrue);
          expect(registration.skillIds, [
            DemoMaintenanceStore.categoryId(type),
          ]);
          expect(registration.serviceAreas, ['Cairo', 'القاهرة']);
          expect(marketplace.matchingProviders, isNot(contains(sample.id)));
          final card = items.singleWhere(
            (card) => card.providerId == sample.id,
          );
          expect(card.isActive, isTrue);
          expect(card.revision, 2);
          expect(card.hasUnpublishedChanges, isFalse);
          expect(card.inclusions, contains('SYNTHETIC SAMPLE'));
          expect(card.inclusions, contains('not market prices'));
          expect(card.exclusions, contains('separate approved quote'));
          expect(
            card.scopeRates.map((rate) => rate.scope).toSet(),
            type.scopes.toSet(),
          );
          expect(card.publishedVersion!.sourceKind, 'demo_sample');
          expect(card.publishedVersion!.validAt(fixture.instant), isTrue);
          expect(
            store.versions[card.publishedVersion!.id],
            card.publishedVersion,
          );
          expect(ProviderRateCard.fromJson(card.toJson()), card);
        }
      }
      expect(
        DemoMaintenanceStore.sampleRules.map((rule) => rule.type).toSet(),
        ApplianceType.values.toSet(),
      );
      for (final rule in DemoMaintenanceStore.sampleRules) {
        expect(rule.code, startsWith('sample_'));
        expect(rule.sourceKind, 'demo_sample');
        expect(rule.intervalMonths, greaterThan(0));
      }
      expect(marketplace.quotes, isEmpty);
      expect(marketplace.jobs, isEmpty);
    });

    test('constructing another maintenance store cannot restore revoked marketplace eligibility', () async {
      final freshMarketplace = DemoMarketplaceStore();
      final sample = _sampleUser();
      expect(freshMarketplace.providers, contains(sample.id));
      final revoked = DemoMarketplaceProvider(
        skillIds: const [],
        serviceAreas: const ['Giza'],
        verified: false,
      );
      freshMarketplace.providers[sample.id] = revoked;
      final freshStore = DemoMaintenanceStore(
        marketplace: freshMarketplace,
        now: fixture.instant,
      );
      expect(freshMarketplace.providers[sample.id], same(revoked));
      final maintenance = MaintenanceRepository(
        null,
        auth: auth,
        demoStore: freshStore,
      );
      addTearDown(maintenance.dispose);
      auth.change(AuthSession(user: sample));
      final profile = await fixture.success(
        maintenance.rateProfile(userId: sample.id),
      );
      expect(profile.canPublish, isFalse);
      expect(profile.eligibleTypes, isEmpty);
      expect(profile.serviceAreas, ['Giza']);
      expect(profile.cards.single.publishedVersion!.isSample, isTrue);
      await fixture.failure(
        maintenance.publishRateCard(profile.cards.single, userId: sample.id),
        'maintenance.errors.ineligible',
      );
      expect(freshMarketplace.providers[sample.id], same(revoked));
    });

    test('sample accounts authenticate with their advertised IDs and can use the existing marketplace', () async {
      final demoAuth = DemoAuthRepository();
      final maintenance = MaintenanceRepository(
        null,
        auth: demoAuth,
        demoStore: store,
        now: () => fixture.instant,
      );
      addTearDown(() async {
        await maintenance.dispose();
        await demoAuth.dispose();
      });
      final requests = ServiceRequestRepository(
        authRepository: demoAuth,
        demoStore: marketplace,
        now: () => fixture.instant,
      );
      final market = MarketplaceRepository(
        authRepository: demoAuth,
        demoStore: marketplace,
        now: () => fixture.instant,
      );
      final customer = await fixture.success(
        demoAuth.login(
          email: DemoAuthRepository.customerEmail,
          password: DemoAuthRepository.demoPassword,
        ),
      );
      final requestIds = <ApplianceType, String>{};
      for (final (index, type) in ApplianceType.values.indexed) {
        final request = await fixture.success(
          requests.submitRequest(
            ServiceRequestDraft(
              id: fixture.id(700 + index),
              categoryId: DemoMaintenanceStore.categoryId(type),
              title: 'Appliance needs inspection',
              description:
                  'An appliance needs a professional fault assessment.',
              city: 'Cairo',
              address: '17 Private Street, apartment 42',
              preferredAt: fixture.instant.add(const Duration(days: 2)),
              consent: true,
            ),
            userId: customer.id,
          ),
        );
        requestIds[type] = request.id;
        await fixture.success(
          market.publishListing(
            request.id,
            userId: customer.id,
            summary: 'An appliance needs a professional inspection.',
            city: 'Cairo',
            consent: true,
          ),
        );
      }
      for (final sample in DemoMaintenanceStore.sampleProviders) {
        final user = await fixture.success(
          demoAuth.login(
            email: sample.email,
            password: DemoAuthRepository.demoPassword,
          ),
        );
        expect(user.id, sample.id);
        expect(user.role, UserRole.provider);
        expect(user.name, sample.name);
        final profile = await fixture.success(
          maintenance.rateProfile(userId: user.id),
        );
        expect(profile.canPublish, isTrue);
        expect(profile.eligibleTypes, [sample.type]);
        expect(profile.cards.single.providerId, user.id);
        final feed = await fixture.success(market.loadFeed(userId: user.id));
        expect(feed.eligible, isTrue);
        final quote = await fixture.success(
          market.saveQuote(
            QuoteDraft(
              requestId: requestIds[sample.type]!,
              amount: '200',
              duration: '60',
              notes: 'Synthetic inspection-only offer.',
            ),
            userId: user.id,
          ),
        );
        expect(quote.providerId, sample.id);
        expect(quote.status, QuoteStatus.pending);
        expect(quote.requestId, requestIds[sample.type]);
      }
      expect(marketplace.quotes, hasLength(4));
      expect(marketplace.jobs, isEmpty);
      expect(store.appliances, isEmpty);
    });

    test('an explicit shared store persists only the current customer across repository recreation', () async {
      final first = await fixture.success(
        repository.saveAppliance(
          fixture.applianceDraft(),
          userId: fixture.customerId,
        ),
      );
      auth.change(const AuthSession(user: fixture.otherCustomer));
      expect(
        await fixture.success(repository.appliances(userId: fixture.otherId)),
        isEmpty,
      );
      final second = await fixture.success(
        repository.saveAppliance(
          fixture
              .applianceDraft(id: fixture.id(2))
              .copyWith(label: 'Other private washer'),
          userId: fixture.otherId,
        ),
      );
      expect(
        await fixture.success(repository.appliances(userId: fixture.otherId)),
        [second],
      );
      await fixture.failure(
        repository.saveAppliance(
          ApplianceDraft.fromAppliance(first),
          userId: fixture.otherId,
        ),
        'maintenance.errors.not_found',
      );
      await fixture.failure(
        repository.archiveAppliance(first, userId: fixture.otherId),
        'maintenance.errors.access',
      );
      auth.change(const AuthSession(user: fixture.customer));
      final recreated = MaintenanceRepository(
        null,
        auth: auth,
        demoStore: store,
      );
      final isolated = MaintenanceRepository(null, auth: auth);
      addTearDown(recreated.dispose);
      addTearDown(isolated.dispose);
      final owned = await fixture.success(
        recreated.appliances(userId: fixture.customerId),
      );
      expect(owned, [first]);
      expect(() => owned.clear(), throwsUnsupportedError);
      expect(
        await fixture.success(isolated.appliances(userId: fixture.customerId)),
        isEmpty,
      );
      expect(store.appliances.values.toSet(), {first, second});
      expect(repository.hasPendingMutation(userId: fixture.otherId), isFalse);
    });

    test('save, edit and archive never invent installation or service dates or mutate old values', () async {
      final original = await fixture.success(
        repository.saveAppliance(
          fixture.applianceDraft(),
          userId: fixture.customerId,
        ),
      );
      expect(original.revision, 1);
      expect(original.installedOn, isNull);
      expect(original.lastServicedOn, isNull);
      expect(original.createdAt, fixture.instant);
      final edited = await fixture.success(
        repository.saveAppliance(
          ApplianceDraft.fromAppliance(original).copyWith(
            label: ' Updated washer ',
            brand: ' Brand ',
            model: ' Model 2 ',
          ),
          userId: fixture.customerId,
        ),
      );
      expect(edited.revision, 2);
      expect(edited.label, 'Updated washer');
      expect(edited.brand, 'Brand');
      expect(edited.model, 'Model 2');
      expect(edited.updatedAt.isAfter(original.updatedAt), isTrue);
      expect(edited.createdAt, original.createdAt);
      final archived = await fixture.success(
        repository.archiveAppliance(edited, userId: fixture.customerId),
      );
      expect(archived.revision, 3);
      expect(archived.archivedAt, archived.updatedAt);
      expect(archived.createdAt, original.createdAt);
      expect(archived.installedOn, isNull);
      expect(archived.lastServicedOn, isNull);
      expect(archived.brand, edited.brand);
      expect(archived.model, edited.model);
      expect(original.label, 'Kitchen washer');
      expect(original.archivedAt, isNull);
      expect(edited.archivedAt, isNull);
      expect(
        await fixture.success(
          repository.appliances(userId: fixture.customerId),
        ),
        isEmpty,
      );
      expect(store.appliances[original.id], archived);
      await fixture.failure(
        repository.saveAppliance(
          ApplianceDraft.fromAppliance(archived),
          userId: fixture.customerId,
        ),
        'maintenance.errors.status',
      );
      expect(
        repository.hasPendingMutation(userId: fixture.customerId),
        isFalse,
      );
    });

    test('dated appliance history survives archive and a different account cannot see it', () async {
      final appliance = await fixture.success(
        repository.saveAppliance(
          fixture.applianceDraft().copyWith(
            installedOn: DateTime(2020, 2, 29),
            lastServicedOn: DateTime(2026, 10),
          ),
          userId: fixture.customerId,
        ),
      );
      final archived = await fixture.success(
        repository.archiveAppliance(appliance, userId: fixture.customerId),
      );
      expect(archived.installedOn, DateTime.utc(2020, 2, 29));
      expect(archived.lastServicedOn, DateTime.utc(2026, 10));
      auth.change(const AuthSession(user: fixture.otherCustomer));
      expect(
        await fixture.success(repository.appliances(userId: fixture.otherId)),
        isEmpty,
      );
      await fixture.failure(
        repository.saveAppliance(
          fixture.applianceDraft(),
          userId: fixture.otherId,
        ),
        'maintenance.errors.not_found',
      );
      expect(store.appliances[appliance.id], archived);
    });

    test('stale appliance revisions, future dates and inactive categories fail without side effects', () async {
      final original = await fixture.success(
        repository.saveAppliance(
          fixture.applianceDraft(),
          userId: fixture.customerId,
        ),
      );
      await fixture.failure(
        repository.saveAppliance(
          fixture.applianceDraft(),
          userId: fixture.customerId,
        ),
        'maintenance.errors.conflict',
      );
      final edited = await fixture.success(
        repository.saveAppliance(
          ApplianceDraft.fromAppliance(original)
              .copyWith(label: 'Renamed washer'),
          userId: fixture.customerId,
        ),
      );
      await fixture.failure(
        repository.archiveAppliance(original, userId: fixture.customerId),
        'maintenance.errors.conflict',
      );
      await fixture.failure(
        repository.saveAppliance(
          fixture
              .applianceDraft(id: fixture.id(99))
              .copyWith(
                installedOn: fixture.instant.add(const Duration(days: 1)),
              ),
          userId: fixture.customerId,
        ),
        'maintenance.errors.date',
      );
      catalog.inactive.add(ApplianceType.washingMachine);
      await fixture.failure(
        repository.saveAppliance(
          ApplianceDraft.fromAppliance(edited),
          userId: fixture.customerId,
        ),
        'maintenance.errors.category',
      );
      expect(store.appliances.values, [edited]);
      expect(
        repository.hasPendingMutation(userId: fixture.customerId),
        isFalse,
      );
      expect(
        await fixture.success(repository.catalog(userId: fixture.customerId)),
        [
          MaintenanceCategory(
            type: ApplianceType.airConditioner,
            categoryId: DemoMaintenanceStore.categoryId(
              ApplianceType.airConditioner,
            ),
            scopes: ApplianceType.airConditioner.scopes,
          ),
        ],
      );
    });

    test('active appliance quota is per owner and archiving releases exactly one slot', () async {
      final items = <CustomerAppliance>[];
      for (var index = 0; index < maintenanceCollectionLimit; index++) {
        items.add(
          await fixture.success(
            repository.saveAppliance(
              fixture.applianceDraft(id: fixture.id(100 + index)),
              userId: fixture.customerId,
            ),
          ),
        );
      }
      expect(
        await fixture.success(
          repository.appliances(userId: fixture.customerId),
        ),
        hasLength(50),
      );
      await fixture.failure(
        repository.saveAppliance(
          fixture.applianceDraft(id: fixture.id(200)),
          userId: fixture.customerId,
        ),
        'maintenance.errors.limit',
      );
      final updated = await fixture.success(
        repository.saveAppliance(
          ApplianceDraft.fromAppliance(items.first)
              .copyWith(label: 'Still within quota'),
          userId: fixture.customerId,
        ),
      );
      await fixture.success(
        repository.archiveAppliance(updated, userId: fixture.customerId),
      );
      await fixture.success(
        repository.saveAppliance(
          fixture.applianceDraft(id: fixture.id(200)),
          userId: fixture.customerId,
        ),
      );
      expect(
        await fixture.success(
          repository.appliances(userId: fixture.customerId),
        ),
        hasLength(50),
      );
      expect(store.appliances, hasLength(51));
      auth.change(const AuthSession(user: fixture.otherCustomer));
      await fixture.success(
        repository.saveAppliance(
          fixture.applianceDraft(id: fixture.id(201)),
          userId: fixture.otherId,
        ),
      );
      expect(
        await fixture.success(repository.appliances(userId: fixture.otherId)),
        hasLength(1),
      );
      expect(
        store.appliances.values.every(
          (item) => item.lastServicedOn == null && item.installedOn == null,
        ),
        isTrue,
      );
    });

    test('ordinary pending provider saves only current skill and area drafts, never self-publishes', () async {
      final demoAuth = DemoAuthRepository();
      final ordinary = await fixture.success(
        demoAuth.login(
          email: DemoAuthRepository.providerEmail,
          password: DemoAuthRepository.demoPassword,
        ),
      );
      final m5 = ProviderRepository(authRepository: demoAuth);
      final maintenance = MaintenanceRepository(
        null,
        auth: demoAuth,
        providerRepository: m5,
        demoStore: store,
        now: () => fixture.instant,
      );
      addTearDown(() async {
        await maintenance.dispose();
        await demoAuth.dispose();
      });
      final empty = await fixture.success(
        maintenance.rateProfile(userId: ordinary.id),
      );
      expect(empty.canPublish, isFalse);
      expect(empty.eligibleTypes, isEmpty);
      expect(empty.cards, isEmpty);
      await fixture.success(
        m5.saveProfile(
          ProviderProfile(
            userId: ordinary.id,
            bio: 'An ordinary provider awaiting independent credential review.',
            skillIds: const ['demo-appliance-repair'],
            serviceAreas: const ['Cairo'],
            availability: const [
              ProviderAvailability(
                weekday: 1,
                startMinute: 540,
                endMinute: 1020,
              ),
            ],
          ),
        ),
      );
      final pending = await fixture.success(
        m5.submitVerification(
          userId: ordinary.id,
          document: VerificationDocument.fromBytes(
            Uint8List.fromList([0xff, 0xd8, 0xff]),
          ),
          consent: true,
        ),
      );
      expect(pending.verification!.status, ProviderVerificationStatus.pending);
      final draft = fixture.rateDraft(id: fixture.id(300));
      await fixture.failure(
        maintenance.saveRateCard(
          draft.copyWith(
            type: ApplianceType.airConditioner,
            scopeRates: const [],
          ),
          userId: ordinary.id,
        ),
        'maintenance.errors.category',
      );
      for (final city in ['Giza', 'Greater Cairo', 'Cairo East']) {
        await fixture.failure(
          maintenance.saveRateCard(
            draft.copyWith(city: city),
            userId: ordinary.id,
          ),
          'maintenance.errors.city',
        );
      }
      final saved = await fixture.success(
        maintenance.saveRateCard(
          draft.copyWith(city: ' cairo '),
          userId: ordinary.id,
        ),
      );
      expect(saved.city, 'Cairo');
      expect(saved.revision, 1);
      expect(saved.isActive, isFalse);
      expect(saved.publishedVersion, isNull);
      await fixture.failure(
        maintenance.publishRateCard(saved, userId: ordinary.id),
        'maintenance.errors.ineligible',
      );
      expect(
        (await fixture.success(maintenance.rateProfile(userId: ordinary.id)))
            .cards,
        [saved],
      );
      expect(
        (await fixture.success(m5.loadProfile(ordinary.id))).verification,
        pending.verification,
      );
      expect(store.versions, hasLength(4));
      expect(marketplace.providers, isNot(contains(ordinary.id)));
      expect(maintenance.hasPendingMutation(userId: ordinary.id), isFalse);
    });

    test('sample draft saves preserve the old publication; publish and withdraw retain every version', () async {
      final sample = _sampleUser();
      auth.change(AuthSession(user: sample));
      final original = (await fixture.success(
        repository.rateProfile(userId: sample.id),
      )).cards.single;
      final oldVersion = original.publishedVersion!;
      final oldWire = oldVersion.toJson();
      final saved = await fixture.success(
        repository.saveRateCard(
          ProviderRateDraft.fromCard(original)
              .copyWith(inspectionFee: '310.75', scopeRates: const []),
          userId: sample.id,
        ),
      );
      expect(saved.revision, 3);
      expect(saved.inspectionFeeMinor, 31075);
      expect(saved.scopeRates, isEmpty);
      expect(saved.hasUnpublishedChanges, isTrue);
      expect(saved.isActive, isTrue);
      expect(saved.publishedVersion, oldVersion);
      expect(store.versions, hasLength(4));
      expect(store.versions[oldVersion.id]!.toJson(), oldWire);
      final published = await fixture.success(
        repository.publishRateCard(saved, userId: sample.id, validDays: 7),
      );
      final newVersion = published.publishedVersion!;
      expect(published.revision, 4);
      expect(published.hasUnpublishedChanges, isFalse);
      expect(newVersion.id, isNot(oldVersion.id));
      expect(newVersion.inspectionFeeMinor, 31075);
      expect(newVersion.scopeRates, isEmpty);
      expect(newVersion.sourceKind, 'demo_sample');
      expect(
        newVersion.validUntil.difference(newVersion.publishedAt),
        const Duration(days: 7),
      );
      expect(store.versions, hasLength(5));
      final withdrawn = await fixture.success(
        repository.withdrawRateCard(published, userId: sample.id),
      );
      expect(withdrawn.isActive, isFalse);
      expect(withdrawn.revision, 5);
      expect(withdrawn.publishedVersion, newVersion);
      expect(store.versions, hasLength(5));
      final republished = await fixture.success(
        repository.publishRateCard(withdrawn, userId: sample.id),
      );
      expect(republished.revision, 6);
      expect(republished.publishedVersion!.id, isNot(newVersion.id));
      expect(store.versions, hasLength(6));
      expect(store.versions[oldVersion.id]!.toJson(), oldWire);
      expect(store.versions[newVersion.id], newVersion);
      expect(original.revision, 2);
      expect(original.inspectionFeeMinor, oldVersion.inspectionFeeMinor);
      expect(
        (await fixture.success(providers.loadProfile(sample.id))).verification,
        isNull,
      );
      expect(store.appliances, isEmpty);
      expect(marketplace.jobs, isEmpty);
    });

    test('demo withdrawal preserves an already inactive rate just like the SQL command', () async {
      final sample = _sampleUser();
      auth.change(AuthSession(user: sample));
      var card = (await fixture.success(
        repository.rateProfile(userId: sample.id),
      )).cards.single;
      final published = card.publishedVersion;
      for (var count = 0; count < 2; count++) {
        final previousRevision = card.revision;
        card = await fixture.success(
          repository.withdrawRateCard(card, userId: sample.id),
        );
        expect(card.revision, previousRevision + 1);
        expect(card.isActive, isFalse);
        expect(card.publishedVersion, published);
      }
      expect(store.versions, hasLength(4));
    });

    for (final loss in ['skill', 'category', 'area']) {
      test(
        'current $loss loss blocks new terms/publication but preserves readable history and withdrawal',
        () async {
          final sample = _sampleUser();
          auth.change(AuthSession(user: sample));
          final original = (await fixture.success(
            repository.rateProfile(userId: sample.id),
          )).cards.single;
          final versions = Map<String, ProviderRateVersion>.of(store.versions);
          if (loss == 'category') {
            catalog.inactive.add(ApplianceType.washingMachine);
          }
          if (loss == 'skill') {
            marketplace.providers[sample.id] = DemoMarketplaceProvider(
              skillIds: const [],
              serviceAreas: const ['Cairo'],
            );
          }
          if (loss == 'area') {
            marketplace.providers[sample.id] = DemoMarketplaceProvider(
              skillIds: const ['demo-appliance-repair'],
              serviceAreas: const ['Giza'],
            );
          }
          final profile = await fixture.success(
            repository.rateProfile(userId: sample.id),
          );
          expect(profile.cards, [original]);
          if (loss != 'area') {
            expect(profile.eligibleTypes, isEmpty);
            expect(profile.canPublish, isFalse);
          } else {
            expect(profile.serviceAreas, ['Giza']);
          }
          await fixture.failure(
            repository.saveRateCard(
              ProviderRateDraft.fromCard(original)
                  .copyWith(inspectionFee: '350'),
              userId: sample.id,
            ),
            loss == 'area'
                ? 'maintenance.errors.city'
                : 'maintenance.errors.category',
          );
          await fixture.failure(
            repository.publishRateCard(original, userId: sample.id),
            'maintenance.errors.ineligible',
          );
          catalog.error = const NetworkFailure('errors.network');
          final calls = catalog.calls;
          final withdrawn = await fixture.success(
            repository.withdrawRateCard(original, userId: sample.id),
          );
          expect(catalog.calls, calls);
          expect(withdrawn.isActive, isFalse);
          expect(withdrawn.publishedVersion, original.publishedVersion);
          expect(store.versions, versions);
        },
      );
    }

    test('verification loss permits a private draft save, not publication or credential promotion', () async {
      final sample = _sampleUser();
      auth.change(AuthSession(user: sample));
      final original = (await fixture.success(
        repository.rateProfile(userId: sample.id),
      )).cards.single;
      marketplace.providers[sample.id] = DemoMarketplaceProvider(
        skillIds: const ['demo-appliance-repair'],
        serviceAreas: const ['Cairo'],
        verified: false,
      );
      final profile = await fixture.success(
        repository.rateProfile(userId: sample.id),
      );
      expect(profile.canPublish, isFalse);
      expect(profile.eligibleTypes, [ApplianceType.washingMachine]);
      final saved = await fixture.success(
        repository.saveRateCard(
          ProviderRateDraft.fromCard(original).copyWith(inspectionFee: '500'),
          userId: sample.id,
        ),
      );
      expect(saved.publishedVersion, original.publishedVersion);
      await fixture.failure(
        repository.publishRateCard(saved, userId: sample.id),
        'maintenance.errors.ineligible',
      );
      expect(marketplace.providers[sample.id]!.verified, isFalse);
      await fixture.success(
        repository.withdrawRateCard(saved, userId: sample.id),
      );
      expect(store.versions, hasLength(4));
    });

    test('rate profiles and mutations stay provider-owned and optimistic after account switches', () async {
      final sample = _sampleUser();
      auth.change(AuthSession(user: sample));
      final first = (await fixture.success(
        repository.rateProfile(userId: sample.id),
      )).cards.single;
      final saved = await fixture.success(
        repository.saveRateCard(
          ProviderRateDraft.fromCard(first).copyWith(inspectionFee: '250'),
          userId: sample.id,
        ),
      );
      await fixture.failure(
        repository.saveRateCard(
          ProviderRateDraft.fromCard(first),
          userId: sample.id,
        ),
        'maintenance.errors.conflict',
      );
      await fixture.failure(
        repository.publishRateCard(first, userId: sample.id),
        'maintenance.errors.conflict',
      );
      final other = _sampleUser(1);
      auth.change(AuthSession(user: other));
      final profile = await fixture.success(
        repository.rateProfile(userId: other.id),
      );
      expect(
        profile.cards.every((card) => card.providerId == other.id),
        isTrue,
      );
      expect(profile.cards, isNot(contains(saved)));
      await fixture.failure(
        repository.saveRateCard(
          ProviderRateDraft.fromCard(saved),
          userId: other.id,
        ),
        'maintenance.errors.not_found',
      );
      await fixture.failure(
        repository.publishRateCard(saved, userId: other.id),
        'maintenance.errors.access',
      );
      await fixture.failure(
        repository.withdrawRateCard(saved, userId: other.id),
        'maintenance.errors.access',
      );
      auth.change(
        AuthSession(
          user: AppUser(id: sample.id, email: sample.email, name: sample.name),
        ),
      );
      await fixture.failure(
        repository.rateProfile(userId: sample.id),
        'maintenance.errors.access',
      );
      await fixture.failure(
        repository.saveRateCard(
          ProviderRateDraft.fromCard(saved),
          userId: sample.id,
        ),
        'maintenance.errors.access',
      );
      expect(store.cards[first.id], saved);
    });

    test('provider card quota cannot be bypassed by withdrawal and does not consume another account quota', () async {
      final sample = _sampleUser();
      auth.change(AuthSession(user: sample));
      final seed = (await fixture.success(
        repository.rateProfile(userId: sample.id),
      )).cards.single;
      for (var index = 1; index < maintenanceCollectionLimit; index++) {
        await fixture.success(
          repository.saveRateCard(
            fixture.rateDraft(id: fixture.id(400 + index)),
            userId: sample.id,
          ),
        );
      }
      expect(
        (await fixture.success(repository.rateProfile(userId: sample.id)))
            .cards,
        hasLength(50),
      );
      await fixture.failure(
        repository.saveRateCard(
          fixture.rateDraft(id: fixture.id(500)),
          userId: sample.id,
        ),
        'maintenance.errors.limit',
      );
      final withdrawn = await fixture.success(
        repository.withdrawRateCard(seed, userId: sample.id),
      );
      await fixture.failure(
        repository.saveRateCard(
          fixture.rateDraft(id: fixture.id(500)),
          userId: sample.id,
        ),
        'maintenance.errors.limit',
      );
      final updated = await fixture.success(
        repository.saveRateCard(
          ProviderRateDraft.fromCard(withdrawn).copyWith(inspectionFee: '350'),
          userId: sample.id,
        ),
      );
      expect(updated.isActive, isFalse);
      expect(updated.publishedVersion, seed.publishedVersion);
      final other = _sampleUser(1);
      auth.change(AuthSession(user: other));
      await fixture.success(
        repository.saveRateCard(
          fixture.rateDraft(id: fixture.id(500)),
          userId: other.id,
        ),
      );
      expect(
        (await fixture.success(repository.rateProfile(userId: other.id))).cards,
        hasLength(2),
      );
      expect(store.versions, hasLength(4));
    });

    test('demo operation cache is owner-bound, parameter-bound and deeply immutable', () {
      final params = fixture.applianceDraft().toParams(fixture.operationId);
      var actions = 0;
      Map<String, Object?> action() {
        actions++;
        return {'item': fixture.applianceJson()};
      }

      final first = store.commit(
        fixture.customerId,
        'save_customer_appliance',
        params,
        action,
      );
      (first['item'] as Map<String, dynamic>)['label'] =
          'Mutated external result';
      final retry = store.commit(
        fixture.customerId,
        'save_customer_appliance',
        params,
        action,
      );
      expect(actions, 1);
      expect(retry['item'], fixture.applianceJson());
      for (final (rpc, changed) in [
        ('save_customer_appliance', {...params, 'p_label': 'Different label'}),
        ('archive_customer_appliance', params),
      ]) {
        expect(
          () => store.commit(fixture.customerId, rpc, changed, action),
          throwsA(
            isA<ServerFailure>().having(
              (failure) => failure.message,
              'message',
              'maintenance.errors.conflict',
            ),
          ),
        );
      }
      expect(
        store.operationResult(
          fixture.otherId,
          'save_customer_appliance',
          params,
        ),
        isNull,
      );
      final other = store.commit(
        fixture.otherId,
        'save_customer_appliance',
        params,
        () => {'item': fixture.applianceJson(customer: fixture.otherId)},
      );
      expect(
        (other['item'] as Map<String, dynamic>)['customer_id'],
        fixture.otherId,
      );
      expect(
        (store.operationResult(
              fixture.customerId,
              'save_customer_appliance',
              params,
            )!['item']
            as Map<String, dynamic>)['customer_id'],
        fixture.customerId,
      );
      expect(actions, 1);
    });

    test('lost demo publication reply retries its immutable receipt after current eligibility is revoked', () async {
      final sample = _sampleUser();
      auth.change(AuthSession(user: sample));
      final droppedStore = _DropReplyStore(marketplace: marketplace);
      final maintenance = MaintenanceRepository(
        null,
        auth: auth,
        demoStore: droppedStore,
        catalogRepository: catalog,
        now: () => fixture.instant,
      );
      addTearDown(maintenance.dispose);
      final original = (await fixture.success(
        maintenance.rateProfile(userId: sample.id),
      )).cards.single;
      await fixture.failure(
        maintenance.publishRateCard(original, userId: sample.id, validDays: 5),
        'maintenance.errors.uncertain',
      );
      final committed = droppedStore.cards[original.id]!;
      final version = committed.publishedVersion!;
      expect(committed.revision, original.revision + 1);
      expect(version.id, isNot(original.publishedVersion!.id));
      expect(droppedStore.versions, hasLength(5));
      expect(maintenance.hasPendingMutation(userId: sample.id), isTrue);
      marketplace.providers[sample.id] = DemoMarketplaceProvider(
        skillIds: const [],
        serviceAreas: const [],
        verified: false,
      );
      catalog.error = const NetworkFailure('errors.network');
      final catalogCalls = catalog.calls;
      await fixture.success(maintenance.retryPending(userId: sample.id));
      expect(catalog.calls, catalogCalls);
      expect(droppedStore.commits, 1);
      expect(droppedStore.versions, hasLength(5));
      expect(droppedStore.versions[version.id], version);
      expect(
        droppedStore.versions[original.publishedVersion!.id],
        original.publishedVersion,
      );
      expect(maintenance.hasPendingMutation(userId: sample.id), isFalse);
      catalog.error = null;
      final reloaded = await fixture.success(
        maintenance.rateProfile(userId: sample.id),
      );
      expect(reloaded.canPublish, isFalse);
      expect(reloaded.cards, [committed]);
      expect(reloaded.cards.single.publishedVersion!.id, version.id);
      expect(
        reloaded.cards.single.publishedVersion!.validUntil.difference(
          version.publishedAt,
        ),
        const Duration(days: 5),
      );
      await fixture.failure(
        maintenance.publishRateCard(committed, userId: sample.id),
        'maintenance.errors.ineligible',
      );
      expect(droppedStore.versions, hasLength(5));
    });

    test('failed demo commands never become cached successes', () {
      final params = fixture.applianceDraft().toParams(fixture.operationId);
      expect(
        () => store.commit(
          fixture.customerId,
          'save_customer_appliance',
          params,
          () => throw const ServerFailure('maintenance.errors.conflict'),
        ),
        throwsA(isA<ServerFailure>()),
      );
      expect(
        store.operationResult(
          fixture.customerId,
          'save_customer_appliance',
          params,
        ),
        isNull,
      );
      final committed = store.commit(
        fixture.customerId,
        'save_customer_appliance',
        params,
        () => {'item': fixture.applianceJson()},
      );
      expect(committed['item'], fixture.applianceJson());
    });
  });
  group('MaintenanceRepository live loopback SDK', () {
    late fixture.MaintenanceBackend backend;
    late fixture.SessionAuth auth;
    late MaintenanceRepository repository;

    setUp(() async {
      backend = await fixture.MaintenanceBackend.start();
      auth = fixture.SessionAuth(demo: false);
      repository = MaintenanceRepository(
        backend.client,
        auth: auth,
        now: () => fixture.instant,
      );
    });

    tearDown(() async {
      expect(backend.unexpected, isEmpty);
      for (final call in backend.rpcs) {
        expect(call.method, 'POST');
        expect(call.uri.query, isEmpty);
        expect(
          call.uri.path,
          isIn([
            '/rest/v1/rpc/get_maintenance_catalog',
            '/rest/v1/rpc/get_customer_appliances',
            '/rest/v1/rpc/save_customer_appliance',
            '/rest/v1/rpc/archive_customer_appliance',
            '/rest/v1/rpc/get_provider_rate_profile',
            '/rest/v1/rpc/save_provider_rate_card',
            '/rest/v1/rpc/publish_provider_rate_card',
            '/rest/v1/rpc/withdraw_provider_rate_card',
          ]),
        );
      }
      expect(
        backend.calls.where(
          (call) =>
              !call.uri.path.startsWith('/auth/') &&
              !call.uri.path.startsWith('/rest/v1/rpc/'),
        ),
        isEmpty,
      );
      await repository.dispose();
      expect(auth.hasListeners, isFalse);
      await auth.dispose();
      await backend.close();
    });

    Future<void> actAs(AppUser user) async {
      auth.change(AuthSession(user: user));
      await backend.setSession(userId: user.id);
    }

    test('catalog and owned appliance reads use exact empty RPC bodies and immutable envelopes', () async {
      backend.client.rest.headers['Authorization'] =
          'Bearer another-account-token';
      final catalog = await fixture.success(
        repository.catalog(userId: fixture.customerId),
      );
      expect(catalog.map((entry) => entry.type), ApplianceType.values);
      expect(catalog.map((entry) => entry.categoryId), [
        fixture.washerCategoryId,
        fixture.acCategoryId,
      ]);
      expect(() => catalog.clear(), throwsUnsupportedError);
      final appliances = await fixture.success(
        repository.appliances(userId: fixture.customerId),
      );
      expect(appliances, [CustomerAppliance.fromJson(fixture.applianceJson())]);
      expect(() => appliances.clear(), throwsUnsupportedError);
      for (final call in backend.rpcs) {
        expect(call.json, isEmpty);
        expect(call.authorization, 'Bearer test-token-${fixture.customerId}');
      }
      expect(backend.rpc('get_maintenance_catalog'), hasLength(1));
      expect(backend.rpc('get_customer_appliances'), hasLength(1));
      expect(
        backend.client.rest.headers['Authorization'],
        'Bearer another-account-token',
      );
      expect(auth.checkCalls, 2);
      await actAs(fixture.provider);
      await fixture.success(repository.catalog(userId: fixture.providerId));
      expect(
        backend.rpcs.last.authorization,
        'Bearer test-token-${fixture.providerId}',
      );
    });

    test('appliance save and archive serialize exact normalized parameters with distinct operation IDs', () async {
      backend.client.rest.headers['Authorization'] =
          'Bearer another-account-token';
      final draft = fixture
          .applianceDraft(revision: 3)
          .copyWith(
            type: ApplianceType.airConditioner,
            label: ' Bedroom AC ',
            brand: ' Brand ',
            model: ' \t ',
            installedOn: DateTime(2020, 2, 29, 23),
            lastServicedOn: DateTime(2026, 10),
          );
      final wire = fixture.applianceJson(
        type: ApplianceType.airConditioner,
        label: 'Bedroom AC',
        brand: 'Brand',
        installedOn: '2020-02-29',
        lastServicedOn: '2026-10-01',
        revision: 4,
      );
      backend.responses['save_customer_appliance'] = {'item': wire};
      final saved = await fixture.success(
        repository.saveAppliance(draft, userId: fixture.customerId),
      );
      expect(saved, CustomerAppliance.fromJson(wire));
      final save = backend.rpc('save_customer_appliance').single;
      final saveId = _operationId(save);
      expect(save.json, {
        'p_id': fixture.applianceId,
        'p_operation_id': saveId,
        'p_expected_revision': 3,
        'p_appliance_type': 'air_conditioner',
        'p_label': 'Bedroom AC',
        'p_brand': 'Brand',
        'p_model': null,
        'p_installed_on': '2020-02-29',
        'p_last_serviced_on': '2026-10-01',
      });
      final archivedWire = {
        ...wire,
        'revision': 5,
        'updated_at': fixture.instant
            .add(const Duration(minutes: 1))
            .toIso8601String(),
        'archived_at': fixture.instant
            .add(const Duration(minutes: 1))
            .toIso8601String(),
      };
      backend.responses['archive_customer_appliance'] = {'item': archivedWire};
      expect(
        await fixture.success(
          repository.archiveAppliance(saved, userId: fixture.customerId),
        ),
        CustomerAppliance.fromJson(archivedWire),
      );
      final archive = backend.rpc('archive_customer_appliance').single;
      final archiveId = _operationId(archive);
      expect(archiveId, isNot(saveId));
      expect(archive.json, {
        'p_id': fixture.applianceId,
        'p_expected_revision': 4,
        'p_operation_id': archiveId,
      });
      expect(backend.rpcs, hasLength(2));
      for (final call in backend.rpcs) {
        expect(call.authorization, 'Bearer test-token-${fixture.customerId}');
      }
      expect(
        backend.client.rest.headers['Authorization'],
        'Bearer another-account-token',
      );
      expect(
        repository.hasPendingMutation(userId: fixture.customerId),
        isFalse,
      );
    });

    test('rate profile, save, publish and withdraw honor exact RPC envelopes and per-request bearer', () async {
      await actAs(fixture.provider);
      backend.client.rest.headers['Authorization'] =
          'Bearer another-account-token';
      final profile = await fixture.success(
        repository.rateProfile(userId: fixture.providerId),
      );
      expect(profile, ProviderRateProfile.fromJson(fixture.profileJson()));
      expect(backend.rpc('get_provider_rate_profile').single.json, isEmpty);
      final saved = await fixture.success(
        repository.saveRateCard(
          fixture.rateDraft().copyWith(
            city: ' Cairo ',
            inspectionFee: ' \u0662\u0660\u0660\u066b\u0660\u0660 ',
            inclusions: ' ${fixture.inclusions} ',
            exclusions: ' ${fixture.exclusions} ',
            scopeRates: const [
              ScopeRateDraft(scope: RepairScope.washingMachinePumpReplacement),
              ScopeRateDraft(
                scope: RepairScope.washingMachineDrainService,
                minimum: '\u06f2\u06f5\u06f0',
                maximum: '\u06f4\u06f5\u06f0',
              ),
            ],
          ),
          userId: fixture.providerId,
        ),
      );
      expect(saved, ProviderRateCard.fromJson(fixture.cardJson()));
      final save = backend.rpc('save_provider_rate_card').single;
      expect(save.json, {
        'p_id': fixture.cardId,
        'p_operation_id': _operationId(save),
        'p_expected_revision': 0,
        'p_appliance_type': 'washing_machine',
        'p_city': 'Cairo',
        'p_inspection_fee_minor': 20000,
        'p_inclusions': fixture.inclusions,
        'p_exclusions': fixture.exclusions,
        'p_scope_rates': [
          {
            'scope_code': 'washing_machine_drain_service',
            'min_amount_minor': 25000,
            'max_amount_minor': 45000,
          },
        ],
      });
      final published = await fixture.success(
        repository.publishRateCard(saved, userId: fixture.providerId),
      );
      final publish = backend.rpc('publish_provider_rate_card').single;
      expect(publish.json, {
        'p_id': fixture.cardId,
        'p_expected_revision': 1,
        'p_valid_days': 30,
        'p_operation_id': _operationId(publish),
      });
      expect(published.isActive, isTrue);
      expect(published.publishedVersion!.sourceKind, 'provider_declared');
      expect(published.publishedVersion!.revision, 2);
      final withdrawn = await fixture.success(
        repository.withdrawRateCard(published, userId: fixture.providerId),
      );
      final withdraw = backend.rpc('withdraw_provider_rate_card').single;
      expect(withdraw.json, {
        'p_id': fixture.cardId,
        'p_expected_revision': 2,
        'p_operation_id': _operationId(withdraw),
      });
      expect(withdrawn.isActive, isFalse);
      expect(withdrawn.publishedVersion, published.publishedVersion);
      expect(withdrawn.revision, 3);
      expect([save, publish, withdraw].map(_operationId).toSet(), hasLength(3));
      for (final call in backend.rpcs) {
        expect(call.authorization, 'Bearer test-token-${fixture.providerId}');
      }
      expect(
        backend.client.rest.headers['Authorization'],
        'Bearer another-account-token',
      );
      expect(
        repository.hasPendingMutation(userId: fixture.providerId),
        isFalse,
      );
    });

    test('invalid drafts, ownership, validity periods and exhausted revisions never reach HTTP', () async {
      for (final (draft, key) in [
        (fixture.applianceDraft(id: 'bad'), 'maintenance.errors.invalid'),
        (
          fixture.applianceDraft(revision: maintenanceMaxRevision),
          'maintenance.errors.invalid',
        ),
        (
          fixture.applianceDraft().copyWith(label: 'x'),
          'maintenance.errors.appliance',
        ),
        (
          fixture.applianceDraft().copyWith(
            lastServicedOn: fixture.instant.add(const Duration(days: 1)),
          ),
          'maintenance.errors.date',
        ),
      ]) {
        await fixture.failure(
          repository.saveAppliance(draft, userId: fixture.customerId),
          key,
        );
      }
      await fixture.failure(
        repository.archiveAppliance(
          CustomerAppliance.fromJson(
            fixture.applianceJson(customer: fixture.otherId),
          ),
          userId: fixture.customerId,
        ),
        'maintenance.errors.access',
      );
      await fixture.failure(
        repository.archiveAppliance(
          CustomerAppliance.fromJson(
            fixture.applianceJson(revision: maintenanceMaxRevision),
          ),
          userId: fixture.customerId,
        ),
        'maintenance.errors.invalid',
      );
      await actAs(fixture.provider);
      for (final (draft, key) in [
        (fixture.rateDraft(id: 'bad'), 'maintenance.errors.invalid'),
        (
          fixture.rateDraft(revision: maintenanceMaxRevision),
          'maintenance.errors.invalid',
        ),
        (fixture.rateDraft().copyWith(city: 'x'), 'maintenance.errors.city'),
        (
          fixture.rateDraft().copyWith(inspectionFee: '-1'),
          'maintenance.errors.price',
        ),
        (
          fixture.rateDraft().copyWith(inclusions: 'short'),
          'maintenance.errors.inclusions',
        ),
        (
          fixture.rateDraft().copyWith(type: ApplianceType.airConditioner),
          'maintenance.errors.scope',
        ),
      ]) {
        await fixture.failure(
          repository.saveRateCard(draft, userId: fixture.providerId),
          key,
        );
      }
      final card = ProviderRateCard.fromJson(fixture.cardJson());
      for (final days in [-1, 0, 366, maintenanceMaxRevision]) {
        await fixture.failure(
          repository.publishRateCard(
            card,
            userId: fixture.providerId,
            validDays: days,
          ),
          'maintenance.errors.invalid',
        );
      }
      final terminal = ProviderRateCard.fromJson(
        fixture.cardJson(revision: maintenanceMaxRevision),
      );
      await fixture.failure(
        repository.publishRateCard(terminal, userId: fixture.providerId),
        'maintenance.errors.invalid',
      );
      await fixture.failure(
        repository.withdrawRateCard(terminal, userId: fixture.providerId),
        'maintenance.errors.invalid',
      );
      final foreign = ProviderRateCard.fromJson(
        fixture.cardJson(provider: fixture.otherId),
      );
      await fixture.failure(
        repository.publishRateCard(foreign, userId: fixture.providerId),
        'maintenance.errors.access',
      );
      await fixture.failure(
        repository.withdrawRateCard(foreign, userId: fixture.providerId),
        'maintenance.errors.access',
      );
      expect(backend.calls, isEmpty);
      expect(
        repository.hasPendingMutation(userId: fixture.customerId),
        isFalse,
      );
      expect(
        repository.hasPendingMutation(userId: fixture.providerId),
        isFalse,
      );
    });

    test('terminal revisions are readable and max-minus-one is the last legal save', () async {
      backend.responses['get_customer_appliances'] = {
        'items': [fixture.applianceJson(revision: maintenanceMaxRevision)],
      };
      expect(
        (await fixture.success(
          repository.appliances(userId: fixture.customerId),
        )).single.revision,
        maintenanceMaxRevision,
      );
      backend.responses['save_customer_appliance'] = {
        'item': fixture.applianceJson(revision: maintenanceMaxRevision),
      };
      await fixture.success(
        repository.saveAppliance(
          fixture.applianceDraft(revision: maintenanceMaxRevision - 1),
          userId: fixture.customerId,
        ),
      );
      expect(
        backend
            .rpc('save_customer_appliance')
            .single
            .json['p_expected_revision'],
        maintenanceMaxRevision - 1,
      );
      await actAs(fixture.provider);
      backend.responses['get_provider_rate_profile'] = fixture.profileJson(
        cards: [fixture.cardJson(revision: maintenanceMaxRevision)],
      );
      expect(
        (await fixture.success(
          repository.rateProfile(userId: fixture.providerId),
        )).cards.single.revision,
        maintenanceMaxRevision,
      );
      backend.responses['save_provider_rate_card'] = {
        'item': fixture.cardJson(revision: maintenanceMaxRevision),
      };
      await fixture.success(
        repository.saveRateCard(
          fixture.rateDraft(revision: maintenanceMaxRevision - 1),
          userId: fixture.providerId,
        ),
      );
      expect(
        backend
            .rpc('save_provider_rate_card')
            .single
            .json['p_expected_revision'],
        maintenanceMaxRevision - 1,
      );
    });

    test('catalog rejects malformed envelopes, duplicate types and foreign category encodings', () async {
      final types = fixture.catalogJson()['types'] as List<Object?>;
      for (final response in <Object?>[
        null,
        [],
        {'private': fixture.privateError},
        {'types': 'not a list'},
        {
          'types': [types.first, types.first],
        },
        {
          'types': [
            {
              ...(types.first as Map<String, dynamic>),
              'category_id': 'demo-appliance-repair',
            },
          ],
        },
        {
          'types': [
            {
              ...(types.first as Map<String, dynamic>),
              'appliance_type': 'oven',
            },
          ],
        },
        {
          'types': [
            {
              ...(types.first as Map<String, dynamic>),
              'scope_codes': ['air_conditioner_cleaning'],
            },
          ],
        },
      ]) {
        backend.responses['get_maintenance_catalog'] = response;
        await fixture.failure(
          repository.catalog(userId: fixture.customerId),
          'maintenance.errors.invalid',
        );
      }
      backend.responses['get_maintenance_catalog'] = {'types': <Object?>[]};
      expect(
        await fixture.success(repository.catalog(userId: fixture.customerId)),
        isEmpty,
      );
    });

    test(
      'appliance reads reject foreign, archived, duplicate and over-quota DTOs',
      () async {
        for (final response in <Object?>[
          null,
          [],
          {'items': null},
          {
            'items': [fixture.privateError],
          },
          {
            'items': [fixture.applianceJson(customer: fixture.otherId)],
          },
          {
            'items': [fixture.applianceJson(archivedAt: fixture.instant)],
          },
          {
            'items': [fixture.applianceJson(), fixture.applianceJson()],
          },
          {
            'items': [fixture.applianceJson(revision: 0)],
          },
          {
            'items': List.generate(
              51,
              (index) => fixture.applianceJson(id: fixture.id(index)),
            ),
          },
        ]) {
          backend.responses['get_customer_appliances'] = response;
          await fixture.failure(
            repository.appliances(userId: fixture.customerId),
            'maintenance.errors.invalid',
          );
        }
        expect(
          repository.hasPendingMutation(userId: fixture.customerId),
          isFalse,
        );
      },
    );

    test('live rate profiles reject foreign cards, demo sample publications and nested corruption', () async {
      await actAs(fixture.provider);
      for (final response in <Object?>[
        [],
        {'item': fixture.profileJson()},
        fixture.profileJson(provider: fixture.otherId),
        fixture.profileJson(
          cards: [fixture.cardJson(provider: fixture.otherId)],
        ),
        fixture.profileJson(
          cards: [
            fixture.cardJson(
              revision: 2,
              active: true,
              published: fixture.versionJson(sourceKind: 'demo_sample'),
            ),
          ],
        ),
        fixture.profileJson(
          cards: [
            fixture.cardJson(
              revision: 2,
              active: true,
              published: fixture.versionJson(provider: fixture.otherId),
            ),
          ],
        ),
        fixture.profileJson(cards: [fixture.cardJson(), fixture.cardJson()]),
        fixture.profileJson(types: ['refrigerator']),
        fixture.profileJson(areas: ['Cairo', 'cairo']),
      ]) {
        backend.responses['get_provider_rate_profile'] = response;
        await fixture.failure(
          repository.rateProfile(userId: fixture.providerId),
          'maintenance.errors.invalid',
        );
      }
      expect(
        repository.hasPendingMutation(userId: fixture.providerId),
        isFalse,
      );
    });

    test('missing live client cannot use injected demo data; explicit demo does not call SDK', () async {
      final demoStore = DemoMaintenanceStore(
        marketplace: DemoMarketplaceStore(),
        now: fixture.instant,
      );
      final missing = MaintenanceRepository(
        null,
        auth: auth,
        demoStore: demoStore,
      );
      addTearDown(missing.dispose);
      await _allDenied(missing, key: 'maintenance.errors.unavailable');
      expect(auth.checkCalls, 0);
      final demoAuth = fixture.SessionAuth(demo: true);
      final demo = MaintenanceRepository(
        backend.client,
        auth: demoAuth,
        demoStore: demoStore,
        now: () => fixture.instant,
      );
      addTearDown(() async {
        await demo.dispose();
        await demoAuth.dispose();
      });
      expect(demo.isDemo, isTrue);
      await fixture.success(demo.catalog(userId: fixture.customerId));
      await fixture.success(
        demo.saveAppliance(
          fixture.applianceDraft(),
          userId: fixture.customerId,
        ),
      );
      expect(
        await fixture.success(demo.appliances(userId: fixture.customerId)),
        hasLength(1),
      );
      expect(backend.calls, isEmpty);
    });

    test('SQL allowlists are exact and private messages, details and hints never escape', () async {
      for (final suffix in [
        'access',
        'not_found',
        'invalid',
        'conflict',
        'ineligible',
        'category',
        'city',
        'price',
        'scope',
        'inclusions',
        'limit',
        'status',
      ]) {
        backend.overrideReply = (_) =>
            fixture.Reply.sqlError('maintenance.errors.$suffix');
        await fixture.failure(
          repository.appliances(userId: fixture.customerId),
          'maintenance.errors.$suffix',
        );
        await fixture.failure(
          repository.saveAppliance(
            fixture.applianceDraft(),
            userId: fixture.customerId,
          ),
          'maintenance.errors.$suffix',
        );
        expect(
          repository.hasPendingMutation(userId: fixture.customerId),
          isFalse,
        );
      }
      for (final message in [
        fixture.privateError,
        'maintenance.errors.access ${fixture.privateError}',
        'prefix maintenance.errors.access',
        'maintenance.errors.unrecognized',
      ]) {
        backend.overrideReply = (_) =>
            fixture.Reply.sqlError(message, code: 'XX000', status: 500);
        final failure = await fixture.failure(
          repository.appliances(userId: fixture.customerId),
          'errors.network',
        );
        expect(failure, isA<NetworkFailure>());
        await fixture.failure(
          repository.saveAppliance(
            fixture.applianceDraft(),
            userId: fixture.customerId,
          ),
          'maintenance.errors.uncertain',
        );
        expect(
          repository.hasPendingMutation(userId: fixture.customerId),
          isTrue,
        );
        backend.overrideReply = null;
        await fixture.success(
          repository.retryPending(userId: fixture.customerId),
        );
      }
      backend.overrideReply = (_) => fixture.Reply.sqlError(
        fixture.privateError,
        code: '42501',
        status: 403,
      );
      await fixture.failure(
        repository.appliances(userId: fixture.customerId),
        'maintenance.errors.access',
      );
    });

    test('missing schema errors fail closed without table, storage or demo fallback', () async {
      for (final code in ['PGRST202', 'PGRST204', '42P01', '42883']) {
        backend.overrideReply = (_) =>
            fixture.Reply.sqlError(fixture.privateError, code: code);
        await fixture.failure(
          repository.catalog(userId: fixture.customerId),
          'maintenance.errors.unavailable',
        );
        await fixture.failure(
          repository.appliances(userId: fixture.customerId),
          'maintenance.errors.unavailable',
        );
        await fixture.failure(
          repository.saveAppliance(
            fixture.applianceDraft(),
            userId: fixture.customerId,
          ),
          'maintenance.errors.unavailable',
        );
        expect(
          repository.hasPendingMutation(userId: fixture.customerId),
          isFalse,
        );
      }
      expect(backend.rpcs, hasLength(12));
    });

    test('offline reads return sanitized failures, never synthetic appliances or rate cards', () async {
      backend.overrideReply = (_) => const fixture.Reply.disconnected();
      await fixture.failure(
        repository.catalog(userId: fixture.customerId),
        'errors.network',
      );
      await fixture.failure(
        repository.appliances(userId: fixture.customerId),
        'errors.network',
      );
      await actAs(fixture.provider);
      await fixture.failure(
        repository.rateProfile(userId: fixture.providerId),
        'errors.network',
      );
      expect(backend.rpcs, hasLength(3));
      expect(
        repository.hasPendingMutation(userId: fixture.providerId),
        isFalse,
      );
    });

    test('signed-out, recovery, foreign and failed mapped authorization deny every endpoint', () async {
      for (final session in const [
        AuthSession(),
        AuthSession(user: fixture.otherCustomer),
        AuthSession(user: fixture.customer, needsPasswordUpdate: true),
      ]) {
        auth.change(session);
        await _allDenied(repository);
      }
      auth.change(const AuthSession(user: fixture.customer));
      auth.checkOverride = () async => left(
        const ServerFailure(fixture.privateError, error: fixture.privateError),
      );
      await _allDenied(repository);
      expect(backend.calls, isEmpty);
    });

    test('customer and provider role surfaces remain distinct', () async {
      await fixture.failure(
        repository.rateProfile(userId: fixture.customerId),
        'maintenance.errors.access',
      );
      await fixture.failure(
        repository.saveRateCard(
          fixture.rateDraft(),
          userId: fixture.customerId,
        ),
        'maintenance.errors.access',
      );
      await fixture.failure(
        repository.publishRateCard(
          ProviderRateCard.fromJson(fixture.cardJson()),
          userId: fixture.customerId,
        ),
        'maintenance.errors.access',
      );
      await fixture.failure(
        repository.withdrawRateCard(
          ProviderRateCard.fromJson(fixture.cardJson()),
          userId: fixture.customerId,
        ),
        'maintenance.errors.access',
      );
      await actAs(fixture.provider);
      await fixture.failure(
        repository.appliances(userId: fixture.providerId),
        'maintenance.errors.access',
      );
      await fixture.failure(
        repository.saveAppliance(
          fixture.applianceDraft(),
          userId: fixture.providerId,
        ),
        'maintenance.errors.access',
      );
      await fixture.failure(
        repository.archiveAppliance(
          CustomerAppliance.fromJson(fixture.applianceJson()),
          userId: fixture.providerId,
        ),
        'maintenance.errors.access',
      );
      expect(backend.calls, isEmpty);
    });

    test('SDK identity, lowercase UUIDs and replayed recovery cannot be bypassed by mapped auth', () async {
      await backend.setSession(userId: fixture.otherId);
      await _allDenied(repository);
      await backend.setSession();
      for (final id in [
        '',
        'demo-customer',
        'AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA',
      ]) {
        await _allDenied(repository, userId: id);
      }
      await backend.client.auth.verifyOTP(
        email: fixture.customer.email,
        token: '123456',
        type: OtpType.recovery,
      );
      backend.calls.clear();
      await _allDenied(repository);
      expect(backend.calls, isEmpty);
    });

    test('authorization is subscribed before its first await and logout/return cannot revive a save', () async {
      final gate = Completer<Either<Failure, AuthSession>>();
      auth.checkOverride = () {
        expect(auth.hasListeners, isTrue);
        return gate.future;
      };
      final pending = repository.saveAppliance(
        fixture.applianceDraft(),
        userId: fixture.customerId,
      );
      auth.change(const AuthSession());
      auth.change(const AuthSession(user: fixture.customer));
      gate.complete(right(const AuthSession(user: fixture.customer)));
      await fixture.failure(pending, 'maintenance.errors.access');
      expect(backend.calls, isEmpty);
      expect(
        repository.hasPendingMutation(userId: fixture.customerId),
        isFalse,
      );
    });

    test('raw SDK same-user replacement during mapped auth invalidates the operation before RPC', () async {
      auth.checkOverride = () async {
        await backend.setSession();
        return right(const AuthSession(user: fixture.customer));
      };
      await fixture.failure(
        repository.saveAppliance(
          fixture.applianceDraft(),
          userId: fixture.customerId,
        ),
        'maintenance.errors.access',
      );
      expect(backend.calls, isEmpty);
    });

    for (final change in [
      'mapped logout/return',
      'mapped role change',
      'mapped recovery',
      'mapped stream error',
      'mapped stream end',
      'SDK account switch/return',
      'SDK same-user replacement',
      'SDK sign-in',
      'SDK recovery',
    ]) {
      for (final write in [false, true]) {
        test(
          '$change invalidates a late ${write ? 'write' : 'read'} result',
          () async {
            await actAs(fixture.provider);
            final rpc = write
                ? 'save_provider_rate_card'
                : 'get_provider_rate_profile';
            final gate = _RpcGate(backend, rpc);
            final pending = write
                ? repository.saveRateCard(
                    fixture.rateDraft(),
                    userId: fixture.providerId,
                  )
                : repository.rateProfile(userId: fixture.providerId);
            await gate.started.future;
            switch (change) {
              case 'mapped logout/return':
                auth.change(const AuthSession());
                auth.change(const AuthSession(user: fixture.provider));
              case 'mapped role change':
                auth.change(
                  const AuthSession(
                    user: AppUser(
                      id: fixture.providerId,
                      email: 'role@example.test',
                      name: 'Changed Role',
                    ),
                  ),
                );
              case 'mapped recovery':
                auth.change(
                  const AuthSession(
                    user: fixture.provider,
                    needsPasswordUpdate: true,
                  ),
                );
              case 'mapped stream error':
                auth.streamError();
              case 'mapped stream end':
                await auth.closeEvents();
              case 'SDK account switch/return':
                await backend.setSession(userId: fixture.otherId);
                await backend.setSession(userId: fixture.providerId);
              case 'SDK same-user replacement':
                await backend.setSession(userId: fixture.providerId);
              case 'SDK sign-in':
                await backend.client.auth.verifyOTP(
                  email: fixture.provider.email,
                  token: '123456',
                  type: OtpType.email,
                );
              case 'SDK recovery':
                await backend.client.auth.verifyOTP(
                  email: fixture.provider.email,
                  token: '123456',
                  type: OtpType.recovery,
                );
            }
            gate.response.complete(null);
            await fixture.failure(pending, 'maintenance.errors.access');
            expect(backend.rpc(rpc), hasLength(1));
            expect(backend.rpcs, hasLength(1));
            expect(
              repository.hasPendingMutation(userId: fixture.providerId),
              isFalse,
            );
          },
        );
      }
    }

    test(
      'disposal rejects a delayed result and removes all auth listeners',
      () async {
        final gate = _RpcGate(backend, 'save_customer_appliance');
        final pending = repository.saveAppliance(
          fixture.applianceDraft(),
          userId: fixture.customerId,
        );
        await gate.started.future;
        await repository.dispose();
        gate.response.complete(null);
        await fixture.failure(pending, 'maintenance.errors.access');
        expect(auth.hasListeners, isFalse);
        expect(
          repository.hasPendingMutation(userId: fixture.customerId),
          isFalse,
        );
        await _allDenied(repository);
        expect(backend.rpcs, hasLength(1));
      },
    );

    test('duplicate writes and retries cannot overlap or release the first write lock', () async {
      await actAs(fixture.provider);
      final gate = _RpcGate(backend, 'save_provider_rate_card');
      final pending = repository.saveRateCard(
        fixture.rateDraft(),
        userId: fixture.providerId,
      );
      await gate.started.future;
      for (final draft in [
        fixture.rateDraft(),
        fixture.rateDraft().copyWith(inspectionFee: '300'),
        fixture.rateDraft(),
      ]) {
        await fixture.failure(
          repository.saveRateCard(draft, userId: fixture.providerId),
          'maintenance.errors.busy',
        );
      }
      await fixture.failure(
        repository.retryPending(userId: fixture.providerId),
        'maintenance.errors.busy',
      );
      await fixture.failure(
        repository.publishRateCard(
          ProviderRateCard.fromJson(fixture.cardJson()),
          userId: fixture.providerId,
        ),
        'maintenance.errors.busy',
      );
      expect(backend.rpcs, hasLength(1));
      expect(repository.hasPendingMutation(userId: fixture.providerId), isTrue);
      gate.response.complete(null);
      final saved = await fixture.success(pending);
      backend.overrideReply = null;
      backend.responses['save_provider_rate_card'] = {
        'item': fixture.cardJson(revision: 2),
      };
      await fixture.success(
        repository.saveRateCard(
          ProviderRateDraft.fromCard(saved),
          userId: fixture.providerId,
        ),
      );
      final calls = backend.rpc('save_provider_rate_card').toList();
      expect(calls, hasLength(2));
      expect(_operationId(calls[0]), isNot(_operationId(calls[1])));
      expect(
        repository.hasPendingMutation(userId: fixture.providerId),
        isFalse,
      );
    });

    test('foreign or altered appliance-save receipts freeze until the same operation is recovered', () async {
      for (final (key, value) in <(String, Object?)>[
        ('id', fixture.id(60)),
        ('customer_id', fixture.otherId),
        ('revision', 2),
        ('appliance_type', 'air_conditioner'),
        ('label', 'An unrelated private label'),
        ('brand', 'Unrequested brand'),
        ('model', 'Unrequested model'),
        ('installed_on', '2020-01-01'),
        ('last_serviced_on', '2026-10-01'),
        ('archived_at', fixture.instant.toIso8601String()),
      ]) {
        backend.responses['save_customer_appliance'] = {
          'item': {...fixture.applianceJson(), key: value},
        };
        await fixture.failure(
          repository.saveAppliance(
            fixture.applianceDraft(),
            userId: fixture.customerId,
          ),
          'maintenance.errors.uncertain',
          reason: key,
        );
        final first = backend.rpc('save_customer_appliance').last;
        expect(
          repository.hasPendingMutation(userId: fixture.customerId),
          isTrue,
        );
        backend.responses['save_customer_appliance'] = {
          'item': fixture.applianceJson(),
        };
        await fixture.success(
          repository.retryPending(userId: fixture.customerId),
        );
        expect(backend.rpc('save_customer_appliance').last.json, first.json);
        expect(
          repository.hasPendingMutation(userId: fixture.customerId),
          isFalse,
        );
      }
    });

    test('archive receipts cannot change private metadata, date history or creation time', () async {
      final originalWire = fixture.applianceJson(
        brand: 'Brand',
        model: 'Model',
        installedOn: '2020-02-29',
        lastServicedOn: '2026-10-01',
      );
      final original = CustomerAppliance.fromJson(originalWire);
      final correct = {
        ...originalWire,
        'revision': 2,
        'updated_at': fixture.instant
            .add(const Duration(minutes: 1))
            .toIso8601String(),
        'archived_at': fixture.instant
            .add(const Duration(minutes: 1))
            .toIso8601String(),
      };
      for (final (key, value) in <(String, Object?)>[
        ('archived_at', null),
        ('customer_id', fixture.otherId),
        ('revision', 3),
        ('label', 'Unexpected replacement'),
        ('brand', null),
        ('model', null),
        ('installed_on', '2020-03-01'),
        ('last_serviced_on', '2026-11-14'),
        (
          'created_at',
          fixture.instant.subtract(const Duration(days: 1)).toIso8601String(),
        ),
      ]) {
        backend.responses['archive_customer_appliance'] = {
          'item': {...correct, key: value},
        };
        await fixture.failure(
          repository.archiveAppliance(original, userId: fixture.customerId),
          'maintenance.errors.uncertain',
          reason: key,
        );
        final sent = backend.rpc('archive_customer_appliance').last.json;
        backend.responses['archive_customer_appliance'] = {'item': correct};
        await fixture.success(
          repository.retryPending(userId: fixture.customerId),
        );
        expect(backend.rpc('archive_customer_appliance').last.json, sent);
      }
      expect(original.archivedAt, isNull);
      expect(original.toJson(), originalWire);
    });

    test('rate save receipts reject wrong owner, identity, revision, money or scope terms', () async {
      await actAs(fixture.provider);
      for (final (key, value) in <(String, Object?)>[
        ('id', fixture.id(61)),
        ('provider_id', fixture.otherId),
        ('revision', 2),
        ('city', 'Giza'),
        ('inspection_fee_minor', 20001),
        ('inclusions', 'Different inspection terms.'),
        ('exclusions', ''),
        ('scope_rates', <Object?>[]),
      ]) {
        backend.responses['save_provider_rate_card'] = {
          'item': {...fixture.cardJson(), key: value},
        };
        await fixture.failure(
          repository.saveRateCard(
            fixture.rateDraft(),
            userId: fixture.providerId,
          ),
          'maintenance.errors.uncertain',
          reason: key,
        );
        final sent = backend.rpc('save_provider_rate_card').last.json;
        backend.responses['save_provider_rate_card'] = {
          'item': fixture.cardJson(),
        };
        await fixture.success(
          repository.retryPending(userId: fixture.providerId),
        );
        expect(backend.rpc('save_provider_rate_card').last.json, sent);
      }
    });

    test('saving a draft cannot accept an invented publication in the save response', () async {
      await actAs(fixture.provider);
      backend.responses['save_provider_rate_card'] = {
        'item': fixture.cardJson(
          revision: 1,
          active: true,
          published: fixture.versionJson(revision: 1),
        ),
      };
      await fixture.failure(
        repository.saveRateCard(
          fixture.rateDraft(),
          userId: fixture.providerId,
        ),
        'maintenance.errors.uncertain',
      );
      expect(repository.hasPendingMutation(userId: fixture.providerId), isTrue);
      expect(backend.rpc('publish_provider_rate_card'), isEmpty);
    });

    test('publication receipts must match exact version revision, current terms and requested lifetime', () async {
      await actAs(fixture.provider);
      final card = ProviderRateCard.fromJson(fixture.cardJson());
      final correct = fixture.cardJson(
        revision: 2,
        active: true,
        published: fixture.versionJson(),
      );
      for (final wire in [
        fixture.cardJson(
          revision: 2,
          active: false,
          published: fixture.versionJson(),
        ),
        fixture.cardJson(
          revision: 2,
          active: true,
          published: fixture.versionJson(revision: 1),
        ),
        fixture.cardJson(
          revision: 2,
          active: true,
          fee: 20100,
          published: fixture.versionJson(fee: 20100),
        ),
        fixture.cardJson(
          revision: 2,
          active: true,
          city: 'Giza',
          published: fixture.versionJson(city: 'Giza'),
        ),
        fixture.cardJson(
          revision: 2,
          active: true,
          published: fixture.versionJson(
            validUntil: fixture.instant.add(const Duration(days: 31)),
          ),
        ),
        fixture.cardJson(
          revision: 2,
          active: true,
          published: fixture.versionJson(sourceKind: 'demo_sample'),
        ),
        fixture.cardJson(
          revision: 2,
          active: true,
          published: fixture.versionJson(),
          createdAt: fixture.instant.subtract(const Duration(days: 1)),
        ),
      ]) {
        backend.responses['publish_provider_rate_card'] = {'item': wire};
        await fixture.failure(
          repository.publishRateCard(card, userId: fixture.providerId),
          'maintenance.errors.uncertain',
        );
        final sent = backend.rpc('publish_provider_rate_card').last.json;
        backend.responses['publish_provider_rate_card'] = {'item': correct};
        await fixture.success(
          repository.retryPending(userId: fixture.providerId),
        );
        expect(backend.rpc('publish_provider_rate_card').last.json, sent);
      }
      backend.responses['publish_provider_rate_card'] = {
        'item': fixture.cardJson(
          revision: 2,
          active: true,
          published: fixture.versionJson(
            validUntil: fixture.instant.add(const Duration(days: 365)),
          ),
        ),
      };
      final published = await fixture.success(
        repository.publishRateCard(
          card,
          userId: fixture.providerId,
          validDays: 365,
        ),
      );
      expect(
        published.publishedVersion!.validUntil.difference(
          published.publishedVersion!.publishedAt,
        ),
        const Duration(days: 365),
      );
    });

    test('editing a draft cannot rewrite, replace or withdraw its existing publication', () async {
      await actAs(fixture.provider);
      final published = fixture.versionJson();
      final card = ProviderRateCard.fromJson(
        fixture.cardJson(revision: 2, active: true, published: published),
      );
      final draft = ProviderRateDraft.fromCard(card)
          .copyWith(inspectionFee: '300');
      final correct = fixture.cardJson(
        revision: 3,
        fee: 30000,
        active: true,
        published: published,
      );
      for (final invalid in [
        {...correct, 'is_active': false},
        {...correct, 'published_version': null},
        {
          ...correct,
          'published_version': {...published, 'inspection_fee_minor': 20100},
        },
        {
          ...correct,
          'published_version': {...published, 'id': fixture.id(123)},
        },
        {
          ...correct,
          'published_version': fixture.versionJson(revision: 3, fee: 30000),
        },
      ]) {
        backend.responses['save_provider_rate_card'] = {'item': invalid};
        await fixture.failure(
          repository.saveRateCard(draft, userId: fixture.providerId),
          'maintenance.errors.uncertain',
        );
        final operation = backend.rpc('save_provider_rate_card').last.json;
        backend.responses['save_provider_rate_card'] = {'item': correct};
        await fixture.success(
          repository.retryPending(userId: fixture.providerId),
        );
        expect(backend.rpc('save_provider_rate_card').last.json, operation);
        expect(
          repository.hasPendingMutation(userId: fixture.providerId),
          isFalse,
        );
      }
      expect(backend.rpc('publish_provider_rate_card'), isEmpty);
      expect(card.publishedVersion!.inspectionFeeMinor, 20000);
    });

    test('withdrawal cannot erase, replace or rewrite the retained immutable version', () async {
      await actAs(fixture.provider);
      final published = ProviderRateCard.fromJson(
        fixture.cardJson(
          revision: 2,
          active: true,
          published: fixture.versionJson(),
        ),
      );
      final correct = fixture.cardJson(
        revision: 3,
        published: fixture.versionJson(),
      );
      for (final wire in [
        fixture.cardJson(revision: 3),
        fixture.cardJson(
          revision: 3,
          active: true,
          published: fixture.versionJson(),
        ),
        fixture.cardJson(
          revision: 3,
          published: fixture.versionJson(id: fixture.id(63)),
        ),
        fixture.cardJson(
          revision: 3,
          published: fixture.versionJson(fee: 20100),
        ),
        fixture.cardJson(
          revision: 3,
          fee: 20100,
          published: fixture.versionJson(),
        ),
        fixture.cardJson(
          revision: 3,
          published: fixture.versionJson(
            validUntil: fixture.instant.add(const Duration(days: 31)),
          ),
        ),
      ]) {
        backend.responses['withdraw_provider_rate_card'] = {'item': wire};
        await fixture.failure(
          repository.withdrawRateCard(published, userId: fixture.providerId),
          'maintenance.errors.uncertain',
        );
        final sent = backend.rpc('withdraw_provider_rate_card').last.json;
        backend.responses['withdraw_provider_rate_card'] = {'item': correct};
        await fixture.success(
          repository.retryPending(userId: fixture.providerId),
        );
        expect(backend.rpc('withdraw_provider_rate_card').last.json, sent);
      }
      expect(published.publishedVersion!.id, fixture.versionId);
      expect(published.isActive, isTrue);
    });

    for (final (rpc, fault) in [
      ('save_customer_appliance', 'disconnect'),
      ('archive_customer_appliance', 'malformed'),
      ('save_provider_rate_card', 'malformed'),
      ('publish_provider_rate_card', 'disconnect'),
      ('publish_provider_rate_card', 'malformed'),
      ('publish_provider_rate_card', 'timeout'),
      ('withdraw_provider_rate_card', 'disconnect'),
    ]) {
      test(
        '$rpc $fault remains frozen and retryPending reuses the original operation and payload',
        () async {
          final rate = rpc.contains('rate_card');
          final userId = rate ? fixture.providerId : fixture.customerId;
          if (rate) await actAs(fixture.provider);
          if (fault == 'timeout') {
            await repository.dispose();
            repository = MaintenanceRepository(
              backend.client,
              auth: auth,
              // The gate forces the RPC timeout; allow normal SDK/auth traffic
              // enough headroom when widget tests are running in parallel.
              timeout: const Duration(seconds: 1),
              now: () => fixture.instant,
            );
          }
          final receipt =
              (backend.responses[rpc] as Map<String, Object?>)['item']
                  as Map<String, dynamic>;
          if (rate) {
            backend.responses['get_provider_rate_profile'] = fixture
                .profileJson(cards: [receipt]);
          } else {
            backend.responses['get_customer_appliances'] = {
              'items': rpc == 'archive_customer_appliance'
                  ? <Object?>[]
                  : [receipt],
            };
          }
          final gate = fault == 'timeout' ? _RpcGate(backend, rpc) : null;
          if (gate == null) {
            backend.overrideReply = (call) => call.isRpc(rpc)
                ? fault == 'disconnect'
                      ? const fixture.Reply.disconnected()
                      : const fixture.Reply.json({
                          'private': fixture.privateError,
                        })
                : null;
          }
          final pending = switch (rpc) {
            'save_customer_appliance' => repository.saveAppliance(
              fixture.applianceDraft(),
              userId: userId,
            ),
            'archive_customer_appliance' => repository.archiveAppliance(
              CustomerAppliance.fromJson(fixture.applianceJson()),
              userId: userId,
            ),
            'save_provider_rate_card' => repository.saveRateCard(
              fixture.rateDraft(),
              userId: userId,
            ),
            'publish_provider_rate_card' => repository.publishRateCard(
              ProviderRateCard.fromJson(fixture.cardJson()),
              userId: userId,
            ),
            _ => repository.withdrawRateCard(
              ProviderRateCard.fromJson(
                fixture.cardJson(
                  revision: 2,
                  active: true,
                  published: fixture.versionJson(),
                ),
              ),
              userId: userId,
            ),
          };
          if (gate != null) await gate.started.future;
          await fixture.failure(pending, 'maintenance.errors.uncertain');
          expect(repository.hasPendingMutation(userId: userId), isTrue);
          expect(
            repository.hasPendingMutation(userId: fixture.otherId),
            isFalse,
          );
          final first = backend.rpc(rpc).single;
          final originalId = _operationId(first);
          // Even an apparently committed read is not the immutable operation receipt.
          if (rate) {
            final loaded = await fixture.success(
              repository.rateProfile(userId: userId),
            );
            expect(loaded.cards.single, ProviderRateCard.fromJson(receipt));
          } else {
            final loaded = await fixture.success(
              repository.appliances(userId: userId),
            );
            expect(
              loaded,
              rpc == 'archive_customer_appliance'
                  ? <CustomerAppliance>[]
                  : [CustomerAppliance.fromJson(receipt)],
            );
          }
          expect(repository.hasPendingMutation(userId: userId), isTrue);
          final calls = backend.rpcs.length;
          if (rate) {
            await fixture.failure(
              repository.saveRateCard(
                fixture
                    .rateDraft(id: fixture.id(810))
                    .copyWith(inspectionFee: '800'),
                userId: userId,
              ),
              'maintenance.errors.uncertain',
            );
          } else {
            await fixture.failure(
              repository.saveAppliance(
                fixture
                    .applianceDraft(id: fixture.id(810))
                    .copyWith(label: 'Changed pending intent'),
                userId: userId,
              ),
              'maintenance.errors.uncertain',
            );
          }
          expect(backend.rpcs, hasLength(calls));
          gate?.response.complete(null);
          backend.overrideReply = null;
          await fixture.success(repository.retryPending(userId: userId));
          final retry = backend.rpc(rpc).last;
          expect(backend.rpc(rpc), hasLength(2));
          expect(_operationId(retry), originalId);
          expect(retry.json, first.json);
          expect(retry.authorization, first.authorization);
          expect(repository.hasPendingMutation(userId: userId), isFalse);
          if (rate) {
            final reloaded = (await fixture.success(
              repository.rateProfile(userId: userId),
            )).cards.single;
            expect(reloaded, ProviderRateCard.fromJson(receipt));
            if (reloaded.publishedVersion != null) {
              expect(reloaded.publishedVersion!.id, fixture.versionId);
            }
          } else {
            final reloaded = await fixture.success(
              repository.appliances(userId: userId),
            );
            expect(
              reloaded,
              rpc == 'archive_customer_appliance'
                  ? <CustomerAppliance>[]
                  : [CustomerAppliance.fromJson(receipt)],
            );
          }
          final count = backend.rpcs.length;
          await fixture.success(repository.retryPending(userId: userId));
          expect(backend.rpcs, hasLength(count));
        },
      );
    }

    test('absent, newer, matching and failed loads cannot manufacture certainty for a pending save', () async {
      backend.overrideReply = (call) => call.isRpc('save_customer_appliance')
          ? const fixture.Reply.disconnected()
          : null;
      await fixture.failure(
        repository.saveAppliance(
          fixture.applianceDraft(),
          userId: fixture.customerId,
        ),
        'maintenance.errors.uncertain',
      );
      final sent = backend.rpc('save_customer_appliance').single.json;
      for (final items in <List<Map<String, dynamic>>>[
        [],
        [fixture.applianceJson()],
        [fixture.applianceJson(revision: 3, label: 'Later saved label')],
      ]) {
        backend.responses['get_customer_appliances'] = {'items': items};
        await fixture.success(
          repository.appliances(userId: fixture.customerId),
        );
        expect(
          repository.hasPendingMutation(userId: fixture.customerId),
          isTrue,
        );
      }
      backend.overrideReply = (call) => call.isRpc('get_customer_appliances')
          ? fixture.Reply.sqlError(fixture.privateError, code: '42P01')
          : null;
      await fixture.failure(
        repository.appliances(userId: fixture.customerId),
        'maintenance.errors.unavailable',
      );
      expect(repository.hasPendingMutation(userId: fixture.customerId), isTrue);
      backend.overrideReply = null;
      await fixture.success(
        repository.retryPending(userId: fixture.customerId),
      );
      expect(backend.rpc('save_customer_appliance').last.json, sent);
      final reloaded = (await fixture.success(
        repository.appliances(userId: fixture.customerId),
      )).single;
      expect(reloaded.revision, 3);
      expect(reloaded.label, 'Later saved label');
      expect(
        repository.hasPendingMutation(userId: fixture.customerId),
        isFalse,
      );
    });

    test('ordinary SDK refresh preserves pending intent and binds its retry to the refreshed bearer', () async {
      await actAs(fixture.provider);
      final gate = _RpcGate(backend, 'save_provider_rate_card');
      final originalDraft = fixture.rateDraft();
      final pending = repository.saveRateCard(
        originalDraft,
        userId: fixture.providerId,
      );
      await gate.started.future;
      backend.refreshedToken = 'refreshed-maintenance-token';
      await backend.client.auth.refreshSession();
      gate.response.complete(const fixture.Reply.disconnected());
      await fixture.failure(pending, 'maintenance.errors.uncertain');
      final first = backend.rpc('save_provider_rate_card').single;
      expect(first.authorization, 'Bearer test-token-${fixture.providerId}');
      expect(repository.hasPendingMutation(userId: fixture.providerId), isTrue);
      backend.overrideReply = null;
      backend.client.rest.headers['Authorization'] =
          'Bearer another-account-token';
      await fixture.success(
        repository.retryPending(userId: fixture.providerId),
      );
      final retried = backend.rpc('save_provider_rate_card').last;
      expect(retried.json, first.json);
      expect(retried.authorization, 'Bearer refreshed-maintenance-token');
      expect(
        backend.client.rest.headers['Authorization'],
        'Bearer another-account-token',
      );
      expect(
        repository.hasPendingMutation(userId: fixture.providerId),
        isFalse,
      );
      expect(originalDraft.scopeRates.single.minimum, '250');
    });

    test('an expired SDK session is refreshed before the request bearer is pinned', () async {
      await actAs(fixture.provider);
      String encode(Map<String, Object> json) =>
          base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
      final expiredToken =
          '${encode({'alg': 'HS256', 'typ': 'JWT'})}.${encode({'sub': fixture.providerId, 'role': 'authenticated', 'exp': 1})}.test-signature';
      await backend.client.auth.setInitialSession(
        jsonEncode({
          ...backend.sessionJson(userId: fixture.providerId),
          'access_token': expiredToken,
        }),
      );
      expect(backend.client.auth.currentSession!.isExpired, isTrue);
      backend.refreshedToken = 'on-demand-refreshed-maintenance-token';
      backend.client.rest.headers['Authorization'] =
          'Bearer another-account-token';
      final saved = await fixture.success(
        repository.saveRateCard(
          fixture.rateDraft(),
          userId: fixture.providerId,
        ),
      );
      expect(saved, ProviderRateCard.fromJson(fixture.cardJson()));
      expect(backend.calls.first.uri.path, '/auth/v1/token');
      expect(
        backend.calls.first.uri.queryParameters['grant_type'],
        'refresh_token',
      );
      expect(backend.calls.first.json, {'refresh_token': 'test-refresh-token'});
      expect(
        backend.rpc('save_provider_rate_card').single.authorization,
        'Bearer on-demand-refreshed-maintenance-token',
      );
      expect(
        backend.client.auth.currentSession!.accessToken,
        backend.refreshedToken,
      );
      expect(
        backend.client.rest.headers['Authorization'],
        'Bearer another-account-token',
      );
      expect(backend.rpcs, hasLength(1));
      expect(
        repository.hasPendingMutation(userId: fixture.providerId),
        isFalse,
      );
    });

    test('a definite operation retry rejection clears pending without treating a read as proof', () async {
      backend.overrideReply = (call) => call.isRpc('save_customer_appliance')
          ? const fixture.Reply.disconnected()
          : null;
      await fixture.failure(
        repository.saveAppliance(
          fixture.applianceDraft(),
          userId: fixture.customerId,
        ),
        'maintenance.errors.uncertain',
      );
      final original = backend.rpc('save_customer_appliance').single;
      backend.overrideReply = (call) => call.isRpc('save_customer_appliance')
          ? fixture.Reply.sqlError('maintenance.errors.conflict')
          : null;
      await fixture.failure(
        repository.retryPending(userId: fixture.customerId),
        'maintenance.errors.conflict',
      );
      expect(backend.rpc('save_customer_appliance').last.json, original.json);
      expect(
        repository.hasPendingMutation(userId: fixture.customerId),
        isFalse,
      );
      expect(backend.rpc('get_customer_appliances'), isEmpty);
      backend.overrideReply = null;
      backend.responses['save_customer_appliance'] = {
        'item': fixture.applianceJson(
          label: 'Changed after definite rejection',
        ),
      };
      await fixture.success(
        repository.saveAppliance(
          fixture.applianceDraft().copyWith(
            label: 'Changed after definite rejection',
          ),
          userId: fixture.customerId,
        ),
      );
      expect(
        _operationId(backend.rpc('save_customer_appliance').last),
        isNot(_operationId(original)),
      );
    });

    test('an exact re-submission reuses a pending operation rather than generating a new ID', () async {
      backend.overrideReply = (call) => call.isRpc('save_customer_appliance')
          ? const fixture.Reply.disconnected()
          : null;
      final draft = fixture.applianceDraft();
      await fixture.failure(
        repository.saveAppliance(draft, userId: fixture.customerId),
        'maintenance.errors.uncertain',
      );
      final first = backend.rpc('save_customer_appliance').single.json;
      backend.overrideReply = null;
      expect(
        await fixture.success(
          repository.saveAppliance(draft, userId: fixture.customerId),
        ),
        CustomerAppliance.fromJson(fixture.applianceJson()),
      );
      expect(backend.rpc('save_customer_appliance').last.json, first);
      expect(
        repository.hasPendingMutation(userId: fixture.customerId),
        isFalse,
      );
    });

    test('pending operations are invalidated by same-user SDK replacement and never replayed as another actor', () async {
      backend.overrideReply = (call) => call.isRpc('save_customer_appliance')
          ? const fixture.Reply.disconnected()
          : null;
      await fixture.failure(
        repository.saveAppliance(
          fixture.applianceDraft(),
          userId: fixture.customerId,
        ),
        'maintenance.errors.uncertain',
      );
      expect(repository.hasPendingMutation(userId: fixture.customerId), isTrue);
      await backend.setSession();
      expect(
        repository.hasPendingMutation(userId: fixture.customerId),
        isFalse,
      );
      await fixture.success(
        repository.retryPending(userId: fixture.customerId),
      );
      await actAs(fixture.otherCustomer);
      await fixture.failure(
        repository.retryPending(userId: fixture.customerId),
        'maintenance.errors.access',
      );
      await fixture.success(repository.retryPending(userId: fixture.otherId));
      expect(backend.rpc('save_customer_appliance'), hasLength(1));
    });

    test('SDK read timeouts are safe failures without creating or clearing pending writes', () async {
      await repository.dispose();
      repository = MaintenanceRepository(
        backend.client,
        auth: auth,
        timeout: const Duration(seconds: 1),
      );
      final gate = _RpcGate(backend, 'get_customer_appliances');
      final pending = repository.appliances(userId: fixture.customerId);
      await gate.started.future;
      final failure = await fixture.failure(pending, 'errors.network');
      expect(failure, isA<NetworkFailure>());
      expect(
        repository.hasPendingMutation(userId: fixture.customerId),
        isFalse,
      );
      gate.response.complete(null);
    });
  });
}

AppUser _sampleUser([int index = 0]) {
  final sample = DemoMaintenanceStore.sampleProviders[index];
  return AppUser(
    id: sample.id,
    email: sample.email,
    name: sample.name,
    role: UserRole.provider,
  );
}

class _MutableCatalog extends CatalogRepository {
  final inactive = <ApplianceType>{};
  Failure? error;
  int calls = 0;

  @override
  FutureEither<List<ServiceCategory>> loadCategories() async {
    calls++;
    final failure = error;
    if (failure != null) return left(failure);
    return right([
      for (final type in ApplianceType.values)
        ServiceCategory(
          id: DemoMaintenanceStore.categoryId(type),
          slug: type.categorySlug,
          nameEn: type.wireName,
          nameAr: '${type.wireName} AR',
          descriptionEn: '',
          descriptionAr: '',
          iconKey: type.categorySlug,
          sortOrder: type.index,
          isActive: !inactive.contains(type),
        ),
    ]);
  }
}

class _DropReplyStore extends DemoMaintenanceStore {
  _DropReplyStore({required super.marketplace}) : super(now: fixture.instant);

  int commits = 0;

  @override
  Map<String, dynamic> commit(
    String userId,
    String rpc,
    Map<String, Object?> params,
    Map<String, Object?> Function() action,
  ) {
    final result = super.commit(userId, rpc, params, action);
    commits++;
    if (commits == 1) {
      throw const FormatException(fixture.privateError);
    }
    return result;
  }
}

String _operationId(fixture.Call call) {
  final value = call.json['p_operation_id'];
  expect(value, isA<String>());
  final id = value as String;
  expect(ServiceRequestDraft.validId(id), isTrue);
  return id;
}

Future<void> _allDenied(
  MaintenanceRepository repository, {
  String userId = fixture.customerId,
  String key = 'maintenance.errors.access',
}) async {
  await fixture.failure(repository.catalog(userId: userId), key);
  await fixture.failure(repository.appliances(userId: userId), key);
  await fixture.failure(
    repository.saveAppliance(fixture.applianceDraft(), userId: userId),
    key,
  );
  await fixture.failure(
    repository.archiveAppliance(
      CustomerAppliance.fromJson(fixture.applianceJson()),
      userId: userId,
    ),
    key,
  );
  await fixture.failure(repository.rateProfile(userId: userId), key);
  await fixture.failure(
    repository.saveRateCard(fixture.rateDraft(), userId: userId),
    key,
  );
  final card = ProviderRateCard.fromJson(fixture.cardJson());
  await fixture.failure(repository.publishRateCard(card, userId: userId), key);
  await fixture.failure(repository.withdrawRateCard(card, userId: userId), key);
  await fixture.failure(repository.retryPending(userId: userId), key);
}

class _RpcGate {
  _RpcGate(fixture.MaintenanceBackend backend, String rpc) {
    backend.overrideReply = (call) {
      if (!call.isRpc(rpc)) return null;
      if (!started.isCompleted) started.complete();
      return response.future;
    };
    addTearDown(() {
      if (!response.isCompleted) response.complete(null);
    });
  }

  final started = Completer<void>();
  final response = Completer<fixture.Reply?>();
}
