import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:salahly/src/data/models/auth_session.dart';
import 'package:salahly/src/data/models/grounded_estimate.dart';
import 'package:salahly/src/data/models/maintenance.dart';
import 'package:salahly/src/data/models/user_model.dart';
import 'package:salahly/src/data/repositories/catalog_repository.dart';
import 'package:salahly/src/data/repositories/demo_maintenance_store.dart';
import 'package:salahly/src/data/repositories/demo_marketplace_store.dart';
import 'package:salahly/src/data/repositories/maintenance_repository.dart';
import 'package:salahly/src/data/repositories/service_request_repository.dart';
import 'package:salahly/src/services/request_photo_picker.dart';
import 'package:salahly/src/ui/requests/service_request_form_cubit.dart';
import 'package:salahly/src/ui/auth/bloc/session_bloc.dart';
import 'package:salahly/src/utils/failure.dart';
import 'package:salahly/src/utils/typedefs.dart';

import 'maintenance_fixtures.dart' as f;

EstimateInput input({
  String city = 'Cairo',
  bool live = false,
  ApplianceType type = ApplianceType.washingMachine,
  RepairScope? scope,
}) => EstimateInput(
  categoryId: live ? f.washerCategoryId : DemoMaintenanceStore.categoryId(type),
  type: type,
  city: city,
  scope: scope ?? type.scopes.first,
);
Map<String, dynamic> response({List<Map<String, dynamic>>? versions}) => {
  'category_id': f.washerCategoryId,
  'appliance_type': 'washing_machine',
  'city': 'Cairo',
  'scope_code': 'washing_machine_drain_service',
  'currency': 'EGP',
  'calculated_at': f.instant.toIso8601String(),
  'min_amount_minor': versions?.isEmpty == true ? null : 25000,
  'max_amount_minor': versions?.isEmpty == true ? null : 45000,
  'sources': [
    for (final version in versions ?? [f.versionJson()])
      {'provider_name': 'Published provider', 'version': version},
  ],
};

class _Delayed extends MaintenanceRepository {
  _Delayed(super.client, {required super.auth});
  Completer<Either<Failure, GroundedEstimate>>? pending;
  final started = Completer<EstimateInput>();
  int calls = 0;
  @override
  FutureEither<GroundedEstimate> previewEstimate(
    EstimateInput input, {
    required String userId,
  }) {
    calls++;
    if (!started.isCompleted) started.complete(input);
    return (pending = Completer<Either<Failure, GroundedEstimate>>()).future;
  }
}

void main() {
  group('immutable estimate contract', () {
    test('normalizes city and permits only controlled matching scopes', () {
      expect(input(city: ' Cairo ').city, 'Cairo');
      expect(input(city: 'x').valid, isFalse);
      expect(input(city: 'x' * 101).valid, isFalse);
      expect(input(scope: RepairScope.airConditionerCleaning).valid, isFalse);
      expect(
        input().toParams().keys,
        unorderedEquals([
          'p_category_id',
          'p_appliance_type',
          'p_city',
          'p_scope_code',
        ]),
      );
    });
    test('exact integer range is separate from fee and terms', () {
      final estimate = GroundedEstimate.fromJson(response(), input(live: true));
      expect(estimate.minAmountMinor, 25000);
      expect(estimate.maxAmountMinor, 45000);
      expect(estimate.sources.single.version.inspectionFeeMinor, 20000);
      expect(estimate.sources.single.version.exclusions, f.exclusions);
      expect(() => estimate.sources.clear(), throwsUnsupportedError);
    });
    test('no source gives null range, never zero or a synthetic fallback', () {
      final estimate = GroundedEstimate.fromJson(
        response(versions: []),
        input(live: true),
      );
      expect(estimate.minAmountMinor, isNull);
      expect(estimate.maxAmountMinor, isNull);
    });
    for (final changed in [
      {'min_amount_minor': 1},
      {'min_amount_minor': 25000.0},
      {'max_amount_minor': 65000},
      {'currency': 'USD'},
      {'city': 'Giza'},
      {'scope_code': 'washing_machine_pump_replacement'},
      {'calculated_at': '2026-11-14T12:00:00'},
    ]) {
      test('rejects mismatched envelope $changed', () {
        expect(
          () => GroundedEstimate.fromJson({
            ...response(),
            ...changed,
          }, input(live: true)),
          throwsFormatException,
        );
      });
    }
    for (final version in [
      f.versionJson(city: 'Giza'),
      f.versionJson(
        rates: [f.rateJson(scope: RepairScope.washingMachinePumpReplacement)],
      ),
      f.versionJson(validUntil: f.instant),
      f.versionJson(publishedAt: f.instant.add(const Duration(seconds: 1))),
    ]) {
      test(
        'rejects inapplicable source ${version['city']} ${version['published_at']} ${version['scope_rates']}',
        () {
          expect(
            () => GroundedEstimate.fromJson(
              response(versions: [version]),
              input(live: true),
            ),
            throwsFormatException,
          );
        },
      );
    }
  });

  group('demo applicability and calculations', () {
    late f.SessionAuth auth;
    late DemoMaintenanceStore store;
    late MaintenanceRepository repository;
    setUp(() {
      auth = f.SessionAuth(demo: true);
      store = DemoMaintenanceStore(
        marketplace: DemoMarketplaceStore(),
        now: f.instant,
      );
      repository = MaintenanceRepository(
        null,
        auth: auth,
        demoStore: store,
        now: () => f.instant,
      );
    });
    tearDown(() async {
      await repository.dispose();
      await auth.dispose();
    });
    for (final type in ApplianceType.values) {
      for (final scope in type.scopes) {
        test('compares same $scope from two published providers', () async {
          final result = await f.success(
            repository.previewEstimate(
              input(type: type, scope: scope),
              userId: f.customerId,
            ),
          );
          final offset = type == ApplianceType.washingMachine ? 0 : 5000;
          final second = scope == type.scopes.last;
          expect(result.minAmountMinor, 25000 + offset + (second ? 30000 : 0));
          expect(result.maxAmountMinor, 47500 + offset + (second ? 50000 : 0));
          expect(result.sources, hasLength(2));
          expect(result.sources.every((s) => s.version.isSample), isTrue);
          expect(store.appliances, isEmpty);
          expect(store.marketplace.jobs, isEmpty);
        });
      }
    }
    for (final city in ['Giza', 'القاهرة']) {
      test('does not invent a rate for $city', () async {
        final result = await f.success(
          repository.previewEstimate(input(city: city), userId: f.customerId),
        );
        expect(result.sources, isEmpty);
      });
    }
    for (final reason in [
      'role',
      'verification',
      'area',
      'category',
      'withdrawn',
      'draft',
      'expired',
      'missing',
    ]) {
      test('excludes $reason prices', () async {
        for (final card in store.cards.values.toList()) {
          final p = store.marketplace.providers[card.providerId]!;
          store.marketplace.providers[card.providerId] =
              DemoMarketplaceProvider(
                role: reason == 'role' ? UserRole.customer : p.role,
                verified: reason != 'verification',
                serviceAreas: reason == 'area' ? ['Giza'] : p.serviceAreas,
                skillIds: reason == 'category' ? [] : p.skillIds,
              );
          if (['withdrawn', 'draft', 'expired', 'missing'].contains(reason)) {
            final json = card.toJson();
            json['revision'] = 3;
            if (reason == 'withdrawn' || reason == 'draft') {
              json['is_active'] = false;
            }
            if (reason == 'draft') json['published_version'] = null;
            if (reason == 'expired') {
              json['created_at'] = f.instant
                  .subtract(const Duration(days: 60))
                  .toIso8601String();
              json['published_version'] = {
                ...card.publishedVersion!.toJson(),
                'published_at': f.instant
                    .subtract(const Duration(days: 60))
                    .toIso8601String(),
                'valid_until': f.instant.toIso8601String(),
              };
            }
            if (reason == 'missing') {
              json['published_version'] = {
                ...card.publishedVersion!.toJson(),
                'scope_rates': <Object>[],
              };
            }
            store.cards[card.id] = ProviderRateCard.fromJson(json);
          }
        }
        final result = await f.success(
          repository.previewEstimate(input(), userId: f.customerId),
        );
        expect(result.sources, isEmpty);
      });
    }
    test('unknown category and provider callers rejected', () async {
      await f.failure(
        repository.previewEstimate(
          EstimateInput(
            categoryId: 'other',
            type: ApplianceType.washingMachine,
            city: 'Cairo',
            scope: RepairScope.washingMachineDrainService,
          ),
          userId: f.customerId,
        ),
        'maintenance.errors.scope',
      );
      auth.change(const AuthSession(user: f.provider));
      await f.failure(
        repository.previewEstimate(input(), userId: f.providerId),
        'maintenance.errors.access',
      );
    });
  });

  group('live RPC boundary', () {
    late f.MaintenanceBackend backend;
    late f.SessionAuth auth;
    late MaintenanceRepository repository;
    setUp(() async {
      backend = await f.MaintenanceBackend.start();
      auth = f.SessionAuth(demo: false);
      repository = MaintenanceRepository(backend.client, auth: auth);
      backend.responses['preview_grounded_estimate'] = response();
    });
    tearDown(() async {
      await repository.dispose();
      await auth.dispose();
      await backend.close();
    });
    test(
      'only four controlled inputs and bound bearer; no table/photo calls',
      () async {
        backend.client.rest.headers['Authorization'] = 'Bearer wrong-account';
        await f.success(
          repository.previewEstimate(input(live: true), userId: f.customerId),
        );
        final call = backend.rpc('preview_grounded_estimate').single;
        expect(call.json, input(live: true).toParams());
        expect(call.authorization, 'Bearer test-token-${f.customerId}');
        expect(backend.rpcs, hasLength(1));
        expect(backend.unexpected, isEmpty);
      },
    );
    test('live empty stays unavailable', () async {
      backend.responses['preview_grounded_estimate'] = response(versions: []);
      expect(
        (await f.success(
          repository.previewEstimate(input(live: true), userId: f.customerId),
        )).sources,
        isEmpty,
      );
    });
    test('rejects synthetic data from live RPC', () async {
      backend.responses['preview_grounded_estimate'] = response(
        versions: [f.versionJson(sourceKind: 'demo_sample')],
      );
      await f.failure(
        repository.previewEstimate(input(live: true), userId: f.customerId),
        'maintenance.errors.invalid',
      );
    });
    test('account change while RPC pending discards response', () async {
      final entered = Completer<void>();
      final reply = Completer<f.Reply>();
      backend.overrideReply = (call) {
        if (call.isRpc('preview_grounded_estimate')) {
          entered.complete();
          return reply.future;
        }
        return null;
      };
      final future = repository.previewEstimate(
        input(live: true),
        userId: f.customerId,
      );
      await entered.future;
      auth.change(const AuthSession(user: f.otherCustomer));
      reply.complete(f.Reply.json(response()));
      await f.failure(future, 'maintenance.errors.access');
    });
  });

  group('request flow estimate lifecycle', () {
    late f.SessionAuth auth;
    late _Delayed repository;
    late ServiceRequestFormCubit cubit;
    late SessionBloc session;
    setUp(() async {
      auth = f.SessionAuth(demo: true);
      repository = _Delayed(null, auth: auth);
      session = SessionBloc(repository: auth);
      await session.stream.firstWhere(
        (s) => s.status == SessionStatus.authenticated,
      );
      cubit = ServiceRequestFormCubit(
        userId: f.customerId,
        repository: ServiceRequestRepository(authRepository: auth),
        catalog: CatalogRepository(),
        maintenanceRepository: repository,
        session: session,
        photoPicker: RequestPhotoPicker(),
        initialCategoryId: 'demo-appliance-repair',
        initialCity: 'Cairo',
      );
      await cubit.load();
      await Future<void>.delayed(Duration.zero);
    });
    tearDown(() async {
      await cubit.close();
      await session.close();
      await repository.dispose();
      await auth.dispose();
    });
    const washerProblem = 'My washing machine will not drain the water.';
    const acProblem = 'Please clean the air conditioner filter.';
    GroundedEstimate emptyFor(EstimateInput input) => GroundedEstimate(
      input: input,
      calculatedAt: f.instant,
      sources: const [],
    );

    test('auto-prices once when a city becomes available; no price button or appliance required', () async {
      cubit.updateCity('');
      cubit.updateDescription(washerProblem);
      expect(cubit.state.estimateScope, RepairScope.washingMachineDrainService);
      expect(cubit.state.estimateInput?.valid, isFalse);
      await cubit.previewEstimate();
      expect(repository.calls, 0);
      cubit.updateCity('Ca');
      cubit.updateCity('Cairo');
      final selected = await repository.started.future.timeout(
        const Duration(seconds: 3),
      );
      expect(selected, input());
      cubit.updateAddress('Private address never included in pricing');
      expect(cubit.state.estimateLoading, isTrue);
      final completed = cubit.stream.firstWhere((s) => s.estimate != null);
      repository.pending!.complete(right(emptyFor(selected)));
      expect((await completed).estimate!.sources, isEmpty);
      await cubit.previewEstimate();
      expect(repository.calls, 1);
      expect(cubit.state.draft.consent, isFalse);
      expect(cubit.state.submitted, isNull);
    });

    test('prices the recognized AC work, not the unrelated selected posting category', () async {
      cubit.updateDescription(acProblem);
      expect(
        cubit.state.estimateInput,
        input(type: ApplianceType.airConditioner),
      );
      expect(cubit.state.estimateCategoryMismatch, isTrue);
      expect(cubit.state.draft.categoryId, 'demo-appliance-repair');
      expect(cubit.state.estimateFromPhoto, isFalse);
      cubit.updateDescription('My refrigerator is not getting cold.');
      expect(cubit.state.estimateScope, isNull);
      await cubit.previewEstimate();
      expect(repository.calls, 0);
    });

    for (final change in [
      'city',
      'category',
      'description',
      'clear',
      'close',
    ]) {
      test(
        '$change invalidates late result even after returning to old input',
        () async {
          cubit.updateDescription(washerProblem);
          final before = cubit.state.estimateInput!;
          final future = cubit.previewEstimate();
          switch (change) {
            case 'city':
              cubit.updateCity('Giza');
              cubit.updateCity('Cairo');
            case 'category':
              cubit.selectCategory('demo-plumbing');
              cubit.selectCategory('demo-appliance-repair');
            case 'description':
              cubit.updateDescription(acProblem);
            case 'clear':
              cubit.updateDescription('');
            case 'close':
              await cubit.close();
          }
          if (!cubit.isClosed) {
            cubit.updateDescription(washerProblem);
          }
          repository.pending!.complete(right(emptyFor(before)));
          await future;
          expect(cubit.state.estimate, isNull);
        },
      );
    }
    test(
      'late reply cannot replace a newer scope result, even across form steps',
      () async {
        cubit.updateTitle('Washer problem');
        cubit.updateDescription(washerProblem);
        final old = cubit.previewEstimate();
        final first = repository.pending!;
        cubit.updateDescription(acProblem);
        final newInput = cubit.state.estimateInput!;
        final latest = cubit.previewEstimate();
        cubit.nextStep();
        expect(cubit.state.step, 1);
        repository.pending!.complete(right(emptyFor(newInput)));
        await latest;
        first.complete(right(emptyFor(input())));
        await old;
        expect(cubit.state.estimate?.input, newInput);
        expect(repository.calls, 2);
      },
    );

    test(
      'price failure does not modify the draft; explicit retry can recover',
      () async {
        cubit.updateDescription(washerProblem);
        cubit.nextStep();
        expect(cubit.state.errorMessage, 'requests.errors.title');
        final draft = cubit.state.draft;
        final first = cubit.previewEstimate();
        repository.pending!.complete(
          left(const ServerFailure('maintenance.errors.load')),
        );
        await first;
        expect(cubit.state.estimate, isNull);
        expect(cubit.state.estimateMessage, 'maintenance.errors.load');
        expect(cubit.state.errorMessage, 'requests.errors.title');
        final retry = cubit.previewEstimate();
        repository.pending!.complete(right(emptyFor(input())));
        await retry;
        expect(cubit.state.estimateMessage, isNull);
        expect(cubit.state.estimate, isNotNull);
        expect(cubit.state.draft, same(draft));
        expect(cubit.state.errorMessage, 'requests.errors.title');
      },
    );
    for (final revoked in [
      const AuthSession(),
      const AuthSession(user: f.otherCustomer),
      const AuthSession(user: f.customer, needsPasswordUpdate: true),
    ]) {
      test(
        'revoked session ${revoked.user?.id} recovery=${revoked.needsPasswordUpdate} clears late preview',
        () async {
          cubit.updateDescription(washerProblem);
          final selected = cubit.state.estimateInput!;
          final pending = cubit.previewEstimate();
          final changed = session.stream.firstWhere(
            (s) =>
                s.status != SessionStatus.authenticated ||
                s.user?.id != f.customerId,
          );
          auth.change(revoked);
          await changed;
          await Future<void>.delayed(Duration.zero);
          repository.pending!.complete(
            right(
              GroundedEstimate(
                input: selected,
                calculatedAt: f.instant,
                sources: const [],
              ),
            ),
          );
          await pending;
          expect(cubit.state.estimate, isNull);
          expect(cubit.state.estimateScope, isNull);
          expect(cubit.state.draft.city, isEmpty);
          expect(cubit.state.estimateLoading, isFalse);
        },
      );
    }
  });
}
