import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../data/models/security_guard.dart';
import '../../data/repositories/security_repository.dart';
import '../../extensions/context_extension.dart';
import '../../shared/enums/button_enums.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_error_widget.dart';
import '../../shared/widgets/app_loading.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../theme/app_spacing.dart';
import 'security_cubits.dart';
import 'security_widgets.dart';

class SecurityAlertDetailPage extends StatelessWidget {
  const SecurityAlertDetailPage({super.key, required this.alertId});
  final String alertId;

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (context) =>
          SecurityAlertDetailCubit(context.read<SecurityRepository>(), alertId)
            ..load(),
      child: const _AlertDetailView(),
    );
  }
}

class _AlertDetailView extends StatefulWidget {
  const _AlertDetailView();

  @override
  State<_AlertDetailView> createState() => _AlertDetailViewState();
}

class _AlertDetailViewState extends State<_AlertDetailView> {
  final _notes = TextEditingController();

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  Future<void> _changeStatus(SecurityAlertStatus status) async {
    final error = await context.read<SecurityAlertDetailCubit>().updateStatus(
      status,
      _notes.text.trim().isEmpty ? null : _notes.text.trim(),
    );
    if (!mounted) return;
    if (error == null) {
      _notes.clear();
      context.showSuccessSnackBar('secureguard.alerts.status_saved'.tr());
    } else {
      context.showErrorSnackBar(error.tr());
    }
  }

  Future<void> _addNote() async {
    final notes = _notes.text.trim();
    if (notes.length < 3) {
      context.showErrorSnackBar('secureguard.alerts.note_required'.tr());
      return;
    }
    final error = await context.read<SecurityAlertDetailCubit>().addNote(notes);
    if (!mounted) return;
    if (error == null) {
      _notes.clear();
      context.showSuccessSnackBar('secureguard.alerts.note_saved'.tr());
    } else {
      context.showErrorSnackBar(error.tr());
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('secureguard.alerts.detail_title'.tr())),
      body: BlocBuilder<SecurityAlertDetailCubit, SecurityAlertDetailState>(
        builder: (context, state) {
          if (state.isLoading && state.detail == null) {
            return const AppLoading(message: 'secureguard.common.loading');
          }
          if (state.errorMessage != null && state.detail == null) {
            return AppErrorWidget(
              title: 'secureguard.errors.load'.tr(),
              message: state.errorMessage!.tr(),
              onRetry: () => context.read<SecurityAlertDetailCubit>().load(),
            );
          }
          final detail = state.detail;
          if (detail == null) {
            return const AppEmptyState(
              icon: Icons.search_off_outlined,
              title: 'secureguard.errors.not_found',
            );
          }
          final alert = detail.alert;
          return RefreshIndicator(
            onRefresh: () => context.read<SecurityAlertDetailCubit>().load(),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.all(AppSpacing.pagePadding),
              children: [
                _HeaderCard(alert: alert),
                SizedBox(height: AppSpacing.lg),
                AppCard(
                  title: 'secureguard.alerts.evidence'.tr(),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SecurityKeyValue(
                        label: 'secureguard.events.type'.tr(),
                        value: detail.event.eventType,
                      ),
                      SecurityKeyValue(
                        label: 'secureguard.events.severity'.tr(),
                        value: detail.event.severity.value,
                      ),
                      SecurityKeyValue(
                        label: 'secureguard.events.source'.tr(),
                        value: detail.event.source,
                      ),
                      SecurityKeyValue(
                        label: 'secureguard.events.outcome'.tr(),
                        value: detail.event.outcome.value,
                      ),
                      SecurityKeyValue(
                        label: 'secureguard.events.trust'.tr(),
                        value: detail.event.trustLevel.value,
                      ),
                      SecurityKeyValue(
                        label: 'secureguard.alerts.time'.tr(),
                        value: _stamp(detail.event.createdAt),
                      ),
                      Text(
                        detail.event.description,
                        style: context.textTheme.bodyMedium,
                      ),
                    ],
                  ),
                ),
                SizedBox(height: AppSpacing.lg),
                AppCard(
                  title: 'secureguard.alerts.rule'.tr(),
                  subtitle: detail.rule.ruleName,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SecurityKeyValue(
                        label: 'secureguard.events.type'.tr(),
                        value: detail.rule.eventType,
                      ),
                      SecurityKeyValue(
                        label: 'secureguard.rules.threshold'.tr(),
                        value: '${detail.rule.threshold}',
                      ),
                      SecurityKeyValue(
                        label: 'secureguard.rules.window'.tr(),
                        value: '${detail.rule.timeWindowSeconds}s',
                      ),
                      Text(
                        detail.rule.description,
                        style: context.textTheme.bodySmall?.copyWith(
                          color: context.colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(height: AppSpacing.lg),
                AppCard(
                  title: 'secureguard.alerts.score'.tr(),
                  child: Text(
                    detail.alert.scoreExplanation,
                    style: context.textTheme.bodyMedium,
                  ),
                ),
                SizedBox(height: AppSpacing.lg),
                if (detail.relatedEvents.isNotEmpty)
                  AppCard(
                    title: 'secureguard.alerts.related'.tr(),
                    child: Column(
                      children: [
                        for (final event in detail.relatedEvents)
                          _RelatedRow(event: event),
                      ],
                    ),
                  ),
                if (detail.relatedEvents.isNotEmpty)
                  SizedBox(height: AppSpacing.lg),
                AppCard(
                  title: 'secureguard.alerts.timeline'.tr(),
                  child: detail.history.isEmpty
                      ? Text(
                          'secureguard.alerts.no_history'.tr(),
                          style: context.textTheme.bodySmall?.copyWith(
                            color: context.colors.onSurfaceVariant,
                          ),
                        )
                      : Column(
                          children: [
                            for (final entry in detail.history)
                              _HistoryRow(entry: entry),
                          ],
                        ),
                ),
                SizedBox(height: AppSpacing.lg),
                AppCard(
                  title: 'secureguard.alerts.investigation'.tr(),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AppTextField(
                        label: 'secureguard.alerts.notes'.tr(),
                        controller: _notes,
                        maxLines: 4,
                        enabled: !state.isSaving,
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: AppSpacing.sm,
                        runSpacing: AppSpacing.sm,
                        children: [
                          if (alert.status == SecurityAlertStatus.newAlert ||
                              alert.status == SecurityAlertStatus.acknowledged)
                            AppButton(
                              label: 'secureguard.alerts.acknowledge'.tr(),
                              variant: ButtonVariant.outline,
                              isLoading: state.isSaving,
                              onPressed: state.isSaving
                                  ? null
                                  : () => _changeStatus(
                                      SecurityAlertStatus.acknowledged,
                                    ),
                            ),
                          if (alert.status != SecurityAlertStatus.resolved &&
                              alert.status != SecurityAlertStatus.falsePositive)
                            AppButton(
                              label: 'secureguard.alerts.investigate'.tr(),
                              variant: ButtonVariant.outline,
                              isLoading: state.isSaving,
                              onPressed: state.isSaving
                                  ? null
                                  : () => _changeStatus(
                                      SecurityAlertStatus.investigating,
                                    ),
                            ),
                          if (alert.status != SecurityAlertStatus.resolved &&
                              alert.status != SecurityAlertStatus.falsePositive)
                            AppButton(
                              label: 'secureguard.alerts.resolve'.tr(),
                              variant: ButtonVariant.success,
                              isLoading: state.isSaving,
                              onPressed: state.isSaving
                                  ? null
                                  : () => _changeStatus(
                                      SecurityAlertStatus.resolved,
                                    ),
                            ),
                          if (alert.status != SecurityAlertStatus.resolved &&
                              alert.status != SecurityAlertStatus.falsePositive)
                            AppButton(
                              label: 'secureguard.alerts.false_positive'.tr(),
                              variant: ButtonVariant.secondary,
                              isLoading: state.isSaving,
                              onPressed: state.isSaving
                                  ? null
                                  : () => _changeStatus(
                                      SecurityAlertStatus.falsePositive,
                                    ),
                            ),
                          AppButton(
                            label: 'secureguard.alerts.add_note'.tr(),
                            variant: ButtonVariant.ghost,
                            isLoading: state.isSaving,
                            onPressed: state.isSaving ? null : _addNote,
                          ),
                        ],
                      ),
                      if (state.actionError != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          state.actionError!.tr(),
                          style: context.textTheme.bodySmall?.copyWith(
                            color: context.colors.error,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _HeaderCard extends StatelessWidget {
  const _HeaderCard({required this.alert});
  final SecurityAlert alert;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SecuritySeverityChip(severity: alert.severity),
              const SizedBox(width: 8),
              SecurityStatusChip(status: alert.status),
              const Spacer(),
              Text(
                '${alert.riskScore}/100',
                style: context.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: alert.severity == SecuritySeverity.critical
                      ? context.colors.error
                      : context.colors.primary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            alert.title,
            style: context.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Text(alert.description, style: context.textTheme.bodyMedium),
          const SizedBox(height: 8),
          Text(
            '${alert.ruleId} \u00B7 ${alert.alertType} \u00B7 ${_stamp(alert.createdAt)}',
            style: context.textTheme.labelSmall?.copyWith(
              color: context.colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _RelatedRow extends StatelessWidget {
  const _RelatedRow({required this.event});
  final SecurityEvent event;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SecuritySeverityChip(severity: event.severity, compact: true),
          const SizedBox(width: 8),
          Expanded(
            child: Text(event.description, style: context.textTheme.bodySmall),
          ),
          const SizedBox(width: 8),
          Text(
            _stamp(event.createdAt),
            style: context.textTheme.labelSmall?.copyWith(
              color: context.colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({required this.entry});
  final IncidentHistoryEntry entry;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            entry.action == 'NOTE'
                ? Icons.sticky_note_2_outlined
                : Icons.swap_horiz_rounded,
            size: 18,
            color: context.colors.primary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.action,
                  style: context.textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (entry.previousStatus != null && entry.newStatus != null)
                  Text(
                    '${entry.previousStatus} \u2192 ${entry.newStatus}',
                    style: context.textTheme.labelSmall?.copyWith(
                      color: context.colors.onSurfaceVariant,
                    ),
                  ),
                if (entry.investigationNotes != null)
                  Text(
                    entry.investigationNotes!,
                    style: context.textTheme.bodySmall,
                  ),
              ],
            ),
          ),
          Text(
            _stamp(entry.createdAt),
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
