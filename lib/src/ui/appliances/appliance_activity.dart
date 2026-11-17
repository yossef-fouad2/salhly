import '../../data/models/inspection_dispatch.dart';
import '../../data/models/marketplace.dart';
import '../../data/models/service_request.dart';
import '../../data/repositories/inspection_dispatch_repository.dart';
import '../../data/repositories/marketplace_repository.dart';
import '../../data/repositories/service_request_repository.dart';
import '../../imports/imports.dart';
import '../auth/bloc/session_bloc.dart';
import '../marketplace/marketplace_widgets.dart';
import 'appliance_activity_cubit.dart';

class ApplianceActivity extends StatelessWidget {
  const ApplianceActivity({
    super.key,
    required this.userId,
    required this.applianceId,
    required this.revision,
    required this.enabled,
    required this.onRequest,
    required this.onBooking,
    required this.onInspection,
    required this.onAllRequests,
  });
  final String userId;
  final String applianceId;
  final int revision;
  final bool enabled;
  final void Function(ServiceRequest) onRequest;
  final void Function(ServiceJob) onBooking;
  final void Function(InspectionRequest) onInspection;
  final VoidCallback onAllRequests;

  @override
  Widget build(BuildContext context) => BlocProvider(
    key: ValueKey((userId, applianceId)),
    create: (context) => ApplianceActivityCubit(
      userId: userId,
      applianceId: applianceId,
      requests: context.read<ServiceRequestRepository>(),
      marketplace: context.read<MarketplaceRepository>(),
      inspections: context.read<InspectionDispatchRepository>(),
      session: context.read<SessionBloc>(),
    )..refresh(),
    child: _ActivityView(settings: this),
  );
}

class _ActivityView extends StatefulWidget {
  const _ActivityView({required this.settings});
  final ApplianceActivity settings;
  @override
  State<_ActivityView> createState() => _ActivityViewState();
}

class _ActivityViewState extends State<_ActivityView> {
  @override
  void didUpdateWidget(covariant _ActivityView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.settings.revision != widget.settings.revision) {
      context.read<ApplianceActivityCubit>().refresh();
    }
  }

  @override
  Widget build(
    BuildContext context,
  ) => BlocBuilder<ApplianceActivityCubit, ApplianceActivityState>(
    builder: (context, state) {
      if (state.revoked) return const SizedBox.shrink();
      final cubit = context.read<ApplianceActivityCubit>();
      final settings = widget.settings;
      final enabled = settings.enabled && !state.busy;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Divider(),
          SizedBox(height: AppSpacing.md),
          Text(
            'maintenance.appliances.activity'.tr(),
            style: context.textTheme.titleLarge,
          ),
          if (state.busy) ...[
            SizedBox(height: AppSpacing.sm),
            LinearProgressIndicator(semanticsLabel: 'common.loading'.tr()),
          ],
          if (state.requestError != null || state.inspectionError != null) ...[
            SizedBox(height: AppSpacing.sm),
            Semantics(
              liveRegion: true,
              child: Text('maintenance.appliances.activity_error'.tr()),
            ),
          ],
          TextButton.icon(
            key: const ValueKey('appliance-refresh-activity'),
            onPressed: enabled ? cubit.refresh : null,
            icon: const Icon(Icons.refresh_rounded),
            label: Text('maintenance.refresh'.tr()),
          ),
          SizedBox(height: AppSpacing.sm),
          Text(
            'maintenance.appliances.service_activity'.tr(),
            style: context.textTheme.titleMedium,
          ),
          if (state.requestsLoaded && state.requests.isEmpty)
            Padding(
              padding: EdgeInsets.symmetric(vertical: AppSpacing.sm),
              child: Text('maintenance.appliances.no_services'.tr()),
            ),
          for (final request in state.requests) ...[
            SizedBox(height: AppSpacing.md),
            Text(request.title, style: context.textTheme.titleSmall),
            Text(
              state.jobs[request.id] == null
                  ? 'requests.status_${request.status.name}'.tr()
                  : 'marketplace.job_status.${state.jobs[request.id]!.status.wireName}'
                        .tr(),
            ),
            Text(
              marketplaceDate(
                context,
                state.jobs[request.id]?.history.lastOrNull?.createdAt ??
                    request.createdAt,
              ),
              style: context.textTheme.bodySmall,
            ),
            if (state.unavailableBookings.contains(request.id))
              Text('maintenance.appliances.booking_unavailable'.tr()),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              children: [
                TextButton(
                  key: ValueKey('appliance-request-${request.id}'),
                  onPressed: enabled ? () => settings.onRequest(request) : null,
                  child: Text('marketplace.view_request'.tr()),
                ),
                if (state.jobs[request.id] case final job?)
                  TextButton(
                    key: ValueKey('appliance-booking-${job.id}'),
                    onPressed: enabled ? () => settings.onBooking(job) : null,
                    child: Text('bookings.view'.tr()),
                  ),
              ],
            ),
          ],
          if (state.hasMore)
            TextButton(
              onPressed: enabled ? cubit.loadMore : null,
              child: Text('requests.load_more'.tr()),
            ),
          TextButton(
            key: const ValueKey('appliance-all-requests'),
            onPressed: enabled ? settings.onAllRequests : null,
            child: Text('maintenance.appliances.history'.tr()),
          ),
          SizedBox(height: AppSpacing.md),
          Text(
            'maintenance.appliances.inspection_activity'.tr(),
            style: context.textTheme.titleMedium,
          ),
          if (state.inspectionsLoaded && state.inspections.isEmpty)
            Padding(
              padding: EdgeInsets.symmetric(vertical: AppSpacing.sm),
              child: Text('dispatch.empty_history'.tr()),
            ),
          for (final inspection in state.inspections) ...[
            SizedBox(height: AppSpacing.md),
            Text(inspection.summary, style: context.textTheme.titleSmall),
            Text('dispatch.status.${inspection.status.wireName}'.tr()),
            if (state.visits[inspection.id] case final visit?) ...[
              Text(visit.providerName),
              Text(marketplaceMoney(context, visit.fee.feeMinor)),
            ],
            Text(
              marketplaceDate(context, inspection.updatedAt),
              style: context.textTheme.bodySmall,
            ),
            TextButton(
              key: ValueKey('appliance-inspection-${inspection.id}'),
              onPressed: enabled
                  ? () => settings.onInspection(inspection)
                  : null,
              child: Text('dispatch.view_activity'.tr()),
            ),
          ],
        ],
      );
    },
  );
}
