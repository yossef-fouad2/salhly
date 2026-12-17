import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart' hide State;
import 'package:salahly/src/app.dart';
import 'package:salahly/src/data/models/inspection_dispatch.dart';
import 'package:salahly/src/data/models/maintenance.dart';
import 'package:salahly/src/data/models/user_model.dart';
import 'package:salahly/src/data/repositories/demo_auth_repository.dart';
import 'package:salahly/src/data/repositories/inspection_dispatch_repository.dart';
import 'package:salahly/src/routing/app_router.dart';
import 'package:salahly/src/routing/app_routes.dart';
import 'package:salahly/src/shared/widgets/app_button.dart';
import 'package:salahly/src/shared/wrappers/state_wrapper.dart';
import 'package:salahly/src/ui/auth/bloc/session_bloc.dart';
import 'package:salahly/src/ui/dispatch/inspection_dispatch_cubit.dart';
import 'package:salahly/src/ui/dispatch/inspection_dispatch_page.dart';
import 'package:salahly/src/utils/failure.dart';
import 'package:salahly/src/utils/typedefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'maintenance_ui_fakes.dart';

const _requestId = '33333333-3333-4333-8333-333333333333';
const _offerId = '44444444-4444-4444-8444-444444444444';
const _claimId = '55555555-5555-4555-8555-555555555555';
const _visitId = '66666666-6666-4666-8666-666666666666';
final _now = DateTime.utc(2026, 11, 14, 14);
bool _realRepositories = false;

const _fee = InspectionFeeSnapshot(
  rateVersionId: '77777777-7777-4777-8777-777777777777',
  revision: 2,
  feeMinor: 12550,
  currency: 'EGP',
  inclusions: 'Synthetic inspection and written findings.',
  exclusions: 'Repair and parts are separate.',
  isSample: false,
);

InspectionRequest _request(InspectionRequestStatus status) => InspectionRequest(
  id: _requestId,
  customerId: 'demo-customer',
  applianceId: maintenanceUiApplianceId,
  type: ApplianceType.washingMachine,
  categoryId: 'demo-appliance-repair',
  summary: 'The washing machine does not drain.',
  description: 'Private problem evidence, never in an incoming offer.',
  city: 'Cairo',
  address: 'Private apartment 42, floor 3',
  point: const DispatchPoint(latitude: 30.0444, longitude: 31.2357),
  locationConsent: true,
  disclosureConsent: true,
  status: status,
  wave: 1,
  createdAt: _now,
  updatedAt: _now,
  candidateOfferId:
      status == InspectionRequestStatus.awaitingFee ||
          status == InspectionRequestStatus.confirmed
      ? _offerId
      : null,
  cancelledAt: status == InspectionRequestStatus.cancelled ? _now : null,
);

InspectionOffer _offer({
  InspectionOfferStatus status = InspectionOfferStatus.reserved,
  double distanceKm = 1.2,
}) => InspectionOffer(
  id: _offerId,
  requestId: _requestId,
  providerId: 'demo-provider',
  providerName: 'Sample inspection technician',
  type: ApplianceType.washingMachine,
  summary: 'The washing machine does not drain.',
  city: 'Cairo',
  status: status,
  wave: 1,
  fee: _fee,
  distanceKm: distanceKm,
  expiresAt: _now.add(const Duration(seconds: 30)),
  reservationUntil: status == InspectionOfferStatus.pending
      ? null
      : _now.add(const Duration(seconds: 90)),
  claimToken: status == InspectionOfferStatus.pending ? null : _claimId,
  createdAt: _now,
  updatedAt: _now,
);

InspectionDispatchState _snapshot(InspectionRequestStatus status) =>
    InspectionDispatchState(
      serverTime: _now,
      requests: [_request(status)],
      offers: [
        if (status == InspectionRequestStatus.awaitingFee) _offer(),
        if (status == InspectionRequestStatus.confirmed)
          _offer(status: InspectionOfferStatus.accepted),
        if (status == InspectionRequestStatus.needsRetry)
          _offer(status: InspectionOfferStatus.declined),
      ],
    );

class _UiDispatch extends InspectionDispatchRepository {
  _UiDispatch(DemoAuthRepository auth) : super(authRepository: auth);
  InspectionDispatchState value = InspectionDispatchState(serverTime: _now);
  bool demo = false;
  Failure? loadFailure;
  Completer<Either<Failure, InspectionDispatchState>>? approvalGate;
  int approvals = 0;
  int declines = 0;
  int advances = 0;
  int availabilityReports = 0;
  int retries = 0;
  bool uncertainApproval = false;
  int sampleActivations = 0;
  int sampleResponses = 0;
  Failure? activationFailure;
  Failure? simulationFailure;
  Completer<Either<Failure, InspectionDispatchState>>? activationGate;
  InspectionDispatchIntent? storedIntent;
  final drafts = <DispatchDraft>[];

  @override
  FutureEither<InspectionDispatchState> enableSampleProviders({
    required String userId,
    required bool consent,
    String? operationId,
  }) async {
    sampleActivations++;
    if (activationGate != null) return activationGate!.future;
    if (activationFailure != null) {
      if (activationFailure!.message == 'dispatch.errors.uncertain') {
        storedIntent = InspectionDispatchIntent(
          userId: userId,
          name: 'demo_enable_inspection_providers',
          operationId: _claimId,
          payload: const {'p_consent': true},
        );
      }
      return left(activationFailure!);
    }
    return right(value);
  }

  @override
  FutureEither<InspectionDispatchState> simulateResponse(
    String requestId, {
    required String userId,
    String? operationId,
  }) async {
    sampleResponses++;
    if (simulationFailure != null) return left(simulationFailure!);
    value = InspectionDispatchState(
      serverTime: _now,
      requests: [
        for (final row in value.requests)
          if (row.id == requestId)
            InspectionRequest.fromJson({
              ...row.toJson(),
              'status': 'awaiting_fee',
              'candidate_offer_id': _offerId,
            })
          else
            row,
      ],
      offers: [
        InspectionOffer.fromJson({
          ..._offer().toJson(),
          'request_id': requestId,
        }),
      ],
    );
    return right(value);
  }

  @override
  bool get isDemo => demo;
  @override
  InspectionDispatchIntent? pendingIntent({required String userId}) =>
      storedIntent?.userId == userId ? storedIntent : null;
  @override
  FutureEither<InspectionDispatchState> loadState({
    required String userId,
  }) async => loadFailure == null ? right(value) : left(loadFailure!);
  @override
  FutureEither<InspectionDispatchState> submit(
    DispatchDraft draft, {
    required String userId,
    String? operationId,
  }) async {
    drafts.add(draft);
    value = InspectionDispatchState(
      serverTime: _now,
      requests: [
        InspectionRequest(
          id: draft.id,
          customerId: userId,
          applianceId: draft.applianceId,
          type: ApplianceType.washingMachine,
          categoryId: 'demo-appliance-repair',
          summary: draft.summary,
          description: draft.description,
          city: draft.city,
          address: draft.address,
          point: draft.point,
          locationConsent: draft.locationConsent,
          disclosureConsent: draft.disclosureConsent,
          status: InspectionRequestStatus.searching,
          wave: 1,
          createdAt: _now,
          updatedAt: _now,
        ),
      ],
    );
    return right(value);
  }

  @override
  FutureEither<InspectionDispatchState> approve(
    String requestId, {
    required String userId,
    required String offerId,
    String? operationId,
  }) async {
    approvals++;
    if (uncertainApproval) {
      storedIntent = InspectionDispatchIntent(
        userId: userId,
        name: 'approve_inspection_fee',
        operationId: _claimId,
        payload: {'p_request_id': requestId, 'p_offer_id': offerId},
      );
      return left(const ServerFailure('dispatch.errors.uncertain'));
    }
    if (approvalGate != null) return approvalGate!.future;
    value = _snapshot(InspectionRequestStatus.confirmed);
    return right(value);
  }

  @override
  FutureEither<InspectionDispatchState> decline(
    String requestId, {
    required String userId,
    required String offerId,
    String? operationId,
  }) async {
    declines++;
    value = _snapshot(InspectionRequestStatus.needsRetry);
    return right(value);
  }

  @override
  FutureEither<InspectionDispatchState> advance(
    String requestId, {
    required String userId,
    String? operationId,
  }) async {
    advances++;
    value = _snapshot(InspectionRequestStatus.searching);
    return right(value);
  }

  @override
  FutureEither<InspectionDispatchState> retryPending({
    required String userId,
  }) async {
    retries++;
    storedIntent = null;
    value = _snapshot(InspectionRequestStatus.cancelled);
    // A receipt must not be mistaken for the current lease state.
    return right(_snapshot(InspectionRequestStatus.confirmed));
  }

  @override
  FutureEither<InspectionDispatchState> setAvailability({
    required String userId,
    required bool online,
    DispatchPoint? point,
    required bool consent,
    String? operationId,
  }) async {
    availabilityReports++;
    value = InspectionDispatchState(
      serverTime: _now,
      presence: InspectionPresence(
        providerId: userId,
        online: online,
        point: online ? point : null,
        observedAt: _now,
      ),
    );
    return right(value);
  }
}

class _Translations extends AssetLoader {
  const _Translations();
  @override
  Future<Map<String, dynamic>> load(String path, Locale locale) async =>
      jsonDecode(File('$path/${locale.languageCode}.json').readAsStringSync())
          as Map<String, dynamic>;
}

Finder _key(String value) => find.byKey(ValueKey(value));
Finder _field(String value) =>
    find.descendant(of: _key(value), matching: find.byType(TextFormField));

Future<void> _visible(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isEmpty) {
    final scrollable = find.byType(Scrollable).first;
    tester.state<ScrollableState>(scrollable).position.jumpTo(0);
    await tester.pump();
    if (finder.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        finder,
        220,
        scrollable: scrollable,
        maxScrolls: 100,
      );
    }
  }
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

Future<void> _tap(
  WidgetTester tester,
  Finder finder, {
  bool settle = true,
}) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await _visible(tester, finder);
  await tester.tap(finder);
  if (settle) {
    await _settle(tester);
  } else {
    await tester.pump();
  }
}

Future<void> _settle(WidgetTester tester) async {
  if (_realRepositories) {
    // Drain real stream cancellation and fake animation timers without holding
    // one zone waiting for work scheduled in the other.
    for (var frame = 0; frame < 100; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      if (find.byType(InspectionDispatchPage).evaluate().isNotEmpty &&
          find.byType(RefreshIndicator).evaluate().isNotEmpty &&
          !_cubit(tester).state.busy) {
        break;
      }
    }
  }
  await tester.pumpAndSettle();
}

Future<void> _type(WidgetTester tester, String key, String text) async {
  await _visible(tester, _field(key));
  await tester.enterText(_field(key), text);
  await tester.pumpAndSettle();
}

Future<({DemoAuthRepository auth, _UiDispatch repository})> _pump(
  WidgetTester tester, {
  bool provider = false,
  bool demo = false,
  bool noAppliances = false,
  InspectionDispatchState? snapshot,
  Locale locale = const Locale('en'),
  Size size = const Size(390, 844),
  double scale = 1,
  Brightness brightness = Brightness.light,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  tester.platformDispatcher.platformBrightnessTestValue = brightness;
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetViewInsets);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  final auth = DemoAuthRepository();
  await auth.login(
    email: provider
        ? DemoAuthRepository.providerEmail
        : DemoAuthRepository.customerEmail,
    password: DemoAuthRepository.demoPassword,
  );
  final maintenance = MaintenanceUiRepository(auth)
    ..items = noAppliances ? [] : [maintenanceUiAppliance()];
  final repository = _UiDispatch(auth)..demo = demo;
  if (snapshot != null) repository.value = snapshot;
  await tester.pumpWidget(
    EasyLocalization(
      supportedLocales: const [Locale('en'), Locale('ar')],
      path: 'assets/translations',
      startLocale: locale,
      fallbackLocale: const Locale('en'),
      saveLocale: false,
      assetLoader: const _Translations(),
      child: StateWrapper(
        authRepository: auth,
        maintenanceRepository: maintenance,
        inspectionDispatchRepository: repository,
        child: const App(initialLocation: AppRoutes.inspectionDispatch),
      ),
    ),
  );
  await tester.pumpAndSettle();
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
  return (auth: auth, repository: repository);
}

Future<InspectionDispatchCubit> _pumpReal(
  WidgetTester tester, {
  String email = DemoAuthRepository.customerEmail,
}) async {
  _realRepositories = true;
  final auth = DemoAuthRepository();
  await auth.login(email: email, password: DemoAuthRepository.demoPassword);
  await tester.pumpWidget(
    EasyLocalization(
      supportedLocales: const [Locale('en'), Locale('ar')],
      path: 'assets/translations',
      startLocale: const Locale('en'),
      fallbackLocale: const Locale('en'),
      saveLocale: false,
      assetLoader: const _Translations(),
      child: StateWrapper(
        authRepository: auth,
        child: const App(initialLocation: AppRoutes.inspectionDispatch),
      ),
    ),
  );
  await tester.pump();
  await _settle(tester);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
  return _cubit(tester);
}

InspectionDispatchCubit _cubit(WidgetTester tester) => tester
    .element(find.byType(RefreshIndicator).first)
    .read<InspectionDispatchCubit>();

Future<void> _fillDraft(
  WidgetTester tester, {
  String label = 'Synthetic kitchen washer',
}) async {
  await _tap(tester, _key('dispatch-new'));
  await _tap(tester, _key('dispatch-appliance'));
  await _tap(tester, find.text(label).last);
  await _type(tester, 'dispatch-summary', 'Washing machine stopped draining.');
  await _type(
    tester,
    'dispatch-description',
    'Private notes about the problem.',
  );
  await _type(tester, 'dispatch-city', 'Cairo');
  await _type(tester, 'dispatch-address', 'Private apartment 42, floor 3');
  await _type(tester, 'dispatch-latitude', '30.0444');
  await _type(tester, 'dispatch-longitude', '31.2357');
}

Future<void> _sampleSubmit(WidgetTester tester, {bool settle = true}) async {
  await _tap(tester, _key('dispatch-sample-search'));
  await _tap(tester, _key('maintenance-confirm-accept'), settle: settle);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => _realRepositories = false);
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    EasyLocalization.logger.enableBuildModes = [];
  });

  test(
    'inspection history route permits both roles but not recovery or guests',
    () {
      expect(AppRouteNames.inspectionDispatch, 'inspectionDispatch');
      for (final role in UserRole.values) {
        final user = AppUser(
          id: 'actor',
          email: 'actor@example.test',
          name: 'Actor',
          role: role,
        );
        expect(
          redirectForSession(
            SessionState(status: SessionStatus.authenticated, user: user),
            AppRoutes.inspectionDispatch,
          ),
          isNull,
        );
        expect(
          redirectForSession(
            SessionState(status: SessionStatus.passwordRecovery, user: user),
            AppRoutes.inspectionDispatch,
          ),
          AppRoutes.resetPassword,
        );
      }
      expect(
        redirectForSession(
          const SessionState(status: SessionStatus.unauthenticated),
          AppRoutes.inspectionDispatch,
        ),
        AppRoutes.login,
      );
      expect(
        redirectForSession(const SessionState(), AppRoutes.inspectionDispatch),
        AppRoutes.splash,
      );
    },
  );

  testWidgets(
    'new search needs an owned appliance and offers an ordinary fallback',
    (tester) async {
      await _pump(tester, noAppliances: true);
      expect(tester.widget<AppButton>(_key('dispatch-new')).onPressed, isNull);
      expect(find.text('dispatch.no_appliances'.tr()), findsOneWidget);
      expect(_key('dispatch-enable-samples'), findsNothing);
      await _tap(tester, _key('dispatch-ordinary-quotes'));
      expect(find.byType(InspectionDispatchPage), findsNothing);
    },
  );

  testWidgets(
    'submitting without consent keeps the stable draft and books nothing',
    (tester) async {
      final app = await _pump(tester);
      await _fillDraft(tester);
      final id = _cubit(tester).state.draftId;
      await _tap(tester, _key('dispatch-submit'));
      expect(app.repository.drafts, isEmpty);
      expect(_cubit(tester).state.draftId, id);
      await _tap(tester, _key('dispatch-location-consent'));
      await _tap(tester, _key('dispatch-disclosure-consent'));
      await _tap(tester, _key('dispatch-submit'));
      expect(app.repository.drafts.single.id, id);
      expect(app.repository.approvals, 0);
      expect(
        _cubit(tester).state.snapshot!.requests.single.status,
        InspectionRequestStatus.searching,
      );
    },
  );

  testWidgets('editing consented input clears both consents', (tester) async {
    await _pump(tester);
    await _fillDraft(tester);
    await _tap(tester, _key('dispatch-location-consent'));
    await _tap(tester, _key('dispatch-disclosure-consent'));
    await _type(tester, 'dispatch-summary', 'A different problem description.');
    await _visible(tester, _key('dispatch-location-consent'));
    expect(
      tester.widget<CheckboxListTile>(_key('dispatch-location-consent')).value,
      isFalse,
    );
    expect(
      tester
          .widget<CheckboxListTile>(_key('dispatch-disclosure-consent'))
          .value,
      isFalse,
    );
  });

  testWidgets(
    'exact fee needs confirmation and shows separate repair and payment terms',
    (tester) async {
      final app = await _pump(
        tester,
        snapshot: _snapshot(InspectionRequestStatus.awaitingFee),
      );
      expect(app.repository.approvals, 0);
      await _tap(tester, _key('dispatch-approve-$_requestId'));
      expect(app.repository.approvals, 0);
      final dialog = find.byType(AlertDialog);
      expect(
        find.descendant(of: dialog, matching: find.text(_fee.inclusions)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text(_fee.exclusions)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: dialog,
          matching: find.text('dispatch.fee_body'.tr()),
        ),
        findsOneWidget,
      );
      await _tap(tester, _key('maintenance-confirm-accept'));
      expect(app.repository.approvals, 1);
      await _visible(tester, find.text('dispatch.confirmed_note'.tr()));
      expect(find.text('dispatch.confirmed_note'.tr()), findsOneWidget);
    },
  );

  testWidgets(
    'declining a fee does not search again until explicitly requested',
    (tester) async {
      final app = await _pump(
        tester,
        snapshot: _snapshot(InspectionRequestStatus.awaitingFee),
      );
      await _tap(tester, _key('dispatch-decline-$_requestId'));
      await _tap(tester, _key('maintenance-confirm-accept'));
      expect(app.repository.declines, 1);
      expect(app.repository.advances, 0);
      await _visible(tester, _key('dispatch-new'));
      expect(tester.widget<AppButton>(_key('dispatch-new')).onPressed, isNull);
      await _tap(tester, _key('dispatch-advance-$_requestId'));
      expect(app.repository.advances, 1);
    },
  );

  testWidgets('dirty draft back action requires explicit discard', (
    tester,
  ) async {
    await _pump(tester);
    await _tap(tester, _key('dispatch-new'));
    await _type(tester, 'dispatch-summary', 'Unsent inspection summary.');
    final id = _cubit(tester).state.draftId;
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await _tap(tester, _key('maintenance-confirm-cancel'));
    expect(_cubit(tester).state.draftId, id);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await _tap(tester, _key('maintenance-confirm-accept'));
    expect(_cubit(tester).state.draftId, isNull);
  });

  testWidgets('fee dialog is hidden immediately after sign out', (
    tester,
  ) async {
    final app = await _pump(
      tester,
      snapshot: _snapshot(InspectionRequestStatus.awaitingFee),
    );
    await _tap(tester, _key('dispatch-approve-$_requestId'));
    await app.auth.logout();
    await tester.pumpAndSettle();
    expect(find.text(_fee.inclusions), findsNothing);
    expect(find.text('Sample inspection technician'), findsNothing);
    expect(app.repository.approvals, 0);
  });

  testWidgets('late approval result cannot revive revoked private page', (
    tester,
  ) async {
    final app = await _pump(
      tester,
      snapshot: _snapshot(InspectionRequestStatus.awaitingFee),
    );
    final cubit = _cubit(tester);
    app.repository.approvalGate = Completer();
    await _tap(tester, _key('dispatch-approve-$_requestId'));
    await _tap(tester, _key('maintenance-confirm-accept'), settle: false);
    await app.auth.logout();
    await tester.pumpAndSettle();
    app.repository.approvalGate!.complete(
      right(_snapshot(InspectionRequestStatus.confirmed)),
    );
    await tester.pumpAndSettle();
    expect(cubit.active, isFalse);
    expect(find.text('Sample inspection technician'), findsNothing);
    expect(find.text('dispatch.confirmed_note'.tr()), findsNothing);
  });

  testWidgets('failed refresh retains rows but disables stale actions', (
    tester,
  ) async {
    final app = await _pump(
      tester,
      snapshot: _snapshot(InspectionRequestStatus.awaitingFee),
    );
    app.repository.loadFailure = const ServerFailure(
      'dispatch.errors.unavailable',
    );
    await _cubit(tester).load();
    await tester.pumpAndSettle();
    await _visible(tester, _key('dispatch-approve-$_requestId'));
    expect(
      tester.widget<AppButton>(_key('dispatch-approve-$_requestId')).onPressed,
      isNull,
    );
    expect(find.text('Sample inspection technician'), findsOneWidget);
    app.repository.loadFailure = null;
    await _cubit(tester).load();
    await tester.pumpAndSettle();
    expect(
      tester.widget<AppButton>(_key('dispatch-approve-$_requestId')).onPressed,
      isNotNull,
    );
  });

  testWidgets(
    'unresolved fee approval blocks other actions and retries its original intent',
    (tester) async {
      final app = await _pump(
        tester,
        snapshot: _snapshot(InspectionRequestStatus.awaitingFee),
      );
      app.repository.uncertainApproval = true;
      await _tap(tester, _key('dispatch-approve-$_requestId'));
      await _tap(tester, _key('maintenance-confirm-accept'));
      expect(_cubit(tester).state.uncertain, isTrue);
      expect(app.repository.storedIntent!.offerId, _offerId);
      await _visible(tester, _key('dispatch-approve-$_requestId'));
      expect(
        tester
            .widget<AppButton>(_key('dispatch-approve-$_requestId'))
            .onPressed,
        isNull,
      );
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(InspectionDispatchPage), findsOneWidget);
      await _tap(tester, find.text('dispatch.retry'.tr()));
      expect(app.repository.approvals, 1);
      expect(app.repository.retries, 1);
      expect(_cubit(tester).state.uncertain, isFalse);
      expect(
        _cubit(tester).state.snapshot!.requests.single.status,
        InspectionRequestStatus.cancelled,
      );
    },
  );

  testWidgets(
    'visible searching wave advances after its server deadline without approving',
    (tester) async {
      final app = await _pump(
        tester,
        snapshot: InspectionDispatchState(
          serverTime: _now,
          requests: [_request(InspectionRequestStatus.searching)],
          offers: [_offer(status: InspectionOfferStatus.pending)],
        ),
      );
      await tester.pump(const Duration(seconds: 31));
      await tester.pumpAndSettle();
      expect(app.repository.advances, 1);
      expect(app.repository.approvals, 0);
    },
  );

  testWidgets(
    'backgrounding stops search advancement and never renews a point',
    (tester) async {
      final app = await _pump(
        tester,
        snapshot: InspectionDispatchState(
          serverTime: _now,
          requests: [_request(InspectionRequestStatus.searching)],
          offers: [_offer(status: InspectionOfferStatus.pending)],
        ),
      );
      _cubit(tester).setForeground(false);
      await tester.pump(const Duration(seconds: 100));
      expect(app.repository.advances, 0);
      expect(app.repository.availabilityReports, 0);
    },
  );

  testWidgets('foreign private request projection is never rendered', (
    tester,
  ) async {
    final app = await _pump(tester);
    final cubit = _cubit(tester);
    final foreign = InspectionRequest.fromJson({
      ..._request(InspectionRequestStatus.searching).toJson(),
      'customer_id': 'demo-other-customer',
    });
    app.repository.value = InspectionDispatchState(
      serverTime: _now,
      requests: [foreign],
    );
    await cubit.load();
    await tester.pumpAndSettle();
    expect(cubit.state.revoked, isTrue);
    expect(find.text(foreign.summary), findsNothing);
  });

  testWidgets('provider availability requires fresh explicit manual consent', (
    tester,
  ) async {
    final app = await _pump(tester, provider: true);
    expect(_key('dispatch-new'), findsNothing);
    await _type(tester, 'dispatch-provider-latitude', '30.0444');
    await _type(tester, 'dispatch-provider-longitude', '31.2357');
    await _visible(tester, _key('dispatch-online'));
    expect(tester.widget<AppButton>(_key('dispatch-online')).onPressed, isNull);
    await _tap(tester, _key('dispatch-availability-consent'));
    await _tap(tester, _key('dispatch-online'));
    expect(app.repository.availabilityReports, 1);
    expect(
      tester
          .widget<CheckboxListTile>(_key('dispatch-availability-consent'))
          .value,
      isFalse,
    );
    expect(tester.widget<AppButton>(_key('dispatch-online')).onPressed, isNull);
    app.repository.value = InspectionDispatchState(
      serverTime: _now.add(const Duration(seconds: 65)),
    );
    await tester.pump(const Duration(seconds: 65));
    await tester.pumpAndSettle();
    expect(app.repository.availabilityReports, 1);
    expect(find.text('dispatch.stale_presence'.tr()), findsOneWidget);
  });

  group('technician offer history', () {
    InspectionOffer row(
      InspectionOfferStatus status, {
      int daysAgo = 0,
      String provider = 'demo-provider',
      String? requestId,
    }) {
      final source = _offer(status: status);
      final age = Duration(days: daysAgo);
      final suffix = status.index.toString().padLeft(12, '0');
      final updated = status == InspectionOfferStatus.expired
          ? source.reservationUntil ?? source.expiresAt
          : source.updatedAt;
      return InspectionOffer.fromJson({
        ...source.toJson(),
        'id': '44444444-4444-4444-8444-$suffix',
        'request_id': requestId ?? '33333333-3333-4333-8333-$suffix',
        'provider_id': provider,
        'summary': 'Shared inspection summary for ${status.wireName}.',
        'created_at': source.createdAt.subtract(age).toIso8601String(),
        'updated_at': updated.subtract(age).toIso8601String(),
        'expires_at': source.expiresAt.subtract(age).toIso8601String(),
        'reservation_until': source.reservationUntil
            ?.subtract(age)
            .toIso8601String(),
      });
    }

    Finder card(InspectionOffer offer) => _key('dispatch-offer-${offer.id}');

    testWidgets('keeps live offers and visits first', (tester) async {
      final pending = row(InspectionOfferStatus.pending);
      final reserved = row(InspectionOfferStatus.reserved);
      final expired = row(InspectionOfferStatus.expired, daysAgo: 1);
      final accepted = row(InspectionOfferStatus.accepted, daysAgo: 2);
      final declined = row(InspectionOfferStatus.declined, daysAgo: 3);
      final lost = row(InspectionOfferStatus.lost, daysAgo: 3);
      final visit = InspectionVisit(
        id: _visitId,
        requestId: accepted.requestId,
        offerId: accepted.id,
        providerId: accepted.providerId,
        providerName: accepted.providerName,
        customerId: 'demo-customer',
        status: InspectionVisitStatus.confirmed,
        fee: accepted.fee,
        claimToken: _claimId,
        city: accepted.city,
        address: 'Private confirmed visit address',
        description: 'Private confirmed visit details',
        createdAt: accepted.updatedAt,
        updatedAt: accepted.updatedAt,
      );
      await _pump(
        tester,
        provider: true,
        snapshot: InspectionDispatchState(
          serverTime: _now,
          offers: [declined, pending, lost, accepted, reserved, expired],
          visits: [visit],
        ),
      );
      final scroll = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      var previousTop = double.negativeInfinity;
      Future<void> expectNext(Finder finder) async {
        await _visible(tester, finder);
        final top = scroll.position.pixels + tester.getTopLeft(finder).dy;
        expect(top, greaterThan(previousTop), reason: finder.toString());
        previousTop = top;
      }

      for (final offer in [pending, reserved]) {
        await expectNext(card(offer));
        final respond = _key('dispatch-respond-${offer.id}');
        if (offer == pending) {
          expect(tester.widget<AppButton>(respond).onPressed, isNotNull);
        } else {
          expect(respond, findsNothing);
          expect(find.text('dispatch.waiting_customer'.tr()), findsOneWidget);
        }
        final reject = _key('dispatch-reject-${offer.id}');
        expect(tester.widget<TextButton>(reject).onPressed, isNotNull);
      }
      await expectNext(_key('dispatch-visit-$_visitId'));
      expect(find.text(visit.address!), findsOneWidget);
      expect(find.text(visit.description!), findsOneWidget);
      expect(find.text('dispatch.cancel'.tr()), findsOneWidget);

      await expectNext(find.text('dispatch.offer_history'.tr()));
      final money = NumberFormat.currency(locale: 'en', name: 'EGP');
      final sent = DateFormat.yMMMd('en').add_jm();
      for (final offer in [expired, accepted, lost, declined]) {
        await expectNext(card(offer));
        final details = tester.widgetList<Text>(
          find.descendant(of: card(offer), matching: find.byType(Text)),
        );
        final amount = money.format(offer.fee.feeMinor / 100);
        final date = sent.format(offer.createdAt.toLocal());
        expect(
          details.map((text) => text.data),
          unorderedEquals([
            offer.type.labelKey.tr(),
            'dispatch.distance_short'.tr(namedArgs: {'distance': '1.2'}),
            offer.summary,
            offer.city,
            'dispatch.status.${offer.status.wireName}'.tr(),
            'dispatch.offer_fee'.tr(namedArgs: {'amount': amount}),
            'dispatch.offered_at'.tr(namedArgs: {'date': date}),
          ]),
        );
        expect(
          find.descendant(
            of: card(offer),
            matching: find.bySubtype<ButtonStyleButton>(),
          ),
          findsNothing,
        );
      }
    });

    testWidgets('keeps expired and accepted offers', (tester) async {
      final expired = row(InspectionOfferStatus.expired, daysAgo: 1);
      final accepted = row(InspectionOfferStatus.accepted);
      final snapshot = InspectionDispatchState(
        serverTime: _now,
        offers: [expired, accepted],
      );
      final app = await _pump(
        tester,
        provider: true,
        locale: const Locale('ar'),
        size: const Size(320, 700),
        scale: 2,
        brightness: Brightness.dark,
        snapshot: snapshot,
      );
      Future<void> openRequest(String id) async {
        await tester.binding.handlePushRoute(
          '${AppRoutes.inspectionDispatch}?requestId=$id',
        );
        await tester.pumpAndSettle();
      }

      await openRequest(expired.requestId);
      final cubit = _cubit(tester);
      expect(cubit.focusUnavailable, isFalse);
      expect(cubit.offerHistory, [expired]);
      await _visible(tester, card(expired));
      expect(find.text('dispatch.status.expired'.tr()), findsOneWidget);
      expect(find.text('dispatch.empty_offers'.tr()), findsNothing);
      expect(card(accepted), findsNothing);

      // A deadline refresh would replace the records with this empty snapshot.
      app.repository.value = InspectionDispatchState(serverTime: _now);
      await _tap(tester, _key('dispatch-show-all'));
      await tester.pump(const Duration(minutes: 3));
      expect(cubit.state.snapshot, same(snapshot));
      expect(cubit.offerHistory, [accepted, expired]);
      for (final offer in [accepted, expired]) {
        await _visible(tester, card(offer));
        expect(
          find.text('dispatch.status.${offer.status.wireName}'.tr()),
          findsOneWidget,
        );
      }
      expect(app.repository.advances, 0);
      expect(app.repository.availabilityReports, 0);
      expect(tester.takeException(), isNull);

      app.repository.value = snapshot;
      await openRequest(_requestId);
      expect(_cubit(tester).offerHistory, isEmpty);
      await _visible(tester, find.text('dispatch.focus_unavailable'.tr()));
      await _visible(tester, find.text('dispatch.empty_offers'.tr()));
      expect(find.text('dispatch.offer_history'.tr()), findsNothing);
    });

    for (final provider in [false, true]) {
      testWidgets('isolates history, provider=$provider', (tester) async {
        final actor = provider ? 'demo-provider' : 'demo-customer';
        final request = InspectionRequest.fromJson({
          ..._request(InspectionRequestStatus.cancelled).toJson(),
          'customer_id': actor,
        });
        final own = row(InspectionOfferStatus.accepted, provider: actor);
        final other = row(
          InspectionOfferStatus.declined,
          provider: 'demo-other',
          requestId: request.id,
        );
        await _pump(
          tester,
          provider: provider,
          size: const Size(390, 2400),
          snapshot: InspectionDispatchState(
            serverTime: _now,
            requests: [request],
            offers: [other, own],
          ),
        );
        expect(_cubit(tester).state.fresh, isTrue);
        expect(_cubit(tester).offerHistory, provider ? [own] : isEmpty);
        expect(card(other), findsNothing);
        final visible = provider ? findsOneWidget : findsNothing;
        expect(card(own), visible);
        expect(find.text('dispatch.offer_history'.tr()), visible);
      });
    }
  });

  for (final locale in [const Locale('en'), const Locale('ar')]) {
    testWidgets(
      'incoming offer shows straight-line distance in its header, not private details: $locale',
      (tester) async {
        final rtl = locale.languageCode == 'ar';
        final offer = _offer(
          status: InspectionOfferStatus.pending,
          distanceKm: rtl ? 0 : 1.2,
        );
        await _pump(
          tester,
          provider: true,
          locale: locale,
          size: const Size(320, 700),
          scale: 2,
          brightness: rtl ? Brightness.dark : Brightness.light,
          snapshot: InspectionDispatchState(serverTime: _now, offers: [offer]),
        );
        final card = _key('dispatch-offer-$_offerId');
        await _visible(tester, card);
        final args = {
          'distance': NumberFormat.decimalPattern(locale.languageCode)
              .format(offer.distanceKm),
        };
        final distance = find.descendant(
          of: card,
          matching: find.text('dispatch.distance_short'.tr(namedArgs: args)),
        );
        final category = find.descendant(
          of: card,
          matching: find.text(offer.type.labelKey.tr()),
        );
        expect(distance, findsOneWidget);
        final d = tester.getRect(distance), c = tester.getRect(category);
        expect(d.top, closeTo(c.top, 1));
        expect(rtl ? d.right < c.left : d.left > c.right, isTrue);
        final fullLabel = 'dispatch.distance'.tr(namedArgs: args);
        expect(tester.widget<Text>(distance).semanticsLabel, fullLabel);
        expect(find.text(fullLabel), findsNothing);
        expect(
          find.descendant(of: card, matching: find.text(offer.city)),
          findsOneWidget,
        );
        expect(
          find.text(_request(InspectionRequestStatus.searching).address),
          findsNothing,
        );
        expect(
          find.text(_request(InspectionRequestStatus.searching).description),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'confirmed provider sees approved visit details but no location point',
    (tester) async {
      final request = _request(InspectionRequestStatus.confirmed);
      await _pump(
        tester,
        provider: true,
        snapshot: InspectionDispatchState(
          serverTime: _now,
          visits: [
            InspectionVisit(
              id: _visitId,
              requestId: _requestId,
              offerId: _offerId,
              customerId: 'demo-customer',
              providerId: 'demo-provider',
              providerName: 'Sample inspection technician',
              status: InspectionVisitStatus.confirmed,
              fee: _fee,
              claimToken: _claimId,
              city: request.city,
              address: request.address,
              description: request.description,
              createdAt: _now,
              updatedAt: _now,
            ),
          ],
        ),
      );
      await _visible(tester, find.text(request.address));
      expect(find.text(request.address), findsOneWidget);
      expect(find.text('30.0444'), findsNothing);
    },
  );

  for (final provider in [false, true]) {
    for (final locale in [const Locale('en'), const Locale('ar')]) {
      testWidgets(
        'dispatch fits ${locale.languageCode}, provider=$provider, narrow dark enlarged text',
        (tester) async {
          await _pump(
            tester,
            provider: provider,
            demo: !provider,
            locale: locale,
            size: const Size(320, 700),
            scale: 2,
            brightness: Brightness.dark,
          );
          if (provider) {
            await _visible(tester, _key('dispatch-offline'));
          } else {
            await _fillDraft(tester);
            tester.view.viewInsets = const FakeViewPadding(bottom: 240);
            await tester.pumpAndSettle();
            await _visible(tester, _key('dispatch-submit'));
          }
          expect(tester.takeException(), isNull);
          expect(
            Directionality.of(tester.element(find.byType(Scaffold).last)),
            locale.languageCode == 'ar' ? TextDirection.rtl : TextDirection.ltr,
          );
        },
      );
      testWidgets(
        'dispatch fits ${locale.languageCode}, provider=$provider, desktop',
        (tester) async {
          await _pump(
            tester,
            provider: provider,
            demo: !provider,
            locale: locale,
            size: const Size(1200, 900),
          );
          if (provider) {
            await _visible(tester, _key('dispatch-offline'));
          } else {
            await _fillDraft(tester);
            await _visible(tester, _key('dispatch-submit'));
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('guided sample action is absent and rejected in live mode', (
    tester,
  ) async {
    final app = await _pump(tester);
    await _fillDraft(tester);
    expect(_key('dispatch-sample-search'), findsNothing);
    await _cubit(tester).submitForm(
      applianceId: maintenanceUiApplianceId,
      summary: 'Washer does not drain.',
      description: 'Private notes about the washer.',
      city: 'Cairo',
      address: 'Private apartment 42',
      latitude: '30.0444',
      longitude: '31.2357',
      locationConsent: true,
      disclosureConsent: true,
      sampleResponse: true,
    );
    expect(app.repository.sampleActivations, 0);
    expect(app.repository.drafts, isEmpty);
  });

  testWidgets(
    'guided sample validates consent and Cairo before any activation',
    (tester) async {
      final app = await _pump(tester, demo: true);
      await _fillDraft(tester);
      await _sampleSubmit(tester);
      expect(app.repository.sampleActivations, 0);
      expect(_cubit(tester).state.error, 'dispatch.errors.consent');
      await _type(tester, 'dispatch-city', 'Giza');
      await _tap(tester, _key('dispatch-location-consent'));
      await _tap(tester, _key('dispatch-disclosure-consent'));
      await _sampleSubmit(tester);
      expect(_cubit(tester).state.error, 'dispatch.errors.sample_city');
      expect(app.repository.sampleActivations, 0);
      expect(app.repository.drafts, isEmpty);
    },
  );

  for (final uncertain in [false, true]) {
    testWidgets(
      'guided activation failure retains unsent draft, uncertain=$uncertain',
      (tester) async {
        final app = await _pump(tester, demo: true);
        await _fillDraft(tester);
        await _tap(tester, _key('dispatch-location-consent'));
        await _tap(tester, _key('dispatch-disclosure-consent'));
        final id = _cubit(tester).state.draftId;
        app.repository.activationFailure = ServerFailure(
          uncertain
              ? 'dispatch.errors.uncertain'
              : 'dispatch.errors.ineligible',
        );
        await _sampleSubmit(tester);
        expect(app.repository.sampleActivations, 1);
        expect(app.repository.drafts, isEmpty);
        expect(app.repository.sampleResponses, 0);
        expect(_cubit(tester).state.draftId, id);
        if (uncertain) {
          await _tap(tester, find.text('dispatch.retry'.tr()));
          expect(_cubit(tester).state.uncertain, isFalse);
          expect(_cubit(tester).state.draftId, id);
          expect(app.repository.drafts, isEmpty);
        }
      },
    );
  }

  testWidgets(
    'simulation failure cannot reopen a submitted draft or resubmit it',
    (tester) async {
      final app = await _pump(tester, demo: true);
      await _fillDraft(tester);
      await _tap(tester, _key('dispatch-location-consent'));
      await _tap(tester, _key('dispatch-disclosure-consent'));
      app.repository.simulationFailure = const ServerFailure(
        'dispatch.errors.no_match',
      );
      await _sampleSubmit(tester);
      final cubit = _cubit(tester);
      expect(cubit.state.draftId, isNull);
      expect(cubit.state.hasActiveSearch, isTrue);
      expect(app.repository.drafts, hasLength(1));
      expect(app.repository.approvals, 0);
      app.repository.simulationFailure = null;
      await cubit.load();
      await tester.pumpAndSettle();
      final request = cubit.customerRequests.single;
      await _tap(tester, _key('dispatch-simulate-${request.id}'));
      expect(
        cubit.customerRequests.single.status,
        InspectionRequestStatus.awaitingFee,
      );
      expect(app.repository.drafts, hasLength(1));
      expect(app.repository.approvals, 0);
    },
  );

  testWidgets('sign out during guided activation stops the remaining actions', (
    tester,
  ) async {
    final app = await _pump(tester, demo: true);
    await _fillDraft(tester);
    await _tap(tester, _key('dispatch-location-consent'));
    await _tap(tester, _key('dispatch-disclosure-consent'));
    final cubit = _cubit(tester);
    app.repository.activationGate = Completer();
    await _sampleSubmit(tester, settle: false);
    expect(app.repository.sampleActivations, 1);
    await app.auth.logout();
    await tester.pumpAndSettle();
    app.repository.activationGate!.complete(right(app.repository.value));
    await tester.pumpAndSettle();
    expect(cubit.active, isFalse);
    expect(app.repository.drafts, isEmpty);
    expect(app.repository.sampleResponses, 0);
  });

  testWidgets(
    'real guided sample recovers from wave-one no match without booking',
    (tester) async {
      final cubit = await _pumpReal(tester);
      final seeded = cubit.customerRequests.single;
      final seededVisit = cubit.visitFor(seeded)!;
      expect(seeded.status, InspectionRequestStatus.confirmed);
      expect(seededVisit.providerId, 'demo-ac-two');
      expect(_key('dispatch-visit-${seededVisit.id}'), findsOneWidget);
      final seededOffer = cubit.state.snapshot!.offers.single;
      final appliance = cubit.state.appliances.firstWhere(
        (row) => row.type == ApplianceType.airConditioner,
      );
      await _fillDraft(tester, label: appliance.label);
      final firstDraftId = cubit.state.draftId!;
      await _tap(tester, _key('dispatch-location-consent'));
      await _tap(tester, _key('dispatch-disclosure-consent'));
      await _tap(tester, _key('dispatch-submit'));
      final failed = cubit.customerRequests.singleWhere(
        (request) => request.id == firstDraftId,
      );
      expect(failed.status, InspectionRequestStatus.noMatch);
      expect(failed.wave, 1);
      expect(cubit.state.snapshot!.offers, [seededOffer]);
      await _fillDraft(tester, label: appliance.label);
      await _tap(tester, _key('dispatch-location-consent'));
      await _tap(tester, _key('dispatch-disclosure-consent'));
      await _sampleSubmit(tester);
      final current = cubit.customerRequests.first;
      expect(current.id, isNot(failed.id));
      expect(current.status, InspectionRequestStatus.awaitingFee);
      expect(cubit.customerRequests.skip(1), [failed, seeded]);
      expect(cubit.state.snapshot!.visits, [seededVisit]);
      expect(
        tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position
            .pixels,
        0,
      );
      expect(
        tester.getTopLeft(_key('dispatch-request-${current.id}')).dy,
        lessThan(tester.view.physicalSize.height),
      );
      await _tap(tester, _key('dispatch-approve-${current.id}'));
      await _tap(tester, _key('maintenance-confirm-accept'));
      final visit = cubit.visitFor(current)!;
      expect(visit.status, InspectionVisitStatus.confirmed);
      expect(visit.providerId, 'demo-ac-one');
      expect(
        cubit.state.snapshot!.visits,
        unorderedEquals([seededVisit, visit]),
      );
    },
  );

  testWidgets(
    'default shared demo completes provisional response, fee approval and cancellation',
    (tester) async {
      final cubit = await _pumpReal(tester);
      expect(cubit.isDemo, isTrue);
      expect(cubit.state.appliances, hasLength(4));
      final seededVisit = cubit.state.snapshot!.visits.single;
      final appliance = cubit.state.appliances.firstWhere(
        (row) => row.type == ApplianceType.washingMachine,
      );
      await _fillDraft(tester, label: appliance.label);
      final draftId = cubit.state.draftId!;
      await _tap(tester, _key('dispatch-enable-samples'));
      await _tap(tester, _key('maintenance-confirm-accept'));
      await _tap(tester, _key('dispatch-location-consent'));
      await _tap(tester, _key('dispatch-disclosure-consent'));
      await _tap(tester, _key('dispatch-submit'));
      InspectionRequest current() => cubit.customerRequests.singleWhere(
        (request) => request.id == draftId,
      );
      var request = current();
      expect(request.status, InspectionRequestStatus.searching);
      await _tap(tester, _key('dispatch-simulate-${request.id}'));
      request = current();
      expect(request.status, InspectionRequestStatus.awaitingFee);
      expect(cubit.candidateFor(request)!.providerId, 'demo-washer-two');
      expect(cubit.state.snapshot!.visits, [seededVisit]);
      await _tap(tester, _key('dispatch-approve-${request.id}'));
      await _tap(tester, _key('maintenance-confirm-accept'));
      expect(cubit.visitFor(request)!.status, InspectionVisitStatus.confirmed);
      await _tap(tester, _key('dispatch-cancel-${request.id}'));
      await _tap(tester, _key('maintenance-confirm-accept'));
      final cancelled = cubit.visitFor(request)!;
      expect(cancelled.status, InspectionVisitStatus.cancelled);
      expect(
        cubit.state.snapshot!.visits,
        unorderedEquals([seededVisit, cancelled]),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'AC Two can read the seeded visit and offer receipt while offline',
    (tester) async {
      final cubit = await _pumpReal(tester, email: 'ac2@salahly.demo');
      final visit = cubit.providerVisits.single;
      expect(visit.fee.isSample, isTrue);
      expect(cubit.state.snapshot!.presence, isNull);
      expect(cubit.incomingOffers, isEmpty);
      await _visible(tester, _key('dispatch-visit-${visit.id}'));
      expect(find.text(visit.address!), findsOneWidget);
      await _tap(
        tester,
        find.byKey(PageStorageKey('dispatch-events-${visit.requestId}')),
      );
      expect(find.text('dispatch.event.offer_sent'.tr()), findsOneWidget);
      expect(find.text('dispatch.event.visit_confirmed'.tr()), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  test('dispatch translations have matching keys and placeholders', () {
    final en = jsonDecode(
      File('assets/translations/en.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final ar = jsonDecode(
      File('assets/translations/ar.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    Map<String, String> flatten(
      Map<String, dynamic> map, [
      String prefix = '',
    ]) => {
      for (final entry in map.entries)
        if (entry.value is Map<String, dynamic>)
          ...flatten(
            entry.value as Map<String, dynamic>,
            '$prefix${entry.key}.',
          )
        else
          '$prefix${entry.key}': entry.value as String,
    };
    final english = flatten(en['dispatch'] as Map<String, dynamic>);
    final arabic = flatten(ar['dispatch'] as Map<String, dynamic>);
    expect(arabic.keys.toSet(), english.keys.toSet());
    for (final key in english.keys) {
      Set<String> args(String text) =>
          RegExp(r'\{[^}]+\}')
              .allMatches(text)
              .map((match) => match.group(0)!)
              .toSet();
      expect(args(arabic[key]!), args(english[key]!), reason: key);
    }
  });
}
