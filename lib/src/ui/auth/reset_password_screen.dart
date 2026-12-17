import 'package:salahly/src/imports/imports.dart';

import 'bloc/auth_bloc.dart';
import 'bloc/session_bloc.dart';
import 'widgets/auth_controls.dart';
import 'widgets/auth_scaffold.dart';
import 'widgets/password_field.dart';

class ResetPasswordScreen extends StatefulWidget {
  const ResetPasswordScreen({super.key, this.email = ''});
  final String email;

  @override
  State<ResetPasswordScreen> createState() => _ResetPasswordScreenState();
}

class _ResetPasswordScreenState extends State<ResetPasswordScreen> {
  final _formKey = GlobalKey<FormState>();
  late final _email = TextEditingController(text: widget.email);
  final _code = TextEditingController();
  final _password = TextEditingController();
  final _confirmation = TextEditingController();

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    _password.dispose();
    _confirmation.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final session = context.read<SessionBloc>().state;
    context.read<AuthBloc>().add(
      PasswordResetRequested(
        email: session.status == SessionStatus.passwordRecovery
            ? session.user!.email
            : _email.text,
        code: _code.text,
        password: _password.text,
      ),
    );
  }

  void _cancel() {
    final session = context.read<SessionBloc>();
    if (session.state.status == SessionStatus.passwordRecovery) {
      session.add(const SessionLogoutRequested());
    } else {
      context.goNamed(AppRouteNames.login);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = context.watch<SessionBloc>().state;
    final loading =
        context.select((AuthBloc bloc) => bloc.state.isLoading) ||
        session.isLoading;
    final recovering = session.status == SessionStatus.passwordRecovery;
    return AuthScaffold(
      title: 'auth.reset_password'.tr(context: context),
      subtitle:
          (recovering ? 'auth.choose_password' : 'auth.reset_password_subtitle')
              .tr(context: context),
      showDemoCode: !recovering,
      backLabel: 'auth.back_to_login'.tr(context: context),
      onBack: loading ? null : _cancel,
      children: [
        if (session.errorMessage != null) ...[
          Semantics(
            liveRegion: true,
            child: Builder(
              builder: (context) => Text(
                session.errorMessage!.tr(context: context),
                style: context.textTheme.bodyMedium?.copyWith(
                  color: context.colors.error,
                ),
              ),
            ),
          ),
          SizedBox(height: AppSpacing.md),
        ],
        Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!recovering)
                Padding(
                  padding: EdgeInsets.only(bottom: AppSpacing.lg),
                  child: AuthGroup(
                    children: [
                      AppTextField(
                        controller: _email,
                        label: 'auth.email'.tr(context: context),
                        enabled: !loading,
                        validator: FormValidators.email,
                        keyboardType: TextInputType.emailAddress,
                        textDirection: TextDirection.ltr,
                        textInputAction: TextInputAction.next,
                        autocorrect: false,
                      ),
                      AppTextField(
                        controller: _code,
                        label: 'auth.code'.tr(context: context),
                        enabled: !loading,
                        validator: FormValidators.code,
                        keyboardType: TextInputType.number,
                        textDirection: TextDirection.ltr,
                        textInputAction: TextInputAction.next,
                        autofillHints: const [AutofillHints.oneTimeCode],
                        autocorrect: false,
                        enableSuggestions: false,
                      ),
                    ],
                  ),
                ),
              AuthGroup(
                children: [
                  PasswordField(
                    controller: _password,
                    label: 'auth.new_password'.tr(context: context),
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
            ],
          ),
        ),
        SizedBox(height: AppSpacing.lg),
        AuthPrimaryButton(
          label: 'auth.update_password'.tr(context: context),
          isLoading: loading,
          onPressed: loading ? null : _submit,
        ),
        if (!recovering) ...[
          SizedBox(height: AppSpacing.sm),
          TextButton(
            onPressed: loading
                ? null
                : () => context.goNamed(AppRouteNames.forgotPassword),
            child: Text('auth.resend_code'.tr(context: context)),
          ),
        ],
      ],
    );
  }
}
