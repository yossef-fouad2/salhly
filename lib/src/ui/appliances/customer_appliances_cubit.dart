import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../data/models/maintenance.dart';
import '../../data/models/user_model.dart';
import '../../data/repositories/maintenance_repository.dart';
import '../../utils/failure.dart';
import '../auth/bloc/session_bloc.dart';
import '../marketplace/marketplace_session.dart';

enum ApplianceOperation { idle, loading, saving }

class CustomerAppliancesState extends Equatable {
  const CustomerAppliancesState({
    this.appliances = const [],
    this.catalog = const [],
    this.loaded = false,
    this.recordsFresh = false,
    this.catalogFresh = false,
    this.selectedApplianceId,
    this.activityRevision = 0,
    this.draft,
    this.initialDraft,
    this.operation = ApplianceOperation.idle,
    this.uncertain = false,
    this.reloadRequired = false,
    this.errorMessage,
    this.notice,
    this.revoked = false,
  });

  final List<CustomerAppliance> appliances;
  final List<MaintenanceCategory> catalog;
  final bool loaded;
  final bool recordsFresh;
  final bool catalogFresh;
  final String? selectedApplianceId;
  final int activityRevision;
  final ApplianceDraft? draft;
  final ApplianceDraft? initialDraft;
  final ApplianceOperation operation;
  final bool uncertain;
  final bool reloadRequired;
  final String? errorMessage;
  final String? notice;
  final bool revoked;

  bool get busy => operation != ApplianceOperation.idle;
  bool get dirty => draft != null && draft != initialDraft;
  bool get canManage =>
      !revoked && !busy && !uncertain && !reloadRequired && recordsFresh;
  bool get canNavigate => canManage && draft == null;
  CustomerAppliance? get selectedAppliance => appliances
      .where((appliance) => appliance.id == selectedApplianceId)
      .firstOrNull;
  List<CustomerAppliance> get orderedAppliances => [
    ?selectedAppliance,
    ...appliances.where((appliance) => appliance.id != selectedApplianceId),
  ];
  Map<String, String> get serviceQuery {
    final appliance = selectedAppliance;
    if (!recordsFresh || appliance == null) return const {};
    final category = catalogFresh
        ? catalog.where((row) => row.type == appliance.type).firstOrNull
        : null;
    return {
      'applianceId': appliance.id,
      if (category != null) 'categoryId': category.categoryId,
    };
  }

  bool get canAdd =>
      canManage &&
      catalogFresh &&
      catalog.isNotEmpty &&
      draft == null &&
      appliances.length < maintenanceCollectionLimit;
  bool get canEdit => canManage && catalogFresh && draft != null;
  bool get canSave =>
      canEdit && catalog.any((category) => category.type == draft!.type);
  List<ApplianceType> get editorTypes => {
    if (draft != null) draft!.type,
    ...catalog.map((category) => category.type),
  }.toList(growable: false);

  CustomerAppliancesState copyWith({
    List<CustomerAppliance>? appliances,
    List<MaintenanceCategory>? catalog,
    bool? loaded,
    bool? recordsFresh,
    bool? catalogFresh,
    String? selectedApplianceId,
    bool clearSelection = false,
    int? activityRevision,
    ApplianceDraft? draft,
    ApplianceDraft? initialDraft,
    bool clearEditor = false,
    ApplianceOperation? operation,
    bool? uncertain,
    bool? reloadRequired,
    String? errorMessage,
    String? notice,
  }) => CustomerAppliancesState(
    appliances: appliances ?? this.appliances,
    catalog: catalog ?? this.catalog,
    loaded: loaded ?? this.loaded,
    recordsFresh: recordsFresh ?? this.recordsFresh,
    catalogFresh: catalogFresh ?? this.catalogFresh,
    selectedApplianceId: clearSelection
        ? null
        : selectedApplianceId ?? this.selectedApplianceId,
    activityRevision: activityRevision ?? this.activityRevision,
    draft: clearEditor ? null : draft ?? this.draft,
    initialDraft: clearEditor ? null : initialDraft ?? this.initialDraft,
    operation: operation ?? this.operation,
    uncertain: uncertain ?? this.uncertain,
    reloadRequired: reloadRequired ?? this.reloadRequired,
    errorMessage: errorMessage,
    notice: notice,
    revoked: revoked,
  );

  @override
  bool get stringify => false;
  @override
  List<Object?> get props => [
    appliances,
    catalog,
    loaded,
    recordsFresh,
    catalogFresh,
    selectedApplianceId,
    activityRevision,
    draft,
    initialDraft,
    operation,
    uncertain,
    reloadRequired,
    errorMessage,
    notice,
    revoked,
  ];
}

class CustomerAppliancesCubit extends Cubit<CustomerAppliancesState> {
  CustomerAppliancesCubit({
    required this.userId,
    required this._repository,
    required SessionBloc session,
    String? initialApplianceId,
  }) : super(CustomerAppliancesState(selectedApplianceId: initialApplianceId)) {
    _session = MarketplaceSession(
      session: session,
      userId: userId,
      role: UserRole.customer,
      onRevoked: _clear,
    );
    if (!_session.active) _clear();
  }

  final String userId;
  final MaintenanceRepository _repository;
  late final MarketplaceSession _session;
  bool get active => !isClosed && _session.active;

  Future<void> load({bool discardEdits = false}) async {
    if (!active ||
        state.busy ||
        state.uncertain ||
        (state.dirty && !discardEdits)) {
      return;
    }
    emit(
      state.copyWith(
        operation: ApplianceOperation.loading,
        uncertain: _repository.hasPendingMutation(userId: userId),
      ),
    );
    final catalogRequest = _repository.catalog(userId: userId);
    final result = await _repository.appliances(userId: userId);
    final categories = await catalogRequest;
    if (!active) return;
    Failure? error;
    List<CustomerAppliance>? rows;
    List<MaintenanceCategory>? catalog;
    result.fold((failure) => error = failure, (value) => rows = value);
    categories.fold((failure) {
      if (error == null || _accessError(failure.message)) error = failure;
    }, (value) => catalog = value);
    if ((error != null && _accessError(error!.message)) ||
        rows?.any((row) => row.customerId != userId) == true) {
      return _session.revoke();
    }
    final complete = rows != null && catalog != null;
    emit(
      state.copyWith(
        appliances: rows == null
            ? null
            : List.unmodifiable(rows!.where((row) => row.archivedAt == null)),
        catalog: catalog == null ? null : List.unmodifiable(catalog!),
        loaded: state.loaded || rows != null,
        recordsFresh: rows != null,
        catalogFresh: catalog != null,
        activityRevision: rows == null
            ? state.activityRevision
            : state.activityRevision + 1,
        operation: ApplianceOperation.idle,
        clearEditor: discardEdits && complete,
        reloadRequired: state.reloadRequired && !complete,
        errorMessage: error?.message,
      ),
    );
  }

  bool _ready() {
    if (!active || state.busy) return false;
    if (_repository.hasPendingMutation(userId: userId)) {
      emit(
        state.copyWith(
          uncertain: true,
          errorMessage: 'maintenance.errors.uncertain',
        ),
      );
      return false;
    }
    return state.canManage;
  }

  void addAppliance() {
    if (!_ready() || !state.canAdd) return;
    final draft = ApplianceDraft.create().copyWith(
      type: state.catalog.first.type,
    );
    emit(state.copyWith(draft: draft, initialDraft: draft));
  }

  bool prepareNavigation() => _ready() && state.canNavigate;

  void selectAppliance(String applianceId) {
    if (!prepareNavigation() ||
        !state.appliances.any((row) => row.id == applianceId)) {
      return;
    }
    emit(state.copyWith(selectedApplianceId: applianceId));
  }

  void editAppliance(CustomerAppliance appliance) {
    if (!_ready() || !state.catalogFresh || state.draft != null) return;
    if (!state.appliances.contains(appliance) ||
        appliance.customerId != userId) {
      return;
    }
    final draft = ApplianceDraft.fromAppliance(appliance);
    emit(state.copyWith(draft: draft, initialDraft: draft));
  }

  void update({
    String? label,
    String? brand,
    String? model,
    ApplianceType? type,
  }) {
    if (!active || !state.canEdit) return;
    if (type != null &&
        !state.catalog.any((category) => category.type == type)) {
      return;
    }
    emit(
      state.copyWith(
        draft: state.draft!.copyWith(
          label: label,
          brand: brand,
          model: model,
          type: type,
        ),
      ),
    );
  }

  void setInstalledOn(DateTime? value) {
    if (active && state.canEdit) {
      emit(state.copyWith(draft: state.draft!.copyWith(installedOn: value)));
    }
  }

  void setLastServicedOn(DateTime? value) {
    if (active && state.canEdit) {
      emit(state.copyWith(draft: state.draft!.copyWith(lastServicedOn: value)));
    }
  }

  void discardEditor() {
    if (active && !state.busy && !state.uncertain) {
      emit(state.copyWith(clearEditor: true));
    }
  }

  Future<void> save() async {
    if (!_ready() || !state.canSave) return;
    final original = state.draft!;
    final error = original.validate();
    if (error != null) {
      emit(state.copyWith(errorMessage: error));
      return;
    }
    emit(state.copyWith(operation: ApplianceOperation.saving));
    final result = await _repository.saveAppliance(original, userId: userId);
    if (!active) return;
    result.fold(
      _failMutation,
      (appliance) => _saved(appliance, archived: false),
    );
  }

  Future<void> archive(CustomerAppliance appliance) async {
    if (!_ready() || state.draft != null) return;
    if (!state.appliances.contains(appliance)) {
      emit(
        state.copyWith(
          reloadRequired: true,
          errorMessage: 'maintenance.errors.conflict',
        ),
      );
      return;
    }
    emit(state.copyWith(operation: ApplianceOperation.saving));
    final result = await _repository.archiveAppliance(
      appliance,
      userId: userId,
    );
    if (!active) return;
    result.fold(_failMutation, (value) => _saved(value, archived: true));
  }

  void _saved(CustomerAppliance appliance, {required bool archived}) {
    if (appliance.customerId != userId) return _session.revoke();
    final rows = [
      for (final row in state.appliances)
        if (row.id != appliance.id) row,
      if (appliance.archivedAt == null) appliance,
    ]..sort((left, right) => right.updatedAt.compareTo(left.updatedAt));
    emit(
      state.copyWith(
        appliances: List.unmodifiable(rows),
        selectedApplianceId: archived ? null : appliance.id,
        clearSelection: archived && state.selectedApplianceId == appliance.id,
        activityRevision: state.activityRevision + 1,
        clearEditor: true,
        uncertain: false,
        reloadRequired: false,
        operation: ApplianceOperation.idle,
        notice: archived
            ? 'maintenance.appliances.archived'
            : 'maintenance.appliances.saved',
      ),
    );
  }

  Future<void> retryPending() async {
    if (!active || state.busy || !state.uncertain) return;
    emit(state.copyWith(operation: ApplianceOperation.saving));
    final result = await _repository.retryPending(userId: userId);
    if (!active) return;
    var resolved = false;
    result.fold(_failMutation, (_) {
      resolved = true;
      // A retry returns no record. Keep the editor frozen until canonical reload.
      emit(
        state.copyWith(
          operation: ApplianceOperation.idle,
          uncertain: false,
          reloadRequired: true,
        ),
      );
    });
    if (resolved) await load(discardEdits: true);
  }

  void _failMutation(Failure failure) {
    if (_accessError(failure.message)) return _session.revoke();
    final pending =
        _repository.hasPendingMutation(userId: userId) ||
        failure.message == 'maintenance.errors.uncertain';
    emit(
      state.copyWith(
        operation: ApplianceOperation.idle,
        uncertain: pending,
        reloadRequired:
            !pending &&
            const {
              'maintenance.errors.conflict',
              'maintenance.errors.status',
              'maintenance.errors.not_found',
              'maintenance.errors.category',
            }.contains(failure.message),
        errorMessage: failure.message,
      ),
    );
  }

  bool _accessError(String message) => const {
    'maintenance.errors.access',
    'errors.not_authenticated',
    'errors.auth_failed',
  }.contains(message);

  void _clear() {
    if (!isClosed) emit(const CustomerAppliancesState(revoked: true));
  }

  @override
  Future<void> close() async {
    await _session.close();
    return super.close();
  }
}
