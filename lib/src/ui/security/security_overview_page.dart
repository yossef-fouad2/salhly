import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../data/models/security_guard.dart';
import '../../extensions/context_extension.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_error_widget.dart';
import '../../shared/widgets/app_loading.dart';
import '../../theme/theme_constants.dart';
import '../security/security_cubits.dart';
import '../security/security_widgets.dart';

class SecurityOverviewPage extends StatelessWidget {
  const SecurityOverviewPage({
    super.key,
    required this.onOpenEvents,
    required this.onOpenAlerts,
  });
  final VoidCallback onOpenEvents;
  final VoidCallback onOpenAlerts;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<SecurityOverviewCubit, SecurityOverviewState>(
      builder: (context, state) {
        if (state.isLoading && state.overview == null) {
          return AppLoading(message: 'secureguard.common.loading'.tr());
        }
        if (state.errorMessage != null && state.overview == null) {
          return AppErrorWidget(
            title: 'secureguard.errors.load'.tr(),
            message: state.errorMessage!.tr(),
            onRetry: () => context.read<SecurityOverviewCubit>().load(),
          );
        }
        final overview = state.overview;
        if (overview == null) {
          return AppEmptyState(
            icon: Icons.shield_outlined,
            title: 'secureguard.overview.empty'.tr(),
          );
        }
        return RefreshIndicator(
          onRefresh: () => context.read<SecurityOverviewCubit>().load(),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.all(AppSpacing.pagePadding),
            children: [
              if (state.realtimeError)
                _RealtimeNotice(
                  onRetry: () => context.read<SecurityOverviewCubit>().load(),
                ),
              _MetricsGrid(overview: overview),
              SizedBox(height: AppSpacing.lg),
              _DistributionCards(overview: overview),
              SizedBox(height: AppSpacing.lg),
              AppCard(
                title: 'secureguard.overview.activity'.tr(),
                child: _DailyActivityChart(days: overview.dailyActivity),
              ),
              SizedBox(height: AppSpacing.lg),
              AppCard(
                title: 'secureguard.overview.recent_events'.tr(),
                trailing: TextButton(
                  onPressed: onOpenEvents,
                  child: Text('secureguard.common.view_all'.tr()),
                ),
                child: overview.recentEvents.isEmpty
                    ? Text(
                        'secureguard.events.empty'.tr(),
                        style: context.textTheme.bodySmall?.copyWith(
                          color: context.colors.onSurfaceVariant,
                        ),
                      )
                    : Column(
                        children: [
                          for (final event in overview.recentEvents)
                            _RecentEventRow(event: event),
                        ],
                      ),
              ),
              SizedBox(height: AppSpacing.lg),
              AppCard(
                title: 'secureguard.overview.incident_queue'.tr(),
                trailing: TextButton(
                  onPressed: onOpenAlerts,
                  child: Text('secureguard.common.open'.tr()),
                ),
                child: Row(
                  spacing: AppSpacing.md,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _QueueStat(
                      label: 'secureguard.overview.open_incidents'.tr(),
                      value: securityCount(overview.openIncidents),
                    ),
                    _QueueStat(
                      label: 'secureguard.overview.resolved'.tr(),
                      value: securityCount(overview.resolvedIncidents),
                    ),
                    _QueueStat(
                      label: 'secureguard.overview.false_positives'.tr(),
                      value: securityCount(overview.falsePositives),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _MetricsGrid extends StatelessWidget {
  const _MetricsGrid({required this.overview});
  final SecurityOverview overview;

  @override
  Widget build(BuildContext context) {
    final metrics = [
      (
        label: 'secureguard.overview.total_events'.tr(),
        value: securityCount(overview.totalEvents),
      ),
      (
        label: 'secureguard.overview.total_alerts'.tr(),
        value: securityCount(overview.totalAlerts),
      ),
      (
        label: 'secureguard.overview.critical'.tr(),
        value: securityCount(overview.criticalAlerts),
      ),
      (
        label: 'secureguard.overview.high'.tr(),
        value: securityCount(overview.highAlerts),
      ),
      (
        label: 'secureguard.overview.blocked'.tr(),
        value: securityCount(overview.blockedOperations),
      ),
      (
        label: 'secureguard.overview.latency'.tr(),
        value: 'secureguard.overview.seconds'.tr(
          namedArgs: {
            'value': overview.detectionLatencySeconds.toStringAsFixed(1),
          },
        ),
      ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final width =
            constraints.maxWidth / MediaQuery.textScalerOf(context).scale(1);
        final columns = width >= 1120
            ? 6
            : width >= 560
            ? 3
            : width >= 256
            ? 2
            : 1;
        return Column(
          spacing: AppSpacing.ms,
          children: [
            for (var start = 0; start < metrics.length; start += columns)
              IntrinsicHeight(
                child: Row(
                  spacing: AppSpacing.ms,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final metric in metrics.skip(start).take(columns))
                      Expanded(
                        child: SecurityMetricTile(
                          label: metric.label,
                          value: metric.value,
                          accent:
                              metric == metrics[2] &&
                                  overview.criticalAlerts > 0
                              ? context.colors.error
                              : context.colors.onSurface,
                        ),
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

class _DistributionCards extends StatelessWidget {
  const _DistributionCards({required this.overview});
  final SecurityOverview overview;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final cards = [
          AppCard(
            title: 'secureguard.overview.by_severity'.tr(),
            child: SecurityCountBars(
              labelFor: (label) {
                final key = 'secureguard.severity.${label.toLowerCase()}';
                return context.trExists(key) ? context.tr(key) : label;
              },
              items: overview.eventsBySeverity,
            ),
          ),
          AppCard(
            title: 'secureguard.overview.by_category'.tr(),
            child: SecurityCountBars(
              labelFor: (label) {
                final key = 'secureguard.overview.categories.$label';
                return context.trExists(key) ? context.tr(key) : label;
              },
              items: overview.eventsByCategory,
            ),
          ),
          AppCard(
            title: 'secureguard.overview.by_source'.tr(),
            child: SecurityCountBars(items: overview.eventsBySource),
          ),
        ];
        if (constraints.maxWidth < 760) {
          return Column(spacing: AppSpacing.md, children: cards);
        }
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final card in cards) ...[
                Expanded(child: card),
                if (card != cards.last) SizedBox(width: AppSpacing.md),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _DailyActivityChart extends StatelessWidget {
  const _DailyActivityChart({required this.days});
  final List<SecurityDailyActivity> days;

  @override
  Widget build(BuildContext context) {
    if (days.isEmpty) {
      return Text(
        'secureguard.common.no_data'.tr(),
        style: context.textTheme.bodySmall?.copyWith(
          color: context.colors.onSurfaceVariant,
        ),
      );
    }
    final max = days.fold<int>(
      0,
      (value, day) => day.events > value ? day.events : value,
    );
    final date = DateFormat.MMMd(context.locale.languageCode)
      ..useNativeDigits = false;
    final style = context.textTheme.bodySmall?.copyWith(
      color: context.colors.onSurfaceVariant,
      fontFeatures: securityFigures,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final slot = constraints.maxWidth / days.length;
        final height = constraints.maxWidth >= 600 ? 160.0 : 104.0;
        final wide = slot >= MediaQuery.textScalerOf(context).scale(72);
        return Column(
          children: [
            Stack(
              alignment: Alignment.bottomCenter,
              children: [
                SizedBox(
                  height: height,
                  child: const Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Divider(),
                      Divider(),
                      Divider(),
                      Divider(),
                      Divider(),
                    ],
                  ),
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (final day in days)
                      Expanded(
                        child: Tooltip(
                          message:
                              '${date.format(day.day)} · ${securityCount(day.events)}',
                          child: SizedBox(
                            height:
                                height +
                                MediaQuery.textScalerOf(context).scale(32),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                if (slot >=
                                    MediaQuery.textScalerOf(context).scale(
                                      10 * securityCount(day.events).length + 4,
                                    ))
                                  Text(securityCount(day.events), style: style),
                                const SizedBox(height: 4),
                                Container(
                                  key: ValueKey(day.day),
                                  width: (slot * 0.56).clamp(0, 40).toDouble(),
                                  height: max == 0
                                      ? 0
                                      : height * day.events / max,
                                  decoration: BoxDecoration(
                                    color: day == days.last
                                        ? AppPalettes.amber
                                        : context.colors.onSurfaceVariant,
                                    borderRadius: const BorderRadius.vertical(
                                      top: Radius.circular(4),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
            SizedBox(height: AppSpacing.sm),
            if (wide)
              Row(
                children: [
                  for (final day in days)
                    Expanded(
                      child: Text(
                        date.format(day.day),
                        textAlign: TextAlign.center,
                        style: style,
                      ),
                    ),
                ],
              )
            else
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Text(date.format(days.first.day), style: style),
                  ),
                  if (days.length > 1)
                    Flexible(
                      child: Text(date.format(days.last.day), style: style),
                    ),
                ],
              ),
          ],
        );
      },
    );
  }
}

class _RecentEventRow extends StatelessWidget {
  const _RecentEventRow({required this.event});
  final SecurityEvent event;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: MediaQuery.textScalerOf(context).scale(88),
            child: SecuritySeverityChip(
              severity: event.severity,
              compact: true,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  event.eventType,
                  textDirection: TextDirection.ltr,
                  style: context.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  event.description,
                  textDirection: recordDirection(event.description),
                  textAlign:
                      recordDirection(event.description) ==
                          Directionality.of(context)
                      ? TextAlign.start
                      : TextAlign.end,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.textTheme.bodySmall?.copyWith(
                    color: context.colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            _time(event.createdAt),
            textDirection: TextDirection.ltr,
            style: context.textTheme.labelSmall?.copyWith(
              fontFeatures: securityFigures,
              color: context.colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _QueueStat extends StatelessWidget {
  const _QueueStat({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: context.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w500,
              fontFeatures: securityFigures,
            ),
          ),
          Text(
            label,
            style: context.textTheme.bodySmall?.copyWith(
              color: context.colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _RealtimeNotice extends StatelessWidget {
  const _RealtimeNotice({required this.onRetry});
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: EdgeInsets.only(bottom: AppSpacing.md),
      padding: EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: context.colors.errorContainer,
        borderRadius: AppBorders.sm,
      ),
      child: Row(
        children: [
          Icon(
            Icons.cloud_off_outlined,
            size: 18,
            color: context.colors.onErrorContainer,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'secureguard.common.realtime_offline'.tr(),
              style: context.textTheme.bodySmall?.copyWith(
                color: context.colors.onErrorContainer,
              ),
            ),
          ),
          TextButton(onPressed: onRetry, child: Text('common.retry'.tr())),
        ],
      ),
    );
  }
}

String _time(DateTime value) {
  final local = value.toLocal();
  return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
}
