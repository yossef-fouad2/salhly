import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:fpdart/fpdart.dart';

import '../../data/models/maintenance.dart';
import '../../data/models/service_category.dart';
import '../../data/models/service_request.dart';
import '../../data/repositories/catalog_repository.dart';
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
  const ServiceRequestFormState({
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
  }) => ServiceRequestFormState(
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
  );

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
  MarketplaceSession? _session;
  final DateTime Function() _now;
  String? _initialApplianceId;
  bool _inventoryStarted = false;
  int _cityRevision = 0;
  int _addressRevision = 0;
  int _locationGeneration = 0;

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
    emit(state.copyWith(step: state.step - 1));
  }

  void nextStep() {
    if (!state.canEdit || !state.catalogLoaded || state.step >= 2) return;
    final error = state.draft.validate(now: _now());
    if (error != null && _stepFor(error) <= state.step) {
      _fail(error, step: _stepFor(error));
      return;
    }
    _initialApplianceId = null;
    emit(state.copyWith(step: state.step + 1));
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
    emit(state.copyWith(operation: RequestFormOperation.submitting));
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
