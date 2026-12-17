import '../../data/models/inspection_dispatch.dart';
import '../../data/models/maintenance.dart';
import '../../data/repositories/inspection_dispatch_repository.dart';
import '../../data/repositories/maintenance_repository.dart';
import '../../imports/imports.dart';
import '../auth/bloc/session_bloc.dart';
import '../maintenance/maintenance_widgets.dart';
import '../marketplace/marketplace_widgets.dart';
import 'inspection_dispatch_cubit.dart';

class InspectionDispatchPage extends StatelessWidget {
  const InspectionDispatchPage({
    super.key,
    required this.userId,
    this.initialApplianceId,
    this.initialRequestId,
    this.startNew = false,
  });
  final String userId;
  final String? initialApplianceId;
  final String? initialRequestId;
  final bool startNew;

  @override
  Widget build(BuildContext context) => BlocProvider(
    key: ValueKey(
      'inspection-dispatch-$userId-$initialApplianceId-$initialRequestId-$startNew',
    ),
    create: (context) => InspectionDispatchCubit(
      userId: userId,
      repository: context.read<InspectionDispatchRepository>(),
      maintenance: context.read<MaintenanceRepository>(),
      session: context.read<SessionBloc>(),
      initialApplianceId: initialApplianceId,
      initialRequestId: initialRequestId,
      startNew: startNew,
    )..load(),
    child: const _DispatchView(),
  );
}

class _DispatchView extends StatefulWidget {
  const _DispatchView();
  @override
  State<_DispatchView> createState() => _DispatchViewState();
}

class _DispatchViewState extends State<_DispatchView>
    with WidgetsBindingObserver {
  bool _asking = false;
  bool _navigating = false;
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncForeground();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _syncForeground();

  void _syncForeground() {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    context.read<InspectionDispatchCubit>().setForeground(
      !_navigating &&
          TickerMode.valuesOf(context).enabled &&
          (lifecycle == null || lifecycle == AppLifecycleState.resumed),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scroll.dispose();
    super.dispose();
  }

  Future<bool> _confirm({
    required String title,
    required String body,
    required String action,
    WidgetBuilder? details,
  }) async {
    final cubit = context.read<InspectionDispatchCubit>();
    if (_asking || !cubit.active || cubit.state.busy || cubit.state.uncertain) {
      return false;
    }
    _asking = true;
    final accepted = await maintenanceConfirm(
      context,
      titleKey: title,
      bodyKey: body,
      confirmKey: action,
      detailsBuilder: details,
    );
    _asking = false;
    return mounted && cubit.active && accepted;
  }

  Future<void> _leave() async {
    final cubit = context.read<InspectionDispatchCubit>();
    if (!cubit.active || _asking || _navigating) return;
    if (cubit.state.busy || cubit.state.uncertain) {
      context.showSnackBar('dispatch.pending'.tr());
      return;
    }
    if (cubit.state.draftId != null) {
      if (!cubit.state.dirty ||
          await _confirm(
            title: 'dispatch.discard_title',
            body: 'dispatch.discard_body',
            action: 'maintenance.discard',
          )) {
        cubit.discardDraft();
      }
      return;
    }
    context.canPop() ? context.pop() : context.goNamed(AppRouteNames.home);
  }

  Future<void> _refresh() async {
    final cubit = context.read<InspectionDispatchCubit>();
    if (_asking || _navigating || cubit.state.uncertain) return;
    await cubit.load();
  }

  Future<void> _open({
    required bool applianceInventory,
    String? applianceId,
  }) async {
    final cubit = context.read<InspectionDispatchCubit>();
    if (_asking ||
        _navigating ||
        !cubit.prepareNavigation(serviceRequest: !applianceInventory)) {
      return;
    }
    setState(() => _navigating = true);
    cubit.setForeground(false);
    try {
      await context.pushNamed(
        applianceInventory
            ? AppRouteNames.customerAppliances
            : AppRouteNames.createServiceRequest,
        queryParameters: applianceInventory
            ? {'applianceId': ?applianceId}
            : cubit.state.serviceQuery,
      );
      if (mounted && cubit.active) await cubit.load();
    } finally {
      if (mounted) {
        setState(() => _navigating = false);
        _syncForeground();
      }
    }
  }

  Future<void> _approve(
    InspectionRequest request,
    InspectionOffer offer,
  ) async {
    final cubit = context.read<InspectionDispatchCubit>();
    if (await _confirm(
      title: 'dispatch.fee_title',
      body: 'dispatch.fee_body',
      action: 'dispatch.approve',
      details: (_) =>
          _FeeTerms(providerName: offer.providerName, fee: offer.fee),
    )) {
      await cubit.approve(request.id, offer.id);
    }
  }

  Future<void> _decline(
    InspectionRequest request,
    InspectionOffer offer,
  ) async {
    final cubit = context.read<InspectionDispatchCubit>();
    if (await _confirm(
      title: 'dispatch.decline',
      body: 'dispatch.decline_body',
      action: 'dispatch.decline',
    )) {
      await cubit.decline(request.id, offer.id);
    }
  }

  Future<void> _cancel(String requestId) async {
    final cubit = context.read<InspectionDispatchCubit>();
    if (await _confirm(
      title: 'dispatch.cancel_title',
      body: 'dispatch.cancel_body',
      action: 'dispatch.cancel',
    )) {
      await cubit.cancel(requestId);
    }
  }

  Future<void> _samples() async {
    final cubit = context.read<InspectionDispatchCubit>();
    if (await _confirm(
      title: 'dispatch.enable_samples',
      body: 'dispatch.sample_note',
      action: 'dispatch.enable_samples',
    )) {
      await cubit.enableSamples();
    }
  }

  Future<bool> _confirmSampleSearch() => _confirm(
    title: 'dispatch.sample_search',
    body: 'dispatch.sample_search_note',
    action: 'dispatch.sample_search',
  );

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<InspectionDispatchCubit>();
    context.select((SessionBloc session) => session.state.user?.role);
    return BlocConsumer<InspectionDispatchCubit, InspectionScreenState>(
      listenWhen: (previous, current) => previous.draftId != current.draftId,
      listener: (_, _) => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
      }),
      builder: (context, state) {
        if (state.revoked) return const SizedBox.shrink();
        final allRequests = cubit.customerRequests;
        final featured = state.draftId == null ? allRequests.firstOrNull : null;
        final requests = featured == null
            ? allRequests
            : allRequests.skip(1).toList();
        final offers = cubit.incomingOffers;
        final visits = cubit.providerVisits;
        final history = cubit.offerHistory;
        final historyStart =
            1 + requests.length + offers.length + visits.length;
        return PopScope<void>(
          canPop:
              !state.busy &&
              !state.uncertain &&
              state.draftId == null &&
              !_navigating,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) _leave();
          },
          child: MarketplaceScaffold(
            userId: cubit.userId,
            titleKey: 'dispatch.title',
            onBack: _leave,
            onRefresh: state.busy || state.uncertain || _navigating
                ? null
                : _refresh,
            child: RefreshIndicator(
              onRefresh: _refresh,
              child: ListView.builder(
                controller: _scroll,
                key: PageStorageKey(
                  'dispatch-${cubit.userId}-${state.draftId ?? 'history'}',
                ),
                padding: EdgeInsets.all(AppSpacing.pagePadding),
                physics: const AlwaysScrollableScrollPhysics(),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                itemCount:
                    historyStart + (history.isEmpty ? 0 : 1 + history.length),
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (cubit.isDemo) ...[
                          AppCard(
                            color: context.appColors.warningContainer,
                            child: Text(
                              'dispatch.demo'.tr(),
                              style: TextStyle(
                                color: context.appColors.onWarningContainer,
                              ),
                            ),
                          ),
                          SizedBox(height: AppSpacing.md),
                        ],
                        Text(
                          'dispatch.title'.tr(),
                          style: context.textTheme.headlineSmall,
                        ),
                        SizedBox(height: AppSpacing.md),
                        MarketplaceFeedback(
                          loading: state.busy,
                          errorMessage:
                              state.error ??
                              (state.uncertain ? 'dispatch.pending' : null),
                          onRetry: state.busy
                              ? null
                              : state.uncertain
                              ? cubit.retryPending
                              : _refresh,
                          retryLabel: state.uncertain
                              ? 'dispatch.retry'
                              : 'dispatch.refresh',
                        ),
                        if (cubit.focusUnavailable) ...[
                          Text('dispatch.focus_unavailable'.tr()),
                          SizedBox(height: AppSpacing.sm),
                        ],
                        if (cubit.hasHistoryFilter) ...[
                          TextButton(
                            key: const ValueKey('dispatch-show-all'),
                            onPressed: state.canNavigate && !_navigating
                                ? cubit.showAllHistory
                                : null,
                            child: Text('dispatch.show_all'.tr()),
                          ),
                          SizedBox(height: AppSpacing.sm),
                        ],
                        if (featured != null) ...[
                          _RequestCard(
                            request: featured,
                            offer: cubit.candidateFor(featured),
                            enabled: state.canAct && !_navigating,
                            onApprove: _approve,
                            onDecline: _decline,
                            onCancel: _cancel,
                            onAppliance: state.canNavigate && !_navigating
                                ? (id) => _open(
                                    applianceInventory: true,
                                    applianceId: id,
                                  )
                                : null,
                          ),
                          SizedBox(height: AppSpacing.md),
                        ],
                        Text(
                          (cubit.isCustomer
                                  ? 'dispatch.intro'
                                  : 'dispatch.provider_intro')
                              .tr(),
                        ),
                        SizedBox(height: AppSpacing.md),
                        Text('dispatch.manual_note'.tr()),
                        SizedBox(height: AppSpacing.md),
                        Text('dispatch.limitations'.tr()),
                        SizedBox(height: AppSpacing.md),
                        if (cubit.isCustomer) ...[
                          if (cubit.hasHiddenActiveSearch) ...[
                            AppCard(
                              key: const ValueKey(
                                'inspection-active-elsewhere',
                              ),
                              child: Semantics(
                                liveRegion: true,
                                child: Text('dispatch.active_elsewhere'.tr()),
                              ),
                            ),
                            SizedBox(height: AppSpacing.md),
                          ],
                          if (state.applianceError != null) ...[
                            Text(
                              'dispatch.appliance_load_failed'.tr(),
                              key: const ValueKey('dispatch-appliance-error'),
                            ),
                            TextButton(
                              key: const ValueKey('dispatch-reload-appliances'),
                              onPressed: state.busy || state.uncertain
                                  ? null
                                  : _refresh,
                              child: Text('maintenance.refresh'.tr()),
                            ),
                          ],
                          if (state.maintenancePending) ...[
                            Text('maintenance.pending_note'.tr()),
                            SizedBox(height: AppSpacing.md),
                          ],
                          if (cubit.isDemo && state.draftId == null) ...[
                            AppButton(
                              key: const ValueKey('dispatch-enable-samples'),
                              label: 'dispatch.enable_samples'.tr(),
                              variant: ButtonVariant.outline,
                              onPressed: state.canAct && !_navigating
                                  ? _samples
                                  : null,
                            ),
                            SizedBox(height: AppSpacing.md),
                          ],
                          if (state.draftId != null)
                            _InspectionForm(
                              key: ValueKey(state.draftId),
                              appliances: state.appliances,
                              appliancesFresh: state.appliancesFresh,
                              selectedApplianceId: state.selectedApplianceId,
                              enabled: state.canEditDraft,
                              onCancel: _leave,
                              onEnableSamples: _samples,
                              confirmSampleSearch: _confirmSampleSearch,
                            )
                          else ...[
                            if (state.selectedAppliance != null) ...[
                              Text(
                                state.selectedAppliance!.label,
                                style: context.textTheme.titleMedium,
                              ),
                              SizedBox(height: AppSpacing.sm),
                            ] else if (state.appliancesFresh &&
                                state.selectedApplianceId != null) ...[
                              Text('dispatch.appliance_unavailable'.tr()),
                              SizedBox(height: AppSpacing.sm),
                            ],
                            AppButton(
                              key: const ValueKey('dispatch-new'),
                              label: 'dispatch.new'.tr(),
                              prefixIcon: const Icon(
                                Icons.person_search_outlined,
                              ),
                              onPressed: state.canStart && !_navigating
                                  ? cubit.startDraft
                                  : null,
                            ),
                            SizedBox(height: AppSpacing.sm),
                            Text('dispatch.inspection_description'.tr()),
                            if (state.appliancesFresh &&
                                state.appliances.isEmpty) ...[
                              SizedBox(height: AppSpacing.sm),
                              Text('dispatch.no_appliances'.tr()),
                              TextButton(
                                key: const ValueKey('dispatch-add-appliance'),
                                onPressed: state.canNavigate && !_navigating
                                    ? () => _open(applianceInventory: true)
                                    : null,
                                child: Text('maintenance.appliances.open'.tr()),
                              ),
                            ],
                          ],
                          TextButton(
                            key: const ValueKey('dispatch-ordinary-quotes'),
                            onPressed: state.canRequestService && !_navigating
                                ? () => _open(applianceInventory: false)
                                : null,
                            child: Text('dispatch.ordinary'.tr()),
                          ),
                          Text('dispatch.service_description'.tr()),
                        ] else
                          _ProviderAvailability(state: state),
                        SizedBox(height: AppSpacing.lg),
                        Text(
                          'dispatch.ranking'.tr(),
                          style: context.textTheme.bodySmall,
                        ),
                        SizedBox(height: AppSpacing.lg),
                        if (history.isEmpty ||
                            offers.isNotEmpty ||
                            visits.isNotEmpty) ...[
                          Semantics(
                            header: true,
                            child: Text(
                              (cubit.isCustomer
                                      ? 'dispatch.history'
                                      : 'dispatch.incoming')
                                  .tr(),
                              style: context.textTheme.titleLarge,
                            ),
                          ),
                          SizedBox(height: AppSpacing.md),
                        ],
                        if (state.fresh &&
                            allRequests.isEmpty &&
                            offers.isEmpty &&
                            visits.isEmpty &&
                            history.isEmpty) ...[
                          Text(
                            (cubit.isCustomer
                                    ? 'dispatch.empty_history'
                                    : 'dispatch.empty_offers')
                                .tr(),
                          ),
                          SizedBox(height: AppSpacing.md),
                        ],
                      ],
                    );
                  }
                  final row = index - 1;
                  Widget card;
                  if (row < requests.length) {
                    final request = requests[row];
                    card = _RequestCard(
                      request: request,
                      offer: cubit.candidateFor(request),
                      enabled:
                          state.canAct && state.draftId == null && !_navigating,
                      onApprove: _approve,
                      onDecline: _decline,
                      onCancel: _cancel,
                      onAppliance: state.canNavigate && !_navigating
                          ? (id) =>
                                _open(applianceInventory: true, applianceId: id)
                          : null,
                    );
                  } else if (row < requests.length + offers.length) {
                    card = _OfferCard(
                      offer: offers[row - requests.length],
                      enabled: state.canAct && !_navigating,
                    );
                  } else if (index < historyStart) {
                    card = _VisitCard(
                      visit: visits[row - requests.length - offers.length],
                      onCancel: state.canAct && !_navigating ? _cancel : null,
                    );
                  } else if (index == historyStart) {
                    card = Semantics(
                      header: true,
                      child: Text(
                        'dispatch.offer_history'.tr(),
                        style: context.textTheme.titleLarge,
                      ),
                    );
                  } else {
                    card = _OfferCard(offer: history[index - historyStart - 1]);
                  }
                  return Padding(
                    padding: EdgeInsets.only(bottom: AppSpacing.md),
                    child: card,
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

class _InspectionForm extends StatefulWidget {
  const _InspectionForm({
    super.key,
    required this.appliances,
    required this.appliancesFresh,
    required this.selectedApplianceId,
    required this.enabled,
    required this.onCancel,
    required this.onEnableSamples,
    required this.confirmSampleSearch,
  });
  final List<CustomerAppliance> appliances;
  final bool appliancesFresh;
  final String? selectedApplianceId;
  final bool enabled;
  final VoidCallback onCancel;
  final VoidCallback onEnableSamples;
  final Future<bool> Function() confirmSampleSearch;
  @override
  State<_InspectionForm> createState() => _InspectionFormState();
}

class _InspectionFormState extends State<_InspectionForm> {
  final _fields = <String, TextEditingController>{
    for (final key in [
      'summary',
      'description',
      'city',
      'address',
      'latitude',
      'longitude',
    ])
      key: TextEditingController(),
  };
  bool _locationConsent = false;
  bool _disclosureConsent = false;

  @override
  void didUpdateWidget(covariant _InspectionForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    final selected = widget.appliances
        .where((row) => row.id == widget.selectedApplianceId)
        .firstOrNull;
    final previous = oldWidget.appliances
        .where((row) => row.id == oldWidget.selectedApplianceId)
        .firstOrNull;
    if (!widget.appliancesFresh ||
        selected != previous ||
        widget.selectedApplianceId != oldWidget.selectedApplianceId) {
      _locationConsent = false;
      _disclosureConsent = false;
    }
  }

  void _changed() {
    context.read<InspectionDispatchCubit>().markDirty();
    setState(() {
      _locationConsent = false;
      _disclosureConsent = false;
    });
  }

  void _samplePoint() {
    _fields['latitude']!.text = '30.0444';
    _fields['longitude']!.text = '31.2357';
    if (_fields['city']!.text.isEmpty) _fields['city']!.text = 'Cairo';
    _changed();
  }

  Future<void> _submit({bool sampleResponse = false}) async {
    final cubit = context.read<InspectionDispatchCubit>();
    if (sampleResponse && (!await widget.confirmSampleSearch() || !mounted)) {
      return;
    }
    await cubit.submitForm(
      applianceId: widget.selectedApplianceId ?? '',
      summary: _fields['summary']!.text,
      description: _fields['description']!.text,
      city: _fields['city']!.text,
      address: _fields['address']!.text,
      latitude: _fields['latitude']!.text,
      longitude: _fields['longitude']!.text,
      locationConsent: _locationConsent,
      disclosureConsent: _disclosureConsent,
      sampleResponse: sampleResponse,
    );
  }

  @override
  void dispose() {
    for (final controller in _fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AppCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<String>(
          key: const ValueKey('dispatch-appliance'),
          initialValue: widget.selectedApplianceId,
          isExpanded: true,
          itemHeight: null,
          decoration: InputDecoration(labelText: 'dispatch.appliance'.tr()),
          items: [
            if (widget.selectedApplianceId != null &&
                (!widget.appliancesFresh ||
                    !widget.appliances.any(
                      (row) => row.id == widget.selectedApplianceId,
                    )))
              DropdownMenuItem(
                value: widget.selectedApplianceId,
                enabled: false,
                child: Text('dispatch.appliance_unavailable'.tr()),
              ),
            for (final appliance
                in widget.appliancesFresh
                    ? widget.appliances
                    : const <CustomerAppliance>[])
              DropdownMenuItem(
                value: appliance.id,
                child: Text(appliance.label),
              ),
          ],
          onChanged: widget.enabled
              ? (value) {
                  if (value == null) return;
                  context.read<InspectionDispatchCubit>().selectAppliance(
                    value,
                  );
                  _changed();
                }
              : null,
        ),
        SizedBox(height: AppSpacing.md),
        Text('dispatch.summary_note'.tr()),
        for (final key in _fields.keys) ...[
          SizedBox(height: AppSpacing.md),
          AppTextField(
            key: ValueKey('dispatch-$key'),
            label: 'dispatch.$key'.tr(),
            controller: _fields[key],
            enabled: widget.enabled,
            maxLines: key == 'description' || key == 'address' ? 3 : 1,
            maxLength: switch (key) {
              'summary' => 240,
              'description' => 3000,
              'city' => 100,
              'address' => 500,
              _ => 16,
            },
            keyboardType: key == 'latitude' || key == 'longitude'
                ? const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  )
                : TextInputType.text,
            onChanged: (_) => _changed(),
          ),
        ],
        if (context.read<InspectionDispatchCubit>().isDemo) ...[
          TextButton(
            key: const ValueKey('dispatch-sample-point'),
            onPressed: widget.enabled ? _samplePoint : null,
            child: Text('dispatch.sample_point'.tr()),
          ),
          TextButton(
            key: const ValueKey('dispatch-enable-samples'),
            onPressed: widget.enabled ? widget.onEnableSamples : null,
            child: Text('dispatch.enable_samples'.tr()),
          ),
        ],
        CheckboxListTile(
          key: const ValueKey('dispatch-location-consent'),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: Text('dispatch.location_consent'.tr()),
          value: _locationConsent,
          onChanged: widget.enabled
              ? (value) {
                  context.read<InspectionDispatchCubit>().markDirty();
                  setState(() => _locationConsent = value ?? false);
                }
              : null,
        ),
        CheckboxListTile(
          key: const ValueKey('dispatch-disclosure-consent'),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: Text('dispatch.disclosure_consent'.tr()),
          value: _disclosureConsent,
          onChanged: widget.enabled
              ? (value) {
                  context.read<InspectionDispatchCubit>().markDirty();
                  setState(() => _disclosureConsent = value ?? false);
                }
              : null,
        ),
        SizedBox(height: AppSpacing.md),
        if (context.read<InspectionDispatchCubit>().isDemo) ...[
          Text('dispatch.sample_search_note'.tr()),
          SizedBox(height: AppSpacing.sm),
          AppButton(
            key: const ValueKey('dispatch-sample-search'),
            label: 'dispatch.sample_search'.tr(),
            onPressed: widget.enabled
                ? () => _submit(sampleResponse: true)
                : null,
          ),
          SizedBox(height: AppSpacing.md),
        ],
        AppButton(
          key: const ValueKey('dispatch-submit'),
          label: 'dispatch.submit'.tr(),
          variant: context.read<InspectionDispatchCubit>().isDemo
              ? ButtonVariant.outline
              : ButtonVariant.primary,
          onPressed: widget.enabled ? _submit : null,
        ),
        TextButton(
          onPressed:
              context.read<InspectionDispatchCubit>().state.busy ||
                  context.read<InspectionDispatchCubit>().state.uncertain
              ? null
              : widget.onCancel,
          child: Text('common.cancel'.tr()),
        ),
      ],
    ),
  );
}

class _ProviderAvailability extends StatefulWidget {
  const _ProviderAvailability({required this.state});
  final InspectionScreenState state;
  @override
  State<_ProviderAvailability> createState() => _ProviderAvailabilityState();
}

class _ProviderAvailabilityState extends State<_ProviderAvailability> {
  final _latitude = TextEditingController();
  final _longitude = TextEditingController();
  bool _consent = false;

  Future<void> _report() async {
    final cubit = context.read<InspectionDispatchCubit>();
    await cubit.reportAvailability(
      latitude: _latitude.text,
      longitude: _longitude.text,
      consent: _consent,
    );
    if (mounted) setState(() => _consent = false);
  }

  @override
  void dispose() {
    _latitude.dispose();
    _longitude.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<InspectionDispatchCubit>();
    final presence = widget.state.snapshot?.presence;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'dispatch.availability'.tr(),
            style: context.textTheme.titleLarge,
          ),
          SizedBox(height: AppSpacing.md),
          if (presence?.online == true)
            Text(
              'dispatch.fresh_until'.tr(
                namedArgs: {
                  'time': marketplaceDate(
                    context,
                    presence!.observedAt.add(const Duration(seconds: 60)),
                  ),
                },
              ),
            )
          else
            Text('dispatch.stale_presence'.tr()),
          SizedBox(height: AppSpacing.md),
          AppTextField(
            key: const ValueKey('dispatch-provider-latitude'),
            label: 'dispatch.latitude'.tr(),
            controller: _latitude,
            enabled: widget.state.canAct,
            keyboardType: const TextInputType.numberWithOptions(
              decimal: true,
              signed: true,
            ),
            onChanged: (_) => setState(() => _consent = false),
          ),
          SizedBox(height: AppSpacing.md),
          AppTextField(
            key: const ValueKey('dispatch-provider-longitude'),
            label: 'dispatch.longitude'.tr(),
            controller: _longitude,
            enabled: widget.state.canAct,
            keyboardType: const TextInputType.numberWithOptions(
              decimal: true,
              signed: true,
            ),
            onChanged: (_) => setState(() => _consent = false),
          ),
          CheckboxListTile(
            key: const ValueKey('dispatch-availability-consent'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text('dispatch.availability_consent'.tr()),
            value: _consent,
            onChanged: widget.state.canAct
                ? (value) => setState(() => _consent = value ?? false)
                : null,
          ),
          AppButton(
            key: const ValueKey('dispatch-online'),
            label: 'dispatch.online'.tr(),
            onPressed: widget.state.canAct && _consent ? _report : null,
          ),
          SizedBox(height: AppSpacing.sm),
          AppButton(
            key: const ValueKey('dispatch-offline'),
            label: 'dispatch.offline'.tr(),
            variant: ButtonVariant.outline,
            onPressed: widget.state.canAct ? cubit.goOffline : null,
          ),
        ],
      ),
    );
  }
}

class _FeeTerms extends StatelessWidget {
  const _FeeTerms({required this.providerName, required this.fee});
  final String providerName;
  final InspectionFeeSnapshot fee;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(providerName, style: context.textTheme.titleMedium),
      SizedBox(height: AppSpacing.sm),
      Text(
        marketplaceMoney(context, fee.feeMinor),
        style: context.textTheme.headlineSmall,
      ),
      Text(
        'maintenance.pricing.version'.tr(
          namedArgs: {'revision': '${fee.revision}'},
        ),
      ),
      SizedBox(height: AppSpacing.sm),
      Text(
        'maintenance.pricing.inclusions'.tr(),
        style: context.textTheme.titleSmall,
      ),
      Text(fee.inclusions),
      SizedBox(height: AppSpacing.sm),
      Text(
        'maintenance.pricing.exclusions'.tr(),
        style: context.textTheme.titleSmall,
      ),
      Text(
        fee.exclusions.isEmpty
            ? 'maintenance.pricing.no_exclusions'.tr()
            : fee.exclusions,
      ),
      SizedBox(height: AppSpacing.sm),
      Text(
        (fee.isSample
                ? 'maintenance.pricing.sample_source'
                : 'maintenance.pricing.provider_source')
            .tr(),
      ),
      SizedBox(height: AppSpacing.sm),
      Text('maintenance.pricing.separate_fee'.tr()),
    ],
  );
}

class _RequestCard extends StatelessWidget {
  const _RequestCard({
    required this.request,
    required this.offer,
    required this.enabled,
    required this.onApprove,
    required this.onDecline,
    required this.onCancel,
    this.onAppliance,
  });
  final InspectionRequest request;
  final InspectionOffer? offer;
  final bool enabled;
  final Future<void> Function(InspectionRequest, InspectionOffer) onApprove;
  final Future<void> Function(InspectionRequest, InspectionOffer) onDecline;
  final Future<void> Function(String) onCancel;
  final Future<void> Function(String)? onAppliance;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<InspectionDispatchCubit>();
    final visit = cubit.visitFor(request);
    return AppCard(
      key: ValueKey('dispatch-request-${request.id}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(request.type.labelKey.tr(), style: context.textTheme.labelLarge),
          Text(request.summary, style: context.textTheme.titleLarge),
          SizedBox(height: AppSpacing.sm),
          Text('dispatch.status.${request.status.wireName}'.tr()),
          Text('dispatch.wave'.tr(namedArgs: {'wave': '${request.wave}'})),
          Text(request.city),
          ExpansionTile(
            key: PageStorageKey('inspection-private-details-${request.id}'),
            tilePadding: EdgeInsets.zero,
            title: Text('requests.detail_title'.tr()),
            children: [
              Text(request.description),
              SizedBox(height: AppSpacing.sm),
              Text(request.address),
            ],
          ),
          TextButton.icon(
            key: ValueKey('inspection-appliance-details-${request.id}'),
            onPressed: onAppliance == null
                ? null
                : () => onAppliance!(request.applianceId),
            icon: const Icon(Icons.kitchen_outlined),
            label: Text('requests.appliance_view'.tr()),
          ),
          SizedBox(height: AppSpacing.sm),
          Text('dispatch.frozen'.tr(), style: context.textTheme.bodySmall),
          if (visit != null) ...[
            SizedBox(height: AppSpacing.md),
            _VisitDetails(visit: visit),
          ] else if (offer != null) ...[
            SizedBox(height: AppSpacing.md),
            _FeeTerms(providerName: offer!.providerName, fee: offer!.fee),
            if (offer!.reservationUntil != null &&
                request.status == InspectionRequestStatus.awaitingFee)
              Text(
                'dispatch.reserved_until'.tr(
                  namedArgs: {
                    'time': marketplaceDate(context, offer!.reservationUntil!),
                  },
                ),
              ),
          ],
          if (request.status == InspectionRequestStatus.awaitingFee &&
              offer != null) ...[
            SizedBox(height: AppSpacing.md),
            AppButton(
              key: ValueKey('dispatch-approve-${request.id}'),
              label: 'dispatch.approve'.tr(),
              onPressed: enabled ? () => onApprove(request, offer!) : null,
            ),
            TextButton(
              key: ValueKey('dispatch-decline-${request.id}'),
              onPressed: enabled ? () => onDecline(request, offer!) : null,
              child: Text('dispatch.decline'.tr()),
            ),
          ],
          if (request.status == InspectionRequestStatus.searching ||
              request.status == InspectionRequestStatus.needsRetry) ...[
            SizedBox(height: AppSpacing.md),
            AppButton(
              key: ValueKey('dispatch-advance-${request.id}'),
              label:
                  (request.status == InspectionRequestStatus.needsRetry
                          ? 'dispatch.find_another'
                          : 'dispatch.advance')
                      .tr(),
              variant: ButtonVariant.outline,
              onPressed: enabled ? () => cubit.advance(request.id) : null,
            ),
            if (cubit.isDemo &&
                request.status == InspectionRequestStatus.searching)
              AppButton(
                key: ValueKey('dispatch-simulate-${request.id}'),
                label: 'dispatch.sample_response'.tr(),
                variant: ButtonVariant.outline,
                onPressed: enabled
                    ? () => cubit.simulateResponse(request.id)
                    : null,
              ),
          ],
          if (request.status == InspectionRequestStatus.noMatch) ...[
            SizedBox(height: AppSpacing.md),
            Text(
              (cubit.isDemo ? 'dispatch.demo_no_match' : 'dispatch.no_match')
                  .tr(),
            ),
          ],
          if (request.status == InspectionRequestStatus.confirmed &&
              visit == null) ...[
            SizedBox(height: AppSpacing.md),
            Text('dispatch.confirmed_note'.tr()),
          ],
          if (request.status != InspectionRequestStatus.cancelled &&
              request.status != InspectionRequestStatus.noMatch)
            TextButton(
              key: ValueKey('dispatch-cancel-${request.id}'),
              onPressed: enabled ? () => onCancel(request.id) : null,
              child: Text('dispatch.cancel'.tr()),
            ),
          _DispatchEvents(requestId: request.id),
        ],
      ),
    );
  }
}

class _OfferCard extends StatelessWidget {
  const _OfferCard({required this.offer, this.enabled = false});
  final InspectionOffer offer;
  final bool enabled;
  @override
  Widget build(BuildContext context) {
    final cubit = context.read<InspectionDispatchCubit>();
    final distance = {
      'distance': NumberFormat(
        '0.#',
        context.locale.toString(),
      ).format(offer.distanceKm),
    };
    return AppCard(
      key: ValueKey('dispatch-offer-${offer.id}'),
      color: offer.status.isIncoming
          ? null
          : context.colors.surfaceContainerHighest,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListingLocationHeader(
            category: offer.type.labelKey.tr(),
            location: 'dispatch.distance_short'.tr(namedArgs: distance),
            locationSemanticsLabel: 'dispatch.distance'.tr(namedArgs: distance),
          ),
          Text(offer.summary, style: context.textTheme.titleLarge),
          Text(offer.city),
          SizedBox(height: AppSpacing.sm),
          if (offer.status.isIncoming) ...[
            Text(
              (offer.status == InspectionOfferStatus.reserved
                      ? 'dispatch.reserved_until'
                      : 'dispatch.expires')
                  .tr(
                    namedArgs: {
                      'time': marketplaceDate(
                        context,
                        offer.reservationUntil ?? offer.expiresAt,
                      ),
                    },
                  ),
            ),
            SizedBox(height: AppSpacing.md),
            _FeeTerms(providerName: offer.providerName, fee: offer.fee),
            SizedBox(height: AppSpacing.md),
            if (offer.status == InspectionOfferStatus.pending)
              AppButton(
                key: ValueKey('dispatch-respond-${offer.id}'),
                label: 'dispatch.respond'.tr(),
                onPressed: enabled && !cubit.isCustomer
                    ? () => cubit.respond(offer.id, accept: true)
                    : null,
              )
            else
              Text('dispatch.waiting_customer'.tr()),
            TextButton(
              key: ValueKey('dispatch-reject-${offer.id}'),
              onPressed: enabled
                  ? () => cubit.respond(offer.id, accept: false)
                  : null,
              child: Text(
                (offer.status == InspectionOfferStatus.reserved
                        ? 'dispatch.withdraw_response'
                        : 'dispatch.reject')
                    .tr(),
              ),
            ),
          ] else ...[
            Text(
              'dispatch.status.${offer.status.wireName}'.tr(),
              style: context.textTheme.titleMedium,
            ),
            Text(
              'dispatch.offer_fee'.tr(
                namedArgs: {
                  'amount': marketplaceMoney(context, offer.fee.feeMinor),
                },
              ),
            ),
            Text(
              'dispatch.offered_at'.tr(
                namedArgs: {'date': marketplaceDate(context, offer.createdAt)},
              ),
              style: context.textTheme.bodySmall,
            ),
          ],
        ],
      ),
    );
  }
}

class _VisitCard extends StatelessWidget {
  const _VisitCard({required this.visit, this.onCancel});
  final InspectionVisit visit;
  final Future<void> Function(String)? onCancel;
  @override
  Widget build(BuildContext context) => AppCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _VisitDetails(visit: visit),
        if (visit.status == InspectionVisitStatus.confirmed)
          TextButton(
            onPressed: onCancel == null
                ? null
                : () => onCancel!(visit.requestId),
            child: Text('dispatch.cancel'.tr()),
          ),
        _DispatchEvents(requestId: visit.requestId),
      ],
    ),
  );
}

class _VisitDetails extends StatelessWidget {
  const _VisitDetails({required this.visit});
  final InspectionVisit visit;

  @override
  Widget build(BuildContext context) => Column(
    key: ValueKey('dispatch-visit-${visit.id}'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        'dispatch.status.${visit.status.wireName}'.tr(),
        style: context.textTheme.titleLarge,
      ),
      SizedBox(height: AppSpacing.md),
      _FeeTerms(providerName: visit.providerName, fee: visit.fee),
      SizedBox(height: AppSpacing.md),
      Text(
        'dispatch.visit_created'.tr(
          namedArgs: {'date': marketplaceDate(context, visit.createdAt)},
        ),
      ),
      if (visit.cancelledAt != null)
        Text(
          'dispatch.visit_cancelled'.tr(
            namedArgs: {'date': marketplaceDate(context, visit.cancelledAt!)},
          ),
        ),
      SizedBox(height: AppSpacing.sm),
      Text(visit.city),
      if (visit.address != null) Text(visit.address!),
      if (visit.description != null) Text(visit.description!),
      if (visit.status == InspectionVisitStatus.confirmed) ...[
        SizedBox(height: AppSpacing.md),
        Text('dispatch.confirmed_note'.tr()),
      ],
    ],
  );
}

class _DispatchEvents extends StatelessWidget {
  const _DispatchEvents({required this.requestId});
  final String requestId;

  String _label(InspectionDispatchEvent event) =>
      const {
        'submitted',
        'offer_sent',
        'no_match',
        'wave_started',
        'offer_declined',
        'sample_response',
        'offer_reserved',
        'visit_confirmed',
        'fee_declined',
        'cancelled',
        'offer_expired',
        'reservation_expired',
      }.contains(event.kind)
      ? 'dispatch.event.${event.kind}'
      : 'dispatch.event.recorded';

  @override
  Widget build(BuildContext context) {
    final events = context.read<InspectionDispatchCubit>().eventsFor(requestId);
    if (events.isEmpty) return const SizedBox.shrink();
    return ExpansionTile(
      key: PageStorageKey('dispatch-events-$requestId'),
      tilePadding: EdgeInsets.zero,
      title: Text('dispatch.events'.tr()),
      children: [
        for (final event in events)
          Padding(
            key: ValueKey('dispatch-event-${event.id}'),
            padding: EdgeInsets.only(bottom: AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(_label(event).tr(), style: context.textTheme.titleSmall),
                Text(
                  'dispatch.event_time'.tr(
                    namedArgs: {
                      'date': marketplaceDate(context, event.createdAt),
                    },
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
