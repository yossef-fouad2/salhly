import '../../data/models/marketplace.dart';
import '../../data/models/user_model.dart';
import '../../data/repositories/marketplace_repository.dart';
import '../../imports/imports.dart';
import '../auth/bloc/session_bloc.dart';
import '../requests/service_request_location_step.dart';
import 'job_detail_cubit.dart';
import 'job_review_card.dart';
import 'marketplace_widgets.dart';

class JobDetailPage extends StatelessWidget {
  const JobDetailPage({super.key, required this.userId, required this.jobId});
  final String userId;
  final String jobId;
  @override
  Widget build(BuildContext context) => BlocProvider(
    create: (context) => JobDetailCubit(
      userId: userId,
      jobId: jobId,
      repository: context.read<MarketplaceRepository>(),
      session: context.read<SessionBloc>(),
    )..load(),
    child: _JobDetailView(userId: userId),
  );
}

class _JobDetailView extends StatelessWidget {
  const _JobDetailView({required this.userId});
  final String userId;

  Future<void> _transition(BuildContext context, JobStatus target) async {
    final cubit = context.read<JobDetailCubit>();
    if (cubit.state.busy ||
        cubit.state.uncertain ||
        cubit.state.revoked ||
        !cubit.state.actions.contains(target)) {
      return;
    }
    final customer = cubit.state.job?.customerId == userId;
    final actionKey = customer && target == JobStatus.cancelled
        ? 'bookings.cancel'
        : 'marketplace.job_action.${target.wireName}';
    final confirmed = await marketplaceConfirm(
      context,
      titleKey: actionKey,
      bodyKey: customer
          ? 'bookings.confirm.${target.wireName}'
          : 'marketplace.job_confirm.${target.wireName}',
      confirmKey: actionKey,
    );
    if (context.mounted && confirmed && !cubit.isClosed) {
      await cubit.transition(target);
    }
  }

  Future<void> _openContext(BuildContext context, String routeName) async {
    final cubit = context.read<JobDetailCubit>();
    final job = cubit.state.job;
    if (job?.customerId != userId ||
        cubit.state.busy ||
        cubit.state.uncertain ||
        cubit.state.revoked) {
      return;
    }
    await marketplaceOpenContext(
      context,
      routeName,
      pathParameters: {'requestId': job!.requestId},
    );
    if (context.mounted &&
        !cubit.isClosed &&
        ModalRoute.isCurrentOf(context) != false) {
      await cubit.load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<JobDetailCubit>();
    final customerAccount = context.select(
      (SessionBloc bloc) => bloc.state.user?.role == UserRole.customer,
    );
    return BlocBuilder<JobDetailCubit, JobDetailState>(
      builder: (context, state) {
        final job = state.job;
        // A loaded participant identity takes precedence over the profile role.
        final customer = job == null
            ? customerAccount
            : job.customerId == userId;
        final errorMessage = marketplaceErrorKey(
          state.errorMessage,
          customer: customer,
        );
        return MarketplaceExitScope(
          userId: userId,
          busy: state.transitioning,
          uncertain: state.uncertain,
          dirty: false,
          fallbackRoute: AppRouteNames.jobs,
          builder: (back) => MarketplaceScaffold(
            userId: userId,
            titleKey: customer
                ? 'bookings.detail_title'
                : 'marketplace.job_title',
            onBack: back,
            onRefresh: state.busy || state.uncertain || state.revoked
                ? null
                : cubit.load,
            child: job == null
                ? state.loading || state.transitioning
                      ? AppLoading(message: 'common.loading'.tr())
                      : SingleChildScrollView(
                          padding: EdgeInsets.all(AppSpacing.pagePadding),
                          child: state.uncertain
                              ? MarketplaceFeedback(
                                  uncertain: true,
                                  errorMessage: errorMessage,
                                  onRetry: cubit.retryPending,
                                )
                              : AppEmptyState(
                                  title: 'common.error'.tr(),
                                  subtitle: errorMessage?.tr(),
                                  actionLabel: state.revoked
                                      ? null
                                      : 'common.retry'.tr(),
                                  onAction: state.revoked ? null : cubit.load,
                                ),
                        )
                : RefreshIndicator(
                    onRefresh: cubit.load,
                    child: ListView.builder(
                      key: PageStorageKey('marketplace-job-$userId-${job.id}'),
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: EdgeInsets.all(AppSpacing.pagePadding),
                      itemCount: job.history.length + 1,
                      itemBuilder: (context, index) {
                        if (index > 0) {
                          return _HistoryCard(
                            key: ValueKey(job.history[index - 1].id),
                            entry: job.history[index - 1],
                            job: job,
                            userId: userId,
                          );
                        }
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (context.read<MarketplaceRepository>().isDemo)
                              const MarketplaceDemoNotice(),
                            MarketplaceFeedback(
                              loading: state.loading,
                              errorMessage: errorMessage,
                              uncertain: state.uncertain,
                              onRetry: state.busy
                                  ? null
                                  : state.uncertain
                                  ? cubit.retryPending
                                  : cubit.load,
                            ),
                            AppCard(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Semantics(
                                    liveRegion: true,
                                    child: Text(
                                      'marketplace.job_status.${job.status.wireName}'
                                          .tr(),
                                      style: context.textTheme.labelLarge
                                          ?.copyWith(
                                            color: context.colors.secondary,
                                          ),
                                    ),
                                  ),
                                  SizedBox(height: AppSpacing.md),
                                  Text(
                                    job.requestTitle,
                                    style: context.textTheme.headlineSmall,
                                  ),
                                  SizedBox(height: AppSpacing.sm),
                                  Text(
                                    'marketplace.provider_value'.tr(
                                      namedArgs: {'name': job.providerName},
                                    ),
                                  ),
                                  SizedBox(height: AppSpacing.md),
                                  Text(
                                    (customer &&
                                                (job.status ==
                                                        JobStatus.completed ||
                                                    job.status ==
                                                        JobStatus.cancelled)
                                            ? 'bookings.hint.${job.status.wireName}'
                                            : 'marketplace.job_hint.${job.status.wireName}')
                                        .tr(),
                                  ),
                                  if (customer &&
                                      job.status != JobStatus.completed &&
                                      job.status != JobStatus.cancelled) ...[
                                    SizedBox(height: AppSpacing.sm),
                                    Text('bookings.appointment_note'.tr()),
                                  ],
                                  for (final target in state.actions) ...[
                                    SizedBox(height: AppSpacing.md),
                                    AppButton(
                                      key: ValueKey(
                                        'job-action-${target.wireName}',
                                      ),
                                      label:
                                          (customer &&
                                                      target ==
                                                          JobStatus.cancelled
                                                  ? 'bookings.cancel'
                                                  : 'marketplace.job_action.${target.wireName}')
                                              .tr(),
                                      variant: target == JobStatus.cancelled
                                          ? ButtonVariant.outline
                                          : ButtonVariant.primary,
                                      isLoading:
                                          state.transitioning &&
                                          state.pendingTarget == target,
                                      onPressed: state.busy || state.uncertain
                                          ? null
                                          : () => _transition(context, target),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            SizedBox(height: AppSpacing.md),
                            if (customerAccount &&
                                customer &&
                                job.status == JobStatus.completed) ...[
                              const JobReviewCard(),
                              SizedBox(height: AppSpacing.md),
                            ],
                            if (customer) ...[
                              AppButton(
                                key: const ValueKey('job-open-request'),
                                label: 'bookings.request'.tr(),
                                variant: ButtonVariant.outline,
                                prefixIcon: const Icon(
                                  Icons.description_outlined,
                                ),
                                onPressed:
                                    state.busy ||
                                        state.uncertain ||
                                        state.revoked
                                    ? null
                                    : () => _openContext(
                                        context,
                                        AppRouteNames.serviceRequestDetail,
                                      ),
                              ),
                              SizedBox(height: AppSpacing.sm),
                              AppButton(
                                key: const ValueKey('job-open-offers'),
                                label: 'bookings.offers'.tr(),
                                variant: ButtonVariant.outline,
                                prefixIcon: const Icon(
                                  Icons.request_quote_outlined,
                                ),
                                onPressed:
                                    state.busy ||
                                        state.uncertain ||
                                        state.revoked
                                    ? null
                                    : () => _openContext(
                                        context,
                                        AppRouteNames.requestQuotes,
                                      ),
                              ),
                              SizedBox(height: AppSpacing.md),
                            ],
                            AppCard(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Text(
                                    'marketplace.accepted_terms'.tr(),
                                    style: context.textTheme.titleLarge,
                                  ),
                                  SizedBox(height: AppSpacing.md),
                                  MarketplaceTerms(
                                    amountMinor: job.amountMinor,
                                    durationMinutes: job.durationMinutes,
                                    notes: job.notes,
                                  ),
                                  SizedBox(height: AppSpacing.md),
                                  Text(
                                    (customer
                                            ? 'bookings.accepted_version'
                                            : 'marketplace.accepted_revision')
                                        .tr(
                                          namedArgs: {
                                            'revision': marketplaceNumber(
                                              context,
                                              job.quoteRevision,
                                            ),
                                          },
                                        ),
                                    style: context.textTheme.bodySmall,
                                  ),
                                  SizedBox(height: AppSpacing.sm),
                                  Text(
                                    'marketplace.frozen_terms'.tr(),
                                    style: context.textTheme.bodySmall,
                                  ),
                                ],
                              ),
                            ),
                            SizedBox(height: AppSpacing.md),
                            AppCard(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Text(
                                    'marketplace.shared_job_details'.tr(),
                                    style: context.textTheme.titleLarge,
                                  ),
                                  SizedBox(height: AppSpacing.sm),
                                  Text(
                                    (customer
                                            ? 'bookings.privacy'
                                            : 'marketplace.job_privacy')
                                        .tr(),
                                    style: context.textTheme.bodySmall,
                                  ),
                                  SizedBox(height: AppSpacing.lg),
                                  Text(
                                    'requests.description'.tr(),
                                    style: context.textTheme.labelLarge,
                                  ),
                                  SizedBox(height: AppSpacing.sm),
                                  Text(job.requestDescription),
                                  SizedBox(height: AppSpacing.lg),
                                  Text(
                                    'requests.location'.tr(),
                                    style: context.textTheme.labelLarge,
                                  ),
                                  SizedBox(height: AppSpacing.sm),
                                  Text(job.city),
                                  Text(
                                    job.address,
                                    key: const ValueKey(
                                      'marketplace-job-address',
                                    ),
                                  ),
                                  SizedBox(height: AppSpacing.lg),
                                  Text(
                                    'requests.preferred_time'.tr(),
                                    style: context.textTheme.labelLarge,
                                  ),
                                  SizedBox(height: AppSpacing.sm),
                                  Text(
                                    formatRequestPreferredTime(
                                      context,
                                      job.preferredAt,
                                    ),
                                  ),
                                  SizedBox(height: AppSpacing.sm),
                                  Text(
                                    'requests.time_note'.tr(),
                                    style: context.textTheme.bodySmall,
                                  ),
                                ],
                              ),
                            ),
                            SizedBox(height: AppSpacing.lg),
                            Text(
                              'marketplace.history_title'.tr(),
                              style: context.textTheme.titleLarge,
                            ),
                            SizedBox(height: AppSpacing.sm),
                            Text(
                              (customer
                                      ? 'bookings.history_note'
                                      : 'marketplace.history_note')
                                  .tr(),
                              style: context.textTheme.bodySmall,
                            ),
                            SizedBox(height: AppSpacing.md),
                            if (job.history.isEmpty)
                              Text('marketplace.history_empty'.tr()),
                          ],
                        );
                      },
                    ),
                  ),
          ),
        );
      },
    );
  }
}

class _HistoryCard extends StatelessWidget {
  const _HistoryCard({
    super.key,
    required this.entry,
    required this.job,
    required this.userId,
  });
  final JobHistoryEntry entry;
  final ServiceJob job;
  final String userId;

  String _actor(BuildContext context) => entry.actorId == userId
      ? 'marketplace.you'.tr()
      : entry.actorId == job.providerId
      ? job.providerName
      : 'roles.customer'.tr();

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: AppSpacing.md),
    child: AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'marketplace.job_status.${entry.status.wireName}'.tr(),
            style: context.textTheme.titleMedium,
          ),
          SizedBox(height: AppSpacing.sm),
          Text(
            'marketplace.history_entry'.tr(
              namedArgs: {
                'actor': _actor(context),
                'date': marketplaceDate(context, entry.createdAt),
              },
            ),
            style: context.textTheme.bodySmall,
          ),
        ],
      ),
    ),
  );
}
