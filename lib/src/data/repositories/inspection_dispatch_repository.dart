import 'dart:async';
import 'dart:convert';

import 'package:equatable/equatable.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../utils/failure.dart';
import '../../utils/task_runner.dart';
import '../../utils/typedefs.dart';
import '../models/auth_session.dart';
import '../models/inspection_dispatch.dart';
import '../models/maintenance.dart';
import '../models/service_request.dart';
import '../models/user_model.dart';
import 'auth_repository.dart';
import 'catalog_repository.dart';
import 'demo_inspection_dispatch_store.dart';
import 'demo_maintenance_store.dart';
import 'demo_marketplace_store.dart';

typedef _Check = void Function();

class InspectionDispatchRepository {
  InspectionDispatchRepository({
    required AuthRepository authRepository,
    this._client,
    DemoInspectionDispatchStore? demoStore,
    DemoMaintenanceStore? maintenanceStore,
    DemoMarketplaceStore? marketplaceStore,
    CatalogRepository? catalogRepository,
    DateTime Function()? now,
    this._timeout = const Duration(seconds: 15),
  }) : _auth = authRepository,
       _catalog = catalogRepository ?? CatalogRepository(),
       _now = now ?? DateTime.now,
       _demo = authRepository.isDemo
           ? (demoStore ??
                 DemoInspectionDispatchStore(
                   maintenance:
                       maintenanceStore ??
                       DemoMaintenanceStore(
                         marketplace:
                             marketplaceStore ?? DemoMarketplaceStore(),
                         now: now?.call(),
                       ),
                 ))
           : null {
    if (isDemo &&
        ((maintenanceStore != null &&
                !identical(_demo!.maintenance, maintenanceStore)) ||
            (marketplaceStore != null &&
                !identical(_demo!.marketplace, marketplaceStore)))) {
      throw ArgumentError(
        'Dispatch must share its maintenance and marketplace stores.',
      );
    }
    _authChanges = _auth.onAuthStateChanged.listen(
      (session) {
        _pending.removeWhere(
          (id, pending) =>
              session.needsPasswordUpdate || session.user?.id != id,
        );
      },
      onError: (Object _) => _pending.clear(),
      onDone: _pending.clear,
    );
    if (!isDemo && _client != null) {
      var first = true;
      _sdkChanges = _client.auth.onAuthStateChange.listen(
        (state) {
          final replay = first;
          first = false;
          if (state.event == AuthChangeEvent.signedOut ||
              state.event == AuthChangeEvent.passwordRecovery ||
              (!replay &&
                  (state.event == AuthChangeEvent.signedIn ||
                      state.event == AuthChangeEvent.initialSession))) {
            _pending.clear();
          }
        },
        onError: (Object _) => _pending.clear(),
        onDone: _pending.clear,
      );
    }
  }

  final AuthRepository _auth;
  final SupabaseClient? _client;
  final CatalogRepository _catalog;
  final DemoInspectionDispatchStore? _demo;
  final DateTime Function() _now;
  final Duration _timeout;
  final _pending = <String, InspectionDispatchIntent>{};
  final _writing = <String>{};
  late final StreamSubscription<AuthSession> _authChanges;
  StreamSubscription<AuthState>? _sdkChanges;
  bool _disposed = false;
  bool get isDemo => _auth.isDemo;
  DemoInspectionDispatchStore? get demoStore => _demo;
  InspectionDispatchIntent? pendingIntent({required String userId}) =>
      _pending[userId];

  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );
  static const _sqlErrors = {
    'dispatch.errors.access',
    'dispatch.errors.not_found',
    'dispatch.errors.invalid',
    'dispatch.errors.conflict',
    'dispatch.errors.ineligible',
    'dispatch.errors.busy',
    'dispatch.errors.status',
    'dispatch.errors.expired',
    'dispatch.errors.consent',
    'dispatch.errors.location',
    'dispatch.errors.summary',
    'dispatch.errors.description',
    'dispatch.errors.city',
    'dispatch.errors.address',
    'dispatch.errors.appliance',
    'dispatch.errors.active_search',
    'dispatch.errors.no_match',
    'dispatch.errors.unavailable',
    'dispatch.errors.rate_changed',
    'dispatch.errors.limit',
  };
  static const _setupErrors = {
    '42P01',
    '42883',
    'PGRST202',
    'PGRST204',
    'PGRST205',
  };

  FutureEither<InspectionDispatchState> loadState({required String userId}) =>
      _withActor(userId, (user, check) => _load(user, check));

  FutureEither<InspectionDispatchState> submit(
    DispatchDraft draft, {
    required String userId,
    String? operationId,
  }) => _withActor(userId, (user, check) async {
    final validation = draft.validate();
    if (validation != null) throw ServerFailure(validation);
    return _mutate(
      user,
      'submit_inspection_request',
      {'p_request_id': draft.id, 'p_input': draft.toInput()},
      operationId,
      check,
    );
  }, writes: true);

  FutureEither<InspectionDispatchState> setAvailability({
    required String userId,
    required bool online,
    DispatchPoint? point,
    required bool consent,
    String? operationId,
  }) => _withActor(userId, (user, check) async {
    if (online && !consent) {
      throw const ServerFailure('dispatch.errors.consent');
    }
    if (online && (point == null || !point.valid)) {
      throw const ServerFailure('dispatch.errors.location');
    }
    return _mutate(
      user,
      'set_inspection_availability',
      {
        'p_online': online,
        'p_latitude': online ? point!.latitude : null,
        'p_longitude': online ? point!.longitude : null,
        'p_consent': consent,
      },
      operationId,
      check,
    );
  }, writes: true);

  FutureEither<InspectionDispatchState> advance(
    String requestId, {
    required String userId,
    String? operationId,
  }) => _requestCommand(
    'advance_inspection_dispatch',
    requestId,
    userId,
    operationId,
  );

  FutureEither<InspectionDispatchState> respond(
    String offerId, {
    required String userId,
    required bool accept,
    String? operationId,
  }) => _withActor(userId, (user, check) async {
    _id(offerId);
    return _mutate(
      user,
      'respond_inspection_offer',
      {'p_offer_id': offerId, 'p_accept': accept},
      operationId,
      check,
    );
  }, writes: true);

  FutureEither<InspectionDispatchState> approve(
    String requestId, {
    required String userId,
    required String offerId,
    String? operationId,
  }) => _requestCommand(
    'approve_inspection_fee',
    requestId,
    userId,
    operationId,
    offerId: offerId,
  );

  FutureEither<InspectionDispatchState> decline(
    String requestId, {
    required String userId,
    required String offerId,
    String? operationId,
  }) => _requestCommand(
    'decline_inspection_fee',
    requestId,
    userId,
    operationId,
    offerId: offerId,
  );

  FutureEither<InspectionDispatchState> cancel(
    String requestId, {
    required String userId,
    String? operationId,
  }) => _requestCommand(
    'cancel_inspection_request',
    requestId,
    userId,
    operationId,
  );

  FutureEither<InspectionDispatchState> enableSampleProviders({
    required String userId,
    required bool consent,
  }) => _withActor(userId, (user, check) async {
    if (!isDemo || user.role != UserRole.customer) {
      throw const ServerFailure('dispatch.errors.access');
    }
    if (!consent) throw const ServerFailure('dispatch.errors.consent');
    return _mutate(
      user,
      'demo_enable_inspection_providers',
      {'p_consent': consent},
      null,
      check,
    );
  }, writes: true);

  /// Explicit one-device demonstration, never a live provider impersonation RPC.
  FutureEither<InspectionDispatchState> simulateResponse(
    String requestId, {
    required String userId,
    String? operationId,
  }) => _withActor(userId, (user, check) async {
    if (!isDemo || user.role != UserRole.customer) {
      throw const ServerFailure('dispatch.errors.access');
    }
    _id(requestId);
    return _mutate(
      user,
      'demo_simulate_inspection_response',
      {'p_request_id': requestId},
      operationId,
      check,
    );
  }, writes: true);

  FutureEither<InspectionDispatchState> retryPending({
    required String userId,
  }) => _withActor(userId, (user, check) async {
    final pending = _pending[userId];
    return pending == null
        ? _load(user, check)
        : _execute(user, pending, check);
  }, writes: true);

  FutureEither<InspectionDispatchState> _requestCommand(
    String name,
    String requestId,
    String userId,
    String? operationId, {
    String? offerId,
  }) => _withActor(userId, (user, check) async {
    _id(requestId);
    if (offerId != null) _id(offerId);
    return _mutate(
      user,
      name,
      {'p_request_id': requestId, 'p_offer_id': ?offerId},
      operationId,
      check,
    );
  }, writes: true);

  void _id(String id) {
    if (!ServiceRequestDraft.validId(id)) {
      throw const ServerFailure('dispatch.errors.invalid');
    }
  }

  Future<InspectionDispatchState> _load(AppUser user, _Check check) async {
    check();
    final Map<String, Object?> json;
    if (isDemo) {
      final active = await _activeDemoCategories(check);
      check();
      json = _demo!.state(user.id, _now().toUtc(), active);
    } else {
      json = await _rpc('get_inspection_dispatch_state', const {}, check);
    }
    check();
    return _decode(json, user.id);
  }

  Future<InspectionDispatchState> _mutate(
    AppUser user,
    String name,
    Map<String, Object?> params,
    String? operationId,
    _Check check,
  ) async {
    if (operationId != null) _id(operationId);
    final previous = _pending[user.id];
    if (previous != null &&
        (previous.name != name ||
            jsonEncode(previous.payload) != jsonEncode(params) ||
            (operationId != null && previous.operationId != operationId))) {
      throw const ServerFailure('dispatch.errors.uncertain');
    }
    check();
    final intent =
        previous ??
        InspectionDispatchIntent(
          userId: user.id,
          name: name,
          operationId: operationId ?? newMaintenanceId(),
          payload: params,
        );
    _pending[user.id] = intent;
    return _execute(user, intent, check);
  }

  Future<InspectionDispatchState> _execute(
    AppUser user,
    InspectionDispatchIntent intent,
    _Check check,
  ) async {
    try {
      final Map<String, Object?> json;
      if (isDemo) {
        check();
        final applied = _demo!.hasOperation(
          user.id,
          intent.name,
          intent.params,
        );
        final active = await _activeDemoCategories(check);
        check();
        if (applied) {
          json = _demo.state(user.id, _now().toUtc(), active);
        } else {
          // No await from this ownership check through the shared demo commit.
          json = _demo.command(
            user,
            intent.name,
            intent.params,
            active,
            _now().toUtc(),
          );
        }
      } else {
        json = await _rpc(intent.name, intent.params, check);
      }
      check();
      final result = _decode(json, user.id);
      _effect(result, intent);
      check();
      _pending.remove(user.id);
      return result;
    } catch (error) {
      check();
      if ((isDemo && error is Failure) ||
          (error is PostgrestException &&
              (_sqlErrors.contains(error.message) ||
                  _setupErrors.contains(error.code) ||
                  error.code == '42501'))) {
        _pending.remove(user.id);
        throw _safeFailure(error);
      }
      // A timeout, malformed receipt or failed read cannot prove non-commit.
      throw const ServerFailure('dispatch.errors.uncertain');
    }
  }

  Future<Set<String>> _activeDemoCategories(_Check check) async {
    final categories = (await _catalog.loadCategories().timeout(_timeout))
        .fold((failure) => throw failure, (value) => value);
    check();
    return categories
        .where((category) => category.isActive)
        .map((category) => category.id)
        .toSet();
  }

  Future<Map<String, dynamic>> _rpc(
    String name,
    Map<String, Object?> params,
    _Check check,
  ) async {
    check();
    final session = await _client!.auth.getSession().timeout(_timeout);
    check();
    if (session == null) throw const ServerFailure('dispatch.errors.access');
    final data = await _client
        .rpc<Object?>(name, params: params)
        .setHeader('Authorization', 'Bearer ${session.accessToken}')
        .timeout(_timeout);
    check();
    if (data is! Map<String, dynamic>) {
      throw const FormatException('Invalid dispatch response.');
    }
    return data;
  }

  InspectionDispatchState _decode(Map<String, Object?> json, String userId) {
    final result = InspectionDispatchState.fromJson(json);
    final owned = {for (final item in result.requests) item.id: item};
    final offers = {for (final item in result.offers) item.id: item};
    if (result.requests.any((item) => item.customerId != userId) ||
        (result.presence != null && result.presence!.providerId != userId) ||
        result.offers.any(
          (item) =>
              item.providerId != userId && !owned.containsKey(item.requestId),
        ) ||
        result.visits.any(
          (item) => item.customerId != userId && item.providerId != userId,
        )) {
      throw const ServerFailure('dispatch.errors.access');
    }
    for (final request in result.requests) {
      if (request.candidateOfferId != null &&
          offers[request.candidateOfferId]?.requestId != request.id) {
        throw const FormatException('Invalid inspection candidate.');
      }
    }
    for (final visit in result.visits) {
      final offer = offers[visit.offerId];
      final request = owned[visit.requestId];
      if (offer == null ||
          offer.requestId != visit.requestId ||
          offer.providerId != visit.providerId ||
          offer.fee != visit.fee ||
          offer.providerName != visit.providerName ||
          offer.claimToken != visit.claimToken ||
          offer.status != InspectionOfferStatus.accepted ||
          (request != null &&
              (request.customerId != visit.customerId ||
                  request.description != visit.description ||
                  request.address != visit.address ||
                  request.city != visit.city)) ||
          (visit.customerId == userId &&
              (visit.description == null || visit.address == null))) {
        throw const FormatException('Invalid inspection visit binding.');
      }
      if (visit.providerId == userId &&
          visit.status == InspectionVisitStatus.cancelled &&
          (visit.description != null || visit.address != null)) {
        throw const ServerFailure('dispatch.errors.access');
      }
    }
    final visible = {
      ...owned.keys,
      ...result.offers.map((item) => item.requestId),
      ...result.visits.map((item) => item.requestId),
    };
    if (result.events.any(
      (event) =>
          !visible.contains(event.requestId) ||
          (event.offerId != null &&
              offers[event.offerId]?.requestId != event.requestId) ||
          (event.visitId != null &&
              !result.visits.any(
                (visit) =>
                    visit.id == event.visitId &&
                    visit.requestId == event.requestId,
              )),
    )) {
      throw const ServerFailure('dispatch.errors.access');
    }
    if (!isDemo &&
        (result.offers.any(
              (item) => item.fee.isSample || !_uuid.hasMatch(item.providerId),
            ) ||
            result.visits.any(
              (item) =>
                  item.fee.isSample ||
                  !_uuid.hasMatch(item.customerId) ||
                  !_uuid.hasMatch(item.providerId),
            ) ||
            result.requests.any((item) => !_uuid.hasMatch(item.categoryId)))) {
      throw const FormatException('Invalid live dispatch data.');
    }
    if (result.presence?.observedAt.isAfter(result.serverTime) == true ||
        result.requests.any(
          (item) => item.updatedAt.isAfter(result.serverTime),
        ) ||
        result.offers.any(
          (item) => item.updatedAt.isAfter(result.serverTime),
        ) ||
        result.visits.any(
          (item) => item.updatedAt.isAfter(result.serverTime),
        ) ||
        result.events.any(
          (item) => item.createdAt.isAfter(result.serverTime),
        )) {
      throw const FormatException('Invalid dispatch time.');
    }
    return result;
  }

  void _effect(InspectionDispatchState state, InspectionDispatchIntent intent) {
    final id = intent.requestId;
    final offerId = intent.offerId;
    final request = state.requests
        .where((request) => request.id == id)
        .firstOrNull;
    if (id != null &&
        request == null &&
        !state.visits.any((visit) => visit.requestId == id)) {
      throw const FormatException('Missing dispatch command resource.');
    }
    if (offerId != null &&
        !state.offers.any(
          (offer) =>
              offer.id == offerId && (id == null || offer.requestId == id),
        )) {
      throw const FormatException('Missing dispatch offer.');
    }
    if (intent.name == 'submit_inspection_request') {
      final input = intent.payload['p_input'] as Map<String, Object?>;
      if (request == null ||
          request.applianceId != input['appliance_id'] ||
          request.summary != input['summary'] ||
          request.description != input['description'] ||
          request.city != input['city'] ||
          request.address != input['address'] ||
          request.point.latitude != input['latitude'] ||
          request.point.longitude != input['longitude'] ||
          request.locationConsent != input['location_consent'] ||
          request.disclosureConsent != input['disclosure_consent']) {
        throw const FormatException('Changed frozen dispatch input.');
      }
    }
  }

  FutureEither<T> _withActor<T>(
    String userId,
    Future<T> Function(AppUser, _Check) action, {
    bool writes = false,
  }) => runTask(() async {
    StreamSubscription<AuthSession>? subscription;
    StreamSubscription<AuthState>? sdkSubscription;
    var invalidated = false;
    var ownerRevoked = false;
    var ownsLock = false;
    UserRole? role;
    bool matches(AuthSession session) =>
        userId.isNotEmpty &&
        session.user?.id == userId &&
        !session.needsPasswordUpdate &&
        (role == null || session.user?.role == role);
    void check() {
      if (_disposed ||
          invalidated ||
          (!isDemo &&
              _client != null &&
              _client.auth.currentSession?.user.id != userId)) {
        throw const ServerFailure('dispatch.errors.access');
      }
    }

    try {
      if (!isDemo && _client == null) {
        throw const ServerFailure('dispatch.errors.unavailable');
      }
      if (!isDemo && !_uuid.hasMatch(userId)) {
        throw const ServerFailure('dispatch.errors.access');
      }
      check();
      subscription = _auth.onAuthStateChanged.listen(
        (session) {
          if (!matches(session)) invalidated = true;
          if (session.user?.id != userId || session.needsPasswordUpdate) {
            ownerRevoked = true;
          }
        },
        onError: (Object _) {
          invalidated = true;
          ownerRevoked = true;
        },
        onDone: () {
          invalidated = true;
          ownerRevoked = true;
        },
      );
      if (!isDemo) {
        var first = true;
        sdkSubscription = _client!.auth.onAuthStateChange.listen(
          (state) {
            final replay = first;
            first = false;
            if (state.session?.user.id != userId ||
                state.event == AuthChangeEvent.signedOut ||
                state.event == AuthChangeEvent.passwordRecovery ||
                (!replay &&
                    (state.event == AuthChangeEvent.signedIn ||
                        state.event == AuthChangeEvent.initialSession))) {
              invalidated = true;
              ownerRevoked = true;
            }
          },
          onError: (Object _) {
            invalidated = true;
            ownerRevoked = true;
          },
          onDone: () {
            invalidated = true;
            ownerRevoked = true;
          },
        );
      }
      final session = (await _auth.checkAuthState().timeout(_timeout)).fold(
        (_) => throw const ServerFailure('dispatch.errors.access'),
        (value) => value,
      );
      check();
      if (!matches(session)) {
        throw const ServerFailure('dispatch.errors.access');
      }
      role = session.user!.role;
      if (writes) {
        ownsLock = _writing.add(userId);
        if (!ownsLock) throw const ServerFailure('dispatch.errors.busy');
      }
      final result = await action(session.user!, check);
      check();
      return result;
    } catch (error) {
      if (ownerRevoked || _disposed) _pending.remove(userId);
      check();
      throw _safeFailure(error);
    } finally {
      if (ownsLock) _writing.remove(userId);
      unawaited(subscription?.cancel());
      unawaited(sdkSubscription?.cancel());
    }
  });

  Failure _safeFailure(Object error) {
    if (error is Failure) return error;
    if (error is PostgrestException) {
      if (_sqlErrors.contains(error.message)) {
        return ServerFailure(error.message);
      }
      if (_setupErrors.contains(error.code)) {
        return const ServerFailure('dispatch.errors.unavailable');
      }
      if (error.code == '42501') {
        return const ServerFailure('dispatch.errors.access');
      }
    }
    if (error is FormatException || error is TypeError || error is StateError) {
      return const ServerFailure('dispatch.errors.invalid');
    }
    return const NetworkFailure('errors.network');
  }

  Future<void> dispose() async {
    _disposed = true;
    _pending.clear();
    await _authChanges.cancel();
    await _sdkChanges?.cancel();
  }
}

/// Retained only for the current owner until the same operation is resolved.
class InspectionDispatchIntent extends Equatable {
  InspectionDispatchIntent({
    required this.userId,
    required this.name,
    required this.operationId,
    required Map<String, Object?> payload,
  }) : payload = Map.unmodifiable({
         for (final entry in payload.entries)
           entry.key: entry.value is Map<String, Object?>
               ? Map<String, Object?>.unmodifiable(
                   entry.value! as Map<String, Object?>,
                 )
               : entry.value,
       });
  final String userId;
  final String name;
  final String operationId;
  final Map<String, Object?> payload;
  Map<String, Object?> get params =>
      Map.unmodifiable({...payload, 'p_operation_id': operationId});
  String? get requestId => payload['p_request_id'] as String?;
  String? get offerId => payload['p_offer_id'] as String?;
  @override
  bool get stringify => false;
  @override
  List<Object?> get props => [userId, name, operationId, payload];
}
