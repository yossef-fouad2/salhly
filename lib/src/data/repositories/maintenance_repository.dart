import 'dart:async';
import 'dart:convert';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../utils/failure.dart';
import '../../utils/task_runner.dart';
import '../../utils/typedefs.dart';
import '../models/auth_session.dart';
import '../models/maintenance.dart';
import '../models/grounded_estimate.dart';
import '../models/provider_profile.dart';
import '../models/service_request.dart';
import '../models/user_model.dart';
import 'auth_repository.dart';
import 'catalog_repository.dart';
import 'demo_maintenance_store.dart';
import 'demo_marketplace_store.dart';
import 'provider_repository.dart';

typedef _Check = void Function();

class MaintenanceRepository {
  MaintenanceRepository(
    this._client, {
    required AuthRepository auth,
    ProviderRepository? providerRepository,
    CatalogRepository? catalogRepository,
    DemoMaintenanceStore? demoStore,
    this._timeout = const Duration(seconds: 15),
    DateTime Function()? now,
  }) : _auth = auth,
       _providers =
           providerRepository ??
           ProviderRepository(authRepository: auth, client: _client),
       _catalog =
           catalogRepository ??
           CatalogRepository(client: auth.isDemo ? null : _client),
       _demo = auth.isDemo
           ? (demoStore ??
                 DemoMaintenanceStore(
                   marketplace: DemoMarketplaceStore(),
                   now: now?.call(),
                 ))
           : null,
       _now = now ?? DateTime.now {
    _authChanges = _auth.onAuthStateChanged.listen(
      (session) {
        _pending.removeWhere(
          (id, pending) =>
              session.needsPasswordUpdate ||
              session.user?.id != id ||
              session.user?.role != pending.role,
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

  final SupabaseClient? _client;
  final AuthRepository _auth;
  final ProviderRepository _providers;
  final CatalogRepository _catalog;
  final DemoMaintenanceStore? _demo;
  final Duration _timeout;
  final DateTime Function() _now;
  final _pending = <String, _PendingMutation>{};
  final _writing = <String>{};
  late final StreamSubscription<AuthSession> _authChanges;
  StreamSubscription<AuthState>? _sdkChanges;
  bool _disposed = false;
  bool get isDemo => _auth.isDemo;
  DemoMaintenanceStore? get demoStore => _demo;
  bool hasPendingMutation({required String userId}) =>
      _pending.containsKey(userId);

  static const _sqlErrors = {
    'maintenance.errors.access',
    'maintenance.errors.not_found',
    'maintenance.errors.invalid',
    'maintenance.errors.conflict',
    'maintenance.errors.ineligible',
    'maintenance.errors.category',
    'maintenance.errors.city',
    'maintenance.errors.price',
    'maintenance.errors.scope',
    'maintenance.errors.inclusions',
    'maintenance.errors.limit',
    'maintenance.errors.status',
  };
  static const _setupErrors = {'42P01', '42883', 'PGRST202', 'PGRST204'};
  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );

  FutureEither<List<MaintenanceCategory>> catalog({required String userId}) =>
      _withActor(userId, null, (user, check) async {
        if (isDemo) return _demoCatalog(check);
        final data = await _rpc('get_maintenance_catalog', const {}, check);
        final items = (data['types'] as List<Object?>)
            .map(
              (row) =>
                  MaintenanceCategory.fromJson(row as Map<String, dynamic>),
            )
            .toList();
        if (items.length > ApplianceType.values.length ||
            items.map((item) => item.type).toSet().length != items.length ||
            items.any((item) => !_uuid.hasMatch(item.categoryId))) {
          throw const FormatException('Invalid catalog.');
        }
        return List.unmodifiable(items);
      });

  FutureEither<List<CustomerAppliance>> appliances({
    required String userId,
  }) => _withActor(userId, UserRole.customer, (user, check) async {
    final List<CustomerAppliance> items;
    if (isDemo) {
      items = _demo!.appliances.values
          .where((item) => item.customerId == userId && item.archivedAt == null)
          .toList();
      items.sort((left, right) => right.createdAt.compareTo(left.createdAt));
    } else {
      final data = await _rpc('get_customer_appliances', const {}, check);
      items = (data['items'] as List<Object?>)
          .map((row) => CustomerAppliance.fromJson(row as Map<String, dynamic>))
          .toList();
    }
    if (items.length > maintenanceCollectionLimit ||
        items.map((item) => item.id).toSet().length != items.length ||
        items.any(
          (item) => item.customerId != userId || item.archivedAt != null,
        )) {
      throw const FormatException('Invalid appliances.');
    }
    return List.unmodifiable(items);
  });

  FutureEither<GroundedEstimate> previewEstimate(
    EstimateInput input, {
    required String userId,
  }) => _withActor(userId, UserRole.customer, (user, check) async {
    if (!input.valid || (!isDemo && !_uuid.hasMatch(input.categoryId))) {
      throw const ServerFailure('maintenance.errors.invalid');
    }
    if (!isDemo) {
      final result = GroundedEstimate.fromJson(
        await _rpc('preview_grounded_estimate', input.toParams(), check),
        input,
      );
      if (result.sources.any((s) => s.version.isSample)) {
        throw const FormatException('Synthetic live estimate.');
      }
      return result;
    }
    final categories = await _demoCatalog(check);
    if (!categories.any(
      (c) =>
          c.categoryId == input.categoryId &&
          c.type == input.type &&
          c.scopes.contains(input.scope),
    )) {
      throw const ServerFailure('maintenance.errors.scope');
    }
    final instant = _now().toUtc();
    final sources = <EstimateSource>[];
    for (final card in _demo!.cards.values) {
      final version = card.publishedVersion;
      if (!card.isActive ||
          version == null ||
          !version.validAt(instant) ||
          version.type != input.type ||
          version.city.toLowerCase() != input.city.toLowerCase()) {
        continue;
      }
      final rate = version.scopeRates
          .where((r) => r.scope == input.scope)
          .firstOrNull;
      if (rate == null) continue;
      final profile = await _demoProfile(card.providerId, check);
      if (!profile.canPublish ||
          !profile.eligibleTypes.contains(input.type) ||
          !profile.serviceAreas.any(
            (a) => a.trim().toLowerCase() == input.city.toLowerCase(),
          )) {
        continue;
      }
      final fixture = DemoMaintenanceStore.sampleProviders
          .where((p) => p.id == card.providerId)
          .firstOrNull;
      final name =
          fixture?.name ??
          _demo.marketplace.matchingProfiles[card.providerId]?.providerName;
      if (name == null) continue;
      sources.add(
        EstimateSource(
          providerName: name,
          version: ProviderRateVersion.fromJson({
            ...version.toJson(),
            'scope_rates': [rate.toJson()],
          }),
        ),
      );
    }
    sources.sort(
      (a, b) => a.version.providerId.compareTo(b.version.providerId),
    );
    check();
    return GroundedEstimate(
      input: input,
      calculatedAt: instant,
      sources: sources,
    );
  });

  FutureEither<ProviderRateProfile> rateProfile({required String userId}) =>
      _withActor(userId, UserRole.provider, (user, check) async {
        final profile = isDemo
            ? await _demoProfile(userId, check)
            : ProviderRateProfile.fromJson(
                await _rpc('get_provider_rate_profile', const {}, check),
              );
        if (profile.providerId != userId ||
            (!isDemo &&
                profile.cards.any(
                  (card) => card.publishedVersion?.isSample == true,
                ))) {
          throw const FormatException('Invalid rate profile.');
        }
        return profile;
      });

  FutureEither<CustomerAppliance> saveAppliance(
    ApplianceDraft draft, {
    required String userId,
  }) => _withActor(userId, UserRole.customer, (user, check) async {
    final validation = draft.validate(now: _now());
    if (validation != null) throw ServerFailure(validation);
    return _mutate(
      user,
      'save_customer_appliance',
      draft.toParams('')..remove('p_operation_id'),
      check,
      (json) {
        final result = _appliance(
          json,
          userId,
          draft.id,
          draft.expectedRevision + 1,
        );
        if (result.archivedAt != null ||
            result.type != draft.type ||
            result.label != draft.label.trim() ||
            (result.brand ?? '') != draft.brand.trim() ||
            (result.model ?? '') != draft.model.trim() ||
            !_sameDate(result.installedOn, draft.installedOn) ||
            !_sameDate(result.lastServicedOn, draft.lastServicedOn)) {
          throw const FormatException('Unexpected appliance save.');
        }
        return result;
      },
    );
  }, writes: true);

  FutureEither<CustomerAppliance> archiveAppliance(
    CustomerAppliance appliance, {
    required String userId,
  }) => _withActor(userId, UserRole.customer, (user, check) async {
    if (appliance.customerId != userId) {
      throw const ServerFailure('maintenance.errors.access');
    }
    _validMutation(appliance.id, appliance.revision);
    return _mutate(
      user,
      'archive_customer_appliance',
      {'p_id': appliance.id, 'p_expected_revision': appliance.revision},
      check,
      (json) {
        final result = _appliance(
          json,
          userId,
          appliance.id,
          appliance.revision + 1,
        );
        if (result.archivedAt == null ||
            result.type != appliance.type ||
            result.label != appliance.label ||
            result.brand != appliance.brand ||
            result.model != appliance.model ||
            result.installedOn != appliance.installedOn ||
            result.lastServicedOn != appliance.lastServicedOn ||
            result.createdAt != appliance.createdAt) {
          throw const FormatException('Unexpected appliance archive.');
        }
        return result;
      },
    );
  }, writes: true);

  FutureEither<ProviderRateCard> saveRateCard(
    ProviderRateDraft draft, {
    required String userId,
  }) => _withActor(userId, UserRole.provider, (user, check) async {
    final validation = draft.validate();
    if (validation != null) throw ServerFailure(validation);
    return _mutate(
      user,
      'save_provider_rate_card',
      draft.toParams('')..remove('p_operation_id'),
      check,
      (json) {
        final result = _card(
          json,
          userId,
          draft.id,
          draft.expectedRevision + 1,
        );
        if (result.isActive != draft.wasActive ||
            result.publishedVersion != draft.publishedVersion ||
            result.type != draft.type ||
            result.city.toLowerCase() != draft.city.trim().toLowerCase() ||
            result.inspectionFeeMinor != draft.inspectionFeeMinor ||
            result.inclusions != draft.inclusions.trim() ||
            result.exclusions != draft.exclusions.trim() ||
            !_sameRates(result.scopeRates, draft.parsedRates)) {
          throw const FormatException('Unexpected rate save.');
        }
        return result;
      },
    );
  }, writes: true);

  FutureEither<ProviderRateCard> publishRateCard(
    ProviderRateCard card, {
    required String userId,
    int validDays = 30,
  }) => _withActor(userId, UserRole.provider, (user, check) async {
    if (card.providerId != userId) {
      throw const ServerFailure('maintenance.errors.access');
    }
    _validMutation(card.id, card.revision);
    if (validDays < 1 || validDays > 365) {
      throw const ServerFailure('maintenance.errors.invalid');
    }
    return _mutate(
      user,
      'publish_provider_rate_card',
      {
        'p_id': card.id,
        'p_expected_revision': card.revision,
        'p_valid_days': validDays,
      },
      check,
      (json) {
        final result = _card(json, userId, card.id, card.revision + 1);
        final published = result.publishedVersion;
        if (!result.isActive ||
            !_sameCardTerms(result, card) ||
            published == null ||
            published.revision != result.revision ||
            published.inspectionFeeMinor != card.inspectionFeeMinor ||
            published.inclusions != card.inclusions ||
            published.exclusions != card.exclusions ||
            !_sameRates(published.scopeRates, card.scopeRates) ||
            published.validUntil.difference(published.publishedAt) !=
                Duration(days: validDays)) {
          throw const FormatException('Unexpected rate publication.');
        }
        return result;
      },
    );
  }, writes: true);

  FutureEither<ProviderRateCard> withdrawRateCard(
    ProviderRateCard card, {
    required String userId,
  }) => _withActor(userId, UserRole.provider, (user, check) async {
    if (card.providerId != userId) {
      throw const ServerFailure('maintenance.errors.access');
    }
    _validMutation(card.id, card.revision);
    return _mutate(
      user,
      'withdraw_provider_rate_card',
      {'p_id': card.id, 'p_expected_revision': card.revision},
      check,
      (json) {
        final result = _card(json, userId, card.id, card.revision + 1);
        if (result.isActive ||
            !_sameCardTerms(result, card) ||
            result.publishedVersion != card.publishedVersion) {
          throw const FormatException('Unexpected rate withdrawal.');
        }
        return result;
      },
    );
  }, writes: true);

  FutureEither<void> retryPending({required String userId}) =>
      _withActor(userId, _pending[userId]?.role, (user, check) async {
        final pending = _pending[userId];
        if (pending == null) return;
        await _execute(user, pending, check);
      }, writes: true);

  void _validMutation(String id, int revision) {
    if (!ServiceRequestDraft.validId(id) ||
        revision < 1 ||
        revision >= maintenanceMaxRevision) {
      throw const ServerFailure('maintenance.errors.invalid');
    }
  }

  CustomerAppliance _appliance(
    Map<String, dynamic> json,
    String userId,
    String id,
    int revision,
  ) {
    final value = CustomerAppliance.fromJson(
      json['item'] as Map<String, dynamic>,
    );
    if (value.customerId != userId ||
        value.id != id ||
        value.revision != revision) {
      throw const FormatException('Unexpected appliance.');
    }
    return value;
  }

  ProviderRateCard _card(
    Map<String, dynamic> json,
    String userId,
    String id,
    int revision,
  ) {
    final value = ProviderRateCard.fromJson(
      json['item'] as Map<String, dynamic>,
    );
    if (value.providerId != userId ||
        value.id != id ||
        value.revision != revision ||
        (!isDemo && value.publishedVersion?.isSample == true)) {
      throw const FormatException('Unexpected rate card.');
    }
    return value;
  }

  bool _sameDate(DateTime? a, DateTime? b) => a == null || b == null
      ? a == b
      : maintenanceDateText(a) == maintenanceDateText(b);
  bool _sameRates(List<RepairScopeRate> a, List<RepairScopeRate> b) =>
      a.length == b.length && a.every(b.contains);
  bool _sameCardTerms(ProviderRateCard a, ProviderRateCard b) =>
      a.type == b.type &&
      a.city == b.city &&
      a.createdAt == b.createdAt &&
      a.inspectionFeeMinor == b.inspectionFeeMinor &&
      a.inclusions == b.inclusions &&
      a.exclusions == b.exclusions &&
      _sameRates(a.scopeRates, b.scopeRates);

  Future<T> _mutate<T extends Object>(
    AppUser user,
    String name,
    Map<String, Object?> params,
    _Check check,
    T Function(Map<String, dynamic>) decode,
  ) async {
    final fingerprint = jsonEncode([name, params]);
    final previous = _pending[user.id];
    if (previous != null && previous.fingerprint != fingerprint) {
      throw const ServerFailure('maintenance.errors.uncertain');
    }
    check();
    final pending =
        previous ??
        _PendingMutation(
          name: name,
          role: user.role,
          fingerprint: fingerprint,
          params: Map.unmodifiable({
            ...params,
            'p_operation_id': newMaintenanceId(),
          }),
          decode: decode,
        );
    _pending[user.id] = pending;
    return await _execute(user, pending, check) as T;
  }

  Future<Object> _execute(
    AppUser user,
    _PendingMutation pending,
    _Check check,
  ) async {
    try {
      final json = isDemo
          ? await _demoRpc(user, pending.name, pending.params, check)
          : await _rpc(pending.name, pending.params, check);
      final result = pending.decode(json);
      check();
      _pending.remove(user.id);
      return result;
    } catch (error) {
      check();
      if ((error is PostgrestException &&
              (_sqlErrors.contains(error.message) ||
                  _setupErrors.contains(error.code))) ||
          (isDemo && error is Failure)) {
        _pending.remove(user.id);
        throw _safeFailure(error);
      }
      // Retry the same server operation, never infer non-commit from a failed read.
      throw const ServerFailure('maintenance.errors.uncertain');
    }
  }

  Future<Map<String, dynamic>> _rpc(
    String name,
    Map<String, Object?> params,
    _Check check,
  ) async {
    check();
    final session = await _client!.auth.getSession().timeout(_timeout);
    check();
    if (session == null) throw const ServerFailure('maintenance.errors.access');
    final data = await _client
        .rpc<Object?>(name, params: params)
        .setHeader('Authorization', 'Bearer ${session.accessToken}')
        .timeout(_timeout);
    check();
    if (data is! Map<String, dynamic>) {
      throw const FormatException('Invalid maintenance response.');
    }
    return data;
  }

  Future<List<MaintenanceCategory>> _demoCatalog(_Check check) async {
    final categories = (await _catalog.loadCategories()).fold(
      (failure) => throw failure,
      (value) => value,
    );
    check();
    return List.unmodifiable([
      for (final type in ApplianceType.values)
        for (final category in categories)
          if (category.isActive && category.slug == type.categorySlug)
            MaintenanceCategory(
              type: type,
              categoryId: category.id,
              scopes: type.scopes,
            ),
    ]);
  }

  Future<ProviderRateProfile> _demoProfile(String userId, _Check check) async {
    final categories = await _demoCatalog(check);
    final fixture = _demo!.marketplace.providers[userId];
    final profile = fixture == null
        ? (await _providers.loadProfile(userId))
              .fold((failure) => throw failure, (value) => value)
        : null;
    check();
    final skills = fixture?.skillIds ?? profile!.skillIds;
    final areas = fixture?.serviceAreas ?? profile!.serviceAreas;
    final types = categories
        .where((category) => skills.contains(category.categoryId))
        .map((category) => category.type)
        .toList();
    final verified = fixture == null
        ? profile!.verification?.status == ProviderVerificationStatus.verified
        : fixture.verified && fixture.role == UserRole.provider;
    return ProviderRateProfile(
      providerId: userId,
      canPublish: verified && types.isNotEmpty && areas.isNotEmpty,
      eligibleTypes: types,
      serviceAreas: areas,
      cards: _demo.cards.values
          .where((card) => card.providerId == userId)
          .toList(),
    );
  }

  DateTime _updated(DateTime? previous) {
    final now = _now().toUtc();
    return previous != null && !now.isAfter(previous)
        ? previous.add(const Duration(microseconds: 1))
        : now;
  }

  Future<Map<String, dynamic>> _demoRpc(
    AppUser user,
    String name,
    Map<String, Object?> params,
    _Check check,
  ) async {
    final store = _demo!;
    final cached = store.operationResult(user.id, name, params);
    if (cached != null) return cached;
    final isRate = name.contains('rate_card');
    final needsEligibility =
        name == 'save_provider_rate_card' ||
        name == 'publish_provider_rate_card';
    final profile = needsEligibility
        ? await _demoProfile(user.id, check)
        : null;
    final categories = name == 'save_customer_appliance'
        ? await _demoCatalog(check)
        : null;
    check();
    return store.commit(user.id, name, params, () {
      final id = params['p_id'] as String;
      final expected = params['p_expected_revision'] as int;
      if (!isRate) {
        final previous = store.appliances[id];
        if (previous != null && previous.customerId != user.id) {
          throw const ServerFailure('maintenance.errors.not_found');
        }
        if ((previous?.revision ?? 0) != expected) {
          throw const ServerFailure('maintenance.errors.conflict');
        }
        if (previous?.archivedAt != null) {
          throw const ServerFailure('maintenance.errors.status');
        }
        final timestamp = _updated(previous?.updatedAt);
        if (name == 'archive_customer_appliance') {
          if (previous == null) {
            throw const ServerFailure('maintenance.errors.not_found');
          }
          final result = CustomerAppliance.fromJson({
            ...previous.toJson(),
            'revision': expected + 1,
            'updated_at': timestamp.toIso8601String(),
            'archived_at': timestamp.toIso8601String(),
          });
          store.appliances[id] = result;
          return {'item': result.toJson()};
        }
        if (name != 'save_customer_appliance') {
          throw const ServerFailure('maintenance.errors.invalid');
        }
        final type = ApplianceType.parse(params['p_appliance_type'] as String);
        if (!categories!.any((category) => category.type == type)) {
          throw const ServerFailure('maintenance.errors.category');
        }
        if (previous == null &&
            store.appliances.values
                    .where(
                      (item) =>
                          item.customerId == user.id && item.archivedAt == null,
                    )
                    .length >=
                maintenanceCollectionLimit) {
          throw const ServerFailure('maintenance.errors.limit');
        }
        final result = CustomerAppliance.fromJson({
          'id': id,
          'customer_id': user.id,
          'appliance_type': type.wireName,
          'label': params['p_label'],
          'brand': params['p_brand'],
          'model': params['p_model'],
          'installed_on': params['p_installed_on'],
          'last_serviced_on': params['p_last_serviced_on'],
          'revision': expected + 1,
          'created_at': (previous?.createdAt ?? timestamp).toIso8601String(),
          'updated_at': timestamp.toIso8601String(),
          'archived_at': null,
        });
        store.appliances[id] = result;
        return {'item': result.toJson()};
      }
      final previous = store.cards[id];
      if (previous != null && previous.providerId != user.id) {
        throw const ServerFailure('maintenance.errors.not_found');
      }
      if ((previous?.revision ?? 0) != expected) {
        throw const ServerFailure('maintenance.errors.conflict');
      }
      final timestamp = _updated(previous?.updatedAt);
      if (name == 'save_provider_rate_card') {
        final type = ApplianceType.parse(params['p_appliance_type'] as String);
        final city = params['p_city'] as String;
        if (!profile!.eligibleTypes.contains(type)) {
          throw const ServerFailure('maintenance.errors.category');
        }
        final area = profile.serviceAreas
            .where((area) => area.trim().toLowerCase() == city.toLowerCase())
            .firstOrNull;
        if (area == null) throw const ServerFailure('maintenance.errors.city');
        if (previous != null &&
            (previous.type != type ||
                previous.city.toLowerCase() != area.toLowerCase())) {
          throw const ServerFailure('maintenance.errors.conflict');
        }
        if (previous == null &&
            store.cards.values
                    .where((card) => card.providerId == user.id)
                    .length >=
                maintenanceCollectionLimit) {
          throw const ServerFailure('maintenance.errors.limit');
        }
        final result = ProviderRateCard.fromJson({
          'id': id,
          'provider_id': user.id,
          'appliance_type': type.wireName,
          'city': previous?.city ?? area,
          'inspection_fee_minor': params['p_inspection_fee_minor'],
          'inclusions': params['p_inclusions'],
          'exclusions': params['p_exclusions'],
          'scope_rates': params['p_scope_rates'],
          'currency': 'EGP',
          'revision': expected + 1,
          'is_active': previous?.isActive ?? false,
          'created_at': (previous?.createdAt ?? timestamp).toIso8601String(),
          'updated_at': timestamp.toIso8601String(),
          'published_version': previous?.publishedVersion?.toJson(),
        });
        store.cards[id] = result;
        return {'item': result.toJson()};
      }
      if (previous == null) {
        throw const ServerFailure('maintenance.errors.not_found');
      }
      if (name == 'withdraw_provider_rate_card') {
        final result = ProviderRateCard.fromJson({
          ...previous.toJson(),
          'revision': expected + 1,
          'is_active': false,
          'updated_at': timestamp.toIso8601String(),
        });
        store.cards[id] = result;
        return {'item': result.toJson()};
      }
      if (name != 'publish_provider_rate_card') {
        throw const ServerFailure('maintenance.errors.invalid');
      }
      if (!profile!.canPublish ||
          !profile.eligibleTypes.contains(previous.type) ||
          !profile.serviceAreas.any(
            (area) => area.toLowerCase() == previous.city.toLowerCase(),
          )) {
        throw const ServerFailure('maintenance.errors.ineligible');
      }
      final version = ProviderRateVersion.fromJson({
        ...previous.toJson(),
        'id': newMaintenanceId(),
        'card_id': id,
        'revision': expected + 1,
        'published_at': timestamp.toIso8601String(),
        'valid_until': timestamp
            .add(Duration(days: params['p_valid_days'] as int))
            .toIso8601String(),
        'source_kind': 'demo_sample',
      });
      final result = ProviderRateCard.fromJson({
        ...previous.toJson(),
        'revision': expected + 1,
        'is_active': true,
        'updated_at': timestamp.toIso8601String(),
        'published_version': version.toJson(),
      });
      store.versions[version.id] = version;
      store.cards[id] = result;
      return {'item': result.toJson()};
    });
  }

  FutureEither<T> _withActor<T>(
    String userId,
    UserRole? role,
    Future<T> Function(AppUser, _Check) action, {
    bool writes = false,
  }) => runTask(() async {
    StreamSubscription<AuthSession>? subscription;
    StreamSubscription<AuthState>? sdkSubscription;
    var invalidated = false;
    var ownsLock = false;
    bool matches(AuthSession session) =>
        userId.isNotEmpty &&
        session.user?.id == userId &&
        (role == null || session.user?.role == role) &&
        !session.needsPasswordUpdate;
    void check() {
      if (_disposed ||
          invalidated ||
          (!isDemo &&
              _client != null &&
              _client.auth.currentSession?.user.id != userId)) {
        throw const ServerFailure('maintenance.errors.access');
      }
    }

    try {
      if (!isDemo && _client == null) {
        throw const ServerFailure('maintenance.errors.unavailable');
      }
      if (!isDemo && !_uuid.hasMatch(userId)) {
        throw const ServerFailure('maintenance.errors.access');
      }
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
            }
          },
          onError: (Object _) => invalidated = true,
          onDone: () => invalidated = true,
        );
      }
      subscription = _auth.onAuthStateChanged.listen(
        (session) {
          if (!matches(session)) invalidated = true;
        },
        onError: (Object _) => invalidated = true,
        onDone: () => invalidated = true,
      );
      final session = (await _auth.checkAuthState().timeout(_timeout)).fold(
        (_) => throw const ServerFailure('maintenance.errors.access'),
        (value) => value,
      );
      check();
      if (!matches(session)) {
        throw const ServerFailure('maintenance.errors.access');
      }
      if (writes) {
        ownsLock = _writing.add(userId);
        if (!ownsLock) throw const ServerFailure('maintenance.errors.busy');
      }
      final result = await action(session.user!, check);
      check();
      return result;
    } catch (error) {
      if (invalidated || _disposed) _pending.remove(userId);
      check();
      throw _safeFailure(error);
    } finally {
      if (ownsLock) _writing.remove(userId);
      await subscription?.cancel();
      await sdkSubscription?.cancel();
    }
  });

  Failure _safeFailure(Object error) {
    if (error is Failure) return error;
    if (error is PostgrestException) {
      if (_sqlErrors.contains(error.message)) {
        return ServerFailure(error.message);
      }
      if (_setupErrors.contains(error.code)) {
        return const ServerFailure('maintenance.errors.unavailable');
      }
      if (error.code == '42501') {
        return const ServerFailure('maintenance.errors.access');
      }
    }
    if (error is FormatException || error is TypeError || error is StateError) {
      return const ServerFailure('maintenance.errors.invalid');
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

class _PendingMutation {
  const _PendingMutation({
    required this.name,
    required this.role,
    required this.fingerprint,
    required this.params,
    required this.decode,
  });
  final String name;
  final UserRole role;
  final String fingerprint;
  final Map<String, Object?> params;
  final Object Function(Map<String, dynamic>) decode;
}
