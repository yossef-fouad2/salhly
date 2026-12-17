import 'package:salahly/src/imports/imports.dart';

/// Shared password visibility, keyboard, autofill, and accessibility behavior.
class PasswordField extends StatefulWidget {
  const PasswordField({
    super.key,
    required this.controller,
    required this.label,
    required this.validator,
    this.enabled = true,
    this.isNewPassword = false,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String label;
  final FormFieldValidator<String> validator;
  final bool enabled;
  final bool isNewPassword;
  final ValueChanged<String>? onSubmitted;

  @override
  State<PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<PasswordField> {
  bool _obscure = true;

  @override
  Widget build(BuildContext context) {
    return AppTextField(
      controller: widget.controller,
      label: widget.label,
      validator: widget.validator,
      enabled: widget.enabled,
      obscureText: _obscure,
      autocorrect: false,
      enableSuggestions: false,
      textInputAction: widget.onSubmitted == null
          ? TextInputAction.next
          : TextInputAction.done,
      onFieldSubmitted: widget.onSubmitted,
      autofillHints: [
        if (widget.isNewPassword)
          AutofillHints.newPassword
        else
          AutofillHints.password,
      ],
      suffixIcon: IconButton(
        tooltip: (_obscure ? 'auth.show_password' : 'auth.hide_password').tr(
          context: context,
        ),
        onPressed: widget.enabled
            ? () => setState(() => _obscure = !_obscure)
            : null,
        iconSize: 20,
        icon: Icon(_obscure ? CupertinoIcons.eye : CupertinoIcons.eye_slash),
      ),
    );
  }
}
