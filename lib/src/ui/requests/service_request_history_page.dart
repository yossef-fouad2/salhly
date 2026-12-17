// Design guidance: Unslop by Damir Sokolovsky (@heydamir), CC BY 4.0.
import 'dart:ui' as ui;

import '../../data/models/service_request.dart';
import '../../data/models/user_model.dart';
import '../../data/repositories/service_request_repository.dart';
import '../../imports/imports.dart';
import '../../shared/motion/pressable_scale.dart';
import '../../shared/widgets/demo_banner.dart';
import '../auth/bloc/session_bloc.dart';
import 'service_request_history_cubit.dart';
import 'service_request_location_step.dart';

class ServiceRequestHistoryPage extends StatelessWidget {
  const ServiceRequestHistoryPage({
    super.key,
    required this.userId,
    this.applianceId,
  });
  final String userId;
  final String? applianceId;
  @override
  Widget build(BuildContext context) => BlocProvider(
    create: (context) => ServiceRequestHistoryCubit(
      userId: userId,
      applianceId: applianceId,
      repository: context.read<ServiceRequestRepository>(),
    )..refresh(),
    child: _HistoryView(userId: userId, applianceId: applianceId),
  );
}

class _HistoryView extends StatefulWidget {
  const _HistoryView({required this.userId, this.applianceId});
  final String userId;
  final String? applianceId;
  @override
  State<_HistoryView> createState() => _HistoryViewState();
}

class _HistoryViewState extends State<_HistoryView> {
  bool? _wasCurrent;

  bool _authorized(SessionState state) =>
      state.status == SessionStatus.authenticated &&
      state.user?.id == widget.userId &&
      state.user?.role == UserRole.customer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final current = ModalRoute.isCurrentOf(context) ?? true;
    if (current && _wasCurrent == false) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _authorized(context.read<SessionBloc>().state)) {
          context.read<ServiceRequestHistoryCubit>().refresh();
        }
      });
    }
    _wasCurrent = current;
  }

  void _newRequest() => context.pushNamed(
    AppRouteNames.createServiceRequest,
    queryParameters: {
      if (widget.applianceId != null) 'applianceId': widget.applianceId!,
    },
  );

  @override
  Widget build(BuildContext context) {
    if (!context.select((SessionBloc bloc) => _authorized(bloc.state))) {
      return const SizedBox.shrink();
    }
    final cubit = context.read<ServiceRequestHistoryCubit>();
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final hairline = context.colors.onSurface.withValues(alpha: 0.09);
    return Scaffold(
      backgroundColor: Color.alphaBlend(
        context.colors.surfaceContainerLowest.withValues(alpha: 0.7),
        context.colors.surface,
      ),
      appBar: AppBar(
        toolbarHeight: 64,
        shape: Border(bottom: BorderSide(color: hairline)),
        titleTextStyle: context.textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w500,
          letterSpacing: 0,
          height: rtl ? 1.4 : 1.3,
        ),
        leading: BackButton(
          onPressed: () => context.canPop()
              ? context.pop()
              : context.goNamed(AppRouteNames.home),
        ),
        title: Text('requests.history_title'.tr()),
        actions: [
          IconButton(
            tooltip: 'requests.new_request'.tr(),
            onPressed: _newRequest,
            icon: const Icon(Icons.add_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 840),
            child:
                BlocBuilder<
                  ServiceRequestHistoryCubit,
                  ServiceRequestHistoryState
                >(
                  builder: (context, state) => RefreshIndicator(
                    onRefresh: cubit.refresh,
                    child: ListView.builder(
                      key: PageStorageKey(
                        'request-history-${widget.userId}-${widget.applianceId}',
                      ),
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: EdgeInsets.all(AppSpacing.pagePadding),
                      itemCount: state.items.length + 2,
                      itemBuilder: (context, index) {
                        if (index == 0) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (context
                                  .read<ServiceRequestRepository>()
                                  .isDemo) ...[
                                const DemoBanner(),
                                SizedBox(height: AppSpacing.md),
                              ],
                              Text(
                                (widget.applianceId == null
                                        ? 'requests.history_intro'
                                        : 'requests.appliance_history')
                                    .tr(),
                                style: context.textTheme.bodyLarge?.copyWith(
                                  color: context.colors.onSurfaceVariant,
                                  letterSpacing: 0,
                                  height: rtl ? 1.7 : 1.5,
                                ),
                              ),
                              if (widget.applianceId != null)
                                Wrap(
                                  spacing: AppSpacing.sm,
                                  children: [
                                    TextButton(
                                      onPressed: () => context.pushNamed(
                                        AppRouteNames.customerAppliances,
                                        queryParameters: {
                                          'applianceId': widget.applianceId!,
                                        },
                                      ),
                                      child: Text(
                                        'requests.appliance_view'.tr(),
                                      ),
                                    ),
                                    TextButton.icon(
                                      onPressed: () => context.replaceNamed(
                                        AppRouteNames.serviceRequests,
                                      ),
                                      icon: const Icon(
                                        Icons.filter_alt_off_outlined,
                                      ),
                                      label: Text(
                                        'requests.history_title'.tr(),
                                      ),
                                    ),
                                  ],
                                ),
                              SizedBox(height: AppSpacing.lg),
                              if (state.loading)
                                LinearProgressIndicator(
                                  semanticsLabel: 'common.loading'.tr(),
                                ),
                              if (state.errorMessage != null) ...[
                                Semantics(
                                  liveRegion: true,
                                  child: Text(
                                    state.errorMessage!.tr(),
                                    style: TextStyle(
                                      color: context.colors.error,
                                    ),
                                  ),
                                ),
                                TextButton(
                                  onPressed: state.busy ? null : cubit.refresh,
                                  child: Text('common.retry'.tr()),
                                ),
                              ],
                            ],
                          );
                        }
                        if (index == state.items.length + 1) {
                          if (state.items.isEmpty && state.loaded) {
                            return AppEmptyState(
                              icon: Icons.receipt_long_outlined,
                              title: 'requests.empty_title'.tr(),
                              subtitle: 'requests.empty_body'.tr(),
                              actionLabel: 'requests.new_request'.tr(),
                              onAction: _newRequest,
                            );
                          }
                          if (state.hasMore) {
                            return Padding(
                              padding: EdgeInsets.only(top: AppSpacing.md),
                              child: AppButton(
                                label: 'requests.load_more'.tr(),
                                variant: ButtonVariant.outline,
                                isLoading: state.loadingMore,
                                onPressed: state.busy ? null : cubit.loadMore,
                              ),
                            );
                          }
                          return const SizedBox.shrink();
                        }
                        return _RequestHistoryCard(
                          key: ValueKey(state.items[index - 1].id),
                          request: state.items[index - 1],
                        );
                      },
                    ),
                  ),
                ),
          ),
        ),
      ),
    );
  }
}

class _RequestHistoryCard extends StatelessWidget {
  const _RequestHistoryCard({super.key, required this.request});
  final ServiceRequest request;
  @override
  Widget build(BuildContext context) {
    final booked = request.status == ServiceRequestStatus.assigned;
    final inactive = request.status != ServiceRequestStatus.open;
    final interfaceDirection = Directionality.of(context);
    final rtl = interfaceDirection == TextDirection.rtl;
    final titleDirection = Bidi.detectRtlDirectionality(request.title)
        ? TextDirection.rtl
        : TextDirection.ltr;
    final (statusForeground, statusIcon) = switch (request.status) {
      ServiceRequestStatus.open => (
        context.colors.onSurfaceVariant,
        Icons.inbox_outlined,
      ),
      ServiceRequestStatus.assigned => (
        context.appColors.onSuccessContainer ??
            context.colors.onPrimaryContainer,
        Icons.event_available_outlined,
      ),
      ServiceRequestStatus.cancelled => (
        context.colors.onSurfaceVariant,
        Icons.cancel_outlined,
      ),
    };
    final metaStyle = context.textTheme.bodySmall?.copyWith(
      fontSize: 13,
      color: context.colors.onSurfaceVariant,
      letterSpacing: 0,
      height: rtl ? 1.65 : 1.45,
      fontFeatures: const [ui.FontFeature.tabularFigures()],
    );
    final actionStyle = context.textTheme.labelLarge?.copyWith(
      fontSize: 13,
      fontWeight: FontWeight.w500,
      color: context.colors.onSurface,
      letterSpacing: 0,
      height: rtl ? 1.65 : 1.45,
    );
    final shape = Theme.of(context).cardTheme.shape;
    return Padding(
      padding: EdgeInsets.only(bottom: AppSpacing.md),
      child: PressableScale(
        builder: (states) => Card(
          key: ValueKey('request-card-${request.id}'),
          color: inactive
              ? Color.alphaBlend(
                  context.colors.onSurface.withValues(alpha: 0.035),
                  context.colors.surfaceContainerLowest,
                ).withValues(alpha: 0.65)
              : null,
          elevation: inactive ? 0 : null,
          shape: shape is OutlinedBorder
              ? shape.copyWith(
                  side: BorderSide(
                    color: context.colors.onSurface.withValues(alpha: 0.09),
                  ),
                )
              : shape,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            statesController: states,
            onTap: () => context.pushNamed(
              AppRouteNames.requestQuotes,
              pathParameters: {'requestId': request.id},
            ),
            child: Padding(
              padding: EdgeInsets.all(AppSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: AppSpacing.md,
                    runSpacing: AppSpacing.sm,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Chip(
                        key: ValueKey('request-status-${request.id}'),
                        backgroundColor: context.colors.surfaceContainerLow,
                        side: BorderSide.none,
                        shape: const RoundedRectangleBorder(
                          borderRadius: AppBorders.xs,
                        ),
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: EdgeInsets.symmetric(
                          horizontal: AppSpacing.xs,
                          vertical: AppSpacing.xs,
                        ),
                        avatar: Icon(
                          statusIcon,
                          size: 18,
                          color: statusForeground,
                        ),
                        label: Text(
                          (booked
                                  ? 'requests.history_booked'
                                  : 'requests.status_${request.status.name}')
                              .tr(),
                        ),
                        labelStyle: metaStyle?.copyWith(
                          color: statusForeground,
                          fontWeight: booked
                              ? FontWeight.w600
                              : FontWeight.w500,
                        ),
                      ),
                      Text(
                        request.categoryName(context.locale.languageCode),
                        style: context.textTheme.bodyMedium?.copyWith(
                          fontSize: rtl ? 15 : 14,
                          color: context.colors.onSurfaceVariant,
                          letterSpacing: 0,
                          height: rtl ? 1.7 : 1.45,
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: AppSpacing.sm),
                  Text(
                    request.title,
                    textDirection: titleDirection,
                    textAlign: titleDirection == interfaceDirection
                        ? TextAlign.start
                        : TextAlign.end,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.textTheme.titleLarge?.copyWith(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0,
                      height: rtl ? 1.4 : 1.3,
                    ),
                  ),
                  if (booked) ...[
                    SizedBox(height: AppSpacing.sm),
                    Text(
                      'requests.booked_hint'.tr(),
                      key: ValueKey('request-booked-hint-${request.id}'),
                      style: metaStyle,
                    ),
                  ],
                  SizedBox(height: AppSpacing.ms),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final compact =
                          constraints.maxWidth < 300 ||
                          MediaQuery.textScalerOf(context).scale(13) > 18;
                      final date = Row(
                        children: [
                          Icon(
                            Icons.event_outlined,
                            size: 18,
                            color: context.colors.onSurfaceVariant,
                          ),
                          SizedBox(width: AppSpacing.sm),
                          Expanded(
                            child: Text(
                              formatRequestPreferredTime(
                                context,
                                request.preferredAt,
                              ),
                              style: metaStyle,
                            ),
                          ),
                        ],
                      );
                      final action = Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              (inactive
                                      ? 'marketplace.view_request'
                                      : 'marketplace.request_quotes')
                                  .tr(),
                              style: actionStyle,
                              textAlign: TextAlign.end,
                            ),
                          ),
                          SizedBox(width: AppSpacing.sm),
                          Icon(
                            Icons.arrow_forward_rounded,
                            size: 18,
                            color: context.colors.onSurfaceVariant,
                          ),
                        ],
                      );
                      return compact
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                date,
                                SizedBox(height: AppSpacing.sm),
                                Align(
                                  alignment: AlignmentDirectional.centerEnd,
                                  child: action,
                                ),
                              ],
                            )
                          : Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(child: date),
                                SizedBox(width: AppSpacing.md),
                                action,
                              ],
                            );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
