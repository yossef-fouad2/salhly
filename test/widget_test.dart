import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:salahly/src/app.dart';
import 'package:salahly/src/data/models/user_model.dart';
import 'package:salahly/src/data/repositories/demo_auth_repository.dart';
import 'package:salahly/src/routing/app_routes.dart';
import 'package:salahly/src/shared/motion/staggered_entrance.dart';
import 'package:salahly/src/shared/widgets/app_text_field.dart';
import 'package:salahly/src/shared/wrappers/state_wrapper.dart';
import 'package:salahly/src/ui/auth/reset_password_screen.dart';
import 'package:salahly/src/ui/auth/signup_screen.dart';
import 'package:salahly/src/ui/auth/verify_email_screen.dart';
import 'package:salahly/src/ui/appliances/customer_appliances_page.dart';
import 'package:salahly/src/ui/dispatch/inspection_dispatch_page.dart';
import 'package:salahly/src/ui/marketplace/jobs_page.dart';
import 'package:salahly/src/ui/requests/service_request_form_page.dart';
import 'package:salahly/src/ui/requests/service_request_history_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestTranslations extends AssetLoader {
  const _TestTranslations();

  @override
  Future<Map<String, dynamic>> load(String path, Locale locale) async {
    return jsonDecode(
      File('$path/${locale.languageCode}.json').readAsStringSync(),
    ) as Map<String, dynamic>;
  }
}

Future<void> _pumpApp(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  Locale locale = const Locale('en'),
  Brightness brightness = Brightness.light,
  String initialLocation = AppRoutes.home,
  bool disableAnimations = false,
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.platformBrightnessTestValue = brightness;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      FakeAccessibilityFeatures(disableAnimations: disableAnimations);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

  await tester.pumpWidget(
    EasyLocalization(
      supportedLocales: const [Locale('en'), Locale('ar')],
      path: 'assets/translations',
      fallbackLocale: const Locale('en'),
      startLocale: locale,
      saveLocale: false,
      assetLoader: const _TestTranslations(),
      child: StateWrapper(
        authRepository: DemoAuthRepository(),
        child: App(initialLocation: initialLocation),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _field(String label) => find.byWidgetPredicate(
  (widget) =>
      widget is AppTextField && (widget.label == label || widget.hint == label),
);

Future<void> _dismissSnackBars(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 5));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String label) async {
  final finder = find.text(label).last;
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _tab(WidgetTester tester, String label) async {
  await tester.tap(
    find.descendant(of: find.byType(NavigationBar), matching: find.text(label)),
  );
  await tester.pumpAndSettle();
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  for (var frame = 0; frame < 12; frame++) {
    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  }
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'dummy startup guards a protected deep link and validates login',
    (tester) async {
      await _pumpApp(tester, initialLocation: AppRoutes.profile);
      expect(find.text('Sign in to Salhly'), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.text('Demo mode'), findsOneWidget);
      await _tap(tester, 'Sign in');
      expect(find.text('Enter your email address.'), findsOneWidget);
      expect(find.text('Enter your password.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('security admin demo account opens the seeded dashboard', (
    tester,
  ) async {
    await _pumpApp(tester);
    await _tap(tester, 'Try as security admin');
    await _tab(tester, 'Profile');
    expect(
      find.byKey(const ValueKey('profile-secureguard-entry')),
      findsOneWidget,
    );
    await _tap(tester, 'SecureGuard');
    expect(find.text('Demo data'), findsOneWidget);
  });

  testWidgets(
    'home has three tabs, filters categories, and explains explicit sharing',
    (tester) async {
      await _pumpApp(tester);
      await _tap(tester, 'Try as customer');
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(NavigationDestination), findsNWidgets(3));
      expect(find.text('Hello, Demo Customer'), findsOneWidget);
      final rootNavigator = Navigator.of(
        tester.element(find.byType(NavigationBar)),
        rootNavigator: true,
      );

      await tester.enterText(_field('Search services'), 'plumb');
      await tester.pumpAndSettle();
      expect(find.text('Plumbing'), findsOneWidget);
      expect(find.text('Carpentry'), findsNothing);
      await _tap(tester, 'Plumbing');
      expect(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.textContaining(
            'Describe your problem once and review the description, city, and category before posting',
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.textContaining(
            'Your preferred time is not a confirmed appointment.',
          ),
        ),
        findsOneWidget,
      );
      expect(
        ModalRoute.of(tester.element(find.byType(BottomSheet)))!.navigator,
        same(rootNavigator),
      );
      await _tap(tester, 'Close');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'notification read state is preserved per user and profile edits update home',
    (tester) async {
      await _pumpApp(tester);
      await _tap(tester, 'Try as customer');
      await _tab(tester, 'Notifications');
      final unreadCount = find.text('Mark as read').evaluate().length;
      expect(unreadCount, greaterThan(0));
      await _tap(tester, 'Mark as read');
      expect(find.text('Mark as read').evaluate().length, unreadCount - 1);

      await _tab(tester, 'Profile');
      await tester.enterText(_field('Full name'), 'Updated Customer');
      await _tap(tester, 'Save changes');
      await _dismissSnackBars(tester);
      await _tab(tester, 'Home');
      expect(find.text('Hello, Updated Customer'), findsOneWidget);

      await _tab(tester, 'Profile');
      await _tap(tester, 'Sign out');
      expect(find.byType(NavigationBar), findsNothing);
      await _tap(tester, 'Try as provider');
      await _tab(tester, 'Notifications');
      expect(find.text('Mark as read').evaluate().length, unreadCount);
      await _tab(tester, 'Profile');
      expect(
        find.textContaining('does not verify your credentials'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'customer home separates requests, bookings and home management',
    (tester) async {
      await _pumpApp(tester);
      await _tap(tester, 'Try as customer');
      expect(find.text('Services for your home'), findsOneWidget);
      final heroTitle = tester.widget<Text>(
        find.text('Services for your home'),
      );
      expect(heroTitle.style?.fontWeight, FontWeight.w500);
      expect(heroTitle.style?.letterSpacing, 0);
      final kicker = tester.widget<Text>(find.text('Home services'));
      expect(kicker.style?.fontSize, greaterThanOrEqualTo(13));
      expect(kicker.style?.letterSpacing, 0);
      expect(
        find.text("Tell us what's wrong and find the right professional."),
        findsNothing,
      );
      expect(
        find.text(
          'Describe the work, compare offers, and choose a professional',
        ),
        findsOneWidget,
      );
      expect(find.text('Request a service'), findsOneWidget);
      expect(find.text('My jobs'), findsNothing);
      final bookings = tester.getRect(
        find.byKey(const ValueKey('home-bookings')),
      );
      final requests = tester.getRect(
        find.byKey(const ValueKey('home-requests')),
      );
      final appliances = tester.getRect(
        find.byKey(const ValueKey('home-appliances')),
      );
      final inspections = tester.getRect(
        find.byKey(const ValueKey('open-inspection-dispatch')),
      );
      expect(bookings.left, requests.left);
      expect(requests.left, appliances.left);
      expect(appliances.left, inspections.left);
      expect(bookings.bottom, lessThan(requests.top));
      expect(requests.bottom, lessThan(appliances.top));
      expect(appliances.bottom, lessThan(inspections.top));

      final rootNavigator = Navigator.of(
        tester.element(find.byType(NavigationBar)),
        rootNavigator: true,
      );
      for (final destination in [
        ('home-bookings', JobsPage),
        ('home-requests', ServiceRequestHistoryPage),
        ('home-appliances', CustomerAppliancesPage),
        ('open-inspection-dispatch', InspectionDispatchPage),
      ]) {
        await _tapKey(tester, destination.$1);
        expect(find.byType(destination.$2), findsOneWidget);
        expect(find.byType(NavigationBar), findsNothing);
        rootNavigator.pop();
        await tester.pumpAndSettle();
        expect(find.byType(NavigationBar), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      await _tapKey(tester, 'home-request-service');
      expect(find.byType(ServiceRequestFormPage), findsOneWidget);
      final form = tester.widget<ServiceRequestFormPage>(
        find.byType(ServiceRequestFormPage),
      );
      expect(form.initialCategoryId, isNull);
      expect(form.initialApplianceId, isNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('provider home retains professional jobs and setup actions', (
    tester,
  ) async {
    await _pumpApp(tester);
    await _tap(tester, 'Try as provider');
    expect(find.text('My jobs'), findsOneWidget);
    expect(find.text('My bookings'), findsNothing);
    expect(find.byKey(const ValueKey('home-provider-setup')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-appliances')), findsNothing);
    final heroTitle = tester.widget<Text>(
      find.text('Make room for your next opportunity.'),
    );
    expect(heroTitle.style?.fontWeight, FontWeight.w700);
    final painting = find.text('Painting');
    final categoryCard = find
        .ancestor(of: painting, matching: find.byType(Card))
        .first;
    final icon = tester.widget<Icon>(
      find.descendant(of: categoryCard, matching: find.byType(Icon)).first,
    );
    expect(icon.size, 27);
    final providerNav = NavigationBarTheme.of(
      tester.element(find.byType(NavigationBar)),
    );
    expect(
      providerNav.indicatorColor,
      Theme.of(tester.element(find.byType(NavigationBar))).colorScheme.primary,
    );
    expect(
      providerNav.labelTextStyle?.resolve({WidgetState.selected})?.fontWeight,
      FontWeight.w700,
    );
    expect(tester.takeException(), isNull);
  });

  for (final locale in [const Locale('en'), const Locale('ar')]) {
    testWidgets(
      'customer footer keeps its quiet styling and dimensions across tabs in $locale',
      (tester) async {
        await _pumpApp(tester, locale: locale);
        final arabic = locale.languageCode == 'ar';
        await _tap(tester, arabic ? 'التجربة كعميل' : 'Try as customer');
        final labels = arabic
            ? ['الرئيسية', 'الإشعارات', 'الملف الشخصي']
            : ['Home', 'Notifications', 'Profile'];
        final initialSize = tester.getSize(find.byType(NavigationBar));
        for (final label in labels) {
          await _tab(tester, label);
          final context = tester.element(find.byType(NavigationBar));
          final theme = NavigationBarTheme.of(context);
          expect(tester.getSize(find.byType(NavigationBar)), initialSize);
          expect(theme.height, 80);
          expect(theme.indicatorColor?.a, closeTo(0.06, 0.001));
          expect(
            (theme.indicatorShape as RoundedRectangleBorder).borderRadius,
            BorderRadius.circular(8),
          );
          for (final states in [
            <WidgetState>{},
            {WidgetState.selected},
          ]) {
            final style = theme.labelTextStyle?.resolve(states);
            expect(style?.fontSize, 13);
            expect(style?.fontWeight, FontWeight.w500);
            expect(style?.letterSpacing, 0);
            expect(style?.height, arabic ? 1.6 : 1.4);
          }
          expect(
            theme.iconTheme?.resolve({WidgetState.selected})?.color,
            Theme.of(context).colorScheme.onSurface,
          );
          expect(tester.takeException(), isNull);
        }
      },
    );
  }

  testWidgets(
    'customer category icons are quiet and search-empty copy remains functional',
    (tester) async {
      await _pumpApp(tester);
      await _tap(tester, 'Try as customer');
      final painting = find.text('Painting');
      final categoryCard = find
          .ancestor(of: painting, matching: find.byType(Card))
          .first;
      final icon = tester.widget<Icon>(
        find.descendant(of: categoryCard, matching: find.byType(Icon)).first,
      );
      expect(icon.size, 20);
      expect(
        icon.color,
        Theme.of(tester.element(painting)).colorScheme.onSurfaceVariant,
      );
      expect(tester.widget<Text>(painting).style?.fontWeight, FontWeight.w500);
      await tester.enterText(
        _field('Search services'),
        'no-matching-home-service',
      );
      await tester.pumpAndSettle();
      expect(find.text('No matching services'), findsOneWidget);
      await _tap(tester, 'Show all');
      expect(find.text('Painting'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Arabic Home uses readable type and isolates the customer name', (
    tester,
  ) async {
    await _pumpApp(
      tester,
      locale: const Locale('ar'),
      size: const Size(320, 640),
      brightness: Brightness.dark,
      textScale: 1.6,
    );
    await _tap(tester, 'التجربة كعميل');
    final title = tester.widget<Text>(find.text('خدمات لمنزلك'));
    expect(title.style?.letterSpacing, 0);
    expect(title.style?.fontWeight, FontWeight.w500);
    final kicker = tester.widget<Text>(find.text('خدمات المنزل'));
    expect(kicker.style?.letterSpacing, 0);
    expect(kicker.style?.fontSize, greaterThanOrEqualTo(13));
    expect(find.textContaining('\u2068Demo Customer\u2069'), findsOneWidget);
    final bookings = find.descendant(
      of: find.byKey(const ValueKey('home-bookings')),
      matching: find.text('تابع الخدمات واعرض تفاصيل الحجز'),
    );
    expect(
      tester.widget<Text>(bookings).style?.fontSize,
      greaterThanOrEqualTo(13),
    );
    expect(tester.widget<Text>(bookings).style?.letterSpacing, 0);
    await _tapKey(tester, 'home-explore-services');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'service choices show the description that makes a search result match',
    (tester) async {
      await _pumpApp(tester);
      await _tap(tester, 'Try as customer');
      await tester.enterText(_field('Search services'), 'sockets');
      await tester.pumpAndSettle();
      expect(find.text('Electrical'), findsOneWidget);
      final resultCard = find
          .ancestor(of: find.text('Electrical'), matching: find.byType(Card))
          .first;
      expect(
        find.descendant(
          of: resultCard,
          matching: find.textContaining('sockets'),
        ),
        findsOneWidget,
      );
      expect(find.text('Painting'), findsNothing);
      await _tap(tester, 'Electrical');
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.text('Before you request'), findsOneWidget);
      expect(
        find.textContaining(
          'Your preferred time is not a confirmed appointment.',
        ),
        findsOneWidget,
      );
      await _tap(tester, 'Close');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'signup remains outside the shell until its email code is confirmed',
    (tester) async {
      await _pumpApp(tester);
      await _tap(tester, 'Create an account');
      await tester.enterText(_field('Full name'), 'New Customer');
      await tester.enterText(_field('Email'), 'new@example.com');
      await tester.enterText(_field('Password'), 'Password123!');
      await tester.enterText(_field('Confirm password'), 'Password123!');
      await _tap(tester, 'Create an account');
      expect(find.byType(VerifyEmailScreen), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);

      await tester.enterText(_field('Email code'), '000000');
      await _tap(tester, 'Confirm email');
      expect(find.textContaining('invalid or expired'), findsOneWidget);
      await tester.enterText(_field('Email code'), DemoAuthRepository.demoCode);
      await _tap(tester, 'Confirm email');
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.text('Hello, New Customer'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('password recovery can be completed entirely inside the app', (
    tester,
  ) async {
    await _pumpApp(tester);
    await _tap(tester, 'Forgot password?');
    await tester.enterText(_field('Email'), DemoAuthRepository.customerEmail);
    await _tap(tester, 'Send recovery code');
    expect(find.byType(ResetPasswordScreen), findsOneWidget);
    await tester.enterText(_field('Email code'), DemoAuthRepository.demoCode);
    await tester.enterText(_field('New password'), 'Replacement123!');
    await tester.enterText(_field('Confirm password'), 'Replacement123!');
    await _tap(tester, 'Update password');
    expect(find.byType(NavigationBar), findsOneWidget);

    await _tab(tester, 'Profile');
    await _tap(tester, 'Sign out');
    await tester.enterText(_field('Email'), DemoAuthRepository.customerEmail);
    await tester.enterText(_field('Password'), 'Replacement123!');
    await _tap(tester, 'Sign in');
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('animated tabs keep search text and unsaved profile input', (
    tester,
  ) async {
    await _pumpApp(tester);
    await _tap(tester, 'Try as customer');
    await tester.enterText(_field('Search services'), 'plumb');
    await tester.pumpAndSettle();
    await _tab(tester, 'Profile');
    await tester.enterText(_field('Full name'), 'Unsaved draft');
    await _tab(tester, 'Home');
    expect(find.text('Carpentry'), findsNothing);
    final search = find.descendant(
      of: _field('Search services'),
      matching: find.byType(TextField),
    );
    expect(tester.widget<TextField>(search).controller!.text, 'plumb');
    await _tab(tester, 'Profile');
    final name = find.descendant(
      of: _field('Full name'),
      matching: find.byType(TextField),
    );
    expect(tester.widget<TextField>(name).controller!.text, 'Unsaved draft');
    expect(tester.takeException(), isNull);
  });

  testWidgets('system reduced motion applies across auth and the app shell', (
    tester,
  ) async {
    await _pumpApp(tester, disableAnimations: true);
    await _tap(tester, 'Try as customer');
    expect(
      tester
          .widget<NavigationBar>(find.byType(NavigationBar))
          .animationDuration,
      Duration.zero,
    );
    final entrances = find.descendant(
      of: find.byType(EntranceItem),
      matching: find.byType(FadeTransition),
    );
    expect(entrances, findsWidgets);
    for (final fade in tester.widgetList<FadeTransition>(entrances)) {
      expect(fade.opacity.value, 1);
    }
    await _tab(tester, 'Notifications');
    await _tab(tester, 'Profile');
    for (final scale in tester.widgetList<AnimatedScale>(
      find.byType(AnimatedScale),
    )) {
      expect(scale.duration, Duration.zero);
    }
    await _tap(tester, 'Sign out');
    expect(find.text('Sign in to Salhly'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'discovery action scrolls to services and reset preserves the entrance',
    (tester) async {
      await _pumpApp(tester);
      await _tap(tester, 'Try as customer');
      expect(find.text('Salhly'), findsOneWidget);
      await _tapKey(tester, 'home-explore-services');
      final search = _field('Search services');
      expect(tester.getRect(search).top, greaterThan(0));
      expect(
        tester.getRect(search).bottom,
        lessThan(tester.getRect(find.byType(NavigationBar)).top),
      );
      await tester.enterText(search, 'plumb');
      await tester.pumpAndSettle();
      expect(find.text('Carpentry'), findsNothing);
      await _tap(tester, 'Show all');
      expect(find.text('Carpentry'), findsOneWidget);
      for (final fade in tester.widgetList<FadeTransition>(
        find.descendant(
          of: find.byType(EntranceItem),
          matching: find.byType(FadeTransition),
        ),
      )) {
        expect(fade.opacity.value, 1);
      }
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.takeException(), isNull);
    },
  );

  for (final role in ['provider', 'admin']) {
    testWidgets('signup safely maps the $role role preset', (tester) async {
      await _pumpApp(tester, initialLocation: '${AppRoutes.signup}?role=$role');
      expect(
        tester.widget<SignupScreen>(find.byType(SignupScreen)).initialRole,
        role == 'provider' ? UserRole.provider : UserRole.customer,
      );
      expect(tester.takeException(), isNull);
    });
  }

  for (final locale in [const Locale('en'), const Locale('ar')]) {
    testWidgets('redesigned pages fit narrow enlarged text in $locale', (
      tester,
    ) async {
      await _pumpApp(
        tester,
        size: const Size(320, 640),
        locale: locale,
        brightness: Brightness.dark,
        textScale: 1.6,
      );
      expect(tester.takeException(), isNull);
      final arabic = locale.languageCode == 'ar';
      await _tap(tester, arabic ? 'التجربة كعميل' : 'Try as customer');
      expect(tester.takeException(), isNull);
      await _tapKey(tester, 'home-explore-services');
      expect(tester.takeException(), isNull);
      await _tab(tester, arabic ? 'الإشعارات' : 'Notifications');
      expect(tester.takeException(), isNull);
      await _tab(tester, arabic ? 'الملف الشخصي' : 'Profile');
      expect(tester.takeException(), isNull);
    });
  }

  for (final variant in [
    (const Size(320, 640), const Locale('en'), Brightness.light),
    (const Size(320, 640), const Locale('ar'), Brightness.dark),
    (const Size(1200, 900), const Locale('en'), Brightness.light),
    (const Size(390, 844), const Locale('ar'), Brightness.dark),
  ]) {
    testWidgets('responsive ${variant.$1} ${variant.$2} ${variant.$3}', (
      tester,
    ) async {
      await _pumpApp(
        tester,
        size: variant.$1,
        locale: variant.$2,
        brightness: variant.$3,
      );
      final arabic = variant.$2.languageCode == 'ar';
      await _tap(tester, arabic ? 'التجربة كعميل' : 'Try as customer');
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(
        Directionality.of(tester.element(find.byType(NavigationBar))),
        arabic ? TextDirection.rtl : TextDirection.ltr,
      );
      expect(tester.takeException(), isNull);
      await _tab(tester, arabic ? 'الإشعارات' : 'Notifications');
      expect(tester.takeException(), isNull);
      await _tab(tester, arabic ? 'الملف الشخصي' : 'Profile');
      expect(tester.takeException(), isNull);
    });
  }
}
