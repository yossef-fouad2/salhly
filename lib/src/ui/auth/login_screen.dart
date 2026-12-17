import 'package:salahly/src/data/repositories/auth_repository.dart';
import 'package:salahly/src/data/repositories/demo_auth_repository.dart';
import 'package:salahly/src/data/repositories/demo_marketplace_store.dart';
import 'package:salahly/src/imports/imports.dart';
import 'package:salahly/src/shared/motion/app_motion.dart';

import 'bloc/auth_bloc.dart';
import 'widgets/auth_controls.dart';
import 'widgets/auth_scaffold.dart';
import 'widgets/password_field.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    context.read<AuthBloc>().add(
      LoginRequested(email: _email.text, password: _password.text),
    );
  }

  void _fillDemo(String email) {
    _email.text = email;
    _password.text = DemoAuthRepository.demoPassword;
    _submit();
  }

  @override
  Widget build(BuildContext context) {
    final loading = context.select((AuthBloc bloc) => bloc.state.isLoading);
    final isDemo = context.read<AuthRepository>().isDemo;
    return AuthScaffold(
      title: 'auth.log_in'.tr(context: context),
      subtitle: 'auth.log_in_subtitle'.tr(context: context),
      children: [
        Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AuthGroup(
                children: [
                  AppTextField(
                    controller: _email,
                    label: 'auth.email'.tr(context: context),
                    enabled: !loading,
                    validator: FormValidators.email,
                    keyboardType: TextInputType.emailAddress,
                    textDirection: TextDirection.ltr,
                    textInputAction: TextInputAction.next,
                    autofillHints: const [AutofillHints.email],
                    autocorrect: false,
                  ),
                  PasswordField(
                    controller: _password,
                    label: 'auth.password'.tr(context: context),
                    enabled: !loading,
                    validator: FormValidators.requiredPassword,
                    onSubmitted: (_) => _submit(),
                  ),
                ],
              ),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton(
                  onPressed: loading
                      ? null
                      : () => context.goNamed(AppRouteNames.forgotPassword),
                  child: Text('auth.forgot_password'.tr(context: context)),
                ),
              ),
              AuthPrimaryButton(
                label: 'auth.sign_in'.tr(context: context),
                isLoading: loading,
                onPressed: loading ? null : _submit,
              ),
            ],
          ),
        ),
        SizedBox(height: AppSpacing.sm),
        TextButton(
          onPressed: loading
              ? null
              : () => context.goNamed(AppRouteNames.signup),
          child: Text('auth.create_account'.tr(context: context)),
        ),
        if (isDemo) ...[
          SizedBox(height: AppSpacing.lg),
          _DemoAccounts(onSignIn: loading ? null : _fillDemo),
        ],
        SizedBox(height: AppSpacing.sm),
        TextButton(
          onPressed: loading
              ? null
              : () => context.goNamed(AppRouteNames.onboarding),
          child: Text('auth.explore_account_types'.tr(context: context)),
        ),
      ],
    );
  }
}

class _DemoAccounts extends StatelessWidget {
  const _DemoAccounts({required this.onSignIn});

  final ValueChanged<String>? onSignIn;

  @override
  Widget build(BuildContext context) {
    final signIn = onSignIn;
    final inset = EdgeInsets.symmetric(horizontal: AppSpacing.md);
    ListTile accountRow(String label, String email, {Key? key}) => ListTile(
      key: key,
      title: Text(label),
      textColor: context.colors.primary,
      enabled: signIn != null,
      onTap: signIn == null ? null : () => signIn(email),
    );

    return ListTileTheme.merge(
      shape: const Border(),
      contentPadding: inset,
      minTileHeight: kMinInteractiveDimension,
      titleTextStyle: context.textTheme.bodyLarge,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: inset,
            child: Semantics(
              header: true,
              child: Text(
                'auth.demo_accounts'.tr(context: context),
                style: context.textTheme.titleSmall?.copyWith(
                  color: context.colors.onSurfaceVariant,
                  letterSpacing: 0,
                ),
              ),
            ),
          ),
          SizedBox(height: AppSpacing.sm),
          AuthGroup(
            children: [
              accountRow(
                'auth.demo_customer'.tr(context: context),
                DemoAuthRepository.customerEmail,
              ),
              accountRow(
                'auth.demo_provider'.tr(context: context),
                DemoAuthRepository.providerEmail,
              ),
              accountRow(
                'auth.demo_security_admin'.tr(context: context),
                DemoAuthRepository.securityAdminEmail,
              ),
            ],
          ),
          SizedBox(height: AppSpacing.sm),
          ExpansionTile(
            enabled: signIn != null,
            shape: const Border(),
            collapsedShape: const Border(),
            tilePadding: inset,
            expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
            expansionAnimationStyle: AnimationStyle(
              duration: AppMotion.durationOf(context, AppDurations.quick),
            ),
            title: Text('maintenance.sample_accounts'.tr(context: context)),
            children: [
              AuthGroup(
                children: [
                  for (final (index, provider)
                      in DemoMarketplaceStore.maintenanceProviders.indexed)
                    accountRow(
                      'maintenance.sample_account'.tr(
                        context: context,
                        namedArgs: {
                          'type': provider.type.labelKey.tr(context: context),
                          'number': '${index % 2 + 1}',
                        },
                      ),
                      provider.email,
                      key: ValueKey('maintenance-demo-${provider.id}'),
                    ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}
