import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';

import '../../utils/failure.dart';
import '../models/inspection_dispatch.dart';
import '../models/maintenance.dart';
import '../models/matching.dart';
import '../models/user_model.dart';
import 'catalog_repository.dart';
import 'demo_maintenance_store.dart';
import 'demo_marketplace_store.dart';

/// Stores session-local inspection transactions, empty by default.
class DemoInspectionDispatchStore {
  DemoInspectionDispatchStore({required this.maintenance});

  /// Creates the whole populated demo graph before any participant can use it.
  factory DemoInspectionDispatchStore.prototype({DateTime? now}) {
    final market = DemoMarketplaceStore.prototype(now: now);
    final requestedAt = market.prototypeSeededAt!.subtract(
      const Duration(minutes: 5),
    );
    final store = DemoInspectionDispatchStore(
      maintenance: DemoMaintenanceStore(marketplace: market, now: requestedAt),
    );
    const customer = AppUser(
      id: DemoMarketplaceStore.sampleCustomerId,
      email: 'customer@salahly.demo',
      name: 'Demo Customer',
    );
    final sample = DemoMaintenanceStore.sampleProviders.singleWhere(
      (provider) => provider.id == 'demo-ac-two',
    );
    final technician = AppUser(
      id: sample.id,
      name: sample.name,
      email: sample.email,
      role: UserRole.provider,
    );
    final appliance = store.maintenance.appliances.values.firstWhere(
      (item) => item.customerId == customer.id && item.type == sample.type,
    );
    final draft = DispatchDraft(
      id: '73600000-0000-4000-8000-000000000001',
      applianceId: appliance.id,
      summary: 'Sample: AC fan inspection',
      description: 'Synthetic booking for a rattling AC fan. No inspection or repair has taken place.',
      city: 'Cairo',
      address: 'Sample flat 3, Prototype Building (not a real address)',
      point: const DispatchPoint(latitude: 30.0444, longitude: 31.2357),
      locationConsent: true,
      disclosureConsent: true,
    );
    final active = {
      for (final category in CatalogRepository.demoCategories)
        if (category.isActive) category.id,
    };

    // Replay the historical sample through normal pricing, disclosure and
    // capacity transitions. The synthetic provider point is never exposed.
    store._availability(
      technician,
      const {
        'p_online': true,
        'p_consent': true,
        'p_latitude': 30.042,
        'p_longitude': 31.231,
      },
      active,
      requestedAt,
    );
    store._submit(
      customer,
      {'p_request_id': draft.id, 'p_input': draft.toInput()},
      active,
      requestedAt,
    );
    final offer = store.offers.values.single;
    store._respond(
      technician,
      offer,
      true,
      active,
      requestedAt.add(const Duration(seconds: 10)),
      simulated: true,
    );
    store._approve(
      customer,
      {'p_request_id': draft.id, 'p_offer_id': offer.id},
      active,
      requestedAt.add(const Duration(seconds: 25)),
    );
    store.presence.remove(technician.id);
    return store;
  }

  final DemoMaintenanceStore maintenance;
  DemoMarketplaceStore get marketplace => maintenance.marketplace;
  final requests = <String, InspectionRequest>{};
  final offers = <String, InspectionOffer>{};
  final visits = <String, InspectionVisit>{};
  final presence = <String, InspectionPresence>{};
  final _events = <({String recipient, InspectionDispatchEvent event})>[];
  final _operations = <String, String>{};
  final _applied = <String>{};

  static const waveSize = 3;
  static const maxWaves = 3;
  static const offerWindow = Duration(seconds: 30);
  static const reservationWindow = Duration(seconds: 90);

  bool hasOperation(String actor, String name, Map<String, Object?> params) {
    final previous = _operations['$actor/${params['p_operation_id']}'];
    if (previous == null) return false;
    if (previous != _fingerprint(name, params)) {
      throw const ServerFailure('dispatch.errors.conflict');
    }
    return true;
  }

  String _fingerprint(String name, Map<String, Object?> params) =>
      sha256.convert(utf8.encode(jsonEncode([name, params]))).toString();

  Map<String, Object?> state(
    String actor,
    DateTime now,
    Set<String> activeCategories,
  ) {
    for (final row in presence.values.toList()) {
      if (row.online && !row.freshAt(now)) {
        presence[row.providerId] = InspectionPresence(
          providerId: row.providerId,
          online: false,
          observedAt: row.observedAt,
        );
      }
    }
    for (final request in requests.values.toList()) {
      if (request.customerId == actor ||
          offers.values.any(
            (offer) =>
                offer.requestId == request.id && offer.providerId == actor,
          )) {
        _expire(request.id, now, activeCategories);
      }
    }
    return {
      'server_time': now.toIso8601String(),
      'requests': [
        for (final request in requests.values)
          if (request.customerId == actor) request.toJson(),
      ],
      'offers': [
        for (final offer in offers.values)
          if (offer.providerId == actor ||
              requests[offer.requestId]?.customerId == actor)
            offer.toJson(),
      ],
      'visits': [
        for (final visit in visits.values)
          if (visit.customerId == actor || visit.providerId == actor)
            visit.toJson(
              discloseDetails:
                  visit.customerId == actor ||
                  visit.status == InspectionVisitStatus.confirmed,
            ),
      ],
      'events': [
        for (final row in _events)
          if (row.recipient == actor) row.event.toJson(),
      ],
      'presence': presence[actor]?.toJson(),
    };
  }

  Map<String, Object?> command(
    AppUser user,
    String name,
    Map<String, Object?> params,
    Set<String> activeCategories,
    DateTime now,
  ) {
    // Semantic receipts never retain historical provider points or replay an action.
    if (hasOperation(user.id, name, params)) {
      return state(user.id, now, activeCategories);
    }
    switch (name) {
      case 'set_inspection_availability':
        _availability(user, params, activeCategories, now);
      case 'submit_inspection_request':
        _submit(user, params, activeCategories, now);
      case 'advance_inspection_dispatch':
        final request = _owned(params['p_request_id'] as String, user.id);
        if (user.role != UserRole.customer && request.status.isSearching) {
          throw const ServerFailure('dispatch.errors.access');
        }
        _expire(request.id, now, activeCategories);
        final current = requests[request.id]!;
        if (current.status == InspectionRequestStatus.needsRetry ||
            (current.status == InspectionRequestStatus.searching &&
                !offers.values.any(
                  (offer) =>
                      offer.requestId == current.id && offer.pendingAt(now),
                ))) {
          _wave(current, activeCategories, now);
        }
      case 'respond_inspection_offer':
        final offer = offers[params['p_offer_id']];
        if (offer == null || offer.providerId != user.id) {
          throw const ServerFailure('dispatch.errors.not_found');
        }
        _respond(
          user,
          offer,
          params['p_accept'] as bool,
          activeCategories,
          now,
        );
      case 'approve_inspection_fee':
        _approve(user, params, activeCategories, now);
      case 'decline_inspection_fee':
        _decline(user, params, activeCategories, now);
      case 'cancel_inspection_request':
        _cancel(user, params['p_request_id'] as String, now);
      case 'demo_enable_inspection_providers':
        if (user.role != UserRole.customer || params['p_consent'] != true) {
          throw const ServerFailure('dispatch.errors.consent');
        }
        for (final (index, sample)
            in DemoMaintenanceStore.sampleProviders.indexed) {
          if (_rate(sample.id, sample.type, 'Cairo', activeCategories, now) ==
                  null ||
              !marketplace.canAcquireCapacity(sample.id, now)) {
            continue;
          }
          presence[sample.id] = InspectionPresence(
            providerId: sample.id,
            online: true,
            observedAt: now,
            point: DispatchPoint(
              latitude: 30.041234 + index * .002,
              longitude: 31.235678 + index * .002,
            ),
          );
        }
      case 'demo_simulate_inspection_response':
        final request = _owned(params['p_request_id'] as String, user.id);
        if (user.role != UserRole.customer) {
          throw const ServerFailure('dispatch.errors.access');
        }
        if (request.status == InspectionRequestStatus.awaitingFee ||
            request.status == InspectionRequestStatus.confirmed) {
          break;
        }
        final eligible = offers.values
            .where(
              (offer) =>
                  offer.requestId == request.id &&
                  offer.pendingAt(now) &&
                  DemoMaintenanceStore.sampleProviders.any(
                    (sample) => sample.id == offer.providerId,
                  ) &&
                  _eligibleOffer(offer, activeCategories, now) &&
                  marketplace.canAcquireCapacity(offer.providerId, now),
            )
            .toList();
        if (eligible.isEmpty) {
          throw const ServerFailure('dispatch.errors.no_match');
        }
        final offer = eligible.first;
        _respond(
          AppUser(
            id: offer.providerId,
            name: offer.providerName,
            email: 'synthetic@salahly.demo',
            role: UserRole.provider,
          ),
          offer,
          true,
          activeCategories,
          now,
          simulated: true,
        );
      default:
        throw const ServerFailure('dispatch.errors.invalid');
    }
    _operations['${user.id}/${params['p_operation_id']}'] = _fingerprint(
      name,
      params,
    );
    return state(user.id, now, activeCategories);
  }

  void _availability(
    AppUser user,
    Map<String, Object?> params,
    Set<String> active,
    DateTime now,
  ) {
    final online = params['p_online'] as bool;
    final provider = marketplace.providers[user.id];
    if (online &&
        (user.role != UserRole.provider ||
            provider == null ||
            !provider.verified ||
            provider.role != UserRole.provider ||
            !provider.skillIds.any(active.contains))) {
      throw const ServerFailure('dispatch.errors.ineligible');
    }
    if (!online &&
        user.role != UserRole.provider &&
        !presence.containsKey(user.id)) {
      throw const ServerFailure('dispatch.errors.access');
    }
    if (online && params['p_consent'] != true) {
      throw const ServerFailure('dispatch.errors.consent');
    }
    final point = online
        ? DispatchPoint.fromJson({
            'latitude': params['p_latitude'],
            'longitude': params['p_longitude'],
          })
        : null;
    presence[user.id] = InspectionPresence(
      providerId: user.id,
      online: online,
      observedAt: now,
      point: point,
    );
  }

  void _submit(
    AppUser user,
    Map<String, Object?> params,
    Set<String> active,
    DateTime now,
  ) {
    final id = params['p_request_id'] as String;
    final input = params['p_input'] as Map<String, Object?>;
    final previous = requests[id];
    if (previous != null) {
      if (previous.customerId != user.id) {
        throw const ServerFailure('dispatch.errors.not_found');
      }
      final original = {
        'appliance_id': previous.applianceId,
        'summary': previous.summary,
        'description': previous.description,
        'city': previous.city,
        'address': previous.address,
        ...previous.point.toJson(),
        'location_consent': previous.locationConsent,
        'disclosure_consent': previous.disclosureConsent,
      };
      if (jsonEncode(input) != jsonEncode(original)) {
        throw const ServerFailure('dispatch.errors.conflict');
      }
      return;
    }
    if (user.role != UserRole.customer) {
      throw const ServerFailure('dispatch.errors.access');
    }
    for (final request
        in requests.values
            .where((request) => request.customerId == user.id)
            .toList()) {
      _expire(request.id, now, active);
    }
    if (requests.values.any(
      (request) => request.customerId == user.id && request.status.isSearching,
    )) {
      throw const ServerFailure('dispatch.errors.active_search');
    }
    final appliance = maintenance.appliances[input['appliance_id']];
    if (appliance == null ||
        appliance.customerId != user.id ||
        appliance.archivedAt != null) {
      throw const ServerFailure('dispatch.errors.appliance');
    }
    final categoryId = DemoMaintenanceStore.categoryId(appliance.type);
    if (!active.contains(categoryId)) {
      throw const ServerFailure('dispatch.errors.ineligible');
    }
    final request = InspectionRequest.fromJson({
      'id': id,
      'customer_id': user.id,
      ...input,
      'appliance_type': appliance.type.wireName,
      'category_id': categoryId,
      'input_revision': 1,
      'config_revision': 1,
      'status': 'searching',
      'wave': 0,
      'candidate_offer_id': null,
      'created_at': now.toIso8601String(),
      'updated_at': now.toIso8601String(),
      'cancelled_at': null,
    });
    requests[id] = request;
    _event(request, 'submitted', now, recipients: {user.id});
    _wave(request, active, now);
  }

  InspectionRequest _owned(String id, String actor) {
    final request = requests[id];
    if (request == null || request.customerId != actor) {
      throw const ServerFailure('dispatch.errors.not_found');
    }
    return request;
  }

  ProviderRateVersion? _rate(
    String providerId,
    ApplianceType type,
    String city,
    Set<String> active,
    DateTime now, {
    String? expectedVersionId,
  }) {
    final provider = marketplace.providers[providerId];
    final category = DemoMaintenanceStore.categoryId(type);
    if (provider == null ||
        !provider.verified ||
        provider.role != UserRole.provider ||
        !active.contains(category) ||
        !provider.skillIds.contains(category) ||
        !provider.serviceAreas.any(
          (area) => area.trim().toLowerCase() == city.toLowerCase(),
        )) {
      return null;
    }
    final candidates =
        maintenance.cards.values
            .where(
              (card) =>
                  card.providerId == providerId &&
                  card.isActive &&
                  card.type == type &&
                  card.city.toLowerCase() == city.toLowerCase() &&
                  card.publishedVersion != null &&
                  (expectedVersionId == null ||
                      card.publishedVersion!.id == expectedVersionId) &&
                  card.publishedVersion!.validAt(now) &&
                  maintenance.versions[card.publishedVersion!.id] ==
                      card.publishedVersion,
            )
            .toList()
          ..sort((a, b) {
            final date = b.publishedVersion!.publishedAt.compareTo(
              a.publishedVersion!.publishedAt,
            );
            return date == 0
                ? a.publishedVersion!.id.compareTo(b.publishedVersion!.id)
                : date;
          });
    return candidates.firstOrNull?.publishedVersion;
  }

  bool _eligibleOffer(InspectionOffer offer, Set<String> active, DateTime now) {
    final request = requests[offer.requestId]!;
    final rate = _rate(
      offer.providerId,
      request.type,
      request.city,
      active,
      now,
      expectedVersionId: offer.fee.rateVersionId,
    );
    return presence[offer.providerId]?.freshAt(now) == true &&
        rate != null &&
        InspectionFeeSnapshot.fromRate(rate) == offer.fee;
  }

  void _wave(InspectionRequest request, Set<String> active, DateTime now) {
    if (request.wave >= maxWaves) {
      _requestStatus(request, InspectionRequestStatus.noMatch, now);
      return;
    }
    final excluded = offers.values
        .where(
          (offer) =>
              offer.requestId == request.id &&
              offer.status != InspectionOfferStatus.lost,
        )
        .map((offer) => offer.providerId)
        .toSet();
    final candidates =
        <
          ({
            String id,
            String name,
            ProviderRateVersion rate,
            double distance,
            int score,
          })
        >[];
    const rules = MatchingRules();
    for (final id in marketplace.providers.keys) {
      if (id == request.customerId ||
          excluded.contains(id) ||
          presence[id]?.freshAt(now) != true ||
          !marketplace.canAcquireCapacity(id, now)) {
        continue;
      }
      final rate = _rate(id, request.type, request.city, active, now);
      if (rate == null) continue;
      final profile = marketplace.matchingProfiles[id];
      final sample = DemoMaintenanceStore.sampleProviders
          .where((sample) => sample.id == id)
          .firstOrNull;
      final name = sample?.name ?? profile?.providerName;
      if (name == null || name.trim().runes.length < 2) continue;
      final point = presence[id]!.point!;
      final lat1 = request.point.latitude * math.pi / 180;
      final lat2 = point.latitude * math.pi / 180;
      final dlat = lat2 - lat1;
      final dlon = (point.longitude - request.point.longitude) * math.pi / 180;
      final a =
          math.pow(math.sin(dlat / 2), 2) +
          math.cos(lat1) * math.cos(lat2) * math.pow(math.sin(dlon / 2), 2);
      final distance = 6371.0088 * 2 * math.asin(math.sqrt(a.clamp(0.0, 1.0)));
      final distanceBps =
          ((1 - distance / rules.distanceScaleKm).clamp(0.0, 1.0) * 10000)
              .round();
      final experience = profile?.experienceYears[request.categoryId];
      final experienceBps = experience == null
          ? rules.neutralBps
          : (math.min(experience / rules.experienceCapYears, 1) * 10000)
                .round();
      // Reviews stay unknown; availability is an explicit fresh signal, not declared hours.
      final score =
          ((distanceBps * rules.distanceWeight +
                      rules.neutralBps * rules.ratingWeight +
                      10000 * rules.availabilityWeight +
                      experienceBps * rules.experienceWeight) /
                  rules.totalWeight)
              .round();
      candidates.add((
        id: id,
        name: name,
        rate: rate,
        distance: distance,
        score: score,
      ));
    }
    candidates.sort((a, b) {
      final score = b.score.compareTo(a.score);
      if (score != 0) return score;
      final idle = (marketplace.lastCapacityRelease(a.id) ?? DateTime.utc(1970))
          .compareTo(
            marketplace.lastCapacityRelease(b.id) ?? DateTime.utc(1970),
          );
      if (idle != 0) return idle;
      final tie = matchingTieKey(
        request.id,
        a.id,
      ).compareTo(matchingTieKey(request.id, b.id));
      return tie == 0 ? a.id.compareTo(b.id) : tie;
    });
    final wave = request.wave + 1;
    final next = InspectionRequest.fromJson({
      ...request.toJson(),
      'wave': wave,
      'status': candidates.isEmpty ? 'no_match' : 'searching',
      'candidate_offer_id': null,
      'updated_at': now.toIso8601String(),
    });
    final pending = [
      for (final candidate in candidates.take(waveSize))
        InspectionOffer.fromJson({
          'id': newMaintenanceId(),
          'request_id': request.id,
          'provider_id': candidate.id,
          'provider_name': candidate.name,
          'appliance_type': request.type.wireName,
          'summary': request.summary,
          'city': request.city,
          'status': 'pending',
          'wave': wave,
          ...InspectionFeeSnapshot.fromRate(candidate.rate).toJson(),
          'distance_km': double.parse(candidate.distance.toStringAsFixed(1)),
          'expires_at': now.add(offerWindow).toIso8601String(),
          'reservation_until': null,
          'claim_token': null,
          'created_at': now.toIso8601String(),
          'updated_at': now.toIso8601String(),
        }),
    ];
    requests[request.id] = next;
    for (final offer in pending) {
      offers[offer.id] = offer;
      _event(
        next,
        'offer_sent',
        now,
        offer: offer,
        recipients: {offer.providerId},
      );
    }
    _event(
      next,
      pending.isEmpty ? 'no_match' : 'wave_started',
      now,
      recipients: {request.customerId},
    );
  }

  void _respond(
    AppUser user,
    InspectionOffer original,
    bool accept,
    Set<String> active,
    DateTime now, {
    bool simulated = false,
  }) {
    final action = '${user.id}/respond/${original.id}/$accept';
    if (_applied.contains(action)) return;
    final request = requests[original.requestId]!;
    _expire(request.id, now, active);
    if (offers[original.id]!.status == InspectionOfferStatus.expired) return;
    if (!accept && original.status == InspectionOfferStatus.reserved) {
      if (!original.reservedAt(now)) {
        _expire(request.id, now, active);
        return;
      }
      if (request.status != InspectionRequestStatus.awaitingFee ||
          request.candidateOfferId != original.id) {
        throw const ServerFailure('dispatch.errors.status');
      }
      marketplace.releaseCapacity(_reservationClaim(original), now);
      _offerStatus(original, InspectionOfferStatus.declined, now);
      _requestStatus(request, InspectionRequestStatus.needsRetry, now);
      _applied.add(action);
      _event(
        request,
        'offer_declined',
        now,
        offer: original,
        recipients: {user.id, request.customerId},
      );
      return;
    }
    if (!original.pendingAt(now)) {
      if (original.status == InspectionOfferStatus.pending) {
        _expire(request.id, now, active);
        return;
      }
      throw const ServerFailure('dispatch.errors.status');
    }
    if (request.status != InspectionRequestStatus.searching) {
      throw const ServerFailure('dispatch.errors.status');
    }
    if (!accept) {
      _offerStatus(original, InspectionOfferStatus.declined, now);
      _applied.add(action);
      _event(
        request,
        'offer_declined',
        now,
        offer: original,
        recipients: {user.id, request.customerId},
      );
      _expire(request.id, now, active);
      return;
    }
    if (user.role != UserRole.provider ||
        !_eligibleOffer(original, active, now)) {
      throw const ServerFailure('dispatch.errors.ineligible');
    }
    final token = newMaintenanceId();
    final until = now.add(reservationWindow);
    final reserved = InspectionOffer.fromJson({
      ...original.toJson(),
      'status': 'reserved',
      'reservation_until': until.toIso8601String(),
      'claim_token': token,
      'updated_at': now.toIso8601String(),
    });
    if (!marketplace.acquireCapacity(
      DemoProviderCapacityClaim(
        providerId: user.id,
        source: DemoCapacitySource.inspectionRequest,
        sourceId: request.id,
        token: token,
        expiresAt: until,
      ),
      now,
    )) {
      throw const ServerFailure('dispatch.errors.busy');
    }
    offers[original.id] = reserved;
    for (final other in offers.values.toList()) {
      if (other.requestId == request.id &&
          other.id != original.id &&
          other.status == InspectionOfferStatus.pending) {
        _offerStatus(other, InspectionOfferStatus.lost, now);
      }
    }
    _requestStatus(
      request,
      InspectionRequestStatus.awaitingFee,
      now,
      offerId: original.id,
    );
    _applied.add(action);
    _event(
      request,
      simulated ? 'sample_response' : 'offer_reserved',
      now,
      offer: reserved,
      recipients: {request.customerId, user.id},
    );
  }

  void _approve(
    AppUser user,
    Map<String, Object?> params,
    Set<String> active,
    DateTime now,
  ) {
    final request = _owned(params['p_request_id'] as String, user.id);
    final offer = offers[params['p_offer_id']];
    if (offer == null || offer.requestId != request.id) {
      throw const ServerFailure('dispatch.errors.not_found');
    }
    final action = '${user.id}/approve/${offer.id}';
    if (_applied.contains(action)) return;
    _expire(request.id, now, active);
    if (offers[offer.id]!.status == InspectionOfferStatus.expired) return;
    if (user.role != UserRole.customer) {
      throw const ServerFailure('dispatch.errors.access');
    }
    if (!offer.reservedAt(now)) {
      if (offer.status == InspectionOfferStatus.reserved) {
        _expire(request.id, now, active);
        return;
      }
      throw const ServerFailure('dispatch.errors.status');
    }
    if (request.status != InspectionRequestStatus.awaitingFee ||
        request.candidateOfferId != offer.id) {
      throw const ServerFailure('dispatch.errors.conflict');
    }
    if (!_eligibleOffer(offer, active, now)) {
      throw const ServerFailure('dispatch.errors.ineligible');
    }
    final visit = InspectionVisit.fromJson({
      'id': newMaintenanceId(),
      'request_id': request.id,
      'offer_id': offer.id,
      'customer_id': user.id,
      'provider_id': offer.providerId,
      'provider_name': offer.providerName,
      'status': 'confirmed',
      ...offer.fee.toJson(),
      'claim_token': offer.claimToken,
      'description': request.description,
      'address': request.address,
      'city': request.city,
      'created_at': now.toIso8601String(),
      'updated_at': now.toIso8601String(),
      'cancelled_at': null,
    });
    if (!marketplace.transferCapacity(
      previous: _reservationClaim(offer),
      next: DemoProviderCapacityClaim(
        providerId: offer.providerId,
        source: DemoCapacitySource.inspectionVisit,
        sourceId: visit.id,
        token: visit.claimToken,
      ),
      now: now,
    )) {
      throw const ServerFailure('dispatch.errors.busy');
    }
    visits[visit.id] = visit;
    _offerStatus(offer, InspectionOfferStatus.accepted, now);
    _requestStatus(
      request,
      InspectionRequestStatus.confirmed,
      now,
      offerId: offer.id,
    );
    _applied.add(action);
    _event(
      request,
      'visit_confirmed',
      now,
      offer: offer,
      visit: visit,
      recipients: {user.id, offer.providerId},
    );
  }

  void _decline(
    AppUser user,
    Map<String, Object?> params,
    Set<String> active,
    DateTime now,
  ) {
    final request = _owned(params['p_request_id'] as String, user.id);
    final offer = offers[params['p_offer_id']];
    if (offer == null || offer.requestId != request.id) {
      throw const ServerFailure('dispatch.errors.not_found');
    }
    final action = '${user.id}/decline/${offer.id}';
    if (_applied.contains(action)) return;
    _expire(request.id, now, active);
    if (offers[offer.id]!.status == InspectionOfferStatus.expired) return;
    if (request.status != InspectionRequestStatus.awaitingFee ||
        request.candidateOfferId != offer.id) {
      throw const ServerFailure('dispatch.errors.status');
    }
    if (!offer.reservedAt(now)) {
      _expire(request.id, now, active);
      return;
    }
    marketplace.releaseCapacity(_reservationClaim(offer), now);
    _offerStatus(offer, InspectionOfferStatus.declined, now);
    _requestStatus(request, InspectionRequestStatus.needsRetry, now);
    _applied.add(action);
    _event(
      request,
      'fee_declined',
      now,
      offer: offer,
      recipients: {user.id, offer.providerId},
    );
  }

  void _cancel(AppUser user, String requestId, DateTime now) {
    final request = requests[requestId];
    final visit = visits.values
        .where((visit) => visit.requestId == requestId)
        .firstOrNull;
    if (request == null ||
        (request.customerId != user.id && visit?.providerId != user.id)) {
      throw const ServerFailure('dispatch.errors.not_found');
    }
    if (request.status == InspectionRequestStatus.cancelled) return;
    if (visit != null) {
      marketplace.releaseCapacity(
        DemoProviderCapacityClaim(
          providerId: visit.providerId,
          source: DemoCapacitySource.inspectionVisit,
          sourceId: visit.id,
          token: visit.claimToken,
        ),
        now,
      );
      visits[visit.id] = InspectionVisit.fromJson({
        ...visit.toJson(),
        'status': 'cancelled',
        'updated_at': now.toIso8601String(),
        'cancelled_at': now.toIso8601String(),
      });
      final lastPoint = presence[visit.providerId];
      if (lastPoint != null) {
        presence[visit.providerId] = InspectionPresence(
          providerId: visit.providerId,
          online: false,
          observedAt: lastPoint.observedAt,
        );
      }
    }
    for (final offer in offers.values.toList()) {
      if (offer.requestId != requestId) continue;
      if (offer.status == InspectionOfferStatus.reserved) {
        marketplace.releaseCapacity(_reservationClaim(offer), now);
      }
      if (const {
        InspectionOfferStatus.pending,
        InspectionOfferStatus.reserved,
      }.contains(offer.status)) {
        _offerStatus(offer, InspectionOfferStatus.lost, now);
      }
    }
    _requestStatus(request, InspectionRequestStatus.cancelled, now);
    _event(
      request,
      'cancelled',
      now,
      visit: visit,
      recipients: {request.customerId, if (visit != null) visit.providerId},
    );
  }

  DemoProviderCapacityClaim _reservationClaim(InspectionOffer offer) =>
      DemoProviderCapacityClaim(
        providerId: offer.providerId,
        source: DemoCapacitySource.inspectionRequest,
        sourceId: offer.requestId,
        token: offer.claimToken!,
        expiresAt: offer.reservationUntil,
      );

  void _expire(String id, DateTime now, Set<String> active) {
    final request = requests[id]!;
    if (!request.status.isSearching) return;
    for (final offer in offers.values.toList()) {
      if (offer.requestId != id) continue;
      if (offer.status == InspectionOfferStatus.pending &&
          !offer.pendingAt(now)) {
        _offerStatus(offer, InspectionOfferStatus.expired, now);
        _event(
          request,
          'offer_expired',
          now,
          offer: offer,
          recipients: {request.customerId, offer.providerId},
        );
      }
      if (offer.status == InspectionOfferStatus.reserved &&
          (!offer.reservedAt(now) ||
              !_eligibleOffer(offer, active, now) ||
              marketplace
                      .capacityFor(offer.providerId, now)
                      ?.sameBinding(_reservationClaim(offer)) !=
                  true)) {
        marketplace.releaseCapacity(_reservationClaim(offer), now);
        _offerStatus(offer, InspectionOfferStatus.expired, now);
        _event(
          request,
          'reservation_expired',
          now,
          offer: offer,
          recipients: {request.customerId, offer.providerId},
        );
      }
    }
    if (!offers.values.any(
          (offer) =>
              offer.requestId == id &&
              (offer.status == InspectionOfferStatus.pending ||
                  offer.status == InspectionOfferStatus.reserved),
        ) &&
        (request.status == InspectionRequestStatus.searching ||
            request.status == InspectionRequestStatus.awaitingFee)) {
      _requestStatus(
        request,
        request.wave >= maxWaves &&
                request.status != InspectionRequestStatus.awaitingFee
            ? InspectionRequestStatus.noMatch
            : InspectionRequestStatus.needsRetry,
        now,
      );
    }
  }

  void _requestStatus(
    InspectionRequest request,
    InspectionRequestStatus status,
    DateTime now, {
    String? offerId,
  }) {
    requests[request.id] = InspectionRequest.fromJson({
      ...request.toJson(),
      'status': status.wireName,
      'candidate_offer_id': offerId,
      'updated_at': now.toIso8601String(),
      'cancelled_at': status == InspectionRequestStatus.cancelled
          ? now.toIso8601String()
          : null,
    });
  }

  void _offerStatus(
    InspectionOffer offer,
    InspectionOfferStatus status,
    DateTime now,
  ) {
    offers[offer.id] = InspectionOffer.fromJson({
      ...offer.toJson(),
      'status': status.wireName,
      'updated_at': now.toIso8601String(),
    });
  }

  void _event(
    InspectionRequest request,
    String kind,
    DateTime now, {
    InspectionOffer? offer,
    InspectionVisit? visit,
    required Set<String> recipients,
  }) {
    for (final recipient in recipients) {
      _events.add((
        recipient: recipient,
        event: InspectionDispatchEvent(
          id: newMaintenanceId(),
          requestId: request.id,
          offerId: offer?.id,
          visitId: visit?.id,
          kind: kind,
          createdAt: now,
        ),
      ));
    }
  }
}
