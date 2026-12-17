import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:fpdart/fpdart.dart';

import '../../data/models/inspection_dispatch.dart';
import '../../data/models/maintenance.dart';
import '../../data/models/user_model.dart';
import '../../data/repositories/inspection_dispatch_repository.dart';
import '../../data/repositories/maintenance_repository.dart';
import '../../utils/failure.dart';
import '../auth/bloc/session_bloc.dart';
import '../marketplace/marketplace_session.dart';

extension InspectionOfferPresentation on InspectionOfferStatus {
  bool get isIncoming =>
      this == InspectionOfferStatus.pending ||
      this == InspectionOfferStatus.reserved;
}

class InspectionScreenState extends Equatable {
  const InspectionScreenState({
    this.snapshot,
    this.appliances = const [],
    this.appliancesFresh = false,
    this.applianceError,
    this.maintenancePending = false,
    this.catalog = const [],
    this.selectedApplianceId,
    this.filterHistory = true,
    this.busy = false,
    this.fresh = false,
    this.uncertain = false,
    this.revoked = false,
    this.draftId,
    this.dirty = false,
    this.error,
  });

  final InspectionDispatchState? snapshot;
  final List<CustomerAppliance> appliances;
  final bool appliancesFresh;
  final String? applianceError;
  final bool maintenancePending;
  final List<MaintenanceCategory> catalog;
  final String? selectedApplianceId;
  final bool filterHistory;
  final bool busy;
  final bool fresh;
  final bool uncertain;
  final bool revoked;
  final String? draftId;
  final bool dirty;
  final String? error;

  bool get canAct => fresh && !busy && !uncertain && !revoked;
  bool get canNavigate =>
      !busy && !uncertain && !revoked && !maintenancePending && draftId == null;
  CustomerAppliance? get selectedAppliance => appliancesFresh
      ? appliances.where((row) => row.id == selectedApplianceId).firstOrNull
      : null;
  bool get canEditDraft => canAct && appliancesFresh && !maintenancePending;
  bool get canRequestService =>
      canNavigate && (selectedApplianceId == null || selectedAppliance != null);
  Map<String, String> get serviceQuery {
    final appliance = selectedAppliance;
    if (appliance == null) return const {};
    final category = catalog
        .where((row) => row.type == appliance.type)
        .firstOrNull;
    return {
      'applianceId': appliance.id,
      if (category != null) 'categoryId': category.categoryId,
    };
  }

  bool get hasActiveSearch =>
      snapshot?.requests.any(
        (request) => const {
          InspectionRequestStatus.searching,
          InspectionRequestStatus.awaitingFee,
          InspectionRequestStatus.needsRetry,
        }.contains(request.status),
      ) ??
      false;
  bool get canStart =>
      canEditDraft &&
      !hasActiveSearch &&
      draftId == null &&
      (appliances.isNotEmpty || selectedApplianceId != null);

  InspectionScreenState copyWith({
    InspectionDispatchState? snapshot,
    List<CustomerAppliance>? appliances,
    bool? appliancesFresh,
    String? applianceError,
    bool clearApplianceError = false,
    bool? maintenancePending,
    List<MaintenanceCategory>? catalog,
    String? selectedApplianceId,
    bool? filterHistory,
    bool? busy,
    bool? fresh,
    bool? uncertain,
    String? draftId,
    bool clearDraft = false,
    bool? dirty,
    String? error,
  }) => InspectionScreenState(
    snapshot: snapshot ?? this.snapshot,
    appliances: appliances ?? this.appliances,
    appliancesFresh: appliancesFresh ?? this.appliancesFresh,
    applianceError: clearApplianceError
        ? null
        : applianceError ?? this.applianceError,
    maintenancePending: maintenancePending ?? this.maintenancePending,
    catalog: catalog ?? this.catalog,
    selectedApplianceId: selectedApplianceId ?? this.selectedApplianceId,
    filterHistory: filterHistory ?? this.filterHistory,
    busy: busy ?? this.busy,
    fresh: fresh ?? this.fresh,
    uncertain: uncertain ?? this.uncertain,
    revoked: revoked,
    draftId: clearDraft ? null : draftId ?? this.draftId,
    dirty: clearDraft ? false : dirty ?? this.dirty,
    error: error,
  );

  @override
  bool get stringify => false;

  @override
  List<Object?> get props => [
    snapshot,
    appliances,
    appliancesFresh,
    applianceError,
    maintenancePending,
    catalog,
    selectedApplianceId,
    filterHistory,
    busy,
    fresh,
    uncertain,
    revoked,
    draftId,
    dirty,
    error,
  ];
}

class InspectionDispatchCubit extends Cubit<InspectionScreenState> {
  InspectionDispatchCubit({
    required this.userId,
    required this._repository,
    required this._maintenance,
    required SessionBloc session,
    this.initialApplianceId,
    this.initialRequestId,
    bool startNew = false,
  }) : _sessionBloc = session,
       _launchDraftPending = startNew,
       super(InspectionScreenState(selectedApplianceId: initialApplianceId)) {
    _session = MarketplaceSession(
      session: session,
      userId: userId,
      onRevoked: _clear,
    );
    if (!_session.active) _clear();
  }

  final String userId;
  final InspectionDispatchRepository _repository;
  final MaintenanceRepository _maintenance;
  final SessionBloc _sessionBloc;
  final String? initialApplianceId;
  final String? initialRequestId;
  bool _launchDraftPending;
  late final MarketplaceSession _session;
  Timer? _deadline;
  bool _foreground = true;
  final _sinceSnapshot = Stopwatch();

  bool get active => !isClosed && _session.active;
  bool get isDemo => _repository.isDemo;
  bool get isCustomer => _sessionBloc.state.user?.role == UserRole.customer;
  bool get _pending => _repository.pendingIntent(userId: userId) != null;
  bool get hasHistoryFilter =>
      state.filterHistory &&
      (initialApplianceId != null || initialRequestId != null);
  bool get hasHiddenActiveSearch =>
      isCustomer &&
      state.fresh &&
      hasHistoryFilter &&
      (state.snapshot?.requests.any(
            (request) =>
                request.status.isSearching && !_matchesRequest(request),
          ) ??
          false);
  bool _matchesRequest(InspectionRequest request) =>
      !hasHistoryFilter ||
      ((initialApplianceId == null ||
              request.applianceId == initialApplianceId) &&
          (initialRequestId == null || request.id == initialRequestId));
  bool _matchesParticipantRequest(String requestId) =>
      !hasHistoryFilter ||
      ((initialRequestId == null || requestId == initialRequestId) &&
          (initialApplianceId == null ||
              customerRequests.any((row) => row.id == requestId)));
  bool get focusUnavailable =>
      hasHistoryFilter &&
      initialRequestId != null &&
      state.fresh &&
      customerRequests.isEmpty &&
      incomingOffers.isEmpty &&
      providerVisits.isEmpty &&
      offerHistory.isEmpty;
  List<InspectionRequest> get customerRequests {
    final rows = [...?state.snapshot?.requests.where(_matchesRequest)];
    rows.sort((a, b) {
      if (a.status.isSearching != b.status.isSearching) {
        return a.status.isSearching ? -1 : 1;
      }
      final created = b.createdAt.compareTo(a.createdAt);
      return created == 0 ? b.id.compareTo(a.id) : created;
    });
    return List.unmodifiable(rows);
  }

  Iterable<InspectionOffer> get _providerOffers =>
      (state.snapshot?.offers ?? const <InspectionOffer>[]).where(
        (offer) =>
            offer.providerId == userId &&
            _matchesParticipantRequest(offer.requestId),
      );
  List<InspectionOffer> get incomingOffers => List.unmodifiable(
    _providerOffers.where((offer) => offer.status.isIncoming),
  );
  List<InspectionOffer> get offerHistory {
    if (!active || isCustomer) return const [];
    final rows =
        _providerOffers.where((offer) => !offer.status.isIncoming).toList()
          ..sort((a, b) {
            final created = b.createdAt.compareTo(a.createdAt);
            return created == 0 ? b.id.compareTo(a.id) : created;
          });
    return List.unmodifiable(rows);
  }

  List<InspectionVisit> get providerVisits => List.unmodifiable(
    (state.snapshot?.visits ?? const <InspectionVisit>[]).where(
      (visit) =>
          visit.providerId == userId &&
          _matchesParticipantRequest(visit.requestId),
    ),
  );
  InspectionVisit? visitFor(InspectionRequest request) => state.snapshot?.visits
      .where(
        (visit) => visit.requestId == request.id && visit.customerId == userId,
      )
      .firstOrNull;

  List<InspectionDispatchEvent> eventsFor(String requestId) {
    final events = [
      ...?state.snapshot?.events.where((event) => event.requestId == requestId),
    ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return List.unmodifiable(events);
  }

  void showAllHistory() {
    if (active && state.canNavigate && !_pending) {
      emit(state.copyWith(filterHistory: false));
    }
  }

  InspectionOffer? candidateFor(InspectionRequest request) {
    for (final offer in state.snapshot?.offers ?? const <InspectionOffer>[]) {
      if (offer.id == request.candidateOfferId &&
          offer.requestId == request.id) {
        return offer;
      }
    }
    return null;
  }

  Future<void> load() async {
    if (!active || state.busy) return;
    _deadline?.cancel();
    emit(state.copyWith(busy: true, uncertain: _pending));
    final appliancesFuture = isCustomer
        ? _maintenance.appliances(userId: userId)
        : null;
    final catalogFuture = isCustomer
        ? _maintenance.catalog(userId: userId)
        : null;
    final result = await _repository.loadState(userId: userId);
    final appliances = await appliancesFuture;
    final categories = await catalogFuture;
    if (!active) return;
    List<CustomerAppliance>? rows;
    String? error;
    List<MaintenanceCategory> catalog = const [];
    appliances?.fold((failure) => error = failure.message, (value) {
      if (value.any((row) => row.customerId != userId)) {
        error = 'maintenance.errors.access';
        return;
      }
      rows = List.unmodifiable(value.where((row) => row.archivedAt == null));
    });
    categories?.fold((failure) {
      if (_accessError(failure.message)) error = failure.message;
    }, (value) => catalog = List.unmodifiable(value));
    if (error != null && _accessError(error!)) {
      return _session.revoke();
    }
    emit(
      state.copyWith(
        appliances: isCustomer ? rows : const [],
        appliancesFresh: isCustomer && rows != null,
        applianceError: error,
        clearApplianceError: error == null,
        maintenancePending: _maintenance.hasPendingMutation(userId: userId),
        catalog: catalog,
      ),
    );
    result.fold((failure) => _failed(failure), (snapshot) {
      if (!_belongsToSession(snapshot)) return _session.revoke();
      emit(
        state.copyWith(
          snapshot: snapshot,
          busy: false,
          fresh: true,
          uncertain: _pending,
          selectedApplianceId:
              state.selectedApplianceId ??
              snapshot.requests
                  .where((request) => request.id == initialRequestId)
                  .firstOrNull
                  ?.applianceId,
        ),
      );
    });
    if (_launchDraftPending && state.fresh && state.appliancesFresh) {
      _launchDraftPending = false;
      startDraft();
    }
    _sinceSnapshot
      ..reset()
      ..start();
    _scheduleDeadline();
  }

  void setForeground(bool foreground) {
    if (_foreground == foreground) return;
    _foreground = foreground;
    _deadline?.cancel();
    if (foreground) _scheduleDeadline();
  }

  void _scheduleDeadline() {
    _deadline?.cancel();
    final snapshot = state.snapshot;
    if (!active ||
        !_foreground ||
        !state.canAct ||
        state.draftId != null ||
        snapshot == null) {
      return;
    }
    DateTime? next;
    String? searchId;
    if (isCustomer) {
      for (final request in snapshot.requests) {
        for (final offer in snapshot.offers.where(
          (offer) => offer.requestId == request.id,
        )) {
          final advancing =
              request.status == InspectionRequestStatus.searching &&
              offer.status == InspectionOfferStatus.pending;
          final expires = advancing
              ? offer.expiresAt
              : request.status == InspectionRequestStatus.awaitingFee &&
                    offer.id == request.candidateOfferId
              ? offer.reservationUntil
              : null;
          if (expires != null && (next == null || expires.isBefore(next))) {
            next = expires;
            searchId = advancing ? request.id : null;
          }
        }
      }
    }
    if (!isCustomer) {
      final presence = snapshot.presence;
      if (presence?.online == true) {
        next = presence!.observedAt.add(const Duration(seconds: 60));
      }
      for (final offer in incomingOffers) {
        final expires = offer.status == InspectionOfferStatus.reserved
            ? offer.reservationUntil
            : offer.expiresAt;
        if (expires != null && (next == null || expires.isBefore(next))) {
          next = expires;
        }
      }
    }
    if (next == null) return;
    final delay =
        next.difference(snapshot.serverTime) -
        _sinceSnapshot.elapsed +
        const Duration(milliseconds: 100);
    _deadline = Timer(delay.isNegative ? Duration.zero : delay, () {
      if (!active || !_foreground || !state.canAct) return;
      // Read expiry or advance an existing wave; never renew a point or book.
      unawaited(searchId == null ? load() : advance(searchId));
    });
  }

  void startDraft() {
    if (active &&
        isCustomer &&
        state.canStart &&
        !_pending &&
        !_maintenance.hasPendingMutation(userId: userId)) {
      _deadline?.cancel();
      emit(state.copyWith(draftId: newMaintenanceId(), dirty: false));
    }
  }

  void selectAppliance(String applianceId) {
    if (active &&
        isCustomer &&
        state.canEditDraft &&
        state.draftId != null &&
        state.appliances.any((row) => row.id == applianceId)) {
      emit(state.copyWith(selectedApplianceId: applianceId, dirty: true));
    }
  }

  bool prepareNavigation({bool serviceRequest = false}) =>
      active &&
      isCustomer &&
      !_pending &&
      !_maintenance.hasPendingMutation(userId: userId) &&
      (serviceRequest ? state.canRequestService : state.canNavigate);

  void markDirty() {
    if (active && state.canAct && state.draftId != null && !state.dirty) {
      emit(state.copyWith(dirty: true));
    }
  }

  void discardDraft() {
    if (active && !state.busy && !state.uncertain && !_pending) {
      emit(state.copyWith(clearDraft: true));
      _scheduleDeadline();
    }
  }

  Future<void> submitForm({
    required String applianceId,
    required String summary,
    required String description,
    required String city,
    required String address,
    required String latitude,
    required String longitude,
    required bool locationConsent,
    required bool disclosureConsent,
    bool sampleResponse = false,
  }) async {
    if (!_ready() ||
        !isCustomer ||
        !state.canEditDraft ||
        state.draftId == null ||
        _maintenance.hasPendingMutation(userId: userId)) {
      return;
    }
    if (sampleResponse && !isDemo) {
      emit(state.copyWith(error: 'dispatch.errors.unavailable'));
      return;
    }
    final point = DispatchPoint.tryParse(latitude, longitude);
    if (point == null) {
      emit(state.copyWith(error: 'dispatch.errors.location'));
      return;
    }
    if (!state.appliances.any(
      (row) =>
          row.id == applianceId &&
          row.customerId == userId &&
          row.archivedAt == null,
    )) {
      emit(state.copyWith(error: 'dispatch.errors.appliance'));
      return;
    }
    final draft = DispatchDraft(
      id: state.draftId!,
      applianceId: applianceId,
      summary: summary.trim(),
      description: description.trim(),
      city: city.trim(),
      address: address.trim(),
      point: point,
      locationConsent: locationConsent,
      disclosureConsent: disclosureConsent,
    );
    final error = draft.validate();
    if (error != null) {
      emit(state.copyWith(error: error));
      return;
    }
    if (sampleResponse && draft.city.toLowerCase() != 'cairo') {
      emit(state.copyWith(error: 'dispatch.errors.sample_city'));
      return;
    }
    await _perform(() async {
      if (sampleResponse) {
        final activation = await _repository.enableSampleProviders(
          userId: userId,
          consent: true,
        );
        if (!active) return activation;
        final failure = activation.fold<Failure?>(
          (failure) => failure,
          (snapshot) => _belongsToSession(snapshot)
              ? null
              : const ServerFailure('dispatch.errors.access'),
        );
        if (failure != null) return left(failure);
      }
      final submitted = await _repository.submit(draft, userId: userId);
      if (!active || !sampleResponse) return submitted;
      return submitted.fold(
        (failure) async => left<Failure, InspectionDispatchState>(failure),
        (snapshot) async {
          if (!_belongsToSession(snapshot)) {
            return left<Failure, InspectionDispatchState>(
              const ServerFailure('dispatch.errors.access'),
            );
          }
          // A committed submission stays frozen even if simulation fails.
          emit(state.copyWith(snapshot: snapshot, clearDraft: true));
          if (!snapshot.requests.any(
            (request) =>
                request.id == draft.id &&
                request.status == InspectionRequestStatus.searching,
          )) {
            return right<Failure, InspectionDispatchState>(snapshot);
          }
          return _repository.simulateResponse(draft.id, userId: userId);
        },
      );
    }, clearDraft: true);
  }

  Future<void> reportAvailability({
    required String latitude,
    required String longitude,
    required bool consent,
  }) async {
    if (!_ready() || isCustomer) return;
    final point = DispatchPoint.tryParse(latitude, longitude);
    if (point == null) {
      emit(state.copyWith(error: 'dispatch.errors.location'));
      return;
    }
    await _perform(
      () => _repository.setAvailability(
        userId: userId,
        online: true,
        point: point,
        consent: consent,
      ),
    );
  }

  Future<void> goOffline() async {
    if (!_ready() || isCustomer) return;
    await _perform(
      () => _repository.setAvailability(
        userId: userId,
        online: false,
        consent: false,
      ),
    );
  }

  Future<void> enableSamples() async {
    if (!_ready() || !isDemo || !isCustomer) return;
    await _perform(
      () => _repository.enableSampleProviders(userId: userId, consent: true),
    );
  }

  Future<void> simulateResponse(String requestId) async {
    if (!_ready() || !isDemo || !isCustomer) return;
    await _perform(
      () => _repository.simulateResponse(requestId, userId: userId),
    );
  }

  Future<void> advance(String requestId) async {
    if (!_ready()) return;
    await _perform(() => _repository.advance(requestId, userId: userId));
  }

  Future<void> respond(String offerId, {required bool accept}) async {
    if (!_ready()) return;
    await _perform(
      () => _repository.respond(offerId, userId: userId, accept: accept),
    );
  }

  Future<void> approve(String requestId, String offerId) async {
    if (!_ready()) return;
    await _perform(
      () => _repository.approve(requestId, userId: userId, offerId: offerId),
    );
  }

  Future<void> decline(String requestId, String offerId) async {
    if (!_ready()) return;
    await _perform(
      () => _repository.decline(requestId, userId: userId, offerId: offerId),
    );
  }

  Future<void> cancel(String requestId) async {
    if (!_ready()) return;
    await _perform(() => _repository.cancel(requestId, userId: userId));
  }

  Future<void> retryPending() async {
    if (!active || state.busy || !_pending) return;
    final intent = _repository.pendingIntent(userId: userId)!;
    await _perform(
      () => _repository.retryPending(userId: userId),
      clearDraft:
          intent.name == 'submit_inspection_request' &&
          intent.requestId == state.draftId,
    );
  }

  bool _ready() {
    if (!active || state.busy) return false;
    if (_pending) {
      emit(state.copyWith(uncertain: true, error: 'dispatch.errors.uncertain'));
      return false;
    }
    return state.canAct;
  }

  Future<void> _perform(
    Future<Either<Failure, InspectionDispatchState>> Function() action, {
    bool clearDraft = false,
  }) async {
    _deadline?.cancel();
    emit(state.copyWith(busy: true));
    final result = await action();
    if (!active) return;
    var succeeded = false;
    result.fold(_failed, (snapshot) {
      if (!_belongsToSession(snapshot)) return _session.revoke();
      succeeded = true;
      emit(
        state.copyWith(
          snapshot: snapshot,
          clearDraft: clearDraft,
          busy: false,
          fresh: false,
          uncertain: _pending,
        ),
      );
    });
    // A retry receipt proves the operation, not today's ownership or lease state.
    if (succeeded && active) await load();
  }

  void _failed(Failure failure) {
    if (_accessError(failure.message)) {
      _session.revoke();
      return;
    }
    emit(
      state.copyWith(
        busy: false,
        fresh: false,
        uncertain: _pending,
        error: failure.message,
      ),
    );
  }

  bool _accessError(String message) => const {
    'dispatch.errors.access',
    'maintenance.errors.access',
    'errors.not_authenticated',
    'errors.auth_failed',
  }.contains(message);

  bool _belongsToSession(InspectionDispatchState snapshot) {
    final ownedRequests = snapshot.requests.map((row) => row.id).toSet();
    return snapshot.requests.every((row) => row.customerId == userId) &&
        snapshot.visits.every(
          (row) => row.customerId == userId || row.providerId == userId,
        ) &&
        snapshot.offers.every(
          (row) =>
              row.providerId == userId || ownedRequests.contains(row.requestId),
        ) &&
        (snapshot.presence == null || snapshot.presence!.providerId == userId);
  }

  void _clear() {
    _deadline?.cancel();
    if (!isClosed) emit(const InspectionScreenState(revoked: true));
  }

  @override
  Future<void> close() async {
    _deadline?.cancel();
    await _session.close();
    return super.close();
  }
}
