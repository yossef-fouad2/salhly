import 'package:salahly/src/imports/imports.dart';

import 'bloc/auth_bloc.dart';
import 'widgets/auth_controls.dart';
import 'widgets/auth_scaffold.dart';

class ForgotPasswordScreen extends StatefulWidget {
  const ForgotPasswordScreen({super.key});

  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    context.read<AuthBloc>().add(ForgotPasswordRequested(email: _email.text));
  }

  @override
  Widget build(BuildContext context) {
    final loading = context.select((AuthBloc bloc) => bloc.state.isLoading);
    return AuthScaffold(
      title: 'auth.forgot_password'.tr(context: context),
      subtitle: 'auth.forgot_password_subtitle'.tr(context: context),
      backLabel: 'auth.back_to_login'.tr(context: context),
      onBack: loading ? null : () => context.goNamed(AppRouteNames.login),
      children: [
        Form(
          key: _formKey,
          child: AuthGroup(
            children: [
              AppTextField(
                controller: _email,
                label: 'auth.email'.tr(context: context),
                enabled: !loading,
                validator: FormValidators.email,
                keyboardType: TextInputType.emailAddress,
                textDirection: TextDirection.ltr,
                textInputAction: TextInputAction.done,
                onFieldSubmitted: (_) => _submit(),
                autofillHints: const [AutofillHints.email],
                autocorrect: false,
              ),
            ],
          ),
        ),
        SizedBox(height: AppSpacing.lg),
        AuthPrimaryButton(
          label: 'auth.send_code'.tr(context: context),
          isLoading: loading,
          onPressed: loading ? null : _submit,
        ),
      ],
    );
  }
}
