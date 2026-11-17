import '../../data/models/maintenance.dart';
import '../../data/models/user_model.dart';
import '../../data/repositories/maintenance_repository.dart';
import '../../imports/imports.dart';
import '../auth/bloc/session_bloc.dart';
import '../maintenance/maintenance_widgets.dart';
import '../marketplace/marketplace_widgets.dart';
import 'customer_appliances_cubit.dart';
import 'appliance_activity.dart';

class CustomerAppliancesPage extends StatelessWidget {
  const CustomerAppliancesPage({
    super.key,
    required this.userId,
    this.initialApplianceId,
  });
  final String userId;
  final String? initialApplianceId;

  @override
  Widget build(BuildContext context) => BlocProvider(
    key: ValueKey('customer-appliances-$userId'),
    create: (context) => CustomerAppliancesCubit(
      userId: userId,
      repository: context.read<MaintenanceRepository>(),
      session: context.read<SessionBloc>(),
      initialApplianceId: initialApplianceId,
    )..load(),
    child: _CustomerAppliancesView(userId: userId),
  );
}

class _CustomerAppliancesView extends StatefulWidget {
  const _CustomerAppliancesView({required this.userId});
  final String userId;

  @override
  State<_CustomerAppliancesView> createState() =>
      _CustomerAppliancesViewState();
}

class _CustomerAppliancesViewState extends State<_CustomerAppliancesView> {
  bool _asking = false;
  bool _navigating = false;
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _select(CustomerAppliance appliance) {
    final cubit = context.read<CustomerAppliancesCubit>();
    if (_asking || _navigating || !cubit.prepareNavigation()) return;
    cubit.selectAppliance(appliance.id);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _open(
    String route, {
    Map<String, String> pathParameters = const {},
    Map<String, String> queryParameters = const {},
  }) async {
    final cubit = context.read<CustomerAppliancesCubit>();
    if (_asking || _navigating || !cubit.prepareNavigation()) return;
    setState(() => _navigating = true);
    try {
      await context.pushNamed(
        route,
        pathParameters: pathParameters,
        queryParameters: queryParameters,
      );
      if (mounted && cubit.active) await cubit.load();
    } finally {
      if (mounted) setState(() => _navigating = false);
    }
  }

  Future<void> _refresh() async {
    final cubit = context.read<CustomerAppliancesCubit>();
    if (!cubit.active ||
        cubit.state.busy ||
        cubit.state.uncertain ||
        _asking ||
        _navigating) {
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

  Future<void> _archive(CustomerAppliance appliance) async {
    final cubit = context.read<CustomerAppliancesCubit>();
    if (!cubit.active || !cubit.state.canManage || _asking || _navigating) {
      return;
    }
    _asking = true;
    final confirmed = await maintenanceConfirm(
      context,
      titleKey: 'maintenance.appliances.archive_title',
      bodyKey: 'maintenance.appliances.archive_body',
      confirmKey: 'maintenance.appliances.archive',
      detailsBuilder: (context) =>
          Text(appliance.label, style: context.textTheme.titleMedium),
    );
    _asking = false;
    if (mounted && confirmed && cubit.active) await cubit.archive(appliance);
  }

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<CustomerAppliancesCubit>();
    final isDemo = context.read<MaintenanceRepository>().isDemo;
    return BlocConsumer<CustomerAppliancesCubit, CustomerAppliancesState>(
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
            role: UserRole.customer,
            titleKey: 'maintenance.appliances.title',
            onBack: back,
            onRefresh: state.busy || state.uncertain ? null : _refresh,
            child: RefreshIndicator(
              onRefresh: _refresh,
              child: ListView.builder(
                controller: _scroll,
                key: PageStorageKey(
                  'appliances-${widget.userId}-${state.draft?.id ?? 'list'}',
                ),
                physics: const AlwaysScrollableScrollPhysics(),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.all(AppSpacing.pagePadding),
                itemCount:
                    1 + (state.draft != null ? 1 : state.appliances.length),
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (isDemo) const MaintenanceDemoNotice(),
                        Text(
                          'maintenance.appliances.heading'.tr(),
                          style: context.textTheme.headlineSmall,
                        ),
                        SizedBox(height: AppSpacing.sm),
                        Text('maintenance.appliances.intro'.tr()),
                        SizedBox(height: AppSpacing.lg),
                        MaintenanceFeedback(
                          busy: state.busy,
                          uncertain: state.uncertain,
                          reloadRequired: state.reloadRequired,
                          errorMessage: state.errorMessage,
                          showRetry:
                              state.uncertain ||
                              state.reloadRequired ||
                              !state.recordsFresh ||
                              !state.catalogFresh,
                          onRetry: state.uncertain
                              ? cubit.retryPending
                              : _refresh,
                        ),
                        if (state.draft == null) ...[
                          if (state.recordsFresh &&
                              state.selectedApplianceId != null &&
                              state.selectedAppliance == null) ...[
                            Text('maintenance.appliances.unavailable'.tr()),
                            SizedBox(height: AppSpacing.md),
                          ],
                          AppButton(
                            key: const ValueKey('maintenance-add-appliance'),
                            label: 'maintenance.appliances.add'.tr(),
                            prefixIcon: const Icon(Icons.add_rounded),
                            onPressed: state.canAdd && !_navigating
                                ? cubit.addAppliance
                                : null,
                          ),
                          SizedBox(height: AppSpacing.lg),
                          if (state.recordsFresh &&
                              state.appliances.isEmpty) ...[
                            AppCard(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Text(
                                    'maintenance.appliances.empty_title'.tr(),
                                    style: context.textTheme.titleLarge,
                                  ),
                                  SizedBox(height: AppSpacing.sm),
                                  Text(
                                    'maintenance.appliances.empty_body'.tr(),
                                  ),
                                  SizedBox(height: AppSpacing.md),
                                  AppButton(
                                    label: 'requests.new_request'.tr(),
                                    onPressed: state.canNavigate && !_navigating
                                        ? () => _open(
                                            AppRouteNames.createServiceRequest,
                                          )
                                        : null,
                                  ),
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
                    return _ApplianceEditor(
                      key: ValueKey(state.draft!.id),
                      state: state,
                      onCancel: back,
                    );
                  }
                  final appliance = state.orderedAppliances[index - 1];
                  final selected = state.selectedApplianceId == appliance.id;
                  final enabled = state.canNavigate && !_navigating;
                  return Padding(
                    key: ValueKey('maintenance-appliance-${appliance.id}'),
                    padding: EdgeInsets.only(bottom: AppSpacing.md),
                    child: _ApplianceCard(
                      appliance: appliance,
                      selected: selected,
                      onSelect: enabled ? () => _select(appliance) : null,
                      onService: enabled
                          ? () => _open(
                              AppRouteNames.createServiceRequest,
                              queryParameters: state.serviceQuery,
                            )
                          : null,
                      onInspection: enabled
                          ? () => _open(
                              AppRouteNames.inspectionDispatch,
                              queryParameters: {
                                'applianceId': appliance.id,
                                'new': 'true',
                              },
                            )
                          : null,
                      activity: selected
                          ? ApplianceActivity(
                              userId: widget.userId,
                              applianceId: appliance.id,
                              revision: state.activityRevision,
                              enabled: enabled,
                              onRequest: (request) => _open(
                                AppRouteNames.serviceRequestDetail,
                                pathParameters: {'requestId': request.id},
                              ),
                              onBooking: (job) => _open(
                                AppRouteNames.jobDetail,
                                pathParameters: {'jobId': job.id},
                              ),
                              onInspection: (request) => _open(
                                AppRouteNames.inspectionDispatch,
                                queryParameters: {
                                  'applianceId': appliance.id,
                                  'requestId': request.id,
                                },
                              ),
                              onAllRequests: () => _open(
                                AppRouteNames.serviceRequests,
                                queryParameters: {'applianceId': appliance.id},
                              ),
                            )
                          : null,
                      onEdit:
                          state.canManage && state.catalogFresh && !_navigating
                          ? () => cubit.editAppliance(appliance)
                          : null,
                      onArchive: state.canManage && !_navigating
                          ? () => _archive(appliance)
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

class _ApplianceCard extends StatelessWidget {
  const _ApplianceCard({
    required this.appliance,
    required this.selected,
    this.onSelect,
    this.onService,
    this.onInspection,
    this.activity,
    this.onEdit,
    this.onArchive,
  });
  final CustomerAppliance appliance;
  final bool selected;
  final VoidCallback? onSelect;
  final VoidCallback? onService;
  final VoidCallback? onInspection;
  final Widget? activity;
  final VoidCallback? onEdit;
  final VoidCallback? onArchive;

  @override
  Widget build(BuildContext context) => AppCard(
    onTap: selected ? null : onSelect,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(appliance.type.labelKey.tr(), style: context.textTheme.labelLarge),
        SizedBox(height: AppSpacing.sm),
        Text(appliance.label, style: context.textTheme.titleLarge),
        if (appliance.brand != null) ...[
          SizedBox(height: AppSpacing.sm),
          Text(
            'maintenance.appliances.brand_value'.tr(
              namedArgs: {'value': appliance.brand!},
            ),
          ),
        ],
        if (appliance.model != null) ...[
          SizedBox(height: AppSpacing.sm),
          Text(
            'maintenance.appliances.model_value'.tr(
              namedArgs: {'value': appliance.model!},
            ),
          ),
        ],
        SizedBox(height: AppSpacing.md),
        Text(
          'maintenance.appliances.installed_value'.tr(
            namedArgs: {
              'date': maintenanceCalendarDate(context, appliance.installedOn),
            },
          ),
        ),
        SizedBox(height: AppSpacing.sm),
        Text(
          'maintenance.appliances.serviced_value'.tr(
            namedArgs: {
              'date': maintenanceCalendarDate(
                context,
                appliance.lastServicedOn,
              ),
            },
          ),
        ),
        SizedBox(height: AppSpacing.md),
        if (selected) ...[
          Text(
            'maintenance.appliances.owner_date_note'.tr(),
            style: context.textTheme.bodySmall,
          ),
          SizedBox(height: AppSpacing.lg),
          Text(
            'maintenance.appliances.report_problem'.tr(),
            style: context.textTheme.titleMedium,
          ),
          SizedBox(height: AppSpacing.sm),
          Text('maintenance.appliances.choice'.tr()),
          SizedBox(height: AppSpacing.md),
          AppButton(
            key: ValueKey('appliance-request-service-${appliance.id}'),
            label: 'requests.new_request'.tr(),
            prefixIcon: const Icon(Icons.home_repair_service_outlined),
            onPressed: onService,
          ),
          SizedBox(height: AppSpacing.sm),
          Text('dispatch.service_description'.tr()),
          SizedBox(height: AppSpacing.md),
          AppButton(
            key: ValueKey('appliance-book-inspection-${appliance.id}'),
            label: 'dispatch.open'.tr(),
            variant: ButtonVariant.outline,
            prefixIcon: const Icon(Icons.manage_search_outlined),
            onPressed: onInspection,
          ),
          SizedBox(height: AppSpacing.sm),
          Text('dispatch.inspection_description'.tr()),
          SizedBox(height: AppSpacing.md),
        ] else ...[
          AppButton(
            key: ValueKey('appliance-details-${appliance.id}'),
            label: 'maintenance.appliances.view_details'.tr(),
            variant: ButtonVariant.outline,
            onPressed: onSelect,
          ),
          SizedBox(height: AppSpacing.md),
        ],
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            AppButton(
              key: ValueKey('maintenance-edit-appliance-${appliance.id}'),
              label: 'maintenance.edit'.tr(),
              variant: ButtonVariant.outline,
              onPressed: onEdit,
            ),
            AppButton(
              key: ValueKey('maintenance-archive-appliance-${appliance.id}'),
              label: 'maintenance.appliances.archive'.tr(),
              variant: ButtonVariant.ghost,
              onPressed: onArchive,
            ),
          ],
        ),
        if (activity != null) ...[SizedBox(height: AppSpacing.md), activity!],
      ],
    ),
  );
}

class _ApplianceEditor extends StatelessWidget {
  const _ApplianceEditor({
    super.key,
    required this.state,
    required this.onCancel,
  });
  final CustomerAppliancesState state;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<CustomerAppliancesCubit>();
    final draft = state.draft!;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            (draft.expectedRevision == 0
                    ? 'maintenance.appliances.add'
                    : 'maintenance.appliances.edit')
                .tr(),
            style: context.textTheme.titleLarge,
          ),
          SizedBox(height: AppSpacing.lg),
          AppTextField(
            key: const ValueKey('maintenance-appliance-label'),
            label: 'maintenance.appliances.label'.tr(),
            initialValue: draft.label,
            enabled: state.canEdit,
            maxLength: 80,
            textInputAction: TextInputAction.next,
            onChanged: (value) => cubit.update(label: value),
          ),
          SizedBox(height: AppSpacing.formFieldGap),
          DropdownButtonFormField<ApplianceType>(
            key: const ValueKey('maintenance-appliance-type'),
            initialValue: draft.type,
            isExpanded: true,
            itemHeight: null,
            decoration: InputDecoration(
              labelText: 'maintenance.appliances.type'.tr(),
            ),
            items: [
              for (final type in state.editorTypes)
                DropdownMenuItem(value: type, child: Text(type.labelKey.tr())),
            ],
            onChanged: state.canEdit
                ? (type) => cubit.update(type: type)
                : null,
          ),
          SizedBox(height: AppSpacing.formFieldGap),
          AppTextField(
            key: const ValueKey('maintenance-appliance-brand'),
            label: 'maintenance.appliances.brand'.tr(),
            initialValue: draft.brand,
            enabled: state.canEdit,
            maxLength: 80,
            textInputAction: TextInputAction.next,
            onChanged: (value) => cubit.update(brand: value),
          ),
          SizedBox(height: AppSpacing.formFieldGap),
          AppTextField(
            key: const ValueKey('maintenance-appliance-model'),
            label: 'maintenance.appliances.model'.tr(),
            initialValue: draft.model,
            enabled: state.canEdit,
            maxLength: 80,
            textInputAction: TextInputAction.done,
            onChanged: (value) => cubit.update(model: value),
          ),
          SizedBox(height: AppSpacing.lg),
          Text('maintenance.appliances.date_guidance'.tr()),
          SizedBox(height: AppSpacing.md),
          MaintenanceDateField(
            fieldKey: 'maintenance-installed',
            labelKey: 'maintenance.appliances.installed',
            value: draft.installedOn,
            isActive: () => cubit.active,
            onChanged: state.canEdit ? cubit.setInstalledOn : null,
          ),
          SizedBox(height: AppSpacing.lg),
          MaintenanceDateField(
            fieldKey: 'maintenance-serviced',
            labelKey: 'maintenance.appliances.serviced',
            value: draft.lastServicedOn,
            isActive: () => cubit.active,
            onChanged: state.canEdit ? cubit.setLastServicedOn : null,
          ),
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
                key: const ValueKey('maintenance-save-appliance'),
                label: 'maintenance.appliances.save'.tr(),
                isLoading: state.operation == ApplianceOperation.saving,
                onPressed: state.canSave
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
    );
  }
}
