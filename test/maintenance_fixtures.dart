import 'dart:async';
import 'dart:io';

import 'package:salahly/src/data/models/maintenance.dart';

import 'marketplace_fixtures.dart' as market;
import 'matching_fixtures.dart' as shared;

export 'marketplace_fixtures.dart'
    show customer, customerId, id, otherCustomer, otherId, provider, providerId;
export 'matching_fixtures.dart'
    show Call, Reply, SessionAuth, failure, privateError, success;

const applianceId = '91100000-0000-4000-8000-000000000001';
const cardId = '91300000-0000-4000-8000-000000000001';
const versionId = '91400000-0000-4000-8000-000000000001';
const operationId = '91500000-0000-4000-8000-000000000001';
const washerCategoryId = market.categoryId;
const acCategoryId = '44444444-4444-4444-8444-444444444445';
const inclusions = 'Inspection and fault assessment only.';
const exclusions = 'Parts and repairs require a separate approved quote.';
final instant = DateTime.utc(2026, 11, 14, 12);

Map<String, dynamic> catalogJson() => {
  'types': [
    {
      'appliance_type': 'washing_machine',
      'category_id': washerCategoryId,
      'scope_codes': [
        'washing_machine_drain_service',
        'washing_machine_pump_replacement',
      ],
    },
    {
      'appliance_type': 'air_conditioner',
      'category_id': acCategoryId,
      'scope_codes': ['air_conditioner_cleaning', 'air_conditioner_fan_repair'],
    },
  ],
};

Map<String, dynamic> applianceJson({
  String id = applianceId,
  String customer = market.customerId,
  ApplianceType type = ApplianceType.washingMachine,
  String label = 'Kitchen washer',
  String? brand,
  String? model,
  String? installedOn,
  String? lastServicedOn,
  int revision = 1,
  DateTime? createdAt,
  DateTime? updatedAt,
  DateTime? archivedAt,
}) => {
  'id': id,
  'customer_id': customer,
  'appliance_type': type.wireName,
  'label': label,
  'brand': brand,
  'model': model,
  'installed_on': installedOn,
  'last_serviced_on': lastServicedOn,
  'revision': revision,
  'created_at': (createdAt ?? instant).toIso8601String(),
  'updated_at': (updatedAt ?? instant).toIso8601String(),
  'archived_at': archivedAt?.toIso8601String(),
};

ApplianceDraft applianceDraft({String id = applianceId, int revision = 0}) =>
    ApplianceDraft(id: id, label: 'Kitchen washer', expectedRevision: revision);

Map<String, dynamic> rateJson({
  RepairScope scope = RepairScope.washingMachineDrainService,
  int minimum = 25000,
  int maximum = 45000,
}) => {
  'scope_code': scope.wireName,
  'min_amount_minor': minimum,
  'max_amount_minor': maximum,
};

Map<String, dynamic> versionJson({
  String id = versionId,
  String card = cardId,
  String provider = market.providerId,
  ApplianceType type = ApplianceType.washingMachine,
  String city = 'Cairo',
  int fee = 20000,
  String included = inclusions,
  String excluded = exclusions,
  int revision = 2,
  DateTime? publishedAt,
  DateTime? validUntil,
  String sourceKind = 'provider_declared',
  List<Map<String, dynamic>>? rates,
}) => {
  'id': id,
  'card_id': card,
  'provider_id': provider,
  'appliance_type': type.wireName,
  'city': city,
  'inspection_fee_minor': fee,
  'inclusions': included,
  'exclusions': excluded,
  'scope_rates': rates ?? [rateJson(scope: type.scopes.first)],
  'currency': 'EGP',
  'revision': revision,
  'published_at': (publishedAt ?? instant).toIso8601String(),
  'valid_until': (validUntil ?? instant.add(const Duration(days: 30)))
      .toIso8601String(),
  'source_kind': sourceKind,
};

Map<String, dynamic> cardJson({
  String id = cardId,
  String provider = market.providerId,
  ApplianceType type = ApplianceType.washingMachine,
  String city = 'Cairo',
  int fee = 20000,
  String included = inclusions,
  String excluded = exclusions,
  int revision = 1,
  bool active = false,
  Map<String, dynamic>? published,
  DateTime? createdAt,
  DateTime? updatedAt,
  List<Map<String, dynamic>>? rates,
}) => {
  'id': id,
  'provider_id': provider,
  'appliance_type': type.wireName,
  'city': city,
  'inspection_fee_minor': fee,
  'inclusions': included,
  'exclusions': excluded,
  'scope_rates': rates ?? [rateJson(scope: type.scopes.first)],
  'currency': 'EGP',
  'revision': revision,
  'is_active': active,
  'created_at': (createdAt ?? instant).toIso8601String(),
  'updated_at': (updatedAt ?? instant).toIso8601String(),
  'published_version': published,
};

ProviderRateDraft rateDraft({String id = cardId, int revision = 0}) =>
    ProviderRateDraft(
      id: id,
      city: 'Cairo',
      inspectionFee: '200.00',
      inclusions: inclusions,
      exclusions: exclusions,
      expectedRevision: revision,
      scopeRates: const [
        ScopeRateDraft(
          scope: RepairScope.washingMachineDrainService,
          minimum: '250',
          maximum: '450',
        ),
      ],
    );

Map<String, dynamic> profileJson({
  String provider = market.providerId,
  bool canPublish = true,
  List<String> types = const ['washing_machine'],
  List<String> areas = const ['Cairo'],
  List<Map<String, dynamic>>? cards,
}) => {
  'provider_id': provider,
  'can_publish': canPublish,
  'eligible_types': types,
  'service_areas': areas,
  'cards': cards ?? [cardJson(provider: provider)],
};

// Reuse the public real-SDK server and auth fixtures, not SDK implementation APIs.
class MaintenanceBackend extends shared.LoopbackBackend {
  MaintenanceBackend(super.server) {
    intercept = (call) async {
      final intercepted = await overrideReply?.call(call);
      if (intercepted != null) return intercepted;
      for (final entry in responses.entries) {
        if (call.isRpc(entry.key)) return shared.Reply.json(entry.value);
      }
      return null;
    };
  }

  final responses = <String, Object?>{
    'get_maintenance_catalog': catalogJson(),
    'get_customer_appliances': {
      'items': [applianceJson()],
    },
    'save_customer_appliance': {'item': applianceJson()},
    'archive_customer_appliance': {
      'item': applianceJson(
        revision: 2,
        updatedAt: instant.add(const Duration(minutes: 1)),
        archivedAt: instant.add(const Duration(minutes: 1)),
      ),
    },
    'get_provider_rate_profile': profileJson(),
    'save_provider_rate_card': {'item': cardJson()},
    'publish_provider_rate_card': {
      'item': cardJson(revision: 2, active: true, published: versionJson()),
    },
    'withdraw_provider_rate_card': {
      'item': cardJson(revision: 3, published: versionJson()),
    },
  };
  FutureOr<shared.Reply?> Function(shared.Call)? overrideReply;

  static Future<MaintenanceBackend> start() async {
    final backend = MaintenanceBackend(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    await backend.setSession();
    return backend;
  }
}
