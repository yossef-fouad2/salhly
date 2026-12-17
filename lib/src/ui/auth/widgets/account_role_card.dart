import 'package:salahly/src/data/models/user_model.dart';
import 'package:salahly/src/imports/imports.dart';

class AccountRoleCard extends StatelessWidget {
  const AccountRoleCard({
    super.key,
    required this.role,
    required this.selected,
    required this.onTap,
  });

  final UserRole role;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      checked: selected,
      enabled: onTap != null,
      inMutuallyExclusiveGroup: true,
      child: InkWell(
        onTap: onTap,
        canRequestFocus: onTap != null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.ms,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'onboarding.${role.name}_title'.tr(context: context),
                        style: context.textTheme.bodyLarge?.copyWith(
                          color: onTap == null
                              ? colors.onSurfaceVariant
                              : colors.onSurface,
                        ),
                      ),
                      SizedBox(height: AppSpacing.xs),
                      Text(
                        'onboarding.${role.name}_benefit'.tr(context: context),
                        style: context.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(width: AppSpacing.ms),
                SizedBox(
                  width: 24,
                  child: selected
                      ? ExcludeSemantics(
                          child: Icon(
                            CupertinoIcons.check_mark,
                            color: colors.primary,
                            size: 22,
                          ),
                        )
                      : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
