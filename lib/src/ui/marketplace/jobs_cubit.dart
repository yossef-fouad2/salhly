import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../data/models/marketplace.dart';
import '../../data/models/inspection_dispatch.dart';
import '../../data/models/user_model.dart';
import '../../data/repositories/marketplace_repository.dart';
import '../../data/repositories/inspection_dispatch_repository.dart';
import '../auth/bloc/session_bloc.dart';
import 'marketplace_session.dart';

class JobsState extends Equatable {
  const JobsState({
    this.items = const [],
    this.loaded = false,
    this.loading = false,
    this.loadingMore = false,
    this.hasMore = false,
    this.errorMessage,
    this.inspections = const [],
    this.inspectionSummaries = const {},
    this.inspectionsLoaded = false,
    this.inspectionError,
    this.revoked = false,
  });
  final List<ServiceJob> items;
  final bool loaded;
  final bool loading;
  final bool loadingMore;
  final bool hasMore;
  final String? errorMessage;
  final List<InspectionVisit> inspections;
  final Map<String, String> inspectionSummaries;
  final bool inspectionsLoaded;
  final String? inspectionError;
  final bool revoked;
  bool get busy => loading || loadingMore;
  @override
  bool get stringify => false;
  @override
  List<Object?> get props => [
    items,
    loaded,
    loading,
    loadingMore,
    hasMore,
    errorMessage,
    inspections,
    inspectionSummaries,
    inspectionsLoaded,
    inspectionError,
    revoked,
  ];
}

class JobsCubit extends Cubit<JobsState> {
  JobsCubit({
    required this.userId,
    required this._repository,
    required SessionBloc session,
    InspectionDispatchRepository? inspectionRepository,
  }) : _sessionBloc = session,
       _inspections = inspectionRepository,
       super(const JobsState()) {
    _session = MarketplaceSession(
      session: session,
      userId: userId,
      onRevoked: _clear,
    );
  }
  final String userId;
  final MarketplaceRepository _repository;
  final SessionBloc _sessionBloc;
  final InspectionDispatchRepository? _inspections;
  late final MarketplaceSession _session;

  Future<void> refresh() => _load(more: false);
  Future<void> loadMore() => _load(more: true);

  Future<void> _load({required bool more}) async {
    if (isClosed ||
        !_session.active ||
        state.busy ||
        (more && (!state.hasMore || state.items.isEmpty))) {
      return;
    }
    final previous = state;
    emit(
      JobsState(
        items: previous.items,
        loaded: previous.loaded,
        loading: !more,
        loadingMore: more,
        hasMore: previous.hasMore,
        inspections: previous.inspections,
        inspectionSummaries: previous.inspectionSummaries,
        inspectionsLoaded: previous.inspectionsLoaded,
        inspectionError: previous.inspectionError,
      ),
    );
    final includeInspections =
        _inspections != null &&
        _sessionBloc.state.user?.role == UserRole.customer;
    final inspectionFuture = !more && includeInspections
        ? _inspections.loadState(userId: userId)
        : null;
    final result = await _repository.loadJobs(
      userId: userId,
      before: more ? previous.items.last.cursor : null,
    );
    final inspectionResult = await inspectionFuture;
    if (isClosed || !_session.active) return;
    var inspections = includeInspections
        ? previous.inspections
        : <InspectionVisit>[];
    var inspectionSummaries = includeInspections
        ? previous.inspectionSummaries
        : <String, String>{};
    var inspectionsLoaded = !includeInspections || previous.inspectionsLoaded;
    String? inspectionError = more ? previous.inspectionError : null;
    inspectionResult?.fold(
      (failure) {
        if (marketplaceAccessError(failure.message) ||
            failure.message == 'dispatch.errors.access') {
          _session.revoke();
        } else {
          inspectionError = failure.message;
        }
      },
      (snapshot) {
        if (snapshot.visits.any(
          (visit) => visit.customerId != userId && visit.providerId != userId,
        )) {
          _session.revoke();
          return;
        }
        inspections = List.unmodifiable(
          snapshot.visits.where((visit) => visit.customerId == userId).toList()
            ..sort((a, b) => b.createdAt.compareTo(a.createdAt)),
        );
        inspectionSummaries = Map.unmodifiable({
          for (final request in snapshot.requests)
            if (request.customerId == userId) request.id: request.summary,
        });
        inspectionsLoaded = true;
      },
    );
    if (isClosed || !_session.active) return;
    result.fold(
      (failure) {
        if (marketplaceAccessError(failure.message)) return _session.revoke();
        emit(
          JobsState(
            items: previous.items,
            loaded: previous.loaded,
            hasMore: previous.hasMore,
            errorMessage: failure.message,
            inspections: inspections,
            inspectionSummaries: inspectionSummaries,
            inspectionsLoaded: inspectionsLoaded,
            inspectionError: inspectionError,
          ),
        );
      },
      (page) {
        if (page.items.any((job) => job.roleFor(userId) == null)) {
          return _session.revoke();
        }
        final records = {
          if (more)
            for (final job in previous.items) job.id: job,
          for (final job in page.items) job.id: job,
        };
        emit(
          JobsState(
            items: List.unmodifiable(records.values),
            loaded: true,
            hasMore: page.hasMore && page.items.isNotEmpty,
            inspections: inspections,
            inspectionSummaries: inspectionSummaries,
            inspectionsLoaded: inspectionsLoaded,
            inspectionError: inspectionError,
          ),
        );
      },
    );
  }

  void _clear() {
    if (!isClosed) {
      emit(
        const JobsState(
          revoked: true,
          errorMessage: 'marketplace.errors.access',
        ),
      );
    }
  }

  @override
  Future<void> close() async {
    await _session.close();
    return super.close();
  }
}
