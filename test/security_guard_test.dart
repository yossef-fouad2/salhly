import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:salahly/src/data/models/security_guard.dart';
import 'package:salahly/src/data/repositories/security_repository.dart';
import 'package:salahly/src/ui/security/security_alert_detail_page.dart';
import 'package:salahly/src/ui/security/security_cubits.dart';
import 'package:salahly/src/theme/theme.dart';
import 'package:salahly/src/ui/security/security_guard_page.dart';
import 'package:salahly/src/utils/failure.dart';
import 'package:salahly/src/utils/typedefs.dart';

class _Translations extends AssetLoader {
  const _Translations();

  @override
  Future<Map<String, dynamic>> load(String path, Locale locale) async {
    return jsonDecode(
      File('$path/${locale.languageCode}.json').readAsStringSync(),
    ) as Map<String, dynamic>;
  }
}

class _FailingRepository extends DemoSecurityRepository {
  @override
  FutureEither<SecurityOverview> loadOverview() async =>
      left(const ServerFailure('security.errors.load'));

  @override
  FutureEither<bool> updateAlertStatus({
    required String alertId,
    required SecurityAlertStatus status,
    String? notes,
  }) async => left(const ServerFailure('security.errors.invalid_transition'));
}

class _RealtimeRepository extends DemoSecurityRepository {
  final List<StreamController<List<SecurityAlert>>> alertControllers = [];
  final List<StreamController<List<SecurityEvent>>> eventControllers = [];
  int alertSubscribes = 0;
  int eventSubscribes = 0;

  @override
  Stream<List<SecurityAlert>> watchAlerts() {
    alertSubscribes += 1;
    final controller = StreamController<List<SecurityAlert>>();
    alertControllers.add(controller);
    return controller.stream;
  }

  @override
  Stream<List<SecurityEvent>> watchEvents() {
    eventSubscribes += 1;
    final controller = StreamController<List<SecurityEvent>>();
    eventControllers.add(controller);
    return controller.stream;
  }
}

Widget _app(
  Widget child,
  SecurityRepository repository, {
  Locale locale = const Locale('en'),
}) {
  return EasyLocalization(
    supportedLocales: const [Locale('en'), Locale('ar')],
    path: 'assets/translations',
    fallbackLocale: const Locale('en'),
    startLocale: locale,
    assetLoader: const _Translations(),
    saveLocale: false,
    child: ScreenUtilInit(
      designSize: const Size(390, 844),
      builder: (context, _) => MaterialApp(
        theme: buildLightTheme(primaryColorHex: '#0B132B'),
        localizationsDelegates: context.localizationDelegates,
        supportedLocales: context.supportedLocales,
        locale: context.locale,
        home: RepositoryProvider<SecurityRepository>.value(
          value: repository,
          child: child,
        ),
      ),
    ),
  );
}

void main() {
  group('SecureGuard models', () {
    test('parses overview JSON and risk bands', () {
      final overview = SecurityOverview.fromJson({
        'generated_at': '2026-12-12T10:00:00Z',
        'total_events': 12,
        'total_alerts': '3',
        'critical_alerts': 1,
        'high_alerts': 2,
        'open_incidents': 2,
        'resolved_incidents': 1,
        'false_positives': 0,
        'blocked_operations': 4,
        'detection_latency_seconds': '2.5',
        'events_by_severity': [
          {'label': 'HIGH', 'count': 4},
        ],
        'events_by_category': [
          {'label': 'AUTHORIZATION', 'count': 3},
        ],
        'events_by_source': [
          {'label': 'database', 'count': 8},
        ],
        'daily_activity': [
          {'day': '2026-12-12', 'events': 2, 'alerts': 1},
        ],
        'recent_events': [
          {
            'id': 'event-1',
            'event_type': 'ACCESS_DENIED',
            'source': 'database',
            'severity': 'HIGH',
            'outcome': 'DENIED',
            'description': 'denied',
            'trust_level': 'trusted',
            'created_at': '2026-12-12T10:00:00Z',
          },
        ],
      });
      expect(overview.totalEvents, 12);
      expect(overview.totalAlerts, 3);
      expect(overview.detectionLatencySeconds, 2.5);
      expect(overview.recentEvents.single.eventType, 'ACCESS_DENIED');
      expect(SecuritySeverity.fromScore(24), SecuritySeverity.low);
      expect(SecuritySeverity.fromScore(25), SecuritySeverity.medium);
      expect(SecuritySeverity.fromScore(50), SecuritySeverity.high);
      expect(SecuritySeverity.fromScore(75), SecuritySeverity.critical);
      expect(
        SecurityTrustLevel.parse('unverified'),
        SecurityTrustLevel.unverified,
      );
    });

    test(
      'parses alert detail, history and report without inventing values',
      () {
        final detail = SecurityAlertDetail.fromJson({
          'alert': {
            'id': 'alert-1',
            'event_id': 'event-1',
            'rule_id': 'R02',
            'alert_type': 'BOLA_ATTEMPT',
            'severity': 'CRITICAL',
            'risk_score': 85,
            'title': 'BOLA',
            'description': 'desc',
            'status': 'NEW',
            'score_explanation': 'Base 65 + (2 x 10) = 85',
            'created_at': '2026-12-12T10:00:00Z',
          },
          'event': {
            'id': 'event-1',
            'event_type': 'UNAUTHORIZED_RESOURCE_ACCESS',
            'source': 'database',
            'severity': 'HIGH',
            'outcome': 'DENIED',
            'description': 'denied',
            'trust_level': 'trusted',
            'created_at': '2026-12-12T09:59:00Z',
          },
          'rule': {
            'id': 'R02',
            'rule_name': 'BOLA',
            'alert_type': 'BOLA_ATTEMPT',
            'description': 'rule',
            'event_type': 'UNAUTHORIZED_RESOURCE_ACCESS',
            'threshold': 3,
            'time_window_seconds': 600,
            'severity': 'HIGH',
            'enabled': true,
            'configuration': {'base_risk_score': 65},
            'created_at': '2026-12-01T00:00:00Z',
            'updated_at': '2026-12-01T00:00:00Z',
          },
          'related_events': <Object?>[],
          'history': [
            {
              'id': 'h1',
              'administrator_id': 'admin',
              'action': 'NOTE',
              'investigation_notes': 'reviewed',
              'created_at': '2026-12-12T10:05:00Z',
            },
          ],
        });
        expect(detail.alert.riskScore, 85);
        expect(detail.history.single.investigationNotes, 'reviewed');
        expect(detail.rule.threshold, 3);

        final report = SecurityReport.fromJson({
          'generated_at': '2026-12-12T10:00:00Z',
          'total_events': 4,
          'total_alerts': 1,
          'suspicious_events': 3,
          'detection_rate_percent': 33.33,
          'false_positive_rate_percent': 0,
          'prevention_rate_percent': 75,
          'blocked_operations': 3,
          'detection_latency_seconds': 1.2,
          'severity_distribution': <Object?>[],
          'status_distribution': <Object?>[],
          'test_scenarios': [
            {
              'scenario_code': 'T02',
              'environment': 'local',
              'passed': true,
              'details': 'verified',
              'executed_at': '2026-12-12T09:00:00Z',
            },
          ],
        });
        expect(report.detectionRatePercent, 33.33);
        expect(report.testScenarios.single.environment, 'local');
        expect(report.testScenarios.single.passed, isTrue);
      },
    );
  });

  group('SecureGuard cubits', () {
    test('overview loads real repository state and handles failure', () async {
      final cubit = SecurityOverviewCubit(DemoSecurityRepository());
      await cubit.load();
      expect(cubit.state.overview?.totalAlerts, greaterThan(0));
      expect(cubit.state.errorMessage, isNull);
      await cubit.close();

      final failing = SecurityOverviewCubit(_FailingRepository());
      await failing.load();
      expect(failing.state.errorMessage, 'security.errors.load');
      await failing.close();
    });

    test(
      'alert status action is validated and persisted by repository',
      () async {
        final repository = DemoSecurityRepository();
        final cubit = SecurityAlertDetailCubit(repository, 'demo-alert-1');
        await cubit.load();
        expect(cubit.state.detail?.alert.status, SecurityAlertStatus.newAlert);
        final error = await cubit.updateStatus(
          SecurityAlertStatus.acknowledged,
          'reviewed in test',
        );
        expect(error, isNull);
        expect(
          cubit.state.detail?.alert.status,
          SecurityAlertStatus.acknowledged,
        );
        await cubit.close();

        final failing = SecurityAlertDetailCubit(
          _FailingRepository(),
          'demo-alert-1',
        );
        await failing.load();
        final failure = await failing.updateStatus(
          SecurityAlertStatus.acknowledged,
          null,
        );
        expect(failure, 'security.errors.invalid_transition');
        await failing.close();
      },
    );

    test('rules can be updated through the repository contract', () async {
      final cubit = SecurityRulesCubit(DemoSecurityRepository());
      await cubit.load();
      final rule = cubit.state.items.first;
      final error = await cubit.update(rule, threshold: 7);
      expect(error, isNull);
      expect(
        cubit.state.items.firstWhere((item) => item.id == rule.id).threshold,
        7,
      );
      await cubit.close();
    });

    test(
      'realtime errors are surfaced and a retry resubscribes once',
      () async {
        final repository = _RealtimeRepository();
        final cubit = SecurityOverviewCubit(repository);
        addTearDown(cubit.close);
        await cubit.load();
        expect(repository.alertSubscribes, 1);
        expect(cubit.state.realtimeError, isFalse);

        repository.alertControllers.single.addError(Exception('socket closed'));
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(cubit.state.realtimeError, isTrue);

        await cubit.load();
        expect(repository.alertSubscribes, 2);

        repository.alertControllers.last.add(const <SecurityAlert>[]);
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(cubit.state.realtimeError, isFalse);

        await cubit.load();
        expect(repository.alertSubscribes, 2);
      },
    );

    test(
      'event and alert streams reconnect without duplicate subscriptions',
      () async {
        final repository = _RealtimeRepository();
        final events = SecurityEventsCubit(repository);
        final alerts = SecurityAlertsCubit(repository);
        addTearDown(events.close);
        addTearDown(alerts.close);
        await events.load();
        await alerts.load();
        expect(repository.eventSubscribes, 1);
        expect(repository.alertSubscribes, 1);

        await events.load();
        await alerts.load();
        expect(repository.eventSubscribes, 1);
        expect(repository.alertSubscribes, 1);

        repository.eventControllers.single.addError(Exception('socket closed'));
        repository.alertControllers.single.addError(Exception('socket closed'));
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(events.state.realtimeError, isTrue);
        expect(alerts.state.realtimeError, isTrue);

        await events.load();
        await alerts.load();
        expect(repository.eventSubscribes, 2);
        expect(repository.alertSubscribes, 2);
      },
    );
  });

  group('SecureGuard dashboard widget', () {
    testWidgets('daily bars start at zero and preserve proportions', (
      tester,
    ) async {
      final repository = DemoSecurityRepository();
      await tester.pumpWidget(_app(const SecurityGuardPage(), repository));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Daily events'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      final days = tester
          .element(find.text('Daily events'))
          .read<SecurityOverviewCubit>()
          .state
          .overview!
          .dailyActivity;
      expect(days, hasLength(14));
      final peak = days.map((d) => d.events).reduce((a, b) => a > b ? a : b);
      expect(peak, greaterThan(0));
      expect(days.any((d) => d.events == 0), isTrue);
      for (final day in days) {
        expect(
          tester.getSize(find.byKey(ValueKey(day.day))).height,
          closeTo(160 * day.events / peak, 0.01),
        );
      }
    });

    testWidgets('Arabic alerts isolate English records and reset filters', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        _app(
          const SecurityGuardPage(),
          DemoSecurityRepository(),
          locale: const Locale('ar'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('الأحداث حسب الخطورة'), findsOneWidget);
      await tester.tap(find.text('التنبيهات').last);
      await tester.pumpAndSettle();
      final title = find.text('Possible BOLA/IDOR access attempts');
      expect(Directionality.of(tester.element(title)), TextDirection.rtl);
      expect(tester.widget<Text>(title).textDirection, TextDirection.ltr);
      expect(
        tester.widget<Text>(find.text('85/100')).textDirection,
        TextDirection.ltr,
      );
      await tester.tap(find.text('الكل').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('منخفضة').last);
      await tester.pumpAndSettle();
      expect(find.text('لا توجد تنبيهات تطابق عوامل التصفية'), findsOneWidget);
      await tester.tap(find.text('مسح عوامل التصفية'));
      await tester.pumpAndSettle();
      expect(title, findsOneWidget);
      expect(find.text('الكل'), findsNWidgets(2));
    });

    testWidgets('renders real demo telemetry with an explicit test badge', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(const SecurityGuardPage(), DemoSecurityRepository()),
      );
      await tester.pumpAndSettle();

      expect(find.text('SecureGuard'), findsOneWidget);
      expect(find.text('Demo data'), findsOneWidget);
      expect(find.text('Total events'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Recent security activity'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Recent security activity'), findsOneWidget);

      await tester.tap(find.text('Alerts').last);
      await tester.pumpAndSettle();
      expect(find.text('Possible BOLA/IDOR access attempts'), findsOneWidget);
      expect(find.text('85/100'), findsOneWidget);
      expect(find.textContaining('\u00B7'), findsWidgets);

      await tester.tap(find.text('Rules').last);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Repeated authentication failures'),
        findsWidgets,
      );
      expect(find.textContaining('R01 \u00B7'), findsWidgets);
    });

    testWidgets('alert investigation renders evidence, score and actions', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          const SecurityAlertDetailPage(alertId: 'demo-alert-1'),
          DemoSecurityRepository(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Alert investigation'), findsOneWidget);
      expect(find.text('Event evidence'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Risk-score explanation'),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.textContaining('Base 65'), findsOneWidget);
      await tester.drag(find.byType(ListView), const Offset(0, -700));
      await tester.pumpAndSettle();
      expect(find.text('Acknowledge'), findsOneWidget);
      expect(find.text('Resolve'), findsOneWidget);
      expect(find.text('Add note'), findsOneWidget);
    });
  });

  group('SecureGuard source hygiene', () {
    test('security screens contain no double-encoded text', () {
      const damaged = [
        '\u00C3\u201A',
        '\u00C3\u00A2',
        '\u00C3\u0192',
        '\u00E2\u20AC',
      ];
      final directory = Directory('lib/src/ui/security');
      expect(directory.existsSync(), isTrue);
      final offenders = <String>[];
      for (final entity in directory.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final content = entity.readAsStringSync();
        if (damaged.any(content.contains)) offenders.add(entity.path);
      }
      expect(offenders, isEmpty);
    });
  });
}
