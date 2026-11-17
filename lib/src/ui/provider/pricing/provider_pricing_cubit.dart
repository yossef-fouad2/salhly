import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../data/models/maintenance.dart';
import '../../../data/models/user_model.dart';
import '../../../data/repositories/maintenance_repository.dart';
import '../../../utils/failure.dart';
import '../../auth/bloc/session_bloc.dart';
import '../../marketplace/marketplace_session.dart';

enum PricingOperation { idle, loading, saving }

class ProviderPricingState extends Equatable {
  const ProviderPricingState({
    this.profile,
    this.catalog = const [],
    this.profileFresh = false,
    this.catalogFresh = false,
    this.draft,
    this.initialDraft,
    this.operation = PricingOperation.idle,
    this.uncertain = false,
    this.reloadRequired = false,
    this.errorMessage,
    this.notice,
    this.revoked = false,
  });

  final ProviderRateProfile? profile;
  final List<MaintenanceCategory> catalog;
  final bool profileFresh;
  final bool catalogFresh;
  final ProviderRateDraft? draft;
  final ProviderRateDraft? initialDraft;
  final PricingOperation operation;
  final bool uncertain;
  final bool reloadRequired;
  final String? errorMessage;
  final String? notice;
  final bool revoked;

  bool get busy => operation != PricingOperation.idle;
  bool get dirty => draft != null && draft != initialDraft;
  bool get canManage =>
      !revoked && !busy && !uncertain && !reloadRequired && profileFresh;
  List<ApplianceType> get currentTypes => !catalogFresh || !profileFresh
      ? const []
      : catalog
            .where((category) => profile!.eligibleTypes.contains(category.type))
            .map((category) => category.type)
            .toList(growable: false);
  bool applicable(ApplianceType type, String city) =>
      currentTypes.contains(type) &&
      profile!.serviceAreas.any(
        (area) => area.trim().toLowerCase() == city.trim().toLowerCase(),
      );
  bool get canAdd =>
      canManage &&
      draft == null &&
      currentTypes.isNotEmpty &&
      profile!.serviceAreas.isNotEmpty &&
      profile!.cards.length < maintenanceCollectionLimit;
  bool get canEdit =>
      canManage && draft != null && applicable(draft!.type, draft!.city);
  bool canEditCard(ProviderRateCard card) =>
      canManage && draft == null && applicable(card.type, card.city);
  bool canPublish(ProviderRateCard card) =>
      canEditCard(card) && profile!.canPublish;
  bool canWithdraw(ProviderRateCard card) =>
      canManage && draft == null && card.isActive;
  List<RepairScope> get editableScopes => draft == null
      ? const []
      : catalog
                .where((category) => category.type == draft!.type)
                .firstOrNull
                ?.scopes ??
            const [];
  ScopeRateDraft scopeDraft(RepairScope scope) =>
      draft!.scopeRates.where((rate) => rate.scope == scope).firstOrNull ??
      ScopeRateDraft(scope: scope);
  ProviderRateCard? get editingCard => draft == null
      ? null
      : profile?.cards.where((card) => card.id == draft!.id).firstOrNull;
  List<ApplianceType> get editorTypes =>
      {if (draft != null) draft!.type, ...currentTypes}.toList(growable: false);
  List<String> get editorAreas => {
    if (draft != null) draft!.city,
    ...?profile?.serviceAreas,
  }.toList(growable: false);

  ProviderPricingState copyWith({
    ProviderRateProfile? profile,
    List<MaintenanceCategory>? catalog,
    bool? profileFresh,
    bool? catalogFresh,
    ProviderRateDraft? draft,
    ProviderRateDraft? initialDraft,
    bool clearEditor = false,
    PricingOperation? operation,
    bool? uncertain,
    bool? reloadRequired,
    String? errorMessage,
    String? notice,
  }) => ProviderPricingState(
    profile: profile ?? this.profile,
    catalog: catalog ?? this.catalog,
    profileFresh: profileFresh ?? this.profileFresh,
    catalogFresh: catalogFresh ?? this.catalogFresh,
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
    profile,
    catalog,
    profileFresh,
    catalogFresh,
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

String providerRateStatus(ProviderRateCard card, {DateTime? now}) {
  if (card.publishedVersion == null) return 'maintenance.pricing.private_draft';
  if (!card.isActive) return 'maintenance.pricing.withdrawn';
  if (!card.publishedVersion!.validAt(now ?? DateTime.now().toUtc())) {
    return 'maintenance.pricing.expired';
  }
  return 'maintenance.pricing.published';
}

class ProviderPricingCubit extends Cubit<ProviderPricingState> {
  ProviderPricingCubit({
    required this.userId,
    required this._repository,
    required SessionBloc session,
  }) : super(const ProviderPricingState()) {
    _session = MarketplaceSession(
      session: session,
      userId: userId,
      role: UserRole.provider,
      onRevoked: _clear,
    );
    if (!_session.active) _clear();
  }

  static const publicationDays = 30;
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
        operation: PricingOperation.loading,
        uncertain: _repository.hasPendingMutation(userId: userId),
      ),
    );
    final catalogRequest = _repository.catalog(userId: userId);
    final result = await _repository.rateProfile(userId: userId);
    final categories = await catalogRequest;
    if (!active) return;
    Failure? error;
    ProviderRateProfile? profile;
    List<MaintenanceCategory>? catalog;
    result.fold((failure) => error = failure, (value) => profile = value);
    categories.fold((failure) {
      if (error == null || _accessError(failure.message)) error = failure;
    }, (value) => catalog = value);
    if ((error != null && _accessError(error!.message)) ||
        (profile != null &&
            (profile!.providerId != userId ||
                profile!.cards.any((card) => card.providerId != userId)))) {
      return _session.revoke();
    }
    final complete = profile != null && catalog != null;
    emit(
      state.copyWith(
        profile: profile,
        catalog: catalog == null ? null : List.unmodifiable(catalog!),
        profileFresh: profile != null,
        catalogFresh: catalog != null,
        operation: PricingOperation.idle,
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

  void addRateCard() {
    if (!_ready() || !state.canAdd) return;
    final draft = ProviderRateDraft.create(
      type: state.currentTypes.first,
      city: state.profile!.serviceAreas.first,
    );
    emit(state.copyWith(draft: draft, initialDraft: draft));
  }

  void editRateCard(ProviderRateCard card) {
    if (!_ready() ||
        !state.canEditCard(card) ||
        !state.profile!.cards.contains(card)) {
      return;
    }
    final draft = ProviderRateDraft.fromCard(card);
    emit(state.copyWith(draft: draft, initialDraft: draft));
  }

  void setType(ApplianceType type) {
    if (!active ||
        !state.canEdit ||
        state.draft!.expectedRevision != 0 ||
        !state.currentTypes.contains(type) ||
        state.draft!.type == type) {
      return;
    }
    emit(
      state.copyWith(
        draft: state.draft!.copyWith(type: type, scopeRates: const []),
      ),
    );
  }

  void setCity(String city) {
    if (!active ||
        !state.canEdit ||
        state.draft!.expectedRevision != 0 ||
        !state.profile!.serviceAreas.contains(city)) {
      return;
    }
    emit(state.copyWith(draft: state.draft!.copyWith(city: city)));
  }

  void update({String? inspectionFee, String? inclusions, String? exclusions}) {
    if (active && state.canEdit) {
      emit(
        state.copyWith(
          draft: state.draft!.copyWith(
            inspectionFee: inspectionFee,
            inclusions: inclusions,
            exclusions: exclusions,
          ),
        ),
      );
    }
  }

  void updateScope(RepairScope scope, {String? minimum, String? maximum}) {
    if (!active || !state.canEdit || !state.editableScopes.contains(scope)) {
      return;
    }
    final changed = state
        .scopeDraft(scope)
        .copyWith(minimum: minimum, maximum: maximum);
    emit(
      state.copyWith(
        draft: state.draft!.copyWith(
          scopeRates: [
            for (final rate in state.draft!.scopeRates)
              if (rate.scope != scope) rate,
            if (!changed.isEmpty) changed,
          ],
        ),
      ),
    );
  }

  void discardEditor() {
    if (active && !state.busy && !state.uncertain) {
      emit(state.copyWith(clearEditor: true));
    }
  }

  Future<void> save() async {
    if (!_ready() || !state.canEdit) return;
    final original = state.draft!;
    final error = original.validate();
    if (error != null) {
      emit(state.copyWith(errorMessage: error));
      return;
    }
    emit(state.copyWith(operation: PricingOperation.saving));
    final result = await _repository.saveRateCard(original, userId: userId);
    if (!active) return;
    result.fold(
      _failMutation,
      (card) => _saved(card, 'maintenance.pricing.saved'),
    );
  }

  bool _current(ProviderRateCard card) {
    if (state.profile!.cards.contains(card) && card.providerId == userId) {
      return true;
    }
    emit(
      state.copyWith(
        reloadRequired: true,
        errorMessage: 'maintenance.errors.conflict',
      ),
    );
    return false;
  }

  Future<void> publish(ProviderRateCard card) async {
    if (!_ready() || !_current(card) || !state.canPublish(card)) return;
    emit(state.copyWith(operation: PricingOperation.saving));
    final result = await _repository.publishRateCard(
      card,
      userId: userId,
      validDays: publicationDays,
    );
    if (!active) return;
    result.fold(
      _failMutation,
      (value) => _saved(value, 'maintenance.pricing.published_notice'),
    );
  }

  Future<void> withdraw(ProviderRateCard card) async {
    if (!_ready() || !_current(card) || !state.canWithdraw(card)) return;
    emit(state.copyWith(operation: PricingOperation.saving));
    final result = await _repository.withdrawRateCard(card, userId: userId);
    if (!active) return;
    result.fold(
      _failMutation,
      (value) => _saved(value, 'maintenance.pricing.withdrawn_notice'),
    );
  }

  void _saved(ProviderRateCard card, String notice) {
    if (card.providerId != userId ||
        (card.publishedVersion != null &&
            card.publishedVersion!.providerId != userId)) {
      return _session.revoke();
    }
    final profile = state.profile!;
    final cards = [
      for (final old in profile.cards)
        if (old.id != card.id) old,
      card,
    ]..sort((left, right) => right.updatedAt.compareTo(left.updatedAt));
    emit(
      state.copyWith(
        profile: ProviderRateProfile(
          providerId: userId,
          canPublish: profile.canPublish,
          eligibleTypes: profile.eligibleTypes,
          serviceAreas: profile.serviceAreas,
          cards: cards,
        ),
        clearEditor: true,
        uncertain: false,
        reloadRequired: false,
        operation: PricingOperation.idle,
        notice: notice,
      ),
    );
  }

  Future<void> retryPending() async {
    if (!active || state.busy || !state.uncertain) return;
    emit(state.copyWith(operation: PricingOperation.saving));
    final result = await _repository.retryPending(userId: userId);
    if (!active) return;
    var resolved = false;
    result.fold(_failMutation, (_) {
      resolved = true;
      // Do not treat a void retry result as a new rate-card snapshot.
      emit(
        state.copyWith(
          operation: PricingOperation.idle,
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
        operation: PricingOperation.idle,
        uncertain: pending,
        reloadRequired:
            !pending &&
            const {
              'maintenance.errors.conflict',
              'maintenance.errors.status',
              'maintenance.errors.not_found',
              'maintenance.errors.ineligible',
              'maintenance.errors.category',
              'maintenance.errors.city',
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
    if (!isClosed) emit(const ProviderPricingState(revoked: true));
  }

  @override
  Future<void> close() async {
    await _session.close();
    return super.close();
  }
}
