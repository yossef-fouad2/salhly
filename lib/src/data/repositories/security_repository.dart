import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/security_guard.dart';
import '../../utils/failure.dart';
import '../../utils/task_runner.dart';
import '../../utils/typedefs.dart';

abstract class SecurityRepository {
  bool get isDemo;

  FutureEither<bool> isAdmin();
  FutureEither<SecurityOverview> loadOverview();
  FutureEither<SecurityEventPage> loadEvents({
    int limit = 50,
    DateTime? before,
    String? beforeId,
    String? eventType,
    SecuritySeverity? severity,
    String? source,
    SecurityOutcome? outcome,
  });
  FutureEither<SecurityAlertPage> loadAlerts({
    int limit = 50,
    DateTime? before,
    String? beforeId,
    SecurityAlertStatus? status,
    SecuritySeverity? severity,
    String? ruleId,
  });
  FutureEither<SecurityAlertDetail> loadAlertDetail(String alertId);
  FutureEither<List<DetectionRule>> loadRules();
  FutureEither<bool> updateRule({
    required String ruleId,
    bool? enabled,
    int? threshold,
    int? windowSeconds,
    SecuritySeverity? severity,
    Map<String, dynamic>? configuration,
  });
  FutureEither<bool> updateAlertStatus({
    required String alertId,
    required SecurityAlertStatus status,
    String? notes,
  });
  FutureEither<bool> addIncidentNote({
    required String alertId,
    required String notes,
  });
  FutureEither<SecurityReport> loadReport();
  FutureEither<SecurityRunResult> runDetection();
  Stream<List<SecurityAlert>> watchAlerts();
  Stream<List<SecurityEvent>> watchEvents();
  Future<void> dispose();
}

class SupabaseSecurityRepository implements SecurityRepository {
  SupabaseSecurityRepository(this._client);

  final SupabaseClient _client;

  @override
  bool get isDemo => false;

  @override
  FutureEither<bool> isAdmin() => _run(() async {
    final value = await _client.rpc<Object?>('security_admin_status');
    return value == true;
  });

  @override
  FutureEither<SecurityOverview> loadOverview() => _run(() async {
    final value = await _client.rpc<Object?>('security_overview');
    return SecurityOverview.fromJson(_asMap(value));
  });

  @override
  FutureEither<SecurityEventPage> loadEvents({
    int limit = 50,
    DateTime? before,
    String? beforeId,
    String? eventType,
    SecuritySeverity? severity,
    String? source,
    SecurityOutcome? outcome,
  }) => _run(() async {
    final value = await _client.rpc<Object?>(
      'security_list_events',
      params: {
        'p_limit': limit.clamp(1, 100),
        'p_before_created_at': before?.toUtc().toIso8601String(),
        'p_before_id': beforeId,
        'p_event_type': eventType,
        'p_severity': severity?.value,
        'p_source': source,
        'p_outcome': outcome?.value,
      },
    );
    return SecurityEventPage.fromJson(_asMap(value));
  });

  @override
  FutureEither<SecurityAlertPage> loadAlerts({
    int limit = 50,
    DateTime? before,
    String? beforeId,
    SecurityAlertStatus? status,
    SecuritySeverity? severity,
    String? ruleId,
  }) => _run(() async {
    final value = await _client.rpc<Object?>(
      'security_list_alerts',
      params: {
        'p_limit': limit.clamp(1, 100),
        'p_before_created_at': before?.toUtc().toIso8601String(),
        'p_before_id': beforeId,
        'p_status': status?.value,
        'p_severity': severity?.value,
        'p_rule_id': ruleId,
      },
    );
    return SecurityAlertPage.fromJson(_asMap(value));
  });

  @override
  FutureEither<SecurityAlertDetail> loadAlertDetail(String alertId) =>
      _run(() async {
        final value = await _client.rpc<Object?>(
          'security_alert_detail',
          params: {'p_alert_id': alertId},
        );
        return SecurityAlertDetail.fromJson(_asMap(value));
      });

  @override
  FutureEither<List<DetectionRule>> loadRules() => _run(() async {
    final value = await _client.rpc<Object?>('security_list_detection_rules');
    return _asList(value).map(DetectionRule.fromJson).toList();
  });

  @override
  FutureEither<bool> updateRule({
    required String ruleId,
    bool? enabled,
    int? threshold,
    int? windowSeconds,
    SecuritySeverity? severity,
    Map<String, dynamic>? configuration,
  }) => _run(() async {
    final value = await _client.rpc<Object?>(
      'security_update_detection_rule',
      params: {
        'p_rule_id': ruleId,
        'p_enabled': enabled,
        'p_threshold': threshold,
        'p_window_seconds': windowSeconds,
        'p_severity': severity?.value,
        'p_configuration': configuration,
      },
    );
    final result = SecurityActionResult.fromJson(
      _asMap(value),
      successKey: 'updated',
    );
    if (!result.ok) {
      throw ServerFailure(_reasonKey(result.reason));
    }
    return true;
  });

  @override
  FutureEither<bool> updateAlertStatus({
    required String alertId,
    required SecurityAlertStatus status,
    String? notes,
  }) => _run(() async {
    final value = await _client.rpc<Object?>(
      'security_update_alert_status',
      params: {
        'p_alert_id': alertId,
        'p_status': status.value,
        'p_notes': notes,
      },
    );
    final result = SecurityActionResult.fromJson(
      _asMap(value),
      successKey: 'updated',
    );
    if (!result.ok) throw ServerFailure(_reasonKey(result.reason));
    return true;
  });

  @override
  FutureEither<bool> addIncidentNote({
    required String alertId,
    required String notes,
  }) => _run(() async {
    final value = await _client.rpc<Object?>(
      'security_add_incident_note',
      params: {'p_alert_id': alertId, 'p_notes': notes},
    );
    final result = SecurityActionResult.fromJson(
      _asMap(value),
      successKey: 'saved',
    );
    if (!result.ok) throw ServerFailure(_reasonKey(result.reason));
    return true;
  });

  @override
  FutureEither<SecurityReport> loadReport() => _run(() async {
    final value = await _client.rpc<Object?>('security_report');
    return SecurityReport.fromJson(_asMap(value));
  });

  @override
  FutureEither<SecurityRunResult> runDetection() => _run(() async {
    final value = await _client.rpc<Object?>('security_run_detection_admin');
    return SecurityRunResult.fromJson(_asMap(value));
  });

  @override
  Stream<List<SecurityAlert>> watchAlerts() {
    if (isDemo) return const Stream<List<SecurityAlert>>.empty();
    return _client
        .from('security_alerts')
        .stream(primaryKey: const ['id'])
        .order('created_at', ascending: false)
        .limit(50)
        .map((rows) {
          final alerts =
              rows
                  .map((row) => SecurityAlert.fromJson(row))
                  .where((alert) => alert.id.isNotEmpty)
                  .toList()
                ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
          return alerts;
        });
  }

  @override
  Stream<List<SecurityEvent>> watchEvents() {
    if (isDemo) return const Stream<List<SecurityEvent>>.empty();
    return _client
        .from('security_events')
        .stream(primaryKey: const ['id'])
        .order('created_at', ascending: false)
        .limit(50)
        .map((rows) {
          final events =
              rows
                  .map((row) => SecurityEvent.fromJson(row))
                  .where((event) => event.id.isNotEmpty)
                  .toList()
                ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
          return events;
        });
  }

  @override
  Future<void> dispose() async {}

  FutureEither<T> _run<T>(Future<T> Function() action) => runTask(() async {
    try {
      return await action();
    } on Failure {
      rethrow;
    } on PostgrestException catch (error) {
      throw _postgrestFailure(error);
    } on FunctionException catch (error) {
      throw ServerFailure(switch (error.status) {
        401 || 403 => 'security.errors.access',
        404 => 'security.errors.setup',
        _ => 'security.errors.load',
      });
    }
  });

  Failure _postgrestFailure(PostgrestException error) {
    if (error.code == '42501') {
      return const ServerFailure('security.errors.access');
    }
    if (error.code == 'P0002') {
      return const ServerFailure('security.errors.not_found');
    }
    if (const {'PGRST202', '42883', '42P01'}.contains(error.code)) {
      return const ServerFailure('security.errors.setup');
    }
    return const ServerFailure('security.errors.load');
  }

  Map<String, dynamic> _asMap(Object? value) =>
      value is Map<String, dynamic> ? value : const {};

  List<Map<String, dynamic>> _asList(Object? value) {
    if (value is! List) return const [];
    return value.whereType<Map<Object?, Object?>>().map((item) {
      return item.map((key, entry) => MapEntry('$key', entry));
    }).toList();
  }

  String _reasonKey(String? reason) => switch (reason) {
    'forbidden' => 'security.errors.access',
    'not_found' => 'security.errors.not_found',
    'invalid_transition' => 'security.errors.invalid_transition',
    'invalid_status' => 'security.errors.invalid_status',
    'invalid_notes' => 'security.errors.invalid_notes',
    'invalid_threshold' => 'security.errors.invalid_threshold',
    'invalid_window' => 'security.errors.invalid_window',
    'invalid_severity' => 'security.errors.invalid_severity',
    'invalid_configuration' => 'security.errors.invalid_configuration',
    'invalid_risk' => 'security.errors.invalid_risk',
    'invalid_title' => 'security.errors.invalid_title',
    'unverified_not_allowed' => 'security.errors.unverified_not_allowed',
    _ => 'security.errors.update_failed',
  };
}

class DemoSecurityRepository implements SecurityRepository {
  DemoSecurityRepository() {
    final now = DateTime.now();
    final sampleEvents = [
      SecurityEvent(
        id: 'demo-event-1',
        eventType: 'UNAUTHORIZED_RESOURCE_ACCESS',
        source: 'demo.database',
        severity: SecuritySeverity.high,
        outcome: SecurityOutcome.denied,
        description: 'Demo: a customer requested another customer\u2019s service request.',
        trustLevel: SecurityTrustLevel.trusted,
        createdAt: now.subtract(const Duration(minutes: 3)),
        actorId: 'demo-customer-a',
        targetType: 'service_request',
      ),
      SecurityEvent(
        id: 'demo-event-2',
        eventType: 'AUTH_LOGIN_FAILURE',
        source: 'demo.auth.audit',
        severity: SecuritySeverity.medium,
        outcome: SecurityOutcome.failure,
        description: 'Demo: repeated failed authentication attempts.',
        trustLevel: SecurityTrustLevel.platform,
        createdAt: now.subtract(const Duration(minutes: 12)),
        actorId: 'demo-customer-b',
        targetType: 'auth_session',
      ),
      SecurityEvent(
        id: 'demo-event-3',
        eventType: 'AI_INPUT_FLAGGED',
        source: 'demo.edge.ai',
        severity: SecuritySeverity.high,
        outcome: SecurityOutcome.failure,
        description: 'Demo: instruction-injection-like text was observed.',
        trustLevel: SecurityTrustLevel.trusted,
        createdAt: now.subtract(const Duration(hours: 1)),
        targetType: 'ai_diagnosis',
      ),
      SecurityEvent(
        id: 'demo-event-4',
        eventType: 'ACCESS_DENIED',
        source: 'demo.database',
        severity: SecuritySeverity.medium,
        outcome: SecurityOutcome.denied,
        description: 'Demo: a non-administrator tried to change alert status.',
        trustLevel: SecurityTrustLevel.trusted,
        createdAt: now.subtract(const Duration(hours: 2)),
        actorId: 'demo-provider',
        targetType: 'security_alert',
      ),
      SecurityEvent(
        id: 'demo-event-5',
        eventType: 'AUTH_LOGIN_FAILURE',
        source: 'demo.client',
        severity: SecuritySeverity.low,
        outcome: SecurityOutcome.unknown,
        description: 'Demo: unverified client telemetry is kept separate.',
        trustLevel: SecurityTrustLevel.unverified,
        createdAt: now.subtract(const Duration(hours: 4)),
        actorId: 'demo-customer-a',
      ),
      SecurityEvent(
        id: 'demo-event-6',
        eventType: 'SUSPICIOUS_REQUEST',
        source: 'demo.edge.ai',
        severity: SecuritySeverity.medium,
        outcome: SecurityOutcome.denied,
        description: 'Demo: repeated suspicious AI requests triggered temporary rate limiting.',
        trustLevel: SecurityTrustLevel.trusted,
        createdAt: now.subtract(const Duration(minutes: 7)),
        actorId: 'demo-customer-b',
        targetType: 'ai_diagnosis',
      ),
    ];
    _events.addAll(sampleEvents);
    _alerts.addAll([
      SecurityAlert(
        id: 'demo-alert-1',
        eventId: sampleEvents[0].id,
        ruleId: 'R02',
        alertType: 'BOLA_ATTEMPT',
        severity: SecuritySeverity.critical,
        riskScore: 85,
        title: 'Possible BOLA/IDOR access attempts',
        description: 'Repeated verified non-owner reads were recorded. This is a detection signal, not proof of compromise.',
        status: SecurityAlertStatus.newAlert,
        scoreExplanation:
            'Base 65 + (2 excess events x 10 per event) = 85/100.',
        createdAt: now.subtract(const Duration(minutes: 3)),
      ),
      SecurityAlert(
        id: 'demo-alert-2',
        eventId: sampleEvents[1].id,
        ruleId: 'R01',
        alertType: 'BRUTE_FORCE',
        severity: SecuritySeverity.high,
        riskScore: 60,
        title: 'Repeated authentication failures',
        description: 'Five platform authentication failures were observed in one window.',
        status: SecurityAlertStatus.acknowledged,
        scoreExplanation: 'Base 60 + (0 excess events x 8 per event) = 60/100.',
        createdAt: now.subtract(const Duration(minutes: 12)),
        acknowledgedAt: now.subtract(const Duration(minutes: 9)),
      ),
      SecurityAlert(
        id: 'demo-alert-3',
        eventId: sampleEvents[2].id,
        ruleId: 'R06',
        alertType: 'SUSPICIOUS_AI_INPUT',
        severity: SecuritySeverity.high,
        riskScore: 55,
        title: 'Suspicious AI input pattern',
        description: 'A fixed instruction-injection pattern was identified; no conversation content is stored.',
        status: SecurityAlertStatus.resolved,
        scoreExplanation: 'Base 55 + (0 excess events x 5 per event) = 55/100.',
        createdAt: now.subtract(const Duration(hours: 1)),
        acknowledgedAt: now.subtract(const Duration(minutes: 50)),
        resolvedAt: now.subtract(const Duration(minutes: 30)),
      ),
      SecurityAlert(
        id: 'demo-alert-4',
        eventId: sampleEvents[5].id,
        ruleId: 'R05',
        alertType: 'RESOURCE_ABUSE',
        severity: SecuritySeverity.medium,
        riskScore: 40,
        title: 'Temporary AI endpoint rate limit applied',
        description: 'Repeated suspicious requests triggered a five-minute endpoint cooldown for this demo account.',
        status: SecurityAlertStatus.investigating,
        scoreExplanation: 'Base 40 + (0 excess events x 5 per event) = 40/100.',
        createdAt: now.subtract(const Duration(minutes: 7)),
      ),
    ]);
  }

  final _events = <SecurityEvent>[];
  final _alerts = <SecurityAlert>[];
  final _rules = <DetectionRule>[
    DetectionRule(
      id: 'R01',
      ruleName: 'Repeated authentication failures',
      alertType: 'BRUTE_FORCE',
      description: 'Five or more failed authentication events in five minutes suggest brute force.',
      eventType: 'AUTH_LOGIN_FAILURE',
      threshold: 5,
      timeWindowSeconds: 300,
      severity: SecuritySeverity.high,
      enabled: true,
      configuration: const {'base_risk_score': 60, 'score_per_excess': 8},
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    ),
    DetectionRule(
      id: 'R02',
      ruleName: 'Unauthorized resource access',
      alertType: 'BOLA_ATTEMPT',
      description:
          'Verified authorization denials for resources owned by another user.',
      eventType: 'UNAUTHORIZED_RESOURCE_ACCESS',
      threshold: 3,
      timeWindowSeconds: 600,
      severity: SecuritySeverity.high,
      enabled: true,
      configuration: const {'base_risk_score': 65, 'score_per_excess': 10},
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    ),
    DetectionRule(
      id: 'R03',
      ruleName: 'Repeated permission abuse',
      alertType: 'PERMISSION_ABUSE',
      description: 'Repeated verified permission denials in a short window.',
      eventType: 'UNAUTHORIZED_RESOURCE_ACCESS',
      threshold: 5,
      timeWindowSeconds: 300,
      severity: SecuritySeverity.medium,
      enabled: true,
      configuration: const {'base_risk_score': 45, 'score_per_excess': 7},
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    ),
    DetectionRule(
      id: 'R04',
      ruleName: 'Privilege escalation attempt',
      alertType: 'PRIVILEGE_ESCALATION',
      description:
          'Verified unauthorized administrator or role change attempts.',
      eventType: 'ROLE_CHANGE_ATTEMPT',
      threshold: 1,
      timeWindowSeconds: 300,
      severity: SecuritySeverity.critical,
      enabled: true,
      configuration: const {'base_risk_score': 90, 'score_per_excess': 2},
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    ),
    DetectionRule(
      id: 'R05',
      ruleName: 'Abusive request volume',
      alertType: 'RESOURCE_ABUSE',
      description: 'Trusted counters observed a burst of write activity.',
      eventType: 'SUSPICIOUS_REQUEST',
      threshold: 1,
      timeWindowSeconds: 300,
      severity: SecuritySeverity.medium,
      enabled: true,
      configuration: const {'base_risk_score': 40, 'score_per_excess': 5},
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    ),
    DetectionRule(
      id: 'R06',
      ruleName: 'Suspicious AI input',
      alertType: 'SUSPICIOUS_AI_INPUT',
      description: 'Instruction-injection-like patterns in AI input.',
      eventType: 'AI_INPUT_FLAGGED',
      threshold: 1,
      timeWindowSeconds: 600,
      severity: SecuritySeverity.high,
      enabled: true,
      configuration: const {'base_risk_score': 55, 'score_per_excess': 5},
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    ),
  ];

  @override
  bool get isDemo => true;

  @override
  FutureEither<bool> isAdmin() => runTask(() async => true);

  @override
  FutureEither<SecurityOverview> loadOverview() => runTask(() async {
    final now = DateTime.now();
    final daily = List.generate(14, (index) {
      final day = DateTime(
        now.year,
        now.month,
        now.day,
      ).subtract(Duration(days: 13 - index));
      final events = _events
          .where(
            (event) =>
                event.createdAt.year == day.year &&
                event.createdAt.month == day.month &&
                event.createdAt.day == day.day,
          )
          .length;
      final alerts = _alerts
          .where(
            (alert) =>
                alert.createdAt.year == day.year &&
                alert.createdAt.month == day.month &&
                alert.createdAt.day == day.day,
          )
          .length;
      return SecurityDailyActivity(day: day, events: events, alerts: alerts);
    });
    return SecurityOverview(
      generatedAt: now,
      totalEvents: _events.length,
      totalAlerts: _alerts.length,
      criticalAlerts: _alerts
          .where((alert) => alert.severity == SecuritySeverity.critical)
          .length,
      highAlerts: _alerts
          .where((alert) => alert.severity == SecuritySeverity.high)
          .length,
      openIncidents: _alerts.where((alert) => alert.isOpen).length,
      resolvedIncidents: _alerts
          .where((alert) => alert.status == SecurityAlertStatus.resolved)
          .length,
      falsePositives: _alerts
          .where((alert) => alert.status == SecurityAlertStatus.falsePositive)
          .length,
      blockedOperations: _events
          .where((event) => event.outcome == SecurityOutcome.denied)
          .length,
      detectionLatencySeconds: 2.4,
      eventsBySeverity: _countBy(_events.map((event) => event.severity.value)),
      eventsByCategory: _countBy(
        _events.map((event) => event.eventType.split('_').first),
      ),
      eventsBySource: _countBy(_events.map((event) => event.source)),
      dailyActivity: daily,
      recentEvents: _events.take(5).toList(),
    );
  });

  @override
  FutureEither<SecurityEventPage> loadEvents({
    int limit = 50,
    DateTime? before,
    String? beforeId,
    String? eventType,
    SecuritySeverity? severity,
    String? source,
    SecurityOutcome? outcome,
  }) => runTask(() async {
    final filtered =
        _events
            .where((event) => eventType == null || event.eventType == eventType)
            .where((event) => severity == null || event.severity == severity)
            .where((event) => source == null || event.source == source)
            .where((event) => outcome == null || event.outcome == outcome)
            .toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return SecurityEventPage(
      items: filtered.take(limit).toList(),
      hasMore: false,
    );
  });

  @override
  FutureEither<SecurityAlertPage> loadAlerts({
    int limit = 50,
    DateTime? before,
    String? beforeId,
    SecurityAlertStatus? status,
    SecuritySeverity? severity,
    String? ruleId,
  }) => runTask(() async {
    final filtered =
        _alerts
            .where((alert) => status == null || alert.status == status)
            .where((alert) => severity == null || alert.severity == severity)
            .where((alert) => ruleId == null || alert.ruleId == ruleId)
            .toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return SecurityAlertPage(
      items: filtered.take(limit).toList(),
      hasMore: false,
    );
  });

  @override
  FutureEither<SecurityAlertDetail> loadAlertDetail(String alertId) =>
      runTask(() async {
        final alert = _alerts.firstWhere((item) => item.id == alertId);
        final event = _events.firstWhere((item) => item.id == alert.eventId);
        final rule = _rules.firstWhere((item) => item.id == alert.ruleId);
        return SecurityAlertDetail(
          alert: alert,
          event: event,
          rule: rule,
          relatedEvents: _events
              .where((item) => item.eventType == event.eventType)
              .toList(),
          history: const [],
        );
      });

  @override
  FutureEither<List<DetectionRule>> loadRules() =>
      runTask(() async => List<DetectionRule>.unmodifiable(_rules));

  @override
  FutureEither<bool> updateRule({
    required String ruleId,
    bool? enabled,
    int? threshold,
    int? windowSeconds,
    SecuritySeverity? severity,
    Map<String, dynamic>? configuration,
  }) => runTask(() async {
    final index = _rules.indexWhere((rule) => rule.id == ruleId);
    if (index < 0) throw const ServerFailure('security.errors.not_found');
    _rules[index] = _rules[index].copyWith(
      enabled: enabled,
      threshold: threshold,
      timeWindowSeconds: windowSeconds,
      severity: severity,
      configuration: configuration,
      updatedAt: DateTime.now(),
    );
    return true;
  });

  @override
  FutureEither<bool> updateAlertStatus({
    required String alertId,
    required SecurityAlertStatus status,
    String? notes,
  }) => runTask(() async {
    final index = _alerts.indexWhere((alert) => alert.id == alertId);
    if (index < 0) throw const ServerFailure('security.errors.not_found');
    final alert = _alerts[index];
    final now = DateTime.now();
    _alerts[index] = SecurityAlert(
      id: alert.id,
      eventId: alert.eventId,
      ruleId: alert.ruleId,
      alertType: alert.alertType,
      severity: alert.severity,
      riskScore: alert.riskScore,
      title: alert.title,
      description: alert.description,
      status: status,
      scoreExplanation: alert.scoreExplanation,
      createdAt: alert.createdAt,
      acknowledgedAt: alert.acknowledgedAt ?? now,
      resolvedAt:
          status == SecurityAlertStatus.resolved ||
              status == SecurityAlertStatus.falsePositive
          ? now
          : null,
    );
    return true;
  });

  @override
  FutureEither<bool> addIncidentNote({
    required String alertId,
    required String notes,
  }) => runTask(() async {
    if (!_alerts.any((alert) => alert.id == alertId)) {
      throw const ServerFailure('security.errors.not_found');
    }
    return true;
  });

  @override
  FutureEither<SecurityReport> loadReport() => runTask(() async {
    final closed = _alerts
        .where(
          (alert) =>
              alert.status == SecurityAlertStatus.resolved ||
              alert.status == SecurityAlertStatus.falsePositive,
        )
        .length;
    final falsePositive = _alerts
        .where((alert) => alert.status == SecurityAlertStatus.falsePositive)
        .length;
    return SecurityReport(
      generatedAt: DateTime.now(),
      totalEvents: _events.length,
      totalAlerts: _alerts.length,
      suspiciousEvents: _events
          .where((event) => event.trustLevel != SecurityTrustLevel.unverified)
          .length,
      detectionRatePercent: 100,
      falsePositiveRatePercent: closed == 0 ? 0 : falsePositive / closed * 100,
      preventionRatePercent: 60,
      blockedOperations: _events
          .where((event) => event.outcome == SecurityOutcome.denied)
          .length,
      detectionLatencySeconds: 2.4,
      severityDistribution: _countBy(
        _alerts.map((alert) => alert.severity.value),
      ),
      statusDistribution: _countBy(_alerts.map((alert) => alert.status.value)),
      testScenarios: const [],
    );
  });

  @override
  FutureEither<SecurityRunResult> runDetection() => runTask(
    () async => const SecurityRunResult(
      started: true,
      evaluatedRules: 6,
      alertsCreated: 0,
      authAuditProcessed: 0,
    ),
  );

  @override
  Stream<List<SecurityAlert>> watchAlerts() =>
      const Stream<List<SecurityAlert>>.empty();

  @override
  Stream<List<SecurityEvent>> watchEvents() =>
      const Stream<List<SecurityEvent>>.empty();

  @override
  Future<void> dispose() async {}

  List<SecurityCount> _countBy(Iterable<String> values) {
    final counts = <String, int>{};
    for (final value in values) {
      counts[value] = (counts[value] ?? 0) + 1;
    }
    return counts.entries
        .map((entry) => SecurityCount(label: entry.key, count: entry.value))
        .toList()
      ..sort((a, b) => b.count.compareTo(a.count));
  }
}
