import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:salahly/src/app.dart';
import 'package:salahly/src/data/models/auth_session.dart';
import 'package:salahly/src/data/models/user_model.dart';
import 'package:salahly/src/data/repositories/demo_auth_repository.dart';
import 'package:salahly/src/routing/app_routes.dart';
import 'package:salahly/src/shared/enums/button_enums.dart';
import 'package:salahly/src/shared/widgets/app_button.dart';
import 'package:salahly/src/shared/widgets/app_text_field.dart';
import 'package:salahly/src/shared/widgets/customer_surface.dart';
import 'package:salahly/src/shared/wrappers/state_wrapper.dart';
import 'package:salahly/src/theme/theme_constants.dart';
import 'package:salahly/src/ui/appliances/customer_appliances_page.dart';
import 'package:salahly/src/ui/dispatch/inspection_dispatch_page.dart';
import 'package:salahly/src/ui/marketplace/jobs_page.dart';
import 'package:salahly/src/ui/profile/profile_page.dart';
import 'package:salahly/src/ui/requests/service_request_history_page.dart';
import 'package:salahly/src/utils/failure.dart';
import 'package:salahly/src/utils/typedefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _account = AppUser(
  id: 'profile-customer',
  email: 'customer.long.account+home.owner@profile.example.test',
  name: 'Current Account Name',
  phone: '+20 (10) 1234-5678',
  city: 'Cairo',
);

const _shortcuts = [
  'requests.history_title',
  'maintenance.appliances.title',
  'dispatch.title',
  'bookings.title',
];

class _Translations extends AssetLoader {
  const _Translations({this.arabicRelease});

  final Completer<void>? arabicRelease;

  @override
  Future<Map<String, dynamic>> load(String path, Locale locale) async {
    if (locale.languageCode == 'ar') await arabicRelease?.future;
    return jsonDecode(
      File('$path/${locale.languageCode}.json').readAsStringSync(),
    ) as Map<String, dynamic>;
  }
}

class _ManualProfileRepository extends DemoAuthRepository {
  AuthSession session = const AuthSession(user: _account);
  final _events = StreamController<AuthSession>.broadcast(sync: true);
  final saves = <({String name, String? phone, String? city})>[];
  Completer<Either<Failure, AppUser>> saveReply = Completer();
  Completer<Either<Failure, void>> logoutReply = Completer();
  int logoutCalls = 0;

  @override
  Stream<AuthSession> get onAuthStateChanged => _events.stream;

  @override
  FutureEither<AuthSession> checkAuthState() async => right(session);

  void change(AppUser? user) {
    session = AuthSession(user: user);
    _events.add(session);
  }

  @override
  FutureEither<AppUser> updateProfile({
    required String name,
    String? phone,
    String? city,
  }) async {
    saves.add((name: name, phone: phone, city: city));
    final result = await saveReply.future;
    result.fold((_) {}, change);
    return result;
  }

  @override
  FutureEither<void> logout() async {
    logoutCalls++;
    final result = await logoutReply.future;
    if (result.isRight()) change(null);
    return result;
  }

  @override
  Future<void> dispose() async {
    await _events.close();
    await super.dispose();
  }
}

Future<T> _success<T>(FutureEither<T> task) async =>
    (await task).fold((failure) => fail(failure.message), (value) => value);

Future<DemoAuthRepository> _pumpProfile(
  WidgetTester tester, {
  DemoAuthRepository? repository,
  UserRole role = UserRole.customer,
  Locale locale = const Locale('en'),
  Size size = const Size(390, 844),
  Brightness brightness = Brightness.light,
  double textScale = 1,
  AssetLoader translations = const _Translations(),
}) async {
  final auth = repository ?? DemoAuthRepository();
  if (repository == null) {
    await _success(
      auth.login(
        email: role == UserRole.customer
            ? DemoAuthRepository.customerEmail
            : DemoAuthRepository.providerEmail,
        password: DemoAuthRepository.demoPassword,
      ),
    );
    await _success(
      auth.updateProfile(
        name: role == UserRole.customer
            ? 'Profile Customer'
            : 'Profile Provider',
        phone: '+201234567890',
        city: 'Cairo',
      ),
    );
  }
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.platformBrightnessTestValue = brightness;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetViewInsets);
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

  await tester.pumpWidget(
    EasyLocalization(
      supportedLocales: const [Locale('en'), Locale('ar')],
      path: 'assets/translations',
      fallbackLocale: const Locale('en'),
      startLocale: locale,
      saveLocale: false,
      assetLoader: translations,
      child: StateWrapper(
        authRepository: auth,
        child: const App(initialLocation: AppRoutes.profile),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return auth;
}

Finder _inProfile(Finder finder) =>
    find.descendant(of: find.byType(ProfilePage), matching: finder);

Finder _text(String key) => _inProfile(find.text(key.tr()));

Finder _field(String key) => _inProfile(
  find.byWidgetPredicate(
    (widget) => widget is AppTextField && widget.label == key.tr(),
  ),
);

Finder _button(String key) => _inProfile(
  find.byWidgetPredicate(
    (widget) => widget is AppButton && widget.label == key.tr(),
  ),
);

Finder _row(String key) => _inProfile(
  find.byWidgetPredicate(
    (widget) =>
        widget is ListTile &&
        widget.title is Text &&
        (widget.title! as Text).data == key.tr(),
  ),
);

List<TextEditingController> _controllers(WidgetTester tester) => [
  for (final field in tester.widgetList<AppTextField>(
    _inProfile(find.byType(AppTextField)),
  ))
    field.controller!,
];

List<String> _values(WidgetTester tester) => [
  for (final controller in _controllers(tester)) controller.text,
];

Future<void> _settle(WidgetTester tester) async {
  // Asset-backed demo destinations must complete outside FakeAsync.
  for (var frame = 0; frame < 12; frame++) {
    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  }
  await tester.pumpAndSettle();
}

Future<void> _tap(
  WidgetTester tester,
  Finder finder, {
  bool settle = true,
}) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pump();
  if (settle) await _settle(tester);
}

Future<void> _tab(WidgetTester tester, String key) async {
  await tester.tap(
    find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text(key.tr()),
    ),
  );
  await tester.pumpAndSettle();
}

void _expectBusy(WidgetTester tester) {
  for (final field in tester.widgetList<AppTextField>(
    _inProfile(find.byType(AppTextField)),
  )) {
    expect(field.enabled, isFalse);
  }
  expect(
    tester.widget<AppTextField>(_field('profile.city')).onFieldSubmitted,
    isNull,
  );
  for (final row in tester.widgetList<ListTile>(
    _inProfile(find.byType(ListTile)),
  )) {
    expect(row.enabled, isFalse);
    expect(row.onTap, isNull);
  }
  for (final chip in tester.widgetList<ChoiceChip>(
    _inProfile(find.byType(ChoiceChip)),
  )) {
    expect(chip.onSelected, isNull);
  }
  for (final button in tester.widgetList<AppButton>(
    _inProfile(find.byType(AppButton)),
  )) {
    expect(button.onPressed, isNull);
  }
}

void _expectLiveError(WidgetTester tester, String key) {
  final error = _text(key);
  expect(error, findsOneWidget);
  expect(
    tester
        .widgetList<Semantics>(
          find.ancestor(of: error, matching: find.byType(Semantics)),
        )
        .any((widget) => widget.properties.liveRegion == true),
    isTrue,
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
    'customer groups actual identity, shortcuts, details and preferences',
    (tester) async {
      await _pumpProfile(tester);
      expect(_inProfile(find.byType(CustomerSurface)), findsOneWidget);
      final identity = find.byKey(const ValueKey('customer-profile-identity'));
      expect(
        find.descendant(of: identity, matching: find.text('Profile Customer')),
        findsOneWidget,
      );
      final email = tester.widget<SelectableText>(
        find.descendant(of: identity, matching: find.byType(SelectableText)),
      );
      expect(email.data, DemoAuthRepository.customerEmail);
      for (final key in [
        'auth.email',
        'profile.role',
        'roles.customer',
        'profile.role_note',
      ]) {
        expect(
          find.descendant(of: identity, matching: find.text(key.tr())),
          findsOneWidget,
        );
      }
      expect(_values(tester), ['Profile Customer', '+201234567890', 'Cairo']);
      expect(_inProfile(find.byType(AppTextField)), findsNWidgets(3));
      expect(_inProfile(find.byType(AppButton)), findsNWidgets(2));

      final rows = _inProfile(find.byType(ListTile));
      expect(rows, findsNWidgets(4));
      expect(
        tester
            .widgetList<ListTile>(rows)
            .map((row) => (row.title! as Text).data),
        _shortcuts.map((key) => key.tr()),
      );
      for (var index = 0; index < _shortcuts.length; index++) {
        final row = _row(_shortcuts[index]);
        final tile = tester.widget<ListTile>(row);
        expect(tile.onTap, isNotNull);
        expect(tile.leading, isA<Icon>());
        expect((tile.trailing! as Icon).icon, Icons.chevron_right_rounded);
        expect(tester.getSize(row).height, inInclusiveRange(48, 52));
        if (index > 0) {
          expect(
            tester.getRect(_row(_shortcuts[index - 1])).bottom,
            lessThan(tester.getRect(row).top),
          );
        }
      }
      for (final key in [
        'profile.shortcuts_title',
        'profile.details_title',
        'profile.preferences_title',
      ]) {
        expect(key.tr(), isNot(key));
        expect(_text(key), findsOneWidget);
        final heading = tester.widget<Semantics>(
          find.ancestor(of: _text(key), matching: find.byType(Semantics)).first,
        );
        expect(heading.properties.header, isTrue);
      }
      final form = _inProfile(find.byType(Form));
      expect(
        find.descendant(of: form, matching: _text('profile.details_title')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: form, matching: _button('common.save')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: form, matching: _text('profile.demo_note')),
        findsOneWidget,
      );
      final preferences = find.byKey(
        const ValueKey('customer-profile-preferences'),
      );
      expect(
        find.descendant(of: preferences, matching: _text('profile.language')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: preferences, matching: find.byType(ChoiceChip)),
        findsNWidgets(2),
      );
      expect(
        find.descendant(of: preferences, matching: _button('profile.sign_out')),
        findsNothing,
      );
      expect(
        tester.getRect(identity).bottom,
        lessThan(tester.getRect(_text('profile.shortcuts_title')).top),
      );
      expect(
        tester.getRect(_row('bookings.title')).bottom,
        lessThan(tester.getRect(_text('profile.details_title')).top),
      );
      expect(
        tester.getRect(_button('common.save')).bottom,
        lessThan(tester.getRect(_text('profile.preferences_title')).top),
      );
      expect(
        tester.getRect(preferences).bottom,
        lessThan(tester.getRect(_button('profile.sign_out')).top),
      );
      for (final button in tester.widgetList<AppButton>(
        _inProfile(find.byType(AppButton)),
      )) {
        expect(button.labelStyle?.fontWeight, FontWeight.w500);
        expect(button.labelStyle?.letterSpacing, 0);
        expect(button.borderRadius, const BorderRadius.all(Radius.circular(8)));
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('customer shortcuts open existing root destinations in order', (
    tester,
  ) async {
    await _pumpProfile(tester);
    final navigator = Navigator.of(
      tester.element(find.byType(NavigationBar)),
      rootNavigator: true,
    );
    for (final destination in [
      ('requests.history_title', ServiceRequestHistoryPage),
      ('maintenance.appliances.title', CustomerAppliancesPage),
      ('dispatch.title', InspectionDispatchPage),
      ('bookings.title', JobsPage),
    ]) {
      await _tap(tester, _row(destination.$1));
      expect(find.byType(destination.$2), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      navigator.pop();
      await tester.pumpAndSettle();
      expect(find.byType(ProfilePage), findsOneWidget);
      expect(tester.takeException(), isNull, reason: destination.$1);
    }
  });

  testWidgets('customer shortcut supports semantic and keyboard activation', (
    tester,
  ) async {
    await _pumpProfile(tester);
    final semantics = tester.ensureSemantics();
    final row = _row('requests.history_title');
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    try {
      expect(
        tester.getSemantics(row),
        matchesSemantics(
          label: 'requests.history_title'.tr(),
          isButton: true,
          hasEnabledState: true,
          isEnabled: true,
          hasSelectedState: true,
          hasTapAction: true,
          hasFocusAction: true,
          isFocusable: true,
        ),
      );
    } finally {
      semantics.dispose();
    }
    final focus = Focus.of(tester.element(_text('requests.history_title')));
    focus.requestFocus();
    await tester.pump();
    expect(focus.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _settle(tester);
    expect(find.byType(ServiceRequestHistoryPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('save keeps busy gates and uses authoritative returned values', (
    tester,
  ) async {
    final repository = _ManualProfileRepository();
    await _pumpProfile(tester, repository: repository);
    final controllers = _controllers(tester);
    final form = tester.state(_inProfile(find.byType(Form)));
    await tester.enterText(_field('auth.name'), '  Draft Customer  ');
    await tester.enterText(_field('profile.phone'), '  +201111111111  ');
    await tester.enterText(_field('profile.city'), '  Draft City  ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(repository.saves, [
      (
        name: '  Draft Customer  ',
        phone: '  +201111111111  ',
        city: '  Draft City  ',
      ),
    ]);
    _expectBusy(tester);
    expect(tester.widget<AppButton>(_button('common.save')).isLoading, isTrue);
    expect(
      tester.widget<AppButton>(_button('profile.sign_out')).isLoading,
      isFalse,
    );
    expect(find.text(_account.name), findsOneWidget);
    final authoritative = _account.withProfile(
      name: 'Authoritative Customer',
      phone: '+201000000001',
      city: 'Giza',
    );
    repository.saveReply.complete(right(authoritative));
    await tester.pumpAndSettle();
    expect(_values(tester), [
      authoritative.name,
      authoritative.phone,
      authoritative.city,
    ]);
    expect(_controllers(tester), controllers);
    expect(tester.state(_inProfile(find.byType(Form))), same(form));
    expect(repository.session.user, authoritative);
    expect(find.text('profile.saved'.tr()), findsOneWidget);
    final identity = find.byKey(const ValueKey('customer-profile-identity'));
    expect(
      find.descendant(of: identity, matching: find.text(authoritative.name)),
      findsOneWidget,
    );
    expect(
      tester
          .widget<SelectableText>(_inProfile(find.byType(SelectableText)))
          .data,
      authoritative.email,
    );
    expect(
      tester.widget<AppButton>(_button('common.save')).onPressed,
      isNotNull,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'save errors preserve input and retry without optimistic identity',
    (tester) async {
      final repository = _ManualProfileRepository();
      await _pumpProfile(tester, repository: repository);
      await tester.enterText(_field('auth.name'), 'Unsaved Customer');
      await tester.enterText(_field('profile.phone'), '+201111111111');
      await tester.enterText(_field('profile.city'), 'Unsaved City');
      await _tap(tester, _button('common.save'), settle: false);
      repository.saveReply.complete(
        left(const NetworkFailure('errors.network')),
      );
      await tester.pumpAndSettle();
      _expectLiveError(tester, 'errors.network');
      expect(_values(tester), [
        'Unsaved Customer',
        '+201111111111',
        'Unsaved City',
      ]);
      expect(repository.session.user, _account);
      expect(
        tester.widget<AppButton>(_button('common.save')).onPressed,
        isNotNull,
      );
      repository.change(
        _account.withProfile(
          name: 'Changed Elsewhere',
          phone: '+201222222222',
          city: 'Alexandria',
        ),
      );
      await tester.pumpAndSettle();
      expect(_values(tester), [
        'Unsaved Customer',
        '+201111111111',
        'Unsaved City',
      ]);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('customer-profile-identity')),
          matching: find.text('Changed Elsewhere'),
        ),
        findsOneWidget,
      );
      repository.saveReply = Completer();
      await _tap(tester, _button('common.save'), settle: false);
      final saved = _account.withProfile(
        name: 'Unsaved Customer',
        phone: '+201111111111',
        city: 'Unsaved City',
      );
      repository.saveReply.complete(right(saved));
      await tester.pumpAndSettle();
      expect(repository.saves, hasLength(2));
      expect(repository.session.user, saved);
      expect(_text('errors.network'), findsNothing);
      expect(find.text('profile.saved'.tr()), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'optional phone and city still clear to null and validate locally',
    (tester) async {
      final repository = await _pumpProfile(tester);
      final original = (await _success(repository.checkAuthState())).user!;
      await tester.enterText(_field('profile.phone'), '   ');
      await tester.enterText(_field('profile.city'), '');
      await _tap(tester, _button('common.save'));
      final cleared = (await _success(repository.checkAuthState())).user!;
      expect(cleared.phone, isNull);
      expect(cleared.city, isNull);
      expect(cleared.id, original.id);
      expect(cleared.email, original.email);
      expect(cleared.role, original.role);
      expect(_values(tester), [original.name, '', '']);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.enterText(_field('profile.phone'), 'not-a-phone');
      await tester.enterText(_field('profile.city'), 'x' * 101);
      await _tap(tester, _button('common.save'));
      expect(_text('profile.phone_invalid'), findsOneWidget);
      expect(_text('profile.city_length'), findsOneWidget);
      expect((await _success(repository.checkAuthState())).user, cleared);
      await tester.enterText(_field('profile.phone'), '');
      await tester.enterText(_field('profile.city'), 'G');
      await _tap(tester, _button('common.save'));
      final shortCity = (await _success(repository.checkAuthState())).user!;
      expect(shortCity.phone, isNull);
      expect(shortCity.city, 'G');
      expect(_values(tester), [original.name, '', 'G']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('unsaved input survives tabs, language, size and theme changes', (
    tester,
  ) async {
    final repository = await _pumpProfile(tester);
    final controllers = _controllers(tester);
    final form = tester.state(_inProfile(find.byType(Form)));
    await tester.enterText(_field('auth.name'), 'Unsaved draft');
    await tester.enterText(_field('profile.phone'), '+201111111111');
    await tester.enterText(_field('profile.city'), 'Draft City');
    await _tab(tester, 'navigation.home');
    await _tab(tester, 'navigation.profile');
    expect(_values(tester), ['Unsaved draft', '+201111111111', 'Draft City']);
    await _tap(tester, _text('profile.arabic'));
    expect(
      Directionality.of(tester.element(_field('auth.name'))),
      TextDirection.rtl,
    );
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    tester.view.physicalSize = const Size(1200, 900);
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    await tester.pumpAndSettle();
    expect(
      Theme.of(tester.element(_field('auth.name'))).brightness,
      Brightness.dark,
    );
    expect(_controllers(tester), controllers);
    expect(tester.state(_inProfile(find.byType(Form))), same(form));
    tester.view.physicalSize = const Size(320, 640);
    await tester.pumpAndSettle();
    await _tap(tester, _text('profile.english'));
    expect(_values(tester), ['Unsaved draft', '+201111111111', 'Draft City']);
    expect(_controllers(tester), controllers);
    expect(tester.state(_inProfile(find.byType(Form))), same(form));
    expect(
      (await _success(repository.checkAuthState())).user!.name,
      'Profile Customer',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'same-account updates populate untouched controllers without remounting',
    (tester) async {
      final repository = _ManualProfileRepository();
      await _pumpProfile(tester, repository: repository);
      final controllers = _controllers(tester);
      final form = tester.state(_inProfile(find.byType(Form)));
      repository.change(
        _account.withProfile(
          name: 'Updated Account',
          phone: '+201222222222',
          city: 'Giza',
        ),
      );
      await tester.pumpAndSettle();
      expect(_values(tester), ['Updated Account', '+201222222222', 'Giza']);
      expect(_controllers(tester), controllers);
      expect(tester.state(_inProfile(find.byType(Form))), same(form));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'language loading disables competing actions and keeps the draft',
    (tester) async {
      final release = Completer<void>();
      addTearDown(() {
        if (!release.isCompleted) release.complete();
      });
      await _pumpProfile(
        tester,
        translations: _Translations(arabicRelease: release),
      );
      final controllers = _controllers(tester);
      await tester.enterText(_field('auth.name'), 'Language draft');
      await _tap(tester, _text('profile.arabic'), settle: false);
      _expectBusy(tester);
      expect(
        tester.widget<AppButton>(_button('common.save')).isLoading,
        isFalse,
      );
      expect(
        tester.widget<AppButton>(_button('profile.sign_out')).isLoading,
        isFalse,
      );
      expect(_text('common.loading'), findsOneWidget);
      release.complete();
      await tester.pumpAndSettle();
      expect(_controllers(tester), controllers);
      expect(_values(tester), ['Language draft', '+201234567890', 'Cairo']);
      expect(_text('common.loading'), findsNothing);
      expect(
        Directionality.of(tester.element(_field('auth.name'))),
        TextDirection.rtl,
      );
      expect(
        tester.widget<AppButton>(_button('common.save')).onPressed,
        isNotNull,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'logout busy and error states retain the actual account and draft',
    (tester) async {
      final repository = _ManualProfileRepository();
      await _pumpProfile(tester, repository: repository);
      await tester.enterText(_field('auth.name'), 'Logout draft');
      await _tap(tester, _button('profile.sign_out'), settle: false);
      _expectBusy(tester);
      expect(repository.logoutCalls, 1);
      expect(
        tester.widget<AppButton>(_button('profile.sign_out')).isLoading,
        isTrue,
      );
      expect(
        tester.widget<AppButton>(_button('common.save')).isLoading,
        isFalse,
      );
      repository.logoutReply.complete(
        left(const NetworkFailure('errors.network')),
      );
      await tester.pumpAndSettle();
      _expectLiveError(tester, 'errors.network');
      expect(repository.session.user, _account);
      expect(_values(tester), ['Logout draft', _account.phone, _account.city]);
      expect(
        tester.widget<AppButton>(_button('profile.sign_out')).onPressed,
        isNotNull,
      );
      repository.logoutReply = Completer();
      await _tap(tester, _button('profile.sign_out'), settle: false);
      repository.logoutReply.complete(right(null));
      await tester.pumpAndSettle();
      expect(repository.logoutCalls, 2);
      expect(repository.session.user, isNull);
      expect(find.byType(ProfilePage), findsNothing);
      expect(find.byType(NavigationBar), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final locale in [const Locale('en'), const Locale('ar')]) {
    testWidgets(
      '320px enlarged $locale Profile preserves email, phone and labels',
      (tester) async {
        final repository = _ManualProfileRepository();
        await _pumpProfile(
          tester,
          repository: repository,
          locale: locale,
          size: const Size(320, 640),
          brightness: locale.languageCode == 'ar'
              ? Brightness.dark
              : Brightness.light,
          textScale: 2,
        );
        final rtl = locale.languageCode == 'ar';
        final emailFinder = _inProfile(find.byType(SelectableText));
        final email = tester.widget<SelectableText>(emailFinder);
        expect(email.data, _account.email);
        expect(email.textDirection, TextDirection.ltr);
        expect(email.textAlign, rtl ? TextAlign.end : TextAlign.start);
        expect(
          Directionality.of(tester.element(emailFinder)),
          rtl ? TextDirection.rtl : TextDirection.ltr,
        );
        final emailInput = tester.widget<EditableText>(
          find.descendant(of: emailFinder, matching: find.byType(EditableText)),
        );
        expect(emailInput.readOnly, isTrue);
        expect(emailInput.controller.text, _account.email);
        final phone = tester.widget<AppTextField>(_field('profile.phone'));
        expect(phone.textDirection, TextDirection.ltr);
        expect(phone.textAlign, rtl ? TextAlign.end : TextAlign.start);
        expect(phone.controller!.text, _account.phone);
        for (final key in ['auth.name', 'profile.phone', 'profile.city']) {
          final field = tester.widget<TextField>(
            find.descendant(of: _field(key), matching: find.byType(TextField)),
          );
          expect(field.decoration?.labelText, key.tr());
        }
        for (final key in _shortcuts) {
          final tile = tester.widget<ListTile>(_row(key));
          final titleStyle = DefaultTextStyle.of(tester.element(_text(key)))
              .style;
          expect(titleStyle.letterSpacing, 0);
          if (rtl) expect(titleStyle.fontSize, greaterThanOrEqualTo(15));
          expect(
            (tile.trailing! as Icon).icon,
            rtl ? Icons.chevron_left_rounded : Icons.chevron_right_rounded,
          );
          expect(tester.getSize(_row(key)).height, greaterThanOrEqualTo(48));
        }
        expect(tester.takeException(), isNull);
        tester.view.viewInsets = const FakeViewPadding(bottom: 240);
        await tester.pumpAndSettle();
        for (final key in [
          'profile.phone',
          'profile.city',
          'common.save',
          'profile.sign_out',
        ]) {
          final target = key.startsWith('profile.') && key != 'profile.sign_out'
              ? _field(key)
              : _button(key);
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
          expect(target.hitTestable(), findsOneWidget, reason: key);
          expect(tester.takeException(), isNull, reason: key);
        }
        expect(_values(tester), [_account.name, _account.phone, _account.city]);
        expect(repository.saves, isEmpty);
      },
    );
  }

  testWidgets(
    'provider Profile retains original composition and button defaults',
    (tester) async {
      final repository = await _pumpProfile(tester, role: UserRole.provider);
      expect(_inProfile(find.byType(CustomerSurface)), findsNothing);
      expect(_inProfile(find.byType(ListTile)), findsNothing);
      expect(
        find.byKey(const ValueKey('customer-profile-identity')),
        findsNothing,
      );
      final card = _inProfile(find.byType(Card));
      expect(card, findsOneWidget);
      expect(
        tester
            .widget<SelectableText>(_inProfile(find.byType(SelectableText)))
            .data,
        DemoAuthRepository.providerEmail,
      );
      for (final key in [
        'profile.role',
        'roles.provider',
        'profile.role_note',
        'profile.provider_note',
      ]) {
        expect(find.descendant(of: card, matching: _text(key)), findsOneWidget);
      }
      expect(
        tester
            .widgetList<AppButton>(
              find.descendant(of: card, matching: find.byType(AppButton)),
            )
            .map((button) => button.label),
        [
          'provider.open',
          'marketplace.browse_requests',
          'marketplace.my_quotes',
          'matching.open_settings',
          'marketplace.jobs',
        ].map((key) => key.tr()),
      );
      expect(_text('bookings.title'), findsNothing);
      expect(_text('profile.details_title'), findsNothing);
      expect(_text('profile.preferences_title'), findsNothing);
      expect(_inProfile(find.byType(AppButton)), findsNWidgets(7));
      for (final button in tester.widgetList<AppButton>(
        _inProfile(find.byType(AppButton)),
      )) {
        expect(button.labelStyle, isNull);
        expect(button.borderRadius, isNull);
        expect(button.onPressed, isNotNull);
      }
      final save = _button('common.save');
      final renderedSave = tester.widget<Text>(
        find.descendant(of: save, matching: find.text('common.save'.tr())),
      );
      expect(renderedSave.style?.fontWeight, FontWeight.w700);
      expect(renderedSave.style?.height, 1.3);
      final control = tester.widget<TextButton>(
        find.descendant(of: save, matching: find.byType(TextButton)),
      );
      final shape =
          control.style!.shape!.resolve({})! as RoundedRectangleBorder;
      expect(shape.borderRadius, AppBorders.button);
      expect(tester.widget<AppButton>(save).variant, ButtonVariant.primary);
      expect(
        tester.widget<AppButton>(_button('profile.sign_out')).variant,
        ButtonVariant.outline,
      );
      final phone = tester.widget<AppTextField>(_field('profile.phone'));
      expect(phone.textDirection, isNull);
      expect(phone.textAlign, TextAlign.start);
      await tester.enterText(_field('auth.name'), 'Updated Provider');
      await _tap(tester, save);
      expect(
        (await _success(repository.checkAuthState())).user!.name,
        'Updated Provider',
      );
      expect(_values(tester), ['Updated Provider', '+201234567890', 'Cairo']);
      expect(tester.takeException(), isNull);
    },
  );
}
