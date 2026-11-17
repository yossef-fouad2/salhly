import 'package:equatable/equatable.dart';

import 'marketplace.dart';
import 'service_request.dart';

enum ApplianceType {
  washingMachine('washing_machine', 'appliance_repair'),
  airConditioner('air_conditioner', 'air_conditioning');

  const ApplianceType(this.wireName, this.categorySlug);
  final String wireName;
  final String categorySlug;
  String get labelKey => 'maintenance.types.$wireName';
  List<RepairScope> get scopes =>
      RepairScope.values.where((scope) => scope.applianceType == this).toList();
  static ApplianceType parse(String value) =>
      values.singleWhere((type) => type.wireName == value);
}

enum RepairScope {
  washingMachineDrainService(
    'washing_machine_drain_service',
    ApplianceType.washingMachine,
  ),
  washingMachinePumpReplacement(
    'washing_machine_pump_replacement',
    ApplianceType.washingMachine,
  ),
  airConditionerCleaning(
    'air_conditioner_cleaning',
    ApplianceType.airConditioner,
  ),
  airConditionerFanRepair(
    'air_conditioner_fan_repair',
    ApplianceType.airConditioner,
  );

  const RepairScope(this.wireName, this.applianceType);
  final String wireName;
  final ApplianceType applianceType;
  String get labelKey => 'maintenance.scopes.$wireName';
  static RepairScope parse(String value) =>
      values.singleWhere((scope) => scope.wireName == value);
}

// Reuse the application's cryptographically random, validated v4 identifiers.
String newMaintenanceId() => ServiceRequestDraft.create().id;
const maintenanceMaxRevision = 2147483647;
const maintenanceCollectionLimit = 50;

String maintenanceDateText(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

DateTime parseMaintenanceDate(String value) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
    throw const FormatException('Invalid maintenance date.');
  }
  final date = DateTime.parse('${value}T00:00:00Z');
  if (maintenanceDateText(date) != value || date.year < 1900) {
    throw const FormatException('Invalid maintenance date.');
  }
  return date;
}

String maintenanceMoneyText(int minor) =>
    '${minor ~/ 100}.${(minor % 100).toString().padLeft(2, '0')}';

int? parseMaintenanceMoney(String value) =>
    QuoteDraft(requestId: '', amount: value).amountMinor;

bool _text(String value, int min, int max) =>
    value == value.trim() &&
    value.runes.length >= min &&
    value.runes.length <= max;
bool _revision(int value) => value >= 1 && value <= maintenanceMaxRevision;
bool _money(int value) => value > 0 && value <= QuoteDraft.maxAmountMinor;
String? _optional(String value) => value.trim().isEmpty ? null : value.trim();
DateTime _stamp(Object? value) {
  if (value is! String ||
      !RegExp(r'(Z|[+-]\d{2}:\d{2})$', caseSensitive: false).hasMatch(value)) {
    throw const FormatException('Invalid maintenance timestamp.');
  }
  return DateTime.parse(value).toUtc();
}

class MaintenanceCategory extends Equatable {
  MaintenanceCategory({
    required this.type,
    required this.categoryId,
    required List<RepairScope> scopes,
  }) : scopes = List.unmodifiable(scopes);
  final ApplianceType type;
  final String categoryId;
  final List<RepairScope> scopes;

  factory MaintenanceCategory.fromJson(Map<String, dynamic> json) {
    final result = MaintenanceCategory(
      type: ApplianceType.parse(json['appliance_type'] as String),
      categoryId: json['category_id'] as String,
      scopes: (json['scope_codes'] as List<Object?>)
          .map((code) => RepairScope.parse(code as String))
          .toList(),
    );
    if (result.categoryId.isEmpty ||
        result.scopes.toSet().length != result.scopes.length ||
        result.scopes.any((scope) => scope.applianceType != result.type)) {
      throw const FormatException('Invalid maintenance catalog.');
    }
    return result;
  }
  @override
  List<Object> get props => [type, categoryId, scopes];
}

class CustomerAppliance extends Equatable {
  const CustomerAppliance({
    required this.id,
    required this.customerId,
    required this.type,
    required this.label,
    required this.revision,
    required this.createdAt,
    required this.updatedAt,
    this.brand,
    this.model,
    this.installedOn,
    this.lastServicedOn,
    this.archivedAt,
  });
  final String id;
  final String customerId;
  final ApplianceType type;
  final String label;
  final String? brand;
  final String? model;
  final DateTime? installedOn;
  final DateTime? lastServicedOn;
  final int revision;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? archivedAt;

  factory CustomerAppliance.fromJson(Map<String, dynamic> json) {
    final value = CustomerAppliance(
      id: json['id'] as String,
      customerId: json['customer_id'] as String,
      type: ApplianceType.parse(json['appliance_type'] as String),
      label: json['label'] as String,
      brand: json['brand'] as String?,
      model: json['model'] as String?,
      installedOn: json['installed_on'] == null
          ? null
          : parseMaintenanceDate(json['installed_on'] as String),
      lastServicedOn: json['last_serviced_on'] == null
          ? null
          : parseMaintenanceDate(json['last_serviced_on'] as String),
      revision: json['revision'] as int,
      createdAt: _stamp(json['created_at']),
      updatedAt: _stamp(json['updated_at']),
      archivedAt: json['archived_at'] == null
          ? null
          : _stamp(json['archived_at']),
    );
    if (!ServiceRequestDraft.validId(value.id) ||
        value.customerId.isEmpty ||
        !_text(value.label, 2, 80) ||
        (value.brand != null && !_text(value.brand!, 1, 80)) ||
        (value.model != null && !_text(value.model!, 1, 80)) ||
        !_revision(value.revision) ||
        value.updatedAt.isBefore(value.createdAt) ||
        (value.archivedAt != null && value.archivedAt != value.updatedAt) ||
        (value.installedOn != null &&
            value.lastServicedOn != null &&
            value.lastServicedOn!.isBefore(value.installedOn!))) {
      throw const FormatException('Invalid appliance.');
    }
    return value;
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'customer_id': customerId,
    'appliance_type': type.wireName,
    'label': label,
    'brand': brand,
    'model': model,
    'installed_on': installedOn == null
        ? null
        : maintenanceDateText(installedOn!),
    'last_serviced_on': lastServicedOn == null
        ? null
        : maintenanceDateText(lastServicedOn!),
    'revision': revision,
    'created_at': createdAt.toIso8601String(),
    'updated_at': updatedAt.toIso8601String(),
    'archived_at': archivedAt?.toIso8601String(),
  };
  @override
  bool get stringify => false;
  @override
  List<Object?> get props => [
    id,
    customerId,
    type,
    label,
    brand,
    model,
    installedOn,
    lastServicedOn,
    revision,
    createdAt,
    updatedAt,
    archivedAt,
  ];
}

class ApplianceDraft extends Equatable {
  const ApplianceDraft({
    required this.id,
    this.type = ApplianceType.washingMachine,
    this.label = '',
    this.brand = '',
    this.model = '',
    this.installedOn,
    this.lastServicedOn,
    this.expectedRevision = 0,
  });
  factory ApplianceDraft.create() => ApplianceDraft(id: newMaintenanceId());
  factory ApplianceDraft.fromAppliance(CustomerAppliance appliance) =>
      ApplianceDraft(
        id: appliance.id,
        type: appliance.type,
        label: appliance.label,
        brand: appliance.brand ?? '',
        model: appliance.model ?? '',
        installedOn: appliance.installedOn,
        lastServicedOn: appliance.lastServicedOn,
        expectedRevision: appliance.revision,
      );
  final String id;
  final ApplianceType type;
  final String label;
  final String brand;
  final String model;
  final DateTime? installedOn;
  final DateTime? lastServicedOn;
  final int expectedRevision;

  String? validate({DateTime? now}) {
    if (!ServiceRequestDraft.validId(id) ||
        expectedRevision < 0 ||
        expectedRevision >= maintenanceMaxRevision) {
      return 'maintenance.errors.invalid';
    }
    if (!_text(label.trim(), 2, 80) ||
        !_text(brand.trim(), 0, 80) ||
        !_text(model.trim(), 0, 80)) {
      return 'maintenance.errors.appliance';
    }
    final today = maintenanceDateText((now ?? DateTime.now()).toUtc());
    for (final date in [installedOn, lastServicedOn]) {
      if (date != null &&
          (date.year < 1900 ||
              maintenanceDateText(date).compareTo(today) > 0)) {
        return 'maintenance.errors.date';
      }
    }
    if (installedOn != null &&
        lastServicedOn != null &&
        maintenanceDateText(lastServicedOn!)
                .compareTo(maintenanceDateText(installedOn!)) <
            0) {
      return 'maintenance.errors.date';
    }
    return null;
  }

  Map<String, Object?> toParams(String operationId) => {
    'p_id': id,
    'p_operation_id': operationId,
    'p_expected_revision': expectedRevision,
    'p_appliance_type': type.wireName,
    'p_label': label.trim(),
    'p_brand': _optional(brand),
    'p_model': _optional(model),
    'p_installed_on': installedOn == null
        ? null
        : maintenanceDateText(installedOn!),
    'p_last_serviced_on': lastServicedOn == null
        ? null
        : maintenanceDateText(lastServicedOn!),
  };
  static const _unchanged = Object();
  ApplianceDraft copyWith({
    ApplianceType? type,
    String? label,
    String? brand,
    String? model,
    Object? installedOn = _unchanged,
    Object? lastServicedOn = _unchanged,
  }) => ApplianceDraft(
    id: id,
    type: type ?? this.type,
    label: label ?? this.label,
    brand: brand ?? this.brand,
    model: model ?? this.model,
    installedOn: identical(installedOn, _unchanged)
        ? this.installedOn
        : installedOn as DateTime?,
    lastServicedOn: identical(lastServicedOn, _unchanged)
        ? this.lastServicedOn
        : lastServicedOn as DateTime?,
    expectedRevision: expectedRevision,
  );
  @override
  bool get stringify => false;
  @override
  List<Object?> get props => [
    id,
    type,
    label,
    brand,
    model,
    installedOn,
    lastServicedOn,
    expectedRevision,
  ];
}

class RepairScopeRate extends Equatable {
  const RepairScopeRate({
    required this.scope,
    required this.minAmountMinor,
    required this.maxAmountMinor,
  });
  final RepairScope scope;
  final int minAmountMinor;
  final int maxAmountMinor;
  bool get valid =>
      _money(minAmountMinor) &&
      _money(maxAmountMinor) &&
      minAmountMinor <= maxAmountMinor;
  factory RepairScopeRate.fromJson(Map<String, dynamic> json) {
    final result = RepairScopeRate(
      scope: RepairScope.parse(json['scope_code'] as String),
      minAmountMinor: json['min_amount_minor'] as int,
      maxAmountMinor: json['max_amount_minor'] as int,
    );
    if (!result.valid) throw const FormatException('Invalid scope rate.');
    return result;
  }
  Map<String, Object> toJson() => {
    'scope_code': scope.wireName,
    'min_amount_minor': minAmountMinor,
    'max_amount_minor': maxAmountMinor,
  };
  @override
  List<Object> get props => [scope, minAmountMinor, maxAmountMinor];
}

List<RepairScopeRate> _rates(Object? json) => (json as List<Object?>)
    .map((row) => RepairScopeRate.fromJson(row as Map<String, dynamic>))
    .toList();
bool _validRates(ApplianceType type, List<RepairScopeRate> rates) =>
    rates.length <= type.scopes.length &&
    rates.map((rate) => rate.scope).toSet().length == rates.length &&
    rates.every((rate) => rate.valid && rate.scope.applianceType == type);

bool _sameRates(List<RepairScopeRate> left, List<RepairScopeRate> right) =>
    left.length == right.length && left.every(right.contains);

class ProviderRateVersion extends Equatable {
  ProviderRateVersion({
    required this.id,
    required this.cardId,
    required this.providerId,
    required this.type,
    required this.city,
    required this.inspectionFeeMinor,
    required this.inclusions,
    required this.exclusions,
    required List<RepairScopeRate> scopeRates,
    required this.revision,
    required this.publishedAt,
    required this.validUntil,
    required this.sourceKind,
    this.currency = QuoteDraft.currency,
  }) : scopeRates = List.unmodifiable(scopeRates);
  final String id;
  final String cardId;
  final String providerId;
  final ApplianceType type;
  final String city;
  final int inspectionFeeMinor;
  final String inclusions;
  final String exclusions;
  final List<RepairScopeRate> scopeRates;
  final String currency;
  final int revision;
  final DateTime publishedAt;
  final DateTime validUntil;
  final String sourceKind;
  bool get isSample => sourceKind == 'demo_sample';
  bool validAt(DateTime now) =>
      !now.isBefore(publishedAt) && now.isBefore(validUntil);

  factory ProviderRateVersion.fromJson(Map<String, dynamic> json) {
    final result = ProviderRateVersion(
      id: json['id'] as String,
      cardId: json['card_id'] as String,
      providerId: json['provider_id'] as String,
      type: ApplianceType.parse(json['appliance_type'] as String),
      city: json['city'] as String,
      inspectionFeeMinor: json['inspection_fee_minor'] as int,
      inclusions: json['inclusions'] as String,
      exclusions: json['exclusions'] as String,
      scopeRates: _rates(json['scope_rates']),
      currency: json['currency'] as String,
      revision: json['revision'] as int,
      publishedAt: _stamp(json['published_at']),
      validUntil: _stamp(json['valid_until']),
      sourceKind: json['source_kind'] as String,
    );
    if (!ServiceRequestDraft.validId(result.id) ||
        !ServiceRequestDraft.validId(result.cardId) ||
        result.providerId.isEmpty ||
        !_text(result.city, 2, 100) ||
        !_money(result.inspectionFeeMinor) ||
        !_text(result.inclusions, 10, 1000) ||
        !_text(result.exclusions, 0, 1000) ||
        !_validRates(result.type, result.scopeRates) ||
        result.currency != QuoteDraft.currency ||
        !_revision(result.revision) ||
        result.revision < 2 ||
        !result.validUntil.isAfter(result.publishedAt) ||
        !const {
          'provider_declared',
          'demo_sample',
        }.contains(result.sourceKind)) {
      throw const FormatException('Invalid published rates.');
    }
    return result;
  }
  Map<String, Object?> toJson() => {
    'id': id,
    'card_id': cardId,
    'provider_id': providerId,
    'appliance_type': type.wireName,
    'city': city,
    'inspection_fee_minor': inspectionFeeMinor,
    'inclusions': inclusions,
    'exclusions': exclusions,
    'scope_rates': scopeRates.map((rate) => rate.toJson()).toList(),
    'currency': currency,
    'revision': revision,
    'published_at': publishedAt.toIso8601String(),
    'valid_until': validUntil.toIso8601String(),
    'source_kind': sourceKind,
  };
  @override
  bool get stringify => false;
  @override
  List<Object> get props => [
    id,
    cardId,
    providerId,
    type,
    city,
    inspectionFeeMinor,
    inclusions,
    exclusions,
    scopeRates,
    currency,
    revision,
    publishedAt,
    validUntil,
    sourceKind,
  ];
}

class ProviderRateCard extends Equatable {
  ProviderRateCard({
    required this.id,
    required this.providerId,
    required this.type,
    required this.city,
    required this.inspectionFeeMinor,
    required this.inclusions,
    required this.exclusions,
    required List<RepairScopeRate> scopeRates,
    required this.revision,
    required this.isActive,
    required this.createdAt,
    required this.updatedAt,
    this.publishedVersion,
    this.currency = QuoteDraft.currency,
  }) : scopeRates = List.unmodifiable(scopeRates);
  final String id;
  final String providerId;
  final ApplianceType type;
  final String city;
  final int inspectionFeeMinor;
  final String inclusions;
  final String exclusions;
  final List<RepairScopeRate> scopeRates;
  final String currency;
  final int revision;
  final bool isActive;
  final DateTime createdAt;
  final DateTime updatedAt;
  final ProviderRateVersion? publishedVersion;
  bool get hasUnpublishedChanges {
    final published = publishedVersion;
    return published == null ||
        inspectionFeeMinor != published.inspectionFeeMinor ||
        inclusions != published.inclusions ||
        exclusions != published.exclusions ||
        !_sameRates(scopeRates, published.scopeRates);
  }

  factory ProviderRateCard.fromJson(Map<String, dynamic> json) {
    final result = ProviderRateCard(
      id: json['id'] as String,
      providerId: json['provider_id'] as String,
      type: ApplianceType.parse(json['appliance_type'] as String),
      city: json['city'] as String,
      inspectionFeeMinor: json['inspection_fee_minor'] as int,
      inclusions: json['inclusions'] as String,
      exclusions: json['exclusions'] as String,
      scopeRates: _rates(json['scope_rates']),
      currency: json['currency'] as String,
      revision: json['revision'] as int,
      isActive: json['is_active'] as bool,
      createdAt: _stamp(json['created_at']),
      updatedAt: _stamp(json['updated_at']),
      publishedVersion: json['published_version'] == null
          ? null
          : ProviderRateVersion.fromJson(
              json['published_version'] as Map<String, dynamic>,
            ),
    );
    final published = result.publishedVersion;
    if (!ServiceRequestDraft.validId(result.id) ||
        result.providerId.isEmpty ||
        !_text(result.city, 2, 100) ||
        !_money(result.inspectionFeeMinor) ||
        !_text(result.inclusions, 10, 1000) ||
        !_text(result.exclusions, 0, 1000) ||
        !_validRates(result.type, result.scopeRates) ||
        result.currency != QuoteDraft.currency ||
        !_revision(result.revision) ||
        result.updatedAt.isBefore(result.createdAt) ||
        (result.isActive && published == null) ||
        (published != null &&
            (published.cardId != result.id ||
                published.providerId != result.providerId ||
                published.type != result.type ||
                published.city != result.city ||
                published.revision > result.revision ||
                published.publishedAt.isBefore(result.createdAt) ||
                published.publishedAt.isAfter(result.updatedAt))) ||
        (published != null &&
            published.revision == result.revision &&
            (!result.isActive ||
                result.updatedAt != published.publishedAt ||
                result.inspectionFeeMinor != published.inspectionFeeMinor ||
                result.inclusions != published.inclusions ||
                result.exclusions != published.exclusions ||
                !_sameRates(result.scopeRates, published.scopeRates)))) {
      throw const FormatException('Invalid provider rate card.');
    }
    return result;
  }
  Map<String, Object?> toJson() => {
    'id': id,
    'provider_id': providerId,
    'appliance_type': type.wireName,
    'city': city,
    'inspection_fee_minor': inspectionFeeMinor,
    'inclusions': inclusions,
    'exclusions': exclusions,
    'scope_rates': scopeRates.map((rate) => rate.toJson()).toList(),
    'currency': currency,
    'revision': revision,
    'is_active': isActive,
    'created_at': createdAt.toIso8601String(),
    'updated_at': updatedAt.toIso8601String(),
    'published_version': publishedVersion?.toJson(),
  };
  @override
  bool get stringify => false;
  @override
  List<Object?> get props => [
    id,
    providerId,
    type,
    city,
    inspectionFeeMinor,
    inclusions,
    exclusions,
    scopeRates,
    currency,
    revision,
    isActive,
    createdAt,
    updatedAt,
    publishedVersion,
  ];
}

class ScopeRateDraft extends Equatable {
  const ScopeRateDraft({
    required this.scope,
    this.minimum = '',
    this.maximum = '',
  });
  final RepairScope scope;
  final String minimum;
  final String maximum;
  bool get isEmpty => minimum.trim().isEmpty && maximum.trim().isEmpty;
  RepairScopeRate? get parsed {
    final min = parseMaintenanceMoney(minimum);
    final max = parseMaintenanceMoney(maximum);
    return min == null || max == null || min > max
        ? null
        : RepairScopeRate(
            scope: scope,
            minAmountMinor: min,
            maxAmountMinor: max,
          );
  }

  ScopeRateDraft copyWith({String? minimum, String? maximum}) => ScopeRateDraft(
    scope: scope,
    minimum: minimum ?? this.minimum,
    maximum: maximum ?? this.maximum,
  );
  @override
  List<Object> get props => [scope, minimum, maximum];
}

class ProviderRateDraft extends Equatable {
  ProviderRateDraft({
    required this.id,
    this.type = ApplianceType.washingMachine,
    this.city = '',
    this.inspectionFee = '',
    this.inclusions = '',
    this.exclusions = '',
    this.expectedRevision = 0,
    this.wasActive = false,
    this.publishedVersion,
    List<ScopeRateDraft> scopeRates = const [],
  }) : scopeRates = List.unmodifiable(scopeRates);
  factory ProviderRateDraft.create({
    ApplianceType type = ApplianceType.washingMachine,
    String city = '',
  }) => ProviderRateDraft(id: newMaintenanceId(), type: type, city: city);
  factory ProviderRateDraft.fromCard(ProviderRateCard card) =>
      ProviderRateDraft(
        id: card.id,
        type: card.type,
        city: card.city,
        inspectionFee: maintenanceMoneyText(card.inspectionFeeMinor),
        inclusions: card.inclusions,
        exclusions: card.exclusions,
        expectedRevision: card.revision,
        wasActive: card.isActive,
        publishedVersion: card.publishedVersion,
        scopeRates: card.scopeRates
            .map(
              (rate) => ScopeRateDraft(
                scope: rate.scope,
                minimum: maintenanceMoneyText(rate.minAmountMinor),
                maximum: maintenanceMoneyText(rate.maxAmountMinor),
              ),
            )
            .toList(),
      );
  final String id;
  final ApplianceType type;
  final String city;
  final String inspectionFee;
  final String inclusions;
  final String exclusions;
  final int expectedRevision;
  final bool wasActive;
  final ProviderRateVersion? publishedVersion;
  final List<ScopeRateDraft> scopeRates;
  int? get inspectionFeeMinor => parseMaintenanceMoney(inspectionFee);
  List<RepairScopeRate> get parsedRates {
    final rates = scopeRates
        .where((rate) => !rate.isEmpty)
        .map((rate) => rate.parsed!)
        .toList();
    rates.sort(
      (left, right) => left.scope.wireName.compareTo(right.scope.wireName),
    );
    return List.unmodifiable(rates);
  }

  String? validate() {
    if (!ServiceRequestDraft.validId(id) ||
        expectedRevision < 0 ||
        expectedRevision >= maintenanceMaxRevision) {
      return 'maintenance.errors.invalid';
    }
    if (!_text(city.trim(), 2, 100)) return 'maintenance.errors.city';
    if (inspectionFeeMinor == null) return 'maintenance.errors.price';
    if (!_text(inclusions.trim(), 10, 1000) ||
        !_text(exclusions.trim(), 0, 1000)) {
      return 'maintenance.errors.inclusions';
    }
    if (scopeRates.length > type.scopes.length ||
        scopeRates.map((rate) => rate.scope).toSet().length !=
            scopeRates.length ||
        scopeRates.any(
          (rate) =>
              rate.scope.applianceType != type ||
              (!rate.isEmpty && rate.parsed == null),
        )) {
      return 'maintenance.errors.scope';
    }
    return null;
  }

  Map<String, Object?> toParams(String operationId) => {
    'p_id': id,
    'p_operation_id': operationId,
    'p_expected_revision': expectedRevision,
    'p_appliance_type': type.wireName,
    'p_city': city.trim(),
    'p_inspection_fee_minor': inspectionFeeMinor,
    'p_inclusions': inclusions.trim(),
    'p_exclusions': exclusions.trim(),
    'p_scope_rates': parsedRates.map((rate) => rate.toJson()).toList(),
  };
  ProviderRateDraft copyWith({
    ApplianceType? type,
    String? city,
    String? inspectionFee,
    String? inclusions,
    String? exclusions,
    List<ScopeRateDraft>? scopeRates,
  }) => ProviderRateDraft(
    id: id,
    type: type ?? this.type,
    city: city ?? this.city,
    inspectionFee: inspectionFee ?? this.inspectionFee,
    inclusions: inclusions ?? this.inclusions,
    exclusions: exclusions ?? this.exclusions,
    scopeRates: scopeRates ?? this.scopeRates,
    expectedRevision: expectedRevision,
    wasActive: wasActive,
    publishedVersion: publishedVersion,
  );
  @override
  bool get stringify => false;
  @override
  List<Object?> get props => [
    id,
    type,
    city,
    inspectionFee,
    inclusions,
    exclusions,
    scopeRates,
    expectedRevision,
    wasActive,
    publishedVersion,
  ];
}

class ProviderRateProfile extends Equatable {
  ProviderRateProfile({
    required this.providerId,
    required this.canPublish,
    required List<ApplianceType> eligibleTypes,
    required List<String> serviceAreas,
    required List<ProviderRateCard> cards,
  }) : eligibleTypes = List.unmodifiable(eligibleTypes),
       serviceAreas = List.unmodifiable(serviceAreas),
       cards = List.unmodifiable(cards);
  final String providerId;
  final bool canPublish;
  final List<ApplianceType> eligibleTypes;
  final List<String> serviceAreas;
  final List<ProviderRateCard> cards;
  factory ProviderRateProfile.fromJson(Map<String, dynamic> json) {
    final result = ProviderRateProfile(
      providerId: json['provider_id'] as String,
      canPublish: json['can_publish'] as bool,
      eligibleTypes: (json['eligible_types'] as List<Object?>)
          .map((value) => ApplianceType.parse(value as String))
          .toList(),
      serviceAreas: (json['service_areas'] as List<Object?>).cast<String>(),
      cards: (json['cards'] as List<Object?>)
          .map(
            (value) => ProviderRateCard.fromJson(value as Map<String, dynamic>),
          )
          .toList(),
    );
    if (result.providerId.isEmpty ||
        result.eligibleTypes.toSet().length != result.eligibleTypes.length ||
        result.serviceAreas.length > 10 ||
        result.serviceAreas.any((area) => !_text(area, 2, 100)) ||
        result.serviceAreas.map((area) => area.toLowerCase()).toSet().length !=
            result.serviceAreas.length ||
        result.cards.length > maintenanceCollectionLimit ||
        result.cards.map((card) => card.id).toSet().length !=
            result.cards.length ||
        result.cards.any((card) => card.providerId != result.providerId) ||
        (result.canPublish &&
            (result.eligibleTypes.isEmpty || result.serviceAreas.isEmpty))) {
      throw const FormatException('Invalid rate profile.');
    }
    return result;
  }
  @override
  bool get stringify => false;
  @override
  List<Object> get props => [
    providerId,
    canPublish,
    eligibleTypes,
    serviceAreas,
    cards,
  ];
}
