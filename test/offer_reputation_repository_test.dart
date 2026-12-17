import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:salahly/src/data/models/auth_session.dart';
import 'package:salahly/src/data/models/marketplace.dart';
import 'package:salahly/src/data/models/offer_provider.dart';
import 'package:salahly/src/data/models/provider_avatar.dart';
import 'package:salahly/src/data/models/provider_profile.dart';
import 'package:salahly/src/data/models/service_request.dart';
import 'package:salahly/src/data/models/user_model.dart';
import 'package:salahly/src/data/models/verification_document.dart';
import 'package:salahly/src/data/repositories/demo_auth_repository.dart';
import 'package:salahly/src/data/repositories/demo_marketplace_store.dart';
import 'package:salahly/src/data/repositories/marketplace_repository.dart';
import 'package:salahly/src/data/repositories/provider_repository.dart';
import 'package:salahly/src/data/repositories/service_request_repository.dart';
import 'package:salahly/src/utils/failure.dart';
import 'package:salahly/src/utils/typedefs.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'marketplace_fixtures.dart' as fixture;

const _token = '0123456789abcdef0123456789abcdef';
const _avatarPath = '${fixture.providerId}/$_token.png';
const _privateDetail = 'private verification path or backend token';
const _otherProvider = AppUser(
  id: fixture.otherId,
  email: 'other-provider@example.test',
  name: 'Other Provider',
  role: UserRole.provider,
);
const _lifecycle = [
  JobStatus.selected,
  JobStatus.onTheWay,
  JobStatus.inProgress,
  JobStatus.awaitingConfirmation,
  JobStatus.completed,
];

void main() {
  late Uint8List photo;
  setUpAll(() async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawColor(const ui.Color(0xff345678), ui.BlendMode.src);
    final picture = recorder.endRecording();
    final image = await picture.toImage(3, 2);
    try {
      final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      photo = Uint8List.fromList(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
    } finally {
      image.dispose();
      picture.dispose();
    }
  });

  test(
    'OfferProvider distinguishes unavailable reputation from zero reviews',
    () {
      final legacy = OfferProvider.fromJson(_offer(legacy: true));
      final empty = OfferProvider.fromJson(_offer());
      final reviewed = OfferProvider.fromJson(_offer(average: 4.25, count: 4));
      expect(legacy.avatarUrl, isNull);
      expect(legacy.averageRating, isNull);
      expect(legacy.reviewCount, isNull);
      expect(legacy.hasRating, isFalse);
      expect(empty.averageRating, isNull);
      expect(empty.reviewCount, 0);
      expect(empty.hasRating, isFalse);
      expect(reviewed.averageRating, 4.25);
      expect(reviewed.reviewCount, 4);
      expect(reviewed.hasRating, isTrue);
      expect(
        () => reviewed.serviceAreas.add('Foreign area'),
        throwsUnsupportedError,
      );
    },
  );

  test(
    'OfferProvider never treats non-finite or out-of-range averages as ratings',
    () {
      for (final average in [
        double.nan,
        double.infinity,
        double.negativeInfinity,
        0,
        6,
      ]) {
        final profile = OfferProvider.fromJson(
          _offer(average: average, count: 2),
        );
        expect(profile.hasRating, isFalse);
      }
    },
  );

  group('Offer reputation demo repositories', () {
    late _SessionAuth auth;
    late DemoMarketplaceStore store;
    late ProviderRepository providers;
    late MarketplaceRepository marketplace;
    late ServiceRequestRepository requests;
    late DateTime clock;

    setUp(() {
      auth = _SessionAuth(demo: true);
      store = DemoMarketplaceStore();
      store.providers[fixture.providerId] = DemoMarketplaceProvider(
        skillIds: const ['demo-plumbing'],
        serviceAreas: const ['Cairo'],
      );
      clock = fixture.instant;
      providers = ProviderRepository(authRepository: auth, demoStore: store);
      marketplace = MarketplaceRepository(
        authRepository: auth,
        demoStore: store,
        now: () => clock,
      );
      requests = ServiceRequestRepository(
        authRepository: auth,
        demoStore: store,
        now: () => clock,
      );
    });
    tearDown(() async {
      expect(auth.hasListeners, isFalse);
      await auth.dispose();
    });

    Future<ProviderQuote> makeOffer({
      String requestId = fixture.requestId,
      AppUser provider = fixture.provider,
    }) async {
      clock = clock.add(const Duration(hours: 1));
      auth.change(const AuthSession(user: fixture.customer));
      await _success(
        requests.submitRequest(
          ServiceRequestDraft(
            id: requestId,
            categoryId: 'demo-plumbing',
            title: fixture.privateTitle,
            description: fixture.privateDescription,
            city: 'Cairo',
            address: fixture.privateAddress,
            consent: true,
          ),
          userId: fixture.customerId,
        ),
      );
      await _success(
        marketplace.publishListing(
          requestId,
          userId: fixture.customerId,
          summary: fixture.summary,
          city: 'Cairo',
          consent: true,
        ),
      );
      auth.change(AuthSession(user: provider));
      final quote = await _success(
        marketplace.saveQuote(
          fixture.draft(request: requestId),
          userId: provider.id,
        ),
      );
      auth.change(const AuthSession(user: fixture.customer));
      return quote;
    }

    Future<OfferProvider> offerProfile(
      String requestId, {
      String providerId = fixture.providerId,
    }) async => (await _success(
      marketplace.loadOfferProviders(
        requestId,
        userId: fixture.customerId,
        providerIds: {providerId},
      ),
    )).single;

    Future<ServiceJob> completeJob(
      String requestId, {
      AppUser provider = fixture.provider,
    }) async {
      final quote = await makeOffer(requestId: requestId, provider: provider);
      var job = await _success(
        marketplace.acceptQuote(
          quote,
          userId: fixture.customerId,
          consent: true,
        ),
      );
      auth.change(AuthSession(user: provider));
      for (final status in _lifecycle.skip(1).take(3)) {
        clock = clock.add(const Duration(minutes: 1));
        job = await _success(
          marketplace.transitionJob(job, status, userId: provider.id),
        );
      }
      auth.change(const AuthSession(user: fixture.customer));
      clock = clock.add(const Duration(minutes: 1));
      return _success(
        marketplace.transitionJob(
          job,
          JobStatus.completed,
          userId: fixture.customerId,
        ),
      );
    }

    test(
      'ordinary and prototype stores have no invented avatars or ratings',
      () async {
        expect(store.avatars, isEmpty);
        expect(store.reviews, isEmpty);
        final prototype = DemoMarketplaceStore.prototype(now: fixture.instant);
        expect(
          prototype.jobs.values.any((job) => job.status == JobStatus.completed),
          isTrue,
        );
        expect(prototype.reviews, isEmpty);
        expect(prototype.avatars, isEmpty);
        final quote = await makeOffer();
        final profile = await offerProfile(quote.requestId);
        expect(profile.avatarBytes, isNull);
        expect(profile.avatarUrl, isNull);
        expect(profile.averageRating, isNull);
        expect(profile.reviewCount, 0);
        expect(profile.hasRating, isFalse);
      },
    );

    test(
      'public avatar requires explicit consent and removal does not',
      () async {
        auth.change(const AuthSession(user: fixture.provider));
        await _failure(
          providers.saveAvatar(
            userId: fixture.providerId,
            bytes: photo,
            consent: false,
          ),
          'provider.errors.avatar_consent',
        );
        expect(store.avatars, isEmpty);
        final saved = await _success(
          providers.saveAvatar(
            userId: fixture.providerId,
            bytes: photo,
            consent: true,
          ),
        );
        await _failure(
          providers.saveAvatar(
            userId: fixture.providerId,
            bytes: photo,
            consent: false,
          ),
          'provider.errors.avatar_consent',
        );
        expect(await _success(providers.loadAvatar(fixture.providerId)), saved);
        expect(
          await _success(
            providers.saveAvatar(
              userId: fixture.providerId,
              bytes: null,
              consent: false,
            ),
          ),
          isNull,
        );
        expect(store.avatars, isEmpty);
        expect(
          await _success(providers.loadAvatar(fixture.providerId)),
          isNull,
        );
      },
    );

    test('avatar reads/writes reject signed-out, foreign, customer and recovery actors', () async {
      for (final session in const [
        AuthSession(),
        AuthSession(user: fixture.customer),
        AuthSession(user: fixture.otherCustomer),
        AuthSession(user: fixture.provider, needsPasswordUpdate: true),
      ]) {
        auth.change(session);
        await _failure(
          providers.loadAvatar(fixture.providerId),
          'provider.errors.access',
        );
        await _failure(
          providers.saveAvatar(
            userId: fixture.providerId,
            bytes: photo,
            consent: true,
          ),
          'provider.errors.access',
        );
      }
      auth.change(const AuthSession(user: fixture.provider));
      await _failure(
        providers.loadAvatar(fixture.otherId),
        'provider.errors.access',
      );
      await _failure(
        providers.saveAvatar(
          userId: fixture.otherId,
          bytes: null,
          consent: true,
        ),
        'provider.errors.access',
      );
      expect(store.avatars, isEmpty);
    });

    test(
      'avatar rejects empty, over-1MB and non-PNG inputs without mutation',
      () async {
        auth.change(const AuthSession(user: fixture.provider));
        for (final bytes in [
          Uint8List(0),
          Uint8List(ProviderAvatar.maxBytes + 1)..setAll(0, photo),
          Uint8List.fromList([0xff, 0xd8, 0xff, 0xe0]),
        ]) {
          await _failure(
            providers.saveAvatar(
              userId: fixture.providerId,
              bytes: bytes,
              consent: true,
            ),
            'provider.errors.avatar_photo',
          );
        }
        expect(store.avatars, isEmpty);
      },
    );

    test('shared-store avatar persists and offers never use private verification evidence', () async {
      final quote = await makeOffer();
      auth.change(const AuthSession(user: fixture.provider));
      await _success(
        providers.saveProfile(
          ProviderProfile(
            userId: fixture.providerId,
            bio: 'Experienced plumbing service provider.',
            skillIds: const ['demo-plumbing'],
            serviceAreas: const ['Cairo'],
            availability: const [
              ProviderAvailability(
                weekday: 1,
                startMinute: 540,
                endMinute: 1020,
              ),
            ],
          ),
        ),
      );
      final privateDocument = VerificationDocument.fromBytes(
        Uint8List.fromList([...photo, ...ascii.encode(_privateDetail)]),
      );
      final verified = await _success(
        providers.submitVerification(
          userId: fixture.providerId,
          document: privateDocument,
          consent: true,
        ),
      );
      auth.change(const AuthSession(user: fixture.customer));
      expect((await offerProfile(quote.requestId)).avatarBytes, isNull);
      expect((await offerProfile(quote.requestId)).avatarUrl, isNull);

      auth.change(const AuthSession(user: fixture.provider));
      final input = Uint8List.fromList(photo);
      final saved = await _success(
        providers.saveAvatar(
          userId: fixture.providerId,
          bytes: input,
          consent: true,
        ),
      );
      input.fillRange(0, input.length, 0);
      expect(saved!.bytes, orderedEquals(photo));
      expect(() => saved.bytes![0] = 0, throwsUnsupportedError);
      final fresh = ProviderRepository(authRepository: auth, demoStore: store);
      expect(await _success(fresh.loadAvatar(fixture.providerId)), saved);
      expect(
        await _success(
          ProviderRepository(authRepository: auth)
              .loadAvatar(fixture.providerId),
        ),
        isNull,
      );
      expect(
        await _success(
          providers.loadDocument(
            userId: fixture.providerId,
            verificationId: verified.verification!.id,
          ),
        ),
        orderedEquals(privateDocument.bytes),
      );
      auth.change(const AuthSession(user: fixture.customer));
      final projected = await offerProfile(quote.requestId);
      expect(projected.avatarBytes, orderedEquals(photo));
      expect(
        projected.avatarBytes,
        isNot(orderedEquals(privateDocument.bytes)),
      );
      expect(projected.avatarUrl, isNull);
      expect(
        projected.props,
        isNot(contains(verified.verification!.documentPath)),
      );
      expect(projected.props, isNot(contains(_privateDetail)));
    });

    test('an account change during avatar authorization cannot publish the old photo', () async {
      auth.change(const AuthSession(user: fixture.provider));
      final gate = Completer<Either<Failure, AuthSession>>();
      auth.checkOverride = () => gate.future;
      final pending = providers.saveAvatar(
        userId: fixture.providerId,
        bytes: photo,
        consent: true,
      );
      auth.change(const AuthSession());
      auth.change(const AuthSession(user: fixture.provider));
      gate.complete(right(const AuthSession(user: fixture.provider)));
      await _failure(pending, 'provider.errors.access');
      expect(store.avatars, isEmpty);
    });

    test('offer projection is restricted to the owning customer and quoted providers', () async {
      final quote = await makeOffer();
      expect(
        await _success(
          marketplace.loadOfferProviders(
            quote.requestId,
            userId: fixture.customerId,
            providerIds: {fixture.otherId},
          ),
        ),
        isEmpty,
      );
      auth.change(const AuthSession(user: fixture.otherCustomer));
      await _failure(
        marketplace.loadOfferProviders(
          quote.requestId,
          userId: fixture.otherId,
          providerIds: {fixture.providerId},
        ),
        'marketplace.errors.not_found',
      );
      auth.change(const AuthSession(user: fixture.provider));
      await _failure(
        marketplace.loadOfferProviders(
          quote.requestId,
          userId: fixture.providerId,
          providerIds: {fixture.providerId},
        ),
        'marketplace.errors.access',
      );
    });

    for (final status in JobStatus.values.where(
      (status) => status != JobStatus.completed,
    )) {
      test('cannot review a ${status.wireName} job', () async {
        final job = _job(status: status);
        store.jobs[job.id] = job;
        await _failure(
          marketplace.submitJobReview(
            job.id,
            userId: fixture.customerId,
            rating: 5,
          ),
          'marketplace.errors.status',
        );
        expect(store.reviews, isEmpty);
        expect(store.jobs[job.id], job);
      });
    }

    for (final rating in [1, 5]) {
      test('accepts completed-job boundary rating $rating', () async {
        final job = _job();
        store.jobs[job.id] = job;
        expect(
          await _success(
            marketplace.submitJobReview(
              job.id,
              userId: fixture.customerId,
              rating: rating,
            ),
          ),
          rating,
        );
        expect(
          await _success(
            marketplace.loadJobReview(job.id, userId: fixture.customerId),
          ),
          rating,
        );
      });
    }

    test(
      'ratings outside 1 through 5 never mutate completed jobs or reviews',
      () async {
        final job = _job();
        store.jobs[job.id] = job;
        for (final rating in [-1, 0, 6, 2147483647]) {
          await _failure(
            marketplace.submitJobReview(
              job.id,
              userId: fixture.customerId,
              rating: rating,
            ),
            'marketplace.errors.rating',
          );
        }
        expect(store.reviews, isEmpty);
        expect(store.jobs[job.id], job);
      },
    );

    test(
      'only the owning customer can review and unrelated actors cannot read it',
      () async {
        final job = _job();
        store.jobs[job.id] = job;
        for (final session in const [
          AuthSession(),
          AuthSession(user: fixture.provider),
          AuthSession(user: fixture.customer, needsPasswordUpdate: true),
        ]) {
          auth.change(session);
          await _failure(
            marketplace.submitJobReview(
              job.id,
              userId: fixture.customerId,
              rating: 4,
            ),
            'marketplace.errors.access',
          );
        }
        auth.change(const AuthSession(user: fixture.provider));
        await _failure(
          marketplace.submitJobReview(
            job.id,
            userId: fixture.providerId,
            rating: 4,
          ),
          'marketplace.errors.access',
        );
        auth.change(const AuthSession(user: fixture.otherCustomer));
        await _failure(
          marketplace.submitJobReview(
            job.id,
            userId: fixture.otherId,
            rating: 4,
          ),
          'marketplace.errors.not_found',
        );
        await _failure(
          marketplace.loadJobReview(job.id, userId: fixture.otherId),
          'marketplace.errors.not_found',
        );
        expect(store.reviews, isEmpty);
      },
    );

    test(
      'a review is immutable and an exact same-rating retry is idempotent',
      () async {
        final job = _job();
        store.jobs[job.id] = job;
        expect(
          await _success(
            marketplace.loadJobReview(job.id, userId: fixture.customerId),
          ),
          isNull,
        );
        for (var attempt = 0; attempt < 2; attempt++) {
          expect(
            await _success(
              marketplace.submitJobReview(
                job.id,
                userId: fixture.customerId,
                rating: 3,
              ),
            ),
            3,
          );
        }
        await _failure(
          marketplace.submitJobReview(
            job.id,
            userId: fixture.customerId,
            rating: 4,
          ),
          'marketplace.errors.conflict',
        );
        expect(store.reviews, {job.id: 3});
        expect(store.jobs[job.id], job);
        auth.change(const AuthSession(user: fixture.provider));
        expect(
          await _success(
            marketplace.loadJobReview(job.id, userId: fixture.providerId),
          ),
          3,
        );
      },
    );

    test('offers aggregate only real completed-job reviews, not bookings or retries', () async {
      final first = await completeJob(fixture.requestId);
      expect(first.status, JobStatus.completed);
      expect(
        first.history.map((entry) => entry.status),
        orderedEquals(_lifecycle),
      );
      expect((await offerProfile(first.requestId)).reviewCount, 0);
      expect(
        await _success(
          marketplace.loadJobReview(first.id, userId: fixture.customerId),
        ),
        isNull,
      );
      await _success(
        marketplace.submitJobReview(
          first.id,
          userId: fixture.customerId,
          rating: 5,
        ),
      );
      final second = await completeJob(fixture.id(2));
      expect((await offerProfile(second.requestId)).averageRating, 5);
      expect((await offerProfile(second.requestId)).reviewCount, 1);
      await _success(
        marketplace.submitJobReview(
          second.id,
          userId: fixture.customerId,
          rating: 2,
        ),
      );
      await _success(
        marketplace.submitJobReview(
          first.id,
          userId: fixture.customerId,
          rating: 5,
        ),
      );
      store.providers[fixture.otherId] = DemoMarketplaceProvider(
        skillIds: const ['demo-plumbing'],
        serviceAreas: const ['Cairo'],
      );
      final other = await completeJob(fixture.id(4), provider: _otherProvider);
      await _success(
        marketplace.submitJobReview(
          other.id,
          userId: fixture.customerId,
          rating: 1,
        ),
      );
      final otherProfile = await offerProfile(
        other.requestId,
        providerId: fixture.otherId,
      );
      expect(otherProfile.averageRating, 1);
      expect(otherProfile.reviewCount, 1);
      final pending = await makeOffer(requestId: fixture.id(3));
      final profile = await offerProfile(pending.requestId);
      expect(profile.averageRating, 3.5);
      expect(profile.reviewCount, 2);
      expect(profile.hasRating, isTrue);
      expect(store.reviews, {first.id: 5, second.id: 2, other.id: 1});
      final fresh = MarketplaceRepository(
        authRepository: auth,
        demoStore: store,
      );
      final persisted = (await _success(
        fresh.loadOfferProviders(
          pending.requestId,
          userId: fixture.customerId,
          providerIds: {fixture.providerId},
        ),
      )).single;
      expect(persisted.averageRating, 3.5);
      expect(persisted.reviewCount, 2);
    });
  });

  group('Offer reputation live loopback SDK', () {
    late _Backend backend;
    late _SessionAuth auth;
    late ProviderRepository providers;
    late MarketplaceRepository marketplace;

    setUp(() async {
      backend = await _Backend.start();
      auth = _SessionAuth(demo: false);
      providers = ProviderRepository(
        authRepository: auth,
        client: backend.client,
      );
      marketplace = MarketplaceRepository(
        authRepository: auth,
        client: backend.client,
      );
    });
    tearDown(() async {
      await backend.close();
      expect(auth.hasListeners, isFalse);
      await auth.dispose();
      expect(backend.unexpected, isEmpty);
      expect(
        backend.calls.where(
          (call) => call.uri.path.contains('provider-verification'),
        ),
        isEmpty,
      );
    });

    Future<void> actAs(AppUser user) async {
      auth.change(AuthSession(user: user));
      await backend.setSession(user.id);
    }

    Future<OfferProvider> offerProfile() async => (await _success(
      marketplace.loadOfferProviders(
        fixture.requestId,
        userId: fixture.customerId,
        providerIds: {fixture.providerId},
      ),
    )).single;

    for (final extension in ['jpg', 'png']) {
      test(
        'own avatar get accepts only its scoped public $extension path',
        () async {
          await actAs(fixture.provider);
          backend.avatarPath = '${fixture.providerId}/$_token.$extension';
          final avatar = await _success(
            providers.loadAvatar(fixture.providerId),
          );
          expect(avatar!.bytes, isNull);
          final url = Uri.parse(avatar.url!);
          expect(url.origin, backend.origin);
          expect(
            url.path,
            '/storage/v1/object/public/provider-avatars/${backend.avatarPath}',
          );
          expect(url.query, isEmpty);
          final call = backend.calls.single;
          expect(call.method, 'POST');
          expect(call.isRpc('get_provider_avatar'), isTrue);
          expect(jsonDecode(utf8.decode(call.bytes)), isNull);
          expect(call.authorization, 'Bearer test-token-${fixture.providerId}');
        },
      );
    }

    test(
      'own-avatar save uploads PNG once and sends only path and consent',
      () async {
        await actAs(fixture.provider);
        backend.avatarPath = _avatarPath;
        final avatar = await _success(
          providers.saveAvatar(
            userId: fixture.providerId,
            bytes: photo,
            consent: true,
          ),
        );
        final upload = backend.uploads.single;
        final path = upload.objectPath;
        expect(
          path,
          matches(RegExp('^${fixture.providerId}/[0-9a-f]{32}\\.png\$')),
        );
        expect(path, isNot(_avatarPath));
        expect(upload.upsert, 'false');
        expect(upload.authorization, 'Bearer test-token-${fixture.providerId}');
        expect(latin1.decode(upload.bytes), contains('image/png'));
        expect(latin1.decode(upload.bytes), contains(latin1.decode(photo)));
        expect(latin1.decode(upload.bytes), isNot(contains('name="metadata"')));
        expect(backend.rpc('set_provider_avatar').single.json, {
          'p_storage_path': path,
          'p_consent': true,
        });
        expect(backend.deletions.single.json, {
          'prefixes': [_avatarPath],
        });
        expect(
          Uri.parse(avatar!.url!).path,
          '/storage/v1/object/public/provider-avatars/$path',
        );
        expect(providers.hasPendingAvatar(fixture.providerId), isFalse);
        expect(
          await _success(providers.loadAvatar(fixture.providerId)),
          avatar,
        );
        await actAs(fixture.customer);
        backend.offers = [_offer(path: path, average: 4.5, count: 2)];
        expect((await offerProfile()).avatarUrl, avatar.url);
        expect(backend.rpc('get_offer_provider_details').single.json, {
          'p_request_id': fixture.requestId,
          'p_provider_ids': [fixture.providerId],
        });
      },
    );

    test(
      'a lost committed avatar response reconciles its original public path',
      () async {
        await actAs(fixture.provider);
        backend.avatarPath = _avatarPath;
        backend.intercept = (call) {
          if (!call.isRpc('set_provider_avatar')) return null;
          backend.respond(call);
          return const _Reply.disconnected();
        };
        final avatar = await _success(
          providers.saveAvatar(
            userId: fixture.providerId,
            bytes: photo,
            consent: true,
          ),
        );
        final path = backend.uploads.single.objectPath;
        expect(
          Uri.parse(avatar!.url!).path,
          '/storage/v1/object/public/provider-avatars/$path',
        );
        expect(backend.avatarPath, path);
        expect(backend.avatarWrites, 1);
        expect(backend.rpc('set_provider_avatar'), hasLength(1));
        expect(backend.rpc('get_provider_avatar'), hasLength(2));
        expect(backend.deletions.single.json, {
          'prefixes': [_avatarPath],
        });
        expect(providers.hasPendingAvatar(fixture.providerId), isFalse);
      },
    );

    test(
      'uploaded avatar retry keeps original bytes/path and never uploads again',
      () async {
        await actAs(fixture.provider);
        backend.avatarPath = _avatarPath;
        backend.intercept = (call) => call.isRpc('set_provider_avatar')
            ? const _Reply.disconnected()
            : null;
        final input = Uint8List.fromList(photo);
        await _failure(
          providers.saveAvatar(
            userId: fixture.providerId,
            bytes: input,
            consent: true,
          ),
          'provider.errors.avatar_uncertain',
        );
        final path = backend.uploads.single.objectPath;
        expect(providers.hasPendingAvatar(fixture.providerId), isTrue);
        expect(backend.deletions, isEmpty);
        expect(backend.avatarPath, _avatarPath);
        input.fillRange(0, input.length, 0);
        final calls = backend.calls.length;
        await _failure(
          providers.saveAvatar(
            userId: fixture.providerId,
            bytes: Uint8List.fromList([...photo, 0]),
            consent: true,
          ),
          'provider.errors.avatar_uncertain',
        );
        expect(backend.calls, hasLength(calls));
        backend.intercept = null;
        final avatar = await _success(
          providers.retryAvatar(fixture.providerId),
        );
        expect(backend.uploads, hasLength(1));
        expect(backend.rpc('set_provider_avatar'), hasLength(2));
        expect(backend.rpc('set_provider_avatar').last.json, {
          'p_storage_path': path,
          'p_consent': true,
        });
        expect(
          Uri.parse(avatar!.url!).path,
          '/storage/v1/object/public/provider-avatars/$path',
        );
        expect(backend.deletions.single.json, {
          'prefixes': [_avatarPath],
        });
        expect(providers.hasPendingAvatar(fixture.providerId), isFalse);
      },
    );

    for (final matchesOriginal in [true, false]) {
      test(
        'lost upload retry ${matchesOriginal ? 'recovers matching' : 'rejects mismatched'} stored bytes without overwrite',
        () async {
          await actAs(fixture.provider);
          backend.avatarPath = _avatarPath;
          backend.intercept = (call) =>
              call.isUpload ? const _Reply.disconnected() : null;
          await _failure(
            providers.saveAvatar(
              userId: fixture.providerId,
              bytes: photo,
              consent: true,
            ),
            'provider.errors.avatar_uncertain',
          );
          final path = backend.uploads.single.objectPath;
          expect(backend.rpc('set_provider_avatar'), isEmpty);
          backend.intercept = (call) {
            if (call.method == 'GET') {
              expect(
                call.uri.path,
                '/storage/v1/object/provider-avatars/$path',
              );
              expect(
                call.authorization,
                'Bearer test-token-${fixture.providerId}',
              );
              return _Reply.binary(
                matchesOriginal ? photo : Uint8List.fromList([...photo, 0]),
              );
            }
            return null;
          };
          if (matchesOriginal) {
            final avatar = await _success(
              providers.retryAvatar(fixture.providerId),
            );
            expect(
              Uri.parse(avatar!.url!).path,
              '/storage/v1/object/public/provider-avatars/$path',
            );
            expect(backend.rpc('set_provider_avatar').single.json, {
              'p_storage_path': path,
              'p_consent': true,
            });
            expect(backend.avatarWrites, 1);
            expect(providers.hasPendingAvatar(fixture.providerId), isFalse);
          } else {
            await _failure(
              providers.retryAvatar(fixture.providerId),
              'provider.errors.avatar_uncertain',
            );
            expect(backend.rpc('set_provider_avatar'), isEmpty);
            expect(backend.avatarWrites, 0);
            expect(backend.avatarPath, _avatarPath);
            expect(backend.deletions, isEmpty);
            expect(providers.hasPendingAvatar(fixture.providerId), isTrue);
          }
          expect(backend.uploads, hasLength(1));
          expect(
            backend.calls.where((call) => call.method == 'GET'),
            hasLength(1),
          );
        },
      );
    }

    test(
      'live consent, local identity and recovery guards cause no HTTP mutation',
      () async {
        await actAs(fixture.provider);
        await _failure(
          providers.saveAvatar(
            userId: fixture.providerId,
            bytes: photo,
            consent: false,
          ),
          'provider.errors.avatar_consent',
        );
        await _failure(
          providers.loadAvatar(fixture.otherId),
          'provider.errors.access',
        );
        auth.change(
          const AuthSession(user: fixture.provider, needsPasswordUpdate: true),
        );
        await _failure(
          providers.saveAvatar(
            userId: fixture.providerId,
            bytes: photo,
            consent: true,
          ),
          'provider.errors.access',
        );
        await actAs(fixture.customer);
        await _failure(
          providers.saveAvatar(
            userId: fixture.customerId,
            bytes: photo,
            consent: true,
          ),
          'provider.errors.access',
        );
        expect(backend.calls, isEmpty);
        expect(backend.avatarWrites, 0);
      },
    );

    test(
      'live avatar removal passes null and never uploads a private document',
      () async {
        await actAs(fixture.provider);
        backend.avatarPath = _avatarPath;
        expect(
          await _success(
            providers.saveAvatar(
              userId: fixture.providerId,
              bytes: null,
              consent: false,
            ),
          ),
          isNull,
        );
        expect(backend.rpc('set_provider_avatar').single.json, {
          'p_storage_path': null,
          'p_consent': false,
        });
        expect(backend.uploads, isEmpty);
        expect(backend.deletions.single.json, {
          'prefixes': [_avatarPath],
        });
        expect(
          await _success(providers.loadAvatar(fixture.providerId)),
          isNull,
        );
      },
    );

    for (final (label, snapshot) in <(String, Object?)>[
      (
        'foreign owner',
        {'provider_id': fixture.otherId, 'storage_path': _avatarPath},
      ),
      ('missing path', {'provider_id': fixture.providerId}),
      (
        'non-string path',
        {'provider_id': fixture.providerId, 'storage_path': 7},
      ),
      (
        'foreign path',
        {
          'provider_id': fixture.providerId,
          'storage_path': '${fixture.otherId}/$_token.png',
        },
      ),
      (
        'traversal',
        {
          'provider_id': fixture.providerId,
          'storage_path': '${fixture.providerId}/../$_token.png',
        },
      ),
      (
        'external URL',
        {
          'provider_id': fixture.providerId,
          'storage_path': 'https://example.test/$_token.png',
        },
      ),
      (
        'wrong token',
        {
          'provider_id': fixture.providerId,
          'storage_path': '${fixture.providerId}/abc.png',
        },
      ),
      (
        'private bucket',
        {
          'provider_id': fixture.providerId,
          'storage_path': 'provider-verification/$_avatarPath',
        },
      ),
    ]) {
      test('own-avatar get rejects $label without Storage traffic', () async {
        await actAs(fixture.provider);
        backend.intercept = (_) => _Reply.json(snapshot);
        await _failure(
          providers.loadAvatar(fixture.providerId),
          'provider.errors.avatar_unavailable',
        );
        expect(backend.uploads, isEmpty);
        expect(backend.deletions, isEmpty);
      });
    }

    test('an avatar SQL denial does not change the current photo or leave pending state', () async {
      await actAs(fixture.provider);
      backend.avatarPath = _avatarPath;
      backend.intercept = (call) => call.isRpc('set_provider_avatar')
          ? _Reply.sqlError('provider.errors.avatar_consent')
          : null;
      await _failure(
        providers.saveAvatar(
          userId: fixture.providerId,
          bytes: photo,
          consent: true,
        ),
        'provider.errors.avatar_consent',
      );
      expect(backend.avatarPath, _avatarPath);
      expect(backend.avatarWrites, 0);
      expect(providers.hasPendingAvatar(fixture.providerId), isFalse);
      expect(backend.deletions.single.json, {
        'prefixes': [backend.uploads.single.objectPath],
      });
    });

    test('old offer RPC fields are unavailable while explicit zero reviews remain zero', () async {
      backend.offers = [_offer(legacy: true)];
      final legacy = await offerProfile();
      expect(legacy.avatarUrl, isNull);
      expect(legacy.averageRating, isNull);
      expect(legacy.reviewCount, isNull);
      expect(legacy.hasRating, isFalse);
      backend.offers = [_offer()];
      final empty = await offerProfile();
      expect(empty.averageRating, isNull);
      expect(empty.reviewCount, 0);
      expect(empty.hasRating, isFalse);
    });

    test(
      'offer projection ignores private document and untrusted URL fields',
      () async {
        backend.offers = [
          {
            ..._offer(legacy: true),
            'avatar_url': 'https://example.test/private.jpg',
            'verification_document_path': _avatarPath,
            'document_url': 'https://example.test/verification.jpg',
          },
        ];
        final profile = await offerProfile();
        expect(profile.avatarUrl, isNull);
        expect(profile.avatarBytes, isNull);
        expect(profile.props, isNot(contains(_avatarPath)));
        expect(
          backend.calls.single.isRpc('get_offer_provider_details'),
          isTrue,
        );
      },
    );

    for (final path in [
      '${fixture.otherId}/$_token.png',
      '${fixture.providerId}/../$_token.png',
      'https://example.test/$_token.png',
      'provider-verification/$_avatarPath',
      '${fixture.providerId}/ABCDEF0123456789ABCDEF0123456789.png',
      '${fixture.providerId}/$_token.png?token=private',
    ]) {
      test('offer projection rejects unsafe avatar path $path', () async {
        backend.offers = [_offer(path: path)];
        await _failure(
          marketplace.loadOfferProviders(
            fixture.requestId,
            userId: fixture.customerId,
            providerIds: {fixture.providerId},
          ),
          'marketplace.errors.invalid',
        );
        expect(
          backend.calls.single.isRpc('get_offer_provider_details'),
          isTrue,
        );
      });
    }

    for (final (average, count) in <(num?, int?)>[
      (0, 1),
      (5.1, 1),
      (4, -1),
      (4, 0),
      (null, 1),
      (4, null),
      (null, -1),
    ]) {
      test(
        'offer projection rejects inconsistent reputation ($average, $count)',
        () async {
          backend.offers = [_offer(average: average, count: count)];
          await _failure(
            marketplace.loadOfferProviders(
              fixture.requestId,
              userId: fixture.customerId,
              providerIds: {fixture.providerId},
            ),
            'marketplace.errors.invalid',
          );
        },
      );
    }

    for (final average in [1, 4.25, 5]) {
      test(
        'offer projection preserves genuine valid average $average and count',
        () async {
          backend.offers = [_offer(average: average, count: 4)];
          final profile = await offerProfile();
          expect(profile.averageRating, average.toDouble());
          expect(profile.reviewCount, 4);
          expect(profile.hasRating, isTrue);
        },
      );
    }

    test(
      'offer projection rejects foreign or duplicate provider rows',
      () async {
        for (final rows in [
          [
            {..._offer(), 'provider_id': fixture.otherId},
          ],
          [_offer(), _offer()],
        ]) {
          backend.offers = rows;
          await _failure(
            marketplace.loadOfferProviders(
              fixture.requestId,
              userId: fixture.customerId,
              providerIds: {fixture.providerId},
            ),
            'marketplace.errors.invalid',
          );
        }
      },
    );

    test(
      'live review writes use exact scoped parameters and same-rating retries',
      () async {
        expect(
          await _success(
            marketplace.loadJobReview(
              fixture.jobId,
              userId: fixture.customerId,
            ),
          ),
          isNull,
        );
        for (var attempt = 0; attempt < 2; attempt++) {
          expect(
            await _success(
              marketplace.submitJobReview(
                fixture.jobId,
                userId: fixture.customerId,
                rating: 4,
              ),
            ),
            4,
          );
        }
        expect(backend.rpc('submit_service_job_review'), hasLength(2));
        for (final call in backend.rpc('submit_service_job_review')) {
          expect(call.method, 'POST');
          expect(call.authorization, 'Bearer test-token-${fixture.customerId}');
          expect(call.json, {'p_job_id': fixture.jobId, 'p_rating': 4});
        }
        expect(backend.reviewWrites, 1);
        expect(backend.ratings, {fixture.jobId: 4});
        expect(
          marketplace.hasPendingOperation(
            fixture.jobId,
            userId: fixture.customerId,
          ),
          isFalse,
        );
        await _failure(
          marketplace.submitJobReview(
            fixture.jobId,
            userId: fixture.customerId,
            rating: 5,
          ),
          'marketplace.errors.conflict',
        );
        expect(backend.reviewWrites, 1);
        expect(
          await _success(
            marketplace.loadJobReview(
              fixture.jobId,
              userId: fixture.customerId,
            ),
          ),
          4,
        );
      },
    );

    for (final malformed in [false, true]) {
      test(
        'live review reconciles a ${malformed ? 'malformed' : 'lost'} committed response without rewriting',
        () async {
          backend.intercept = (call) {
            if (!call.isRpc('submit_service_job_review')) return null;
            backend.respond(call);
            return malformed
                ? const _Reply.json({'not': 'a rating'})
                : const _Reply.disconnected();
          };
          expect(
            await _success(
              marketplace.submitJobReview(
                fixture.jobId,
                userId: fixture.customerId,
                rating: 5,
              ),
            ),
            5,
          );
          expect(backend.reviewWrites, 1);
          expect(backend.ratings, {fixture.jobId: 5});
          expect(backend.rpc('submit_service_job_review'), hasLength(1));
          expect(backend.rpc('get_service_job_review'), hasLength(1));
          expect(auth.checkCalls, 1);
          expect(
            marketplace.hasPendingOperation(
              fixture.jobId,
              userId: fixture.customerId,
            ),
            isFalse,
          );
        },
      );
    }

    test('ambiguous live review retains original rating until an exact retry resolves', () async {
      backend.intercept = (call) => call.isRpc('submit_service_job_review')
          ? const _Reply.disconnected()
          : null;
      await _failure(
        marketplace.submitJobReview(
          fixture.jobId,
          userId: fixture.customerId,
          rating: 2,
        ),
        'marketplace.errors.uncertain',
      );
      expect(
        marketplace.hasPendingOperation(
          fixture.jobId,
          userId: fixture.customerId,
        ),
        isTrue,
      );
      final calls = backend.calls.length;
      await _failure(
        marketplace.submitJobReview(
          fixture.jobId,
          userId: fixture.customerId,
          rating: 5,
        ),
        'marketplace.errors.uncertain',
      );
      expect(backend.calls, hasLength(calls));
      expect(backend.ratings, isEmpty);
      backend.intercept = null;
      await _success(
        marketplace.retryPending(fixture.jobId, userId: fixture.customerId),
      );
      expect(backend.rpc('submit_service_job_review').last.json, {
        'p_job_id': fixture.jobId,
        'p_rating': 2,
      });
      expect(backend.ratings, {fixture.jobId: 2});
      expect(backend.reviewWrites, 1);
      expect(
        marketplace.hasPendingOperation(
          fixture.jobId,
          userId: fixture.customerId,
        ),
        isFalse,
      );
    });

    test(
      'a conflicting canonical review resolves a lost write without mutation',
      () async {
        backend.ratings[fixture.jobId] = 3;
        backend.intercept = (call) => call.isRpc('submit_service_job_review')
            ? const _Reply.disconnected()
            : null;
        await _failure(
          marketplace.submitJobReview(
            fixture.jobId,
            userId: fixture.customerId,
            rating: 4,
          ),
          'marketplace.errors.conflict',
        );
        expect(backend.ratings, {fixture.jobId: 3});
        expect(backend.reviewWrites, 0);
        expect(
          marketplace.hasPendingOperation(
            fixture.jobId,
            userId: fixture.customerId,
          ),
          isFalse,
        );
      },
    );

    for (final key in ['access', 'status', 'rating', 'conflict', 'not_found']) {
      test(
        'live review SQL $key denial is definite and does not mutate',
        () async {
          backend.intercept = (call) => call.isRpc('submit_service_job_review')
              ? _Reply.sqlError('marketplace.errors.$key')
              : null;
          await _failure(
            marketplace.submitJobReview(
              fixture.jobId,
              userId: fixture.customerId,
              rating: 4,
            ),
            'marketplace.errors.$key',
          );
          expect(backend.ratings, isEmpty);
          expect(backend.reviewWrites, 0);
          expect(backend.rpc('get_service_job_review'), isEmpty);
          expect(
            marketplace.hasPendingOperation(
              fixture.jobId,
              userId: fixture.customerId,
            ),
            isFalse,
          );
        },
      );
    }

    test(
      'live invalid ratings and provider actors are denied before HTTP',
      () async {
        for (final rating in [0, 6]) {
          await _failure(
            marketplace.submitJobReview(
              fixture.jobId,
              userId: fixture.customerId,
              rating: rating,
            ),
            'marketplace.errors.rating',
          );
        }
        await actAs(fixture.provider);
        await _failure(
          marketplace.submitJobReview(
            fixture.jobId,
            userId: fixture.providerId,
            rating: 4,
          ),
          'marketplace.errors.access',
        );
        expect(backend.calls, isEmpty);
        expect(backend.reviewWrites, 0);
      },
    );

    test(
      'live foreign customer and incomplete job denials leave no review',
      () async {
        await actAs(fixture.otherCustomer);
        await _failure(
          marketplace.submitJobReview(
            fixture.jobId,
            userId: fixture.otherId,
            rating: 4,
          ),
          'marketplace.errors.access',
        );
        await actAs(fixture.customer);
        backend.job = _job(status: JobStatus.awaitingConfirmation);
        await _failure(
          marketplace.submitJobReview(
            fixture.jobId,
            userId: fixture.customerId,
            rating: 4,
          ),
          'marketplace.errors.status',
        );
        expect(backend.ratings, isEmpty);
        expect(backend.reviewWrites, 0);
      },
    );

    test('live review reads reject missing, out-of-range and wrongly typed ratings', () async {
      for (final response in <Map<String, Object?>>[
        {},
        {'rating': 0},
        {'rating': 6},
        {'rating': 4.5},
        {'rating': '4'},
      ]) {
        backend.intercept = (_) => _Reply.json(response);
        await _failure(
          marketplace.loadJobReview(fixture.jobId, userId: fixture.customerId),
          'marketplace.errors.invalid',
        );
      }
      expect(backend.reviewWrites, 0);
    });
  });
}

Map<String, dynamic> _offer({
  String? path,
  num? average,
  int? count = 0,
  bool legacy = false,
}) => {
  'provider_id': fixture.providerId,
  'bio': 'Experienced plumbing service provider.',
  'service_areas': ['Cairo'],
  'verified': true,
  if (!legacy) 'avatar_path': path,
  if (!legacy) 'average_rating': average,
  if (!legacy) 'review_count': count,
};

ServiceJob _job({JobStatus status = JobStatus.completed}) =>
    ServiceJob.fromJson(
      fixture.job(
        statuses: status == JobStatus.cancelled
            ? [JobStatus.selected, JobStatus.cancelled]
            : _lifecycle.take(_lifecycle.indexOf(status) + 1).toList(),
      ),
    );

Future<T> _success<T>(FutureEither<T> task) async =>
    (await task).fold((failure) => fail(failure.message), (value) => value);

Future<void> _failure<T>(FutureEither<T> task, String key) async {
  final failure = (await task).fold(
    (failure) => failure,
    (_) => fail('Expected $key'),
  );
  expect(failure.message, key);
  expect(failure.error, isNull);
  expect(failure.toString(), isNot(contains(_privateDetail)));
}

class _SessionAuth extends DemoAuthRepository {
  _SessionAuth({required this.demo});
  final bool demo;
  AuthSession session = const AuthSession(user: fixture.customer);
  final _events = StreamController<AuthSession>.broadcast(sync: true);
  FutureEither<AuthSession> Function()? checkOverride;
  int checkCalls = 0;
  bool get hasListeners => _events.hasListener;
  @override
  bool get isDemo => demo;
  @override
  Stream<AuthSession> get onAuthStateChanged => _events.stream;
  void change(AuthSession next) {
    session = next;
    _events.add(next);
  }

  @override
  FutureEither<AuthSession> checkAuthState() async {
    checkCalls++;
    return checkOverride == null ? right(session) : await checkOverride!();
  }

  @override
  Future<void> dispose() async {
    await _events.close();
    await super.dispose();
  }
}

// Real Supabase RPC and multipart Storage serialization, confined to loopback.
class _Backend {
  _Backend(this.server) {
    client = SupabaseClient(
      origin,
      'test-anon-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    server.listen((request) => unawaited(_handle(request)));
  }
  final HttpServer server;
  late final SupabaseClient client;
  final calls = <_Call>[];
  final unexpected = <String>[];
  final ratings = <String, int>{};
  String? avatarPath;
  int avatarWrites = 0;
  int reviewWrites = 0;
  ServiceJob job = _job();
  List<Map<String, dynamic>> offers = [_offer()];
  FutureOr<_Reply?> Function(_Call)? intercept;
  String get origin => 'http://127.0.0.1:${server.port}';
  Iterable<_Call> rpc(String name) => calls.where((call) => call.isRpc(name));
  Iterable<_Call> get uploads => calls.where((call) => call.isUpload);
  Iterable<_Call> get deletions =>
      calls.where((call) => call.method == 'DELETE');

  static Future<_Backend> start() async {
    final backend = _Backend(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    await backend.setSession(fixture.customerId);
    return backend;
  }

  Future<void> setSession(String userId) => client.auth.setInitialSession(
    jsonEncode({
      'access_token': 'test-token-$userId',
      'refresh_token': 'test-refresh-token',
      'token_type': 'bearer',
      'user': {
        'id': userId,
        'app_metadata': <String, Object?>{},
        'user_metadata': <String, Object?>{},
        'aud': 'authenticated',
        'created_at': '2026-11-09T00:00:00Z',
      },
    }),
  );

  Future<void> _handle(HttpRequest incoming) async {
    final builder = BytesBuilder(copy: false);
    await for (final bytes in incoming) {
      builder.add(bytes);
    }
    final call = _Call(
      incoming.method,
      incoming.uri,
      builder.takeBytes(),
      incoming.headers.value(HttpHeaders.authorizationHeader),
      incoming.headers.value('x-upsert'),
    );
    calls.add(call);
    final reply = await intercept?.call(call) ?? respond(call);
    if (reply.disconnect) {
      final socket = await incoming.response.detachSocket(writeHeaders: false);
      socket.destroy();
      return;
    }
    incoming.response.statusCode = reply.status;
    incoming.response.headers.contentType = reply.binary
        ? ContentType('image', 'png')
        : ContentType.json;
    incoming.response.add(
      reply.binary
          ? reply.body as Uint8List
          : utf8.encode(jsonEncode(reply.body)),
    );
    await incoming.response.close();
  }

  _Reply respond(_Call call) {
    if (call.isRpc('get_provider_avatar')) {
      return _Reply.json({
        'provider_id': fixture.providerId,
        'storage_path': avatarPath,
      });
    }
    if (call.isRpc('set_provider_avatar')) {
      avatarPath = call.json['p_storage_path'] as String?;
      avatarWrites++;
      return _Reply.json({
        'provider_id': fixture.providerId,
        'storage_path': avatarPath,
      });
    }
    if (call.isUpload) {
      return _Reply.json({'Key': 'provider-avatars/${call.objectPath}'});
    }
    if (call.method == 'DELETE' &&
        call.uri.path == '/storage/v1/object/provider-avatars') {
      return _Reply.json([
        for (final path in call.json['prefixes'] as List) {'name': path},
      ]);
    }
    if (call.isRpc('get_offer_provider_details')) {
      return _Reply.json({'items': offers});
    }
    if (call.isRpc('get_service_job_review')) {
      if (job.roleFor(client.auth.currentUser!.id) == null) {
        return _Reply.sqlError('marketplace.errors.access');
      }
      return _Reply.json({'rating': ratings[call.json['p_job_id']]});
    }
    if (call.isRpc('submit_service_job_review')) {
      if (job.customerId != client.auth.currentUser!.id) {
        return _Reply.sqlError('marketplace.errors.access');
      }
      if (job.status != JobStatus.completed) {
        return _Reply.sqlError('marketplace.errors.status');
      }
      final id = call.json['p_job_id'] as String;
      final rating = call.json['p_rating'] as int;
      final existing = ratings[id];
      if (existing != null && existing != rating) {
        return _Reply.sqlError('marketplace.errors.conflict');
      }
      if (existing == null) {
        ratings[id] = rating;
        reviewWrites++;
      }
      return _Reply.json({'rating': rating});
    }
    unexpected.add('${call.method} ${call.uri.path}');
    return _Reply.sqlError('Unexpected loopback endpoint');
  }

  Future<void> close() async {
    await client.dispose();
    await server.close(force: true);
  }
}

class _Call {
  const _Call(
    this.method,
    this.uri,
    this.bytes,
    this.authorization,
    this.upsert,
  );
  final String method;
  final Uri uri;
  final Uint8List bytes;
  final String? authorization;
  final String? upsert;
  Map<String, dynamic> get json =>
      jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
  bool isRpc(String name) => uri.path == '/rest/v1/rpc/$name';
  bool get isUpload =>
      method == 'POST' &&
      uri.path.startsWith('/storage/v1/object/provider-avatars/');
  String get objectPath =>
      uri.path.substring('/storage/v1/object/provider-avatars/'.length);
}

class _Reply {
  const _Reply.json(this.body, {this.status = 200})
    : disconnect = false,
      binary = false;
  const _Reply.binary(Uint8List this.body)
    : status = 200,
      disconnect = false,
      binary = true;
  const _Reply.disconnected()
    : body = null,
      status = 200,
      disconnect = true,
      binary = false;
  factory _Reply.sqlError(String message) => _Reply.json({
    'code': 'P0001',
    'message': message,
    'details': _privateDetail,
    'hint': _privateDetail,
  }, status: 400);
  final Object? body;
  final int status;
  final bool disconnect;
  final bool binary;
}
