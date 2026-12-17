import '../../data/models/grounded_estimate.dart';
import '../../imports/imports.dart';
import 'service_request_form_cubit.dart';

class RequestEstimatePanel extends StatelessWidget {
  const RequestEstimatePanel({super.key, this.requireCity = false});

  final bool requireCity;

  @override
  Widget build(BuildContext context) {
    final view = context.select((ServiceRequestFormCubit cubit) {
      final state = cubit.state;
      return (
        hasDescription: state.hasEstimateDescription,
        city: state.draft.city.trim(),
        scope: state.estimateScope,
        input: state.estimateInput,
        fromPhoto: state.estimateFromPhoto,
        mismatch: state.estimateCategoryMismatch,
        estimate: state.estimate,
        loading: state.estimateLoading,
        message: state.estimateMessage,
        canEdit: state.canEdit,
      );
    });
    if (!view.hasDescription || (requireCity && view.city.isEmpty)) {
      return const SizedBox.shrink();
    }

    final scope = view.scope;
    final estimate = view.estimate;
    final average = estimate?.averageAmountMinor;
    final locale = context.locale.toString();
    late final decimal = NumberFormat('#,##0.00', locale);
    String money(int minor) => decimal.format(minor / 100);
    String range(int min, int max) =>
        'estimates.range'.tr(namedArgs: {'min': money(min), 'max': money(max)});

    String? status;
    if (scope == null) {
      status = 'estimates.no_match';
    } else if (view.input == null) {
      status = 'estimates.unsupported';
    } else if (view.city.isEmpty || view.input?.valid == false) {
      status = 'estimates.need_city';
    } else if (view.message != null) {
      status = 'estimates.load_failed';
    } else if (view.loading) {
      status = 'estimates.loading';
    } else if (estimate == null) {
      status = 'estimates.pending';
    } else if (average == null) {
      status = 'estimates.unavailable';
    }

    final noteStyle = context.textTheme.bodyMedium?.copyWith(
      color: context.colors.onSurfaceVariant,
    );
    return AppCard(
      key: const ValueKey('request-estimate-panel'),
      margin: EdgeInsets.only(top: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            liveRegion: average != null,
            child: average == null
                ? Text(
                    'estimates.title'.tr(),
                    style: context.textTheme.titleMedium,
                  )
                : Text(
                    'estimates.average'.tr(
                      namedArgs: {'amount': money(average)},
                    ),
                    key: const ValueKey('estimate-average'),
                    style: context.textTheme.headlineSmall,
                  ),
          ),
          if (estimate?.sources.any((source) => source.version.isSample) ==
              true)
            Text('estimates.sample'.tr(), style: context.textTheme.labelLarge),
          SizedBox(height: AppSpacing.sm),
          if (scope != null) ...[
            Text(
              view.city.isEmpty
                  ? scope.labelKey.tr()
                  : 'estimates.scope_city'.tr(
                      namedArgs: {
                        'scope': scope.labelKey.tr(),
                        'city': view.city,
                      },
                    ),
              style: context.textTheme.titleMedium,
            ),
            Text(
              (view.fromPhoto
                      ? 'estimates.photo_match'
                      : 'estimates.text_match')
                  .tr(),
              style: noteStyle,
            ),
            if (view.mismatch) Text('estimates.category_mismatch'.tr()),
            SizedBox(height: AppSpacing.sm),
          ],
          if (status != null)
            Semantics(liveRegion: true, child: Text(status.tr())),
          if (view.message != null &&
              view.input?.valid == true &&
              !view.loading)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                key: const ValueKey('estimate-retry'),
                onPressed: view.canEdit
                    ? context.read<ServiceRequestFormCubit>().previewEstimate
                    : null,
                icon: const Icon(Icons.refresh_rounded),
                label: Text('estimates.retry'.tr()),
              ),
            ),
          if (estimate != null && average != null) ...[
            Text(
              'estimates.providers'.tr(
                namedArgs: {
                  'count': MaterialLocalizations.of(context)
                      .formatDecimal(estimate.sources.length),
                },
              ),
            ),
            Text(range(estimate.minAmountMinor!, estimate.maxAmountMinor!)),
            SizedBox(height: AppSpacing.sm),
            Text('estimates.method'.tr(), style: noteStyle),
            Text('estimates.limit'.tr(), style: noteStyle),
            ExpansionTile(
              key: PageStorageKey(('estimate-terms', estimate.input)),
              tilePadding: EdgeInsets.zero,
              expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
              title: Text(
                'estimates.details'.tr(),
                key: const ValueKey('estimate-terms'),
              ),
              children: [
                _SourceTerms(estimate: estimate, money: money, range: range),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _SourceTerms extends StatelessWidget {
  const _SourceTerms({
    required this.estimate,
    required this.money,
    required this.range,
  });

  final GroundedEstimate estimate;
  final String Function(int) money;
  final String Function(int, int) range;

  @override
  Widget build(BuildContext context) {
    final stamp = DateFormat.yMMMd(context.locale.toString()).add_Hm();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('estimates.comparison'.tr()),
        SizedBox(height: AppSpacing.sm),
        Text('estimates.privacy'.tr()),
        Text(
          'estimates.snapshot'.tr(
            namedArgs: {'date': stamp.format(estimate.calculatedAt.toUtc())},
          ),
        ),
        for (final source in estimate.sources) ...[
          const Divider(),
          Semantics(
            header: true,
            child: Text(
              source.providerName,
              style: context.textTheme.titleMedium,
            ),
          ),
          Text(
            range(
              source.version.scopeRates.single.minAmountMinor,
              source.version.scopeRates.single.maxAmountMinor,
            ),
          ),
          Text(
            'estimates.fee'.tr(
              namedArgs: {'amount': money(source.version.inspectionFeeMinor)},
            ),
          ),
          if (!source.version.isSample) Text('estimates.declared'.tr()),
          SizedBox(height: AppSpacing.sm),
          Text(
            'estimates.inclusions'.tr(
              namedArgs: {'terms': source.version.inclusions},
            ),
          ),
          Text(
            'estimates.exclusions'.tr(
              namedArgs: {
                'terms': source.version.exclusions.isEmpty
                    ? 'estimates.unspecified'.tr()
                    : source.version.exclusions,
              },
            ),
          ),
          Text(
            'estimates.source'.tr(
              namedArgs: {
                'id': source.version.id,
                'revision': MaterialLocalizations.of(context)
                    .formatDecimal(source.version.revision),
                'date': stamp.format(source.version.publishedAt.toUtc()),
                'expiry': stamp.format(source.version.validUntil.toUtc()),
              },
            ),
            style: context.textTheme.bodySmall,
          ),
        ],
      ],
    );
  }
}
