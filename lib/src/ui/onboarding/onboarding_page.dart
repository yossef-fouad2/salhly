import 'package:salahly/src/data/models/user_model.dart';
import 'package:salahly/src/imports/imports.dart';
import 'package:salahly/src/ui/auth/widgets/account_role_card.dart';
import 'package:salahly/src/ui/auth/widgets/auth_controls.dart';
import 'package:salahly/src/ui/auth/widgets/auth_layout.dart';

class OnboardingPage extends StatefulWidget {
  const OnboardingPage({super.key});

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> {
  UserRole _role = UserRole.customer;

  @override
  Widget build(BuildContext context) {
    return AuthLayout(
      title: 'onboarding.title'.tr(),
      subtitle: 'onboarding.subtitle'.tr(),
      backLabel: 'auth.sign_in'.tr(),
      onBack: () => context.goNamed(AppRouteNames.login),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AuthGroup(
            children: [
              for (final role in UserRole.values)
                AccountRoleCard(
                  key: ValueKey('welcome-role-${role.name}'),
                  role: role,
                  selected: role == _role,
                  onTap: () => setState(() => _role = role),
                ),
            ],
          ),
          SizedBox(height: AppSpacing.sm),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: AppSpacing.md),
            child: Text(
              'onboarding.email_note'.tr(),
              style: context.textTheme.bodySmall?.copyWith(
                color: context.colors.onSurfaceVariant,
              ),
            ),
          ),
          SizedBox(height: AppSpacing.lg),
          AuthPrimaryButton(
            label: 'auth.create_account'.tr(),
            onPressed: () => context.goNamed(
              AppRouteNames.signup,
              queryParameters: {'role': _role.name},
            ),
          ),
          SizedBox(height: AppSpacing.md),
          Text(
            'onboarding.availability_note'.tr(),
            textAlign: TextAlign.start,
            style: context.textTheme.bodySmall?.copyWith(
              color: context.colors.onSurfaceVariant,
              letterSpacing: 0,
            ),
          ),
        ],
      ),
    );
  }
}
