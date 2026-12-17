import 'dart:async';

import '../../imports/imports.dart';
import '../../data/repositories/auth_repository.dart';
import '../../data/repositories/ai_diagnosis_repository.dart';
import '../../data/repositories/auth_repository_impl.dart';
import '../../data/repositories/demo_auth_repository.dart';
import '../../data/repositories/catalog_repository.dart';
import '../../data/repositories/notifications_repository.dart';
import '../../data/repositories/provider_repository.dart';
import '../../data/repositories/service_request_repository.dart';
import '../../data/repositories/security_repository.dart';
import '../../data/repositories/marketplace_repository.dart';
import '../../data/repositories/matching_repository.dart';
import '../../data/repositories/maintenance_repository.dart';
import '../../data/repositories/inspection_dispatch_repository.dart';
import '../../data/repositories/demo_inspection_dispatch_store.dart';
import '../../data/repositories/demo_maintenance_store.dart';
import '../../data/repositories/demo_marketplace_store.dart';
import '../../services/request_photo_picker.dart';
import '../../services/request_location_service.dart';
import '../../services/verification_document_picker.dart';
import '../../ui/auth/bloc/session_bloc.dart';

/// Composition root. Repositories are shared; feature cubits remain page-scoped.
class StateWrapper extends StatelessWidget {
  final Widget child;
  final AuthRepository? authRepository;
  final ProviderRepository? providerRepository;
  final VerificationDocumentPicker? verificationDocumentPicker;
  final ServiceRequestRepository? serviceRequestRepository;
  final RequestPhotoPicker? requestPhotoPicker;
  final RequestLocationService? requestLocationService;
  final MarketplaceRepository? marketplaceRepository;
  final MatchingRepository? matchingRepository;
  final MaintenanceRepository? maintenanceRepository;
  final InspectionDispatchRepository? inspectionDispatchRepository;
  final AiDiagnosisRepository? aiDiagnosisRepository;
  final SecurityRepository? securityRepository;

  const StateWrapper({
    super.key,
    required this.child,
    this.authRepository,
    this.providerRepository,
    this.verificationDocumentPicker,
    this.serviceRequestRepository,
    this.requestPhotoPicker,
    this.requestLocationService,
    this.marketplaceRepository,
    this.matchingRepository,
    this.maintenanceRepository,
    this.inspectionDispatchRepository,
    this.aiDiagnosisRepository,
    this.securityRepository,
  });

  @override
  Widget build(BuildContext context) {
    final useInspectionPrototype =
        (authRepository?.isDemo ?? AppConfig.isDemoMode) &&
        serviceRequestRepository == null &&
        marketplaceRepository == null &&
        maintenanceRepository == null &&
        inspectionDispatchRepository == null;
    return MultiRepositoryProvider(
      providers: [
        RepositoryProvider<AuthRepository>(
          create: (_) =>
              authRepository ??
              (AppConfig.isDemoMode
                  ? DemoAuthRepository(environment: AppConfig.demoCredentials)
                  : AuthRepositoryImpl()),
          dispose: (repository) => unawaited(repository.dispose()),
        ),
        RepositoryProvider<CatalogRepository>(
          create: (context) => CatalogRepository(
            client: context.read<AuthRepository>().isDemo
                ? null
                : AppConfig.supabase!,
          ),
        ),
        RepositoryProvider<NotificationsRepository>(
          create: (context) => NotificationsRepository(
            client: context.read<AuthRepository>().isDemo
                ? null
                : AppConfig.supabase!,
          ),
        ),
        // Build the visit and its capacity claim together, whichever feature
        // opens first. Injected transaction stores are never populated here.
        if (useInspectionPrototype)
          RepositoryProvider<DemoInspectionDispatchStore>(
            create: (_) => DemoInspectionDispatchStore.prototype(),
          ),
        RepositoryProvider<DemoMarketplaceStore>(
          create: (context) =>
              serviceRequestRepository?.demoStore ??
              (useInspectionPrototype
                  ? context.read<DemoInspectionDispatchStore>().marketplace
                  : DemoMarketplaceStore.prototype()),
        ),
        RepositoryProvider<ProviderRepository>(
          create: (context) =>
              providerRepository ??
              ProviderRepository(
                authRepository: context.read<AuthRepository>(),
                client: context.read<AuthRepository>().isDemo
                    ? null
                    : AppConfig.supabase!,
                demoStore: context.read<AuthRepository>().isDemo
                    ? context.read<DemoMarketplaceStore>()
                    : null,
              ),
        ),
        RepositoryProvider<VerificationDocumentPicker>(
          create: (_) =>
              verificationDocumentPicker ?? VerificationDocumentPicker.instance,
        ),
        RepositoryProvider<MaintenanceRepository>(
          create: (context) =>
              maintenanceRepository ??
              MaintenanceRepository(
                context.read<AuthRepository>().isDemo
                    ? null
                    : AppConfig.supabase,
                auth: context.read<AuthRepository>(),
                providerRepository: context.read<ProviderRepository>(),
                catalogRepository: context.read<CatalogRepository>(),
                demoStore: useInspectionPrototype
                    ? context.read<DemoInspectionDispatchStore>().maintenance
                    : context.read<AuthRepository>().isDemo
                    ? DemoMaintenanceStore(
                        marketplace: context.read<DemoMarketplaceStore>(),
                      )
                    : null,
              ),
          dispose: (repository) => unawaited(repository.dispose()),
        ),
        RepositoryProvider<ServiceRequestRepository>(
          create: (context) =>
              serviceRequestRepository ??
              ServiceRequestRepository(
                authRepository: context.read<AuthRepository>(),
                maintenanceRepository: context.read<MaintenanceRepository>(),
                demoStore: context.read<AuthRepository>().isDemo
                    ? context.read<DemoMarketplaceStore>()
                    : null,
                client: context.read<AuthRepository>().isDemo
                    ? null
                    : AppConfig.supabase!,
              ),
        ),
        RepositoryProvider<RequestPhotoPicker>(
          create: (_) => requestPhotoPicker ?? RequestPhotoPicker.instance,
        ),
        RepositoryProvider<AiDiagnosisRepository>(
          create: (context) =>
              aiDiagnosisRepository ??
              AiDiagnosisRepository(
                authRepository: context.read<AuthRepository>(),
                client: context.read<AuthRepository>().isDemo
                    ? null
                    : AppConfig.supabase!,
              ),
          dispose: (repository) => unawaited(repository.dispose()),
        ),
        RepositoryProvider<SecurityRepository>(
          create: (context) =>
              securityRepository ??
              (context.read<AuthRepository>().isDemo
                  ? DemoSecurityRepository()
                  : SupabaseSecurityRepository(AppConfig.supabase!)),
          dispose: (repository) => unawaited(repository.dispose()),
        ),
        RepositoryProvider<RequestLocationService>(
          create: (_) =>
              requestLocationService ?? RequestLocationService.instance,
        ),
        RepositoryProvider<MarketplaceRepository>(
          create: (context) =>
              marketplaceRepository ??
              MarketplaceRepository(
                authRepository: context.read<AuthRepository>(),
                demoStore: context.read<ServiceRequestRepository>().demoStore,
                client: context.read<AuthRepository>().isDemo
                    ? null
                    : AppConfig.supabase!,
              ),
        ),
        RepositoryProvider<MatchingRepository>(
          create: (context) =>
              matchingRepository ??
              MatchingRepository(
                authRepository: context.read<AuthRepository>(),
                providerRepository: context.read<ProviderRepository>(),
                catalogRepository: context.read<CatalogRepository>(),
                demoStore: context.read<ServiceRequestRepository>().demoStore,
                client: context.read<AuthRepository>().isDemo
                    ? null
                    : AppConfig.supabase!,
              ),
        ),
        RepositoryProvider<InspectionDispatchRepository>(
          create: (context) =>
              inspectionDispatchRepository ??
              InspectionDispatchRepository(
                authRepository: context.read<AuthRepository>(),
                demoStore: useInspectionPrototype
                    ? context.read<DemoInspectionDispatchStore>()
                    : null,
                marketplaceStore: context
                    .read<ServiceRequestRepository>()
                    .demoStore,
                maintenanceStore: context
                    .read<MaintenanceRepository>()
                    .demoStore,
                catalogRepository: context.read<CatalogRepository>(),
                client: context.read<AuthRepository>().isDemo
                    ? null
                    : AppConfig.supabase!,
              ),
          dispose: (repository) => unawaited(repository.dispose()),
        ),
      ],
      child: BlocProvider<SessionBloc>(
        lazy: false,
        create: (context) =>
            SessionBloc(repository: context.read<AuthRepository>()),
        child: child,
      ),
    );
  }
}
