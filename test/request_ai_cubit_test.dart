import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:salahly/src/data/models/ai_diagnosis.dart';
import 'package:salahly/src/data/models/maintenance.dart';
import 'package:salahly/src/data/models/service_request.dart';
import 'package:salahly/src/data/repositories/ai_diagnosis_repository.dart';
import 'package:salahly/src/data/repositories/catalog_repository.dart';
import 'package:salahly/src/data/repositories/demo_auth_repository.dart';
import 'package:salahly/src/data/repositories/service_request_repository.dart';
import 'package:salahly/src/services/request_photo_picker.dart';
import 'package:salahly/src/ui/auth/bloc/session_bloc.dart';
import 'package:salahly/src/ui/requests/service_request_form_cubit.dart';
import 'package:salahly/src/utils/failure.dart';
import 'package:salahly/src/utils/typedefs.dart';

import 'maintenance_ui_fakes.dart';

const requestAiManualTitle = 'There is water on the floor';
const requestAiManualDescription = 'Water collects beneath the kitchen sink.';

AiDiagnosis requestAiSuggestion({String categorySlug = 'plumbing'}) =>
    AiDiagnosis(
      categorySlug: categorySlug,
      title: 'Investigate water beneath the sink',
      description: 'Please check the sink drain and supply connections.',
      confidence: AiConfidence.low,
      followUpQuestions: const ['Does it leak when the water is running?'],
      infoNeeded: const ['Photo of the drain connection'],
      uncertaintyNotes: 'The source of the leak is unclear.',
      safetyNotice: 'Keep electrical devices away from standing water.',
    );

class PendingRequestAiRepository extends AiDiagnosisRepository {
  PendingRequestAiRepository(DemoAuthRepository auth)
    : super(authRepository: auth);

  final calls =
      <
        ({
          String userId,
          RequestPhotoInput photo,
          String description,
          String locale,
          bool consent,
        })
      >[];
  final pending = Completer<Either<Failure, AiDiagnosis>>();

  @override
  bool get isDemo => false;

  @override
  FutureEither<AiDiagnosis> analyze({
    required String userId,
    required RequestPhotoInput photo,
    required String description,
    required String locale,
    required bool consent,
    bool Function()? isActive,
  }) {
    calls.add((
      userId: userId,
      photo: photo,
      description: description,
      locale: locale,
      consent: consent,
    ));
    return pending.future;
  }
}

class _Picker extends RequestPhotoPicker {
  bool cancel = false;

  @override
  FutureEither<RequestPhotoInput?> pick() async => right(
    cancel
        ? null
        : RequestPhotoInput.fromBytes(
            Uint8List.fromList([0xff, 0xd8, 0xff, 1]),
          ),
  );
}

Future<void> _login(DemoAuthRepository auth) async {
  final result = await auth.login(
    email: DemoAuthRepository.customerEmail,
    password: DemoAuthRepository.demoPassword,
  );
  expect(result.isRight(), isTrue);
}

void main() {
  late DemoAuthRepository auth;
  late ServiceRequestRepository requests;
  late PendingRequestAiRepository ai;
  late _Picker picker;

  setUp(() async {
    auth = DemoAuthRepository();
    await _login(auth);
    requests = ServiceRequestRepository(authRepository: auth);
    ai = PendingRequestAiRepository(auth);
    picker = _Picker();
    addTearDown(() async {
      await ai.dispose();
      await auth.dispose();
    });
  });

  Future<ServiceRequestFormCubit> form({
    AiDiagnosisRepository? repository,
    SessionBloc? session,
    bool withAppliance = false,
  }) async {
    final maintenance = withAppliance
        ? (MaintenanceUiRepository(auth)
            ..items = [maintenanceUiAppliance()]
            ..categories = [
              MaintenanceCategory(
                type: ApplianceType.washingMachine,
                categoryId: 'demo-appliance-repair',
                scopes: ApplianceType.washingMachine.scopes,
              ),
            ])
        : null;
    if (maintenance != null) addTearDown(maintenance.dispose);
    final cubit = ServiceRequestFormCubit(
      userId: maintenanceUiCustomer,
      repository: requests,
      catalog: CatalogRepository(),
      photoPicker: picker,
      maintenanceRepository: maintenance,
      aiRepository: repository ?? ai,
      session: session,
    );
    addTearDown(() async {
      if (!cubit.isClosed) await cubit.close();
    });
    final inventory = withAppliance
        ? cubit.stream.firstWhere((state) => state.appliancesLoaded)
        : null;
    await cubit.load();
    await inventory;
    return cubit;
  }

  Future<void> prepare(ServiceRequestFormCubit cubit) async {
    await cubit.pickPhoto();
    cubit.selectCategory('demo-plumbing');
    cubit.updateTitle(requestAiManualTitle);
    cubit.updateDescription(requestAiManualDescription);
    cubit.setAiConsent(true);
  }

  AiDiagnosis acPhoto({
    RepairScope? scope,
    bool assessed = true,
    String description =
        'The indoor AC filter is visibly dirty and needs cleaning.',
  }) => AiDiagnosis(
    categorySlug: 'air_conditioning',
    title: 'Air conditioner service',
    description: description,
    confidence: AiConfidence.high,
    repairScope: scope,
    hasRepairScopeAssessment: assessed,
    followUpQuestions: const ['Does the AC fan need repair?'],
    infoNeeded: const [],
    uncertaintyNotes: 'A qualified technician must confirm the work.',
    safetyNotice: null,
  );

  test('consented photo matches a priced scope before Apply without rewriting the request', () async {
    final cubit = await form();
    await prepare(cubit);
    cubit.updateDescription('Please look at the unit in this photo.');
    cubit.updateCity('Cairo');
    final draft = cubit.state.draft;
    expect(cubit.state.estimateScope, isNull);
    cubit.setAiConsent(true);
    final analysis = cubit.analyzeProblem(locale: 'en');
    ai.pending.complete(
      right(acPhoto(scope: RepairScope.airConditionerCleaning)),
    );
    await analysis;
    expect(cubit.state.estimateScope, RepairScope.airConditionerCleaning);
    expect(cubit.state.estimateFromPhoto, isTrue);
    expect(cubit.state.estimateInput?.categoryId, 'demo-air-conditioning');
    expect(cubit.state.estimateCategoryMismatch, isTrue);
    expect(cubit.state.draft, same(draft));
    cubit.applyAiSuggestion();
    expect(cubit.state.estimateScope, RepairScope.airConditionerCleaning);
    expect(cubit.state.estimateCategoryMismatch, isFalse);
    cubit.updateDescription('The attachment shows a different unit now.');
    expect(cubit.state.estimateScope, isNull);
    expect(cubit.state.estimateFromPhoto, isFalse);
    expect(ai.calls, hasLength(1));
  });

  test('a legacy photo draft can supply factual work evidence but a v2 abstention cannot', () async {
    for (final assessed in [false, true]) {
      final repo = PendingRequestAiRepository(auth);
      addTearDown(repo.dispose);
      final cubit = await form(repository: repo);
      await prepare(cubit);
      cubit.updateDescription('I have attached a picture of the problem.');
      cubit.setAiConsent(true);
      final analysis = cubit.analyzeProblem(locale: 'en');
      repo.pending.complete(right(acPhoto(assessed: assessed)));
      await analysis;
      expect(
        cubit.state.estimateScope,
        assessed ? isNull : RepairScope.airConditionerCleaning,
      );
      cubit.dismissAiSuggestion();
      expect(cubit.state.estimateScope, isNull);
    }
  });

  test(
    'a photo conflicting with the linked appliance does not produce a price',
    () async {
      final cubit = await form(withAppliance: true);
      await prepare(cubit);
      cubit.selectAppliance(maintenanceUiApplianceId);
      cubit.updateDescription('The unit makes a noise when switched on.');
      cubit.setAiConsent(true);
      final analysis = cubit.analyzeProblem(locale: 'en');
      ai.pending.complete(
        right(acPhoto(scope: RepairScope.airConditionerCleaning)),
      );
      await analysis;
      expect(cubit.state.draft.applianceId, maintenanceUiApplianceId);
      expect(cubit.state.estimateInput, isNull);
    },
  );

  test('an AC photo classification cannot price an explicitly reported refrigerator', () async {
    final cubit = await form();
    await prepare(cubit);
    cubit.updateDescription(
      'The refrigerator in my kitchen is making a noise.',
    );
    cubit.setAiConsent(true);
    final analysis = cubit.analyzeProblem(locale: 'en');
    ai.pending.complete(
      right(acPhoto(scope: RepairScope.airConditionerCleaning)),
    );
    await analysis;
    expect(cubit.state.estimateScope, isNull);
    expect(cubit.state.estimateFromPhoto, isFalse);
  });

  test(
    'requires a photo, usable description, and explicit AI consent',
    () async {
      final cubit = await form();
      cubit.updateDescription(requestAiManualDescription);
      cubit.setAiConsent(true);
      await cubit.analyzeProblem(locale: 'en');
      await cubit.pickPhoto();
      cubit.updateDescription('too short');
      cubit.setAiConsent(true);
      await cubit.analyzeProblem(locale: 'en');
      cubit.updateDescription(requestAiManualDescription);
      cubit.setConsent(true);
      await cubit.analyzeProblem(locale: 'en');

      expect(ai.calls, isEmpty);
      expect(cubit.state.aiSuggestion, isNull);
      expect(cubit.state.aiLoading, isFalse);
    },
  );

  test(
    'duplicate analysis sends one snapshot and only apply edits the draft',
    () async {
      final cubit = await form(withAppliance: true);
      await prepare(cubit);
      cubit.selectAppliance(maintenanceUiApplianceId);
      cubit.setAiConsent(true);
      cubit.setConsent(true);
      final draft = cubit.state.draft;
      expect(draft.applianceId, maintenanceUiApplianceId);
      expect(draft.categoryId, 'demo-appliance-repair');

      final analysis = cubit.analyzeProblem(locale: 'ar');
      expect(cubit.state.aiLoading, isTrue);
      expect(cubit.state.canEdit, isTrue);
      await cubit.analyzeProblem(locale: 'ar');
      expect(ai.calls.single, (
        userId: maintenanceUiCustomer,
        photo: draft.photos.single,
        description: requestAiManualDescription,
        locale: 'ar',
        consent: true,
      ));
      expect(cubit.state.draft, same(draft));

      final suggestion = requestAiSuggestion();
      ai.pending.complete(right(suggestion));
      await analysis;
      expect(cubit.state.aiSuggestion, suggestion);
      expect(cubit.state.draft, same(draft));
      expect(requests.demoStore.requests.containsKey(draft.id), isFalse);

      cubit.applyAiSuggestion();
      expect(cubit.state.draft.title, suggestion.title);
      expect(cubit.state.draft.description, suggestion.description);
      expect(cubit.state.draft.categoryId, 'demo-plumbing');
      expect(cubit.state.draft.applianceId, isNull);
      expect(cubit.state.draft.consent, isFalse);
      expect(cubit.state.aiConsent, isFalse);
      expect(cubit.state.aiSuggestion, isNull);
      expect(cubit.state.draft.photos, draft.photos);
      expect(cubit.state.estimate, isNull);
      expect(requests.demoStore.requests.containsKey(draft.id), isFalse);
      expect(requests.demoStore.listings.containsKey(draft.id), isFalse);
    },
  );

  test('applying an unknown category keeps the manual category', () async {
    final cubit = await form();
    await prepare(cubit);
    final analysis = cubit.analyzeProblem(locale: 'en');
    final suggestion = requestAiSuggestion(categorySlug: 'unknown');
    ai.pending.complete(right(suggestion));
    await analysis;
    cubit.applyAiSuggestion();
    expect(cubit.state.draft.title, suggestion.title);
    expect(cubit.state.draft.categoryId, 'demo-plumbing');
  });

  for (final edit in ['title', 'description', 'photo', 'category']) {
    test(
      '$edit edits revoke consent and invalidate the pending reply',
      () async {
        final cubit = await form();
        await prepare(cubit);
        final analysis = cubit.analyzeProblem(locale: 'en');
        switch (edit) {
          case 'title':
            cubit.updateTitle('A more precise title');
          case 'description':
            cubit.updateDescription('Water is now also dripping from a pipe.');
            cubit.updateDescription(requestAiManualDescription);
          case 'photo':
            cubit.removePhoto(cubit.state.draft.photos.single.id);
          case 'category':
            cubit.selectCategory('demo-air-conditioning');
        }
        expect(cubit.state.aiConsent, isFalse);
        expect(cubit.state.aiLoading, isFalse);
        final edited = cubit.state;
        ai.pending.complete(right(requestAiSuggestion()));
        await analysis;
        expect(cubit.state, same(edited));
        expect(cubit.state.aiSuggestion, isNull);
      },
    );
  }

  for (final exit in [
    'dismiss',
    'next step',
    'close',
    'logout',
    'same-user login',
  ]) {
    test('$exit discards a late analysis reply', () async {
      final hasSession = exit == 'logout' || exit == 'same-user login';
      final session = hasSession ? SessionBloc(repository: auth) : null;
      if (session != null) {
        addTearDown(session.close);
        await session.stream.firstWhere(
          (state) => state.status == SessionStatus.authenticated,
        );
      }
      final cubit = await form(session: session);
      await prepare(cubit);
      final analysis = cubit.analyzeProblem(locale: 'en');
      expect(ai.calls, hasLength(1));
      switch (exit) {
        case 'dismiss':
          cubit.dismissAiSuggestion();
          expect(cubit.state.aiConsent, isFalse);
        case 'next step':
          cubit.nextStep();
          expect(cubit.state.step, 1);
        case 'close':
          await cubit.close();
        case 'logout':
        case 'same-user login':
          final revoked = cubit.stream.firstWhere(
            (state) => state.outcomeUncertain,
          );
          await auth.logout();
          await revoked;
          expect(cubit.state.draft.photos, isEmpty);
          if (exit == 'same-user login') {
            final loggedIn = session!.stream.firstWhere(
              (state) => state.status == SessionStatus.authenticated,
            );
            await _login(auth);
            expect((await loggedIn).user?.id, maintenanceUiCustomer);
          }
      }
      final stateAfterExit = cubit.state;
      ai.pending.complete(right(requestAiSuggestion()));
      await analysis;
      expect(cubit.state, same(stateAfterExit));
      expect(cubit.state.aiSuggestion, isNull);
      if (exit != 'close') expect(cubit.state.aiLoading, isFalse);
    });
  }

  test('cancelled picker leaves the analysis able to finish', () async {
    final cubit = await form();
    await prepare(cubit);
    final draft = cubit.state.draft;
    final analysis = cubit.analyzeProblem(locale: 'en');
    picker.cancel = true;
    await cubit.pickPhoto();
    ai.pending.complete(left(const ServerFailure('ai.errors.failed')));
    await analysis;
    expect(cubit.state.aiLoading, isFalse);
    expect(cubit.state.canEdit, isTrue);
    expect(cubit.state.aiMessage, 'ai.errors.failed');
    expect(cubit.state.draft, same(draft));
  });

  test(
    'timeout ends this attempt and does not authorize another upload',
    () async {
      final cubit = await form();
      await prepare(cubit);
      final draft = cubit.state.draft;
      final attempt = cubit.analyzeProblem(locale: 'en');
      ai.pending.complete(left(const ServerFailure('ai.errors.timeout')));
      await attempt;
      expect(cubit.state.aiMessage, 'ai.errors.timeout');
      expect(cubit.state.aiLoading, isFalse);
      expect(cubit.state.aiConsent, isFalse);
      expect(cubit.state.aiSuggestion, isNull);
      expect(cubit.state.draft, same(draft));
      await cubit.analyzeProblem(locale: 'en');
      expect(ai.calls, hasLength(1));
      expect(cubit.state.draft, same(draft));
    },
  );

  test(
    'demo yields no suggestion and the manual draft still submits',
    () async {
      final demo = AiDiagnosisRepository(authRepository: auth);
      addTearDown(demo.dispose);
      final cubit = await form(repository: demo);
      await prepare(cubit);
      expect(cubit.aiIsDemo, isTrue);
      await cubit.analyzeProblem(locale: 'en');
      expect(cubit.state.aiSuggestion, isNull);
      expect(cubit.state.aiLoading, isFalse);
      expect(cubit.state.draft.title, requestAiManualTitle);
      expect(cubit.state.draft.consent, isFalse);

      cubit.nextStep();
      cubit.updateCity('Cairo');
      cubit.updateAddress('12 Test Road');
      cubit.nextStep();
      expect(cubit.state.step, 2);
      cubit.setConsent(true);
      await cubit.submit();
      expect(cubit.state.submitted?.description, requestAiManualDescription);
      expect(ai.calls, isEmpty);
    },
  );
}
