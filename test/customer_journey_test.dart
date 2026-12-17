import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:salahly/src/app.dart';
import 'package:salahly/src/data/models/inspection_dispatch.dart';
import 'package:salahly/src/data/models/maintenance.dart';
import 'package:salahly/src/data/models/marketplace.dart';
import 'package:salahly/src/data/models/service_request.dart';
import 'package:salahly/src/data/repositories/catalog_repository.dart';
import 'package:salahly/src/data/repositories/demo_auth_repository.dart';
import 'package:salahly/src/data/repositories/demo_maintenance_store.dart';
import 'package:salahly/src/data/repositories/demo_marketplace_store.dart';
import 'package:salahly/src/data/repositories/inspection_dispatch_repository.dart';
import 'package:salahly/src/data/repositories/maintenance_repository.dart';
import 'package:salahly/src/data/repositories/marketplace_repository.dart';
import 'package:salahly/src/data/repositories/service_request_repository.dart';
import 'package:salahly/src/routing/app_routes.dart';
import 'package:salahly/src/services/request_photo_picker.dart';
import 'package:salahly/src/shared/widgets/app_button.dart';
import 'package:salahly/src/shared/wrappers/state_wrapper.dart';
import 'package:salahly/src/ui/appliances/appliance_activity_cubit.dart';
import 'package:salahly/src/ui/appliances/customer_appliances_cubit.dart';
import 'package:salahly/src/ui/appliances/customer_appliances_page.dart';
import 'package:salahly/src/ui/auth/bloc/session_bloc.dart';
import 'package:salahly/src/ui/dispatch/inspection_dispatch_cubit.dart';
import 'package:salahly/src/ui/dispatch/inspection_dispatch_page.dart';
import 'package:salahly/src/ui/marketplace/jobs_page.dart';
import 'package:salahly/src/ui/requests/service_request_form_cubit.dart';
import 'package:salahly/src/ui/requests/service_request_form_page.dart';
import 'package:salahly/src/utils/typedefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _customer = DemoMarketplaceStore.sampleCustomerId;
const _washer = 'demo-washer-one';
const _foreignAppliance = '99999999-9999-4999-8999-999999999999';

Future<T> _ok<T>(FutureEither<T> future) async => (await future).fold(
  (failure) => throw TestFailure(failure.message),
  (value) => value,
);

Future<void> _fails<T>(FutureEither<T> future, String key) async => expect(
  (await future).fold((failure) => failure.message, (_) => 'success'),
  key,
);

class _Journey {
  _Journey() {
    inventory = DemoMaintenanceStore(marketplace: store);
    maintenance = MaintenanceRepository(
      null,
      auth: auth,
      catalogRepository: catalog,
      demoStore: inventory,
    );
    requests = ServiceRequestRepository(
      authRepository: auth,
      demoStore: store,
      maintenanceRepository: maintenance,
    );
    marketplace = MarketplaceRepository(authRepository: auth, demoStore: store);
    inspections = InspectionDispatchRepository(
      authRepository: auth,
      marketplaceStore: store,
      maintenanceStore: inventory,
      catalogRepository: catalog,
    );
  }
  final auth = DemoAuthRepository();
  final catalog = CatalogRepository();
  final store = DemoMarketplaceStore();
  late final DemoMaintenanceStore inventory;
  late final MaintenanceRepository maintenance;
  late final ServiceRequestRepository requests;
  late final MarketplaceRepository marketplace;
  late final InspectionDispatchRepository inspections;

  Future<void> login([String email = DemoAuthRepository.customerEmail]) async {
    await _ok(
      auth.login(email: email, password: DemoAuthRepository.demoPassword),
    );
  }

  Future<CustomerAppliance> addAppliance() => _ok(
    maintenance.saveAppliance(
      ApplianceDraft.create().copyWith(label: 'Kitchen washer'),
      userId: _customer,
    ),
  );

  CustomerAppliance seedAppliance() {
    final now = DateTime.now().toUtc();
    final appliance = CustomerAppliance(
      id: newMaintenanceId(),
      customerId: _customer,
      type: ApplianceType.washingMachine,
      label: 'Kitchen washer',
      revision: 1,
      createdAt: now,
      updatedAt: now,
    );
    inventory.appliances[appliance.id] = appliance;
    return appliance;
  }

  InspectionVisit seedInspection(CustomerAppliance appliance) {
    final now = DateTime.now().toUtc();
    final fee = InspectionFeeSnapshot.fromRate(
      inventory.versions.values.firstWhere(
        (version) => version.providerId == _washer,
      ),
    );
    final requestId = newMaintenanceId();
    final offerId = newMaintenanceId();
    final token = newMaintenanceId();
    const summary = 'The washer has a draining problem.';
    const description = 'The kitchen washer stops before draining the water.';
    const address = '42 Synthetic Street, apartment 3';
    final request = InspectionRequest(
      id: requestId,
      customerId: _customer,
      applianceId: appliance.id,
      type: appliance.type,
      categoryId: DemoMaintenanceStore.categoryId(appliance.type),
      summary: summary,
      description: description,
      city: 'Cairo',
      address: address,
      point: const DispatchPoint(latitude: 30.0444, longitude: 31.2357),
      locationConsent: true,
      disclosureConsent: true,
      status: InspectionRequestStatus.confirmed,
      wave: 1,
      candidateOfferId: offerId,
      createdAt: now,
      updatedAt: now,
    );
    final offer = InspectionOffer(
      id: offerId,
      requestId: requestId,
      providerId: _washer,
      providerName: 'Sample Washer Provider 1',
      type: appliance.type,
      summary: summary,
      city: 'Cairo',
      status: InspectionOfferStatus.accepted,
      wave: 1,
      fee: fee,
      distanceKm: 0,
      expiresAt: now.add(const Duration(seconds: 30)),
      reservationUntil: now.add(const Duration(seconds: 90)),
      claimToken: token,
      createdAt: now,
      updatedAt: now,
    );
    final visit = InspectionVisit(
      id: newMaintenanceId(),
      requestId: requestId,
      offerId: offerId,
      customerId: _customer,
      providerId: _washer,
      providerName: offer.providerName,
      status: InspectionVisitStatus.confirmed,
      fee: fee,
      claimToken: token,
      city: 'Cairo',
      description: description,
      address: address,
      createdAt: now,
      updatedAt: now,
    );
    final dispatch = inspections.demoStore!;
    dispatch.requests[request.id] = request;
    dispatch.offers[offer.id] = offer;
    dispatch.visits[visit.id] = visit;
    return visit;
  }

  ServiceRequestDraft draft({String? applianceId, String? categoryId}) =>
      ServiceRequestDraft.create(
        categoryId:
            categoryId ??
            DemoMaintenanceStore.categoryId(ApplianceType.washingMachine),
        applianceId: applianceId,
        city: 'Cairo',
      ).copyWith(
        title: 'The washer does not drain',
        description: 'The kitchen washer stops before draining the water.',
        address: '42 Synthetic Street, apartment 3',
        consent: true,
      );

  Future<void> dispose() async {
    await inspections.dispose();
    await maintenance.dispose();
    await auth.dispose();
  }
}

class _Translations extends AssetLoader {
  const _Translations();
  @override
  Future<Map<String, dynamic>> load(String path, Locale locale) async =>
      jsonDecode(File('$path/${locale.languageCode}.json').readAsStringSync())
          as Map<String, dynamic>;
}

Future<void> _settle(WidgetTester tester) async {
  for (var frame = 0; frame < 12; frame++) {
    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  }
  await tester.pumpAndSettle();
}

Future<void> _pump(
  WidgetTester tester,
  _Journey journey,
  String location, {
  Locale locale = const Locale('en'),
  double scale = 1,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  await tester.pumpWidget(
    EasyLocalization(
      supportedLocales: const [Locale('en'), Locale('ar')],
      path: 'assets/translations',
      startLocale: locale,
      fallbackLocale: const Locale('en'),
      saveLocale: false,
      assetLoader: const _Translations(),
      child: StateWrapper(
        authRepository: journey.auth,
        serviceRequestRepository: journey.requests,
        maintenanceRepository: journey.maintenance,
        marketplaceRepository: journey.marketplace,
        inspectionDispatchRepository: journey.inspections,
        child: App(initialLocation: location),
      ),
    ),
  );
  await _settle(tester);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    // StateWrapper owns and disposes the injected repositories.
    await tester.pump();
  });
}

Future<void> _visible(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isEmpty) {
    final scroll = find.byType(Scrollable).first;
    tester.state<ScrollableState>(scroll).position.jumpTo(0);
    await tester.pump();
    if (finder.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        finder,
        200,
        scrollable: scroll,
        maxScrolls: 60,
      );
    }
  }
  await tester.ensureVisible(finder);
  await _settle(tester);
}

Future<void> _tap(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await _visible(tester, finder);
  await tester.tap(finder);
  await _settle(tester);
}

Future<SessionBloc> _session(_Journey journey) async {
  final session = SessionBloc(repository: journey.auth);
  if (session.state.status != SessionStatus.authenticated) {
    await session.stream.firstWhere(
      (state) => state.status == SessionStatus.authenticated,
    );
  }
  return session;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    EasyLocalization.logger.enableBuildModes = [];
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'linked and unlinked requests remain independent and links are immutable',
    () async {
      final journey = _Journey();
      addTearDown(journey.dispose);
      await journey.login();
      final appliance = await journey.addAppliance();
      final linkedDraft = journey.draft(applianceId: appliance.id);
      final linked = await _ok(
        journey.requests.submitRequest(linkedDraft, userId: _customer),
      );
      final unlinked = await _ok(
        journey.requests.submitRequest(journey.draft(), userId: _customer),
      );
      expect(linked.applianceId, appliance.id);
      expect(unlinked.applianceId, isNull);
      expect(ServiceRequest.fromJson(linked.toJson()), linked);
      expect(linkedDraft.copyWith(clearAppliance: true).applianceId, isNull);
      expect(linkedDraft.copyWith(clearAppliance: true).id, linkedDraft.id);
      await _fails(
        journey.requests.submitRequest(
          linkedDraft.copyWith(clearAppliance: true),
          userId: _customer,
        ),
        'requests.errors.conflict',
      );
      await _fails(
        journey.requests.submitRequest(
          journey.draft(applianceId: _foreignAppliance),
          userId: _customer,
        ),
        'requests.errors.appliance',
      );
      await _fails(
        journey.requests.submitRequest(
          journey.draft(applianceId: appliance.id, categoryId: 'demo-plumbing'),
          userId: _customer,
        ),
        'requests.errors.appliance_category',
      );
      await _ok(
        journey.maintenance.archiveAppliance(appliance, userId: _customer),
      );
      expect(
        await _ok(
          journey.requests.submitRequest(linkedDraft, userId: _customer),
        ),
        linked,
      );
      await _fails(
        journey.requests.submitRequest(
          journey.draft(applianceId: appliance.id),
          userId: _customer,
        ),
        'requests.errors.appliance',
      );
      expect(
        (await _ok(
          journey.requests.loadRequests(
            userId: _customer,
            applianceId: appliance.id,
          ),
        )).items,
        [linked],
      );
      expect(
        (await _ok(
          journey.requests.submitRequest(journey.draft(), userId: _customer),
        )).applianceId,
        isNull,
      );
    },
  );

  test('appliance history filters before every keyset page', () async {
    final journey = _Journey();
    addTearDown(journey.dispose);
    await journey.login();
    final appliance = await journey.addAppliance();
    final expected = <String>{};
    for (var index = 0; index < 25; index++) {
      final request = await _ok(
        journey.requests.submitRequest(
          journey.draft(applianceId: index.isEven ? appliance.id : null),
          userId: _customer,
        ),
      );
      if (index.isEven) expected.add(request.id);
    }
    final found = <String>{};
    ServiceRequest? cursor;
    for (var pageNumber = 0; pageNumber < 5; pageNumber++) {
      final page = await _ok(
        journey.requests.loadRequests(
          userId: _customer,
          applianceId: appliance.id,
          before: cursor,
          limit: 3,
        ),
      );
      expect(
        page.items.every((request) => request.applianceId == appliance.id),
        isTrue,
      );
      found.addAll(page.items.map((request) => request.id));
      if (!page.hasMore) break;
      cursor = page.items.last;
    }
    expect(found, expected);
    await _fails(
      journey.requests.loadRequests(
        userId: _customer,
        applianceId: 'not-an-appliance-id',
      ),
      'requests.errors.appliance',
    );
  });

  test(
    'completed booking updates recorded appliance activity, not owner dates',
    () async {
      final journey = _Journey();
      addTearDown(journey.dispose);
      await journey.login();
      final appliance = await journey.addAppliance();
      final request = await _ok(
        journey.requests.submitRequest(
          journey.draft(applianceId: appliance.id),
          userId: _customer,
        ),
      );
      final listing = await _ok(
        journey.marketplace.publishListing(
          request.id,
          userId: _customer,
          summary: 'The washer needs help with draining.',
          city: 'Cairo',
          consent: true,
        ),
      );
      expect(listing.summary, 'The washer needs help with draining.');
      await journey.login('washer1@salahly.demo');
      final quote = await _ok(
        journey.marketplace.saveQuote(
          QuoteDraft(
            requestId: request.id,
            amount: '250',
            duration: '60',
            notes: 'Check the drain pump.',
          ),
          userId: _washer,
        ),
      );
      await journey.login();
      var job = await _ok(
        journey.marketplace.acceptQuote(
          quote,
          userId: _customer,
          consent: true,
        ),
      );
      await journey.login('washer1@salahly.demo');
      job = await _ok(
        journey.marketplace.transitionJob(
          job,
          JobStatus.inProgress,
          userId: _washer,
        ),
      );
      job = await _ok(
        journey.marketplace.transitionJob(
          job,
          JobStatus.awaitingConfirmation,
          userId: _washer,
        ),
      );
      await journey.login();
      job = await _ok(
        journey.marketplace.transitionJob(
          job,
          JobStatus.completed,
          userId: _customer,
        ),
      );
      final session = await _session(journey);
      final activity = ApplianceActivityCubit(
        userId: _customer,
        applianceId: appliance.id,
        requests: journey.requests,
        marketplace: journey.marketplace,
        inspections: journey.inspections,
        session: session,
      );
      addTearDown(() async {
        await activity.close();
        await session.close();
      });
      await activity.refresh();
      expect(
        activity.state.requests.single.status,
        ServiceRequestStatus.assigned,
      );
      expect(activity.state.jobs[request.id], job);
      expect(activity.state.jobs[request.id]!.status, JobStatus.completed);
      expect(activity.state.unavailableBookings, isEmpty);
      expect(
        (await _ok(journey.maintenance.appliances(userId: _customer)))
            .single
            .lastServicedOn,
        isNull,
      );
      await journey.auth.logout();
      if (session.state.status != SessionStatus.unauthenticated) {
        await session.stream.firstWhere(
          (state) => state.status == SessionStatus.unauthenticated,
        );
      }
      expect(activity.state.revoked, isTrue);
      expect(activity.state.requests, isEmpty);
      expect(activity.state.jobs, isEmpty);
    },
  );

  test(
    'request prefill is contextual, optional and never grants consent',
    () async {
      final journey = _Journey();
      addTearDown(journey.dispose);
      await journey.login();
      final appliance = await journey.addAppliance();
      final form = ServiceRequestFormCubit(
        userId: _customer,
        repository: journey.requests,
        catalog: journey.catalog,
        photoPicker: RequestPhotoPicker.instance,
        maintenanceRepository: journey.maintenance,
        initialApplianceId: appliance.id,
      );
      addTearDown(form.close);
      await form.load();
      if (form.state.appliancesLoading) {
        await form.stream.firstWhere((state) => !state.appliancesLoading);
      }
      expect(form.state.draft.applianceId, appliance.id);
      expect(
        form.state.draft.categoryId,
        DemoMaintenanceStore.categoryId(appliance.type),
      );
      expect(form.state.draft.consent, isFalse);
      expect(form.state.submitted, isNull);
      form.setConsent(true);
      form.selectCategory('demo-plumbing');
      expect(form.state.draft.applianceId, isNull);
      expect(form.state.applianceMessage, 'requests.appliance_cleared');
      expect(form.state.draft.consent, isFalse);
      form.selectAppliance(appliance.id);
      expect(form.state.draft.applianceId, appliance.id);
      form.clearAppliance();
      expect(form.state.draft.applianceId, isNull);
    },
  );

  testWidgets(
    'appliance details offer normal service and prefilled inspection without consent',
    (tester) async {
      final journey = _Journey();
      await journey.login();
      final appliance = journey.seedAppliance();
      await _pump(
        tester,
        journey,
        '${AppRoutes.customerAppliances}?applianceId=${appliance.id}',
      );
      expect(find.byType(CustomerAppliancesPage), findsOneWidget);
      final appliances = tester
          .element(find.byType(RefreshIndicator).first)
          .read<CustomerAppliancesCubit>();
      expect(appliances.state.selectedApplianceId, appliance.id);
      await _tap(tester, 'appliance-request-service-${appliance.id}');
      expect(find.byType(ServiceRequestFormPage), findsOneWidget);
      final form = tester
          .element(find.byKey(const ValueKey('request-title')))
          .read<ServiceRequestFormCubit>();
      expect(form.state.draft.applianceId, appliance.id);
      expect(form.state.draft.consent, isFalse);
      expect(form.state.submitted, isNull);
      await tester.tap(find.byType(BackButton));
      await _settle(tester);
      if (find.byType(AlertDialog).evaluate().isNotEmpty) {
        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('requests.discard'.tr()),
          ),
        );
        await _settle(tester);
      }
      await _tap(tester, 'appliance-book-inspection-${appliance.id}');
      expect(find.byType(InspectionDispatchPage), findsOneWidget);
      final inspection = tester
          .element(find.byType(RefreshIndicator).first)
          .read<InspectionDispatchCubit>();
      expect(inspection.state.selectedApplianceId, appliance.id);
      expect(inspection.state.draftId, isNotNull);
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(const ValueKey('dispatch-location-consent')),
            )
            .value,
        isFalse,
      );
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(const ValueKey('dispatch-disclosure-consent')),
            )
            .value,
        isFalse,
      );
      expect(inspection.state.snapshot!.requests, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'confirmed inspection appears in My bookings and opens its real details',
    (tester) async {
      final journey = _Journey();
      await journey.login();
      final visit = journey.seedInspection(journey.seedAppliance());
      await _pump(tester, journey, AppRoutes.jobs);
      expect(find.byType(JobsPage), findsOneWidget);
      expect(find.text('My bookings'), findsOneWidget);
      expect(find.text('Confirmed inspection'), findsOneWidget);
      await _tap(tester, 'booking-inspection-${visit.id}');
      expect(find.byType(InspectionDispatchPage), findsOneWidget);
      final cubit = tester
          .element(find.byType(RefreshIndicator).first)
          .read<InspectionDispatchCubit>();
      expect(cubit.initialRequestId, visit.requestId);
      expect(cubit.customerRequests.single.id, visit.requestId);
      expect(
        cubit.state.serviceQuery['applianceId'],
        cubit.customerRequests.single.applianceId,
      );
      expect(cubit.visitFor(cubit.customerRequests.single)!.fee, visit.fee);
      expect(
        find.byKey(ValueKey('dispatch-visit-${visit.id}')),
        findsOneWidget,
      );
      expect(find.text('Completed inspection'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final locale in const [Locale('en'), Locale('ar')]) {
    testWidgets(
      'selected appliance activity fits large text in ${locale.languageCode}',
      (tester) async {
        final journey = _Journey();
        await journey.login();
        final appliance = journey.seedAppliance();
        await _pump(
          tester,
          journey,
          '${AppRoutes.customerAppliances}?applianceId=${appliance.id}',
          locale: locale,
          scale: 1.8,
        );
        await _visible(
          tester,
          find.byKey(const ValueKey('appliance-all-requests')),
        );
        expect(tester.takeException(), isNull);
        expect(find.byType(AppButton), findsWidgets);
      },
    );
  }

  test(
    'focused appliance inspection history explains an active request elsewhere',
    () async {
      final journey = _Journey();
      addTearDown(journey.dispose);
      await journey.login();
      final selected = journey.seedAppliance();
      final other = journey.seedAppliance();
      final visit = journey.seedInspection(other);
      final dispatch = journey.inspections.demoStore!;
      dispatch.requests[visit.requestId] = InspectionRequest.fromJson({
        ...dispatch.requests[visit.requestId]!.toJson(),
        'status': 'needs_retry',
        'candidate_offer_id': null,
      });
      dispatch.offers.clear();
      dispatch.visits.clear();
      final session = await _session(journey);
      final cubit = InspectionDispatchCubit(
        userId: _customer,
        repository: journey.inspections,
        maintenance: journey.maintenance,
        session: session,
        initialApplianceId: selected.id,
        startNew: true,
      );
      addTearDown(() async {
        await cubit.close();
        await session.close();
      });
      await cubit.load();
      expect(cubit.customerRequests, isEmpty);
      expect(cubit.hasHiddenActiveSearch, isTrue);
      expect(cubit.state.canStart, isFalse);
      expect(cubit.state.canRequestService, isTrue);
      cubit.showAllHistory();
      expect(cubit.hasHiddenActiveSearch, isFalse);
      expect(cubit.customerRequests.single.id, visit.requestId);
    },
  );

  test('English and Arabic customer keys and placeholders are identical', () {
    Map<String, String> flatten(
      Map<String, dynamic> values, [
      String prefix = '',
    ]) => {
      for (final entry in values.entries)
        if (entry.value is Map<String, dynamic>)
          ...flatten(
            entry.value as Map<String, dynamic>,
            '$prefix${entry.key}.',
          )
        else
          '$prefix${entry.key}': entry.value as String,
    };
    final en = flatten(
      jsonDecode(File('assets/translations/en.json').readAsStringSync())
          as Map<String, dynamic>,
    );
    final ar = flatten(
      jsonDecode(File('assets/translations/ar.json').readAsStringSync())
          as Map<String, dynamic>,
    );
    expect(en.keys.toSet(), ar.keys.toSet());
    for (final key in en.keys) {
      final placeholders = RegExp(r'\{[^{}]+\}');
      expect(
        placeholders
            .allMatches(en[key]!)
            .map((match) => match.group(0))
            .toSet(),
        placeholders
            .allMatches(ar[key]!)
            .map((match) => match.group(0))
            .toSet(),
        reason: key,
      );
    }
    expect(en['home.discovery_title'], 'Services for your home');
    expect(en['requests.new_request'], 'Request a service');
    expect(en['bookings.title'], 'My bookings');
    expect(en['marketplace.jobs'], 'My jobs');
  });
}
