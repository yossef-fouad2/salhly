import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:image/image.dart' as img;
import 'package:salahly/src/data/models/ai_diagnosis.dart';
import 'package:salahly/src/data/models/auth_session.dart';
import 'package:salahly/src/data/models/maintenance.dart';
import 'package:salahly/src/data/models/service_request.dart';
import 'package:salahly/src/data/repositories/ai_diagnosis_repository.dart';
import 'package:salahly/src/services/ai_photo_preparer.dart';
import 'package:salahly/src/utils/failure.dart';
import 'package:salahly/src/utils/typedefs.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'ai_diagnosis_model_test.dart' show diagnosisJson;
import 'matching_fixtures.dart' as f;

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jWZkAAAAASUVORK5CYII=',
);
final _photo = RequestPhotoInput.fromBytes(_png);
final _prepared = PreparedAiPhoto(bytes: _png);

class _SingleConnection extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)..maxConnectionsPerHost = 1;
}

void main() {
  late f.LoopbackBackend backend;
  late f.SessionAuth auth;
  late AiDiagnosisRepository repository;
  late AiPhotoPreparation prepare;
  var preparationCalls = 0;
  Future<void> startBackend() async {
    backend = await f.LoopbackBackend.start();
    auth = f.SessionAuth(demo: false);
    preparationCalls = 0;
    prepare = (_) async {
      preparationCalls++;
      return _prepared;
    };
    backend.intercept = (call) => call.uri.path == '/functions/v1/ai-diagnose'
        ? f.Reply.json(diagnosisJson())
        : null;
  }

  Future<void> closeBackend() async {
    await repository.dispose();
    await auth.dispose();
    expect(backend.unexpected, isEmpty);
    await backend.close();
  }

  FutureEither<AiDiagnosis> analyze({
    String userId = f.customerId,
    String description = 'The washer will not drain.',
    String locale = 'en',
    bool consent = true,
    bool Function()? isActive,
  }) => repository.analyze(
    userId: userId,
    photo: _photo,
    description: description,
    locale: locale,
    consent: consent,
    isActive: isActive,
  );

  group('AI live SDK boundary', () {
    setUp(() async {
      await startBackend();
      repository = AiDiagnosisRepository(
        authRepository: auth,
        client: backend.client,
        preparePhoto: (photo) => prepare(photo),
      );
    });
    tearDown(closeBackend);

    test('negotiates on one authenticated minimal photo POST and accepts a legacy reply', () async {
      final original = Uint8List.fromList(_photo.bytes);
      final result = await f.success(analyze());
      expect(result.categorySlug, 'washing-machine');
      expect(result.repairScope, isNull);
      expect(result.hasRepairScopeAssessment, isFalse);
      expect(preparationCalls, 1);
      expect(auth.checkCalls, 3);
      final call = backend.calls.single;
      expect(call.method, 'POST');
      expect(call.uri.path, '/functions/v1/ai-diagnose');
      expect(call.uri.queryParametersAll, {
        'pricing': ['1'],
      });
      expect(call.authorization, 'Bearer test-token-${f.customerId}');
      expect(call.json, {
        'image_base64': base64Encode(_prepared.bytes),
        'mime_type': 'image/png',
        'description': 'The washer will not drain.',
        'locale': 'en',
        'consent': true,
      });
      expect(jsonEncode(call.json), isNot(contains(f.customerId)));
      expect(jsonEncode(call.json), isNot(contains(_photo.id)));
      expect(_photo.bytes, original);
      expect(_photo.mimeType, 'image/png');
    });

    test('large sanitized JPEG uses the same JSON contract and preserves Arabic and escapes', () async {
      final random = Random(12);
      final image = img.Image(width: 400, height: 300);
      for (final pixel in image) {
        pixel.setRgb(
          random.nextInt(256),
          random.nextInt(256),
          random.nextInt(256),
        );
      }
      final jpeg = img.encodeJpg(image, quality: 90);
      expect(jpeg.length, greaterThan(64 * 1024));
      prepare = (_) async =>
          PreparedAiPhoto(bytes: jpeg, mimeType: 'image/jpeg');
      const symptoms = 'المياه في الغسالة.\nIt says "drain", not spin.';
      await f.success(analyze(description: symptoms, locale: 'ar'));
      final call = backend.calls.single;
      expect(call.contentType, 'application/json');
      expect(call.authorization, 'Bearer test-token-${f.customerId}');
      expect(call.json, {
        'image_base64': base64Encode(jpeg),
        'mime_type': 'image/jpeg',
        'description': symptoms,
        'locale': 'ar',
        'consent': true,
      });
    });

    for (final scope in [RepairScope.washingMachineDrainService, null]) {
      test(
        'v2 ${scope?.wireName ?? 'abstention'} needs no second upload or rate lookup',
        () async {
          backend.intercept = (call) =>
              call.uri.path == '/functions/v1/ai-diagnose' &&
                  call.uri.queryParameters['pricing'] == '1'
              ? f.Reply.json({
                  ...diagnosisJson(),
                  'likely_category': 'appliance_repair',
                  'confidence': scope == null ? 'low' : 'medium',
                  'repair_scope': scope?.wireName,
                })
              : null;
          final result = await f.success(analyze());
          expect(result.repairScope, scope);
          expect(result.hasRepairScopeAssessment, isTrue);
          expect(preparationCalls, 1);
          expect(
            backend.calls.single.json['image_base64'],
            base64Encode(_prepared.bytes),
          );
        },
      );
    }

    test(
      'does not retain diagnosis or memoize photo/text across calls',
      () async {
        await f.success(analyze());
        backend.intercept = (_) => f.Reply.json({
          ...diagnosisJson(),
          'suggested_title': 'Another current response',
        });
        final result = await f.success(
          analyze(description: 'A different fault here.'),
        );
        expect(result.title, 'Another current response');
        expect(preparationCalls, 2);
        expect(backend.calls, hasLength(2));
        expect(
          backend.calls.last.json['description'],
          'A different fault here.',
        );
      },
    );

    test('requires explicit consent before preparation or network', () async {
      await f.failure(analyze(consent: false), 'ai.errors.consent');
      expect(preparationCalls, 0);
      expect(backend.calls, isEmpty);
    });
    for (final description in ['short', ' ' * 10, 'x' * 1001]) {
      test(
        'rejects invalid description length ${description.length}',
        () async {
          await f.failure(analyze(description: description), 'ai.errors.input');
          expect(preparationCalls, 0);
          expect(backend.calls, isEmpty);
        },
      );
    }
    for (final locale in ['EN', 'fr', 'ar-EG', '']) {
      test('rejects unsupported locale $locale', () async {
        await f.failure(analyze(locale: locale), 'ai.errors.input');
        expect(backend.calls, isEmpty);
      });
    }

    test('accepts both locales and counts description codepoints', () async {
      final text = String.fromCharCode(0x1f527) * 1000;
      await f.success(analyze(description: text, locale: 'ar'));
      expect(backend.calls.single.json['description'], text);
      expect(backend.calls.single.json['locale'], 'ar');
    });

    test(
      'requires current customer and rejects another requested user',
      () async {
        await f.failure(analyze(userId: f.otherId), 'ai.errors.access');
        auth.session = const AuthSession(user: f.provider);
        await f.failure(analyze(), 'ai.errors.access');
        expect(preparationCalls, 0);
        expect(backend.calls, isEmpty);
      },
    );

    test(
      'recovery state is denied even with a valid SDK customer session',
      () async {
        auth.session = const AuthSession(
          user: f.customer,
          needsPasswordUpdate: true,
        );
        await f.failure(analyze(), 'ai.errors.access');
        expect(backend.calls, isEmpty);
      },
    );

    test(
      'sanitizes preparation exception without reflecting user metadata',
      () async {
        prepare = (_) => Future.error(StateError(f.privateError));
        await f.failure(analyze(), 'ai.errors.photo');
        expect(backend.calls, isEmpty);
      },
    );

    test('rejects invalid injected prepared output', () async {
      prepare = (_) async => PreparedAiPhoto(bytes: Uint8List(0));
      await f.failure(analyze(), 'ai.errors.photo');
      prepare = (_) async =>
          PreparedAiPhoto(bytes: _prepared.bytes, mimeType: 'image/jpeg');
      await f.failure(analyze(), 'ai.errors.photo');
      expect(backend.calls, isEmpty);
    });

    for (final response in [
      null,
      <Object?>[],
      'upstream ${f.privateError}',
      {...diagnosisJson(), 'follow_up_questions': null},
      {...diagnosisJson(), 'confidence': 0.8},
      {...diagnosisJson(), 'repair_scope': 'unknown'},
      {...diagnosisJson(), 'repair_scope': null, 'estimated_price': 100},
      {'error': f.privateError},
    ]) {
      test('rejects malformed success ${response.runtimeType}', () async {
        backend.intercept = (_) => f.Reply.json(response);
        await f.failure(analyze(), 'ai.errors.invalid_response');
        expect(preparationCalls, 1);
        expect(backend.calls, hasLength(1));
      });
    }

    for (final entry in {
      400: 'failed',
      401: 'access',
      403: 'access',
      404: 'unavailable',
      408: 'timeout',
      429: 'rate_limited',
      500: 'failed',
      502: 'failed',
      503: 'unavailable',
      504: 'timeout',
    }.entries) {
      test('sanitizes HTTP ${entry.key} with private error payload', () async {
        backend.intercept = (_) => f.Reply.json({
          'error': f.privateError,
          'message': f.privateError,
          'raw_upstream': f.privateError,
          'reason': 'ai.errors.provider_no_quota',
        }, status: entry.key);
        await f.failure(analyze(), 'ai.errors.${entry.value}');
        expect(backend.calls, hasLength(1));
      });
    }

    for (final entry in const {
      'ai.errors.invalid_response': 502,
      'ai.errors.rate_limited': 429,
      'ai.errors.provider_quota': 429,
      'ai.errors.provider_no_quota': 429,
      'ai.errors.provider_busy': 503,
      'ai.errors.provider_setup': 502,
    }.entries) {
      test('returns only ${entry.key} after one photo POST', () async {
        backend.intercept = (_) => f.Reply.json({
          'error': entry.key,
          'details': f.privateError,
        }, status: entry.value);
        await f.failure(analyze(), entry.key);
        expect(preparationCalls, 1);
        final call = backend.calls.single;
        expect(call.method, 'POST');
        expect(call.json['image_base64'], base64Encode(_prepared.bytes));
      });
    }

    for (final (status, code, fallback) in const [
      (403, 'provider_setup', 'access'),
      (429, 'provider_busy', 'rate_limited'),
      (502, 'provider_no_quota', 'failed'),
      (503, 'provider_quota', 'unavailable'),
    ]) {
      test('ignores mismatched $code on HTTP $status', () async {
        backend.intercept = (_) =>
            f.Reply.json({'error': 'ai.errors.$code'}, status: status);
        await f.failure(analyze(), 'ai.errors.$fallback');
        expect(backend.calls, hasLength(1));
      });
    }

    test('sanitizes disconnected upstream failure', () async {
      backend.intercept = (_) => const f.Reply.disconnected();
      await f.failure(analyze(), 'ai.errors.failed');
    });

    test(
      'one active call per user; rejected call does not release lock',
      () async {
        final entered = Completer<void>();
        final release = Completer<f.Reply>();
        backend.intercept = (_) {
          entered.complete();
          return release.future;
        };
        final pending = analyze();
        await entered.future;
        await f.failure(analyze(), 'ai.errors.busy');
        await f.failure(analyze(), 'ai.errors.busy');
        release.complete(f.Reply.json(diagnosisJson()));
        await f.success(pending);
        expect(preparationCalls, 1);
        expect(backend.calls, hasLength(1));
      },
    );

    for (final change in ['logout', 'account', 'recovery', 'error', 'closed']) {
      test('invalidates during photo preparation on auth $change', () async {
        final entered = Completer<void>();
        final release = Completer<PreparedAiPhoto>();
        prepare = (_) {
          entered.complete();
          return release.future;
        };
        final pending = analyze();
        await entered.future;
        switch (change) {
          case 'logout':
            auth.change(const AuthSession());
          case 'account':
            auth.change(const AuthSession(user: f.otherCustomer));
          case 'recovery':
            auth.change(
              const AuthSession(user: f.customer, needsPasswordUpdate: true),
            );
          case 'error':
            auth.streamError();
          case 'closed':
            await auth.closeEvents();
        }
        release.complete(_prepared);
        await f.failure(pending, 'ai.errors.access');
        expect(backend.calls, isEmpty);
      });
    }

    test(
      'rechecks current profile after preparation even without stream event',
      () async {
        prepare = (_) async {
          auth.session = const AuthSession();
          return _prepared;
        };
        await f.failure(analyze(), 'ai.errors.access');
        expect(backend.calls, isEmpty);
      },
    );

    test('rechecks profile after invoke before exposing diagnosis', () async {
      backend.intercept = (_) {
        auth.session = const AuthSession(needsPasswordUpdate: true);
        return f.Reply.json(diagnosisJson());
      };
      await f.failure(analyze(), 'ai.errors.access');
    });

    test(
      'late initial profile read cannot revive an invalidated session',
      () async {
        final read = Completer<Either<Failure, AuthSession>>();
        auth.checkOverride = () => read.future;
        final pending = analyze();
        auth.change(const AuthSession());
        read.complete(right(const AuthSession(user: f.customer)));
        await f.failure(pending, 'ai.errors.access');
        expect(backend.calls, isEmpty);
      },
    );

    test(
      'fresh same-user app session can reuse repository; stale page is denied',
      () async {
        await f.success(analyze());
        auth.change(const AuthSession());
        auth.change(const AuthSession(user: f.customer));
        await f.failure(analyze(isActive: () => false), 'ai.errors.access');
        await f.success(analyze(isActive: () => true));
        expect(backend.calls, hasLength(2));
      },
    );

    test('fresh same-user SDK login can reuse repository', () async {
      await f.success(analyze());
      await backend.client.auth.signOut(scope: SignOutScope.local);
      await backend.setSession();
      await f.success(analyze());
      expect(preparationCalls, 2);
    });

    test('fresh different customer login can reuse repository', () async {
      await f.success(analyze());
      await backend.client.auth.signOut(scope: SignOutScope.local);
      auth.change(const AuthSession());
      await backend.setSession(userId: f.otherId);
      auth.change(const AuthSession(user: f.otherCustomer));
      await f.success(analyze(userId: f.otherId));
      expect(preparationCalls, 2);
      expect(
        backend.calls.last.authorization,
        'Bearer test-token-${f.otherId}',
      );
    });

    test('JWT refresh within the same session preserves valid work and headers', () async {
      String token(String nonce) =>
          '${base64Url.encode(utf8.encode('{"alg":"HS256"}'))}.'
          '${base64Url.encode(utf8.encode(jsonEncode({'sub': f.customerId, 'session_id': '11111111-1111-4111-8111-111111111111', 'nonce': nonce})))}.signature';
      await repository.dispose();
      backend.refreshedToken = token('initial');
      await backend.setSession();
      repository = AiDiagnosisRepository(
        authRepository: auth,
        client: backend.client,
        preparePhoto: (photo) async {
          backend.refreshedToken = token('refreshed');
          await backend.client.auth.refreshSession();
          return _prepared;
        },
      );
      await f.success(analyze());
      final call = backend.calls.singleWhere(
        (call) => call.uri.path == '/functions/v1/ai-diagnose',
      );
      expect(call.authorization, 'Bearer ${token('refreshed')}');
    });

    for (final guard in <bool Function()>[
      () => false,
      () => throw StateError(f.privateError),
    ]) {
      test(
        'inactive or failing caller guard prevents all async work',
        () async {
          await f.failure(analyze(isActive: guard), 'ai.errors.access');
          expect(auth.checkCalls, 0);
          expect(preparationCalls, 0);
          expect(backend.calls, isEmpty);
        },
      );
    }

    test(
      'caller guard cancels during photo preparation before invocation',
      () async {
        var active = true;
        final entered = Completer<void>();
        final release = Completer<PreparedAiPhoto>();
        prepare = (_) {
          entered.complete();
          return release.future;
        };
        final pending = analyze(isActive: () => active);
        await entered.future;
        active = false;
        release.complete(_prepared);
        await f.failure(pending, 'ai.errors.access');
        expect(backend.calls, isEmpty);
      },
    );

    for (final checkNumber in [1, 2, 3]) {
      test('caller guard is rechecked after auth read $checkNumber', () async {
        var active = true;
        auth.checkOverride = () async {
          if (auth.checkCalls == checkNumber) active = false;
          return right(auth.session);
        };
        await f.failure(analyze(isActive: () => active), 'ai.errors.access');
        expect(backend.calls, hasLength(checkNumber == 3 ? 1 : 0));
      });
    }

    test('caller guard discards an already invoked response', () async {
      var active = true;
      final entered = Completer<void>();
      final release = Completer<f.Reply>();
      backend.intercept = (_) {
        entered.complete();
        return release.future;
      };
      final pending = analyze(isActive: () => active);
      await entered.future;
      active = false;
      release.complete(f.Reply.json(diagnosisJson()));
      await f.failure(pending, 'ai.errors.access');
    });

    for (final change in ['account', 'same_user', 'recovery', 'dispose']) {
      test('discards in-flight response after SDK $change', () async {
        final entered = Completer<void>();
        final release = Completer<f.Reply>();
        backend.intercept = (call) {
          if (call.uri.path != '/functions/v1/ai-diagnose') return null;
          entered.complete();
          return release.future;
        };
        final pending = analyze();
        await entered.future;
        switch (change) {
          case 'account':
            await backend.setSession(userId: f.otherId);
          case 'same_user':
            await backend.setSession();
          case 'recovery':
            await backend.client.auth.verifyOTP(
              email: 'customer@test.invalid',
              token: '123456',
              type: OtpType.recovery,
            );
          case 'dispose':
            await repository.dispose();
        }
        release.complete(f.Reply.json(diagnosisJson()));
        await f.failure(pending, 'ai.errors.access');
      });
    }

    test('disposed repository cannot issue another request', () async {
      await repository.dispose();
      await f.failure(analyze(), 'ai.errors.access');
      expect(backend.calls, isEmpty);
    });
  });

  group('AI attempt deadline', () {
    const budget = Duration(seconds: 1);
    setUp(() async {
      await HttpOverrides.runWithHttpOverrides(
        startBackend,
        _SingleConnection(),
      );
      repository = AiDiagnosisRepository(
        authRepository: auth,
        client: backend.client,
        timeout: budget,
        preparePhoto: (photo) => prepare(photo),
      );
    });
    tearDown(closeBackend);

    test('SDK abort frees the only connection for an explicit retry', () async {
      final firstReply = Completer<f.Reply>();
      backend.intercept = (_) => backend.calls.length == 1
          ? firstReply.future
          : f.Reply.json({
              ...diagnosisJson(),
              'suggested_title': 'Retry result',
            });
      final first = analyze();
      try {
        await f.failure(first, 'ai.errors.timeout');
        expect(backend.calls, hasLength(1));
        expect(auth.checkCalls, 2); // No new profile read after the deadline.

        // With maxConnectionsPerHost=1, abandoning just the Future would leave
        // this POST queued behind the first server response until it timed out.
        final retry = await f.success(
          analyze(description: 'An explicit retry.'),
        );
        expect(retry.title, 'Retry result');
        expect(backend.calls.last.json['description'], 'An explicit retry.');
      } finally {
        firstReply.complete(f.Reply.json(diagnosisJson()));
      }
      await f.failure(first, 'ai.errors.timeout');
      expect(preparationCalls, 2);
      expect(auth.checkCalls, 5);
      expect(backend.calls, hasLength(2));
    });

    test(
      'late native preparation cannot upload or unlock a live retry',
      () async {
        final stale = Completer<PreparedAiPhoto>();
        final retryEntered = Completer<void>();
        final retryPhoto = Completer<PreparedAiPhoto>();
        prepare = (_) {
          if (++preparationCalls == 1) return stale.future;
          retryEntered.complete();
          return retryPhoto.future;
        };
        await f.failure(analyze(), 'ai.errors.timeout');
        expect(preparationCalls, 1);
        expect(auth.checkCalls, 1);
        expect(backend.calls, isEmpty);

        final retry = analyze(description: 'Retry after native timeout.');
        await retryEntered.future.timeout(budget);
        stale.complete(_prepared);
        await Future<void>.delayed(Duration.zero);
        await f.failure(analyze(), 'ai.errors.busy');
        expect(auth.checkCalls, 2);
        expect(backend.calls, isEmpty);
        retryPhoto.complete(_prepared);
        await f.success(retry);
        expect(
          backend.calls.single.json['description'],
          'Retry after native timeout.',
        );
      },
    );

    test(
      'preparation and the final profile read share the same budget',
      () async {
        prepare = (_) =>
            Future.delayed(const Duration(milliseconds: 400), () => _prepared);
        final lastRead = Completer<void>();
        auth.checkOverride = () async {
          final current = auth.session;
          if (auth.checkCalls == 3) {
            await Future<void>.delayed(const Duration(milliseconds: 800));
            lastRead.complete();
          }
          return right(current);
        };
        // Each delay fits a fresh 1s timeout; together they must not return a diagnosis.
        await f.failure(analyze(), 'ai.errors.timeout');
        expect(backend.calls, hasLength(1));
        expect(auth.checkCalls, 3);
        await lastRead.future;
      },
    );

    test(
      'revoked caller takes precedence at a stalled invocation deadline',
      () async {
        var active = true;
        final held = Completer<f.Reply>();
        backend.intercept = (_) {
          active = false;
          return held.future;
        };
        try {
          await f.failure(analyze(isActive: () => active), 'ai.errors.access');
          expect(auth.checkCalls, 2);
          expect(backend.calls, hasLength(1));
        } finally {
          held.complete(f.Reply.json(diagnosisJson()));
        }
      },
    );

    test('a known profile denial wins before the overdue timer runs', () async {
      auth.checkOverride = () async {
        // Keep the isolate busy so the read completes ahead of the timer event.
        sleep(budget);
        return right(
          const AuthSession(user: f.customer, needsPasswordUpdate: true),
        );
      };
      await f.failure(analyze(), 'ai.errors.access');
      expect(auth.checkCalls, 1);
      expect(preparationCalls, 0);
      expect(backend.calls, isEmpty);
    });
  });

  test(
    'demo is unavailable without auth checks, photo work or backend calls',
    () async {
      final backend = await f.LoopbackBackend.start();
      final auth = f.SessionAuth(demo: true);
      final repository = AiDiagnosisRepository(
        authRepository: auth,
        client: backend.client,
        preparePhoto: (_) => throw StateError('Demo must not prepare a photo'),
      );
      try {
        await f.failure(
          repository.analyze(
            userId: f.customerId,
            photo: _photo,
            description: 'The washer will not drain.',
            locale: 'en',
            consent: true,
          ),
          'ai.errors.demo',
        );
        expect(auth.checkCalls, 0);
        expect(auth.hasListeners, isFalse);
        expect(backend.calls, isEmpty);
      } finally {
        await repository.dispose();
        await auth.dispose();
        await backend.close();
      }
    },
  );

  test('unconfigured live repository returns controlled unavailable', () async {
    final auth = f.SessionAuth(demo: false);
    final repository = AiDiagnosisRepository(authRepository: auth);
    try {
      await f.failure(
        repository.analyze(
          userId: f.customerId,
          photo: _photo,
          description: 'The washer will not drain.',
          locale: 'en',
          consent: true,
        ),
        'ai.errors.unavailable',
      );
    } finally {
      await repository.dispose();
      await auth.dispose();
    }
  });
}
