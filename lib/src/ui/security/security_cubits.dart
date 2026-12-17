import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../data/models/security_guard.dart';
import '../../data/repositories/security_repository.dart';

class SecurityOverviewState extends Equatable {
  const SecurityOverviewState({
    this.isLoading = false,
    this.overview,
    this.errorMessage,
    this.realtimeError = false,
  });
  final bool isLoading;
  final SecurityOverview? overview;
  final String? errorMessage;
  final bool realtimeError;

  SecurityOverviewState copyWith({
    bool? isLoading,
    SecurityOverview? overview,
    String? errorMessage,
    bool? realtimeError,
    bool clearError = false,
  }) => SecurityOverviewState(
    isLoading: isLoading ?? this.isLoading,
    overview: overview ?? this.overview,
    errorMessage: clearError ? null : errorMessage ?? this.errorMessage,
    realtimeError: realtimeError ?? this.realtimeError,
  );

  @override
  List<Object?> get props => [isLoading, overview, errorMessage, realtimeError];
}

class SecurityOverviewCubit extends Cubit<SecurityOverviewState> {
  SecurityOverviewCubit(this._repository)
    : super(const SecurityOverviewState());

  final SecurityRepository _repository;
  StreamSubscription<List<SecurityAlert>>? _alerts;
  Timer? _refreshTimer;

  Future<void> load({bool silent = false}) async {
    if (state.isLoading) return;
    if (!silent) emit(state.copyWith(isLoading: true, clearError: true));
    final result = await _repository.loadOverview();
    if (isClosed) return;
    result.fold(
      (failure) =>
          emit(state.copyWith(isLoading: false, errorMessage: failure.message)),
      (overview) => emit(
        state.copyWith(isLoading: false, overview: overview, clearError: true),
      ),
    );
    _subscribe();
  }

  void _subscribe() {
    _alerts ??= _repository.watchAlerts().listen(
      (_) {
        if (state.realtimeError) emit(state.copyWith(realtimeError: false));
        _refreshTimer?.cancel();
        _refreshTimer = Timer(const Duration(milliseconds: 500), () {
          if (!isClosed) load(silent: true);
        });
      },
      onError: (Object _) {
        _releaseRealtime();
        if (!isClosed) emit(state.copyWith(realtimeError: true));
      },
    );
  }

  void _releaseRealtime() {
    final subscription = _alerts;
    _alerts = null;
    subscription?.cancel();
  }

  @override
  Future<void> close() async {
    _refreshTimer?.cancel();
    await _alerts?.cancel();
    return super.close();
  }
}

class SecurityEventsState extends Equatable {
  const SecurityEventsState({
    this.isLoading = false,
    this.isLoadingMore = false,
    this.items = const [],
    this.hasMore = false,
    this.nextBefore,
    this.nextBeforeId,
    this.errorMessage,
    this.eventType,
    this.severity,
    this.source,
    this.outcome,
    this.realtimeError = false,
  });
  final bool isLoading;
  final bool isLoadingMore;
  final List<SecurityEvent> items;
  final bool hasMore;
  final DateTime? nextBefore;
  final String? nextBeforeId;
  final String? errorMessage;
  final String? eventType;
  final SecuritySeverity? severity;
  final String? source;
  final SecurityOutcome? outcome;
  final bool realtimeError;

  SecurityEventsState copyWith({
    bool? isLoading,
    bool? isLoadingMore,
    List<SecurityEvent>? items,
    bool? hasMore,
    DateTime? nextBefore,
    String? nextBeforeId,
    String? errorMessage,
    String? eventType,
    SecuritySeverity? severity,
    String? source,
    SecurityOutcome? outcome,
    bool? realtimeError,
    bool clearFilters = false,
    bool clearError = false,
  }) => SecurityEventsState(
    isLoading: isLoading ?? this.isLoading,
    isLoadingMore: isLoadingMore ?? this.isLoadingMore,
    items: items ?? this.items,
    hasMore: hasMore ?? this.hasMore,
    nextBefore: nextBefore ?? this.nextBefore,
    nextBeforeId: nextBeforeId ?? this.nextBeforeId,
    errorMessage: clearError ? null : errorMessage ?? this.errorMessage,
    eventType: clearFilters ? null : eventType ?? this.eventType,
    severity: clearFilters ? null : severity ?? this.severity,
    source: clearFilters ? null : source ?? this.source,
    outcome: clearFilters ? null : outcome ?? this.outcome,
    realtimeError: realtimeError ?? this.realtimeError,
  );

  @override
  List<Object?> get props => [
    isLoading,
    isLoadingMore,
    items,
    hasMore,
    nextBefore,
    nextBeforeId,
    errorMessage,
    eventType,
    severity,
    source,
    outcome,
    realtimeError,
  ];
}

class SecurityEventsCubit extends Cubit<SecurityEventsState> {
  SecurityEventsCubit(this._repository) : super(const SecurityEventsState());

  final SecurityRepository _repository;
  StreamSubscription<List<SecurityEvent>>? _events;
  Timer? _refreshTimer;

  Future<void> load() async {
    emit(state.copyWith(isLoading: true, clearError: true));
    final result = await _repository.loadEvents(
      eventType: state.eventType,
      severity: state.severity,
      source: state.source,
      outcome: state.outcome,
    );
    if (isClosed) return;
    result.fold(
      (failure) =>
          emit(state.copyWith(isLoading: false, errorMessage: failure.message)),
      (page) => emit(
        state.copyWith(
          isLoading: false,
          items: page.items,
          hasMore: page.hasMore,
          nextBefore: page.nextBefore,
          nextBeforeId: page.nextBeforeId,
          clearError: true,
        ),
      ),
    );
    _subscribe();
  }

  Future<void> loadMore() async {
    if (state.isLoadingMore || !state.hasMore) return;
    emit(state.copyWith(isLoadingMore: true));
    final result = await _repository.loadEvents(
      before: state.nextBefore,
      beforeId: state.nextBeforeId,
      eventType: state.eventType,
      severity: state.severity,
      source: state.source,
      outcome: state.outcome,
    );
    if (isClosed) return;
    result.fold(
      (failure) => emit(
        state.copyWith(isLoadingMore: false, errorMessage: failure.message),
      ),
      (page) => emit(
        state.copyWith(
          isLoadingMore: false,
          items: [...state.items, ...page.items],
          hasMore: page.hasMore,
          nextBefore: page.nextBefore,
          nextBeforeId: page.nextBeforeId,
          clearError: true,
        ),
      ),
    );
  }

  Future<void> setFilters({
    String? eventType,
    SecuritySeverity? severity,
    String? source,
    SecurityOutcome? outcome,
    bool clear = false,
  }) async {
    emit(
      SecurityEventsState(
        isLoading: state.isLoading,
        eventType: clear ? null : eventType,
        severity: clear ? null : severity,
        source: clear ? null : source,
        outcome: clear ? null : outcome,
      ),
    );
    await load();
  }

  void _subscribe() {
    _events ??= _repository.watchEvents().listen(
      (_) {
        if (state.realtimeError) emit(state.copyWith(realtimeError: false));
        _refreshTimer?.cancel();
        _refreshTimer = Timer(const Duration(milliseconds: 600), () {
          if (!isClosed) load();
        });
      },
      onError: (Object _) {
        _releaseRealtime();
        if (!isClosed) emit(state.copyWith(realtimeError: true));
      },
    );
  }

  void _releaseRealtime() {
    final subscription = _events;
    _events = null;
    subscription?.cancel();
  }

  @override
  Future<void> close() async {
    _refreshTimer?.cancel();
    await _events?.cancel();
    return super.close();
  }
}

class SecurityAlertsState extends Equatable {
  const SecurityAlertsState({
    this.isLoading = false,
    this.isLoadingMore = false,
    this.items = const [],
    this.hasMore = false,
    this.nextBefore,
    this.nextBeforeId,
    this.errorMessage,
    this.status,
    this.severity,
    this.ruleId,
    this.realtimeError = false,
  });
  final bool isLoading;
  final bool isLoadingMore;
  final List<SecurityAlert> items;
  final bool hasMore;
  final DateTime? nextBefore;
  final String? nextBeforeId;
  final String? errorMessage;
  final SecurityAlertStatus? status;
  final SecuritySeverity? severity;
  final String? ruleId;
  final bool realtimeError;

  SecurityAlertsState copyWith({
    bool? isLoading,
    bool? isLoadingMore,
    List<SecurityAlert>? items,
    bool? hasMore,
    DateTime? nextBefore,
    String? nextBeforeId,
    String? errorMessage,
    SecurityAlertStatus? status,
    SecuritySeverity? severity,
    String? ruleId,
    bool? realtimeError,
    bool clearFilters = false,
    bool clearError = false,
  }) => SecurityAlertsState(
    isLoading: isLoading ?? this.isLoading,
    isLoadingMore: isLoadingMore ?? this.isLoadingMore,
    items: items ?? this.items,
    hasMore: hasMore ?? this.hasMore,
    nextBefore: nextBefore ?? this.nextBefore,
    nextBeforeId: nextBeforeId ?? this.nextBeforeId,
    errorMessage: clearError ? null : errorMessage ?? this.errorMessage,
    status: clearFilters ? null : status ?? this.status,
    severity: clearFilters ? null : severity ?? this.severity,
    ruleId: clearFilters ? null : ruleId ?? this.ruleId,
    realtimeError: realtimeError ?? this.realtimeError,
  );

  @override
  List<Object?> get props => [
    isLoading,
    isLoadingMore,
    items,
    hasMore,
    nextBefore,
    nextBeforeId,
    errorMessage,
    status,
    severity,
    ruleId,
    realtimeError,
  ];
}

class SecurityAlertsCubit extends Cubit<SecurityAlertsState> {
  SecurityAlertsCubit(this._repository) : super(const SecurityAlertsState());

  final SecurityRepository _repository;
  StreamSubscription<List<SecurityAlert>>? _alerts;
  Timer? _refreshTimer;

  Future<void> load() async {
    emit(state.copyWith(isLoading: true, clearError: true));
    final result = await _repository.loadAlerts(
      status: state.status,
      severity: state.severity,
      ruleId: state.ruleId,
    );
    if (isClosed) return;
    result.fold(
      (failure) =>
          emit(state.copyWith(isLoading: false, errorMessage: failure.message)),
      (page) => emit(
        state.copyWith(
          isLoading: false,
          items: page.items,
          hasMore: page.hasMore,
          nextBefore: page.nextBefore,
          nextBeforeId: page.nextBeforeId,
          clearError: true,
        ),
      ),
    );
    _subscribe();
  }

  Future<void> loadMore() async {
    if (state.isLoadingMore || !state.hasMore) return;
    emit(state.copyWith(isLoadingMore: true));
    final result = await _repository.loadAlerts(
      before: state.nextBefore,
      beforeId: state.nextBeforeId,
      status: state.status,
      severity: state.severity,
      ruleId: state.ruleId,
    );
    if (isClosed) return;
    result.fold(
      (failure) => emit(
        state.copyWith(isLoadingMore: false, errorMessage: failure.message),
      ),
      (page) => emit(
        state.copyWith(
          isLoadingMore: false,
          items: [...state.items, ...page.items],
          hasMore: page.hasMore,
          nextBefore: page.nextBefore,
          nextBeforeId: page.nextBeforeId,
          clearError: true,
        ),
      ),
    );
  }

  Future<void> setFilters({
    SecurityAlertStatus? status,
    SecuritySeverity? severity,
    String? ruleId,
    bool clear = false,
  }) async {
    emit(
      SecurityAlertsState(
        isLoading: state.isLoading,
        status: clear ? null : status,
        severity: clear ? null : severity,
        ruleId: clear ? null : ruleId,
      ),
    );
    await load();
  }

  void _subscribe() {
    _alerts ??= _repository.watchAlerts().listen(
      (_) {
        if (state.realtimeError) emit(state.copyWith(realtimeError: false));
        _refreshTimer?.cancel();
        _refreshTimer = Timer(const Duration(milliseconds: 500), () {
          if (!isClosed) load();
        });
      },
      onError: (Object _) {
        _releaseRealtime();
        if (!isClosed) emit(state.copyWith(realtimeError: true));
      },
    );
  }

  void _releaseRealtime() {
    final subscription = _alerts;
    _alerts = null;
    subscription?.cancel();
  }

  @override
  Future<void> close() async {
    _refreshTimer?.cancel();
    await _alerts?.cancel();
    return super.close();
  }
}

class SecurityAlertDetailState extends Equatable {
  const SecurityAlertDetailState({
    this.isLoading = false,
    this.detail,
    this.errorMessage,
    this.isSaving = false,
    this.actionError,
  });
  final bool isLoading;
  final SecurityAlertDetail? detail;
  final String? errorMessage;
  final bool isSaving;
  final String? actionError;

  SecurityAlertDetailState copyWith({
    bool? isLoading,
    SecurityAlertDetail? detail,
    String? errorMessage,
    bool? isSaving,
    String? actionError,
    bool clearError = false,
  }) => SecurityAlertDetailState(
    isLoading: isLoading ?? this.isLoading,
    detail: detail ?? this.detail,
    errorMessage: clearError ? null : errorMessage ?? this.errorMessage,
    isSaving: isSaving ?? this.isSaving,
    actionError: clearError ? null : actionError ?? this.actionError,
  );

  @override
  List<Object?> get props => [
    isLoading,
    detail,
    errorMessage,
    isSaving,
    actionError,
  ];
}

class SecurityAlertDetailCubit extends Cubit<SecurityAlertDetailState> {
  SecurityAlertDetailCubit(this._repository, this.alertId)
    : super(const SecurityAlertDetailState());

  final SecurityRepository _repository;
  final String alertId;
  StreamSubscription<List<SecurityAlert>>? _alerts;
  Timer? _refreshTimer;

  Future<void> load() async {
    emit(state.copyWith(isLoading: true, clearError: true));
    final result = await _repository.loadAlertDetail(alertId);
    if (isClosed) return;
    result.fold(
      (failure) =>
          emit(state.copyWith(isLoading: false, errorMessage: failure.message)),
      (detail) => emit(
        state.copyWith(isLoading: false, detail: detail, clearError: true),
      ),
    );
    _alerts ??= _repository.watchAlerts().listen((alerts) {
      if (!alerts.any((alert) => alert.id == alertId)) return;
      _refreshTimer?.cancel();
      _refreshTimer = Timer(const Duration(milliseconds: 400), () {
        if (!isClosed) load();
      });
    }, onError: (Object _) {
      final subscription = _alerts;
      _alerts = null;
      subscription?.cancel();
    });
  }

  Future<String?> updateStatus(
    SecurityAlertStatus status,
    String? notes,
  ) async {
    if (state.isSaving) return null;
    emit(state.copyWith(isSaving: true, clearError: true));
    final result = await _repository.updateAlertStatus(
      alertId: alertId,
      status: status,
      notes: notes,
    );
    if (isClosed) return null;
    final error = result.fold((failure) => failure.message, (_) => null);
    emit(state.copyWith(isSaving: false, actionError: error));
    if (error == null) await load();
    return error;
  }

  Future<String?> addNote(String notes) async {
    if (state.isSaving) return null;
    emit(state.copyWith(isSaving: true, clearError: true));
    final result = await _repository.addIncidentNote(
      alertId: alertId,
      notes: notes,
    );
    if (isClosed) return null;
    final error = result.fold((failure) => failure.message, (_) => null);
    emit(state.copyWith(isSaving: false, actionError: error));
    if (error == null) await load();
    return error;
  }

  @override
  Future<void> close() async {
    _refreshTimer?.cancel();
    await _alerts?.cancel();
    return super.close();
  }
}

class SecurityRulesState extends Equatable {
  const SecurityRulesState({
    this.isLoading = false,
    this.items = const [],
    this.errorMessage,
    this.busyRuleId,
  });
  final bool isLoading;
  final List<DetectionRule> items;
  final String? errorMessage;
  final String? busyRuleId;

  SecurityRulesState copyWith({
    bool? isLoading,
    List<DetectionRule>? items,
    String? errorMessage,
    String? busyRuleId,
    bool clearError = false,
  }) => SecurityRulesState(
    isLoading: isLoading ?? this.isLoading,
    items: items ?? this.items,
    errorMessage: clearError ? null : errorMessage ?? this.errorMessage,
    busyRuleId: busyRuleId ?? this.busyRuleId,
  );

  @override
  List<Object?> get props => [isLoading, items, errorMessage, busyRuleId];
}

class SecurityRulesCubit extends Cubit<SecurityRulesState> {
  SecurityRulesCubit(this._repository) : super(const SecurityRulesState());

  final SecurityRepository _repository;

  Future<void> load() async {
    emit(state.copyWith(isLoading: true, clearError: true));
    final result = await _repository.loadRules();
    if (isClosed) return;
    result.fold(
      (failure) =>
          emit(state.copyWith(isLoading: false, errorMessage: failure.message)),
      (rules) => emit(
        state.copyWith(isLoading: false, items: rules, clearError: true),
      ),
    );
  }

  Future<String?> update(
    DetectionRule rule, {
    bool? enabled,
    int? threshold,
    int? windowSeconds,
    SecuritySeverity? severity,
    Map<String, dynamic>? configuration,
  }) async {
    emit(state.copyWith(busyRuleId: rule.id, clearError: true));
    final result = await _repository.updateRule(
      ruleId: rule.id,
      enabled: enabled,
      threshold: threshold,
      windowSeconds: windowSeconds,
      severity: severity,
      configuration: configuration,
    );
    if (isClosed) return null;
    final error = result.fold((failure) => failure.message, (_) => null);
    if (error == null) {
      await load();
    } else {
      emit(state.copyWith(busyRuleId: null, errorMessage: error));
    }
    return error;
  }

  @override
  Future<void> close() async {
    emit(state.copyWith(busyRuleId: null));
    return super.close();
  }
}

class SecurityReportsState extends Equatable {
  const SecurityReportsState({
    this.isLoading = false,
    this.report,
    this.errorMessage,
    this.isRunning = false,
    this.runMessage,
  });
  final bool isLoading;
  final SecurityReport? report;
  final String? errorMessage;
  final bool isRunning;
  final String? runMessage;

  SecurityReportsState copyWith({
    bool? isLoading,
    SecurityReport? report,
    String? errorMessage,
    bool? isRunning,
    String? runMessage,
    bool clearError = false,
    bool clearRunMessage = false,
  }) => SecurityReportsState(
    isLoading: isLoading ?? this.isLoading,
    report: report ?? this.report,
    errorMessage: clearError ? null : errorMessage ?? this.errorMessage,
    isRunning: isRunning ?? this.isRunning,
    runMessage: clearRunMessage ? null : runMessage ?? this.runMessage,
  );

  @override
  List<Object?> get props => [
    isLoading,
    report,
    errorMessage,
    isRunning,
    runMessage,
  ];
}

class SecurityReportsCubit extends Cubit<SecurityReportsState> {
  SecurityReportsCubit(this._repository) : super(const SecurityReportsState());

  final SecurityRepository _repository;

  Future<void> load() async {
    emit(
      state.copyWith(isLoading: true, clearError: true, clearRunMessage: true),
    );
    final result = await _repository.loadReport();
    if (isClosed) return;
    result.fold(
      (failure) =>
          emit(state.copyWith(isLoading: false, errorMessage: failure.message)),
      (report) => emit(
        state.copyWith(isLoading: false, report: report, clearError: true),
      ),
    );
  }

  Future<String?> runDetection() async {
    if (state.isRunning) return null;
    emit(
      state.copyWith(isRunning: true, clearError: true, clearRunMessage: true),
    );
    final result = await _repository.runDetection();
    if (isClosed) return null;
    final error = result.fold((failure) => failure.message, (run) {
      emit(
        state.copyWith(
          isRunning: false,
          runMessage: 'secureguard.reports.run_result',
        ),
      );
      return null;
    });
    if (error != null) {
      emit(state.copyWith(isRunning: false, errorMessage: error));
    }
    await load();
    return error;
  }
}
