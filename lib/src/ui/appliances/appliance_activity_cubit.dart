import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../data/models/inspection_dispatch.dart';
import '../../data/models/marketplace.dart';
import '../../data/models/service_request.dart';
import '../../data/models/user_model.dart';
import '../../data/repositories/inspection_dispatch_repository.dart';
import '../../data/repositories/marketplace_repository.dart';
import '../../data/repositories/service_request_repository.dart';
import '../auth/bloc/session_bloc.dart';
import '../marketplace/marketplace_session.dart';

class ApplianceActivityState extends Equatable {
  const ApplianceActivityState({
    this.requests = const [],
    this.jobs = const {},
    this.inspections = const [],
    this.visits = const {},
    this.loading = false,
    this.loadingMore = false,
    this.requestsLoaded = false,
    this.inspectionsLoaded = false,
    this.hasMore = false,
    this.requestError,
    this.inspectionError,
    this.unavailableBookings = const {},
    this.revoked = false,
  });

  final List<ServiceRequest> requests;
  final Map<String, ServiceJob> jobs;
  final List<InspectionRequest> inspections;
  final Map<String, InspectionVisit> visits;
  final bool loading;
  final bool loadingMore;
  final bool requestsLoaded;
  final bool inspectionsLoaded;
  final bool hasMore;
  final String? requestError;
  final String? inspectionError;
  final Set<String> unavailableBookings;
  final bool revoked;
  bool get busy => loading || loadingMore;

  @override
  bool get stringify => false;

  @override
  List<Object?> get props => [
    requests,
    jobs,
    inspections,
    visits,
    loading,
    loadingMore,
    requestsLoaded,
    inspectionsLoaded,
    hasMore,
    requestError,
    inspectionError,
    unavailableBookings,
    revoked,
  ];
}

/// Activity is a projection of existing records, not another maintenance ledger.
class ApplianceActivityCubit extends Cubit<ApplianceActivityState> {
  ApplianceActivityCubit({
    required this.userId,
    required this.applianceId,
    required this._requests,
    required this._marketplace,
    required this._inspections,
    required SessionBloc session,
  }) : super(const ApplianceActivityState()) {
    _session = MarketplaceSession(
      session: session,
      userId: userId,
      role: UserRole.customer,
      onRevoked: _clear,
    );
    if (!_session.active) _clear();
  }

  final String userId;
  final String applianceId;
  final ServiceRequestRepository _requests;
  final MarketplaceRepository _marketplace;
  final InspectionDispatchRepository _inspections;
  late final MarketplaceSession _session;
  bool _refreshRequested = false;
  bool get active => !isClosed && _session.active;

  Future<void> refresh() async {
    if (!active) return;
    if (state.busy) {
      _refreshRequested = true;
      return;
    }
    await _load();
  }

  Future<void> loadMore() async {
    if (!state.hasMore || state.requests.isEmpty) return;
    await _load(more: true);
  }

  Future<void> _load({bool more = false}) async {
    if (!active || state.busy) return;
    final previous = state;
    emit(
      ApplianceActivityState(
        requests: previous.requests,
        jobs: previous.jobs,
        inspections: previous.inspections,
        visits: previous.visits,
        loading: !more,
        loadingMore: more,
        requestsLoaded: previous.requestsLoaded,
        inspectionsLoaded: previous.inspectionsLoaded,
        hasMore: previous.hasMore,
        unavailableBookings: previous.unavailableBookings,
      ),
    );
    final requestFuture = _requests.loadRequests(
      userId: userId,
      applianceId: applianceId,
      before: more ? previous.requests.last : null,
      limit: 10,
    );
    final inspectionFuture = more
        ? null
        : _inspections.loadState(userId: userId);
    final requestResult = await requestFuture;
    final inspectionResult = await inspectionFuture;
    if (!active) return;

    var requests = previous.requests;
    var jobs = previous.jobs;
    var unavailable = previous.unavailableBookings;
    var inspections = previous.inspections;
    var visits = previous.visits;
    var hasMore = previous.hasMore;
    var requestsLoaded = previous.requestsLoaded;
    var inspectionsLoaded = previous.inspectionsLoaded;
    String? requestError;
    String? inspectionError;
    final page = requestResult.fold((failure) {
      requestError = failure.message;
      if (_accessError(failure.message)) _session.revoke();
      return null;
    }, (page) => page);
    if (!active) return;

    if (page != null) {
      if (page.items.any(
        (row) => row.customerId != userId || row.applianceId != applianceId,
      )) {
        return _session.revoke();
      }
      requests = List.unmodifiable([
        if (more) ...previous.requests,
        ...page.items.where(
          (row) => !more || !previous.requests.any((old) => old.id == row.id),
        ),
      ]);
      hasMore = page.hasMore;
      requestsLoaded = true;
      final nextJobs = <String, ServiceJob>{if (more) ...previous.jobs};
      final nextUnavailable = <String>{
        if (more) ...previous.unavailableBookings,
      };
      final assigned = page.items
          .where((row) => row.status == ServiceRequestStatus.assigned)
          .toList();
      // A quote book returns its canonical booking independently of offer pages.
      final books = await Future.wait([
        for (final row in assigned)
          _marketplace.loadCustomerQuotes(row.id, userId: userId, limit: 1),
      ]);
      if (!active) return;
      for (final (index, result) in books.indexed) {
        final requestId = assigned[index].id;
        result.fold(
          (failure) {
            if (_accessError(failure.message)) _session.revoke();
            nextUnavailable.add(requestId);
          },
          (book) {
            if (book.customerId != userId ||
                book.requestId != requestId ||
                (book.job != null &&
                    (book.job!.customerId != userId ||
                        book.job!.requestId != requestId))) {
              _session.revoke();
            } else if (book.job == null) {
              nextUnavailable.add(requestId);
            } else {
              nextJobs[requestId] = book.job!;
            }
          },
        );
        if (!active) return;
      }
      jobs = Map.unmodifiable(nextJobs);
      unavailable = Set.unmodifiable(nextUnavailable);
    }

    inspectionResult?.fold(
      (failure) {
        inspectionError = failure.message;
        if (_accessError(failure.message)) _session.revoke();
      },
      (snapshot) {
        if (snapshot.requests.any((row) => row.customerId != userId) ||
            snapshot.visits.any(
              (row) => row.customerId != userId && row.providerId != userId,
            )) {
          _session.revoke();
          return;
        }
        final rows =
            snapshot.requests
                .where((row) => row.applianceId == applianceId)
                .toList()
              ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        inspections = List.unmodifiable(rows);
        visits = Map.unmodifiable({
          for (final visit in snapshot.visits)
            if (visit.customerId == userId &&
                rows.any((row) => row.id == visit.requestId))
              visit.requestId: visit,
        });
        inspectionsLoaded = true;
      },
    );
    if (!active) return;
    emit(
      ApplianceActivityState(
        requests: requests,
        jobs: jobs,
        inspections: inspections,
        visits: visits,
        requestsLoaded: requestsLoaded,
        inspectionsLoaded: inspectionsLoaded,
        hasMore: hasMore,
        requestError: requestError,
        inspectionError: more ? previous.inspectionError : inspectionError,
        unavailableBookings: unavailable,
      ),
    );
    if (_refreshRequested && active) {
      _refreshRequested = false;
      await _load();
    }
  }

  bool _accessError(String key) => const {
    'requests.errors.access',
    'marketplace.errors.access',
    'dispatch.errors.access',
    'errors.not_authenticated',
    'errors.auth_failed',
  }.contains(key);

  void _clear() {
    if (!isClosed) emit(const ApplianceActivityState(revoked: true));
  }

  @override
  Future<void> close() async {
    await _session.close();
    return super.close();
  }
}
