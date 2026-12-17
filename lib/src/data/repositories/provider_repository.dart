import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:salahly/src/data/models/auth_session.dart';
import 'package:salahly/src/data/models/provider_profile.dart';
import 'package:salahly/src/data/models/provider_avatar.dart';
import 'package:salahly/src/data/models/user_model.dart';
import 'package:salahly/src/data/models/verification_document.dart';
import 'package:salahly/src/data/repositories/auth_repository.dart';
import 'package:salahly/src/data/repositories/catalog_repository.dart';
import 'package:salahly/src/data/repositories/demo_marketplace_store.dart';
import 'package:salahly/src/utils/error_handler.dart';
import 'package:salahly/src/utils/failure.dart';
import 'package:salahly/src/utils/logger.dart';
import 'package:salahly/src/utils/task_runner.dart';
import 'package:salahly/src/utils/typedefs.dart';

typedef _CheckAccess = void Function();

class ProviderRepository {
  ProviderRepository({
    required this._authRepository,
    this._client,
    DemoMarketplaceStore? demoStore,
  }) : _demoStore = demoStore ?? DemoMarketplaceStore();

  final AuthRepository _authRepository;
  final SupabaseClient? _client;
  final DemoMarketplaceStore _demoStore;
  final _pendingAvatars =
      <
        String,
        ({String? path, Uint8List? bytes, String? previousPath, bool uploaded})
      >{};
  final _demoProfiles = <String, ProviderProfile>{};
  final _demoDocuments = <String, VerificationDocument>{};
  final _writingUsers = <String>{};
  final _random = Random.secure();

  static const _bucket = 'provider-verification';
  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );
  static const _sqlErrorKeys = {
    'provider.errors.access',
    'provider.errors.invalid_profile',
    'provider.errors.bio',
    'provider.errors.skills',
    'provider.errors.areas',
    'provider.errors.availability',
    'provider.errors.incomplete',
    'provider.errors.consent',
    'provider.errors.locked',
    'provider.errors.document_unavailable',
    'provider.errors.document_type',
    'provider.errors.document_size',
    'provider.errors.avatar_photo',
    'provider.errors.avatar_consent',
    'provider.errors.avatar_unavailable',
  };

  bool get isDemo => _authRepository.isDemo;

  bool hasPendingAvatar(String userId) => _pendingAvatars.containsKey(userId);

  FutureEither<ProviderAvatar?> retryAvatar(String userId) {
    final pending = _pendingAvatars[userId];
    return pending == null
        ? loadAvatar(userId)
        : saveAvatar(userId: userId, bytes: pending.bytes, consent: true);
  }

  FutureEither<ProviderAvatar?> loadAvatar(String userId) =>
      _withProvider(userId, (check) async {
        if (isDemo) return _demoStore.avatars[userId];
        return _avatar(await _loadAvatarPath(userId, check));
      });

  FutureEither<ProviderAvatar?> saveAvatar({
    required String userId,
    required Uint8List? bytes,
    required bool consent,
  }) => _withProvider(userId, (check) async {
    if (bytes != null) {
      if (!consent) {
        throw const ServerFailure('provider.errors.avatar_consent');
      }
      if (bytes.isEmpty ||
          bytes.length > ProviderAvatar.maxBytes ||
          VerificationDocument.fromBytes(bytes).mimeType != 'image/png') {
        throw const ServerFailure('provider.errors.avatar_photo');
      }
    }
    if (isDemo) {
      if (bytes == null) {
        _demoStore.avatars.remove(userId);
        return null;
      }
      final saved = ProviderAvatar(
        bytes: Uint8List.fromList(bytes).asUnmodifiableView(),
      );
      _demoStore.avatars[userId] = saved;
      return saved;
    }
    final wasPending = hasPendingAvatar(userId);
    if (!wasPending) {
      final previousPath = await _loadAvatarPath(userId, check);
      final token = List.generate(
        16,
        (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      _pendingAvatars[userId] = (
        path: bytes == null ? null : '$userId/$token.png',
        bytes: bytes == null
            ? null
            : Uint8List.fromList(bytes).asUnmodifiableView(),
        previousPath: previousPath,
        uploaded: false,
      );
    }
    final pending = _pendingAvatars[userId]!;
    if (!listEquals(pending.bytes, bytes)) {
      throw const ServerFailure('provider.errors.avatar_uncertain');
    }
    final storage = _client!.storage.from(ProviderAvatar.bucket);
    String? savedPath;
    try {
      if (pending.path != null) {
        var uploaded = pending.uploaded;
        if (!uploaded && wasPending) {
          try {
            final existing = await storage.download(pending.path!);
            check();
            if (!listEquals(existing, pending.bytes)) {
              throw const ServerFailure('provider.errors.avatar_unavailable');
            }
            uploaded = true;
          } on StorageException catch (error) {
            if (error.statusCode != '404' && error.statusCode != '400') rethrow;
          }
        }
        if (!uploaded) {
          try {
            await storage.uploadBinary(
              pending.path!,
              pending.bytes!,
              fileOptions: const FileOptions(
                contentType: 'image/png',
                upsert: false,
              ),
              retryAttempts: 0,
            );
          } on StorageException catch (error) {
            if (error.statusCode != '409') rethrow;
            final existing = await storage.download(pending.path!);
            check();
            if (!listEquals(existing, pending.bytes)) {
              throw const ServerFailure('provider.errors.avatar_unavailable');
            }
          }
        }
        check();
        _pendingAvatars[userId] = (
          path: pending.path,
          bytes: pending.bytes,
          previousPath: pending.previousPath,
          uploaded: true,
        );
      }
      final data = await _client.rpc<Object?>(
        'set_provider_avatar',
        params: {'p_storage_path': pending.path, 'p_consent': consent},
      );
      check();
      savedPath = _avatarPathFrom(data, userId);
      if (savedPath != pending.path) {
        throw const ServerFailure('provider.errors.avatar_unavailable');
      }
    } catch (error) {
      check();
      final definite =
          !wasPending &&
          ((error is PostgrestException &&
                  (_sqlErrorKeys.contains(error.message) ||
                      error.code == '42501' ||
                      error.code == 'PGRST202' ||
                      error.code == '42883')) ||
              (error is StorageException &&
                  const [
                    '400',
                    '401',
                    '403',
                    '404',
                    '413',
                    '415',
                  ].contains(error.statusCode)));
      if (definite) {
        _pendingAvatars.remove(userId);
        if (pending.path != null) {
          try {
            await storage.remove([pending.path!]);
            check();
          } catch (_) {
            check();
            AppLogger.warning('Unused provider photo cleanup deferred.');
          }
        }
        throw error is StorageException
            ? const ServerFailure('provider.errors.avatar_unavailable')
            : _safeFailure(error);
      }
      try {
        savedPath = await _loadAvatarPath(userId, check);
        if (savedPath != pending.path) {
          throw const ServerFailure('provider.errors.avatar_uncertain');
        }
      } catch (_) {
        check();
        // Keep the original bytes/path for an idempotent retry, not a new upload.
        throw const ServerFailure('provider.errors.avatar_uncertain');
      }
    }
    _pendingAvatars.remove(userId);
    if (pending.previousPath != null && pending.previousPath != savedPath) {
      try {
        check();
        await storage.remove([pending.previousPath!]);
        check();
      } catch (_) {
        check();
        AppLogger.warning('Previous provider photo cleanup deferred.');
      }
    }
    return _avatar(savedPath);
  }, writes: true);

  Future<String?> _loadAvatarPath(String userId, _CheckAccess check) async {
    final data = await _client!.rpc<Object?>('get_provider_avatar');
    check();
    return _avatarPathFrom(data, userId);
  }

  String? _avatarPathFrom(Object? data, String userId) {
    if (data is! Map<String, dynamic> ||
        data['provider_id'] != userId ||
        !data.containsKey('storage_path')) {
      throw const ServerFailure('provider.errors.avatar_unavailable');
    }
    final path = data['storage_path'];
    if (path != null &&
        (path is! String ||
            !RegExp('^${RegExp.escape(userId)}/[0-9a-f]{32}\\.(jpg|png)\$')
                .hasMatch(path))) {
      throw const ServerFailure('provider.errors.avatar_unavailable');
    }
    return path as String?;
  }

  ProviderAvatar? _avatar(String? path) => path == null
      ? null
      : ProviderAvatar(
          url: _client!.storage.from(ProviderAvatar.bucket).getPublicUrl(path),
        );

  FutureEither<ProviderProfile> loadProfile(String userId) {
    return _withProvider(userId, (check) => _loadProfile(userId, check));
  }

  FutureEither<ProviderProfile> saveProfile(ProviderProfile profile) {
    return _withProvider(profile.userId, (check) async {
      final validation = profile.validate();
      if (validation != null) throw ServerFailure(validation);
      if (isDemo) {
        final current =
            _demoProfiles[profile.userId] ??
            ProviderProfile.empty(profile.userId);
        if (!current.canEdit) {
          throw const ServerFailure('provider.errors.locked');
        }
        final categories = (await CatalogRepository().loadCategories()).fold(
          (failure) => throw failure,
          (value) => value,
        );
        check();
        final activeIds = categories
            .where((category) => category.isActive)
            .map((category) => category.id)
            .toSet();
        if (!activeIds.containsAll(profile.skillIds)) {
          throw const ServerFailure('provider.errors.skills');
        }
        final saved = profile.copyWith(
          bio: profile.bio.trim(),
          serviceAreas: profile.serviceAreas
              .map((area) => area.trim())
              .toList(),
          verification: current.verification,
        );
        _demoProfiles[profile.userId] = saved;
        return saved;
      }
      final data = await _client!.rpc<Object?>(
        'save_provider_onboarding',
        params: {
          'p_provider_id': profile.userId,
          'p_bio': profile.bio.trim(),
          'p_skill_ids': profile.skillIds,
          'p_service_areas': profile.serviceAreas
              .map((area) => area.trim())
              .toList(),
          'p_availability': profile.availability
              .map((hours) => hours.toJson())
              .toList(),
        },
      );
      check();
      return _profileFrom(data, profile.userId);
    }, writes: true);
  }

  FutureEither<ProviderProfile> submitVerification({
    required String userId,
    required VerificationDocument document,
    required bool consent,
  }) {
    return _withProvider(userId, (check) async {
      if (!consent) throw const ServerFailure('provider.errors.consent');
      final profile = await _loadProfile(userId, check);
      check();
      if (!profile.canSubmit) {
        throw const ServerFailure('provider.errors.locked');
      }
      final validation = profile.validate(forSubmission: true);
      if (validation != null) throw ServerFailure(validation);

      final token = List.generate(
        16,
        (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      final path = '$userId/$token.${document.extension}';
      if (isDemo) {
        final submitted = profile.copyWith(
          verification: ProviderVerification(
            id: 'demo-$token',
            documentPath: path,
            mimeType: document.mimeType,
            sizeBytes: document.sizeBytes,
            status: ProviderVerificationStatus.pending,
            submittedAt: DateTime.now().toUtc(),
          ),
        );
        _demoProfiles[userId] = submitted;
        _demoDocuments[userId] = document;
        return submitted;
      }

      final storage = _client!.storage.from(_bucket);
      try {
        await storage.uploadBinary(
          path,
          document.bytes,
          fileOptions: FileOptions(
            contentType: document.mimeType,
            upsert: false,
          ),
          retryAttempts: 0,
        );
        check();
        final data = await _client.rpc<Object?>(
          'submit_provider_verification',
          params: {
            'p_provider_id': userId,
            'p_document_path': path,
            'p_consent': consent,
          },
        );
        check();
        final submitted = _profileFrom(data, userId);
        if (submitted.verification?.documentPath != path) {
          throw const ServerFailure('provider.errors.upload');
        }
        return submitted;
      } catch (error) {
        final original = _safeFailure(
          error,
          fallback: 'provider.errors.upload',
        );
        // Never retry or clean up using a replacement account's credentials.
        try {
          check();
        } on Failure {
          AppLogger.warning(
            'Verification cleanup deferred; authorization unavailable.',
          );
          rethrow;
        }
        if (error is StorageException && error.statusCode == '409') {
          throw original;
        }
        final ProviderProfile canonical;
        try {
          canonical = await _loadProfile(userId, check);
          check();
        } catch (_) {
          check();
          AppLogger.warning(
            'Verification reconciliation failed; cleanup deferred.',
          );
          throw ServerFailure('provider.errors.cleanup', error: original);
        }
        // A lost response can still mean the transaction committed, even reviewed.
        if (canonical.verification?.documentPath == path) return canonical;
        try {
          // SQL also denies deletion of referenced evidence across commit races.
          await storage.remove([path]);
          check();
        } catch (_) {
          check();
          AppLogger.warning(
            'Verification cleanup failed; reload before retrying.',
          );
          throw ServerFailure('provider.errors.cleanup', error: original);
        }
        throw original;
      }
    }, writes: true);
  }

  FutureEither<Uint8List> loadDocument({
    required String userId,
    required String verificationId,
  }) {
    return _withProvider(userId, (check) async {
      final profile = await _loadProfile(userId, check);
      check();
      final verification = profile.verification;
      if (verificationId.isEmpty ||
          verification == null ||
          verification.id != verificationId ||
          !RegExp('^${RegExp.escape(userId)}/[0-9a-f]{32}\\.(jpg|png)\$')
              .hasMatch(verification.documentPath)) {
        throw const ServerFailure('provider.errors.document_unavailable');
      }
      if (verification.sizeBytes <= 0 ||
          verification.sizeBytes > VerificationDocument.maxBytes) {
        throw const ServerFailure('provider.errors.document_size');
      }
      if (verification.mimeType != 'image/jpeg' &&
          verification.mimeType != 'image/png') {
        throw const ServerFailure('provider.errors.document_type');
      }
      final VerificationDocument document;
      if (isDemo) {
        final stored = _demoDocuments[userId];
        if (stored == null) {
          throw const ServerFailure('provider.errors.document_unavailable');
        }
        document = stored;
      } else {
        final bytes = BytesBuilder(copy: false);
        try {
          final stream = _client!.storage
              .from(_bucket)
              .downloadStream(verification.documentPath);
          await for (final chunk in stream) {
            check();
            if (bytes.length + chunk.length > VerificationDocument.maxBytes) {
              throw const ServerFailure('provider.errors.document_size');
            }
            bytes.add(chunk);
          }
        } on Failure {
          rethrow;
        } catch (_) {
          check();
          throw const ServerFailure('provider.errors.document_unavailable');
        }
        check();
        document = VerificationDocument.fromBytes(bytes.takeBytes());
      }
      if (document.sizeBytes != verification.sizeBytes ||
          document.mimeType != verification.mimeType ||
          !verification.documentPath.endsWith('.${document.extension}')) {
        throw const ServerFailure('provider.errors.document_unavailable');
      }
      return document.bytes;
    });
  }

  Future<ProviderProfile> _loadProfile(
    String userId,
    _CheckAccess check,
  ) async {
    if (isDemo) {
      return _demoProfiles[userId] ?? ProviderProfile.empty(userId);
    }
    final data = await _client!.rpc<Object?>(
      'get_provider_onboarding',
      params: {'p_provider_id': userId},
    );
    check();
    return _profileFrom(data, userId);
  }

  ProviderProfile _profileFrom(Object? data, String userId) {
    try {
      final profile = ProviderProfile.fromJson(data as Map<String, dynamic>);
      if (profile.userId != userId) {
        throw const ServerFailure('provider.errors.access');
      }
      if (profile.validate() != null) {
        throw const ServerFailure('provider.errors.invalid_profile');
      }
      return profile;
    } on Failure {
      rethrow;
    } catch (_) {
      throw const ServerFailure('provider.errors.invalid_profile');
    }
  }

  FutureEither<T> _withProvider<T>(
    String userId,
    Future<T> Function(_CheckAccess check) action, {
    bool writes = false,
  }) {
    return runTask(() async {
      StreamSubscription<AuthSession>? subscription;
      StreamSubscription<AuthState>? sdkSubscription;
      GoTrueClient? sdkAuth;
      var invalidated = false;
      var ownsWriteLock = false;
      bool matches(AuthSession session) =>
          userId.trim().isNotEmpty &&
          session.user?.id == userId &&
          session.user?.role == UserRole.provider &&
          !session.needsPasswordUpdate;

      void check() {
        if (invalidated ||
            (sdkAuth != null && sdkAuth.currentSession?.user.id != userId)) {
          throw const ServerFailure('provider.errors.access');
        }
      }

      try {
        if (!isDemo && _client == null) {
          throw const ServerFailure('errors.database_setup');
        }
        if (!isDemo && !_uuid.hasMatch(userId)) {
          throw const ServerFailure('provider.errors.access');
        }
        if (!isDemo) {
          sdkAuth = _client!.auth;
          var firstEvent = true;
          sdkSubscription = sdkAuth.onAuthStateChange.listen(
            (state) {
              // The first event is replayed. Restoring the same session can
              // replace the Session object without emitting a new auth event.
              final replay = firstEvent;
              firstEvent = false;
              if (state.session?.user.id != userId ||
                  state.event == AuthChangeEvent.signedOut ||
                  state.event == AuthChangeEvent.passwordRecovery ||
                  (!replay &&
                      (state.event == AuthChangeEvent.signedIn ||
                          state.event == AuthChangeEvent.initialSession))) {
                invalidated = true;
              }
            },
            onError: (Object _) => invalidated = true,
            onDone: () => invalidated = true,
          );
        }
        // Keep an operation invalidated even after logout followed by same-user login.
        subscription = _authRepository.onAuthStateChanged.listen(
          (session) {
            if (!matches(session)) invalidated = true;
          },
          onError: (Object _) => invalidated = true,
          onDone: () => invalidated = true,
        );
        check();
        // Only this initial check reads the role/profile over the network.
        final session = (await _authRepository.checkAuthState()).fold(
          (_) => throw const ServerFailure('provider.errors.access'),
          (value) => value,
        );
        check();
        if (!matches(session)) {
          throw const ServerFailure('provider.errors.access');
        }
        if (writes) {
          ownsWriteLock = _writingUsers.add(userId);
          if (!ownsWriteLock) {
            throw const ServerFailure('provider.errors.locked');
          }
        }
        final result = await action(check);
        check();
        return result;
      } catch (error) {
        check();
        throw _safeFailure(error);
      } finally {
        if (ownsWriteLock) _writingUsers.remove(userId);
        unawaited(subscription?.cancel());
        unawaited(sdkSubscription?.cancel());
      }
    });
  }

  Failure _safeFailure(
    Object error, {
    String fallback = 'errors.request_failed',
  }) {
    if (error is Failure) return error;
    if (error is PostgrestException) {
      if (_sqlErrorKeys.contains(error.message)) {
        return ServerFailure(error.message);
      }
      if (error.code == 'PGRST202' || error.code == '42883') {
        return const ServerFailure('errors.database_setup');
      }
      return ServerFailure(AppErrorHandler.format(error));
    }
    if (error is TimeoutException || error is AuthRetryableFetchException) {
      return const NetworkFailure('errors.network');
    }
    // Backend exceptions can contain object paths or tokens. Do not retain/log them.
    return ServerFailure(fallback);
  }
}
