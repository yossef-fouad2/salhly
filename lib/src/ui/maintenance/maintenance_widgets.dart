import 'dart:async';

import '../../imports/imports.dart';
import '../auth/bloc/session_bloc.dart';
import '../marketplace/marketplace_session.dart';

String maintenanceFailureText(String message) =>
    message.startsWith('maintenance.') || message.startsWith('errors.')
    ? message.tr()
    : message;

String maintenanceCalendarDate(BuildContext context, DateTime? date) =>
    date == null
    ? 'maintenance.unknown_date'.tr()
    : DateFormat.yMMMd(context.locale.toString())
          .format(DateTime(date.year, date.month, date.day));

class MaintenanceDemoNotice extends StatelessWidget {
  const MaintenanceDemoNotice({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: AppSpacing.lg),
    child: AppCard(
      color: context.appColors.warningContainer,
      child: DefaultTextStyle.merge(
        style: TextStyle(color: context.appColors.onWarningContainer),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(
                'maintenance.demo.title'.tr(),
                style: context.textTheme.titleMedium?.copyWith(
                  color: context.appColors.onWarningContainer,
                ),
              ),
            ),
            SizedBox(height: AppSpacing.sm),
            Text('maintenance.demo.body'.tr()),
          ],
        ),
      ),
    ),
  );
}

class MaintenanceFeedback extends StatelessWidget {
  const MaintenanceFeedback({
    super.key,
    required this.busy,
    required this.uncertain,
    required this.reloadRequired,
    required this.showRetry,
    this.errorMessage,
    this.onRetry,
  });

  final bool busy;
  final bool uncertain;
  final bool reloadRequired;
  final bool showRetry;
  final String? errorMessage;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (busy) ...[
        LinearProgressIndicator(semanticsLabel: 'common.loading'.tr()),
        SizedBox(height: AppSpacing.md),
      ],
      if (errorMessage != null || uncertain || reloadRequired) ...[
        Semantics(
          liveRegion: true,
          child: AppCard(
            color: context.colors.errorContainer,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  maintenanceFailureText(
                    errorMessage ??
                        (uncertain
                            ? 'maintenance.errors.uncertain'
                            : 'maintenance.reload_required'),
                  ),
                  style: context.textTheme.bodyMedium?.copyWith(
                    color: context.colors.onErrorContainer,
                  ),
                ),
                if (uncertain) ...[
                  SizedBox(height: AppSpacing.sm),
                  Text(
                    'maintenance.pending_note'.tr(),
                    style: context.textTheme.bodyMedium?.copyWith(
                      color: context.colors.onErrorContainer,
                    ),
                  ),
                ],
                if (showRetry) ...[
                  SizedBox(height: AppSpacing.md),
                  AppButton(
                    key: ValueKey(
                      uncertain
                          ? 'maintenance-retry-original'
                          : 'maintenance-retry-load',
                    ),
                    label:
                        (uncertain
                                ? 'maintenance.retry_original'
                                : reloadRequired
                                ? 'maintenance.reload'
                                : 'maintenance.refresh')
                            .tr(),
                    variant: ButtonVariant.outline,
                    onPressed: busy ? null : onRetry,
                  ),
                ],
              ],
            ),
          ),
        ),
        SizedBox(height: AppSpacing.md),
      ],
    ],
  );
}

Future<bool> maintenanceConfirm(
  BuildContext context, {
  required String titleKey,
  required String bodyKey,
  required String confirmKey,
  String cancelKey = 'common.cancel',
  WidgetBuilder? detailsBuilder,
}) async {
  final session = context.read<SessionBloc>();
  final user = session.state.user;
  if (user == null) return false;
  final revoked = ValueNotifier(false);
  final guard = MarketplaceSession(
    session: session,
    userId: user.id,
    role: user.role,
    onRevoked: () => revoked.value = true,
  );
  try {
    final result = await context.showAppDialog<bool>(
      builder: (dialogContext) => ValueListenableBuilder<bool>(
        valueListenable: revoked,
        builder: (context, _, _) => !guard.active
            ? const SizedBox.shrink()
            : AlertDialog(
                scrollable: true,
                title: Text(titleKey.tr()),
                content: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (detailsBuilder != null) ...[
                      detailsBuilder(context),
                      SizedBox(height: AppSpacing.lg),
                    ],
                    Text(bodyKey.tr()),
                  ],
                ),
                actions: [
                  TextButton(
                    key: const ValueKey('maintenance-confirm-cancel'),
                    onPressed: () => Navigator.of(dialogContext).pop(false),
                    child: Text(cancelKey.tr()),
                  ),
                  TextButton(
                    key: const ValueKey('maintenance-confirm-accept'),
                    onPressed: () => Navigator.of(dialogContext).pop(true),
                    child: Text(confirmKey.tr()),
                  ),
                ],
              ),
      ),
    );
    return result == true && guard.active;
  } finally {
    unawaited(guard.close());
    revoked.dispose();
  }
}

class MaintenanceDateField extends StatelessWidget {
  const MaintenanceDateField({
    super.key,
    required this.fieldKey,
    required this.labelKey,
    required this.value,
    required this.isActive,
    this.onChanged,
  });
  final String fieldKey;
  final String labelKey;
  final DateTime? value;
  final bool Function() isActive;
  final ValueChanged<DateTime?>? onChanged;

  Future<void> _pick(BuildContext context) async {
    if (!isActive() || onChanged == null) return;
    final session = context.read<SessionBloc>();
    final user = session.state.user;
    if (user == null) return;
    final revoked = ValueNotifier(false);
    final guard = MarketplaceSession(
      session: session,
      userId: user.id,
      role: user.role,
      onRevoked: () => revoked.value = true,
    );
    final now = DateTime.now().toUtc();
    final today = DateTime(now.year, now.month, now.day);
    try {
      final date = await showDatePicker(
        context: context,
        helpText: labelKey.tr(),
        initialDate: value ?? today,
        firstDate: DateTime(1900),
        lastDate: today,
        builder: (context, child) => ValueListenableBuilder<bool>(
          valueListenable: revoked,
          builder: (context, _, _) =>
              guard.active ? child! : const SizedBox.shrink(),
        ),
      );
      if (date != null && guard.active && isActive()) onChanged?.call(date);
    } finally {
      unawaited(guard.close());
      revoked.dispose();
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(labelKey.tr(), style: context.textTheme.titleSmall),
      SizedBox(height: AppSpacing.xs),
      Text(
        maintenanceCalendarDate(context, value),
        key: ValueKey('$fieldKey-value'),
      ),
      SizedBox(height: AppSpacing.sm),
      Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.sm,
        children: [
          AppButton(
            key: ValueKey('$fieldKey-pick'),
            label: 'maintenance.choose_date'.tr(),
            variant: ButtonVariant.outline,
            onPressed: onChanged == null ? null : () => _pick(context),
          ),
          TextButton(
            key: ValueKey('$fieldKey-clear'),
            onPressed: onChanged == null || value == null
                ? null
                : () => onChanged!(null),
            child: Text('maintenance.clear_date'.tr()),
          ),
        ],
      ),
    ],
  );
}

/// An inline editor closes before the page; uncertain writes cannot be discarded.
class MaintenanceExitScope extends StatefulWidget {
  const MaintenanceExitScope({
    super.key,
    required this.isActive,
    required this.busy,
    required this.uncertain,
    required this.editing,
    required this.dirty,
    required this.onDiscard,
    required this.builder,
  });
  final bool Function() isActive;
  final bool busy;
  final bool uncertain;
  final bool editing;
  final bool dirty;
  final VoidCallback onDiscard;
  final Widget Function(VoidCallback back) builder;

  @override
  State<MaintenanceExitScope> createState() => _MaintenanceExitScopeState();
}

class _MaintenanceExitScopeState extends State<MaintenanceExitScope> {
  bool _asking = false;

  Future<void> _leave() async {
    if (!widget.isActive() || _asking) return;
    if (widget.busy || widget.uncertain) {
      context.showSnackBar(
        (widget.uncertain
                ? 'maintenance.resolve_before_leaving'
                : 'maintenance.wait_operation')
            .tr(),
      );
      return;
    }
    if (widget.editing) {
      if (widget.dirty) {
        _asking = true;
        final discard = await maintenanceConfirm(
          context,
          titleKey: 'maintenance.discard_title',
          bodyKey: 'maintenance.discard_body',
          confirmKey: 'maintenance.discard',
          cancelKey: 'maintenance.keep_editing',
        );
        _asking = false;
        if (!mounted ||
            !discard ||
            !widget.isActive() ||
            widget.busy ||
            widget.uncertain) {
          return;
        }
      }
      widget.onDiscard();
      return;
    }
    context.canPop() ? context.pop() : context.goNamed(AppRouteNames.home);
  }

  @override
  Widget build(BuildContext context) => PopScope<void>(
    canPop: !widget.busy && !widget.uncertain && !widget.editing,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _leave();
    },
    child: widget.builder(_leave),
  );
}
