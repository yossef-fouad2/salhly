import '../../../data/models/maintenance.dart';
import '../../../data/models/user_model.dart';
import '../../../data/repositories/maintenance_repository.dart';
import '../../../imports/imports.dart';
import '../../auth/bloc/session_bloc.dart';
import '../../maintenance/maintenance_widgets.dart';
import '../../marketplace/marketplace_widgets.dart';
import 'provider_pricing_cubit.dart';
import 'provider_pricing_widgets.dart';

class ProviderPricingPage extends StatelessWidget {
  const ProviderPricingPage({super.key, required this.userId});
  final String userId;

  @override
  Widget build(BuildContext context) => BlocProvider(
    key: ValueKey('provider-pricing-$userId'),
    create: (context) => ProviderPricingCubit(
      userId: userId,
      repository: context.read<MaintenanceRepository>(),
      session: context.read<SessionBloc>(),
    )..load(),
    child: _ProviderPricingView(userId: userId),
  );
}

class _ProviderPricingView extends StatefulWidget {
  const _ProviderPricingView({required this.userId});
  final String userId;

  @override
  State<_ProviderPricingView> createState() => _ProviderPricingViewState();
}

class _ProviderPricingViewState extends State<_ProviderPricingView>
    with WidgetsBindingObserver {
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed ||
        !mounted ||
        ModalRoute.isCurrentOf(context) == false) {
      return;
    }
    final cubit = context.read<ProviderPricingCubit>();
    if (cubit.state.draft == null && !_asking) cubit.load();
  }

  Future<void> _refresh() async {
    final cubit = context.read<ProviderPricingCubit>();
    if (!cubit.active || cubit.state.busy || cubit.state.uncertain || _asking) {
      return;
    }
    if (cubit.state.draft != null) {
      _asking = true;
      final discard = await maintenanceConfirm(
        context,
        titleKey: 'maintenance.reload_title',
        bodyKey: 'maintenance.reload_body',
        confirmKey: 'maintenance.reload',
        cancelKey: 'maintenance.keep_editing',
      );
      _asking = false;
      if (!mounted || !discard || !cubit.active) return;
    }
    await cubit.load(discardEdits: true);
  }

  Future<void> _setup() async {
    final cubit = context.read<ProviderPricingCubit>();
    if (!cubit.active || cubit.state.busy || cubit.state.uncertain) return;
    await context.pushNamed(AppRouteNames.providerOnboarding);
    if (mounted && cubit.active) await cubit.load();
  }

  Future<void> _publish(ProviderRateCard card) async {
    final cubit = context.read<ProviderPricingCubit>();
    if (!cubit.active || !cubit.state.canPublish(card) || _asking) return;
    final isDemo = context.read<MaintenanceRepository>().isDemo;
    _asking = true;
    final confirmed = await maintenanceConfirm(
      context,
      titleKey: 'maintenance.pricing.publish_title',
      bodyKey: 'maintenance.pricing.publish_body',
      confirmKey: 'maintenance.pricing.confirm_publish',
      detailsBuilder: (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (isDemo) ...[
            Text(
              'maintenance.pricing.sample_source'.tr(),
              style: context.textTheme.titleSmall,
            ),
            SizedBox(height: AppSpacing.md),
          ],
          Text(card.type.labelKey.tr(), style: context.textTheme.titleMedium),
          SizedBox(height: AppSpacing.sm),
          Text(
            'maintenance.pricing.area_value'.tr(namedArgs: {'area': card.city}),
          ),
          SizedBox(height: AppSpacing.lg),
          ProviderRateTerms(
            type: card.type,
            inspectionFeeMinor: card.inspectionFeeMinor,
            inclusions: card.inclusions,
            exclusions: card.exclusions,
            scopeRates: card.scopeRates,
          ),
          SizedBox(height: AppSpacing.lg),
          Text(
            'maintenance.pricing.valid_days'.tr(
              namedArgs: {
                'days': marketplaceNumber(
                  context,
                  ProviderPricingCubit.publicationDays,
                ),
              },
            ),
            style: context.textTheme.titleSmall,
          ),
        ],
      ),
    );
    _asking = false;
    if (mounted && confirmed && cubit.active) await cubit.publish(card);
  }

  Future<void> _withdraw(ProviderRateCard card) async {
    final cubit = context.read<ProviderPricingCubit>();
    if (!cubit.active || !cubit.state.canWithdraw(card) || _asking) return;
    _asking = true;
    final confirmed = await maintenanceConfirm(
      context,
      titleKey: 'maintenance.pricing.withdraw_title',
      bodyKey: 'maintenance.pricing.withdraw_body',
      confirmKey: 'maintenance.pricing.withdraw',
      detailsBuilder: (context) => Text(
        'maintenance.pricing.card_label'.tr(
          namedArgs: {'type': card.type.labelKey.tr(), 'area': card.city},
        ),
      ),
    );
    _asking = false;
    if (mounted && confirmed && cubit.active) await cubit.withdraw(card);
  }

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<ProviderPricingCubit>();
    final isDemo = context.read<MaintenanceRepository>().isDemo;
    return BlocConsumer<ProviderPricingCubit, ProviderPricingState>(
      listenWhen: (previous, current) =>
          previous.notice != current.notice ||
          previous.errorMessage != current.errorMessage ||
          previous.revoked != current.revoked,
      listener: (context, state) {
        if (!cubit.active) {
          ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
          return;
        }
        if (state.notice != null) {
          context.showSuccessSnackBar(state.notice!.tr());
        }
        if (state.errorMessage != null) {
          context.showErrorSnackBar(
            maintenanceFailureText(state.errorMessage!),
          );
        }
      },
      builder: (context, state) {
        if (state.revoked) return const SizedBox.shrink();
        return MaintenanceExitScope(
          isActive: () => cubit.active,
          busy: state.busy,
          uncertain: state.uncertain,
          editing: state.draft != null,
          dirty: state.dirty,
          onDiscard: cubit.discardEditor,
          builder: (back) => MarketplaceScaffold(
            userId: widget.userId,
            role: UserRole.provider,
            titleKey: 'maintenance.pricing.title',
            onBack: back,
            onRefresh: state.busy || state.uncertain ? null : _refresh,
            child: RefreshIndicator(
              onRefresh: _refresh,
              child: ListView.builder(
                key: PageStorageKey(
                  'pricing-${widget.userId}-${state.draft?.id ?? 'list'}',
                ),
                physics: const AlwaysScrollableScrollPhysics(),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.all(AppSpacing.pagePadding),
                itemCount:
                    1 +
                    (state.draft != null
                        ? 1
                        : state.profile?.cards.length ?? 0),
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (isDemo) const MaintenanceDemoNotice(),
                        Text(
                          'maintenance.pricing.heading'.tr(),
                          style: context.textTheme.headlineSmall,
                        ),
                        SizedBox(height: AppSpacing.sm),
                        Text('maintenance.pricing.intro'.tr()),
                        SizedBox(height: AppSpacing.lg),
                        MaintenanceFeedback(
                          busy: state.busy,
                          uncertain: state.uncertain,
                          reloadRequired: state.reloadRequired,
                          errorMessage: state.errorMessage,
                          showRetry:
                              state.uncertain ||
                              state.reloadRequired ||
                              !state.profileFresh ||
                              !state.catalogFresh,
                          onRetry: state.uncertain
                              ? cubit.retryPending
                              : _refresh,
                        ),
                        if (state.draft == null) ...[
                          if (state.profile != null) ...[
                            _PricingEligibility(state: state, isDemo: isDemo),
                            SizedBox(height: AppSpacing.md),
                          ],
                          AppButton(
                            key: const ValueKey('maintenance-provider-setup'),
                            label: 'maintenance.pricing.manage_setup'.tr(),
                            variant: ButtonVariant.outline,
                            onPressed: state.busy || state.uncertain
                                ? null
                                : _setup,
                          ),
                          SizedBox(height: AppSpacing.lg),
                          AppButton(
                            key: const ValueKey('maintenance-add-rate'),
                            label: 'maintenance.pricing.add'.tr(),
                            prefixIcon: const Icon(Icons.add_rounded),
                            onPressed: state.canAdd ? cubit.addRateCard : null,
                          ),
                          SizedBox(height: AppSpacing.lg),
                          if (state.profileFresh &&
                              state.profile!.cards.isEmpty) ...[
                            AppCard(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Text(
                                    'maintenance.pricing.empty_title'.tr(),
                                    style: context.textTheme.titleLarge,
                                  ),
                                  SizedBox(height: AppSpacing.sm),
                                  Text('maintenance.pricing.empty_body'.tr()),
                                ],
                              ),
                            ),
                            SizedBox(height: AppSpacing.md),
                          ],
                        ],
                      ],
                    );
                  }
                  if (state.draft != null) {
                    return ProviderRateEditor(
                      key: ValueKey(state.draft!.id),
                      state: state,
                      isDemo: isDemo,
                      onCancel: back,
                    );
                  }
                  final card = state.profile!.cards[index - 1];
                  return Padding(
                    key: ValueKey('maintenance-rate-${card.id}'),
                    padding: EdgeInsets.only(bottom: AppSpacing.lg),
                    child: _RateCard(
                      card: card,
                      isDemo: isDemo,
                      applicable: state.applicable(card.type, card.city),
                      onEdit: state.canEditCard(card)
                          ? () => cubit.editRateCard(card)
                          : null,
                      onPublish: state.canPublish(card)
                          ? () => _publish(card)
                          : null,
                      onWithdraw: state.canWithdraw(card)
                          ? () => _withdraw(card)
                          : null,
                    ),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}

class _PricingEligibility extends StatelessWidget {
  const _PricingEligibility({required this.state, required this.isDemo});
  final ProviderPricingState state;
  final bool isDemo;

  String get _status => !state.profileFresh || !state.catalogFresh
      ? 'maintenance.pricing.metadata_unavailable'
      : !state.profile!.canPublish
      ? 'maintenance.pricing.ineligible'
      : isDemo
      ? 'maintenance.pricing.sample_eligible'
      : 'maintenance.pricing.eligible';

  @override
  Widget build(BuildContext context) => AppCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(_status.tr(), style: context.textTheme.titleMedium),
        SizedBox(height: AppSpacing.sm),
        Text('maintenance.pricing.eligibility_note'.tr()),
        SizedBox(height: AppSpacing.md),
        Text(
          'maintenance.pricing.current_types'.tr(),
          style: context.textTheme.titleSmall,
        ),
        SizedBox(height: AppSpacing.xs),
        if (state.currentTypes.isEmpty)
          Text('maintenance.pricing.no_types'.tr()),
        for (final type in state.currentTypes) Text(type.labelKey.tr()),
        SizedBox(height: AppSpacing.md),
        Text(
          'maintenance.pricing.areas'.tr(),
          style: context.textTheme.titleSmall,
        ),
        SizedBox(height: AppSpacing.xs),
        if (state.profile!.serviceAreas.isEmpty)
          Text('maintenance.pricing.no_areas'.tr()),
        for (final area in state.profile!.serviceAreas) Text(area),
      ],
    ),
  );
}

class _RateCard extends StatelessWidget {
  const _RateCard({
    required this.card,
    required this.isDemo,
    required this.applicable,
    this.onEdit,
    this.onPublish,
    this.onWithdraw,
  });
  final ProviderRateCard card;
  final bool isDemo;
  final bool applicable;
  final VoidCallback? onEdit;
  final VoidCallback? onPublish;
  final VoidCallback? onWithdraw;

  @override
  Widget build(BuildContext context) => AppCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'maintenance.pricing.card_label'.tr(
            namedArgs: {'type': card.type.labelKey.tr(), 'area': card.city},
          ),
          style: context.textTheme.titleLarge,
        ),
        SizedBox(height: AppSpacing.sm),
        Text(
          providerRateStatus(card).tr(),
          style: context.textTheme.labelLarge,
        ),
        SizedBox(height: AppSpacing.sm),
        if (isDemo) Text('maintenance.pricing.sample_source'.tr()),
        if (!applicable) ...[
          SizedBox(height: AppSpacing.sm),
          Text('maintenance.pricing.not_applicable'.tr()),
        ],
        if (card.hasUnpublishedChanges) ...[
          SizedBox(height: AppSpacing.md),
          AppCard(
            color: context.appColors.warningContainer,
            child: Text(
              'maintenance.pricing.unpublished_changes'.tr(),
              style: context.textTheme.bodyMedium?.copyWith(
                color: context.appColors.onWarningContainer,
              ),
            ),
          ),
        ],
        SizedBox(height: AppSpacing.lg),
        Text(
          'maintenance.pricing.editable_draft'.tr(),
          style: context.textTheme.titleMedium,
        ),
        SizedBox(height: AppSpacing.md),
        ProviderRateTerms(
          type: card.type,
          inspectionFeeMinor: card.inspectionFeeMinor,
          inclusions: card.inclusions,
          exclusions: card.exclusions,
          scopeRates: card.scopeRates,
        ),
        SizedBox(height: AppSpacing.md),
        Text(
          'maintenance.pricing.updated'.tr(
            namedArgs: {
              'revision': marketplaceNumber(context, card.revision),
              'date': marketplaceDate(context, card.updatedAt),
            },
          ),
          style: context.textTheme.bodySmall,
        ),
        SizedBox(height: AppSpacing.lg),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            AppButton(
              key: ValueKey('maintenance-edit-rate-${card.id}'),
              label: 'maintenance.edit'.tr(),
              variant: ButtonVariant.outline,
              onPressed: onEdit,
            ),
            AppButton(
              key: ValueKey('maintenance-publish-rate-${card.id}'),
              label: 'maintenance.pricing.review_publish'.tr(),
              onPressed: onPublish,
            ),
            if (card.isActive)
              AppButton(
                key: ValueKey('maintenance-withdraw-rate-${card.id}'),
                label: 'maintenance.pricing.withdraw'.tr(),
                variant: ButtonVariant.ghost,
                onPressed: onWithdraw,
              ),
          ],
        ),
        if (card.publishedVersion != null) ...[
          SizedBox(height: AppSpacing.lg),
          ProviderPublishedSnapshot(
            version: card.publishedVersion!,
            isDemo: isDemo,
          ),
        ],
      ],
    ),
  );
}
