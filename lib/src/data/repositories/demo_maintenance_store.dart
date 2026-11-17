import 'dart:convert';

import '../../utils/failure.dart';
import '../models/maintenance.dart';
import 'demo_marketplace_store.dart';

/// Session-local, synthetic fixtures. Never used as a fallback for a live failure.
class DemoMaintenanceStore {
  DemoMaintenanceStore({required this.marketplace, DateTime? now}) {
    final timestamp = (now ?? marketplace.prototypeSeededAt ?? DateTime.now())
        .toUtc();
    for (final (index, provider) in sampleProviders.indexed) {
      final cardId =
          '91300000-0000-4000-8000-${(index + 1).toString().padLeft(12, '0')}';
      final versionId =
          '91400000-0000-4000-8000-${(index + 1).toString().padLeft(12, '0')}';
      final scopes =
          [
            for (final (scopeIndex, scope) in provider.type.scopes.indexed)
              RepairScopeRate(
                scope: scope,
                minAmountMinor: 25000 + scopeIndex * 30000 + index * 2500,
                maxAmountMinor: 45000 + scopeIndex * 50000 + index * 2500,
              ),
          ]..sort(
            (left, right) =>
                left.scope.wireName.compareTo(right.scope.wireName),
          );
      final published = ProviderRateVersion(
        id: versionId,
        cardId: cardId,
        providerId: provider.id,
        type: provider.type,
        city: 'Cairo',
        inspectionFeeMinor: 20000 + index * 2500,
        inclusions:
            'SYNTHETIC SAMPLE: inspection only. These are not market prices.',
        exclusions: 'Repair, parts and additional work require a separate approved quote.',
        scopeRates: scopes,
        revision: 2,
        publishedAt: timestamp,
        validUntil: timestamp.add(const Duration(days: 30)),
        sourceKind: 'demo_sample',
      );
      versions[published.id] = published;
      cards[cardId] = ProviderRateCard(
        id: cardId,
        providerId: provider.id,
        type: provider.type,
        city: 'Cairo',
        inspectionFeeMinor: published.inspectionFeeMinor,
        inclusions: published.inclusions,
        exclusions: published.exclusions,
        scopeRates: scopes,
        revision: 2,
        isActive: true,
        createdAt: timestamp,
        updatedAt: timestamp,
        publishedVersion: published,
      );
    }
    final prototypeTime = marketplace.prototypeSeededAt;
    if (prototypeTime != null) {
      final today = DateTime.utc(
        prototypeTime.year,
        prototypeTime.month,
        prototypeTime.day,
      );
      final createdAt = prototypeTime.subtract(const Duration(days: 60));
      final samples = [
        (
          type: ApplianceType.washingMachine,
          label: 'Sample kitchen washer',
          model: 'WM-8 Demo',
          installed: today.subtract(const Duration(days: 730)),
          serviced: today.subtract(const Duration(days: 120)),
        ),
        (
          type: ApplianceType.washingMachine,
          label: 'Sample utility-room washer',
          model: 'WM-6 Demo',
          installed: null,
          serviced: null,
        ),
        (
          type: ApplianceType.airConditioner,
          label: 'Sample living-room AC',
          model: 'AC-18 Demo',
          installed: today.subtract(const Duration(days: 1095)),
          serviced: today.subtract(const Duration(days: 180)),
        ),
        (
          type: ApplianceType.airConditioner,
          label: 'Sample bedroom AC',
          model: 'AC-12 Demo',
          installed: today.subtract(const Duration(days: 500)),
          serviced: today.subtract(const Duration(days: 10)),
        ),
      ];
      for (final (index, sample) in samples.indexed) {
        final id =
            '73500000-0000-4000-8000-${(index + 1).toString().padLeft(12, '0')}';
        appliances[id] = CustomerAppliance(
          id: id,
          customerId: DemoMarketplaceStore.sampleCustomerId,
          type: sample.type,
          label: sample.label,
          brand: 'Prototype (sample)',
          model: sample.model,
          installedOn: sample.installed,
          lastServicedOn: sample.serviced,
          revision: 1,
          createdAt: createdAt,
          updatedAt: prototypeTime.subtract(const Duration(minutes: 1)),
        );
      }
    }
  }

  static const sampleProviders = DemoMarketplaceStore.maintenanceProviders;

  // Contract fixtures only: no scheduler or real manufacturer guidance is implied.
  static const sampleRules = [
    (
      type: ApplianceType.washingMachine,
      code: 'sample_washer_check',
      intervalMonths: 6,
      sourceKind: 'demo_sample',
    ),
    (
      type: ApplianceType.airConditioner,
      code: 'sample_ac_check',
      intervalMonths: 3,
      sourceKind: 'demo_sample',
    ),
  ];

  static String categoryId(ApplianceType type) => switch (type) {
    ApplianceType.washingMachine => 'demo-appliance-repair',
    ApplianceType.airConditioner => 'demo-air-conditioning',
  };

  final DemoMarketplaceStore marketplace;
  final appliances = <String, CustomerAppliance>{};
  final cards = <String, ProviderRateCard>{};
  final versions = <String, ProviderRateVersion>{};
  final _operations = <String, ({String fingerprint, String result})>{};

  String _fingerprint(String rpc, Map<String, Object?> params) =>
      jsonEncode([rpc, params]);

  Map<String, dynamic>? operationResult(
    String userId,
    String rpc,
    Map<String, Object?> params,
  ) {
    final previous = _operations['$userId/${params['p_operation_id']}'];
    if (previous == null) return null;
    if (previous.fingerprint != _fingerprint(rpc, params)) {
      throw const ServerFailure('maintenance.errors.conflict');
    }
    return jsonDecode(previous.result) as Map<String, dynamic>;
  }

  Map<String, dynamic> commit(
    String userId,
    String rpc,
    Map<String, Object?> params,
    Map<String, Object?> Function() action,
  ) {
    final previous = operationResult(userId, rpc, params);
    if (previous != null) return previous;
    final result = jsonEncode(action());
    _operations['$userId/${params['p_operation_id']}'] = (
      fingerprint: _fingerprint(rpc, params),
      result: result,
    );
    return jsonDecode(result) as Map<String, dynamic>;
  }
}
