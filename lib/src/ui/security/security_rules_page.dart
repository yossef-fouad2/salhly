import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../data/models/security_guard.dart';
import '../../extensions/context_extension.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_error_widget.dart';
import '../../shared/widgets/app_loading.dart';
import '../../theme/app_spacing.dart';
import 'security_cubits.dart';
import 'security_widgets.dart';

class SecurityRulesPage extends StatelessWidget {
  const SecurityRulesPage({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<SecurityRulesCubit, SecurityRulesState>(
      builder: (context, state) {
        if (state.isLoading && state.items.isEmpty) {
          return const AppLoading(message: 'secureguard.common.loading');
        }
        if (state.errorMessage != null && state.items.isEmpty) {
          return AppErrorWidget(
            title: 'secureguard.errors.load'.tr(),
            message: state.errorMessage!.tr(),
            onRetry: () => context.read<SecurityRulesCubit>().load(),
          );
        }
        if (state.items.isEmpty) {
          return const AppEmptyState(
            icon: Icons.rule_outlined,
            title: 'secureguard.rules.empty',
          );
        }
        return RefreshIndicator(
          onRefresh: () => context.read<SecurityRulesCubit>().load(),
          child: ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.all(AppSpacing.pagePadding),
            itemCount: state.items.length,
            itemBuilder: (context, index) {
              final rule = state.items[index];
              return Padding(
                padding: EdgeInsets.only(bottom: AppSpacing.sm),
                child: _RuleCard(rule: rule, busy: state.busyRuleId == rule.id),
              );
            },
          ),
        );
      },
    );
  }
}

class _RuleCard extends StatelessWidget {
  const _RuleCard({required this.rule, required this.busy});
  final DetectionRule rule;
  final bool busy;

  Future<void> _toggle(BuildContext context, bool enabled) async {
    final error = await context.read<SecurityRulesCubit>().update(
      rule,
      enabled: enabled,
    );
    if (!context.mounted) return;
    if (error == null) {
      context.showSuccessSnackBar('secureguard.rules.saved'.tr());
    } else {
      context.showErrorSnackBar(error.tr());
    }
  }

  Future<void> _edit(BuildContext context) async {
    final threshold = TextEditingController(text: '${rule.threshold}');
    final window = TextEditingController(text: '${rule.timeWindowSeconds}');
    final saved = await context.showAppDialog<bool>(
      builder: (dialogContext) => AlertDialog(
        title: Text('secureguard.rules.edit'.tr()),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                rule.description,
                style: dialogContext.textTheme.bodySmall?.copyWith(
                  color: dialogContext.colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: threshold,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'secureguard.rules.threshold'.tr(),
                  helperText: '1\u201310000',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: window,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'secureguard.rules.window_seconds'.tr(),
                  helperText: '60\u2013604800',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text('common.cancel'.tr()),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text('common.save'.tr()),
          ),
        ],
      ),
    );
    final thresholdValue = int.tryParse(threshold.text);
    final windowValue = int.tryParse(window.text);
    threshold.dispose();
    window.dispose();
    if (saved != true || !context.mounted) return;
    if (thresholdValue == null || windowValue == null) {
      context.showErrorSnackBar('secureguard.rules.invalid_numbers'.tr());
      return;
    }
    final error = await context.read<SecurityRulesCubit>().update(
      rule,
      threshold: thresholdValue,
      windowSeconds: windowValue,
    );
    if (!context.mounted) return;
    if (error == null) {
      context.showSuccessSnackBar('secureguard.rules.saved'.tr());
    } else {
      context.showErrorSnackBar(error.tr());
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${rule.id} \u00B7 ${rule.ruleName}',
                  style: context.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              SecuritySeverityChip(severity: rule.severity),
              const SizedBox(width: 8),
              Switch(
                value: rule.enabled,
                onChanged: busy ? null : (value) => _toggle(context, value),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            rule.description,
            style: context.textTheme.bodySmall?.copyWith(
              color: context.colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 12,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _RuleFact(
                label: 'secureguard.rules.event'.tr(),
                value: rule.eventType,
              ),
              _RuleFact(
                label: 'secureguard.rules.threshold'.tr(),
                value: '${rule.threshold}',
              ),
              _RuleFact(
                label: 'secureguard.rules.window'.tr(),
                value: '${rule.timeWindowSeconds}s',
              ),
              _RuleFact(
                label: 'secureguard.rules.enabled'.tr(),
                value: rule.enabled ? 'ON' : 'OFF',
              ),
              OutlinedButton(
                onPressed: busy ? null : () => _edit(context),
                child: Text('secureguard.rules.edit'.tr()),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RuleFact extends StatelessWidget {
  const _RuleFact({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: context.colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        '$label: $value',
        style: context.textTheme.labelSmall?.copyWith(
          color: context.colors.onSurfaceVariant,
        ),
      ),
    );
  }
}
