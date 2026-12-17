import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:fpdart/fpdart.dart';

import '../../data/models/maintenance.dart';
import '../../data/models/ai_diagnosis.dart';
import '../../data/models/grounded_estimate.dart';
import '../../data/models/repair_scope_matcher.dart';
import '../../data/models/service_category.dart';
import '../../data/models/service_request.dart';
import '../../data/repositories/catalog_repository.dart';
import '../../data/repositories/ai_diagnosis_repository.dart';
import '../../data/repositories/maintenance_repository.dart';
import '../../data/repositories/marketplace_repository.dart';
import '../../data/repositories/service_request_repository.dart';
import '../../services/request_photo_picker.dart';
import '../../services/request_location_service.dart';
import '../../utils/failure.dart';
import '../../data/models/user_model.dart';
import '../auth/bloc/session_bloc.dart';
import '../marketplace/marketplace_session.dart';

enum RequestFormOperation { idle, loading, picking, locating, submitting }

class ServiceRequestFormState extends Equatable {
  ServiceRequestFormState({
    required this.draft,
    this.categories = const [],
    this.catalogLoaded = false,
    this.appliances = const [],
    this.applianceCategories = const [],
    this.appliancesLoading = false,
    this.appliancesLoaded = false,
    this.applianceMessage,
    this.step = 0,
    this.operation = RequestFormOperation.idle,
    this.isDirty = false,
    this.outcomeUncertain = false,
    this.saved,
    this.submitted,
    this.errorMessage,
    this.locationMessage,
    this.photoAssessment,
    this.estimateRevision = 0,
    this.estimate,
    this.estimateLoading = false,
    this.estimateMessage,
    this.aiSuggestion,
    this.aiLoading = false,
    this.aiConsent = false,
    this.aiPhotoId,
    this.aiMessage,
    this.aiAppliedRevision = 0,
  });

  final ServiceRequestDraft draft;
  final List<ServiceCategory> categories;
  final bool catalogLoaded;
  final List<CustomerAppliance> appliances;
  final List<MaintenanceCategory> applianceCategories;
  final bool appliancesLoading;
  final bool appliancesLoaded;
  final String? applianceMessage;
  final int step;
  final RequestFormOperation operation;
  final bool isDirty;
  final bool outcomeUncertain;
  final ServiceRequest? saved;
  final ServiceRequest? submitted;
  final String? errorMessage;
  final String? locationMessage;
  // Null means no photo assessment; (scope: null) means the assessment abstained.
  final ({RepairScope? scope})? photoAssessment;
  final int estimateRevision;
  final GroundedEstimate? estimate;
  final bool estimateLoading;
  final String? estimateMessage;
  final AiDiagnosis? aiSuggestion;
  final bool aiLoading;
  final bool aiConsent;
  final String? aiPhotoId;
  final String? aiMessage;
  final int aiAppliedRevision;

  RequestPhotoInput? get aiPhoto =>
      draft.photos.where((photo) => photo.id == aiPhotoId).firstOrNull ??
      draft.photos.firstOrNull;

  bool get hasEstimateDescription =>
      draft.description.trim().runes.length >= 10 &&
      draft.description.runes.length <= 1000;
  bool get aiInputReady => aiPhoto != null && hasEstimateDescription;

  late final RepairScope? estimateScope = _matchScope();

  RepairScope? _matchScope() {
    if (!hasEstimateDescription) return null;
    final linked = selectedAppliance?.type;
    if (draft.applianceId != null && linked == null) return null;
    var textScope = matchRepairScope(draft.description, applianceType: linked);
    if (textScope == null &&
        linked == null &&
        categories.any(
          (c) =>
              c.isActive &&
              c.id == draft.categoryId &&
              c.slug == ApplianceType.airConditioner.categorySlug,
        )) {
      textScope = matchRepairScope(
        draft.description,
        applianceType: ApplianceType.airConditioner,
      );
    }
    final photo = photoAssessment;
    if (photo == null) return textScope;
    final scope = photo.scope;
    if (scope == null ||
        (linked != null && linked != scope.applianceType) ||
        conflictsWithRepairAppliance(draft.description, scope.applianceType)) {
      return null;
    }
    final reportedWork =
        textScope ??
        matchRepairScope(draft.description, applianceType: scope.applianceType);
    return reportedWork == null || reportedWork == scope ? scope : null;
  }

  bool get estimateFromPhoto =>
      photoAssessment?.scope != null && estimateScope != null;

  late final EstimateInput? estimateInput = _buildEstimateInput();

  EstimateInput? _buildEstimateInput() {
    final scope = estimateScope;
    if (scope == null) return null;
    final type = scope.applianceType;
    final category = categories
        .where((c) => c.isActive && c.slug == type.categorySlug)
        .firstOrNull;
    return category == null
        ? null
        : EstimateInput(
            categoryId: category.id,
            type: type,
            city: draft.city,
            scope: scope,
          );
  }

  bool get estimateCategoryMismatch {
    final input = estimateInput;
    return input != null &&
        draft.categoryId != null &&
        input.categoryId != draft.categoryId;
  }

  bool get _canPrice =>
      !outcomeUncertain &&
      saved == null &&
      submitted == null &&
      operation != RequestFormOperation.submitting;

  bool get isBusy => operation != RequestFormOperation.idle;
  bool get canEdit =>
      !isBusy && !outcomeUncertain && saved == null && submitted == null;
  bool get hasUnsavedChanges => isDirty || outcomeUncertain;

  CustomerAppliance? get selectedAppliance =>
      appliances.where((item) => item.id == draft.applianceId).firstOrNull;

  String? categoryForAppliance(CustomerAppliance appliance) =>
      applianceCategories
          .where(
            (item) =>
                item.type == appliance.type &&
                categories.any(
                  (category) =>
                      category.id == item.categoryId && category.isActive,
                ),
          )
          .firstOrNull
          ?.categoryId;

  List<CustomerAppliance> get applianceOptions =>
      appliances.where((item) => categoryForAppliance(item) != null).toList();

  static const _unchanged = Object();
  ServiceRequestFormState copyWith({
    ServiceRequestDraft? draft,
    List<ServiceCategory>? categories,
    bool? catalogLoaded,
    List<CustomerAppliance>? appliances,
    List<MaintenanceCategory>? applianceCategories,
    bool? appliancesLoading,
    bool? appliancesLoaded,
    Object? applianceMessage = _unchanged,
    int? step,
    RequestFormOperation? operation,
    bool? isDirty,
    bool? outcomeUncertain,
    ServiceRequest? saved,
    ServiceRequest? submitted,
    String? errorMessage,
    String? locationMessage,
    Object? photoAssessment = _unchanged,
    Object? estimate = _unchanged,
    bool? estimateLoading,
    Object? estimateMessage = _unchanged,
    Object? aiSuggestion = _unchanged,
    bool? aiLoading,
    bool? aiConsent,
    Object? aiPhotoId = _unchanged,
    Object? aiMessage = _unchanged,
    int? aiAppliedRevision,
  }) {
    final problemChanged =
        draft != null &&
        (draft.categoryId != this.draft.categoryId ||
            draft.applianceId != this.draft.applianceId ||
            draft.title != this.draft.title ||
            draft.description != this.draft.description ||
            !listEquals(draft.photos, this.draft.photos));
    final selectedPhotoChanged =
        !identical(aiPhotoId, _unchanged) && aiPhotoId != this.aiPhotoId;
    final nextPhoto = !identical(photoAssessment, _unchanged)
        ? photoAssessment as ({RepairScope? scope})?
        : problemChanged ||
              selectedPhotoChanged ||
              (aiConsent == false && this.aiConsent)
        ? null
        : this.photoAssessment;
    final changed =
        problemChanged ||
        selectedPhotoChanged ||
        nextPhoto != this.photoAssessment ||
        (draft != null && draft.city.trim() != this.draft.city.trim()) ||
        (categories != null && !listEquals(categories, this.categories)) ||
        (appliances != null &&
            (draft ?? this.draft).applianceId != null &&
            !listEquals(appliances, this.appliances)) ||
        (operation == RequestFormOperation.submitting &&
            this.operation != operation) ||
        (outcomeUncertain == true && !this.outcomeUncertain) ||
        saved != null ||
        submitted != null;
    return ServiceRequestFormState(
      draft: draft ?? this.draft,
      categories: categories ?? this.categories,
      catalogLoaded: catalogLoaded ?? this.catalogLoaded,
      appliances: appliances ?? this.appliances,
      applianceCategories: applianceCategories ?? this.applianceCategories,
      appliancesLoading: appliancesLoading ?? this.appliancesLoading,
      appliancesLoaded: appliancesLoaded ?? this.appliancesLoaded,
      applianceMessage: identical(applianceMessage, _unchanged)
          ? this.applianceMessage
          : applianceMessage as String?,
      step: step ?? this.step,
      operation: operation ?? this.operation,
      isDirty: isDirty ?? this.isDirty,
      outcomeUncertain: outcomeUncertain ?? this.outcomeUncertain,
      saved: saved ?? this.saved,
      submitted: submitted ?? this.submitted,
      errorMessage: errorMessage,
      locationMessage: locationMessage,
      photoAssessment: nextPhoto,
      estimateRevision: estimateRevision + (changed ? 1 : 0),
      estimate: changed
          ? null
          : identical(estimate, _unchanged)
          ? this.estimate
          : estimate as GroundedEstimate?,
      estimateLoading: changed
          ? false
          : estimateLoading ?? this.estimateLoading,
      estimateMessage: changed
          ? null
          : identical(estimateMessage, _unchanged)
          ? this.estimateMessage
          : estimateMessage as String?,
      aiSuggestion: problemChanged
          ? null
          : identical(aiSuggestion, _unchanged)
          ? this.aiSuggestion
          : aiSuggestion as AiDiagnosis?,
      aiLoading: problemChanged ? false : aiLoading ?? this.aiLoading,
      aiConsent: problemChanged ? false : aiConsent ?? this.aiConsent,
      aiPhotoId: identical(aiPhotoId, _unchanged)
          ? this.aiPhotoId
          : aiPhotoId as String?,
      aiMessage: identical(aiMessage, _unchanged)
          ? problemChanged
                ? null
                : this.aiMessage
          : aiMessage as String?,
      aiAppliedRevision: aiAppliedRevision ?? this.aiAppliedRevision,
    );
  }

  @override
  bool get stringify => false;

  @override
  List<Object?> get props => [
    draft,
    categories,
    catalogLoaded,
    appliances,
    applianceCategories,
    appliancesLoading,
    appliancesLoaded,
    applianceMessage,
    step,
    operation,
    isDirty,
    outcomeUncertain,
    saved,
    submitted,
    errorMessage,
    locationMessage,
    photoAssessment,
    estimateRevision,
    estimate,
    estimateLoading,
    estimateMessage,
    aiSuggestion,
    aiLoading,
    aiConsent,
    aiPhotoId,
    aiMessage,
    aiAppliedRevision,
  ];
}

/// A local draft until explicit submission; a stable ID makes retries safe.
class ServiceRequestFormCubit extends Cubit<ServiceRequestFormState> {
  ServiceRequestFormCubit({
    required this._userId,
    required this._repository,
    required this._catalog,
    required this._photoPicker,
    RequestLocationService? locationService,
    MarketplaceRepository? marketplaceRepository,
    SessionBloc? session,
    MaintenanceRepository? maintenanceRepository,
    this._aiRepository,
    String? initialCategoryId,
    this._initialApplianceId,
    String initialCity = '',
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now,
       _locationService = locationService ?? RequestLocationService.instance,
       _maintenance = maintenanceRepository,
       _marketplace = marketplaceRepository,
       super(
         ServiceRequestFormState(
           draft: ServiceRequestDraft.create(
             categoryId: initialCategoryId,
             city: initialCity,
           ),
         ),
       ) {
    if (session != null) {
      _session = MarketplaceSession(
        session: session,
        userId: _userId,
        role: UserRole.customer,
        onRevoked: () {
          if (!isClosed) {
            emit(
              ServiceRequestFormState(
                draft: ServiceRequestDraft.create(),
                outcomeUncertain: true,
              ),
            );
          }
        },
      );
    }
  }

  final String _userId;
  final ServiceRequestRepository _repository;
  final CatalogRepository _catalog;
  final RequestPhotoPicker _photoPicker;
  final RequestLocationService _locationService;
  final MaintenanceRepository? _maintenance;
  final MarketplaceRepository? _marketplace;
  final AiDiagnosisRepository? _aiRepository;
  bool get aiIsDemo => _aiRepository?.isDemo ?? true;
  MarketplaceSession? _session;
  final DateTime Function() _now;
  String? _initialApplianceId;
  bool _inventoryStarted = false;
  int _cityRevision = 0;
  int _addressRevision = 0;
  int _locationGeneration = 0;
  Timer? _estimateDebounce;
  int _aiGeneration = 0;

  @override
  void onChange(Change<ServiceRequestFormState> change) {
    final previous = change.currentState;
    final next = change.nextState;
    if (previous.draft.categoryId != next.draft.categoryId ||
        previous.draft.applianceId != next.draft.applianceId ||
        previous.draft.title != next.draft.title ||
        previous.draft.description != next.draft.description ||
        !listEquals(previous.draft.photos, next.draft.photos) ||
        previous.aiPhotoId != next.aiPhotoId ||
        previous.aiConsent != next.aiConsent ||
        previous.step != next.step) {
      _aiGeneration++;
    }
    if (previous.estimateRevision != next.estimateRevision ||
        previous._canPrice != next._canPrice) {
      _estimateDebounce?.cancel();
      if (_maintenance != null &&
          next._canPrice &&
          next.hasEstimateDescription &&
          (next.estimateInput?.valid ?? false)) {
        _estimateDebounce = Timer(
          const Duration(milliseconds: 400),
          () => unawaited(previewEstimate()),
        );
      }
    }
    super.onChange(change);
  }

  void selectAiPhoto(String id) {
    if (!state.canEdit ||
        !state.draft.photos.any((photo) => photo.id == id) ||
        state.aiPhoto?.id == id) {
      return;
    }
    emit(
      state.copyWith(
        aiPhotoId: id,
        aiSuggestion: null,
        aiLoading: false,
        aiConsent: false,
        aiMessage: null,
      ),
    );
  }

  void setAiConsent(bool value) {
    if (!state.canEdit) return;
    if (!value) return dismissAiSuggestion();
    if (state.aiLoading) return;
    emit(state.copyWith(aiConsent: value, aiMessage: null));
  }

  Future<void> analyzeProblem({required String locale}) async {
    if (isClosed ||
        _session?.active == false ||
        !state.canEdit ||
        state.step != 0 ||
        state.aiLoading ||
        _aiRepository == null) {
      return;
    }
    if (!state.aiInputReady || !state.aiConsent) {
      emit(
        state.copyWith(
          aiMessage: !state.aiConsent ? 'ai.errors.consent' : 'ai.errors.input',
        ),
      );
      return;
    }
    final generation = ++_aiGeneration;
    final photo = state.aiPhoto!;
    final description = state.draft.description;
    bool active() =>
        !isClosed &&
        _session?.active != false &&
        generation == _aiGeneration &&
        state.aiConsent &&
        !state.outcomeUncertain &&
        state.saved == null &&
        state.submitted == null &&
        state.step == 0 &&
        state.operation != RequestFormOperation.submitting;
    emit(
      state.copyWith(
        aiLoading: true,
        aiSuggestion: null,
        photoAssessment: null,
        aiMessage: null,
      ),
    );
    final result = await _aiRepository.analyze(
      userId: _userId,
      photo: photo,
      description: description,
      locale: locale,
      consent: true,
      isActive: active,
    );
    if (!active()) return;
    result.fold(
      (failure) => emit(
        state.copyWith(
          aiLoading: false,
          aiConsent: false,
          aiMessage: failure.message,
        ),
      ),
      (suggestion) {
        // V1 is already deployed: only infer from its factual draft, never its
        // questions, uncertainty notes, or a price mentioned by the model.
        final type = ApplianceType.values
            .where((t) => t.categorySlug == suggestion.categorySlug)
            .firstOrNull;
        final legacyScope =
            !suggestion.hasRepairScopeAssessment &&
                suggestion.confidence != AiConfidence.low &&
                type != null
            ? matchRepairScope(
                '${suggestion.title}. ${suggestion.description}',
                applianceType: type == ApplianceType.airConditioner
                    ? type
                    : state.selectedAppliance?.type,
              )
            : null;
        final claimed = suggestion.repairScope ?? legacyScope;
        final scope =
            suggestion.confidence != AiConfidence.low &&
                claimed?.applianceType == type
            ? claimed
            : null;
        emit(
          state.copyWith(
            aiLoading: false,
            aiSuggestion: suggestion,
            photoAssessment:
                suggestion.hasRepairScopeAssessment || scope != null
                ? (scope: scope)
                : null,
          ),
        );
      },
    );
  }

  void dismissAiSuggestion() {
    if (isClosed || !state.canEdit) return;
    _aiGeneration++;
    emit(
      state.copyWith(
        aiLoading: false,
        aiSuggestion: null,
        photoAssessment: null,
        aiConsent: false,
        aiMessage: null,
      ),
    );
  }

  void applyAiSuggestion() {
    final suggestion = state.aiSuggestion;
    if (!state.canEdit || state.aiLoading || suggestion == null) return;
    final category = state.categories
        .where((c) => c.isActive && c.slug == suggestion.categorySlug)
        .firstOrNull;
    final clearAppliance =
        category != null &&
        state.draft.applianceId != null &&
        (state.selectedAppliance == null ||
            state.categoryForAppliance(state.selectedAppliance!) !=
                category.id);
    _aiGeneration++;
    emit(
      state.copyWith(
        draft: state.draft.copyWith(
          title: suggestion.title,
          description: suggestion.description,
          categoryId: category?.id,
          clearAppliance: clearAppliance,
          consent: false,
        ),
        isDirty: true,
        aiSuggestion: null,
        photoAssessment: state.photoAssessment,
        aiLoading: false,
        aiConsent: false,
        aiMessage: 'ai.applied',
        aiAppliedRevision: state.aiAppliedRevision + 1,
        applianceMessage: clearAppliance ? 'requests.appliance_cleared' : null,
      ),
    );
  }

  Future<void> previewEstimate() async {
    _estimateDebounce?.cancel();
    final input = state.estimateInput;
    if (isClosed ||
        _session?.active == false ||
        !state._canPrice ||
        state.estimateLoading ||
        input == null ||
        !input.valid ||
        state.estimate?.input == input ||
        _maintenance == null) {
      return;
    }
    final revision = state.estimateRevision;
    emit(
      state.copyWith(
        estimateLoading: true,
        estimate: null,
        estimateMessage: null,
        errorMessage: state.errorMessage,
        locationMessage: state.locationMessage,
      ),
    );
    final result = await _maintenance.previewEstimate(input, userId: _userId);
    if (isClosed ||
        _session?.active == false ||
        state.estimateRevision != revision ||
        !state._canPrice ||
        state.estimateInput != input) {
      return;
    }
    result.fold(
      (failure) => emit(
        state.copyWith(
          estimateLoading: false,
          estimateMessage: failure.message,
          errorMessage: state.errorMessage,
          locationMessage: state.locationMessage,
        ),
      ),
      (value) => emit(
        state.copyWith(
          estimateLoading: false,
          estimate: value.input == input ? value : null,
          errorMessage: state.errorMessage,
          locationMessage: state.locationMessage,
          estimateMessage: value.input == input
              ? null
              : 'maintenance.errors.invalid',
        ),
      ),
    );
  }

  Future<void> load() async {
    if (isClosed || _session?.active == false || !state.canEdit) return;
    emit(state.copyWith(operation: RequestFormOperation.loading));
    final result = await _catalog.loadCategories();
    if (isClosed || _session?.active == false) return;
    result.fold((failure) => _fail(failure.message), (categories) {
      final available =
          state.draft.categoryId == null ||
          categories.any((category) => category.id == state.draft.categoryId);
      emit(
        state.copyWith(
          categories: List.unmodifiable(categories),
          catalogLoaded: true,
          draft: available
              ? state.draft
              : state.draft.copyWith(
                  clearCategory: true,
                  clearAppliance: true,
                  consent: false,
                ),
          operation: RequestFormOperation.idle,
          errorMessage: available ? null : 'requests.errors.category',
        ),
      );
      if (!_inventoryStarted && _maintenance != null) {
        _inventoryStarted = true;
        unawaited(loadAppliances());
      }
    });
  }

  Future<void> loadAppliances() async {
    if (isClosed ||
        _session?.active == false ||
        !state.canEdit ||
        state.appliancesLoading) {
      return;
    }
    final maintenance = _maintenance;
    if (maintenance == null) return;
    emit(
      state.copyWith(
        appliancesLoading: true,
        applianceMessage: null,
        errorMessage: state.errorMessage,
      ),
    );
    final inventory = await maintenance.appliances(userId: _userId);
    if (isClosed || _session?.active == false) return;
    final catalog = await maintenance.catalog(userId: _userId);
    if (isClosed || _session?.active == false) return;
    final items = inventory.getOrElse((_) => const <CustomerAppliance>[]);
    final mappings = catalog.getOrElse((_) => const <MaintenanceCategory>[]);
    if (inventory.isLeft() || catalog.isLeft()) {
      emit(
        state.copyWith(
          appliancesLoading: false,
          appliancesLoaded: false,
          applianceMessage: 'requests.errors.appliances_load_failed',
          errorMessage: state.errorMessage,
        ),
      );
      return;
    }
    emit(
      state.copyWith(
        appliances: List.unmodifiable(
          items.where(
            (item) =>
                item.customerId == _userId &&
                item.archivedAt == null &&
                ServiceRequestDraft.validId(item.id),
          ),
        ),
        applianceCategories: List.unmodifiable(mappings),
        appliancesLoading: false,
        appliancesLoaded: true,
        errorMessage: state.errorMessage,
      ),
    );
    // Inventory may finish while a photo/submission is pending. Never alter the
    // frozen draft, and never apply a late query prefill after leaving this step.
    if (!state.canEdit || state.step != 0) return;
    final id = _initialApplianceId ?? state.draft.applianceId;
    if (id == null) return;
    _initialApplianceId = null;
    final appliance = state.applianceOptions
        .where((item) => item.id == id)
        .firstOrNull;
    if (appliance == null) {
      emit(
        state.copyWith(
          draft: state.draft.copyWith(clearAppliance: true, consent: false),
          applianceMessage: 'requests.errors.appliance',
          errorMessage: state.errorMessage,
        ),
      );
      return;
    }
    selectAppliance(id);
  }

  void selectAppliance(String id) {
    if (!state.canEdit || state.appliancesLoading || !state.appliancesLoaded) {
      return;
    }
    _initialApplianceId = null;
    final appliance = state.applianceOptions
        .where((item) => item.id == id)
        .firstOrNull;
    if (appliance == null) {
      emit(state.copyWith(applianceMessage: 'requests.errors.appliance'));
      return;
    }
    _edit(
      state.draft.copyWith(
        applianceId: id,
        categoryId: state.categoryForAppliance(appliance),
      ),
      applianceMessage: null,
    );
  }

  void clearAppliance() {
    if (!state.canEdit) return;
    _initialApplianceId = null;
    emit(
      state.copyWith(
        draft: state.draft.applianceId == null
            ? state.draft
            : state.draft.copyWith(clearAppliance: true, consent: false),
        isDirty: state.isDirty || state.draft.applianceId != null,
        applianceMessage: null,
      ),
    );
  }

  void selectCategory(String id) {
    if (!state.canEdit ||
        !state.categories.any((category) => category.id == id)) {
      return;
    }
    _initialApplianceId = null;
    final appliance = state.selectedAppliance;
    final clear =
        state.draft.applianceId != null &&
        (appliance == null || state.categoryForAppliance(appliance) != id);
    _edit(
      state.draft.copyWith(categoryId: id, clearAppliance: clear),
      applianceMessage: clear ? 'requests.appliance_cleared' : null,
    );
  }

  void updateTitle(String value) => _edit(state.draft.copyWith(title: value));
  void updateDescription(String value) =>
      _edit(state.draft.copyWith(description: value));
  void updateCity(String value) {
    if (!state.canEdit && state.operation != RequestFormOperation.locating) {
      return;
    }
    _cityRevision++;
    _edit(state.draft.copyWith(city: value), locationEdit: true);
  }

  void updateAddress(String value) {
    if (!state.canEdit && state.operation != RequestFormOperation.locating) {
      return;
    }
    _addressRevision++;
    _edit(state.draft.copyWith(address: value), locationEdit: true);
  }

  Future<void> useCurrentLocation() async {
    if (isClosed ||
        !state.canEdit ||
        state.isBusy ||
        _session?.active == false) {
      return;
    }
    final generation = ++_locationGeneration;
    final draftId = state.draft.id;
    final cityRevision = _cityRevision;
    final addressRevision = _addressRevision;
    bool active() =>
        !isClosed &&
        _session?.active != false &&
        generation == _locationGeneration &&
        state.draft.id == draftId &&
        !state.outcomeUncertain &&
        state.saved == null &&
        state.submitted == null &&
        state.operation == RequestFormOperation.locating;
    emit(
      state.copyWith(
        operation: RequestFormOperation.locating,
        locationMessage: null,
      ),
    );
    final result = await _locationService.locate(isActive: active);
    if (!active()) return;
    result.fold(
      (failure) => emit(
        state.copyWith(
          operation: RequestFormOperation.idle,
          locationMessage: failure.message,
        ),
      ),
      (location) {
        final city = cityRevision == _cityRevision && location.city.isNotEmpty
            ? location.city
            : state.draft.city;
        final address =
            addressRevision == _addressRevision && location.address.isNotEmpty
            ? location.address
            : state.draft.address;
        final changed =
            city != state.draft.city || address != state.draft.address;
        emit(
          state.copyWith(
            operation: RequestFormOperation.idle,
            draft: changed
                ? state.draft.copyWith(
                    city: city,
                    address: address,
                    consent: false,
                  )
                : state.draft,
            isDirty: state.isDirty || changed,
            locationMessage:
                cityRevision != _cityRevision ||
                    addressRevision != _addressRevision
                ? 'requests.device_location.edits_kept'
                : location.city.isEmpty || location.address.isEmpty
                ? 'requests.device_location.partial'
                : 'requests.device_location.success',
          ),
        );
      },
    );
  }

  void updatePreferredAt(DateTime? value) => _edit(
    state.draft.copyWith(
      preferredAt: value?.toUtc(),
      clearPreferredAt: value == null,
    ),
  );

  void _edit(
    ServiceRequestDraft draft, {
    bool locationEdit = false,
    Object? applianceMessage = ServiceRequestFormState._unchanged,
  }) {
    if ((!state.canEdit &&
            !(locationEdit &&
                state.operation == RequestFormOperation.locating)) ||
        draft == state.draft) {
      return;
    }
    emit(
      state.copyWith(
        draft: draft.copyWith(consent: false),
        isDirty: true,
        applianceMessage: applianceMessage,
      ),
    );
  }

  void setConsent(bool value) {
    if (!state.canEdit) return;
    emit(
      state.copyWith(
        draft: state.draft.copyWith(consent: value),
        isDirty: true,
      ),
    );
  }

  void previousStep() {
    if (!state.canEdit || state.step == 0) return;
    emit(state.copyWith(step: state.step - 1, aiLoading: false));
  }

  void nextStep() {
    if (!state.canEdit || !state.catalogLoaded || state.step >= 2) return;
    final error = state.draft.validate(now: _now());
    if (error != null && _stepFor(error) <= state.step) {
      _fail(error, step: _stepFor(error));
      return;
    }
    _initialApplianceId = null;
    emit(state.copyWith(step: state.step + 1, aiLoading: false));
  }

  Future<void> pickPhoto() async {
    if (isClosed || _session?.active == false || !state.canEdit) return;
    if (state.draft.photos.length >= 3) {
      _fail('requests.errors.photos');
      return;
    }
    emit(state.copyWith(operation: RequestFormOperation.picking));
    final result = await _photoPicker.pick();
    if (isClosed || _session?.active == false) return;
    result.fold((failure) => _fail(failure.message), (photo) {
      emit(
        state.copyWith(
          operation: RequestFormOperation.idle,
          draft: photo == null
              ? state.draft
              : state.draft.copyWith(
                  photos: [...state.draft.photos, photo],
                  consent: false,
                ),
          isDirty: state.isDirty || photo != null,
        ),
      );
    });
  }

  void removePhoto(String id) {
    if (!state.canEdit) return;
    _edit(
      state.draft.copyWith(
        photos: state.draft.photos.where((photo) => photo.id != id).toList(),
      ),
    );
  }

  Future<void> submit() async {
    if (isClosed ||
        _session?.active == false ||
        state.isBusy ||
        state.submitted != null) {
      return;
    }
    if (!state.outcomeUncertain && state.saved == null) {
      if (_marketplace != null &&
          state.draft.description.trim().runes.length > 1000) {
        _fail('marketplace.errors.summary', step: 0);
        return;
      }
      final error = state.draft.validate(now: _now());
      if (error != null) {
        _fail(error, step: _stepFor(error));
        return;
      }
      if (!state.catalogLoaded ||
          !state.categories.any(
            (category) => category.id == state.draft.categoryId,
          )) {
        _fail('requests.errors.category', step: 0);
        return;
      }
    }
    // An ambiguous result retries this exact frozen draft, even if time has passed.
    emit(
      state.copyWith(
        operation: RequestFormOperation.submitting,
        aiLoading: false,
        aiSuggestion: null,
        aiConsent: false,
      ),
    );
    final Either<Failure, ServiceRequest> result;
    if (state.saved == null) {
      result = await _repository.submitRequest(state.draft, userId: _userId);
    } else {
      result = Right(state.saved!);
    }
    if (isClosed || _session?.active == false) return;
    await result.fold<Future<void>>(
      (failure) async {
        final uncertain =
            state.outcomeUncertain ||
            failure.message == 'requests.errors.submit_uncertain';
        emit(
          state.copyWith(
            operation: RequestFormOperation.idle,
            outcomeUncertain: uncertain,
            step: uncertain ? 2 : _stepFor(failure.message),
            errorMessage: failure.message,
          ),
        );
      },
      (request) async {
        if (request.customerId != _userId ||
            request.id != state.draft.id ||
            request.description != state.draft.description.trim() ||
            request.city != state.draft.city.trim()) {
          _fail('requests.errors.conflict');
          return;
        }
        if (_marketplace == null) {
          emit(
            state.copyWith(
              submitted: request,
              draft: state.draft.copyWith(photos: const [], consent: false),
              operation: RequestFormOperation.idle,
              isDirty: false,
              outcomeUncertain: false,
            ),
          );
          return;
        }
        emit(state.copyWith(saved: request, step: 2));
        _marketplace.stageListing(
          request.id,
          userId: _userId,
          summary: request.description,
          city: request.city,
        );
        await _publishSaved(request);
      },
    );
  }

  Future<void> _publishSaved(ServiceRequest request) async {
    if (isClosed || _session?.active == false || _marketplace == null) return;
    emit(state.copyWith(operation: RequestFormOperation.submitting));
    final result = await _marketplace.publishListing(
      request.id,
      userId: _userId,
      summary: request.description,
      city: request.city,
      consent: true,
    );
    if (isClosed || _session?.active == false) return;
    result.fold(
      (failure) => emit(
        state.copyWith(
          operation: RequestFormOperation.idle,
          errorMessage: failure.message,
          outcomeUncertain: marketplaceStillUncertain(
            state.outcomeUncertain,
            failure.message,
          ),
        ),
      ),
      (_) => emit(
        state.copyWith(
          submitted: request,
          draft: state.draft.copyWith(photos: const [], consent: false),
          operation: RequestFormOperation.idle,
          isDirty: false,
          outcomeUncertain: false,
        ),
      ),
    );
  }

  static int _stepFor(String message) => switch (message) {
    'requests.errors.category' ||
    'requests.errors.appliance' ||
    'requests.errors.appliance_category' ||
    'requests.errors.appliances_load_failed' ||
    'requests.errors.title' ||
    'requests.errors.description' ||
    'requests.errors.photos' ||
    'requests.errors.photo_size' ||
    'requests.errors.photo_type' => 0,
    'requests.errors.city' ||
    'requests.errors.address' ||
    'requests.errors.preferred_time' => 1,
    _ => 2,
  };

  @override
  Future<void> close() async {
    _locationGeneration++;
    _aiGeneration++;
    _estimateDebounce?.cancel();
    await _session?.close();
    await super.close();
  }

  void _fail(String message, {int? step}) => emit(
    state.copyWith(
      operation: RequestFormOperation.idle,
      errorMessage: message,
      step: step,
    ),
  );
}
