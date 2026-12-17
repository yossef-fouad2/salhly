import '../../data/models/service_category.dart';
import '../../data/models/service_request.dart';
import '../../imports/imports.dart';
import '../../shared/motion/app_motion.dart';
import 'request_ai_panel.dart';
import 'request_estimate_panel.dart';
import 'request_photo_image.dart';
import 'service_request_form_cubit.dart';

class ServiceRequestProblemStep extends StatelessWidget {
  const ServiceRequestProblemStep({super.key, required this.userId});
  final String userId;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _ApplianceChoices(),
        SizedBox(height: AppSpacing.md),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'requests.category'.tr(),
                style: context.textTheme.titleLarge,
              ),
              SizedBox(height: AppSpacing.ms),
              const _CategoryChoices(),
              SizedBox(height: AppSpacing.lg),
              const _ProblemFields(),
            ],
          ),
        ),
        const RequestEstimatePanel(),
        SizedBox(height: AppSpacing.md),
        _RequestPhotos(userId: userId),
        SizedBox(height: AppSpacing.md),
        const RequestAiPanel(),
      ],
    );
  }
}

class _ProblemFields extends StatefulWidget {
  const _ProblemFields();

  @override
  State<_ProblemFields> createState() => _ProblemFieldsState();
}

class _ProblemFieldsState extends State<_ProblemFields> {
  late final TextEditingController _title;
  late final TextEditingController _description;
  late int _appliedRevision;

  @override
  void initState() {
    super.initState();
    final state = context.read<ServiceRequestFormCubit>().state;
    final draft = state.draft;
    _title = TextEditingController(text: draft.title);
    _description = TextEditingController(text: draft.description);
    _appliedRevision = state.aiAppliedRevision;
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<ServiceRequestFormCubit>();
    final enabled = context.select(
      (ServiceRequestFormCubit cubit) => cubit.state.canEdit,
    );
    return BlocListener<ServiceRequestFormCubit, ServiceRequestFormState>(
      listenWhen: (previous, current) =>
          previous.aiAppliedRevision != current.aiAppliedRevision ||
          previous.draft.title != current.draft.title ||
          previous.draft.description != current.draft.description,
      listener: (_, state) {
        final applied = state.aiAppliedRevision > _appliedRevision;
        _appliedRevision = state.aiAppliedRevision;
        if (_title.text != state.draft.title) _title.text = state.draft.title;
        if (_description.text != state.draft.description) {
          _description.text = state.draft.description;
        }
        if (!applied || !state.canEdit) return;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          Scrollable.ensureVisible(
            context,
            duration: AppMotion.durationOf(context, AppDurations.quick),
            curve: AppCurves.decelerate,
          );
        });
      },
      child: Column(
        children: [
          AppTextField(
            key: const ValueKey('request-title'),
            label: 'requests.title_label'.tr(),
            hint: 'requests.title_hint'.tr(),
            controller: _title,
            maxLength: 120,
            enabled: enabled,
            textInputAction: TextInputAction.next,
            onChanged: cubit.updateTitle,
          ),
          SizedBox(height: AppSpacing.md),
          AppTextField(
            key: const ValueKey('request-description'),
            label: 'requests.description'.tr(),
            hint: 'requests.description_hint'.tr(),
            controller: _description,
            minLines: 4,
            maxLines: 8,
            maxLength: 1000,
            enabled: enabled,
            keyboardType: TextInputType.multiline,
            onChanged: cubit.updateDescription,
          ),
        ],
      ),
    );
  }
}

class _ApplianceChoices extends StatelessWidget {
  const _ApplianceChoices();

  @override
  Widget build(
    BuildContext context,
  ) => BlocBuilder<ServiceRequestFormCubit, ServiceRequestFormState>(
    buildWhen: (previous, current) =>
        previous.canEdit != current.canEdit ||
        previous.appliances != current.appliances ||
        previous.applianceCategories != current.applianceCategories ||
        previous.categories != current.categories ||
        previous.appliancesLoading != current.appliancesLoading ||
        previous.appliancesLoaded != current.appliancesLoaded ||
        previous.applianceMessage != current.applianceMessage ||
        previous.draft.applianceId != current.draft.applianceId,
    builder: (context, state) {
      final cubit = context.read<ServiceRequestFormCubit>();
      return AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'requests.appliance_question'.tr(),
              style: context.textTheme.titleMedium,
            ),
            SizedBox(height: AppSpacing.sm),
            Text('requests.appliance_hint'.tr()),
            SizedBox(height: AppSpacing.md),
            if (state.appliancesLoading)
              LinearProgressIndicator(semanticsLabel: 'common.loading'.tr()),
            if (state.appliancesLoaded && state.applianceOptions.isEmpty)
              Text('requests.appliance_empty'.tr()),
            if (state.appliancesLoaded && state.applianceOptions.isNotEmpty)
              DropdownButtonFormField<String>(
                key: ValueKey('request-appliance-${state.draft.applianceId}'),
                initialValue: state.draft.applianceId,
                isExpanded: true,
                hint: Text('requests.appliance_none'.tr()),
                items: [
                  for (final appliance in state.applianceOptions)
                    DropdownMenuItem(
                      value: appliance.id,
                      child: Text(
                        appliance.label,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: state.canEdit && !state.appliancesLoading
                    ? (id) {
                        if (id != null) cubit.selectAppliance(id);
                      }
                    : null,
              ),
            if (state.applianceMessage != null) ...[
              SizedBox(height: AppSpacing.sm),
              Semantics(
                liveRegion: true,
                child: Text(state.applianceMessage!.tr()),
              ),
            ],
            Wrap(
              spacing: AppSpacing.sm,
              children: [
                if (state.draft.applianceId != null)
                  TextButton(
                    key: const ValueKey('request-clear-appliance'),
                    onPressed: state.canEdit ? cubit.clearAppliance : null,
                    child: Text('requests.appliance_clear'.tr()),
                  ),
                if (!state.appliancesLoaded ||
                    state.applianceMessage != null ||
                    state.applianceOptions.isNotEmpty)
                  TextButton.icon(
                    key: const ValueKey('request-retry-appliances'),
                    onPressed: state.canEdit && !state.appliancesLoading
                        ? cubit.loadAppliances
                        : null,
                    icon: const Icon(Icons.refresh_rounded),
                    label: Text('common.retry'.tr()),
                  ),
              ],
            ),
          ],
        ),
      );
    },
  );
}

class _CategoryChoices extends StatelessWidget {
  const _CategoryChoices();

  @override
  Widget build(BuildContext context) =>
      BlocSelector<
        ServiceRequestFormCubit,
        ServiceRequestFormState,
        ({List<ServiceCategory> categories, String? selected, bool enabled})
      >(
        selector: (state) => (
          categories: state.categories,
          selected: state.draft.categoryId,
          enabled: state.canEdit,
        ),
        builder: (context, view) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (view.categories.isEmpty)
              Text(
                'home.no_categories'.tr(),
                style: context.textTheme.bodyMedium,
              ),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final category in view.categories)
                  ChoiceChip(
                    key: ValueKey('request-category-${category.id}'),
                    label: Text(category.name(context.locale.languageCode)),
                    selected: category.id == view.selected,
                    onSelected: view.enabled
                        ? (_) => context
                              .read<ServiceRequestFormCubit>()
                              .selectCategory(category.id)
                        : null,
                  ),
              ],
            ),
            TextButton.icon(
              onPressed: view.enabled
                  ? context.read<ServiceRequestFormCubit>().load
                  : null,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: Text('requests.refresh_categories'.tr()),
            ),
          ],
        ),
      );
}

class _RequestPhotos extends StatelessWidget {
  const _RequestPhotos({required this.userId});
  final String userId;

  Future<void> _preview(
    BuildContext context,
    RequestPhotoInput photo,
    int index,
  ) async {
    context.hideKeyboard();
    await context.showAppDialog<void>(
      builder: (context) => Dialog(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 640,
            maxHeight: MediaQuery.sizeOf(context).height * 0.75,
          ),
          child: Padding(
            padding: EdgeInsets.all(AppSpacing.md),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: RequestPhotoImage(
                    userId: userId,
                    bytes: photo.bytes,
                    semanticLabel: 'requests.photo_label'.tr(
                      namedArgs: {'number': '${index + 1}'},
                    ),
                  ),
                ),
                SizedBox(height: AppSpacing.sm),
                AppButton(
                  label: 'common.close'.tr(),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(
    BuildContext context,
  ) => BlocBuilder<ServiceRequestFormCubit, ServiceRequestFormState>(
    buildWhen: (previous, current) =>
        previous.canEdit != current.canEdit ||
        previous.operation != current.operation ||
        !listEquals(previous.draft.photos, current.draft.photos),
    builder: (context, state) {
      final cubit = context.read<ServiceRequestFormCubit>();
      return AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'requests.photos_optional'.tr(),
              style: context.textTheme.titleLarge,
            ),
            SizedBox(height: AppSpacing.sm),
            Text(
              'requests.photo_guidance'.tr(),
              style: context.textTheme.bodyMedium?.copyWith(
                color: context.colors.onSurfaceVariant,
              ),
            ),
            if (state.draft.photos.isNotEmpty) ...[
              SizedBox(height: AppSpacing.md),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  for (final (index, photo) in state.draft.photos.indexed)
                    SizedBox(
                      key: ValueKey(photo.id),
                      width: 112,
                      child: Column(
                        children: [
                          Semantics(
                            button: true,
                            child: InkWell(
                              onTap: state.isBusy
                                  ? null
                                  : () => _preview(context, photo, index),
                              borderRadius: AppBorders.lg,
                              child: ClipRRect(
                                borderRadius: AppBorders.lg,
                                child: AspectRatio(
                                  aspectRatio: 1,
                                  child: RequestPhotoImage(
                                    userId: userId,
                                    bytes: photo.bytes,
                                    maxDimension: 320,
                                    fit: BoxFit.cover,
                                    semanticLabel: 'requests.photo_label'.tr(
                                      namedArgs: {'number': '${index + 1}'},
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          IconButton(
                            key: ValueKey('remove-photo-${photo.id}'),
                            tooltip: 'requests.remove_photo'.tr(
                              namedArgs: {'number': '${index + 1}'},
                            ),
                            onPressed: state.canEdit
                                ? () => cubit.removePhoto(photo.id)
                                : null,
                            icon: const Icon(Icons.close_rounded),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
            SizedBox(height: AppSpacing.md),
            AppButton(
              key: const ValueKey('request-add-photo'),
              label: 'requests.add_photo'.tr(
                namedArgs: {
                  'count': '${state.draft.photos.length}',
                  'max': '3',
                },
              ),
              variant: ButtonVariant.outline,
              prefixIcon: const Icon(Icons.add_photo_alternate_outlined),
              isLoading: state.operation == RequestFormOperation.picking,
              onPressed: state.canEdit && state.draft.photos.length < 3
                  ? cubit.pickPhoto
                  : null,
            ),
          ],
        ),
      );
    },
  );
}
