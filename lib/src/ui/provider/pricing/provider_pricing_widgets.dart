import '../../../data/models/maintenance.dart';
import '../../../imports/imports.dart';
import '../../marketplace/marketplace_widgets.dart';
import 'provider_pricing_cubit.dart';

class ProviderRateTerms extends StatelessWidget {
  const ProviderRateTerms({
    super.key,
    required this.type,
    required this.inspectionFeeMinor,
    required this.inclusions,
    required this.exclusions,
    required this.scopeRates,
  });
  final ApplianceType type;
  final int inspectionFeeMinor;
  final String inclusions;
  final String exclusions;
  final List<RepairScopeRate> scopeRates;

  String _scopeValue(BuildContext context, RepairScope scope) {
    final rate = scopeRates.where((rate) => rate.scope == scope).firstOrNull;
    return rate == null
        ? 'maintenance.pricing.rate_unavailable'.tr()
        : 'maintenance.pricing.range_value'.tr(
            namedArgs: {
              'minimum': marketplaceMoney(context, rate.minAmountMinor),
              'maximum': marketplaceMoney(context, rate.maxAmountMinor),
            },
          );
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        'maintenance.pricing.inspection_fee'.tr(),
        style: context.textTheme.labelLarge,
      ),
      SizedBox(height: AppSpacing.xs),
      Text(
        marketplaceMoney(context, inspectionFeeMinor),
        style: context.textTheme.headlineSmall,
      ),
      SizedBox(height: AppSpacing.md),
      Text(
        'maintenance.pricing.inclusions'.tr(),
        style: context.textTheme.labelLarge,
      ),
      SizedBox(height: AppSpacing.xs),
      Text(inclusions),
      SizedBox(height: AppSpacing.md),
      Text(
        'maintenance.pricing.exclusions'.tr(),
        style: context.textTheme.labelLarge,
      ),
      SizedBox(height: AppSpacing.xs),
      Text(
        exclusions.isEmpty
            ? 'maintenance.pricing.no_exclusions'.tr()
            : exclusions,
      ),
      SizedBox(height: AppSpacing.md),
      Text(
        'maintenance.pricing.repair_rates'.tr(),
        style: context.textTheme.titleSmall,
      ),
      for (final scope in type.scopes) ...[
        SizedBox(height: AppSpacing.sm),
        Text(scope.labelKey.tr()),
        Text(_scopeValue(context, scope), style: context.textTheme.bodySmall),
      ],
      SizedBox(height: AppSpacing.md),
      Text(
        'maintenance.pricing.separate_fee'.tr(),
        style: context.textTheme.bodySmall,
      ),
    ],
  );
}

class ProviderPublishedSnapshot extends StatelessWidget {
  const ProviderPublishedSnapshot({
    super.key,
    required this.version,
    required this.isDemo,
  });
  final ProviderRateVersion version;
  final bool isDemo;

  @override
  Widget build(BuildContext context) => AppCard(
    key: ValueKey('maintenance-published-${version.id}'),
    color: context.colors.surfaceContainerHighest,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'maintenance.pricing.published_snapshot'.tr(),
          style: context.textTheme.titleMedium,
        ),
        SizedBox(height: AppSpacing.sm),
        Text('maintenance.pricing.snapshot_note'.tr()),
        SizedBox(height: AppSpacing.sm),
        Text(
          (isDemo || version.isSample
                  ? 'maintenance.pricing.sample_source'
                  : 'maintenance.pricing.provider_source')
              .tr(),
          style: context.textTheme.labelLarge,
        ),
        SizedBox(height: AppSpacing.md),
        Text(
          'maintenance.pricing.published_at'.tr(
            namedArgs: {'date': marketplaceDate(context, version.publishedAt)},
          ),
        ),
        SizedBox(height: AppSpacing.xs),
        Text(
          'maintenance.pricing.valid_until'.tr(
            namedArgs: {'date': marketplaceDate(context, version.validUntil)},
          ),
        ),
        SizedBox(height: AppSpacing.xs),
        Text(
          'maintenance.pricing.version'.tr(
            namedArgs: {
              'revision': marketplaceNumber(context, version.revision),
            },
          ),
        ),
        SizedBox(height: AppSpacing.lg),
        ProviderRateTerms(
          type: version.type,
          inspectionFeeMinor: version.inspectionFeeMinor,
          inclusions: version.inclusions,
          exclusions: version.exclusions,
          scopeRates: version.scopeRates,
        ),
      ],
    ),
  );
}

class ProviderRateEditor extends StatelessWidget {
  const ProviderRateEditor({
    super.key,
    required this.state,
    required this.isDemo,
    required this.onCancel,
  });
  final ProviderPricingState state;
  final bool isDemo;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<ProviderPricingCubit>();
    final draft = state.draft!;
    final existing = draft.expectedRevision != 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                (existing
                        ? 'maintenance.pricing.edit'
                        : 'maintenance.pricing.add')
                    .tr(),
                style: context.textTheme.titleLarge,
              ),
              SizedBox(height: AppSpacing.sm),
              Text('maintenance.pricing.private_note'.tr()),
              SizedBox(height: AppSpacing.lg),
              DropdownButtonFormField<ApplianceType>(
                key: const ValueKey('maintenance-rate-type'),
                initialValue: draft.type,
                isExpanded: true,
                itemHeight: null,
                decoration: InputDecoration(
                  labelText: 'maintenance.appliances.type'.tr(),
                ),
                items: [
                  for (final type
                      in existing ? [draft.type] : state.editorTypes)
                    DropdownMenuItem(
                      value: type,
                      child: Text(type.labelKey.tr()),
                    ),
                ],
                onChanged: !existing && state.canEdit
                    ? (type) {
                        if (type != null) cubit.setType(type);
                      }
                    : null,
              ),
              SizedBox(height: AppSpacing.formFieldGap),
              DropdownButtonFormField<String>(
                key: const ValueKey('maintenance-rate-city'),
                initialValue: draft.city,
                isExpanded: true,
                itemHeight: null,
                decoration: InputDecoration(
                  labelText: 'maintenance.pricing.area'.tr(),
                ),
                items: [
                  for (final city
                      in existing ? [draft.city] : state.editorAreas)
                    DropdownMenuItem(value: city, child: Text(city)),
                ],
                onChanged: !existing && state.canEdit
                    ? (city) {
                        if (city != null) cubit.setCity(city);
                      }
                    : null,
              ),
              SizedBox(height: AppSpacing.sm),
              Text(
                (existing
                        ? 'maintenance.pricing.immutable_identity'
                        : 'maintenance.pricing.type_change_note')
                    .tr(),
                style: context.textTheme.bodySmall,
              ),
              SizedBox(height: AppSpacing.lg),
              Text('maintenance.pricing.money_guidance'.tr()),
              SizedBox(height: AppSpacing.md),
              AppTextField(
                key: const ValueKey('maintenance-inspection-fee'),
                label: 'maintenance.pricing.inspection_fee_input'.tr(),
                initialValue: draft.inspectionFee,
                enabled: state.canEdit,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                textInputAction: TextInputAction.next,
                autocorrect: false,
                enableSuggestions: false,
                onChanged: (value) => cubit.update(inspectionFee: value),
              ),
              SizedBox(height: AppSpacing.formFieldGap),
              AppTextField(
                key: const ValueKey('maintenance-inclusions'),
                label: 'maintenance.pricing.inclusions'.tr(),
                initialValue: draft.inclusions,
                enabled: state.canEdit,
                minLines: 3,
                maxLines: 6,
                maxLength: 1000,
                keyboardType: TextInputType.multiline,
                onChanged: (value) => cubit.update(inclusions: value),
              ),
              SizedBox(height: AppSpacing.formFieldGap),
              AppTextField(
                key: const ValueKey('maintenance-exclusions'),
                label: 'maintenance.pricing.exclusions_input'.tr(),
                initialValue: draft.exclusions,
                enabled: state.canEdit,
                minLines: 2,
                maxLines: 6,
                maxLength: 1000,
                keyboardType: TextInputType.multiline,
                onChanged: (value) => cubit.update(exclusions: value),
              ),
              SizedBox(height: AppSpacing.sm),
              Text(
                'maintenance.pricing.terms_guidance'.tr(),
                style: context.textTheme.bodySmall,
              ),
              SizedBox(height: AppSpacing.lg),
              Text(
                'maintenance.pricing.repair_rates'.tr(),
                style: context.textTheme.titleMedium,
              ),
              SizedBox(height: AppSpacing.sm),
              Text('maintenance.pricing.blank_rates'.tr()),
              for (final scope in state.editableScopes) ...[
                SizedBox(height: AppSpacing.lg),
                Text(scope.labelKey.tr(), style: context.textTheme.titleSmall),
                SizedBox(height: AppSpacing.md),
                AppTextField(
                  key: ValueKey('maintenance-${scope.wireName}-minimum'),
                  label: 'maintenance.pricing.minimum'.tr(),
                  initialValue: state.scopeDraft(scope).minimum,
                  enabled: state.canEdit,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  textInputAction: TextInputAction.next,
                  autocorrect: false,
                  enableSuggestions: false,
                  onChanged: (value) =>
                      cubit.updateScope(scope, minimum: value),
                ),
                SizedBox(height: AppSpacing.formFieldGap),
                AppTextField(
                  key: ValueKey('maintenance-${scope.wireName}-maximum'),
                  label: 'maintenance.pricing.maximum'.tr(),
                  initialValue: state.scopeDraft(scope).maximum,
                  enabled: state.canEdit,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  textInputAction: TextInputAction.next,
                  autocorrect: false,
                  enableSuggestions: false,
                  onChanged: (value) =>
                      cubit.updateScope(scope, maximum: value),
                ),
              ],
              SizedBox(height: AppSpacing.lg),
              if (state.dirty) ...[
                Text(
                  'maintenance.unsaved'.tr(),
                  style: context.textTheme.bodySmall,
                ),
                SizedBox(height: AppSpacing.md),
              ],
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  AppButton(
                    key: const ValueKey('maintenance-save-rate'),
                    label: 'maintenance.pricing.save'.tr(),
                    isLoading: state.operation == PricingOperation.saving,
                    onPressed: state.canEdit
                        ? () {
                            context.hideKeyboard();
                            cubit.save();
                          }
                        : null,
                  ),
                  AppButton(
                    key: const ValueKey('maintenance-close-editor'),
                    label: 'common.cancel'.tr(),
                    variant: ButtonVariant.outline,
                    onPressed: state.busy || state.uncertain ? null : onCancel,
                  ),
                ],
              ),
            ],
          ),
        ),
        if (state.editingCard?.publishedVersion != null) ...[
          SizedBox(height: AppSpacing.lg),
          ProviderPublishedSnapshot(
            version: state.editingCard!.publishedVersion!,
            isDemo: isDemo,
          ),
        ],
      ],
    );
  }
}
