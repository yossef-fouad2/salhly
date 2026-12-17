import '../../core/i18n/locale_keys.g.dart';
import '../../data/models/ai_diagnosis.dart';
import '../../imports/imports.dart';
import '../../shared/motion/app_motion.dart';
import 'service_request_form_cubit.dart';

String _aiLabel(BuildContext context, String key) {
  if (context.trExists(key)) return context.tr(key);
  // A mounted request can keep an older asset catalog across a hot reload.
  Object? value = CodegenLoader.mapLocales[context.locale.languageCode];
  for (final segment in key.split('.')) {
    value = value is Map<String, dynamic> ? value[segment] : null;
  }
  return value is String ? value : context.tr('ai.errors.unavailable');
}

/// Only this optional panel rebuilds as assistance moves through its states.
class RequestAiPanel extends StatefulWidget {
  const RequestAiPanel({super.key});

  @override
  State<RequestAiPanel> createState() => _RequestAiPanelState();
}

class _RequestAiPanelState extends State<RequestAiPanel> {
  bool _expanded = false;

  @override
  Widget build(
    BuildContext context,
  ) => BlocBuilder<ServiceRequestFormCubit, ServiceRequestFormState>(
    buildWhen: (previous, current) =>
        previous.canEdit != current.canEdit ||
        previous.aiInputReady != current.aiInputReady ||
        previous.aiLoading != current.aiLoading ||
        previous.aiConsent != current.aiConsent ||
        previous.aiSuggestion != current.aiSuggestion ||
        previous.aiPhoto?.id != current.aiPhoto?.id ||
        !listEquals(previous.draft.photos, current.draft.photos) ||
        previous.aiMessage != current.aiMessage ||
        previous.categories != current.categories,
    builder: (context, state) {
      final cubit = context.read<ServiceRequestFormCubit>();
      final suggestion = state.aiSuggestion;
      final message = state.aiMessage;
      final failed = message != null && message != 'ai.applied';
      final hasAttempt = state.aiLoading || suggestion != null || failed;
      final expanded = _expanded || hasAttempt;
      return AppCard(
        key: const ValueKey('request-ai-panel'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: context.colors.secondaryContainer,
                    borderRadius: AppBorders.md,
                  ),
                  child: Padding(
                    padding: EdgeInsets.all(AppSpacing.ms),
                    child: Icon(
                      Icons.auto_awesome_outlined,
                      color: context.colors.onSecondaryContainer,
                    ),
                  ),
                ),
                SizedBox(width: AppSpacing.ms),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'ai.eyebrow'.tr(),
                        style: context.textTheme.labelMedium?.copyWith(
                          color: context.colors.onSurfaceVariant,
                          letterSpacing: 0.6,
                        ),
                      ),
                      SizedBox(height: AppSpacing.xs),
                      Text(
                        'ai.title'.tr(),
                        style: context.textTheme.titleLarge,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (!cubit.aiIsDemo) ...[
              SizedBox(height: AppSpacing.ms),
              Text(
                'ai.intro'.tr(),
                style: context.textTheme.bodyMedium?.copyWith(
                  color: context.colors.onSurfaceVariant,
                ),
              ),
              if (expanded || message != null) ...[
                SizedBox(height: AppSpacing.md),
                _AiStatus(
                  key: ValueKey(suggestion != null),
                  loading: state.aiLoading,
                  message: message,
                  failed: failed,
                  suggestion: suggestion == null
                      ? null
                      : _AiSuggestion(suggestion: suggestion, state: state),
                ),
              ],
            ],
            if (cubit.aiIsDemo) ...[
              SizedBox(height: AppSpacing.ms),
              Text('ai.errors.demo'.tr()),
            ] else if (!expanded) ...[
              SizedBox(height: AppSpacing.md),
              AppButton(
                key: const ValueKey('ai-open'),
                label: 'ai.open'.tr(),
                variant: ButtonVariant.outline,
                prefixIcon: const Icon(Icons.auto_awesome_outlined),
                onPressed: state.canEdit
                    ? () => setState(() => _expanded = true)
                    : null,
              ),
            ] else if (suggestion == null && !state.aiLoading) ...[
              SizedBox(height: AppSpacing.md),
              if (state.draft.photos.length > 1) ...[
                Text(
                  'ai.select_photo'.tr(),
                  style: context.textTheme.labelLarge,
                ),
                SizedBox(height: AppSpacing.sm),
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.sm,
                  children: [
                    for (final (index, photo) in state.draft.photos.indexed)
                      ChoiceChip(
                        key: ValueKey('ai-photo-${photo.id}'),
                        avatar: const Icon(Icons.image_outlined, size: 18),
                        label: Text(
                          'ai.photo'.tr(namedArgs: {'number': '${index + 1}'}),
                        ),
                        selected: state.aiPhoto?.id == photo.id,
                        onSelected: state.canEdit
                            ? (_) => cubit.selectAiPhoto(photo.id)
                            : null,
                      ),
                  ],
                ),
                SizedBox(height: AppSpacing.sm),
              ],
              if (!state.aiInputReady) ...[
                Text('ai.requirements'.tr()),
                SizedBox(height: AppSpacing.sm),
              ],
              if (!failed) ...[
                Text('ai.privacy'.tr(), style: context.textTheme.bodySmall),
                SizedBox(height: AppSpacing.ms),
              ],
              AppButton(
                key: ValueKey(failed ? 'ai-retry' : 'ai-consent'),
                label: _aiLabel(context, failed ? 'ai.retry' : 'ai.consent'),
                prefixIcon: Icon(
                  failed ? Icons.refresh_rounded : Icons.cloud_upload_outlined,
                ),
                onPressed: state.canEdit && state.aiInputReady
                    ? () {
                        final current = cubit.state;
                        if (!current.canEdit ||
                            !current.aiInputReady ||
                            current.step != 0 ||
                            current.aiLoading ||
                            current.aiSuggestion != null ||
                            current.aiMessage != message ||
                            current.aiPhoto?.id != state.aiPhoto?.id) {
                          return;
                        }
                        context.hideKeyboard();
                        cubit.setAiConsent(true);
                        cubit.analyzeProblem(
                          locale: context.locale.languageCode,
                        );
                      }
                    : null,
              ),
            ],
            if (!cubit.aiIsDemo && expanded)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  key: ValueKey(hasAttempt ? 'ai-dismiss' : 'ai-hide'),
                  onPressed: state.canEdit
                      ? () {
                          cubit.dismissAiSuggestion();
                          setState(() => _expanded = false);
                        }
                      : null,
                  child: Text(
                    _aiLabel(
                      context,
                      hasAttempt ? 'ai.continue_manually' : 'ai.hide',
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}

class _AiStatus extends StatefulWidget {
  const _AiStatus({
    super.key,
    required this.loading,
    required this.message,
    required this.failed,
    this.suggestion,
  });
  final bool loading;
  final String? message;
  final bool failed;
  final Widget? suggestion;

  @override
  State<_AiStatus> createState() => _AiStatusState();
}

class _AiStatusState extends State<_AiStatus>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: AppDurations.quick,
  );
  late final _opacity = CurvedAnimation(
    parent: _controller,
    curve: AppCurves.decelerate,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!AppMotion.isEnabled(context)) {
      _controller.value = 1;
    } else if (_controller.isDismissed) {
      _controller.forward();
    }
  }

  @override
  void didUpdateWidget(_AiStatus oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.loading || !widget.loading) return;
    // The send button may have been far below this status at large text sizes.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.loading) return;
      Scrollable.ensureVisible(
        context,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      );
    });
  }

  @override
  void dispose() {
    _opacity.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final (label, icon) = switch (widget.message) {
      final String message => (
        message,
        widget.failed
            ? Icons.error_outline_rounded
            : Icons.check_circle_outline,
      ),
      null when widget.loading => ('ai.progress', Icons.hourglass_top_rounded),
      null when widget.suggestion != null => (
        'ai.review_notice',
        Icons.fact_check_outlined,
      ),
      null => ('ai.disclaimer', Icons.shield_outlined),
    };
    final foreground = widget.failed
        ? context.colors.onErrorContainer
        : context.colors.onSurfaceVariant;
    return FadeTransition(
      key: const ValueKey('ai-status-reveal'),
      opacity: _opacity,
      child: AnimatedBuilder(
        animation: _opacity,
        builder: (_, child) => Transform.translate(
          offset: Offset(0, AppMotion.entranceOffset * (1 - _opacity.value)),
          child: child,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              key: const ValueKey('ai-status'),
              container: true,
              liveRegion: true,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: widget.failed
                      ? context.colors.errorContainer
                      : context.colors.surfaceContainerLow,
                  borderRadius: AppBorders.md,
                ),
                child: Padding(
                  padding: EdgeInsets.all(AppSpacing.ms),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(icon, size: 20, color: foreground),
                      SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          _aiLabel(context, label),
                          key: widget.message != null
                              ? const ValueKey('ai-message')
                              : widget.loading
                              ? const ValueKey('ai-progress')
                              : null,
                          style:
                              (widget.loading || widget.message != null
                                      ? context.textTheme.bodyMedium
                                      : context.textTheme.bodySmall)
                                  ?.copyWith(color: foreground),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (widget.suggestion != null) ...[
              SizedBox(height: AppSpacing.md),
              widget.suggestion!,
            ],
          ],
        ),
      ),
    );
  }
}

class _AiSuggestion extends StatelessWidget {
  const _AiSuggestion({required this.suggestion, required this.state});
  final AiDiagnosis suggestion;
  final ServiceRequestFormState state;

  @override
  Widget build(BuildContext context) {
    final category = state.categories
        .where((c) => c.isActive && c.slug == suggestion.categorySlug)
        .firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(
            'ai.review_title'.tr(),
            style: context.textTheme.titleMedium,
          ),
        ),
        SizedBox(height: AppSpacing.sm),
        Text(
          'ai.category_label'.tr(
            namedArgs: {
              'value':
                  category?.name(context.locale.languageCode) ??
                  'ai.unknown_category'.tr(),
            },
          ),
          style: context.textTheme.labelLarge,
        ),
        SizedBox(height: AppSpacing.sm),
        Text(
          'ai.confidence_label'.tr(
            namedArgs: {
              'value': 'ai.confidence.${suggestion.confidence.name}'.tr(),
            },
          ),
          style: context.textTheme.bodySmall,
        ),
        SizedBox(height: AppSpacing.ms),
        Text(suggestion.title, style: context.textTheme.titleMedium),
        SizedBox(height: AppSpacing.sm),
        Text(suggestion.description),
        SizedBox(height: AppSpacing.md),
        Text(
          suggestion.uncertaintyNotes,
          style: context.textTheme.bodySmall?.copyWith(
            color: context.colors.onSurfaceVariant,
          ),
        ),
        if (suggestion.safetyNotice != null) ...[
          SizedBox(height: AppSpacing.ms),
          Text(
            suggestion.safetyNotice!,
            style: context.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
        if (suggestion.followUpQuestions.isNotEmpty) ...[
          SizedBox(height: AppSpacing.md),
          Text('ai.follow_up'.tr(), style: context.textTheme.labelLarge),
          for (final question in suggestion.followUpQuestions)
            Padding(
              padding: EdgeInsetsDirectional.only(top: AppSpacing.sm),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.help_outline_rounded, size: 18),
                  SizedBox(width: AppSpacing.sm),
                  Expanded(child: Text(question)),
                ],
              ),
            ),
        ],
        if (suggestion.infoNeeded.isNotEmpty) ...[
          SizedBox(height: AppSpacing.md),
          Text('ai.info_needed'.tr(), style: context.textTheme.labelLarge),
          for (final detail in suggestion.infoNeeded)
            Padding(
              padding: EdgeInsetsDirectional.only(top: AppSpacing.sm),
              child: Text(detail),
            ),
        ],
        SizedBox(height: AppSpacing.md),
        Text('ai.apply_hint'.tr(), style: context.textTheme.bodySmall),
        SizedBox(height: AppSpacing.ms),
        AppButton(
          key: const ValueKey('ai-apply'),
          label: 'ai.apply'.tr(),
          prefixIcon: const Icon(Icons.check_rounded),
          onPressed: state.canEdit
              ? context.read<ServiceRequestFormCubit>().applyAiSuggestion
              : null,
        ),
      ],
    );
  }
}
