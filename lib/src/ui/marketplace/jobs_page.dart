import '../../data/models/user_model.dart';
import '../../data/models/inspection_dispatch.dart';
import '../../data/repositories/marketplace_repository.dart';
import '../../data/repositories/inspection_dispatch_repository.dart';
import '../../imports/imports.dart';
import '../auth/bloc/session_bloc.dart';
import 'jobs_cubit.dart';
import 'marketplace_widgets.dart';

class JobsPage extends StatelessWidget {
  const JobsPage({super.key, required this.userId});
  final String userId;
  @override
  Widget build(BuildContext context) => BlocProvider(
    create: (context) => JobsCubit(
      userId: userId,
      repository: context.read<MarketplaceRepository>(),
      session: context.read<SessionBloc>(),
      inspectionRepository: context.read<InspectionDispatchRepository>(),
    )..refresh(),
    child: _JobsView(userId: userId),
  );
}

class _JobsView extends StatelessWidget {
  const _JobsView({required this.userId});
  final String userId;

  Future<void> _openInspection(
    BuildContext context,
    InspectionVisit visit,
  ) async {
    final cubit = context.read<JobsCubit>();
    if (cubit.state.busy ||
        cubit.state.revoked ||
        ModalRoute.isCurrentOf(context) == false) {
      return;
    }
    await context.pushNamed(
      AppRouteNames.inspectionDispatch,
      queryParameters: {'requestId': visit.requestId},
    );
    if (context.mounted &&
        !cubit.isClosed &&
        ModalRoute.isCurrentOf(context) != false) {
      await cubit.refresh();
    }
  }

  Future<void> _open(
    BuildContext context,
    String routeName, {
    Map<String, String> pathParameters = const {},
  }) async {
    final cubit = context.read<JobsCubit>();
    if (cubit.state.busy || cubit.state.revoked) return;
    await marketplaceOpenContext(
      context,
      routeName,
      pathParameters: pathParameters,
    );
    if (context.mounted &&
        !cubit.isClosed &&
        ModalRoute.isCurrentOf(context) != false) {
      await cubit.refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<JobsCubit>();
    final customerAccount = context.select(
      (SessionBloc bloc) => bloc.state.user?.role == UserRole.customer,
    );
    return BlocBuilder<JobsCubit, JobsState>(
      builder: (context, state) {
        final customer = state.inspections.isNotEmpty
            ? true
            : state.items.isEmpty
            ? customerAccount
            : state.items.every((job) => job.customerId == userId)
            ? true
            : state.items.every((job) => job.providerId == userId)
            ? false
            : customerAccount;
        return MarketplaceScaffold(
          userId: userId,
          titleKey: customer ? 'bookings.title' : 'marketplace.jobs',
          onRefresh: state.busy || state.revoked ? null : cubit.refresh,
          child: RefreshIndicator(
            onRefresh: cubit.refresh,
            child: ListView.builder(
              key: PageStorageKey('marketplace-jobs-$userId'),
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.all(AppSpacing.pagePadding),
              itemCount: state.items.length + state.inspections.length + 2,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (context.read<MarketplaceRepository>().isDemo)
                        const MarketplaceDemoNotice(),
                      Text(
                        (customer ? 'bookings.intro' : 'marketplace.jobs_intro')
                            .tr(),
                        style: context.textTheme.bodyLarge,
                      ),
                      SizedBox(height: AppSpacing.lg),
                      MarketplaceFeedback(
                        loading: state.loading,
                        errorMessage: marketplaceErrorKey(
                          state.errorMessage,
                          customer: customer,
                        ),
                        onRetry: state.busy || state.revoked
                            ? null
                            : cubit.refresh,
                      ),
                      if (customer) ...[
                        TextButton.icon(
                          key: const ValueKey('bookings-open-inspections'),
                          onPressed: state.busy || state.revoked
                              ? null
                              : () => _open(
                                  context,
                                  AppRouteNames.inspectionDispatch,
                                ),
                          icon: const Icon(Icons.manage_search_outlined),
                          label: Text('bookings.inspections'.tr()),
                        ),
                        if (state.inspectionError != null)
                          MarketplaceFeedback(
                            errorMessage: 'bookings.inspection_error',
                            onRetry: state.busy || state.revoked
                                ? null
                                : cubit.refresh,
                          ),
                      ],
                    ],
                  );
                }
                if (index ==
                    state.items.length + state.inspections.length + 1) {
                  if (state.items.isEmpty &&
                      state.inspections.isEmpty &&
                      state.loaded &&
                      (!customer || state.inspectionsLoaded) &&
                      !state.busy &&
                      state.errorMessage == null) {
                    return AppEmptyState(
                      icon: Icons.home_repair_service_outlined,
                      title:
                          (customer
                                  ? 'bookings.empty_title'
                                  : 'marketplace.jobs_empty_title')
                              .tr(),
                      subtitle:
                          (customer
                                  ? 'bookings.empty_body'
                                  : 'marketplace.jobs_empty_body')
                              .tr(),
                      actionLabel: customer
                          ? 'requests.history_title'.tr()
                          : null,
                      onAction: customer && !state.revoked
                          ? () => _open(context, AppRouteNames.serviceRequests)
                          : null,
                    );
                  }
                  if (state.hasMore) {
                    return AppButton(
                      label: 'marketplace.load_more'.tr(),
                      variant: ButtonVariant.outline,
                      isLoading: state.loadingMore,
                      onPressed: state.busy ? null : cubit.loadMore,
                    );
                  }
                  return const SizedBox.shrink();
                }
                if (index <= state.inspections.length) {
                  final visit = state.inspections[index - 1];
                  return Padding(
                    padding: EdgeInsets.only(bottom: AppSpacing.md),
                    child: AppCard(
                      onTap: state.busy
                          ? null
                          : () => _openInspection(context, visit),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'dispatch.title'.tr(),
                            style: context.textTheme.labelLarge,
                          ),
                          SizedBox(height: AppSpacing.sm),
                          Text(
                            state.inspectionSummaries[visit.requestId] ??
                                'dispatch.title'.tr(),
                            style: context.textTheme.titleLarge,
                          ),
                          SizedBox(height: AppSpacing.sm),
                          Text(visit.providerName),
                          Text(
                            'dispatch.visit_status.${visit.status.wireName}'
                                .tr(),
                          ),
                          Text(marketplaceMoney(context, visit.fee.feeMinor)),
                          Text(
                            'dispatch.visit_created'.tr(
                              namedArgs: {
                                'date': marketplaceDate(
                                  context,
                                  visit.createdAt,
                                ),
                              },
                            ),
                          ),
                          SizedBox(height: AppSpacing.sm),
                          TextButton.icon(
                            key: ValueKey('booking-inspection-${visit.id}'),
                            onPressed: state.busy
                                ? null
                                : () => _openInspection(context, visit),
                            icon: const Icon(Icons.manage_search_outlined),
                            label: Text('dispatch.view_activity'.tr()),
                          ),
                        ],
                      ),
                    ),
                  );
                }
                final job = state.items[index - state.inspections.length - 1];
                return Padding(
                  key: ValueKey(job.id),
                  padding: EdgeInsets.only(bottom: AppSpacing.md),
                  child: AppCard(
                    onTap: state.busy || state.revoked
                        ? null
                        : () => _open(
                            context,
                            AppRouteNames.jobDetail,
                            pathParameters: {'jobId': job.id},
                          ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'marketplace.job_status.${job.status.wireName}'.tr(),
                          style: context.textTheme.labelLarge?.copyWith(
                            color: context.colors.secondary,
                          ),
                        ),
                        SizedBox(height: AppSpacing.sm),
                        Text(
                          job.requestTitle,
                          style: context.textTheme.titleLarge,
                        ),
                        SizedBox(height: AppSpacing.sm),
                        Text(
                          'marketplace.provider_value'.tr(
                            namedArgs: {'name': job.providerName},
                          ),
                        ),
                        SizedBox(height: AppSpacing.md),
                        Text(
                          marketplaceMoney(context, job.amountMinor),
                          style: context.textTheme.titleMedium,
                        ),
                        SizedBox(height: AppSpacing.sm),
                        Text(
                          'marketplace.job_created'.tr(
                            namedArgs: {
                              'date': marketplaceDate(context, job.createdAt),
                            },
                          ),
                          style: context.textTheme.bodySmall,
                        ),
                        SizedBox(height: AppSpacing.md),
                        AppButton(
                          label:
                              (job.customerId == userId
                                      ? 'bookings.view'
                                      : 'marketplace.view_job')
                                  .tr(),
                          variant: ButtonVariant.outline,
                          onPressed: state.busy || state.revoked
                              ? null
                              : () => _open(
                                  context,
                                  AppRouteNames.jobDetail,
                                  pathParameters: {'jobId': job.id},
                                ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }
}
