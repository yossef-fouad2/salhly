import 'package:salahly/src/imports/imports.dart';

class AuthGroup extends StatelessWidget {
  const AuthGroup({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Material(
    color: context.colors.surfaceContainerLowest,
    borderRadius: AppBorders.md,
    clipBehavior: Clip.antiAlias,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (index, child) in children.indexed) ...[
          if (index != 0) Divider(indent: AppSpacing.md),
          child,
        ],
      ],
    ),
  );
}

class AuthPrimaryButton extends StatelessWidget {
  const AuthPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.isLoading = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool isLoading;

  @override
  Widget build(BuildContext context) => AppButton(
    label: label,
    onPressed: onPressed,
    isLoading: isLoading,
    isFullWidth: true,
    borderRadius: AppBorders.md,
    labelStyle: context.textTheme.bodyLarge?.copyWith(
      fontWeight: FontWeight.w600,
    ),
  );
}
