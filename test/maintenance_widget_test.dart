import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart' hide State;
import 'package:salahly/src/app.dart';
import 'package:salahly/src/data/models/auth_session.dart';
import 'package:salahly/src/data/models/maintenance.dart';
import 'package:salahly/src/data/models/user_model.dart';
import 'package:salahly/src/data/repositories/demo_auth_repository.dart';
import 'package:salahly/src/data/repositories/maintenance_repository.dart';
import 'package:salahly/src/routing/app_routes.dart';
import 'package:salahly/src/shared/widgets/app_button.dart';
import 'package:salahly/src/shared/wrappers/state_wrapper.dart';
import 'package:salahly/src/ui/appliances/customer_appliances_cubit.dart';
import 'package:salahly/src/ui/appliances/customer_appliances_page.dart';
import 'package:salahly/src/ui/auth/bloc/session_bloc.dart';
import 'package:salahly/src/ui/maintenance/maintenance_widgets.dart';
import 'package:salahly/src/ui/marketplace/marketplace_widgets.dart';
import 'package:salahly/src/ui/provider/pricing/provider_pricing_cubit.dart';
import 'package:salahly/src/ui/provider/pricing/provider_pricing_page.dart';
import 'package:salahly/src/ui/provider/pricing/provider_pricing_widgets.dart';
import 'package:salahly/src/ui/provider/provider_onboarding_page.dart';
import 'package:salahly/src/utils/failure.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'maintenance_ui_fakes.dart';

class _Translations extends AssetLoader {
  const _Translations();
  @override
  Future<Map<String, dynamic>> load(String path, Locale locale) async =>
      jsonDecode(File('$path/${locale.languageCode}.json').readAsStringSync())
          as Map<String, dynamic>;
}

Finder _key(String key) => find.byKey(ValueKey(key));
Finder _field(String key) =>
    find.descendant(of: _key(key), matching: find.byType(TextFormField));

Future<MaintenanceUiRepository> _pumpApp(
  WidgetTester tester, {
  DemoAuthRepository? auth,
  MaintenanceUiRepository? repository,
  bool provider = false,
  bool guest = false,
  String? initialLocation,
  Locale locale = const Locale('en'),
  Size size = const Size(390, 844),
  Brightness brightness = Brightness.light,
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.platformBrightnessTestValue = brightness;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetViewInsets);
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  final account = auth ?? DemoAuthRepository();
  if (!guest) {
    await account.login(
      email: provider
          ? DemoAuthRepository.providerEmail
          : DemoAuthRepository.customerEmail,
      password: DemoAuthRepository.demoPassword,
    );
  }
  final maintenance = repository ?? MaintenanceUiRepository(account);
  await tester.pumpWidget(
    EasyLocalization(
      supportedLocales: const [Locale('en'), Locale('ar')],
      path: 'assets/translations',
      startLocale: locale,
      fallbackLocale: const Locale('en'),
      saveLocale: false,
      assetLoader: const _Translations(),
      child: StateWrapper(
        authRepository: account,
        child: RepositoryProvider<MaintenanceRepository>.value(
          value: maintenance,
          child: App(
            initialLocation:
                initialLocation ??
                (provider
                    ? AppRoutes.providerPricing
                    : AppRoutes.customerAppliances),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await maintenance.dispose();
  });
  return maintenance;
}

Future<void> _visible(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isEmpty) {
    final scrollable = find.byType(Scrollable).first;
    tester.state<ScrollableState>(scrollable).position.jumpTo(0);
    await tester.pump();
    if (finder.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        finder,
        240,
        scrollable: scrollable,
        maxScrolls: 80,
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
  ScaffoldMessenger.maybeOf(tester.element(finder))?.removeCurrentSnackBar();
  await tester.pump();
  await tester.tap(finder);
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

Future<void> _type(WidgetTester tester, String key, String value) async {
  await _visible(tester, _field(key));
  await tester.enterText(_field(key), value);
  await tester.pumpAndSettle();
}

CustomerAppliancesCubit _appliances(WidgetTester tester) => tester
    .element(find.byType(RefreshIndicator).first)
    .read<CustomerAppliancesCubit>();
ProviderPricingCubit _pricing(WidgetTester tester) => tester
    .element(find.byType(RefreshIndicator).first)
    .read<ProviderPricingCubit>();

Future<void> _newRates(WidgetTester tester, {String fee = '125.50'}) async {
  await _tap(tester, _key('maintenance-add-rate'));
  await _type(tester, 'maintenance-inspection-fee', fee);
  await _type(
    tester,
    'maintenance-inclusions',
    'Synthetic inspection and written findings.',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'customer saves blank dates and archives only after explicit confirmation',
    (tester) async {
      final repository = await _pumpApp(tester);
      expect(find.byType(CustomerAppliancesPage), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      expect(
        find.text('maintenance.appliances.empty_title'.tr()),
        findsOneWidget,
      );
      await _tap(tester, _key('maintenance-add-appliance'));
      await _tap(tester, _key('maintenance-save-appliance'));
      expect(repository.applianceDrafts, isEmpty);
      expect(
        _appliances(tester).state.errorMessage,
        'maintenance.errors.appliance',
      );
      await _type(
        tester,
        'maintenance-appliance-label',
        'Synthetic laundry washer',
      );
      await _tap(tester, _key('maintenance-installed-pick'));
      expect(find.byType(DatePickerDialog), findsOneWidget);
      final dialog = find.byType(DatePickerDialog);
      final cancel = MaterialLocalizations.of(tester.element(dialog))
          .cancelButtonLabel;
      await _tap(
        tester,
        find.descendant(of: dialog, matching: find.text(cancel)),
      );
      expect(_appliances(tester).state.draft!.installedOn, isNull);
      expect(_appliances(tester).state.draft!.lastServicedOn, isNull);
      await _tap(tester, _key('maintenance-save-appliance'));
      final saved = repository.items.single;
      expect(repository.applianceDrafts.single.installedOn, isNull);
      expect(repository.applianceDrafts.single.lastServicedOn, isNull);
      expect(saved.brand, isNull);
      expect(saved.model, isNull);
      expect(find.text('maintenance.appliances.saved'.tr()), findsOneWidget);
      await _visible(tester, _key('maintenance-appliance-${saved.id}'));
      expect(
        find.text(
          'maintenance.appliances.installed_value'.tr(
            namedArgs: {'date': 'maintenance.unknown_date'.tr()},
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          'maintenance.appliances.serviced_value'.tr(
            namedArgs: {'date': 'maintenance.unknown_date'.tr()},
          ),
        ),
        findsOneWidget,
      );
      await _tap(tester, _key('maintenance-archive-appliance-${saved.id}'));
      expect(
        find.text('maintenance.appliances.archive_body'.tr()),
        findsOneWidget,
      );
      await _tap(tester, _key('maintenance-confirm-cancel'));
      expect(repository.archives, isEmpty);
      await _tap(tester, _key('maintenance-archive-appliance-${saved.id}'));
      await _tap(tester, _key('maintenance-confirm-accept'));
      expect(repository.archives.single.id, saved.id);
      expect(repository.items.single.archivedAt, isNotNull);
      expect(_appliances(tester).state.appliances, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'editing clears known dates without manufacturing replacement dates',
    (tester) async {
      final auth = DemoAuthRepository();
      final repository = MaintenanceUiRepository(auth)
        ..items = [
          maintenanceUiAppliance(
            installedOn: DateTime.utc(2020, 2, 3),
            lastServicedOn: DateTime.utc(2024, 7, 8),
          ),
        ];
      await _pumpApp(tester, auth: auth, repository: repository);
      await _tap(
        tester,
        _key('maintenance-edit-appliance-$maintenanceUiApplianceId'),
      );
      await _tap(tester, _key('maintenance-installed-clear'));
      await _tap(tester, _key('maintenance-serviced-clear'));
      expect(_appliances(tester).state.draft!.installedOn, isNull);
      expect(_appliances(tester).state.draft!.lastServicedOn, isNull);
      await _tap(tester, _key('maintenance-save-appliance'));
      expect(repository.applianceDrafts.single.expectedRevision, 1);
      expect(repository.items.single.installedOn, isNull);
      expect(repository.items.single.lastServicedOn, isNull);
      expect(repository.items.single.label, 'Synthetic kitchen washer');
    },
  );

  testWidgets(
    'dirty Back retains edits on cancel, discards locally, then returns home',
    (tester) async {
      final repository = await _pumpApp(tester);
      await _tap(tester, _key('maintenance-add-appliance'));
      await _type(
        tester,
        'maintenance-appliance-label',
        'Unsaved private name',
      );
      await _tap(tester, find.byType(BackButton).first);
      expect(find.text('maintenance.discard_title'.tr()), findsOneWidget);
      await _tap(tester, _key('maintenance-confirm-cancel'));
      expect(_appliances(tester).state.draft!.label, 'Unsaved private name');
      await _tap(tester, find.byType(BackButton).first);
      await _tap(tester, _key('maintenance-confirm-accept'));
      expect(_appliances(tester).state.draft, isNull);
      expect(repository.applianceDrafts, isEmpty);
      await _tap(tester, find.byType(BackButton).first);
      expect(find.byType(CustomerAppliancesPage), findsNothing);
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final provider in [false, true]) {
    testWidgets(
      'central route guards reject the other role, provider=$provider',
      (tester) async {
        final repository = await _pumpApp(
          tester,
          provider: provider,
          initialLocation: provider
              ? AppRoutes.customerAppliances
              : AppRoutes.providerPricing,
        );
        expect(find.byType(CustomerAppliancesPage), findsNothing);
        expect(find.byType(ProviderPricingPage), findsNothing);
        expect(repository.catalogLoads, 0);
        expect(repository.applianceLoads, 0);
        expect(repository.profileLoads, 0);
      },
    );
    testWidgets('guest cannot read maintenance routes, provider=$provider', (
      tester,
    ) async {
      final repository = await _pumpApp(
        tester,
        provider: provider,
        guest: true,
      );
      expect(find.byType(CustomerAppliancesPage), findsNothing);
      expect(find.byType(ProviderPricingPage), findsNothing);
      expect(repository.catalogLoads, 0);
    });
  }

  testWidgets(
    'load failure is retryable and failed refresh retains owned rows',
    (tester) async {
      final auth = DemoAuthRepository();
      final repository = MaintenanceUiRepository(auth)
        ..readFailure = const NetworkFailure('errors.network');
      await _pumpApp(tester, auth: auth, repository: repository);
      expect(_appliances(tester).state.loaded, isFalse);
      repository.readFailure = null;
      repository.items = [maintenanceUiAppliance()];
      await _tap(tester, _key('maintenance-retry-load'));
      expect(repository.applianceLoads, 2);
      final before = _appliances(tester).state.appliances;
      repository.readFailure = const NetworkFailure('errors.network');
      await _tap(tester, find.byIcon(Icons.refresh_rounded));
      expect(_appliances(tester).state.appliances, same(before));
      await _visible(
        tester,
        _key('maintenance-appliance-$maintenanceUiApplianceId'),
      );
      expect(find.text('Synthetic kitchen washer'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'unknown save freezes inputs and Back; retry keeps the original action',
    (tester) async {
      final auth = DemoAuthRepository();
      final repository = MaintenanceUiRepository(auth)
        ..applianceSaveFailure = const ServerFailure(
          'maintenance.errors.uncertain',
        );
      await _pumpApp(tester, auth: auth, repository: repository);
      await _tap(tester, _key('maintenance-add-appliance'));
      await _type(
        tester,
        'maintenance-appliance-label',
        'Original frozen washer',
      );
      await _tap(tester, _key('maintenance-save-appliance'));
      final original = repository.applianceDrafts.single;
      await _visible(tester, _field('maintenance-appliance-label'));
      expect(
        tester
            .widget<TextFormField>(_field('maintenance-appliance-label'))
            .enabled,
        isFalse,
      );
      expect(find.text('maintenance.appliances.saved'.tr()), findsNothing);
      await _tap(tester, find.byType(BackButton).first);
      expect(find.byType(CustomerAppliancesPage), findsOneWidget);
      repository.retryFailure = const NetworkFailure('errors.network');
      await _tap(tester, _key('maintenance-retry-original'));
      expect(_appliances(tester).state.uncertain, isTrue);
      expect(_appliances(tester).state.draft, same(original));
      repository.retryFailure = null;
      await _tap(tester, _key('maintenance-retry-original'));
      expect(repository.retryActions, [same(original), same(original)]);
      expect(repository.applianceDrafts, hasLength(1));
      expect(repository.applianceLoads, 2);
      expect(repository.items.single.id, original.id);
      expect(_appliances(tester).state.draft, isNull);
      expect(_appliances(tester).state.uncertain, isFalse);
    },
  );

  testWidgets(
    'reopened pending mutation prevents a new draft and reloads only after retry',
    (tester) async {
      final auth = DemoAuthRepository();
      final original = ApplianceDraft.create().copyWith(
        label: 'Retained original appliance',
      );
      final repository = MaintenanceUiRepository(auth)
        ..retainAppliance(original);
      await _pumpApp(tester, auth: auth, repository: repository);
      expect(_appliances(tester).state.canAdd, isFalse);
      expect(
        tester.widget<AppButton>(_key('maintenance-add-appliance')).onPressed,
        isNull,
      );
      await _tap(tester, _key('maintenance-retry-original'));
      expect(repository.applianceDrafts, isEmpty);
      expect(repository.retryActions.single, same(original));
      expect(repository.items.single.id, original.id);
      expect(_appliances(tester).state.canAdd, isTrue);
    },
  );

  testWidgets(
    'confirmed retry with failed canonical reload keeps the original editor locked',
    (tester) async {
      final auth = DemoAuthRepository();
      final repository = MaintenanceUiRepository(auth)
        ..applianceSaveFailure = const ServerFailure(
          'maintenance.errors.uncertain',
        );
      await _pumpApp(tester, auth: auth, repository: repository);
      await _tap(tester, _key('maintenance-add-appliance'));
      await _type(
        tester,
        'maintenance-appliance-label',
        'Needs canonical reload',
      );
      await _tap(tester, _key('maintenance-save-appliance'));
      repository.readFailure = const NetworkFailure('errors.network');
      await _tap(tester, _key('maintenance-retry-original'));
      expect(_appliances(tester).state.uncertain, isFalse);
      expect(_appliances(tester).state.reloadRequired, isTrue);
      expect(_appliances(tester).state.canSave, isFalse);
      expect(_appliances(tester).state.draft!.label, 'Needs canonical reload');
      repository.readFailure = null;
      await _tap(tester, _key('maintenance-retry-load'));
      await _tap(tester, _key('maintenance-confirm-accept'));
      expect(_appliances(tester).state.draft, isNull);
      expect(repository.applianceDrafts, hasLength(1));
      expect(repository.retryActions, hasLength(1));
    },
  );

  testWidgets(
    'conflict requires explicit reload and discard rather than an overwrite',
    (tester) async {
      final auth = DemoAuthRepository();
      final repository = MaintenanceUiRepository(auth)
        ..items = [maintenanceUiAppliance()]
        ..applianceSaveFailure = const ServerFailure(
          'maintenance.errors.conflict',
        );
      await _pumpApp(tester, auth: auth, repository: repository);
      await _tap(
        tester,
        _key('maintenance-edit-appliance-$maintenanceUiApplianceId'),
      );
      await _type(
        tester,
        'maintenance-appliance-label',
        'Conflicting local edit',
      );
      await _tap(tester, _key('maintenance-save-appliance'));
      expect(_appliances(tester).state.reloadRequired, isTrue);
      expect(_appliances(tester).state.canSave, isFalse);
      repository.items = [
        maintenanceUiAppliance(label: 'Newer saved revision', revision: 2),
      ];
      await _tap(tester, _key('maintenance-retry-load'));
      await _tap(tester, _key('maintenance-confirm-cancel'));
      expect(_appliances(tester).state.draft!.label, 'Conflicting local edit');
      await _tap(tester, _key('maintenance-retry-load'));
      await _tap(tester, _key('maintenance-confirm-accept'));
      expect(_appliances(tester).state.draft, isNull);
      expect(_appliances(tester).state.appliances.single.revision, 2);
      expect(repository.applianceDrafts, hasLength(1));
      expect(find.text('maintenance.appliances.saved'.tr()), findsNothing);
    },
  );

  testWidgets(
    'pending provider can save a private draft, validates prices, and cannot publish',
    (tester) async {
      final auth = DemoAuthRepository();
      final repository = MaintenanceUiRepository(auth)..eligible = false;
      await _pumpApp(
        tester,
        auth: auth,
        repository: repository,
        provider: true,
      );
      expect(find.text('maintenance.pricing.ineligible'.tr()), findsOneWidget);
      await _newRates(tester, fee: '');
      await _tap(tester, _key('maintenance-save-rate'));
      expect(_pricing(tester).state.errorMessage, 'maintenance.errors.price');
      expect(repository.rateDrafts, isEmpty);
      await _type(tester, 'maintenance-inspection-fee', '0');
      await _tap(tester, _key('maintenance-save-rate'));
      expect(repository.rateDrafts, isEmpty);
      await _type(tester, 'maintenance-inspection-fee', '125.50');
      await _type(
        tester,
        'maintenance-washing_machine_drain_service-minimum',
        '200',
      );
      await _tap(tester, _key('maintenance-save-rate'));
      expect(_pricing(tester).state.errorMessage, 'maintenance.errors.scope');
      await _type(
        tester,
        'maintenance-washing_machine_drain_service-maximum',
        '100',
      );
      await _tap(tester, _key('maintenance-save-rate'));
      expect(repository.rateDrafts, isEmpty);
      await _type(
        tester,
        'maintenance-washing_machine_drain_service-maximum',
        '300.25',
      );
      await _tap(tester, _key('maintenance-save-rate'));
      final card = repository.cards.single;
      expect(card.inspectionFeeMinor, 12550);
      expect(card.scopeRates.single.minAmountMinor, 20000);
      expect(card.scopeRates.single.maxAmountMinor, 30025);
      expect(card.publishedVersion, isNull);
      expect(repository.publications, isEmpty);
      await _visible(tester, _key('maintenance-publish-rate-${card.id}'));
      expect(
        tester
            .widget<AppButton>(_key('maintenance-publish-rate-${card.id}'))
            .onPressed,
        isNull,
      );
      await _tap(tester, _key('maintenance-provider-setup'));
      expect(find.byType(ProviderOnboardingPage), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'uncertain private rate save freezes terms and retains its publication baseline',
    (tester) async {
      final auth = DemoAuthRepository();
      final initial = maintenanceUiCard(published: true);
      final repository = MaintenanceUiRepository(auth)
        ..cards = [initial]
        ..rateSaveFailure = const ServerFailure('maintenance.errors.uncertain');
      await _pumpApp(
        tester,
        auth: auth,
        repository: repository,
        provider: true,
      );
      await _tap(tester, _key('maintenance-edit-rate-$maintenanceUiCardId'));
      await _type(tester, 'maintenance-inspection-fee', '199.75');
      await _tap(tester, _key('maintenance-save-rate'));
      final original = repository.rateDrafts.single;
      expect(original.publishedVersion, initial.publishedVersion);
      expect(original.wasActive, isTrue);
      await _visible(tester, _field('maintenance-inclusions'));
      expect(
        tester.widget<TextFormField>(_field('maintenance-inclusions')).enabled,
        isFalse,
      );
      expect(find.text('maintenance.pricing.saved'.tr()), findsNothing);
      await _tap(tester, find.byType(BackButton).first);
      expect(_pricing(tester).state.draft, same(original));
      await _tap(tester, _key('maintenance-retry-original'));
      expect(repository.retryActions.single, same(original));
      expect(repository.rateDrafts, hasLength(1));
      expect(repository.cards.single.inspectionFeeMinor, 19975);
      expect(
        repository.cards.single.publishedVersion,
        initial.publishedVersion,
      );
      expect(_pricing(tester).state.draft, isNull);
      expect(_pricing(tester).state.uncertain, isFalse);
    },
  );

  testWidgets(
    'new type choice clears old ranges and existing card identity is immutable',
    (tester) async {
      final repository = await _pumpApp(tester, provider: true);
      await _newRates(tester);
      await _type(
        tester,
        'maintenance-washing_machine_drain_service-minimum',
        '200',
      );
      await _type(
        tester,
        'maintenance-washing_machine_drain_service-maximum',
        '300',
      );
      await _tap(tester, _key('maintenance-rate-type'));
      await _tap(
        tester,
        find.text(ApplianceType.airConditioner.labelKey.tr()).last,
      );
      expect(_pricing(tester).state.draft!.scopeRates, isEmpty);
      await _tap(tester, _key('maintenance-rate-city'));
      await _tap(tester, find.text('Giza').last);
      await _tap(tester, _key('maintenance-save-rate'));
      final card = repository.cards.single;
      expect(card.type, ApplianceType.airConditioner);
      expect(card.city, 'Giza');
      expect(card.scopeRates, isEmpty);
      await _tap(tester, _key('maintenance-edit-rate-${card.id}'));
      await _visible(tester, _key('maintenance-rate-type'));
      expect(
        tester
            .widget<DropdownButtonFormField<ApplianceType>>(
              _key('maintenance-rate-type'),
            )
            .onChanged,
        isNull,
      );
      expect(
        tester
            .widget<DropdownButtonFormField<String>>(
              _key('maintenance-rate-city'),
            )
            .onChanged,
        isNull,
      );
    },
  );

  testWidgets(
    'publication reviews exact fee and 30 days; later draft keeps the old snapshot',
    (tester) async {
      final auth = DemoAuthRepository();
      final repository = MaintenanceUiRepository(auth)
        ..cards = [maintenanceUiCard()];
      await _pumpApp(
        tester,
        auth: auth,
        repository: repository,
        provider: true,
      );
      final money = marketplaceMoney(
        tester.element(find.byType(RefreshIndicator)),
        12550,
      );
      await _tap(tester, _key('maintenance-publish-rate-$maintenanceUiCardId'));
      final dialog = find.byType(AlertDialog);
      expect(
        find.descendant(of: dialog, matching: find.text(money)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: dialog,
          matching: find.text('Synthetic inspection and written findings.'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: dialog,
          matching: find.text(
            'maintenance.pricing.valid_days'.tr(namedArgs: {'days': '30'}),
          ),
        ),
        findsOneWidget,
      );
      await _tap(tester, _key('maintenance-confirm-cancel'));
      expect(repository.publications, isEmpty);
      await _tap(tester, _key('maintenance-publish-rate-$maintenanceUiCardId'));
      await _tap(tester, _key('maintenance-confirm-accept'));
      expect(repository.publishedDays, 30);
      final published = repository.cards.single.publishedVersion!;
      await _tap(tester, _key('maintenance-edit-rate-$maintenanceUiCardId'));
      await _type(tester, 'maintenance-inspection-fee', '250.75');
      await _tap(tester, _key('maintenance-save-rate'));
      expect(repository.cards.single.inspectionFeeMinor, 25075);
      expect(repository.cards.single.publishedVersion, same(published));
      expect(repository.cards.single.hasUnpublishedChanges, isTrue);
      await _visible(
        tester,
        find.text('maintenance.pricing.unpublished_changes'.tr()),
      );
      await _visible(tester, _key('maintenance-published-${published.id}'));
      final snapshot = tester.widget<ProviderPublishedSnapshot>(
        find.byType(ProviderPublishedSnapshot),
      );
      expect(snapshot.version.inspectionFeeMinor, 12550);
      expect(
        find.descendant(
          of: _key('maintenance-published-${published.id}'),
          matching: find.text(money),
        ),
        findsOneWidget,
      );
      expect(repository.publications, hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'lost publication eligibility cannot publish but can withdraw an owned snapshot',
    (tester) async {
      final auth = DemoAuthRepository();
      final original = maintenanceUiCard(published: true);
      final repository = MaintenanceUiRepository(auth)
        ..eligible = false
        ..eligibleTypes = []
        ..areas = []
        ..cards = [original];
      await _pumpApp(
        tester,
        auth: auth,
        repository: repository,
        provider: true,
      );
      expect(_pricing(tester).state.canAdd, isFalse);
      await _visible(
        tester,
        _key('maintenance-publish-rate-$maintenanceUiCardId'),
      );
      expect(
        tester
            .widget<AppButton>(
              _key('maintenance-publish-rate-$maintenanceUiCardId'),
            )
            .onPressed,
        isNull,
      );
      await _tap(
        tester,
        _key('maintenance-withdraw-rate-$maintenanceUiCardId'),
      );
      await _tap(tester, _key('maintenance-confirm-accept'));
      expect(repository.cards.single.isActive, isFalse);
      expect(
        repository.cards.single.publishedVersion,
        original.publishedVersion,
      );
      expect(repository.publications, isEmpty);
      await _visible(tester, find.text('maintenance.pricing.withdrawn'.tr()));
      expect(find.text('maintenance.pricing.withdrawn'.tr()), findsOneWidget);
    },
  );

  testWidgets(
    'expired and withdrawn publications have distinct status labels',
    (tester) async {
      final auth = DemoAuthRepository();
      final repository = MaintenanceUiRepository(auth)
        ..cards = [
          maintenanceUiCard(published: true, expired: true),
          maintenanceUiCard(
            id: '33333333-3333-4333-8333-333333333333',
            published: true,
            active: false,
          ),
        ];
      await _pumpApp(
        tester,
        auth: auth,
        repository: repository,
        provider: true,
      );
      await _visible(tester, find.text('maintenance.pricing.expired'.tr()));
      expect(find.text('maintenance.pricing.expired'.tr()), findsOneWidget);
      await _visible(tester, find.text('maintenance.pricing.withdrawn'.tr()));
      expect(find.text('maintenance.pricing.withdrawn'.tr()), findsOneWidget);
    },
  );

  for (final withdraw in [false, true]) {
    testWidgets(
      'uncertain publication action retries its exact card, withdraw=$withdraw',
      (tester) async {
        final auth = DemoAuthRepository();
        final repository = MaintenanceUiRepository(auth)
          ..cards = [maintenanceUiCard(published: withdraw)];
        if (withdraw) {
          repository.withdrawFailure = const ServerFailure(
            'maintenance.errors.uncertain',
          );
        } else {
          repository.publishFailure = const ServerFailure(
            'maintenance.errors.uncertain',
          );
        }
        await _pumpApp(
          tester,
          auth: auth,
          repository: repository,
          provider: true,
        );
        await _tap(
          tester,
          _key(
            'maintenance-${withdraw ? 'withdraw' : 'publish'}-rate-$maintenanceUiCardId',
          ),
        );
        await _tap(tester, _key('maintenance-confirm-accept'));
        final original = repository.retainedAction;
        expect(_pricing(tester).state.uncertain, isTrue);
        expect(_pricing(tester).state.canAdd, isFalse);
        await _tap(tester, _key('maintenance-retry-original'));
        expect(repository.retryActions.single, same(original));
        expect(
          withdraw ? repository.withdrawals : repository.publications,
          hasLength(1),
        );
        expect(repository.profileLoads, 2);
        expect(_pricing(tester).state.uncertain, isFalse);
        expect(repository.cards.single.isActive, !withdraw);
      },
    );
  }

  testWidgets(
    'demo banner and sample snapshot labels never claim a real review',
    (tester) async {
      final auth = DemoAuthRepository();
      final repository = MaintenanceUiRepository(auth)
        ..demoMode = true
        ..cards = [maintenanceUiCard(published: true, sample: true)];
      await _pumpApp(
        tester,
        auth: auth,
        repository: repository,
        provider: true,
      );
      expect(find.byType(MaintenanceDemoNotice), findsOneWidget);
      expect(find.text('maintenance.demo.title'.tr()), findsOneWidget);
      expect(find.text('maintenance.demo.body'.tr()), findsOneWidget);
      await _visible(
        tester,
        find.text('maintenance.pricing.sample_eligible'.tr()),
      );
      final snapshot = repository.cards.single.publishedVersion!;
      await _visible(tester, _key('maintenance-published-${snapshot.id}'));
      expect(
        find.descendant(
          of: _key('maintenance-published-${snapshot.id}'),
          matching: find.text('maintenance.pricing.sample_source'.tr()),
        ),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.verified), findsNothing);
      expect(find.byIcon(Icons.star), findsNothing);
    },
  );

  for (final provider in [false, true]) {
    testWidgets(
      'late save cannot restore private UI after logout, provider=$provider',
      (tester) async {
        final auth = DemoAuthRepository();
        final repository = MaintenanceUiRepository(auth);
        final pendingAppliance =
            Completer<Either<Failure, CustomerAppliance>>();
        final pendingRate = Completer<Either<Failure, ProviderRateCard>>();
        if (provider) {
          repository.pendingRateSave = pendingRate;
        } else {
          repository.pendingApplianceSave = pendingAppliance;
        }
        await _pumpApp(
          tester,
          auth: auth,
          repository: repository,
          provider: provider,
        );
        final Cubit<Object?> original = provider
            ? _pricing(tester)
            : _appliances(tester);
        if (provider) {
          await _newRates(tester);
          await _tap(tester, _key('maintenance-save-rate'), settle: false);
        } else {
          await _tap(tester, _key('maintenance-add-appliance'));
          await _type(
            tester,
            'maintenance-appliance-label',
            'Private revoked appliance',
          );
          await _tap(tester, _key('maintenance-save-appliance'), settle: false);
        }
        await auth.logout();
        await tester.pumpAndSettle();
        if (provider) {
          pendingRate.complete(
            right(repository.saveRateResult(repository.rateDrafts.single)),
          );
        } else {
          pendingAppliance.complete(
            right(
              repository.saveApplianceResult(repository.applianceDrafts.single),
            ),
          );
        }
        await tester.pumpAndSettle();
        await auth.login(
          email: provider
              ? DemoAuthRepository.providerEmail
              : DemoAuthRepository.customerEmail,
          password: DemoAuthRepository.demoPassword,
        );
        await tester.pumpAndSettle();
        if (original is ProviderPricingCubit) {
          expect(original.active, isFalse);
          expect(original.state.revoked, isTrue);
          expect(original.state.draft, isNull);
          expect(original.state.profile, isNull);
        } else if (original is CustomerAppliancesCubit) {
          expect(original.active, isFalse);
          expect(original.state.revoked, isTrue);
          expect(original.state.draft, isNull);
          expect(original.state.appliances, isEmpty);
        }
        expect(find.byType(CustomerAppliancesPage), findsNothing);
        expect(find.byType(ProviderPricingPage), findsNothing);
        expect(find.text('Private revoked appliance'), findsNothing);
        expect(
          find.text(
            (provider
                    ? 'maintenance.pricing.saved'
                    : 'maintenance.appliances.saved')
                .tr(),
          ),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'locale and theme changes retain dirty text, provider=$provider',
      (tester) async {
        await _pumpApp(tester, provider: provider);
        if (provider) {
          await _newRates(tester, fee: '178.25');
        } else {
          await _tap(tester, _key('maintenance-add-appliance'));
          await _type(
            tester,
            'maintenance-appliance-label',
            'Retain this local text',
          );
        }
        final context = tester.element(find.byType(RefreshIndicator));
        await context.setLocale(const Locale('ar'));
        tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
        await tester.pumpAndSettle();
        final key = provider
            ? 'maintenance-inspection-fee'
            : 'maintenance-appliance-label';
        await _visible(tester, _field(key));
        final editable = find.descendant(
          of: _field(key),
          matching: find.byType(EditableText),
        );
        expect(
          tester.widget<EditableText>(editable).controller.text,
          provider ? '178.25' : 'Retain this local text',
        );
        expect(
          provider
              ? _pricing(tester).state.dirty
              : _appliances(tester).state.dirty,
          isTrue,
        );
        expect(tester.takeException(), isNull);
      },
    );

    for (final width in [320.0, 1200.0]) {
      testWidgets(
        'Arabic dark large text with keyboard, provider=$provider width=$width',
        (tester) async {
          final auth = DemoAuthRepository();
          final repository = MaintenanceUiRepository(auth)..demoMode = true;
          await _pumpApp(
            tester,
            auth: auth,
            repository: repository,
            provider: provider,
            locale: const Locale('ar'),
            brightness: Brightness.dark,
            textScale: 2,
            size: Size(width, 1000),
          );
          final context = tester.element(find.byType(RefreshIndicator));
          expect(Directionality.of(context), TextDirection.rtl);
          expect(Theme.of(context).brightness, Brightness.dark);
          expect(
            tester.getSize(find.byType(ListView)).width,
            lessThanOrEqualTo(760),
          );
          expect(find.byType(MaintenanceDemoNotice), findsOneWidget);
          if (provider) {
            await _newRates(
              tester,
              fee: '\u0661\u0662\u0665\u066b\u0665\u0660',
            );
            tester.view.viewInsets = const FakeViewPadding(bottom: 240);
            await tester.pump();
            await _tap(tester, _key('maintenance-save-rate'));
            expect(repository.cards.single.inspectionFeeMinor, 12550);
            expect(repository.cards.single.scopeRates, isEmpty);
            tester.view.resetViewInsets();
            await tester.pump();
            await _tap(
              tester,
              _key('maintenance-publish-rate-${repository.cards.single.id}'),
            );
            expect(find.byType(AlertDialog), findsOneWidget);
            await _visible(
              tester,
              find.text(
                'maintenance.pricing.valid_days'.tr(
                  namedArgs: {
                    'days': marketplaceNumber(
                      tester.element(find.byType(AlertDialog)),
                      30,
                    ),
                  },
                ),
              ),
            );
            await _tap(tester, _key('maintenance-confirm-cancel'));
            expect(repository.publications, isEmpty);
          } else {
            await _tap(tester, _key('maintenance-add-appliance'));
            await _type(
              tester,
              'maintenance-appliance-label',
              'Synthetic washer',
            );
            await _tap(tester, _key('maintenance-installed-pick'));
            final dialog = find.byType(DatePickerDialog);
            final cancel = MaterialLocalizations.of(tester.element(dialog))
                .cancelButtonLabel;
            await _tap(
              tester,
              find.descendant(of: dialog, matching: find.text(cancel)),
            );
            tester.view.viewInsets = const FakeViewPadding(bottom: 240);
            await tester.pump();
            await _tap(tester, _key('maintenance-save-appliance'));
            expect(repository.items.single.installedOn, isNull);
            expect(repository.items.single.lastServicedOn, isNull);
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'recovery and role change revoke the retained editor permanently',
    (tester) async {
      await _pumpApp(tester);
      await _tap(tester, _key('maintenance-add-appliance'));
      await _type(
        tester,
        'maintenance-appliance-label',
        'Private recovery draft',
      );
      final original = _appliances(tester);
      final session = tester
          .element(find.byType(RefreshIndicator))
          .read<SessionBloc>();
      final user = session.state.user!;
      session.add(
        SessionUserChanged(AuthSession(user: user, needsPasswordUpdate: true)),
      );
      await tester.pumpAndSettle();
      session.add(
        SessionUserChanged(
          AuthSession(
            user: AppUser(
              id: user.id,
              name: user.name,
              email: user.email,
              role: UserRole.provider,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(original.active, isFalse);
      expect(original.state.draft, isNull);
      expect(original.state.appliances, isEmpty);
      expect(find.text('Private recovery draft'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('publication dialog is hidden on same-account replacement', (
    tester,
  ) async {
    final auth = DemoAuthRepository();
    final repository = MaintenanceUiRepository(auth)
      ..cards = [maintenanceUiCard()];
    await _pumpApp(tester, auth: auth, repository: repository, provider: true);
    await _tap(tester, _key('maintenance-publish-rate-$maintenanceUiCardId'));
    expect(find.text('maintenance.pricing.publish_title'.tr()), findsOneWidget);
    await auth.logout();
    await tester.pumpAndSettle();
    await auth.login(
      email: DemoAuthRepository.providerEmail,
      password: DemoAuthRepository.demoPassword,
    );
    await tester.pumpAndSettle();
    expect(find.text('maintenance.pricing.publish_title'.tr()), findsNothing);
    expect(
      find.text('Synthetic inspection and written findings.'),
      findsNothing,
    );
    expect(repository.publications, isEmpty);
    expect(tester.takeException(), isNull);
  });

  test(
    'maintenance translations have English/Arabic key and placeholder parity',
    () {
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
      Map<String, String> translations(String locale) => flatten(
        (jsonDecode(File('assets/translations/$locale.json').readAsStringSync())
                as Map<String, dynamic>)['maintenance']
            as Map<String, dynamic>,
      );
      final en = translations('en');
      final ar = translations('ar');
      expect(en.keys.toSet(), ar.keys.toSet());
      for (final key in en.keys) {
        final placeholders = RegExp(r'\{\w+\}');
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
        expect(ar[key]!.trim(), isNotEmpty, reason: key);
      }
    },
  );
}
