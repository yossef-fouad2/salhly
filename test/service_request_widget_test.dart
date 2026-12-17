import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:salahly/src/app.dart';
import 'package:salahly/src/data/models/grounded_estimate.dart';
import 'package:salahly/src/data/models/maintenance.dart';
import 'package:salahly/src/data/models/service_request.dart';
import 'package:salahly/src/data/models/marketplace.dart';
import 'package:salahly/src/data/models/user_model.dart';
import 'package:salahly/src/data/repositories/demo_marketplace_store.dart';
import 'package:salahly/src/data/repositories/demo_auth_repository.dart';
import 'package:salahly/src/data/repositories/maintenance_repository.dart';
import 'package:salahly/src/data/repositories/marketplace_repository.dart';
import 'package:salahly/src/data/repositories/service_request_repository.dart';
import 'package:salahly/src/routing/app_routes.dart';
import 'package:salahly/src/services/request_photo_picker.dart';
import 'package:salahly/src/services/request_location_service.dart';
import 'package:salahly/src/shared/motion/staggered_entrance.dart';
import 'package:salahly/src/shared/widgets/app_button.dart';
import 'package:salahly/src/shared/wrappers/state_wrapper.dart';
import 'package:salahly/src/ui/requests/request_photo_image.dart';
import 'package:salahly/src/ui/requests/service_request_detail_page.dart';
import 'package:salahly/src/ui/requests/service_request_form_cubit.dart';
import 'package:salahly/src/ui/requests/service_request_form_page.dart';
import 'package:salahly/src/ui/requests/service_request_history_page.dart';
import 'package:salahly/src/ui/requests/service_request_history_cubit.dart';
import 'package:salahly/src/ui/requests/service_request_location_step.dart';
import 'package:salahly/src/ui/requests/service_request_problem_step.dart';
import 'package:salahly/src/ui/requests/service_request_review_step.dart';
import 'package:salahly/src/ui/marketplace/customer_quotes_page.dart';
import 'package:salahly/src/ui/marketplace/job_detail_page.dart';
import 'package:salahly/src/utils/failure.dart';
import 'package:salahly/src/utils/typedefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Translations extends AssetLoader {
  const _Translations();
  @override
  Future<Map<String, dynamic>> load(String path, Locale locale) async =>
      jsonDecode(File('$path/${locale.languageCode}.json').readAsStringSync())
          as Map<String, dynamic>;
}

late Uint8List _png;

class _Picker extends RequestPhotoPicker {
  @override
  FutureEither<RequestPhotoInput?> pick() async =>
      right(RequestPhotoInput.fromBytes(_png));
}

class _Location extends RequestLocationService {
  int calls = 0;
  @override
  FutureEither<RequestLocation> locate({bool Function()? isActive}) async {
    calls++;
    return right(const RequestLocation(city: 'Cairo', address: '12 Test Road'));
  }
}

class _Repository extends ServiceRequestRepository {
  _Repository(DemoAuthRepository auth, {super.demoStore})
    : super(authRepository: auth);
  int submissions = 0;
  int downloads = 0;
  int historyLoads = 0;
  @override
  FutureEither<ServiceRequest> submitRequest(
    ServiceRequestDraft draft, {
    required String userId,
  }) {
    submissions++;
    return super.submitRequest(draft, userId: userId);
  }

  @override
  FutureEither<Uint8List> loadPhoto({
    required String userId,
    required String requestId,
    required String photoId,
  }) {
    downloads++;
    return super.loadPhoto(
      userId: userId,
      requestId: requestId,
      photoId: photoId,
    );
  }

  @override
  FutureEither<ServiceRequestPage> loadRequests({
    required String userId,
    String? applianceId,
    ServiceRequest? before,
    int limit = 20,
  }) {
    historyLoads++;
    return super.loadRequests(
      userId: userId,
      applianceId: applianceId,
      before: before,
      limit: limit,
    );
  }
}

class _RetryRates extends MaintenanceRepository {
  _RetryRates(DemoAuthRepository auth) : super(null, auth: auth);

  final inputs = <EstimateInput>[];

  @override
  FutureEither<GroundedEstimate> previewEstimate(
    EstimateInput input, {
    required String userId,
  }) {
    inputs.add(input);
    return inputs.length == 1
        ? Future.value(
            left(const ServerFailure('maintenance.errors.unavailable')),
          )
        : super.previewEstimate(input, userId: userId);
  }
}

Future<DemoAuthRepository> _pumpApp(
  WidgetTester tester, {
  DemoAuthRepository? auth,
  _Repository? repository,
  MaintenanceRepository? rates,
  String initialLocation = AppRoutes.createServiceRequest,
  UserRole role = UserRole.customer,
  Size size = const Size(390, 844),
  Locale locale = const Locale('en'),
  Brightness brightness = Brightness.light,
  bool reducedMotion = false,
  double textScale = 1,
  RequestLocationService? locationService,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.platformBrightnessTestValue = brightness;
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      FakeAccessibilityFeatures(disableAnimations: reducedMotion);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetViewInsets);
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final authRepository = auth ?? DemoAuthRepository();
  await authRepository.login(
    email: role == UserRole.customer
        ? DemoAuthRepository.customerEmail
        : DemoAuthRepository.providerEmail,
    password: DemoAuthRepository.demoPassword,
  );
  await tester.pumpWidget(
    EasyLocalization(
      supportedLocales: const [Locale('en'), Locale('ar')],
      path: 'assets/translations',
      startLocale: locale,
      fallbackLocale: const Locale('en'),
      saveLocale: false,
      assetLoader: const _Translations(),
      child: StateWrapper(
        authRepository: authRepository,
        serviceRequestRepository: repository,
        maintenanceRepository: rates,
        requestPhotoPicker: _Picker(),
        requestLocationService: locationService,
        child: App(initialLocation: initialLocation),
      ),
    ),
  );
  await _settle(tester);
  return authRepository;
}

Future<void> _settle(WidgetTester tester) async {
  for (var frame = 0; frame < 12; frame++) {
    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  }
  await tester.pumpAndSettle();
}

Finder _key(String key) => find.byKey(ValueKey(key));
Finder _field(String key) =>
    find.descendant(of: _key(key), matching: find.byType(TextFormField));

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.pump();
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await _settle(tester);
}

Future<void> _historyVisible(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

Future<void> _enter(WidgetTester tester, String key, String value) async {
  await tester.ensureVisible(_field(key));
  await tester.enterText(_field(key), value);
  await tester.pump();
}

Future<void> _problem(WidgetTester tester, {bool photo = false}) async {
  await _tap(tester, _key('request-category-demo-plumbing'));
  await _enter(tester, 'request-title', 'Kitchen tap leaks');
  await _enter(
    tester,
    'request-description',
    'The kitchen tap keeps dripping after the handle is closed.',
  );
  if (photo) await _tap(tester, _key('request-add-photo'));
}

Future<void> _location(WidgetTester tester) async {
  await _enter(tester, 'request-city', 'Cairo');
  await _enter(tester, 'request-address', '10 Demo Street, apartment 2');
}

Future<void> _next(WidgetTester tester) => _tap(tester, _key('request-next'));

Future<void> _consent(WidgetTester tester) => _tap(
  tester,
  find.descendant(of: _key('request-consent'), matching: find.byType(Checkbox)),
);

void _settledEntrance(WidgetTester tester) {
  expect(find.byType(StaggeredEntrance), findsOneWidget);
  final fades = tester
      .widgetList<FadeTransition>(
        find.descendant(
          of: find.byType(StaggeredEntrance),
          matching: find.byType(FadeTransition),
        ),
      )
      .where((fade) => fade.alwaysIncludeSemantics);
  expect(fades, hasLength(1));
  expect(fades.single.opacity.value, 1);
}

void main() {
  testWidgets('booked requests are labelled and softened but remain tappable', (
    tester,
  ) async {
    final auth = DemoAuthRepository();
    final store = DemoMarketplaceStore.prototype();
    final repository = _Repository(auth, demoStore: store);
    final booked = store.requests.values.firstWhere(
      (request) => request.status == ServiceRequestStatus.assigned,
    );
    final job = store.jobs.values.singleWhere(
      (job) => job.requestId == booked.id,
    );
    await _pumpApp(
      tester,
      auth: auth,
      repository: repository,
      initialLocation: AppRoutes.serviceRequests,
    );
    final card = _key('request-card-${booked.id}');
    await _historyVisible(tester, card);
    expect(tester.widget<Card>(card).color?.a, closeTo(0.65, 0.001));
    final badge = tester.widget<Chip>(_key('request-status-${booked.id}'));
    expect((badge.label as Text).data, 'Booked');
    expect(badge.labelStyle?.color?.a, 1);
    expect(
      find.descendant(of: card, matching: find.text('Offers')),
      findsNothing,
    );
    expect(
      find.descendant(of: card, matching: find.text('View request')),
      findsOneWidget,
    );
    final hint = tester.widget<Text>(_key('request-booked-hint-${booked.id}'));
    expect(hint.data, 'Booking status is in My bookings');
    expect(hint.style?.color?.a, 1);
    expect(
      find.descendant(of: card, matching: find.byType(Opacity)),
      findsNothing,
    );
    await _tap(tester, find.text(booked.title));
    expect(find.byType(CustomerQuotesPage), findsOneWidget);
    await _historyVisible(tester, _key('marketplace-open-assigned-job'));
    await _tap(tester, _key('marketplace-open-assigned-job'));
    expect(
      tester.widget<JobDetailPage>(find.byType(JobDetailPage)).jobId,
      job.id,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('accepting a real demo quote updates the badge after refresh', (
    tester,
  ) async {
    final auth = DemoAuthRepository();
    final store = DemoMarketplaceStore.prototype();
    final repository = _Repository(auth, demoStore: store);
    final quote = store.quotes.values.firstWhere(
      (quote) =>
          quote.status == QuoteStatus.pending &&
          store.capacityFor(quote.providerId, DateTime.now()) == null &&
          !store.hasPhysicalJob(quote.providerId),
    );
    await _pumpApp(
      tester,
      auth: auth,
      repository: repository,
      initialLocation: AppRoutes.serviceRequests,
    );
    final card = _key('request-card-${quote.requestId}');
    await _historyVisible(tester, card);
    expect(tester.widget<Card>(card).color, isNull);
    expect(
      find.descendant(of: card, matching: find.text('Offers')),
      findsOneWidget,
    );
    final context = tester.element(find.byType(ServiceRequestHistoryPage));
    final result = await context.read<MarketplaceRepository>().acceptQuote(
      quote,
      userId: DemoMarketplaceStore.sampleCustomerId,
      consent: true,
    );
    result.fold((failure) => fail(failure.message), (job) {
      expect(job.requestId, quote.requestId);
      expect(job.status, JobStatus.selected);
    });
    await tester.element(card).read<ServiceRequestHistoryCubit>().refresh();
    await _settle(tester);
    final badge = tester.widget<Chip>(
      _key('request-status-${quote.requestId}'),
    );
    expect((badge.label as Text).data, 'Booked');
    expect(_key('request-booked-hint-${quote.requestId}'), findsOneWidget);
    expect(tester.widget<Card>(card).color?.a, closeTo(0.65, 0.001));
    expect(tester.takeException(), isNull);
  });

  for (final variant in [
    (const Size(320, 640), const Locale('en'), Brightness.light, 2.0),
    (const Size(320, 640), const Locale('ar'), Brightness.dark, 2.0),
    (const Size(1200, 900), const Locale('en'), Brightness.light, 1.0),
    (const Size(1200, 900), const Locale('ar'), Brightness.dark, 1.6),
  ]) {
    testWidgets('request state badges and booking hints fit $variant', (
      tester,
    ) async {
      final auth = DemoAuthRepository();
      final store = DemoMarketplaceStore.prototype();
      final repository = _Repository(auth, demoStore: store);
      await _pumpApp(
        tester,
        auth: auth,
        repository: repository,
        initialLocation: AppRoutes.serviceRequests,
        size: variant.$1,
        locale: variant.$2,
        brightness: variant.$3,
        textScale: variant.$4,
      );
      for (final request in store.requests.values) {
        tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position
            .jumpTo(0);
        await tester.pumpAndSettle();
        final card = _key('request-card-${request.id}');
        await _historyVisible(tester, card);
        final badge = tester.widget<Chip>(_key('request-status-${request.id}'));
        final title = tester.widget<Text>(
          find.descendant(of: card, matching: find.text(request.title)),
        );
        expect(title.style?.fontWeight, FontWeight.w600);
        expect(title.style?.letterSpacing, 0);
        expect(title.textDirection, TextDirection.ltr);
        expect(
          title.textAlign,
          variant.$2.languageCode == 'ar' ? TextAlign.end : TextAlign.start,
        );
        expect(badge.labelStyle?.fontSize, greaterThanOrEqualTo(13));
        expect(badge.labelStyle?.letterSpacing, 0);
        expect(
          badge.backgroundColor,
          Theme.of(tester.element(card)).colorScheme.surfaceContainerLow,
        );
        if (request.status == ServiceRequestStatus.assigned) {
          expect(
            (badge.label as Text).data,
            variant.$2.languageCode == 'ar' ? 'تم الحجز' : 'Booked',
          );
          expect(_key('request-booked-hint-${request.id}'), findsOneWidget);
        } else {
          expect(_key('request-booked-hint-${request.id}'), findsNothing);
        }
        expect(
          tester.widget<Card>(card).color?.a,
          request.status == ServiceRequestStatus.open
              ? isNull
              : closeTo(0.65, 0.001),
        );
        expect(tester.takeException(), isNull);
      }
    });
  }

  testWidgets(
    'Arabic repair titles keep their direction without reversing Latin model names',
    (tester) async {
      final auth = DemoAuthRepository();
      final store = DemoMarketplaceStore.prototype();
      final request = store.requests.values.first;
      const title = 'غسالة Samsung لا تصرّف الماء';
      store.requests[request.id] = ServiceRequest.fromJson({
        ...request.toJson(),
        'title': title,
      });
      await _pumpApp(
        tester,
        auth: auth,
        repository: _Repository(auth, demoStore: store),
        initialLocation: AppRoutes.serviceRequests,
        size: const Size(320, 640),
        locale: const Locale('ar'),
        textScale: 2,
      );
      final card = _key('request-card-${request.id}');
      await _historyVisible(tester, card);
      final text = tester.widget<Text>(find.text(title));
      expect(text.textDirection, TextDirection.rtl);
      expect(text.textAlign, TextAlign.start);
      expect(text.style?.letterSpacing, 0);
      expect(text.style?.height, greaterThanOrEqualTo(1.4));
      expect(tester.takeException(), isNull);
    },
  );

  for (final locale in [const Locale('en'), const Locale('ar')]) {
    testWidgets(
      'automatic estimate across the form in narrow large-text ${locale.languageCode}',
      (tester) async {
        await _pumpApp(
          tester,
          locale: locale,
          size: const Size(320, 844),
          brightness: Brightness.dark,
          textScale: 2,
        );
        final panel = _key('request-estimate-panel');
        final average = _key('estimate-average');
        final isArabic = locale.languageCode == 'ar';
        final symptoms = isArabic
            ? 'الغسالة لا تصرف الماء بعد الغسيل.'
            : "My washing machine won't drain the water.";
        await _tap(tester, _key('request-category-demo-plumbing'));
        await _enter(
          tester,
          'request-title',
          isArabic ? 'مشكلة في الغسالة' : 'Laundry problem',
        );
        await _enter(tester, 'request-description', 'Washer');
        expect(panel, findsNothing);
        await _enter(tester, 'request-description', symptoms);
        expect(panel, findsOneWidget);
        expect(find.text('estimates.need_city'.tr()), findsOneWidget);
        expect(find.text('estimates.text_match'.tr()), findsOneWidget);
        expect(find.text('estimates.category_mismatch'.tr()), findsOneWidget);
        expect(average, findsNothing);
        expect(_key('estimate-preview'), findsNothing);
        expect(
          find.descendant(of: panel, matching: find.byType(CheckboxListTile)),
          findsNothing,
        );
        await _next(tester);
        expect(panel, findsNothing);
        await _location(tester);
        await _settle(tester);
        expect(panel, findsOneWidget);
        expect(average, findsOneWidget);
        final decimal = NumberFormat('#,##0.00', locale.toString());
        expect(
          Directionality.of(tester.element(panel)),
          isArabic ? TextDirection.rtl : TextDirection.ltr,
        );
        expect(
          tester.widget<Text>(average).data,
          contains(isArabic ? 'جنيه مصري' : 'EGP'),
        );
        expect(
          tester.widget<Text>(average).data,
          'estimates.average'.tr(namedArgs: {'amount': decimal.format(362.5)}),
        );
        expect(
          find.text(
            'estimates.range'.tr(
              namedArgs: {
                'min': decimal.format(250),
                'max': decimal.format(475),
              },
            ),
          ),
          findsOneWidget,
        );
        final material = MaterialLocalizations.of(tester.element(panel));
        expect(
          find.text(
            'estimates.providers'.tr(
              namedArgs: {'count': material.formatDecimal(2)},
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.text(
            'estimates.scope_city'.tr(
              namedArgs: {
                'scope': RepairScope.washingMachineDrainService.labelKey.tr(),
                'city': 'Cairo',
              },
            ),
          ),
          findsOneWidget,
        );
        expect(find.text('estimates.method'.tr()), findsOneWidget);
        expect(find.text('estimates.limit'.tr()), findsOneWidget);
        expect(find.text('estimates.sample'.tr()), findsOneWidget);
        expect(_key('estimate-retry'), findsNothing);
        expect(tester.takeException(), isNull);
        await _next(tester);
        expect(panel, findsOneWidget);
        expect(average, findsOneWidget);
        final cubit = tester
            .element(find.byType(ServiceRequestReviewStep))
            .read<ServiceRequestFormCubit>();
        expect(cubit.state.draft.applianceId, isNull);
        expect(cubit.state.draft.categoryId, 'demo-plumbing');
        expect(cubit.state.draft.description, symptoms);
        expect(cubit.state.estimate?.sources, hasLength(2));
        final source = cubit.state.estimate!.sources.first;
        expect(find.textContaining(source.version.id), findsNothing);
        await _tap(tester, _key('estimate-terms'));
        expect(find.textContaining(source.version.id), findsOneWidget);
        expect(find.text(source.providerName), findsOneWidget);
        expect(
          find.text(
            'estimates.fee'.tr(namedArgs: {'amount': decimal.format(200)}),
          ),
          findsOneWidget,
        );
        expect(find.text('estimates.privacy'.tr()), findsOneWidget);
        expect(find.textContaining(source.version.exclusions), findsWidgets);
        final footer = find
            .ancestor(of: _key('request-next'), matching: find.byType(Row))
            .first;
        await _tap(
          tester,
          find.descendant(
            of: footer,
            matching: find.byTooltip('requests.back'.tr()),
          ),
        );
        await _enter(tester, 'request-city', 'Giza');
        expect(average, findsNothing);
        await _settle(tester);
        expect(
          cubit.state.estimateScope,
          RepairScope.washingMachineDrainService,
        );
        expect(find.text('estimates.unavailable'.tr()), findsOneWidget);
        expect(_key('estimate-retry'), findsNothing);
        await _next(tester);
        expect(cubit.state.draft.consent, isFalse);
        await _consent(tester);
        await _next(tester);
        expect(find.byType(CustomerQuotesPage), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets('unsupported work has no price menu and still posts', (
    tester,
  ) async {
    final auth = DemoAuthRepository();
    final repository = _Repository(auth);
    await _pumpApp(tester, auth: auth, repository: repository);
    await _tap(tester, _key('request-category-demo-air-conditioning'));
    await _enter(tester, 'request-title', 'Intermittent noise');
    await _enter(
      tester,
      'request-description',
      'There is an intermittent noise in the living room.',
    );
    expect(find.text('estimates.no_match'.tr()), findsOneWidget);
    expect(_key('estimate-average'), findsNothing);
    expect(_key('estimate-terms'), findsNothing);
    expect(_key('estimate-retry'), findsNothing);
    expect(
      find.descendant(
        of: _key('request-estimate-panel'),
        matching: find.byType(ButtonStyleButton),
      ),
      findsNothing,
    );
    await _next(tester);
    await _location(tester);
    await _next(tester);
    final cubit = tester
        .element(find.byType(ServiceRequestReviewStep))
        .read<ServiceRequestFormCubit>();
    expect(cubit.state.estimateScope, isNull);
    await _consent(tester);
    await _next(tester);
    expect(repository.submissions, 1);
    final request = repository.demoStore.requests.values.single;
    expect(
      repository.demoStore.listings[request.id]?.summary,
      request.description,
    );
    expect(find.byType(CustomerQuotesPage), findsOneWidget);
  });
  testWidgets('price lookup retries only on an explicit tap after an error', (
    tester,
  ) async {
    final auth = DemoAuthRepository();
    final rates = _RetryRates(auth);
    await _pumpApp(tester, auth: auth, rates: rates);
    await _tap(tester, _key('request-category-demo-appliance-repair'));
    await _enter(tester, 'request-title', 'Laundry problem');
    await _enter(
      tester,
      'request-description',
      "My washing machine won't drain the water.",
    );
    await _next(tester);
    await _location(tester);
    await _settle(tester);
    expect(rates.inputs, hasLength(1));
    expect(_key('estimate-average'), findsNothing);
    expect(_key('estimate-retry'), findsOneWidget);
    await _next(tester);
    expect(find.byType(ServiceRequestReviewStep), findsOneWidget);
    expect(rates.inputs, hasLength(1));
    await _tap(tester, _key('estimate-retry'));
    expect(rates.inputs, [rates.inputs.first, rates.inputs.first]);
    expect(_key('estimate-average'), findsOneWidget);
    expect(_key('estimate-retry'), findsNothing);
  });
  testWidgets('explicit location autofill displays and remains editable', (
    tester,
  ) async {
    final location = _Location();
    await _pumpApp(tester, locationService: location);
    await _problem(tester);
    await _next(tester);
    expect(location.calls, 0);
    final cubit = tester
        .element(find.byType(ServiceRequestLocationStep))
        .read<ServiceRequestFormCubit>();
    cubit.setConsent(true);
    await _tap(tester, _key('request-use-location'));
    expect(location.calls, 1);
    expect(find.text('Cairo'), findsOneWidget);
    expect(find.text('12 Test Road'), findsOneWidget);
    expect(cubit.state.draft.consent, isFalse);
    await _enter(tester, 'request-address', '12 Test Road, apartment 4');
    expect(cubit.state.draft.address, '12 Test Road, apartment 4');
  });
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawColor(const Color(0xff808080), BlendMode.src);
    final picture = recorder.endRecording();
    final image = await picture.toImage(8, 8);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    _png = data!.buffer.asUint8List();
    image.dispose();
    picture.dispose();
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'customer creates a request, previews privately, cancels and returns to refreshed history',
    (tester) async {
      final auth = DemoAuthRepository();
      final repository = _Repository(auth);
      await _pumpApp(
        tester,
        auth: auth,
        repository: repository,
        initialLocation: AppRoutes.serviceRequests,
      );
      expect(find.text('A fresh start for your home'), findsOneWidget);
      await _tap(tester, find.widgetWithText(AppButton, 'Request a service'));
      await _problem(tester, photo: true);
      expect(repository.submissions, 0);
      await _next(tester);
      expect(find.byType(ServiceRequestProblemStep), findsNothing);
      await _location(tester);
      await _next(tester);
      expect(find.byType(ServiceRequestReviewStep), findsOneWidget);
      await _next(tester);
      expect(repository.submissions, 0);
      expect(find.text('requests.errors.consent'.tr()), findsOneWidget);
      await _consent(tester);
      await _next(tester);
      expect(repository.submissions, 1);
      expect(find.byType(CustomerQuotesPage), findsOneWidget);
      expect(
        find.byKey(const ValueKey('marketplace-public-summary')),
        findsNothing,
      );
      expect(find.text('requests.submitted_notice'.tr()), findsOneWidget);
      final request = repository.demoStore.requests.values.single;
      expect(
        repository.demoStore.listings[request.id]?.summary,
        request.description,
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await _settle(tester);
      expect(find.byType(ServiceRequestHistoryPage), findsOneWidget);
      await _tap(tester, find.text('Kitchen tap leaks'));
      expect(find.byType(CustomerQuotesPage), findsOneWidget);
      expect(
        tester
            .widget<CustomerQuotesPage>(find.byType(CustomerQuotesPage))
            .requestId,
        request.id,
      );
      expect(find.byType(ServiceRequestDetailPage), findsNothing);
      await _tap(tester, _key('marketplace-open-request'));
      expect(find.byType(ServiceRequestDetailPage), findsOneWidget);
      expect(repository.downloads, 0);
      await _tap(
        tester,
        find.widgetWithText(AppButton, 'View private photo 1'),
      );
      expect(repository.downloads, 1);
      expect(find.byType(RequestPhotoImage), findsOneWidget);
      final rendered = tester.widget<Image>(
        find.descendant(
          of: find.byType(RequestPhotoImage),
          matching: find.byType(Image),
        ),
      );
      final provider = rendered.image as ResizeImage;
      expect(provider.width, 1200);
      expect(provider.height, 1200);
      expect(provider.policy, ResizeImagePolicy.fit);
      final cacheKey = await provider.obtainKey(ImageConfiguration.empty);
      await _tap(tester, find.widgetWithText(AppButton, 'Close'));
      expect(
        PaintingBinding.instance.imageCache.containsKey(cacheKey),
        isFalse,
      );
      await _tap(tester, _key('cancel-service-request'));
      await _tap(
        tester,
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(TextButton, 'Cancel request'),
        ),
      );
      expect(find.text('Cancelled'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('cancel-service-request')),
        findsNothing,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(CustomerQuotesPage), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(ServiceRequestHistoryPage), findsOneWidget);
      expect(find.text('Kitchen tap leaks'), findsOneWidget);
      expect(find.text('Cancelled'), findsOneWidget);
      expect(repository.historyLoads, greaterThanOrEqualTo(2));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'category chips, photo widgets and entrance remain stable while typing',
    (tester) async {
      await _pumpApp(tester);
      await _tap(tester, _key('request-add-photo'));
      final chip = tester.widget<ChoiceChip>(
        _key('request-category-demo-plumbing'),
      );
      final photo = tester.widget<RequestPhotoImage>(
        find.byType(RequestPhotoImage),
      );
      final cubit = tester
          .element(find.byType(ServiceRequestProblemStep))
          .read<ServiceRequestFormCubit>();
      final id = cubit.state.draft.id;
      await _enter(tester, 'request-title', 'A retained private draft');
      expect(
        tester.widget<ChoiceChip>(_key('request-category-demo-plumbing')),
        same(chip),
      );
      expect(
        tester.widget<RequestPhotoImage>(find.byType(RequestPhotoImage)),
        same(photo),
      );
      expect(cubit.state.draft.id, id);
      _settledEntrance(tester);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'discard confirmation protects an unsent draft without uploading',
    (tester) async {
      final auth = DemoAuthRepository();
      final repository = _Repository(auth);
      await _pumpApp(tester, auth: auth, repository: repository);
      await _problem(tester, photo: true);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Discard this draft?'), findsOneWidget);
      await _tap(tester, find.text('Stay here'));
      expect(find.byType(ServiceRequestFormPage), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Discard draft'));
      expect(find.byType(ServiceRequestFormPage), findsNothing);
      expect(find.byType(NavigationDestination), findsNWidgets(3));
      expect(repository.submissions, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'switching accounts revokes an open private photo and the draft',
    (tester) async {
      final auth = await _pumpApp(tester);
      await _tap(tester, _key('request-add-photo'));
      await _tap(tester, find.byType(RequestPhotoImage));
      expect(find.byType(RequestPhotoImage), findsNWidgets(2));
      await auth.login(
        email: DemoAuthRepository.providerEmail,
        password: DemoAuthRepository.demoPassword,
      );
      await tester.pumpAndSettle();
      expect(find.byType(RequestPhotoImage), findsNothing);
      expect(find.byType(ServiceRequestFormPage), findsNothing);
      expect(find.text('Manage provider setup'), findsOneWidget);
      expect(PaintingBinding.instance.imageCache.currentSize, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a service category sheet opens a preselected request form', (
    tester,
  ) async {
    await _pumpApp(tester, initialLocation: AppRoutes.home);
    await _tap(tester, find.text('Plumbing'));
    await _tap(
      tester,
      find.widgetWithText(AppButton, 'Request a service').last,
    );
    expect(find.byType(ServiceRequestFormPage), findsOneWidget);
    expect(
      tester
          .widget<ChoiceChip>(_key('request-category-demo-plumbing'))
          .selected,
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  for (final location in [
    AppRoutes.serviceRequests,
    AppRoutes.createServiceRequest,
    '/requests/123e4567-e89b-42d3-a456-426614174000',
  ]) {
    testWidgets('provider cannot open customer route $location', (
      tester,
    ) async {
      await _pumpApp(
        tester,
        role: UserRole.provider,
        initialLocation: location,
      );
      expect(find.byType(ServiceRequestFormPage), findsNothing);
      expect(find.byType(ServiceRequestHistoryPage), findsNothing);
      expect(find.byType(ServiceRequestDetailPage), findsNothing);
      expect(find.byType(NavigationDestination), findsNWidgets(3));
      expect(tester.takeException(), isNull);
    });
  }

  for (final variant in [
    (const Size(320, 640), const Locale('en'), Brightness.light, 2.0, false),
    (const Size(320, 640), const Locale('ar'), Brightness.dark, 1.6, true),
    (const Size(1200, 900), const Locale('en'), Brightness.light, 1.0, false),
  ]) {
    testWidgets(
      'request form fits $variant with keyboard and one active step',
      (tester) async {
        await _pumpApp(
          tester,
          size: variant.$1,
          locale: variant.$2,
          brightness: variant.$3,
          textScale: variant.$4,
          reducedMotion: variant.$5,
        );
        expect(tester.takeException(), isNull);
        _settledEntrance(tester);
        tester.view.viewInsets = const FakeViewPadding(bottom: 260);
        await tester.pumpAndSettle();
        await _problem(tester);
        await _next(tester);
        expect(find.byType(ServiceRequestLocationStep), findsOneWidget);
        expect(find.byType(ServiceRequestProblemStep), findsNothing);
        await _location(tester);
        await _next(tester);
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
        expect(find.byType(ServiceRequestReviewStep), findsOneWidget);
        expect(find.byType(ServiceRequestLocationStep), findsNothing);
        _settledEntrance(tester);
        await _consent(tester);
        await _next(tester);
        expect(find.byType(CustomerQuotesPage), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
