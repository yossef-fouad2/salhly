enum SecuritySeverity {
  low('LOW'),
  medium('MEDIUM'),
  high('HIGH'),
  critical('CRITICAL');

  const SecuritySeverity(this.value);
  final String value;

  static SecuritySeverity parse(Object? value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => SecuritySeverity.low,
  );

  static SecuritySeverity fromScore(int score) => switch (score) {
    >= 75 => SecuritySeverity.critical,
    >= 50 => SecuritySeverity.high,
    >= 25 => SecuritySeverity.medium,
    _ => SecuritySeverity.low,
  };

  String get translationKey => 'secureguard.severity.${value.toLowerCase()}';
}

enum SecurityAlertStatus {
  newAlert('NEW'),
  acknowledged('ACKNOWLEDGED'),
  investigating('INVESTIGATING'),
  resolved('RESOLVED'),
  falsePositive('FALSE_POSITIVE');

  const SecurityAlertStatus(this.value);
  final String value;

  static SecurityAlertStatus parse(Object? value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => SecurityAlertStatus.newAlert,
  );

  String get translationKey =>
      'secureguard.status.${value.toLowerCase().replaceAll('_', '_')}';
}

enum SecurityOutcome {
  success('SUCCESS'),
  failure('FAILURE'),
  denied('DENIED'),
  unknown('UNKNOWN');

  const SecurityOutcome(this.value);
  final String value;

  static SecurityOutcome parse(Object? value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => SecurityOutcome.unknown,
  );
}

enum SecurityTrustLevel {
  trusted('trusted'),
  platform('platform'),
  unverified('unverified');

  const SecurityTrustLevel(this.value);
  final String value;

  static SecurityTrustLevel parse(Object? value) => values.firstWhere(
    (item) => item.value == value,
    orElse: () => SecurityTrustLevel.unverified,
  );
}

class SecurityCount {
  const SecurityCount({required this.label, required this.count});
  final String label;
  final int count;

  factory SecurityCount.fromJson(Map<String, dynamic> json) => SecurityCount(
    label: '${json['label'] ?? ''}',
    count: _int(json['count']),
  );

  static int _int(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value) ?? 0;
    return 0;
  }
}

class SecurityDailyActivity {
  const SecurityDailyActivity({
    required this.day,
    required this.events,
    required this.alerts,
  });
  final DateTime day;
  final int events;
  final int alerts;

  factory SecurityDailyActivity.fromJson(Map<String, dynamic> json) =>
      SecurityDailyActivity(
        day: _date(json['day']) ?? DateTime.now(),
        events: SecurityCount._int(json['events']),
        alerts: SecurityCount._int(json['alerts']),
      );
}

class SecurityEvent {
  const SecurityEvent({
    required this.id,
    required this.eventType,
    required this.source,
    required this.severity,
    required this.outcome,
    required this.description,
    required this.trustLevel,
    required this.createdAt,
    this.actorId,
    this.targetType,
    this.targetId,
    this.correlationId,
  });

  final String id;
  final String eventType;
  final String source;
  final SecuritySeverity severity;
  final SecurityOutcome outcome;
  final String description;
  final SecurityTrustLevel trustLevel;
  final DateTime createdAt;
  final String? actorId;
  final String? targetType;
  final String? targetId;
  final String? correlationId;

  bool get isUnverified => trustLevel == SecurityTrustLevel.unverified;

  factory SecurityEvent.fromJson(Map<String, dynamic> json) => SecurityEvent(
    id: '${json['id'] ?? ''}',
    eventType: '${json['event_type'] ?? 'UNKNOWN'}',
    source: '${json['source'] ?? 'unknown'}',
    severity: SecuritySeverity.parse(json['severity']),
    outcome: SecurityOutcome.parse(json['outcome']),
    description: '${json['description'] ?? ''}',
    trustLevel: SecurityTrustLevel.parse(json['trust_level']),
    createdAt: _date(json['created_at']) ?? DateTime.now(),
    actorId: json['actor_id'] as String?,
    targetType: json['target_type'] as String?,
    targetId: json['target_id'] as String?,
    correlationId: json['correlation_id'] as String?,
  );
}

class SecurityEventPage {
  const SecurityEventPage({
    required this.items,
    required this.hasMore,
    this.nextBefore,
    this.nextBeforeId,
  });
  final List<SecurityEvent> items;
  final bool hasMore;
  final DateTime? nextBefore;
  final String? nextBeforeId;

  factory SecurityEventPage.fromJson(Map<String, dynamic> json) =>
      SecurityEventPage(
        items: _list(json['items'])
            .map(SecurityEvent.fromJson)
            .where((item) => item.id.isNotEmpty)
            .toList(),
        hasMore: json['has_more'] == true,
        nextBefore: _date(json['next_before']),
        nextBeforeId: json['next_before_id'] as String?,
      );
}

class SecurityAlert {
  const SecurityAlert({
    required this.id,
    required this.eventId,
    required this.ruleId,
    required this.alertType,
    required this.severity,
    required this.riskScore,
    required this.title,
    required this.description,
    required this.status,
    required this.scoreExplanation,
    required this.createdAt,
    this.acknowledgedAt,
    this.resolvedAt,
  });
  final String id;
  final String eventId;
  final String ruleId;
  final String alertType;
  final SecuritySeverity severity;
  final int riskScore;
  final String title;
  final String description;
  final SecurityAlertStatus status;
  final String scoreExplanation;
  final DateTime createdAt;
  final DateTime? acknowledgedAt;
  final DateTime? resolvedAt;

  bool get isOpen => switch (status) {
    SecurityAlertStatus.newAlert ||
    SecurityAlertStatus.acknowledged ||
    SecurityAlertStatus.investigating => true,
    _ => false,
  };

  factory SecurityAlert.fromJson(Map<String, dynamic> json) => SecurityAlert(
    id: '${json['id'] ?? ''}',
    eventId: '${json['event_id'] ?? ''}',
    ruleId: '${json['rule_id'] ?? ''}',
    alertType: '${json['alert_type'] ?? ''}',
    severity: SecuritySeverity.parse(json['severity']),
    riskScore: SecurityCount._int(json['risk_score']),
    title: '${json['title'] ?? ''}',
    description: '${json['description'] ?? ''}',
    status: SecurityAlertStatus.parse(json['status']),
    scoreExplanation: '${json['score_explanation'] ?? ''}',
    createdAt: _date(json['created_at']) ?? DateTime.now(),
    acknowledgedAt: _date(json['acknowledged_at']),
    resolvedAt: _date(json['resolved_at']),
  );
}

class SecurityAlertPage {
  const SecurityAlertPage({
    required this.items,
    required this.hasMore,
    this.nextBefore,
    this.nextBeforeId,
  });
  final List<SecurityAlert> items;
  final bool hasMore;
  final DateTime? nextBefore;
  final String? nextBeforeId;

  factory SecurityAlertPage.fromJson(Map<String, dynamic> json) =>
      SecurityAlertPage(
        items: _list(json['items'])
            .map(SecurityAlert.fromJson)
            .where((item) => item.id.isNotEmpty)
            .toList(),
        hasMore: json['has_more'] == true,
        nextBefore: _date(json['next_before']),
        nextBeforeId: json['next_before_id'] as String?,
      );
}

class DetectionRule {
  const DetectionRule({
    required this.id,
    required this.ruleName,
    required this.alertType,
    required this.description,
    required this.eventType,
    required this.threshold,
    required this.timeWindowSeconds,
    required this.severity,
    required this.enabled,
    required this.configuration,
    required this.createdAt,
    required this.updatedAt,
  });
  final String id;
  final String ruleName;
  final String alertType;
  final String description;
  final String eventType;
  final int threshold;
  final int timeWindowSeconds;
  final SecuritySeverity severity;
  final bool enabled;
  final Map<String, dynamic> configuration;
  final DateTime createdAt;
  final DateTime updatedAt;

  factory DetectionRule.fromJson(Map<String, dynamic> json) => DetectionRule(
    id: '${json['id'] ?? ''}',
    ruleName: '${json['rule_name'] ?? ''}',
    alertType: '${json['alert_type'] ?? ''}',
    description: '${json['description'] ?? ''}',
    eventType: '${json['event_type'] ?? ''}',
    threshold: SecurityCount._int(json['threshold']),
    timeWindowSeconds: SecurityCount._int(json['time_window_seconds']),
    severity: SecuritySeverity.parse(json['severity']),
    enabled: json['enabled'] == true,
    configuration: _map(json['configuration']),
    createdAt: _date(json['created_at']) ?? DateTime.now(),
    updatedAt: _date(json['updated_at']) ?? DateTime.now(),
  );

  DetectionRule copyWith({
    bool? enabled,
    int? threshold,
    int? timeWindowSeconds,
    SecuritySeverity? severity,
    Map<String, dynamic>? configuration,
    DateTime? updatedAt,
  }) => DetectionRule(
    id: id,
    ruleName: ruleName,
    alertType: alertType,
    description: description,
    eventType: eventType,
    threshold: threshold ?? this.threshold,
    timeWindowSeconds: timeWindowSeconds ?? this.timeWindowSeconds,
    severity: severity ?? this.severity,
    enabled: enabled ?? this.enabled,
    configuration: configuration ?? this.configuration,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
}

class IncidentHistoryEntry {
  const IncidentHistoryEntry({
    required this.id,
    required this.administratorId,
    required this.action,
    required this.createdAt,
    this.investigationNotes,
    this.previousStatus,
    this.newStatus,
  });
  final String id;
  final String administratorId;
  final String action;
  final DateTime createdAt;
  final String? investigationNotes;
  final String? previousStatus;
  final String? newStatus;

  factory IncidentHistoryEntry.fromJson(Map<String, dynamic> json) =>
      IncidentHistoryEntry(
        id: '${json['id'] ?? ''}',
        administratorId: '${json['administrator_id'] ?? ''}',
        action: '${json['action'] ?? ''}',
        createdAt: _date(json['created_at']) ?? DateTime.now(),
        investigationNotes: json['investigation_notes'] as String?,
        previousStatus: json['previous_status'] as String?,
        newStatus: json['new_status'] as String?,
      );
}

class SecurityAlertDetail {
  const SecurityAlertDetail({
    required this.alert,
    required this.event,
    required this.rule,
    required this.relatedEvents,
    required this.history,
  });
  final SecurityAlert alert;
  final SecurityEvent event;
  final DetectionRule rule;
  final List<SecurityEvent> relatedEvents;
  final List<IncidentHistoryEntry> history;

  factory SecurityAlertDetail.fromJson(Map<String, dynamic> json) =>
      SecurityAlertDetail(
        alert: SecurityAlert.fromJson(_map(json['alert'])),
        event: SecurityEvent.fromJson(_map(json['event'])),
        rule: DetectionRule.fromJson(_map(json['rule'])),
        relatedEvents: _list(json['related_events'])
            .map(SecurityEvent.fromJson)
            .toList(),
        history: _list(json['history'])
            .map(IncidentHistoryEntry.fromJson)
            .toList(),
      );
}

class SecurityOverview {
  const SecurityOverview({
    required this.generatedAt,
    required this.totalEvents,
    required this.totalAlerts,
    required this.criticalAlerts,
    required this.highAlerts,
    required this.openIncidents,
    required this.resolvedIncidents,
    required this.falsePositives,
    required this.blockedOperations,
    required this.detectionLatencySeconds,
    required this.eventsBySeverity,
    required this.eventsByCategory,
    required this.eventsBySource,
    required this.dailyActivity,
    required this.recentEvents,
  });
  final DateTime generatedAt;
  final int totalEvents;
  final int totalAlerts;
  final int criticalAlerts;
  final int highAlerts;
  final int openIncidents;
  final int resolvedIncidents;
  final int falsePositives;
  final int blockedOperations;
  final double detectionLatencySeconds;
  final List<SecurityCount> eventsBySeverity;
  final List<SecurityCount> eventsByCategory;
  final List<SecurityCount> eventsBySource;
  final List<SecurityDailyActivity> dailyActivity;
  final List<SecurityEvent> recentEvents;

  factory SecurityOverview.fromJson(Map<String, dynamic> json) =>
      SecurityOverview(
        generatedAt: _date(json['generated_at']) ?? DateTime.now(),
        totalEvents: SecurityCount._int(json['total_events']),
        totalAlerts: SecurityCount._int(json['total_alerts']),
        criticalAlerts: SecurityCount._int(json['critical_alerts']),
        highAlerts: SecurityCount._int(json['high_alerts']),
        openIncidents: SecurityCount._int(json['open_incidents']),
        resolvedIncidents: SecurityCount._int(json['resolved_incidents']),
        falsePositives: SecurityCount._int(json['false_positives']),
        blockedOperations: SecurityCount._int(json['blocked_operations']),
        detectionLatencySeconds: _double(json['detection_latency_seconds']),
        eventsBySeverity: _list(json['events_by_severity'])
            .map(SecurityCount.fromJson)
            .toList(),
        eventsByCategory: _list(json['events_by_category'])
            .map(SecurityCount.fromJson)
            .toList(),
        eventsBySource: _list(json['events_by_source'])
            .map(SecurityCount.fromJson)
            .toList(),
        dailyActivity: _list(json['daily_activity'])
            .map(SecurityDailyActivity.fromJson)
            .toList(),
        recentEvents: _list(json['recent_events'])
            .map(SecurityEvent.fromJson)
            .toList(),
      );
}

class SecurityTestResult {
  const SecurityTestResult({
    required this.scenarioCode,
    required this.environment,
    required this.passed,
    required this.details,
    required this.executedAt,
  });
  final String scenarioCode;
  final String environment;
  final bool passed;
  final String details;
  final DateTime executedAt;

  factory SecurityTestResult.fromJson(Map<String, dynamic> json) =>
      SecurityTestResult(
        scenarioCode: '${json['scenario_code'] ?? ''}',
        environment: '${json['environment'] ?? ''}',
        passed: json['passed'] == true,
        details: '${json['details'] ?? ''}',
        executedAt: _date(json['executed_at']) ?? DateTime.now(),
      );
}

class SecurityReport {
  const SecurityReport({
    required this.generatedAt,
    required this.totalEvents,
    required this.totalAlerts,
    required this.suspiciousEvents,
    required this.detectionRatePercent,
    required this.falsePositiveRatePercent,
    required this.preventionRatePercent,
    required this.blockedOperations,
    required this.detectionLatencySeconds,
    required this.severityDistribution,
    required this.statusDistribution,
    required this.testScenarios,
  });
  final DateTime generatedAt;
  final int totalEvents;
  final int totalAlerts;
  final int suspiciousEvents;
  final double detectionRatePercent;
  final double falsePositiveRatePercent;
  final double preventionRatePercent;
  final int blockedOperations;
  final double detectionLatencySeconds;
  final List<SecurityCount> severityDistribution;
  final List<SecurityCount> statusDistribution;
  final List<SecurityTestResult> testScenarios;

  factory SecurityReport.fromJson(Map<String, dynamic> json) => SecurityReport(
    generatedAt: _date(json['generated_at']) ?? DateTime.now(),
    totalEvents: SecurityCount._int(json['total_events']),
    totalAlerts: SecurityCount._int(json['total_alerts']),
    suspiciousEvents: SecurityCount._int(json['suspicious_events']),
    detectionRatePercent: _double(json['detection_rate_percent']),
    falsePositiveRatePercent: _double(json['false_positive_rate_percent']),
    preventionRatePercent: _double(json['prevention_rate_percent']),
    blockedOperations: SecurityCount._int(json['blocked_operations']),
    detectionLatencySeconds: _double(json['detection_latency_seconds']),
    severityDistribution: _list(json['severity_distribution'])
        .map(SecurityCount.fromJson)
        .toList(),
    statusDistribution: _list(json['status_distribution'])
        .map(SecurityCount.fromJson)
        .toList(),
    testScenarios: _list(json['test_scenarios'])
        .map(SecurityTestResult.fromJson)
        .toList(),
  );
}

class SecurityRunResult {
  const SecurityRunResult({
    required this.started,
    required this.evaluatedRules,
    required this.alertsCreated,
    required this.authAuditProcessed,
    this.correlationId,
  });
  final bool started;
  final int evaluatedRules;
  final int alertsCreated;
  final int authAuditProcessed;
  final String? correlationId;

  factory SecurityRunResult.fromJson(Map<String, dynamic> json) =>
      SecurityRunResult(
        started: json['started'] != false,
        evaluatedRules: SecurityCount._int(json['evaluated_rules']),
        alertsCreated: SecurityCount._int(json['alerts_created']),
        authAuditProcessed: SecurityCount._int(json['auth_audit_processed']),
        correlationId: json['correlation_id'] as String?,
      );
}

class SecurityActionResult {
  const SecurityActionResult({required this.ok, this.reason});
  final bool ok;
  final String? reason;

  factory SecurityActionResult.fromJson(
    Map<String, dynamic> json, {
    required String successKey,
  }) => SecurityActionResult(
    ok: json[successKey] == true,
    reason: json['reason'] as String?,
  );
}

Map<String, dynamic> _map(Object? value) =>
    value is Map<String, dynamic> ? value : const <String, dynamic>{};

List<Map<String, dynamic>> _list(Object? value) => value is List
    ? value.whereType<Map<Object?, Object?>>().map((item) {
        return item.map((key, value) => MapEntry('$key', value));
      }).toList()
    : const <Map<String, dynamic>>[];

DateTime? _date(Object? value) =>
    value is String ? DateTime.tryParse(value)?.toLocal() : null;

double _double(Object? value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value) ?? 0;
  return 0;
}
