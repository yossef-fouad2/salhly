import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';

import '../../data/models/security_guard.dart';
import '../../extensions/context_extension.dart';
import '../../theme/theme_constants.dart';

const securityFigures = [FontFeature.tabularFigures()];

String securityCount(int value) =>
    NumberFormat.decimalPattern('en').format(value);

TextDirection recordDirection(String text) =>
    Bidi.detectRtlDirectionality(text) ? TextDirection.rtl : TextDirection.ltr;

class SecuritySeverityChip extends StatelessWidget {
  const SecuritySeverityChip({
    super.key,
    required this.severity,
    this.compact = false,
  });
  final SecuritySeverity severity;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final mark = switch (severity) {
      SecuritySeverity.critical => colors.error,
      SecuritySeverity.high => context.appColors.warning,
      SecuritySeverity.medium => colors.onSurfaceVariant,
      SecuritySeverity.low => colors.outline,
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(width: 4, height: 12, color: mark),
        SizedBox(width: AppSpacing.sm),
        Flexible(
          child: Text(
            severity.translationKey.tr(context: context),
            style:
                (compact
                        ? context.textTheme.labelSmall
                        : context.textTheme.labelMedium)
                    ?.copyWith(
                      color: colors.onSurface,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      letterSpacing: 0,
                    ),
          ),
        ),
      ],
    );
  }
}

class SecurityStatusChip extends StatelessWidget {
  const SecurityStatusChip({super.key, required this.status});
  final SecurityAlertStatus status;

  @override
  Widget build(BuildContext context) {
    return Text(
      status.translationKey.tr(context: context),
      style: context.textTheme.labelMedium?.copyWith(
        color: context.colors.onSurfaceVariant,
        fontWeight: FontWeight.w400,
        letterSpacing: 0,
      ),
    );
  }
}

class SecurityMetricTile extends StatelessWidget {
  const SecurityMetricTile({
    super.key,
    required this.label,
    required this.value,
    this.icon,
    this.accent,
    this.caption,
  });
  final String label;
  final String value;
  final IconData? icon;
  final Color? accent;
  final String? caption;

  @override
  Widget build(BuildContext context) {
    final color = accent ?? context.colors.primary;
    return Container(
      padding: EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: context.colors.surfaceContainerLowest,
        borderRadius: AppBorders.lg,
        border: Border.all(color: context.colors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (icon != null) ...[
                Icon(icon, size: 18, color: color),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  label,
                  style: context.textTheme.labelMedium?.copyWith(
                    color: context.colors.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: AppSpacing.xs),
          Text(
            value,
            style: context.textTheme.headlineSmall?.copyWith(
              fontSize: 28,
              fontWeight: FontWeight.w500,
              fontFeatures: securityFigures,
              color: color,
            ),
          ),
          if (caption != null) ...[
            const SizedBox(height: 4),
            Text(
              caption!,
              style: context.textTheme.bodySmall?.copyWith(
                color: context.colors.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class SecuritySectionHeader extends StatelessWidget {
  const SecuritySectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
  });
  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: context.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle!,
                  style: context.textTheme.bodySmall?.copyWith(
                    color: context.colors.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        ?trailing,
      ],
    );
  }
}

class SecurityCountBars extends StatelessWidget {
  const SecurityCountBars({
    super.key,
    this.title,
    required this.items,
    this.labelFor,
    this.emptyLabel = 'secureguard.common.no_data',
  });
  final String? title;
  final String Function(String)? labelFor;
  final List<SecurityCount> items;
  final String emptyLabel;

  @override
  Widget build(BuildContext context) {
    final max = items.fold<int>(
      0,
      (max, item) => item.count > max ? item.count : max,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title != null) ...[
          Text(
            title!,
            style: context.textTheme.labelLarge?.copyWith(
              color: context.colors.onSurfaceVariant,
            ),
          ),
          SizedBox(height: AppSpacing.sm),
        ],
        if (items.isEmpty)
          Text(
            emptyLabel.tr(context: context),
            style: context.textTheme.bodySmall?.copyWith(
              color: context.colors.onSurfaceVariant,
            ),
          )
        else
          for (final item in items) ...[
            if (item != items.first) SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                Expanded(
                  flex: 5,
                  child: Text(
                    labelFor?.call(item.label) ?? item.label,
                    style: context.textTheme.bodySmall,
                  ),
                ),
                SizedBox(width: AppSpacing.sm),
                Expanded(
                  flex: 4,
                  child: ClipRRect(
                    borderRadius: AppBorders.xs,
                    child: LinearProgressIndicator(
                      value: max == 0 ? 0 : item.count / max,
                      minHeight: 4,
                      color: context.colors.onSurfaceVariant,
                      backgroundColor: context.colors.outlineVariant,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: Text(
                    securityCount(item.count),
                    textAlign: TextAlign.end,
                    style: context.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w500,
                      fontFeatures: securityFigures,
                    ),
                  ),
                ),
              ],
            ),
          ],
      ],
    );
  }
}

class SecurityTestDataBadge extends StatelessWidget {
  const SecurityTestDataBadge({super.key, this.live = false});
  final bool live;

  @override
  Widget build(BuildContext context) {
    return Center(
      widthFactor: 1,
      child: Text(
        (live ? 'secureguard.common.live_data' : 'secureguard.common.demo_data')
            .tr(context: context),
        style: context.textTheme.labelSmall?.copyWith(
          color: context.colors.onSurfaceVariant,
          fontWeight: FontWeight.w500,
          letterSpacing: 0,
        ),
      ),
    );
  }
}

class SecurityKeyValue extends StatelessWidget {
  const SecurityKeyValue({super.key, required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 116,
            child: Text(
              label,
              style: context.textTheme.bodySmall?.copyWith(
                color: context.colors.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: SelectableText(value, style: context.textTheme.bodySmall),
          ),
        ],
      ),
    );
  }
}
