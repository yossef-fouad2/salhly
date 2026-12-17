import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show Uint8List, compute;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../services/ai_photo_preparer.dart';
import '../../utils/failure.dart';
import '../../utils/task_runner.dart';
import '../../utils/typedefs.dart';
import '../models/ai_diagnosis.dart';
import '../models/auth_session.dart';
import '../models/service_request.dart';
import '../models/user_model.dart';
import 'auth_repository.dart';

class AiDiagnosisRepository {
  AiDiagnosisRepository({
    required AuthRepository authRepository,
    this._client,
    this._timeout = const Duration(seconds: 35),
    AiPhotoPreparation? preparePhoto,
  }) : _auth = authRepository,
       _preparePhoto = preparePhoto ?? const AiPhotoPreparer().prepare {
    // Demo must not even subscribe to an accidentally supplied live client.
    if (isDemo) return;
    final initial = _client?.auth.currentSession;
    var authUserId = initial?.user.id;
    _authChanges = _auth.onAuthStateChanged.listen(
      (session) {
        _authHealthy = true;
        if (!_matches(session, authUserId ?? '') ||
            session.user?.id != _client?.auth.currentSession?.user.id) {
          _invalidate();
        }
        authUserId = session.user?.id;
      },
      onError: (Object _) {
        _authHealthy = false;
        _invalidate();
      },
      onDone: () {
        _authHealthy = false;
        _invalidate();
      },
    );
    var first = true;
    var sdkUserId = initial?.user.id;
    var sdkIdentity = initial == null ? null : _identity(initial);
    _sdkChanges = _client?.auth.onAuthStateChange.listen(
      (state) {
        _sdkHealthy = true;
        final replay = first && state.event == AuthChangeEvent.initialSession;
        first = false;
        if (!_sameSession(state.session, sdkUserId ?? '', sdkIdentity) ||
            state.event == AuthChangeEvent.signedOut ||
            state.event == AuthChangeEvent.passwordRecovery ||
            (!replay &&
                (state.event == AuthChangeEvent.signedIn ||
                    state.event == AuthChangeEvent.initialSession))) {
          _invalidate();
        }
        sdkUserId = state.session?.user.id;
        sdkIdentity = state.session == null ? null : _identity(state.session!);
      },
      onError: (Object _) {
        _sdkHealthy = false;
        _invalidate();
      },
      onDone: () {
        _sdkHealthy = false;
        _invalidate();
      },
    );
  }

  final AuthRepository _auth;
  final SupabaseClient? _client;
  final Duration _timeout;
  final AiPhotoPreparation _preparePhoto;
  StreamSubscription<AuthSession>? _authChanges;
  StreamSubscription<AuthState>? _sdkChanges;
  var _generation = 0;
  var _authHealthy = true;
  var _sdkHealthy = true;
  var _disposed = false;
  final _cancelByUser = <String, void Function()>{};

  bool get isDemo => _auth.isDemo;

  FutureEither<AiDiagnosis> analyze({
    required String userId,
    required RequestPhotoInput photo,
    required String description,
    required String locale,
    required bool consent,
    bool Function()? isActive,
  }) => runTask(() async {
    if (isDemo) throw const ServerFailure('ai.errors.demo');
    if (!consent) throw const ServerFailure('ai.errors.consent');
    final elapsed = Stopwatch()..start();
    final text = description.trim();
    if (text.runes.length < 10 ||
        description.runes.length > 1000 ||
        (locale != 'en' && locale != 'ar')) {
      throw const ServerFailure('ai.errors.input');
    }
    if (_client == null) throw const ServerFailure('ai.errors.unavailable');
    final initial = _client.auth.currentSession;
    final sessionIdentity = initial == null ? null : _identity(initial);
    final generation = _generation;
    final abort = Completer<void>();
    void cancel() {
      if (!abort.isCompleted) abort.complete();
    }

    void check([AuthSession? current]) {
      var active = false;
      try {
        active = isActive?.call() ?? true;
      } catch (_) {
        // A failed caller guard must never send content or leak its exception.
      }
      if (_disposed ||
          !_authHealthy ||
          !_sdkHealthy ||
          !active ||
          generation != _generation ||
          userId.isEmpty ||
          initial?.user.id != userId ||
          !_sameSession(_client.auth.currentSession, userId, sessionIdentity)) {
        throw const ServerFailure('ai.errors.access');
      }
      if (current != null && !_matches(current, userId)) {
        _invalidate();
        throw const ServerFailure('ai.errors.access');
      }
      // A continuation can run after the deadline but before the timer callback.
      if (abort.isCompleted || elapsed.elapsed >= _timeout) {
        cancel();
        throw const ServerFailure('ai.errors.timeout');
      }
    }

    check();
    if (_cancelByUser.containsKey(userId)) {
      throw const ServerFailure('ai.errors.busy');
    }
    _cancelByUser[userId] = cancel;
    final deadline = Timer(_timeout - elapsed.elapsed, cancel);
    // Race each stage, not the whole workflow: a late auth read or native
    // decode cannot resume the upload path or touch a subsequent attempt.
    late final stopped = abort.future.then<Never>(
      (_) => throw const ServerFailure('ai.errors.timeout'),
    );
    Future<T> bounded<T>(Future<T> operation) =>
        Future.any([operation, stopped]);

    Future<void> currentCustomer() async {
      check();
      final current = (await bounded(_auth.checkAuthState())).fold(
        (_) => throw const ServerFailure('ai.errors.access'),
        (session) => session,
      );
      check(current);
    }

    try {
      await currentCustomer();
      check();
      PreparedAiPhoto prepared;
      try {
        prepared = await bounded(_preparePhoto(photo));
      } on TimeoutException {
        rethrow;
      } catch (_) {
        check();
        throw const ServerFailure('ai.errors.photo');
      }
      check();
      if (prepared.bytes.length > AiPhotoPreparer.maxBytes ||
          RequestPhotoInput.detectMimeType(prepared.bytes) !=
              prepared.mimeType) {
        throw const ServerFailure('ai.errors.photo');
      }
      final payload = (photo: prepared, description: text, locale: locale);
      // Byte bodies bypass the SDK's second UTF-8 conversion on the UI isolate.
      final body = prepared.bytes.length >= 64 * 1024
          ? await bounded(
              compute(
                _encodeAnalysis,
                payload,
                debugLabel: 'AI request encoding',
              ),
            )
          : _encodeAnalysis(payload);
      check();
      await currentCustomer();
      check();
      FunctionResponse? response;
      Object? invocationError;
      try {
        response = await bounded(
          _client.functions.invoke(
            'ai-diagnose',
            abortSignal: abort.future,
            queryParameters: const {'pricing': '1'},
            headers: const {'Content-Type': 'application/json'},
            body: body,
          ),
        );
      } catch (error) {
        invocationError = error;
      }
      check();
      await currentCustomer();
      check();
      if (invocationError != null) throw invocationError;
      if (response == null) throw const ServerFailure('ai.errors.failed');
      if (response.status != 200) {
        throw _statusFailure(response.status, response.data);
      }
      final AiDiagnosis diagnosis;
      try {
        diagnosis = AiDiagnosis.fromJson(response.data);
      } catch (_) {
        throw const ServerFailure('ai.errors.invalid_response');
      }
      check();
      return diagnosis;
    } catch (error) {
      check();
      if (error is Failure &&
          (_errors.contains(error.message) ||
              _providerErrorStatuses.containsKey(error.message))) {
        throw ServerFailure(error.message);
      }
      if (error is FunctionException) {
        throw _statusFailure(error.status, error.details);
      }
      if (error is TimeoutException) {
        throw const ServerFailure('ai.errors.timeout');
      }
      throw const ServerFailure('ai.errors.failed');
    } finally {
      deadline.cancel();
      _cancelByUser.remove(userId);
    }
  });

  bool _matches(AuthSession session, String userId) =>
      session.user?.id == userId &&
      session.user?.role == UserRole.customer &&
      !session.needsPasswordUpdate;

  bool _sameSession(Session? session, String userId, String? identity) =>
      session != null &&
      session.user.id == userId &&
      _identity(session) == identity;

  String _identity(Session session) {
    // A refreshed JWT keeps session_id; a new login for the same user does not.
    try {
      final claims = jsonDecode(
        utf8.decode(
          base64Url.decode(
            base64Url.normalize(session.accessToken.split('.')[1]),
          ),
        ),
      );
      if (claims is Map && claims['session_id'] is String) {
        return claims['session_id'] as String;
      }
    } catch (_) {
      // Test/local SDK sessions may not use JWTs. Auth events still revoke them.
    }
    return session.refreshToken ?? session.accessToken;
  }

  void _invalidate() {
    _generation++;
    for (final cancel in _cancelByUser.values) {
      cancel();
    }
  }

  static const _errors = {
    'ai.errors.access',
    'ai.errors.consent',
    'ai.errors.input',
    'ai.errors.photo',
    'ai.errors.demo',
    'ai.errors.unavailable',
    'ai.errors.rate_limited',
    'ai.errors.timeout',
    'ai.errors.failed',
    'ai.errors.invalid_response',
    'ai.errors.busy',
  };

  static const _providerErrorStatuses = {
    'ai.errors.provider_quota': 429,
    'ai.errors.provider_no_quota': 429,
    'ai.errors.provider_busy': 503,
    'ai.errors.provider_setup': 502,
  };

  Failure _statusFailure(int status, [Object? details]) {
    final key = details is Map ? details['error'] : null;
    if (key is String &&
        (_errors.contains(key) || _providerErrorStatuses[key] == status)) {
      return ServerFailure(key);
    }
    return ServerFailure(switch (status) {
      401 || 403 => 'ai.errors.access',
      429 => 'ai.errors.rate_limited',
      408 || 504 => 'ai.errors.timeout',
      404 || 503 => 'ai.errors.unavailable',
      _ => 'ai.errors.failed',
    });
  }

  Future<void> dispose() async {
    _disposed = true;
    _invalidate();
    await _authChanges?.cancel();
    await _sdkChanges?.cancel();
  }
}

Uint8List _encodeAnalysis(
  ({PreparedAiPhoto photo, String description, String locale}) payload,
) {
  final bytes = JsonUtf8Encoder(null, null, 16384).convert({
    'image_base64': base64Encode(payload.photo.bytes),
    'mime_type': payload.photo.mimeType,
    'description': payload.description,
    'locale': payload.locale,
    'consent': true,
  });
  return bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
}
