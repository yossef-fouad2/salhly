import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../data/models/security_guard.dart';
import '../../extensions/context_extension.dart';
import '../../routing/app_routes.dart';
import '../../shared/enums/button_enums.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_error_widget.dart';
import '../../shared/widgets/app_loading.dart';
import '../../theme/app_spacing.dart';
import 'security_cubits.dart';
import 'security_widgets.dart';

class SecurityAlertsPage extends StatelessWidget {
  const SecurityAlertsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<SecurityAlertsCubit, SecurityAlertsState>(
      builder: (context, state) {
        return RefreshIndicator(
          onRefresh: () => context.read<SecurityAlertsCubit>().load(),
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(child: _Filters(state: state)),
              if (state.isLoading && state.items.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: AppLoading(message: 'secureguard.common.loading'.tr()),
                )
              else if (state.errorMessage != null && state.items.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: AppErrorWidget(
                    title: 'secureguard.errors.load'.tr(),
                    message: state.errorMessage!.tr(),
                    onRetry: () => context.read<SecurityAlertsCubit>().load(),
                  ),
                )
              else if (state.items.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: AppEmptyState(
                    icon: Icons.verified_user_outlined,
                    title: 'secureguard.alerts.empty'.tr(),
                  ),
                )
              else
                SliverPadding(
                  padding: EdgeInsets.symmetric(
                    horizontal: AppSpacing.pagePadding,
                  ),
                  sliver: SliverList.builder(
                    itemCount: state.items.length + 1,
                    itemBuilder: (context, index) {
                      if (index == state.items.length) {
                        return state.hasMore
                            ? Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 16,
                                ),
                                child: Center(
                                  child: AppButton(
                                    label: 'secureguard.common.load_more'.tr(),
                                    variant: ButtonVariant.outline,
                                    isLoading: state.isLoadingMore,
                                    onPressed: () => context
                                        .read<SecurityAlertsCubit>()
                                        .loadMore(),
                                  ),
                                ),
                              )
                            : const SizedBox(height: 24);
                      }
                      return Padding(
                        padding: EdgeInsets.only(bottom: AppSpacing.sm),
                        child: _AlertCard(alert: state.items[index]),
                      );
                    },
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _Filters extends StatelessWidget {
  const _Filters({required this.state});
  final SecurityAlertsState state;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<SecurityAlertsCubit>();
    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.pagePadding,
        AppSpacing.md,
        AppSpacing.pagePadding,
        AppSpacing.sm,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final gap = AppSpacing.sm;
          final available = constraints.maxWidth;
          final width = available < MediaQuery.textScalerOf(context).scale(344)
              ? available
              : ((available - gap) / 2).clamp(0.0, 240.0).toDouble();
          return Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: width,
                child: DropdownButtonFormField<SecurityAlertStatus?>(
                  style: context.textTheme.bodyMedium,
                  initialValue: state.status,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: 'secureguard.alerts.status'.tr(),
                    isDense: true,
                  ),
                  items: [
                    DropdownMenuItem(
                      value: null,
                      child: Text('secureguard.common.all'.tr()),
                    ),
                    for (final status in SecurityAlertStatus.values)
                      DropdownMenuItem(
                        value: status,
                        child: Text(status.translationKey.tr(context: context)),
                      ),
                  ],
                  onChanged: (value) =>
                      cubit.setFilters(status: value, severity: state.severity),
                ),
              ),
              SizedBox(
                width: width,
                child: DropdownButtonFormField<SecuritySeverity?>(
                  style: context.textTheme.bodyMedium,
                  initialValue: state.severity,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: 'secureguard.alerts.severity'.tr(),
                    isDense: true,
                  ),
                  items: [
                    DropdownMenuItem(
                      value: null,
                      child: Text('secureguard.common.all'.tr()),
                    ),
                    for (final severity in SecuritySeverity.values)
                      DropdownMenuItem(
                        value: severity,
                        child: Text(
                          severity.translationKey.tr(context: context),
                        ),
                      ),
                  ],
                  onChanged: (value) =>
                      cubit.setFilters(status: state.status, severity: value),
                ),
              ),
              TextButton(
                onPressed: () => cubit.setFilters(clear: true),
                child: Text('secureguard.common.clear'.tr()),
              ),
              if (state.realtimeError)
                Text(
                  'secureguard.common.realtime_offline'.tr(),
                  style: context.textTheme.bodySmall?.copyWith(
                    color: context.colors.error,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _AlertCard extends StatelessWidget {
  const _AlertCard({required this.alert});
  final SecurityAlert alert;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: EdgeInsets.all(AppSpacing.md),
      onTap: () => context.pushNamed(
        AppRouteNames.securityAlertDetail,
        pathParameters: {'alertId': alert.id},
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: AppSpacing.ms,
                  children: [
                    SecuritySeverityChip(severity: alert.severity),
                    SecurityStatusChip(status: alert.status),
                  ],
                ),
              ),
              Text(
                '${alert.riskScore}/100',
                textDirection: TextDirection.ltr,
                style: context.textTheme.labelLarge?.copyWith(
                  fontFeatures: securityFigures,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            alert.title,
            textDirection: recordDirection(alert.title),
            textAlign:
                recordDirection(alert.title) == Directionality.of(context)
                ? TextAlign.start
                : TextAlign.end,
            style: context.textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            alert.description,
            textDirection: recordDirection(alert.description),
            textAlign:
                recordDirection(alert.description) == Directionality.of(context)
                ? TextAlign.start
                : TextAlign.end,
            style: context.textTheme.bodyMedium?.copyWith(
              color: context.colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  '${alert.ruleId} \u00B7 ${alert.alertType}',
                  textDirection: TextDirection.ltr,
                  textAlign: Directionality.of(context) == TextDirection.rtl
                      ? TextAlign.end
                      : TextAlign.start,
                  style: context.textTheme.labelSmall?.copyWith(
                    color: context.colors.onSurfaceVariant,
                  ),
                ),
              ),
              SizedBox(width: AppSpacing.sm),
              Text(
                _stamp(alert.createdAt),
                textDirection: TextDirection.ltr,
                style: context.textTheme.labelSmall?.copyWith(
                  fontFeatures: securityFigures,
                  color: context.colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 4),
              const Icon(Icons.chevron_right_rounded, size: 18),
            ],
          ),
        ],
      ),
    );
  }
}

String _stamp(DateTime value) {
  final local = value.toLocal();
  return '${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')} '
      '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
}
