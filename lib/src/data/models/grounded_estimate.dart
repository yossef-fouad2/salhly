import 'package:equatable/equatable.dart';

import 'maintenance.dart';

class EstimateInput extends Equatable {
  EstimateInput({
    required this.categoryId,
    required this.type,
    required String city,
    required this.scope,
  }) : city = city.trim();
  final String categoryId;
  final ApplianceType type;
  final String city;
  final RepairScope scope;
  bool get valid =>
      categoryId.isNotEmpty &&
      categoryId.length <= 100 &&
      categoryId == categoryId.trim() &&
      city.runes.length >= 2 &&
      city.runes.length <= 100 &&
      scope.applianceType == type;
  Map<String, Object> toParams() => {
    'p_category_id': categoryId,
    'p_appliance_type': type.wireName,
    'p_city': city,
    'p_scope_code': scope.wireName,
  };
  @override
  List<Object> get props => [categoryId, type, city, scope];
}

class EstimateSource extends Equatable {
  const EstimateSource({required this.providerName, required this.version});
  final String providerName;
  final ProviderRateVersion version;
  factory EstimateSource.fromJson(Map<String, dynamic> json) => EstimateSource(
    providerName: json['provider_name'] as String,
    version: ProviderRateVersion.fromJson(
      json['version'] as Map<String, dynamic>,
    ),
  );
  @override
  List<Object> get props => [providerName, version];
}

class GroundedEstimate extends Equatable {
  GroundedEstimate({
    required this.input,
    required this.calculatedAt,
    required List<EstimateSource> sources,
  }) : sources = List.unmodifiable(sources) {
    if (!input.valid ||
        sources.any(
          (source) =>
              source.providerName.trim().isEmpty ||
              source.providerName.length > 200 ||
              source.version.type != input.type ||
              source.version.city.trim().toLowerCase() !=
                  input.city.toLowerCase() ||
              !source.version.validAt(calculatedAt) ||
              source.version.scopeRates.length != 1 ||
              source.version.scopeRates.single.scope != input.scope ||
              !source.version.scopeRates.single.valid,
        ) ||
        sources.map((s) => s.version.providerId).toSet().length !=
            sources.length) {
      throw const FormatException('Invalid estimate sources.');
    }
  }
  final EstimateInput input;
  final DateTime calculatedAt;
  final List<EstimateSource> sources;
  // The envelope compares alternatives for ONE confirmed scope, never sums them.
  int? get minAmountMinor => sources.isEmpty
      ? null
      : sources
            .map((s) => s.version.scopeRates.single.minAmountMinor)
            .reduce((a, b) => a < b ? a : b);
  int? get maxAmountMinor => sources.isEmpty
      ? null
      : sources
            .map((s) => s.version.scopeRates.single.maxAmountMinor)
            .reduce((a, b) => a > b ? a : b);

  int? get averageAmountMinor {
    final count = sources.length;
    if (count == 0) return null;
    var endpointSum = 0;
    for (final source in sources) {
      final rate = source.version.scopeRates.single;
      endpointSum += rate.minAmountMinor + rate.maxAmountMinor;
    }
    // Keep the half-minor-unit midpoints exact until the final half-up division.
    return (endpointSum + count) ~/ (2 * count);
  }

  factory GroundedEstimate.fromJson(
    Map<String, dynamic> json,
    EstimateInput input,
  ) {
    final received = EstimateInput(
      categoryId: json['category_id'] as String,
      type: ApplianceType.parse(json['appliance_type'] as String),
      city: json['city'] as String,
      scope: RepairScope.parse(json['scope_code'] as String),
    );
    final stamp = json['calculated_at'] as String;
    if (received != input ||
        !RegExp(r'(Z|[+-]\d{2}:\d{2})$').hasMatch(stamp) ||
        json['currency'] != 'EGP') {
      throw const FormatException('Unexpected estimate input.');
    }
    final result = GroundedEstimate(
      input: input,
      calculatedAt: DateTime.parse(stamp).toUtc(),
      sources: (json['sources'] as List<Object?>)
          .map((row) => EstimateSource.fromJson(row as Map<String, dynamic>))
          .toList(),
    );
    if ((json['min_amount_minor'] != null &&
            json['min_amount_minor'] is! int) ||
        (json['max_amount_minor'] != null &&
            json['max_amount_minor'] is! int) ||
        json['min_amount_minor'] != result.minAmountMinor ||
        json['max_amount_minor'] != result.maxAmountMinor) {
      throw const FormatException('Invalid estimate range.');
    }
    return result;
  }
  @override
  List<Object> get props => [input, calculatedAt, sources];
}
