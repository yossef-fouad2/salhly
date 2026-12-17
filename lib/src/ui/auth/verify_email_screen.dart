import 'package:salahly/src/imports/imports.dart';

import 'bloc/auth_bloc.dart';
import 'widgets/auth_controls.dart';
import 'widgets/auth_scaffold.dart';

class VerifyEmailScreen extends StatefulWidget {
  const VerifyEmailScreen({super.key, this.email = ''});
  final String email;

  @override
  State<VerifyEmailScreen> createState() => _VerifyEmailScreenState();
}

class _VerifyEmailScreenState extends State<VerifyEmailScreen> {
  final _formKey = GlobalKey<FormState>();
  late final _email = TextEditingController(text: widget.email);
  final _code = TextEditingController();

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    context.read<AuthBloc>().add(
      EmailConfirmationRequested(email: _email.text, code: _code.text),
    );
  }

  void _resend() {
    if (FormValidators.email(_email.text) != null) {
      _formKey.currentState?.validate();
      return;
    }
    context.read<AuthBloc>().add(
      ConfirmationResendRequested(email: _email.text),
    );
  }

  @override
  Widget build(BuildContext context) {
    final loading = context.select((AuthBloc bloc) => bloc.state.isLoading);
    return AuthScaffold(
      title: 'auth.verify_email'.tr(context: context),
      subtitle: 'auth.verify_email_subtitle'.tr(context: context),
      showDemoCode: true,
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
                textInputAction: TextInputAction.done,
                onFieldSubmitted: (_) => _submit(),
                autofillHints: const [AutofillHints.oneTimeCode],
                autocorrect: false,
                enableSuggestions: false,
              ),
            ],
          ),
        ),
        SizedBox(height: AppSpacing.lg),
        AuthPrimaryButton(
          label: 'auth.verify_email'.tr(context: context),
          isLoading: loading,
          onPressed: loading ? null : _submit,
        ),
        SizedBox(height: AppSpacing.sm),
        TextButton(
          onPressed: loading ? null : _resend,
          child: Text('auth.resend_code'.tr(context: context)),
        ),
      ],
    );
  }
}
