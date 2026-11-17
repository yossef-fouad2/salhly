import 'dart:async';

import 'package:fpdart/fpdart.dart';
import 'package:salahly/src/data/models/maintenance.dart';
import 'package:salahly/src/data/repositories/demo_auth_repository.dart';
import 'package:salahly/src/data/repositories/maintenance_repository.dart';
import 'package:salahly/src/utils/failure.dart';
import 'package:salahly/src/utils/typedefs.dart';

const maintenanceUiCustomer = 'demo-customer';
const maintenanceUiProvider = 'demo-provider';
const maintenanceUiApplianceId = '11111111-1111-4111-8111-111111111111';
const maintenanceUiCardId = '22222222-2222-4222-8222-222222222222';
final maintenanceUiNow = DateTime.now().toUtc();

CustomerAppliance maintenanceUiAppliance({
  String label = 'Synthetic kitchen washer',
  DateTime? installedOn,
  DateTime? lastServicedOn,
  int revision = 1,
}) => CustomerAppliance(
  id: maintenanceUiApplianceId,
  customerId: maintenanceUiCustomer,
  type: ApplianceType.washingMachine,
  label: label,
  installedOn: installedOn,
  lastServicedOn: lastServicedOn,
  revision: revision,
  createdAt: maintenanceUiNow.subtract(const Duration(days: 4)),
  updatedAt: maintenanceUiNow,
);

ProviderRateCard maintenanceUiCard({
  String id = maintenanceUiCardId,
  bool published = false,
  bool active = true,
  bool expired = false,
  bool sample = false,
  int feeMinor = 12550,
}) {
  final created = maintenanceUiNow.subtract(const Duration(days: 40));
  final publishedAt = maintenanceUiNow.subtract(
    Duration(days: expired ? 35 : 1),
  );
  final version = published
      ? ProviderRateVersion(
          id: newMaintenanceId(),
          cardId: id,
          providerId: maintenanceUiProvider,
          type: ApplianceType.washingMachine,
          city: 'Cairo',
          inspectionFeeMinor: feeMinor,
          inclusions: 'Synthetic inspection and written findings.',
          exclusions: 'Synthetic parts and repair labour are separate.',
          scopeRates: const [],
          revision: 2,
          publishedAt: publishedAt,
          validUntil: publishedAt.add(const Duration(days: 30)),
          sourceKind: sample ? 'demo_sample' : 'provider_declared',
        )
      : null;
  return ProviderRateCard(
    id: id,
    providerId: maintenanceUiProvider,
    type: ApplianceType.washingMachine,
    city: 'Cairo',
    inspectionFeeMinor: feeMinor,
    inclusions: 'Synthetic inspection and written findings.',
    exclusions: 'Synthetic parts and repair labour are separate.',
    scopeRates: const [],
    revision: published ? (active ? 2 : 3) : 1,
    isActive: published && active,
    createdAt: created,
    updatedAt: published && active ? publishedAt : maintenanceUiNow,
    publishedVersion: version,
  );
}

class MaintenanceUiRepository extends MaintenanceRepository {
  MaintenanceUiRepository(DemoAuthRepository auth) : super(null, auth: auth);

  bool demoMode = false;
  @override
  bool get isDemo => demoMode;

  List<CustomerAppliance> items = [];
  List<MaintenanceCategory> categories = [
    for (final type in ApplianceType.values)
      MaintenanceCategory(
        type: type,
        categoryId: 'demo-${type.categorySlug}',
        scopes: type.scopes,
      ),
  ];
  bool eligible = true;
  List<ApplianceType> eligibleTypes = ApplianceType.values;
  List<String> areas = ['Cairo', 'Giza'];
  List<ProviderRateCard> cards = [];
  Failure? readFailure;
  Failure? catalogFailure;
  Failure? applianceSaveFailure;
  Failure? rateSaveFailure;
  Failure? publishFailure;
  Failure? withdrawFailure;
  Failure? retryFailure;
  Completer<Either<Failure, CustomerAppliance>>? pendingApplianceSave;
  Completer<Either<Failure, ProviderRateCard>>? pendingRateSave;
  Completer<Either<Failure, List<CustomerAppliance>>>? pendingApplianceRead;
  Completer<Either<Failure, ProviderRateProfile>>? pendingProfileRead;
  int applianceLoads = 0;
  int profileLoads = 0;
  int catalogLoads = 0;
  int? publishedDays;
  final applianceDrafts = <ApplianceDraft>[];
  final rateDrafts = <ProviderRateDraft>[];
  final archives = <CustomerAppliance>[];
  final publications = <ProviderRateCard>[];
  final withdrawals = <ProviderRateCard>[];
  final retryActions = <Object?>[];
  bool storedPending = false;
  Object? retainedAction;
  void Function()? _reconcile;

  ProviderRateProfile get profile => ProviderRateProfile(
    providerId: maintenanceUiProvider,
    canPublish: eligible,
    eligibleTypes: eligibleTypes,
    serviceAreas: areas,
    cards: cards,
  );

  @override
  FutureEither<List<MaintenanceCategory>> catalog({
    required String userId,
  }) async {
    catalogLoads++;
    return catalogFailure == null ? right(categories) : left(catalogFailure!);
  }

  @override
  FutureEither<List<CustomerAppliance>> appliances({
    required String userId,
  }) async {
    applianceLoads++;
    if (pendingApplianceRead != null) return pendingApplianceRead!.future;
    if (readFailure != null) return left(readFailure!);
    return right(items.where((item) => item.archivedAt == null).toList());
  }

  @override
  FutureEither<ProviderRateProfile> rateProfile({
    required String userId,
  }) async {
    profileLoads++;
    if (pendingProfileRead != null) return pendingProfileRead!.future;
    return readFailure == null ? right(profile) : left(readFailure!);
  }

  CustomerAppliance saveApplianceResult(ApplianceDraft draft) {
    final old = items.where((item) => item.id == draft.id).firstOrNull;
    final result = CustomerAppliance(
      id: draft.id,
      customerId: maintenanceUiCustomer,
      type: draft.type,
      label: draft.label.trim(),
      brand: draft.brand.trim().isEmpty ? null : draft.brand.trim(),
      model: draft.model.trim().isEmpty ? null : draft.model.trim(),
      installedOn: draft.installedOn,
      lastServicedOn: draft.lastServicedOn,
      revision: draft.expectedRevision + 1,
      createdAt: old?.createdAt ?? maintenanceUiNow,
      updatedAt: maintenanceUiNow,
    );
    items = [
      for (final item in items)
        if (item.id != result.id) item,
      result,
    ];
    return result;
  }

  void retainAppliance(ApplianceDraft draft) {
    storedPending = true;
    retainedAction = draft;
    _reconcile = () => saveApplianceResult(draft);
  }

  @override
  FutureEither<CustomerAppliance> saveAppliance(
    ApplianceDraft draft, {
    required String userId,
  }) async {
    applianceDrafts.add(draft);
    if (pendingApplianceSave != null) return pendingApplianceSave!.future;
    if (applianceSaveFailure != null) {
      if (applianceSaveFailure!.message == 'maintenance.errors.uncertain') {
        retainAppliance(draft);
      }
      return left(applianceSaveFailure!);
    }
    return right(saveApplianceResult(draft));
  }

  @override
  FutureEither<CustomerAppliance> archiveAppliance(
    CustomerAppliance appliance, {
    required String userId,
  }) async {
    archives.add(appliance);
    final result = CustomerAppliance.fromJson({
      ...appliance.toJson(),
      'revision': appliance.revision + 1,
      'updated_at': maintenanceUiNow.toIso8601String(),
      'archived_at': maintenanceUiNow.toIso8601String(),
    });
    items = [
      for (final item in items)
        if (item.id != result.id) item,
      result,
    ];
    return right(result);
  }

  void _replaceCard(ProviderRateCard card) {
    cards = [
      for (final previous in cards)
        if (previous.id != card.id) previous,
      card,
    ];
  }

  ProviderRateCard saveRateResult(ProviderRateDraft draft) {
    final old = cards.where((card) => card.id == draft.id).firstOrNull;
    final result = ProviderRateCard(
      id: draft.id,
      providerId: maintenanceUiProvider,
      type: draft.type,
      city: draft.city,
      inspectionFeeMinor: draft.inspectionFeeMinor!,
      inclusions: draft.inclusions.trim(),
      exclusions: draft.exclusions.trim(),
      scopeRates: draft.parsedRates,
      revision: draft.expectedRevision + 1,
      isActive: old?.isActive ?? false,
      createdAt: old?.createdAt ?? maintenanceUiNow,
      updatedAt: maintenanceUiNow,
      publishedVersion: old?.publishedVersion,
    );
    _replaceCard(result);
    return result;
  }

  @override
  FutureEither<ProviderRateCard> saveRateCard(
    ProviderRateDraft draft, {
    required String userId,
  }) async {
    rateDrafts.add(draft);
    if (pendingRateSave != null) return pendingRateSave!.future;
    if (rateSaveFailure != null) {
      if (rateSaveFailure!.message == 'maintenance.errors.uncertain') {
        storedPending = true;
        retainedAction = draft;
        _reconcile = () => saveRateResult(draft);
      }
      return left(rateSaveFailure!);
    }
    return right(saveRateResult(draft));
  }

  ProviderRateCard _publishResult(ProviderRateCard card, int validDays) {
    final version = ProviderRateVersion(
      id: newMaintenanceId(),
      cardId: card.id,
      providerId: card.providerId,
      type: card.type,
      city: card.city,
      inspectionFeeMinor: card.inspectionFeeMinor,
      inclusions: card.inclusions,
      exclusions: card.exclusions,
      scopeRates: card.scopeRates,
      revision: card.revision + 1,
      publishedAt: maintenanceUiNow,
      validUntil: maintenanceUiNow.add(Duration(days: validDays)),
      sourceKind: isDemo ? 'demo_sample' : 'provider_declared',
    );
    final result = ProviderRateCard.fromJson({
      ...card.toJson(),
      'revision': card.revision + 1,
      'updated_at': maintenanceUiNow.toIso8601String(),
      'is_active': true,
      'published_version': version.toJson(),
    });
    _replaceCard(result);
    return result;
  }

  @override
  FutureEither<ProviderRateCard> publishRateCard(
    ProviderRateCard card, {
    required String userId,
    int validDays = 30,
  }) async {
    publications.add(card);
    publishedDays = validDays;
    if (publishFailure != null) {
      if (publishFailure!.message == 'maintenance.errors.uncertain') {
        storedPending = true;
        retainedAction = card;
        _reconcile = () => _publishResult(card, validDays);
      }
      return left(publishFailure!);
    }
    return right(_publishResult(card, validDays));
  }

  ProviderRateCard _withdrawResult(ProviderRateCard card) {
    final result = ProviderRateCard.fromJson({
      ...card.toJson(),
      'revision': card.revision + 1,
      'updated_at': maintenanceUiNow.toIso8601String(),
      'is_active': false,
    });
    _replaceCard(result);
    return result;
  }

  @override
  FutureEither<ProviderRateCard> withdrawRateCard(
    ProviderRateCard card, {
    required String userId,
  }) async {
    withdrawals.add(card);
    if (withdrawFailure != null) {
      if (withdrawFailure!.message == 'maintenance.errors.uncertain') {
        storedPending = true;
        retainedAction = card;
        _reconcile = () => _withdrawResult(card);
      }
      return left(withdrawFailure!);
    }
    return right(_withdrawResult(card));
  }

  @override
  bool hasPendingMutation({required String userId}) => storedPending;

  @override
  FutureEither<void> retryPending({required String userId}) async {
    retryActions.add(retainedAction);
    if (retryFailure != null) {
      if (retryFailure!.message == 'maintenance.errors.conflict') {
        storedPending = false;
        _reconcile = null;
      }
      return left(retryFailure!);
    }
    _reconcile?.call();
    _reconcile = null;
    storedPending = false;
    return right(null);
  }
}
