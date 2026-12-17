import 'package:salahly/src/data/models/user_model.dart';
import 'package:salahly/src/imports/imports.dart';

import 'bloc/auth_bloc.dart';
import 'widgets/account_role_card.dart';
import 'widgets/auth_controls.dart';
import 'widgets/auth_scaffold.dart';
import 'widgets/password_field.dart';

class SignupScreen extends StatefulWidget {
  const SignupScreen({super.key, this.initialRole = UserRole.customer});

  final UserRole initialRole;

  @override
  State<SignupScreen> createState() => _SignupScreenState();
}

class _SignupScreenState extends State<SignupScreen> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirmation = TextEditingController();
  late UserRole _role = widget.initialRole;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    _confirmation.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    context.read<AuthBloc>().add(
      SignUpRequested(
        name: _name.text,
        email: _email.text,
        password: _password.text,
        role: _role,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final loading = context.select((AuthBloc bloc) => bloc.state.isLoading);
    return AuthScaffold(
      title: 'auth.create_account'.tr(context: context),
      subtitle: 'auth.sign_up_subtitle'.tr(context: context),
      backLabel: 'auth.back_to_login'.tr(context: context),
      onBack: loading ? null : () => context.goNamed(AppRouteNames.login),
      children: [
        Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AuthGroup(
                children: [
                  AppTextField(
                    controller: _name,
                    label: 'auth.name'.tr(context: context),
                    enabled: !loading,
                    validator: FormValidators.name,
                    textInputAction: TextInputAction.next,
                    autofillHints: const [AutofillHints.name],
                  ),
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
                ],
              ),
              SizedBox(height: AppSpacing.lg),
              Builder(
                builder: (context) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: AppSpacing.md),
                      child: Semantics(
                        header: true,
                        child: Text(
                          'auth.account_type'.tr(context: context),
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
                        for (final role in UserRole.values)
                          AccountRoleCard(
                            key: ValueKey('signup-role-${role.name}'),
                            role: role,
                            selected: role == _role,
                            onTap: loading
                                ? null
                                : () => setState(() => _role = role),
                          ),
                      ],
                    ),
                    if (_role == UserRole.provider)
                      Padding(
                        padding: EdgeInsetsDirectional.fromSTEB(
                          AppSpacing.md,
                          AppSpacing.sm,
                          AppSpacing.md,
                          0,
                        ),
                        child: Text(
                          'auth.provider_hint'.tr(context: context),
                          style: context.textTheme.bodySmall?.copyWith(
                            color: context.colors.onSurfaceVariant,
                            letterSpacing: 0,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              SizedBox(height: AppSpacing.lg),
              AuthGroup(
                children: [
                  PasswordField(
                    controller: _password,
                    label: 'auth.password'.tr(context: context),
                    enabled: !loading,
                    isNewPassword: true,
                    validator: FormValidators.password,
                  ),
                  PasswordField(
                    controller: _confirmation,
                    label: 'auth.confirm_password'.tr(context: context),
                    enabled: !loading,
                    isNewPassword: true,
                    validator: (value) =>
                        FormValidators.confirmPassword(value, _password.text),
                    onSubmitted: (_) => _submit(),
                  ),
                ],
              ),
              SizedBox(height: AppSpacing.lg),
              AuthPrimaryButton(
                label: 'auth.create_account'.tr(context: context),
                isLoading: loading,
                onPressed: loading ? null : _submit,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
