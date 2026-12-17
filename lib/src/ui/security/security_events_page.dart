import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../data/models/security_guard.dart';
import '../../extensions/context_extension.dart';
import '../../shared/enums/button_enums.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_error_widget.dart';
import '../../shared/widgets/app_loading.dart';
import '../../theme/app_spacing.dart';
import 'security_cubits.dart';
import 'security_widgets.dart';

const _eventTypes = [
  'AUTH_LOGIN_SUCCESS',
  'AUTH_LOGIN_FAILURE',
  'AUTH_LOGOUT',
  'AUTH_PASSWORD_RECOVERY',
  'ACCESS_DENIED',
  'UNAUTHORIZED_RESOURCE_ACCESS',
  'ROLE_CHANGE_ATTEMPT',
  'ROLE_CHANGE_SUCCESS',
  'API_RATE_LIMIT',
  'SUSPICIOUS_REQUEST',
  'AI_INPUT_FLAGGED',
  'STORAGE_ACCESS_DENIED',
  'ACCOUNT_SECURITY_CHANGE',
  'SECURITY_CONFIG_CHANGE',
];

class SecurityEventsPage extends StatelessWidget {
  const SecurityEventsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<SecurityEventsCubit, SecurityEventsState>(
      builder: (context, state) {
        return RefreshIndicator(
          onRefresh: () => context.read<SecurityEventsCubit>().load(),
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(child: _Filters(state: state)),
              if (state.isLoading && state.items.isEmpty)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: AppLoading(message: 'secureguard.common.loading'),
                )
              else if (state.errorMessage != null && state.items.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: AppErrorWidget(
                    title: 'secureguard.errors.load'.tr(),
                    message: state.errorMessage!.tr(),
                    onRetry: () => context.read<SecurityEventsCubit>().load(),
                  ),
                )
              else if (state.items.isEmpty)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: AppEmptyState(
                    icon: Icons.receipt_long_outlined,
                    title: 'secureguard.events.empty',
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
                                        .read<SecurityEventsCubit>()
                                        .loadMore(),
                                  ),
                                ),
                              )
                            : const SizedBox(height: 24);
                      }
                      return Padding(
                        padding: EdgeInsets.only(bottom: AppSpacing.sm),
                        child: _EventCard(event: state.items[index]),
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
  final SecurityEventsState state;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<SecurityEventsCubit>();
    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.pagePadding,
        AppSpacing.md,
        AppSpacing.pagePadding,
        AppSpacing.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'secureguard.events.filters'.tr(),
            style: context.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              _Dropdown<String>(
                label: 'secureguard.events.type'.tr(),
                value: state.eventType,
                items: _eventTypes,
                itemLabel: (value) => value,
                onChanged: (value) => cubit.setFilters(
                  eventType: value,
                  severity: state.severity,
                  source: state.source,
                  outcome: state.outcome,
                ),
              ),
              _Dropdown<SecuritySeverity>(
                label: 'secureguard.events.severity'.tr(),
                value: state.severity,
                items: SecuritySeverity.values,
                itemLabel: (value) => value.translationKey.tr(context: context),
                onChanged: (value) => cubit.setFilters(
                  eventType: state.eventType,
                  severity: value,
                  source: state.source,
                  outcome: state.outcome,
                ),
              ),
              _Dropdown<SecurityOutcome>(
                label: 'secureguard.events.outcome'.tr(),
                value: state.outcome,
                items: SecurityOutcome.values,
                itemLabel: (value) => value.value,
                onChanged: (value) => cubit.setFilters(
                  eventType: state.eventType,
                  severity: state.severity,
                  source: state.source,
                  outcome: value,
                ),
              ),
              TextButton(
                onPressed: () => cubit.setFilters(clear: true),
                child: Text('secureguard.common.clear'.tr()),
              ),
            ],
          ),
          if (state.realtimeError)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'secureguard.common.realtime_offline'.tr(),
                style: context.textTheme.bodySmall?.copyWith(
                  color: context.colors.error,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Dropdown<T> extends StatelessWidget {
  const _Dropdown({
    required this.label,
    required this.value,
    required this.items,
    required this.itemLabel,
    required this.onChanged,
  });
  final String label;
  final T? value;
  final List<T> items;
  final String Function(T value) itemLabel;
  final ValueChanged<T?> onChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 220,
      child: DropdownButtonFormField<T?>(
        initialValue: value,
        isExpanded: true,
        decoration: InputDecoration(labelText: label, isDense: true),
        items: [
          DropdownMenuItem<T?>(
            value: null,
            child: Text('secureguard.common.all'.tr()),
          ),
          for (final item in items)
            DropdownMenuItem<T?>(value: item, child: Text(itemLabel(item))),
        ],
        onChanged: onChanged,
      ),
    );
  }
}

class _EventCard extends StatelessWidget {
  const _EventCard({required this.event});
  final SecurityEvent event;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SecuritySeverityChip(severity: event.severity),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  event.eventType,
                  style: context.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Text(
                _stamp(event.createdAt),
                style: context.textTheme.labelSmall?.copyWith(
                  color: context.colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(event.description, style: context.textTheme.bodyMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              _Meta(
                label: 'secureguard.events.source'.tr(),
                value: event.source,
              ),
              _Meta(
                label: 'secureguard.events.outcome'.tr(),
                value: event.outcome.value,
              ),
              if (event.actorId != null)
                _Meta(
                  label: 'secureguard.events.actor'.tr(),
                  value: _shortId(event.actorId!),
                ),
              if (event.targetType != null)
                _Meta(
                  label: 'secureguard.events.target'.tr(),
                  value: event.targetType!,
                ),
              _Meta(
                label: 'secureguard.events.trust'.tr(),
                value: event.trustLevel.value,
              ),
            ],
          ),
          if (event.isUnverified) ...[
            const SizedBox(height: 8),
            Text(
              'secureguard.events.unverified_note'.tr(),
              style: context.textTheme.bodySmall?.copyWith(
                color: context.appColors.warning,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Meta extends StatelessWidget {
  const _Meta({required this.label, required this.value});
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

String _stamp(DateTime value) {
  final local = value.toLocal();
  return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')} '
      '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
}

String _shortId(String value) =>
    value.length <= 12 ? value : '${value.substring(0, 8)}\u2026';
