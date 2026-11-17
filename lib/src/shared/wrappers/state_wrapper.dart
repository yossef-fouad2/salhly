import 'dart:async';

import '../../imports/imports.dart';
import '../../data/repositories/auth_repository.dart';
import '../../data/repositories/auth_repository_impl.dart';
import '../../data/repositories/demo_auth_repository.dart';
import '../../data/repositories/catalog_repository.dart';
import '../../data/repositories/notifications_repository.dart';
import '../../data/repositories/provider_repository.dart';
import '../../data/repositories/service_request_repository.dart';
import '../../data/repositories/marketplace_repository.dart';
import '../../data/repositories/matching_repository.dart';
import '../../data/repositories/maintenance_repository.dart';
import '../../data/repositories/inspection_dispatch_repository.dart';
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
  });

  @override
  Widget build(BuildContext context) {
    return MultiRepositoryProvider(
      providers: [
        RepositoryProvider<AuthRepository>(
          create: (_) =>
              authRepository ??
              (AppConfig.isDemoMode
                  ? DemoAuthRepository()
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
        RepositoryProvider<ProviderRepository>(
          create: (context) =>
              providerRepository ??
              ProviderRepository(
                authRepository: context.read<AuthRepository>(),
                client: context.read<AuthRepository>().isDemo
                    ? null
                    : AppConfig.supabase!,
              ),
        ),
        RepositoryProvider<VerificationDocumentPicker>(
          create: (_) =>
              verificationDocumentPicker ?? VerificationDocumentPicker.instance,
        ),
        // Both inventory and service requests use the same local demo records.
        // This lazy provider is never read by the live Supabase composition.
        RepositoryProvider<DemoMarketplaceStore>(
          create: (_) =>
              serviceRequestRepository?.demoStore ??
              DemoMarketplaceStore.prototype(),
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
                demoStore: context.read<AuthRepository>().isDemo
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
