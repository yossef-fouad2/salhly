import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../data/models/security_guard.dart';
import '../../extensions/context_extension.dart';
import '../../services/copy_service.dart';
import '../../shared/enums/button_enums.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_error_widget.dart';
import '../../shared/widgets/app_loading.dart';
import '../../theme/app_spacing.dart';
import 'security_cubits.dart';
import 'security_widgets.dart';

class SecurityReportsPage extends StatelessWidget {
  const SecurityReportsPage({super.key, required this.isDemo});

  final bool isDemo;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<SecurityReportsCubit, SecurityReportsState>(
      builder: (context, state) {
        if (state.isLoading && state.report == null) {
          return const AppLoading(message: 'secureguard.common.loading');
        }
        if (state.errorMessage != null && state.report == null) {
          return AppErrorWidget(
            title: 'secureguard.errors.load'.tr(),
            message: state.errorMessage!.tr(),
            onRetry: () => context.read<SecurityReportsCubit>().load(),
          );
        }
        final report = state.report;
        if (report == null) {
          return const AppEmptyState(
            icon: Icons.assessment_outlined,
            title: 'secureguard.reports.empty',
          );
        }
        return RefreshIndicator(
          onRefresh: () => context.read<SecurityReportsCubit>().load(),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.all(AppSpacing.pagePadding),
            children: [
              Text(
                'secureguard.reports.generated'.tr(
                  namedArgs: {'time': _stamp(report.generatedAt)},
                ),
                style: context.textTheme.bodySmall?.copyWith(
                  color: context.colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  AppButton(
                    label: 'secureguard.reports.run_detection'.tr(),
                    variant: ButtonVariant.outline,
                    isLoading: state.isRunning,
                    onPressed: state.isRunning
                        ? null
                        : () => _runDetection(context),
                  ),
                  AppButton(
                    label: 'secureguard.reports.export'.tr(),
                    variant: ButtonVariant.outline,
                    onPressed: () => _export(context, report),
                  ),
                ],
              ),
              SizedBox(height: AppSpacing.md),
              LayoutBuilder(
                builder: (context, constraints) {
                  final columns = constraints.maxWidth > 760 ? 3 : 2;
                  final gap = AppSpacing.md;
                  final width =
                      (constraints.maxWidth - gap * (columns - 1)) / columns;
                  final tiles = [
                    (
                      'secureguard.reports.detection_rate',
                      '${report.detectionRatePercent.toStringAsFixed(1)}%',
                      Icons.radar_outlined,
                    ),
                    (
                      'secureguard.reports.false_positive_rate',
                      '${report.falsePositiveRatePercent.toStringAsFixed(1)}%',
                      Icons.rule_folder_outlined,
                    ),
                    (
                      'secureguard.reports.prevention_rate',
                      '${report.preventionRatePercent.toStringAsFixed(1)}%',
                      Icons.shield_outlined,
                    ),
                    (
                      'secureguard.reports.latency',
                      '${report.detectionLatencySeconds.toStringAsFixed(1)}s',
                      Icons.timer_outlined,
                    ),
                    (
                      'secureguard.overview.total_events',
                      '${report.totalEvents}',
                      Icons.receipt_long_outlined,
                    ),
                    (
                      'secureguard.overview.total_alerts',
                      '${report.totalAlerts}',
                      Icons.notifications_active_outlined,
                    ),
                  ];
                  return Wrap(
                    spacing: gap,
                    runSpacing: gap,
                    children: [
                      for (final tile in tiles)
                        SizedBox(
                          width: width,
                          child: SecurityMetricTile(
                            label: tile.$1.tr(),
                            value: tile.$2,
                            icon: tile.$3,
                            accent: context.colors.primary,
                          ),
                        ),
                    ],
                  );
                },
              ),
              SizedBox(height: AppSpacing.lg),
              LayoutBuilder(
                builder: (context, constraints) {
                  final severity = AppCard(
                    title: 'secureguard.reports.severity_distribution'.tr(),
                    child: SecurityCountBars(
                      title: 'secureguard.alerts.title'.tr(),
                      items: report.severityDistribution,
                    ),
                  );
                  final status = AppCard(
                    title: 'secureguard.reports.status_distribution'.tr(),
                    child: SecurityCountBars(
                      title: 'secureguard.alerts.title'.tr(),
                      items: report.statusDistribution,
                    ),
                  );
                  if (constraints.maxWidth < 720) {
                    return Column(
                      children: [
                        severity,
                        SizedBox(height: AppSpacing.md),
                        status,
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: severity),
                      SizedBox(width: AppSpacing.md),
                      Expanded(child: status),
                    ],
                  );
                },
              ),
              SizedBox(height: AppSpacing.lg),
              AppCard(
                title: 'secureguard.reports.test_results'.tr(),
                subtitle: 'secureguard.reports.test_note'.tr(),
                trailing: const SecurityTestDataBadge(live: false),
                child: report.testScenarios.isEmpty
                    ? Text(
                        'secureguard.reports.no_test_results'.tr(),
                        style: context.textTheme.bodySmall?.copyWith(
                          color: context.colors.onSurfaceVariant,
                        ),
                      )
                    : Column(
                        children: [
                          for (final result in report.testScenarios)
                            _TestResultRow(result: result),
                        ],
                      ),
              ),
              if (isDemo) ...[
                SizedBox(height: AppSpacing.lg),
                Text(
                  'secureguard.reports.demo_note'.tr(),
                  style: context.textTheme.bodySmall?.copyWith(
                    color: context.appColors.warning,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Future<void> _runDetection(BuildContext context) async {
    final error = await context.read<SecurityReportsCubit>().runDetection();
    if (!context.mounted) return;
    if (error == null) {
      context.showSuccessSnackBar('secureguard.reports.run_result'.tr());
    } else {
      context.showErrorSnackBar(error.tr());
    }
  }

  Future<void> _export(BuildContext context, SecurityReport report) async {
    final buffer = StringBuffer()
      ..writeln('# Salahly SecureGuard security assessment')
      ..writeln()
      ..writeln('Generated: ${report.generatedAt.toIso8601String()}')
      ..writeln('Total events: ${report.totalEvents}')
      ..writeln('Total alerts: ${report.totalAlerts}')
      ..writeln('Suspicious events: ${report.suspiciousEvents}')
      ..writeln('Detection rate: ${report.detectionRatePercent}%')
      ..writeln('False positive rate: ${report.falsePositiveRatePercent}%')
      ..writeln('Prevention rate: ${report.preventionRatePercent}%')
      ..writeln('Blocked operations: ${report.blockedOperations}')
      ..writeln('Detection latency: ${report.detectionLatencySeconds} seconds')
      ..writeln()
      ..writeln('## Alert severity distribution');
    for (final item in report.severityDistribution) {
      buffer.writeln('- ${item.label}: ${item.count}');
    }
    buffer
      ..writeln()
      ..writeln('## Alert status distribution');
    for (final item in report.statusDistribution) {
      buffer.writeln('- ${item.label}: ${item.count}');
    }
    buffer
      ..writeln()
      ..writeln('## Controlled test evidence');
    if (report.testScenarios.isEmpty) {
      buffer.writeln(
        '- No controlled test results recorded in this environment.',
      );
    } else {
      for (final result in report.testScenarios) {
        buffer.writeln(
          '- ${result.scenarioCode} (${result.environment}): '
          '${result.passed ? 'PASS' : 'FAIL'} \u2013 ${result.details}',
        );
      }
    }
    final copied = await CopyService.instance.copy(buffer.toString());
    if (!context.mounted) return;
    copied.fold(
      (failure) => context.showErrorSnackBar(failure.message.tr()),
      (_) => context.showSuccessSnackBar('secureguard.reports.copied'.tr()),
    );
  }
}

class _TestResultRow extends StatelessWidget {
  const _TestResultRow({required this.result});
  final SecurityTestResult result;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            result.passed ? Icons.check_circle_outline : Icons.cancel_outlined,
            size: 20,
            color: result.passed
                ? context.appColors.success
                : context.colors.error,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${result.scenarioCode} \u00B7 ${result.environment.toUpperCase()}',
                  style: context.textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(result.details, style: context.textTheme.bodySmall),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            _stamp(result.executedAt),
            style: context.textTheme.labelSmall?.copyWith(
              color: context.colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

String _stamp(DateTime value) {
  final local = value.toLocal();
  return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')} '
      '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
}
