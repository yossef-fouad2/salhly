import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:salahly/src/app.dart';
import 'package:salahly/src/core/i18n/locale_keys.g.dart';
import 'package:salahly/src/data/models/ai_diagnosis.dart';
import 'package:salahly/src/data/models/maintenance.dart';
import 'package:salahly/src/data/models/service_request.dart';
import 'package:salahly/src/data/repositories/ai_diagnosis_repository.dart';
import 'package:salahly/src/data/repositories/catalog_repository.dart';
import 'package:salahly/src/data/repositories/demo_auth_repository.dart';
import 'package:salahly/src/data/repositories/service_request_repository.dart';
import 'package:salahly/src/routing/app_routes.dart';
import 'package:salahly/src/services/request_photo_picker.dart';
import 'package:salahly/src/shared/wrappers/state_wrapper.dart';
import 'package:salahly/src/shared/widgets/app_button.dart';
import 'package:salahly/src/theme/theme.dart';
import 'package:salahly/src/ui/auth/bloc/session_bloc.dart';
import 'package:salahly/src/ui/requests/service_request_form_cubit.dart';
import 'package:salahly/src/ui/requests/service_request_problem_step.dart';
import 'package:salahly/src/utils/failure.dart';
import 'package:salahly/src/utils/typedefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Translations extends AssetLoader {
  const _Translations({this.olderAiCopy = false});

  final bool olderAiCopy;

  @override
  Future<Map<String, dynamic>> load(String path, Locale locale) async {
    final data = jsonDecode(
      File('$path/${locale.languageCode}.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    if (olderAiCopy) {
      final ai = data['ai'] as Map<String, dynamic>;
      (ai['errors'] as Map<String, dynamic>).remove('provider_busy');
      ai.remove('retry');
      ai.remove('continue_manually');
    }
    return data;
  }
}

AiDiagnosis _suggestion() => AiDiagnosis(
  categorySlug: 'plumbing',
  title: 'Investigate water beneath the sink',
  description: 'Please check the sink drain and supply connections.',
  confidence: AiConfidence.low,
  followUpQuestions: const ['Does it leak when the water is running?'],
  infoNeeded: const ['Photo of the drain connection'],
  uncertaintyNotes: 'The source of the leak is unclear.',
  safetyNotice: 'Keep electrical devices away from standing water.',
);

AiDiagnosis _suggestionFor(Locale locale) => locale.languageCode == 'ar'
    ? AiDiagnosis(
        categorySlug: 'plumbing',
        title: 'فحص تسرب المياه أسفل الحوض',
        description: 'يرجى فحص مصرف الحوض ووصلات المياه.',
        confidence: AiConfidence.low,
        followUpQuestions: const ['هل يحدث التسرب عند تشغيل المياه؟'],
        infoNeeded: const ['صورة لوصلة المصرف'],
        uncertaintyNotes: 'لا يزال مصدر التسرب غير واضح.',
        safetyNotice: 'أبعد الأجهزة الكهربائية عن المياه الراكدة.',
      )
    : _suggestion();

late Uint8List _png;

class _Picker extends RequestPhotoPicker {
  @override
  FutureEither<RequestPhotoInput?> pick() async =>
      right(RequestPhotoInput.fromBytes(_png));
}

class _AiRepository extends AiDiagnosisRepository {
  _AiRepository(DemoAuthRepository auth, {this.demo = false})
    : super(authRepository: auth);

  final bool demo;
  var pending = Completer<Either<Failure, AiDiagnosis>>();
  final calls =
      <({String photoId, String description, String locale, bool consent})>[];

  @override
  bool get isDemo => demo;

  @override
  FutureEither<AiDiagnosis> analyze({
    required String userId,
    required RequestPhotoInput photo,
    required String description,
    required String locale,
    required bool consent,
    bool Function()? isActive,
  }) {
    if (calls.isNotEmpty) pending = Completer();
    calls.add((
      photoId: photo.id,
      description: description,
      locale: locale,
      consent: consent,
    ));
    return pending.future;
  }
}

class _Requests extends ServiceRequestRepository {
  _Requests(DemoAuthRepository auth) : super(authRepository: auth);

  var submissions = 0;

  @override
  FutureEither<ServiceRequest> submitRequest(
    ServiceRequestDraft draft, {
    required String userId,
  }) {
    submissions++;
    return super.submitRequest(draft, userId: userId);
  }
}

Future<DemoAuthRepository> _pumpApp(
  WidgetTester tester, {
  required DemoAuthRepository auth,
  required _AiRepository ai,
  _Requests? requests,
  String? profileCity,
  Size size = const Size(390, 844),
  Locale locale = const Locale('en'),
  Brightness brightness = Brightness.light,
  bool reducedMotion = false,
  double textScale = 1,
  AssetLoader assetLoader = const _Translations(),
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
  final login = await auth.login(
    email: DemoAuthRepository.customerEmail,
    password: DemoAuthRepository.demoPassword,
  );
  expect(login.isRight(), isTrue);
  if (profileCity != null) {
    await auth.updateProfile(name: 'Demo Customer', city: profileCity);
  }
  await tester.pumpWidget(
    EasyLocalization(
      supportedLocales: const [Locale('en'), Locale('ar')],
      path: 'assets/translations',
      startLocale: locale,
      fallbackLocale: const Locale('en'),
      saveLocale: false,
      assetLoader: assetLoader,
      child: StateWrapper(
        authRepository: auth,
        aiDiagnosisRepository: ai,
        serviceRequestRepository: requests,
        requestPhotoPicker: _Picker(),
        child: const App(initialLocation: AppRoutes.createServiceRequest),
      ),
    ),
  );
  await _settle(tester);
  return auth;
}

Future<void> _settle(WidgetTester tester) async {
  for (var frame = 0; frame < 12; frame++) {
    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  }
  await tester.pumpAndSettle(
    const Duration(milliseconds: 50),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 5),
  );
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

Future<void> _enter(WidgetTester tester, String key, String value) async {
  await tester.ensureVisible(_field(key));
  await tester.enterText(_field(key), value);
  await tester.pump();
}

Future<void> _prepareForm(WidgetTester tester) async {
  await _tap(tester, _key('request-category-demo-plumbing'));
  await _enter(tester, 'request-title', 'Water under the kitchen sink');
  await _enter(
    tester,
    'request-description',
    'Water collects beneath the kitchen sink when the tap is running.',
  );
}

Future<void> _openAndPrepareAi(WidgetTester tester) async {
  await _tap(tester, _key('ai-open'));
  await _tap(tester, _key('request-add-photo'));
  await tester.ensureVisible(_key('ai-consent'));
}

void main() {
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
    'only one explicit consent sends the selected photo and ready description',
    (tester) async {
      final auth = DemoAuthRepository();
      final ai = _AiRepository(auth);
      final requests = _Requests(auth);
      await _pumpApp(tester, auth: auth, ai: ai, requests: requests);

      expect(_key('ai-open'), findsOneWidget);
      expect(_key('ai-consent'), findsNothing);
      await _tap(tester, _key('ai-open'));
      expect(find.text('ai.privacy'.tr()), findsOneWidget);
      expect(tester.widget<AppButton>(_key('ai-consent')).onPressed, isNull);
      expect(ai.calls, isEmpty);

      await _tap(tester, _key('request-add-photo'));
      await _tap(tester, _key('request-add-photo'));
      final cubit = tester
          .element(find.byType(ServiceRequestProblemStep))
          .read<ServiceRequestFormCubit>();
      final selected = cubit.state.draft.photos.last;
      await _tap(tester, _key('ai-photo-${selected.id}'));
      expect(tester.widget<AppButton>(_key('ai-consent')).onPressed, isNull);
      await _prepareForm(tester);
      expect(tester.widget<AppButton>(_key('ai-consent')).onPressed, isNotNull);
      expect(cubit.state.aiConsent, isFalse);
      expect(ai.calls, isEmpty);
      await _tap(tester, _key('ai-hide'));
      await _tap(tester, _key('ai-open'));
      expect(ai.calls, isEmpty);
      expect(_key('ai-analyze'), findsNothing);
      await _tap(tester, _key('ai-consent'));
      expect(ai.calls, [
        (
          photoId: selected.id,
          description: cubit.state.draft.description,
          locale: 'en',
          consent: true,
        ),
      ]);
      expect(_key('ai-consent'), findsNothing);
      expect(cubit.state.draft.consent, isFalse);
      expect(requests.submissions, 0);
      final draft = cubit.state.draft;
      await _tap(tester, _key('ai-dismiss'));
      expect(_key('ai-status'), findsNothing);
      expect(_key('ai-open'), findsOneWidget);
      ai.pending.complete(right(_suggestion()));
      await _settle(tester);
      expect(_key('ai-apply'), findsNothing);
      expect(cubit.state.draft, draft);
      expect(cubit.state.aiConsent, isFalse);
      expect(cubit.state.aiSuggestion, isNull);
      expect(cubit.state.aiMessage, isNull);
      expect(ai.calls, hasLength(1));
      expect(requests.submissions, 0);
    },
  );

  for (final language in ['en', 'ar']) {
    testWidgets(
      '$language timeout replaces waiting; explicit retry sends once',
      (tester) async {
        final auth = DemoAuthRepository();
        final ai = _AiRepository(auth);
        final requests = _Requests(auth);
        final locale = Locale(language);
        await _pumpApp(
          tester,
          auth: auth,
          ai: ai,
          requests: requests,
          locale: locale,
          size: const Size(320, 720),
          textScale: 2,
          reducedMotion: true,
          brightness: Brightness.dark,
        );
        await _prepareForm(tester);
        await _openAndPrepareAi(tester);
        await _tap(tester, _key('request-add-photo'));
        final cubit = tester
            .element(_key('request-ai-panel'))
            .read<ServiceRequestFormCubit>();
        final draft = cubit.state.draft;
        final chosenPhoto = _key('ai-photo-${draft.photos.last.id}');
        await _tap(tester, chosenPhoto);
        await _tap(tester, _key('ai-consent'));

        final status = _key('ai-status');
        final viewport = tester.getRect(
          find.byKey(const PageStorageKey('request-step-0')),
        );
        final waitingTop = tester.getTopLeft(status).dy;
        expect(
          viewport.contains(tester.getRect(_key('ai-progress')).topCenter),
          isTrue,
        );
        final liveRegionId = tester.semantics.find(status).id;
        final direction = language == 'ar'
            ? TextDirection.rtl
            : TextDirection.ltr;
        expect(
          tester.semantics.find(status),
          isSemantics(
            label: 'ai.progress'.tr(),
            isLiveRegion: true,
            textDirection: direction,
          ),
        );
        expect(tester.binding.hasScheduledFrame, isFalse);
        expect(
          tester.widget<AppButton>(_key('request-next')).onPressed,
          isNotNull,
        );

        const timeout = 'ai.errors.timeout';
        ai.pending.complete(left(const ServerFailure(timeout)));
        await _settle(tester);
        await tester.pump(const Duration(minutes: 1));

        final retry = _key('ai-retry');
        expect(
          viewport.contains(tester.getRect(_key('ai-message')).topCenter),
          isTrue,
        );
        expect(tester.getTopLeft(status).dy, closeTo(waitingTop, 1));
        expect(tester.semantics.find(status).id, liveRegionId);
        expect(
          tester.semantics.find(status),
          isSemantics(
            label: timeout.tr(),
            isLiveRegion: true,
            textDirection: direction,
          ),
        );
        for (final control in [chosenPhoto, retry, _key('ai-dismiss')]) {
          expect(
            tester.getRect(control).top,
            greaterThanOrEqualTo(tester.getRect(status).bottom),
          );
        }
        expect(
          tester.widget<AppButton>(retry).label,
          language == 'ar'
              ? 'إعادة إرسال الصورة المختارة والوصف إلى Gemini'
              : 'Resend the selected photo and description to Gemini',
        );
        expect(find.text('ai.continue_manually'.tr()), findsOneWidget);
        expect(tester.getSize(retry).height, greaterThanOrEqualTo(48));
        expect(tester.widget<ChoiceChip>(chosenPhoto).selected, isTrue);
        expect(_key('ai-progress'), findsNothing);
        expect(_key('ai-consent'), findsNothing);
        expect(find.text('ai.privacy'.tr()), findsNothing);
        expect(cubit.state.aiConsent, isFalse);
        expect(cubit.state.draft, draft);
        final firstSend = (
          photoId: draft.photos.last.id,
          description: draft.description,
          locale: language,
          consent: true,
        );
        expect(ai.calls, [firstSend]);

        await tester.ensureVisible(retry);
        await tester.tap(retry);
        await tester.tap(retry);
        await _settle(tester);
        expect(ai.calls, [firstSend, firstSend]);
        expect(_key('ai-progress'), findsOneWidget);
        expect(_key('ai-message'), findsNothing);
        expect(retry, findsNothing);

        final suggestion = _suggestionFor(locale);
        ai.pending.complete(right(suggestion));
        await _settle(tester);
        expect(find.text(suggestion.title), findsOneWidget);
        expect(_key('ai-apply'), findsOneWidget);
        expect(cubit.state.aiAppliedRevision, 0);
        expect(cubit.state.draft, draft);
        expect(ai.calls, hasLength(2));
        expect(requests.submissions, 0);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('manual edits after a timeout and Next do not wait for Gemini', (
    tester,
  ) async {
    final auth = DemoAuthRepository();
    final ai = _AiRepository(auth);
    final requests = _Requests(auth);
    await _pumpApp(tester, auth: auth, ai: ai, requests: requests);
    await _prepareForm(tester);
    await _openAndPrepareAi(tester);
    await _tap(tester, _key('ai-consent'));
    ai.pending.complete(left(const ServerFailure('ai.errors.timeout')));
    await _settle(tester);
    expect(_key('ai-retry'), findsOneWidget);

    final cubit = tester
        .element(_key('request-ai-panel'))
        .read<ServiceRequestFormCubit>();
    const edited = 'The sink also leaks after the tap is turned off.';
    await _enter(tester, 'request-description', edited);
    final draft = cubit.state.draft;
    expect(draft.description, edited);
    expect(_key('ai-message'), findsNothing);
    expect(find.text('ai.privacy'.tr()), findsOneWidget);
    expect(ai.calls, hasLength(1));

    await _tap(tester, _key('ai-consent'));
    expect(ai.calls.last.description, edited);
    expect(cubit.state.aiLoading, isTrue);
    await _tap(tester, _key('request-next'));
    expect(cubit.state.step, 1);
    ai.pending.complete(right(_suggestion()));
    await _settle(tester);
    expect(cubit.state.aiSuggestion, isNull);
    expect(cubit.state.draft, draft);
    expect(ai.calls, hasLength(2));
    expect(requests.submissions, 0);
  });

  testWidgets(
    'pending analysis is static; apply updates actual form controllers',
    (tester) async {
      final auth = DemoAuthRepository();
      final ai = _AiRepository(auth);
      final requests = _Requests(auth);
      await _pumpApp(tester, auth: auth, ai: ai, requests: requests);
      await _prepareForm(tester);
      await _openAndPrepareAi(tester);
      await _tap(tester, _key('ai-consent'));
      await tester.pump(const Duration(milliseconds: 500));

      final cubit = tester
          .element(find.byType(ServiceRequestProblemStep))
          .read<ServiceRequestFormCubit>();
      expect(ai.calls, hasLength(1));
      expect(cubit.state.aiLoading, isTrue);
      expect(cubit.state.aiSuggestion, isNull);
      expect(
        find.descendant(
          of: _key('request-ai-panel'),
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
      );
      expect(tester.binding.hasScheduledFrame, isFalse);

      final suggestion = _suggestion();
      ai.pending.complete(right(suggestion));
      await _settle(tester);
      expect(cubit.state.draft.title, 'Water under the kitchen sink');
      expect(requests.submissions, 0);

      await _tap(tester, _key('ai-apply'));
      expect(_field('request-title'), findsOneWidget);
      expect(
        tester.widget<TextFormField>(_field('request-title')).controller!.text,
        suggestion.title,
      );
      expect(
        tester
            .widget<TextFormField>(_field('request-description'))
            .controller!
            .text,
        suggestion.description,
      );
      expect(cubit.state.draft.consent, isFalse);
      expect(cubit.state.aiConsent, isFalse);
      expect(requests.submissions, 0);
      expect(_key('estimate-preview'), findsNothing);

      await _enter(tester, 'request-title', 'A retained manual edit');
      expect(cubit.state.draft.title, 'A retained manual edit');
      expect(requests.submissions, 0);
    },
  );

  testWidgets(
    'consented photo work shows published prices without Apply or a price tap',
    (tester) async {
      final auth = DemoAuthRepository();
      final ai = _AiRepository(auth);
      final requests = _Requests(auth);
      await _pumpApp(
        tester,
        auth: auth,
        ai: ai,
        requests: requests,
        profileCity: 'Cairo',
      );
      await _tap(tester, _key('request-category-demo-plumbing'));
      await _enter(tester, 'request-title', 'Water in the laundry room');
      const symptoms = 'Water collects by the appliance after a cycle.';
      await _enter(tester, 'request-description', symptoms);
      await _openAndPrepareAi(tester);
      expect(find.text('estimates.no_match'.tr()), findsOneWidget);
      expect(ai.calls, isEmpty);

      await _tap(tester, _key('ai-consent'));
      ai.pending.complete(
        right(
          AiDiagnosis(
            categorySlug: 'appliance_repair',
            title: 'Check the washing machine drain',
            description: 'There is water left inside the washing machine drum.',
            confidence: AiConfidence.medium,
            repairScope: RepairScope.washingMachineDrainService,
            followUpQuestions: const [],
            infoNeeded: const [],
            uncertaintyNotes: 'A professional would need to confirm the cause.',
            safetyNotice: null,
          ),
        ),
      );
      await _settle(tester);
      expect(ai.calls, hasLength(1));
      expect(_key('ai-apply'), findsOneWidget);
      expect(_key('request-estimate-panel'), findsOneWidget);
      expect(
        tester.widget<Text>(_key('estimate-average')).data,
        'EGP 362.50 on average',
      );
      expect(find.text('estimates.photo_match'.tr()), findsOneWidget);
      expect(find.text('estimates.text_match'.tr()), findsNothing);
      expect(find.text('estimates.category_mismatch'.tr()), findsOneWidget);
      final cubit = tester
          .element(find.byType(ServiceRequestProblemStep))
          .read<ServiceRequestFormCubit>();
      expect(cubit.state.draft.description, symptoms);
      expect(cubit.state.draft.title, 'Water in the laundry room');
      expect(cubit.state.draft.categoryId, 'demo-plumbing');
      expect(cubit.state.draft.consent, isFalse);
      expect(requests.submissions, 0);

      await _tap(tester, _key('ai-dismiss'));
      expect(_key('estimate-average'), findsNothing);
      expect(_key('ai-apply'), findsNothing);
      expect(find.text('estimates.no_match'.tr()), findsOneWidget);
      expect(ai.calls, hasLength(1));
      expect(requests.submissions, 0);
    },
  );

  test(
    'each availability error has distinct English and Arabic copy',
    () async {
      const keys = [
        'rate_limited',
        'provider_quota',
        'provider_no_quota',
        'provider_busy',
        'provider_setup',
        'unavailable',
        'busy',
      ];
      for (final locale in const [Locale('en'), Locale('ar')]) {
        const path = 'assets/translations';
        final assets = await const _Translations().load(path, locale);
        final generated = await const CodegenLoader().load(path, locale);
        final errors = assets['ai']['errors'] as Map<String, dynamic>;
        expect(generated?['ai'], assets['ai']);
        final messages = keys.map((key) => errors[key] as String).toSet();
        expect(messages, hasLength(keys.length));
        expect(
          messages,
          everyElement(
            contains(locale.languageCode == 'ar' ? 'يدوي' : 'manually'),
          ),
        );
      }
    },
  );

  for (final language in ['en', 'ar']) {
    testWidgets(
      'old $language catalog still shows the Gemini busy message and resend label',
      (tester) async {
        final locale = Locale(language);
        final auth = DemoAuthRepository();
        final ai = _AiRepository(auth);
        final requests = _Requests(auth);
        final full = (await const _Translations().load(
          'assets/translations',
          locale,
        ))['ai'];
        await _pumpApp(
          tester,
          auth: auth,
          ai: ai,
          requests: requests,
          locale: locale,
          assetLoader: const _Translations(olderAiCopy: true),
        );
        await _prepareForm(tester);
        await _openAndPrepareAi(tester);
        final cubit = tester
            .element(_key('ai-consent'))
            .read<ServiceRequestFormCubit>();
        final draft = cubit.state.draft;
        expect('ai.errors.provider_busy'.trExists(), isFalse);
        await _tap(tester, _key('ai-consent'));
        ai.pending.complete(
          left(const ServerFailure('ai.errors.provider_busy')),
        );
        await _settle(tester);
        expect(
          tester.widget<Text>(_key('ai-message')).data,
          full['errors']['provider_busy'],
        );
        expect(tester.widget<AppButton>(_key('ai-retry')).label, full['retry']);
        expect(
          find.descendant(
            of: _key('ai-dismiss'),
            matching: find.text(full['continue_manually'] as String),
          ),
          findsOneWidget,
        );
        await _tap(tester, _key('ai-dismiss'));
        expect(ai.calls, hasLength(1));
        expect(cubit.state.draft, same(draft));
        expect(requests.submissions, 0);
      },
    );
  }

  for (final (error, language) in const [
    ('ai.errors.unavailable', 'en'),
    ('ai.errors.rate_limited', 'en'),
    ('ai.errors.provider_quota', 'en'),
    ('ai.errors.provider_no_quota', 'ar'),
    ('ai.errors.provider_busy', 'en'),
    ('ai.errors.provider_setup', 'ar'),
    ('ai.errors.timeout', 'ar'),
  ]) {
    testWidgets('$error preserves the manual form and permits continuing', (
      tester,
    ) async {
      final auth = DemoAuthRepository();
      final ai = _AiRepository(auth);
      final requests = _Requests(auth);
      await _pumpApp(
        tester,
        auth: auth,
        ai: ai,
        requests: requests,
        locale: Locale(language),
      );
      await _prepareForm(tester);
      await _openAndPrepareAi(tester);
      final cubit = tester
          .element(find.byType(ServiceRequestProblemStep))
          .read<ServiceRequestFormCubit>();
      final draft = cubit.state.draft;
      await _tap(tester, _key('ai-consent'));
      ai.pending.complete(left(ServerFailure(error)));
      await _settle(tester);
      await tester.pump(const Duration(minutes: 1));

      expect(tester.widget<Text>(_key('ai-message')).data, error.tr());
      expect(error.tr(), isNot(error));
      expect(ai.calls.single.locale, language);
      expect(cubit.state.draft, draft);
      expect(cubit.state.aiSuggestion, isNull);
      expect(cubit.state.aiLoading, isFalse);
      expect(requests.submissions, 0);

      await _tap(tester, _key('ai-dismiss'));
      expect(cubit.state.aiMessage, isNull);
      expect(_key('ai-status'), findsNothing);
      expect(_key('ai-retry'), findsNothing);
      expect(_key('ai-open'), findsOneWidget);
      await _enter(tester, 'request-title', 'Manually updated sink request');
      await _tap(tester, _key('request-next'));
      expect(cubit.state.draft.title, 'Manually updated sink request');
      expect(cubit.state.step, 1);
      expect(ai.calls, hasLength(1));
      expect(requests.submissions, 0);
    });
  }

  testWidgets(
    'analysis hides the IME and a mounted field edit revokes its pending result',
    (tester) async {
      final auth = DemoAuthRepository();
      final ai = _AiRepository(auth);
      final requests = _Requests(auth);
      await _pumpApp(tester, auth: auth, ai: ai, requests: requests);
      await _prepareForm(tester);
      await _openAndPrepareAi(tester);

      await tester.showKeyboard(_field('request-description'));
      tester.view.viewInsets = const FakeViewPadding(bottom: 260);
      await tester.pump();
      await _tap(tester, _key('ai-consent'));
      final input = tester.widget<EditableText>(
        find.descendant(
          of: _field('request-description'),
          matching: find.byType(EditableText),
        ),
      );
      expect(input.focusNode.hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(ai.calls, hasLength(1));

      const editedTitle = 'I noticed another leak';
      await _enter(tester, 'request-title', editedTitle);
      final cubit = tester
          .element(find.byType(ServiceRequestProblemStep))
          .read<ServiceRequestFormCubit>();
      expect(cubit.state.draft.title, editedTitle);
      expect(cubit.state.aiConsent, isFalse);
      expect(cubit.state.aiLoading, isFalse);

      ai.pending.complete(right(_suggestion()));
      await _settle(tester);
      expect(cubit.state.aiSuggestion, isNull);
      expect(
        tester.widget<TextFormField>(_field('request-title')).controller!.text,
        editedTitle,
      );
      expect(requests.submissions, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('demo mode explains AI is unavailable without fake suggestions', (
    tester,
  ) async {
    final auth = DemoAuthRepository();
    final ai = _AiRepository(auth, demo: true);
    await _pumpApp(tester, auth: auth, ai: ai);
    await _tap(tester, _key('request-add-photo'));
    await _prepareForm(tester);
    final cubit = tester
        .element(find.byType(ServiceRequestProblemStep))
        .read<ServiceRequestFormCubit>();
    expect(cubit.state.aiInputReady, isTrue);

    expect(find.text('ai.errors.demo'.tr()), findsOneWidget);
    expect(_key('ai-open'), findsNothing);
    expect(_key('ai-consent'), findsNothing);
    expect(_key('ai-apply'), findsNothing);
    expect(_key('request-title'), findsOneWidget);
    expect(ai.calls, isEmpty);
  });

  for (final applied in [false, true]) {
    testWidgets('mounted fields clear on revocation after AI apply: $applied', (
      tester,
    ) async {
      late DemoAuthRepository auth;
      late _AiRepository ai;
      late SessionBloc session;
      late ServiceRequestFormCubit cubit;
      late String userId;
      await tester.runAsync(() async {
        auth = DemoAuthRepository();
        await auth.login(
          email: DemoAuthRepository.customerEmail,
          password: DemoAuthRepository.demoPassword,
        );
        session = SessionBloc(repository: auth);
        await session.stream.firstWhere(
          (state) => state.status == SessionStatus.authenticated,
        );
        ai = _AiRepository(auth);
        userId = session.state.user!.id;
        cubit = ServiceRequestFormCubit(
          userId: userId,
          repository: ServiceRequestRepository(authRepository: auth),
          catalog: CatalogRepository(),
          aiRepository: ai,
          photoPicker: _Picker(),
          session: session,
        );
        await cubit.load();
        cubit.updateTitle('Private household problem');
        cubit.updateDescription(
          'Private details about the kitchen water leak.',
        );
      });
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await cubit.close();
        await session.close();
        await ai.dispose();
        await auth.dispose();
      });

      // Keep the fields mounted independently of the router's account guard.
      await tester.pumpWidget(
        EasyLocalization(
          supportedLocales: const [Locale('en'), Locale('ar')],
          path: 'assets/translations',
          startLocale: const Locale('en'),
          fallbackLocale: const Locale('en'),
          saveLocale: false,
          assetLoader: const _Translations(),
          child: ScreenUtilInit(
            designSize: const Size(390, 844),
            builder: (context, _) => MaterialApp(
              theme: buildLightTheme(primaryColorHex: '#0B132B'),
              localizationsDelegates: context.localizationDelegates,
              supportedLocales: context.supportedLocales,
              locale: context.locale,
              home: BlocProvider.value(
                value: session,
                child: BlocProvider.value(
                  value: cubit,
                  child: Scaffold(
                    body: SingleChildScrollView(
                      child: ServiceRequestProblemStep(userId: userId),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await _settle(tester);
      if (applied) {
        await tester.runAsync(() async {
          await cubit.pickPhoto();
          cubit.setAiConsent(true);
          ai.pending.complete(right(_suggestion()));
          await cubit.analyzeProblem(locale: 'en');
          cubit.applyAiSuggestion();
        });
        await _settle(tester);
      }

      final fieldElement = tester.element(_field('request-title'));
      final controller = tester
          .widget<TextFormField>(_field('request-title'))
          .controller!;
      const editing = TextEditingValue(
        text: 'Composing a private title',
        selection: TextSelection.collapsed(offset: 5),
        composing: TextRange(start: 0, end: 5),
      );
      controller.value = editing;
      cubit.updateTitle(editing.text);
      await tester.pump();
      expect(controller.value, editing);

      await tester.runAsync(auth.logout);
      await _settle(tester);
      expect(tester.element(_field('request-title')), same(fieldElement));
      expect(controller.text, isEmpty);
      expect(
        tester
            .widget<TextFormField>(_field('request-description'))
            .controller!
            .text,
        isEmpty,
      );
      expect(cubit.state.canEdit, isFalse);
      expect(cubit.state.aiAppliedRevision, 0);
      expect(
        tester.widget<TextFormField>(_field('request-title')).enabled,
        isFalse,
      );
      expect(tester.takeException(), isNull);
    });
  }

  for (final variant in [
    (
      size: const Size(320, 720),
      locale: const Locale('en'),
      brightness: Brightness.dark,
      scale: 1.8,
      reducedMotion: true,
    ),
    (
      size: const Size(320, 720),
      locale: const Locale('ar'),
      brightness: Brightness.dark,
      scale: 1.6,
      reducedMotion: true,
    ),
    (
      size: const Size(1200, 900),
      locale: const Locale('en'),
      brightness: Brightness.light,
      scale: 1.0,
      reducedMotion: false,
    ),
  ]) {
    testWidgets(
      'AI request panel renders at ${variant.size.width}px ${variant.locale.languageCode}',
      (tester) async {
        final auth = DemoAuthRepository();
        final ai = _AiRepository(auth);
        await _pumpApp(
          tester,
          auth: auth,
          ai: ai,
          size: variant.size,
          locale: variant.locale,
          brightness: variant.brightness,
          reducedMotion: variant.reducedMotion,
          textScale: variant.scale,
        );
        await _prepareForm(tester);
        await _tap(tester, _key('ai-open'));
        expect(_key('ai-consent'), findsOneWidget);
        if (variant.size.width == 320) {
          await _tap(tester, _key('request-add-photo'));
          expect(
            tester.widget<AppButton>(_key('ai-consent')).onPressed,
            isNotNull,
          );
          expect(ai.calls, isEmpty);
          expect(
            tester.getSize(_key('ai-consent')).height,
            greaterThanOrEqualTo(48),
          );
          await _tap(tester, _key('ai-consent'));
          await tester.pump(const Duration(milliseconds: 250));

          final cubit = tester
              .element(find.byType(ServiceRequestProblemStep))
              .read<ServiceRequestFormCubit>();
          expect(ai.calls, hasLength(1));
          expect(ai.calls.single.locale, variant.locale.languageCode);
          expect(ai.calls.single.consent, isTrue);
          expect(cubit.state.aiLoading, isTrue);
          expect(cubit.state.aiSuggestion, isNull);
          expect(tester.binding.hasScheduledFrame, isFalse);

          final suggestion = _suggestionFor(variant.locale);
          ai.pending.complete(right(suggestion));
          await tester.pump();
          final reveal = tester.widget<FadeTransition>(
            _key('ai-status-reveal'),
          );
          expect(reveal.opacity.value, 1);
          await _settle(tester);
          expect(cubit.state.aiLoading, isFalse);
          expect(cubit.state.aiSuggestion, suggestion);
          expect(find.byKey(const ValueKey('ai-apply')), findsOneWidget);
          expect(find.text(suggestion.title), findsOneWidget);
          expect(find.text(suggestion.description), findsOneWidget);
          expect(tester.binding.hasScheduledFrame, isFalse);
          expect(cubit.state.draft.title, 'Water under the kitchen sink');
          expect(cubit.state.draft.consent, isFalse);
          expect(cubit.state.aiConsent, isTrue);
          expect(tester.takeException(), isNull);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }
}
