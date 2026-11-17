import 'package:equatable/equatable.dart';

import 'maintenance.dart';
import 'marketplace.dart';
import 'service_request.dart';

enum InspectionRequestStatus {
  searching('searching'),
  awaitingFee('awaiting_fee'),
  needsRetry('needs_retry'),
  noMatch('no_match'),
  confirmed('confirmed'),
  cancelled('cancelled');

  const InspectionRequestStatus(this.wireName);
  final String wireName;
  bool get isSearching =>
      const {searching, awaitingFee, needsRetry}.contains(this);
  static InspectionRequestStatus parse(String value) =>
      values.singleWhere((item) => item.wireName == value);
}

enum InspectionOfferStatus {
  pending('pending'),
  reserved('reserved'),
  declined('declined'),
  expired('expired'),
  lost('lost'),
  accepted('accepted');

  const InspectionOfferStatus(this.wireName);
  final String wireName;
  static InspectionOfferStatus parse(String value) =>
      values.singleWhere((item) => item.wireName == value);
}

enum InspectionVisitStatus {
  confirmed('confirmed'),
  cancelled('cancelled');

  const InspectionVisitStatus(this.wireName);
  final String wireName;
  static InspectionVisitStatus parse(String value) =>
      values.singleWhere((item) => item.wireName == value);
}

/// Phase 2 uses explicit manual points, never M8 discovery origins or GPS.
class DispatchPoint extends Equatable {
  const DispatchPoint({required this.latitude, required this.longitude});
  final double latitude;
  final double longitude;
  bool get valid =>
      latitude.isFinite &&
      longitude.isFinite &&
      latitude.abs() <= 90 &&
      longitude.abs() <= 180;

  static DispatchPoint? tryParse(String latitude, String longitude) {
    double? coordinate(String text) {
      final normalized = String.fromCharCodes(
        text.trim().runes.map((rune) {
          if (rune >= 0x660 && rune <= 0x669) return rune - 0x660 + 0x30;
          if (rune >= 0x6f0 && rune <= 0x6f9) return rune - 0x6f0 + 0x30;
          return rune == 0x66b ? 0x2e : rune;
        }),
      );
      if (!RegExp(r'^-?\d{1,3}(\.\d{1,8})?$').hasMatch(normalized)) return null;
      return double.tryParse(normalized);
    }

    final lat = coordinate(latitude);
    final lng = coordinate(longitude);
    if (lat == null || lng == null) return null;
    final point = DispatchPoint(latitude: lat, longitude: lng);
    return point.valid ? point : null;
  }

  factory DispatchPoint.fromJson(Map<String, dynamic> json) {
    final value = DispatchPoint(
      latitude: (json['latitude'] as num).toDouble(),
      longitude: (json['longitude'] as num).toDouble(),
    );
    if (!value.valid) throw const FormatException('Invalid dispatch point.');
    return value;
  }
  Map<String, Object> toJson() => {
    'latitude': latitude,
    'longitude': longitude,
  };
  @override
  bool get stringify => false;
  @override
  List<Object> get props => [latitude, longitude];
}

class DispatchDraft extends Equatable {
  const DispatchDraft({
    required this.id,
    required this.applianceId,
    required this.summary,
    required this.description,
    required this.city,
    required this.address,
    required this.point,
    required this.locationConsent,
    required this.disclosureConsent,
  });
  final String id;
  final String applianceId;
  final String summary;
  final String description;
  final String city;
  final String address;
  final DispatchPoint point;
  final bool locationConsent;
  final bool disclosureConsent;

  String? validate() {
    if (!ServiceRequestDraft.validId(id) ||
        !ServiceRequestDraft.validId(applianceId)) {
      return 'dispatch.errors.invalid';
    }
    if (!_text(summary.trim(), 10, 240)) return 'dispatch.errors.summary';
    if (!_text(description.trim(), 10, 3000)) {
      return 'dispatch.errors.description';
    }
    if (!_text(city.trim(), 2, 100)) return 'dispatch.errors.city';
    if (!_text(address.trim(), 5, 500)) return 'dispatch.errors.address';
    if (!point.valid) return 'dispatch.errors.location';
    if (!locationConsent || !disclosureConsent) {
      return 'dispatch.errors.consent';
    }
    return null;
  }

  Map<String, Object> toInput() => {
    'appliance_id': applianceId,
    'summary': summary.trim(),
    'description': description.trim(),
    'city': city.trim(),
    'address': address.trim(),
    ...point.toJson(),
    'location_consent': locationConsent,
    'disclosure_consent': disclosureConsent,
  };
  @override
  bool get stringify => false;
  @override
  List<Object> get props => [
    id,
    applianceId,
    summary,
    description,
    city,
    address,
    point,
    locationConsent,
    disclosureConsent,
  ];
}

class InspectionFeeSnapshot extends Equatable {
  const InspectionFeeSnapshot({
    required this.rateVersionId,
    required this.revision,
    required this.feeMinor,
    required this.currency,
    required this.inclusions,
    required this.exclusions,
    required this.isSample,
  });
  final String rateVersionId;
  final int revision;
  final int feeMinor;
  final String currency;
  final String inclusions;
  final String exclusions;
  final bool isSample;

  factory InspectionFeeSnapshot.fromJson(Map<String, dynamic> json) {
    final value = InspectionFeeSnapshot(
      rateVersionId: json['rate_version_id'] as String,
      revision: json['revision'] as int,
      feeMinor: json['fee_minor'] as int,
      currency: json['currency'] as String,
      inclusions: json['inclusions'] as String,
      exclusions: json['exclusions'] as String,
      isSample: json['is_sample'] as bool,
    );
    if (!ServiceRequestDraft.validId(value.rateVersionId) ||
        value.revision < 2 ||
        value.revision > maintenanceMaxRevision ||
        value.feeMinor < 1 ||
        value.feeMinor > QuoteDraft.maxAmountMinor ||
        value.currency != QuoteDraft.currency ||
        !_text(value.inclusions, 10, 1000) ||
        !_text(value.exclusions, 0, 1000)) {
      throw const FormatException('Invalid inspection fee.');
    }
    return value;
  }
  factory InspectionFeeSnapshot.fromRate(ProviderRateVersion rate) =>
      InspectionFeeSnapshot.fromJson({
        'rate_version_id': rate.id,
        'revision': rate.revision,
        'fee_minor': rate.inspectionFeeMinor,
        'currency': rate.currency,
        'inclusions': rate.inclusions,
        'exclusions': rate.exclusions,
        'is_sample': rate.isSample,
      });
  Map<String, Object> toJson() => {
    'rate_version_id': rateVersionId,
    'revision': revision,
    'fee_minor': feeMinor,
    'currency': currency,
    'inclusions': inclusions,
    'exclusions': exclusions,
    'is_sample': isSample,
  };
  @override
  bool get stringify => false;
  @override
  List<Object> get props => [
    rateVersionId,
    revision,
    feeMinor,
    currency,
    inclusions,
    exclusions,
    isSample,
  ];
}

class InspectionRequest extends Equatable {
  const InspectionRequest({
    required this.id,
    required this.customerId,
    required this.applianceId,
    required this.type,
    required this.categoryId,
    required this.summary,
    required this.description,
    required this.city,
    required this.address,
    required this.point,
    required this.locationConsent,
    required this.disclosureConsent,
    required this.status,
    required this.wave,
    required this.createdAt,
    required this.updatedAt,
    this.candidateOfferId,
    this.cancelledAt,
    this.inputRevision = 1,
    this.configRevision = 1,
  });
  final String id;
  final String customerId;
  final String applianceId;
  final ApplianceType type;
  final String categoryId;
  final int inputRevision;
  final int configRevision;
  final String summary;
  final String description;
  final String city;
  final String address;
  final DispatchPoint point;
  final bool locationConsent;
  final bool disclosureConsent;
  final InspectionRequestStatus status;
  final int wave;
  final String? candidateOfferId;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? cancelledAt;

  factory InspectionRequest.fromJson(Map<String, dynamic> json) {
    final value = InspectionRequest(
      id: json['id'] as String,
      customerId: json['customer_id'] as String,
      applianceId: json['appliance_id'] as String,
      type: ApplianceType.parse(json['appliance_type'] as String),
      categoryId: json['category_id'] as String,
      inputRevision: json['input_revision'] as int,
      configRevision: json['config_revision'] as int,
      summary: json['summary'] as String,
      description: json['description'] as String,
      city: json['city'] as String,
      address: json['address'] as String,
      point: DispatchPoint.fromJson(json),
      locationConsent: json['location_consent'] as bool,
      disclosureConsent: json['disclosure_consent'] as bool,
      status: InspectionRequestStatus.parse(json['status'] as String),
      wave: json['wave'] as int,
      candidateOfferId: json['candidate_offer_id'] as String?,
      createdAt: _stamp(json['created_at']),
      updatedAt: _stamp(json['updated_at']),
      cancelledAt: _optionalStamp(json['cancelled_at']),
    );
    if (!ServiceRequestDraft.validId(value.id) ||
        !_actorId(value.customerId) ||
        !ServiceRequestDraft.validId(value.applianceId) ||
        !_actorId(value.categoryId) ||
        value.inputRevision != 1 ||
        value.configRevision < 1 ||
        value.configRevision > maintenanceMaxRevision ||
        !_text(value.summary, 10, 240) ||
        !_text(value.description, 10, 3000) ||
        !_text(value.city, 2, 100) ||
        !_text(value.address, 5, 500) ||
        !value.disclosureConsent ||
        !value.locationConsent ||
        value.wave < 0 ||
        value.wave > 3 ||
        (value.candidateOfferId != null &&
            !ServiceRequestDraft.validId(value.candidateOfferId!)) ||
        (value.status == InspectionRequestStatus.awaitingFee &&
            value.candidateOfferId == null) ||
        !_lifecycle(
          value.createdAt,
          value.updatedAt,
          value.cancelledAt,
          value.status == InspectionRequestStatus.cancelled,
        )) {
      throw const FormatException('Invalid inspection request.');
    }
    return value;
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'customer_id': customerId,
    'appliance_id': applianceId,
    'appliance_type': type.wireName,
    'category_id': categoryId,
    'input_revision': inputRevision,
    'config_revision': configRevision,
    'summary': summary,
    'description': description,
    'city': city,
    'address': address,
    ...point.toJson(),
    'location_consent': locationConsent,
    'disclosure_consent': disclosureConsent,
    'status': status.wireName,
    'wave': wave,
    'candidate_offer_id': candidateOfferId,
    'created_at': createdAt.toIso8601String(),
    'updated_at': updatedAt.toIso8601String(),
    'cancelled_at': cancelledAt?.toIso8601String(),
  };
  @override
  bool get stringify => false;
  @override
  List<Object?> get props => [
    id,
    customerId,
    applianceId,
    type,
    categoryId,
    inputRevision,
    configRevision,
    summary,
    description,
    city,
    address,
    point,
    locationConsent,
    disclosureConsent,
    status,
    wave,
    candidateOfferId,
    createdAt,
    updatedAt,
    cancelledAt,
  ];
}

class InspectionOffer extends Equatable {
  const InspectionOffer({
    required this.id,
    required this.requestId,
    required this.providerId,
    required this.providerName,
    required this.type,
    required this.summary,
    required this.city,
    required this.status,
    required this.wave,
    required this.fee,
    required this.distanceKm,
    required this.expiresAt,
    required this.createdAt,
    required this.updatedAt,
    this.reservationUntil,
    this.claimToken,
  });
  final String id;
  final String requestId;
  final String providerId;
  final String providerName;
  final ApplianceType type;
  final String summary;
  final String city;
  final InspectionOfferStatus status;
  final int wave;
  final InspectionFeeSnapshot fee;
  final double distanceKm;
  final DateTime expiresAt;
  final DateTime? reservationUntil;
  final String? claimToken;
  final DateTime createdAt;
  final DateTime updatedAt;
  bool pendingAt(DateTime now) =>
      status == InspectionOfferStatus.pending && now.isBefore(expiresAt);
  bool reservedAt(DateTime now) =>
      status == InspectionOfferStatus.reserved &&
      reservationUntil != null &&
      now.isBefore(reservationUntil!);

  factory InspectionOffer.fromJson(Map<String, dynamic> json) {
    if (const [
      'address',
      'description',
      'latitude',
      'longitude',
      'customer_id',
      'appliance_id',
    ].any(json.containsKey)) {
      throw const FormatException('Private data in inspection offer.');
    }
    final value = InspectionOffer(
      id: json['id'] as String,
      requestId: json['request_id'] as String,
      providerId: json['provider_id'] as String,
      providerName: json['provider_name'] as String,
      type: ApplianceType.parse(json['appliance_type'] as String),
      summary: json['summary'] as String,
      city: json['city'] as String,
      status: InspectionOfferStatus.parse(json['status'] as String),
      wave: json['wave'] as int,
      fee: InspectionFeeSnapshot.fromJson(json),
      distanceKm: (json['distance_km'] as num).toDouble(),
      expiresAt: _stamp(json['expires_at']),
      reservationUntil: _optionalStamp(json['reservation_until']),
      claimToken: json['claim_token'] as String?,
      createdAt: _stamp(json['created_at']),
      updatedAt: _stamp(json['updated_at']),
    );
    if (!ServiceRequestDraft.validId(value.id) ||
        !ServiceRequestDraft.validId(value.requestId) ||
        !_actorId(value.providerId) ||
        !_text(value.providerName, 2, 80) ||
        !_text(value.summary, 10, 240) ||
        !_text(value.city, 2, 100) ||
        value.wave < 1 ||
        value.wave > 3 ||
        !value.distanceKm.isFinite ||
        value.distanceKm < 0 ||
        value.distanceKm > 20020 ||
        !value.expiresAt.isAfter(value.createdAt) ||
        value.updatedAt.isBefore(value.createdAt) ||
        (value.claimToken == null) != (value.reservationUntil == null) ||
        (value.claimToken != null &&
            !ServiceRequestDraft.validId(value.claimToken!)) ||
        (value.reservationUntil != null &&
            !value.reservationUntil!.isAfter(value.createdAt)) ||
        (const {
              InspectionOfferStatus.reserved,
              InspectionOfferStatus.accepted,
            }.contains(value.status) &&
            value.claimToken == null) ||
        (value.status == InspectionOfferStatus.pending &&
            value.claimToken != null)) {
      throw const FormatException('Invalid inspection offer.');
    }
    return value;
  }
  Map<String, Object?> toJson() => {
    'id': id,
    'request_id': requestId,
    'provider_id': providerId,
    'provider_name': providerName,
    'appliance_type': type.wireName,
    'summary': summary,
    'city': city,
    'status': status.wireName,
    'wave': wave,
    ...fee.toJson(),
    'distance_km': distanceKm,
    'expires_at': expiresAt.toIso8601String(),
    'reservation_until': reservationUntil?.toIso8601String(),
    'claim_token': claimToken,
    'created_at': createdAt.toIso8601String(),
    'updated_at': updatedAt.toIso8601String(),
  };
  @override
  bool get stringify => false;
  @override
  List<Object?> get props => [
    id,
    requestId,
    providerId,
    providerName,
    type,
    summary,
    city,
    status,
    wave,
    fee,
    distanceKm,
    expiresAt,
    reservationUntil,
    claimToken,
    createdAt,
    updatedAt,
  ];
}

class InspectionVisit extends Equatable {
  const InspectionVisit({
    required this.id,
    required this.requestId,
    required this.offerId,
    required this.customerId,
    required this.providerId,
    required this.providerName,
    required this.status,
    required this.fee,
    required this.claimToken,
    required this.city,
    required this.createdAt,
    required this.updatedAt,
    this.description,
    this.address,
    this.cancelledAt,
  });
  final String id;
  final String requestId;
  final String offerId;
  final String customerId;
  final String providerId;
  final String providerName;
  final InspectionVisitStatus status;
  final InspectionFeeSnapshot fee;
  final String claimToken;
  final String city;
  final String? description;
  final String? address;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? cancelledAt;

  factory InspectionVisit.fromJson(Map<String, dynamic> json) {
    if (const ['latitude', 'longitude'].any(json.containsKey)) {
      throw const FormatException('Private point in inspection visit.');
    }
    final value = InspectionVisit(
      id: json['id'] as String,
      requestId: json['request_id'] as String,
      offerId: json['offer_id'] as String,
      customerId: json['customer_id'] as String,
      providerId: json['provider_id'] as String,
      providerName: json['provider_name'] as String,
      status: InspectionVisitStatus.parse(json['status'] as String),
      fee: InspectionFeeSnapshot.fromJson(json),
      claimToken: json['claim_token'] as String,
      city: json['city'] as String,
      description: json['description'] as String?,
      address: json['address'] as String?,
      createdAt: _stamp(json['created_at']),
      updatedAt: _stamp(json['updated_at']),
      cancelledAt: _optionalStamp(json['cancelled_at']),
    );
    if (!ServiceRequestDraft.validId(value.id) ||
        !ServiceRequestDraft.validId(value.requestId) ||
        !ServiceRequestDraft.validId(value.offerId) ||
        !ServiceRequestDraft.validId(value.claimToken) ||
        !_actorId(value.customerId) ||
        !_actorId(value.providerId) ||
        value.customerId == value.providerId ||
        !_text(value.providerName, 2, 80) ||
        !_text(value.city, 2, 100) ||
        (value.description != null && !_text(value.description!, 10, 3000)) ||
        (value.address != null && !_text(value.address!, 5, 500)) ||
        (value.status == InspectionVisitStatus.confirmed &&
            (value.description == null || value.address == null)) ||
        !_lifecycle(
          value.createdAt,
          value.updatedAt,
          value.cancelledAt,
          value.status == InspectionVisitStatus.cancelled,
        )) {
      throw const FormatException('Invalid inspection visit.');
    }
    return value;
  }
  Map<String, Object?> toJson({bool discloseDetails = true}) => {
    'id': id,
    'request_id': requestId,
    'offer_id': offerId,
    'customer_id': customerId,
    'provider_id': providerId,
    'provider_name': providerName,
    'status': status.wireName,
    'city': city,
    'description': discloseDetails ? description : null,
    'address': discloseDetails ? address : null,
    ...fee.toJson(),
    'claim_token': claimToken,
    'created_at': createdAt.toIso8601String(),
    'updated_at': updatedAt.toIso8601String(),
    'cancelled_at': cancelledAt?.toIso8601String(),
  };
  @override
  bool get stringify => false;
  @override
  List<Object?> get props => [
    id,
    requestId,
    offerId,
    customerId,
    providerId,
    providerName,
    status,
    fee,
    claimToken,
    city,
    description,
    address,
    createdAt,
    updatedAt,
    cancelledAt,
  ];
}

class InspectionDispatchEvent extends Equatable {
  const InspectionDispatchEvent({
    required this.id,
    required this.requestId,
    required this.kind,
    required this.createdAt,
    this.offerId,
    this.visitId,
  });
  final String id;
  final String requestId;
  final String? offerId;
  final String? visitId;
  final String kind;
  final DateTime createdAt;
  factory InspectionDispatchEvent.fromJson(Map<String, dynamic> json) {
    final value = InspectionDispatchEvent(
      id: json['id'] as String,
      requestId: json['request_id'] as String,
      offerId: json['offer_id'] as String?,
      visitId: json['visit_id'] as String?,
      kind: json['kind'] as String,
      createdAt: _stamp(json['created_at']),
    );
    if (!ServiceRequestDraft.validId(value.id) ||
        !ServiceRequestDraft.validId(value.requestId) ||
        (value.offerId != null &&
            !ServiceRequestDraft.validId(value.offerId!)) ||
        (value.visitId != null &&
            !ServiceRequestDraft.validId(value.visitId!)) ||
        !RegExp(r'^[a-z][a-z0-9_]{1,63}$').hasMatch(value.kind)) {
      throw const FormatException('Invalid inspection event.');
    }
    return value;
  }
  Map<String, Object?> toJson() => {
    'id': id,
    'request_id': requestId,
    'offer_id': offerId,
    'visit_id': visitId,
    'kind': kind,
    'created_at': createdAt.toIso8601String(),
  };
  @override
  bool get stringify => false;
  @override
  List<Object?> get props => [id, requestId, offerId, visitId, kind, createdAt];
}

class InspectionPresence extends Equatable {
  const InspectionPresence({
    required this.providerId,
    required this.online,
    required this.observedAt,
    this.point,
  });
  final String providerId;
  final bool online;
  final DispatchPoint? point;
  final DateTime observedAt;
  bool freshAt(DateTime now) =>
      online &&
      point != null &&
      point!.valid &&
      !observedAt.isAfter(now) &&
      now.difference(observedAt) <= const Duration(seconds: 60);
  factory InspectionPresence.fromJson(Map<String, dynamic> json) {
    final value = InspectionPresence(
      providerId: json['provider_id'] as String,
      online: json['online'] as bool,
      observedAt: _stamp(json['observed_at']),
      point: json['latitude'] == null && json['longitude'] == null
          ? null
          : DispatchPoint.fromJson(json),
    );
    if (!_actorId(value.providerId) || value.online != (value.point != null)) {
      throw const FormatException('Invalid inspection presence.');
    }
    return value;
  }
  Map<String, Object?> toJson() => {
    'provider_id': providerId,
    'online': online,
    'latitude': point?.latitude,
    'longitude': point?.longitude,
    'observed_at': observedAt.toIso8601String(),
  };
  @override
  bool get stringify => false;
  @override
  List<Object?> get props => [providerId, online, point, observedAt];
}

class InspectionDispatchState extends Equatable {
  InspectionDispatchState({
    required this.serverTime,
    List<InspectionRequest> requests = const [],
    List<InspectionOffer> offers = const [],
    List<InspectionVisit> visits = const [],
    List<InspectionDispatchEvent> events = const [],
    this.presence,
  }) : requests = List.unmodifiable(requests),
       offers = List.unmodifiable(offers),
       visits = List.unmodifiable(visits),
       events = List.unmodifiable(events);
  final DateTime serverTime;
  final List<InspectionRequest> requests;
  final List<InspectionOffer> offers;
  final List<InspectionVisit> visits;
  final List<InspectionDispatchEvent> events;
  final InspectionPresence? presence;

  factory InspectionDispatchState.fromJson(Map<String, dynamic> json) {
    final value = InspectionDispatchState(
      serverTime: _stamp(json['server_time']),
      requests: _rows(json['requests'], InspectionRequest.fromJson),
      offers: _rows(json['offers'], InspectionOffer.fromJson),
      visits: _rows(json['visits'], InspectionVisit.fromJson),
      events: _rows(json['events'], InspectionDispatchEvent.fromJson),
      presence: json['presence'] == null
          ? null
          : InspectionPresence.fromJson(
              json['presence'] as Map<String, dynamic>,
            ),
    );
    for (final ids in [
      value.requests.map((item) => item.id),
      value.offers.map((item) => item.id),
      value.visits.map((item) => item.id),
      value.events.map((item) => item.id),
    ]) {
      if (ids.toSet().length != ids.length) {
        throw const FormatException('Duplicate dispatch row.');
      }
    }
    if (value.visits.map((item) => item.requestId).toSet().length !=
        value.visits.length) {
      throw const FormatException('Duplicate inspection visit.');
    }
    return value;
  }
  Map<String, Object?> toJson() => {
    'server_time': serverTime.toIso8601String(),
    'requests': requests.map((item) => item.toJson()).toList(),
    'offers': offers.map((item) => item.toJson()).toList(),
    'visits': visits.map((item) => item.toJson()).toList(),
    'events': events.map((item) => item.toJson()).toList(),
    'presence': presence?.toJson(),
  };
  @override
  bool get stringify => false;
  @override
  List<Object?> get props => [
    serverTime,
    requests,
    offers,
    visits,
    events,
    presence,
  ];
}

bool _text(String value, int min, int max) =>
    value == value.trim() &&
    value.runes.length >= min &&
    value.runes.length <= max;
bool _actorId(String value) =>
    RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')
        .hasMatch(value) ||
    RegExp(r'^demo-[a-z][a-z0-9-]{1,60}$').hasMatch(value);
DateTime _stamp(Object? value) {
  if (value is! String ||
      !RegExp(
        r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}:\d{2})$',
      ).hasMatch(value)) {
    throw const FormatException('Invalid dispatch timestamp.');
  }
  return DateTime.parse(value).toUtc();
}

DateTime? _optionalStamp(Object? value) => value == null ? null : _stamp(value);
bool _lifecycle(
  DateTime created,
  DateTime updated,
  DateTime? cancelled,
  bool terminal,
) =>
    !updated.isBefore(created) &&
    terminal == (cancelled != null) &&
    (cancelled == null || cancelled == updated);
List<T> _rows<T>(Object? value, T Function(Map<String, dynamic>) decode) {
  if (value is! List<Object?>) {
    throw const FormatException('Invalid dispatch collection.');
  }
  return value.map((row) => decode(row as Map<String, dynamic>)).toList();
}
