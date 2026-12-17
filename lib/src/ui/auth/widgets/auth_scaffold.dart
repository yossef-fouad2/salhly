import 'package:salahly/src/data/repositories/auth_repository.dart';
import 'package:salahly/src/data/repositories/demo_auth_repository.dart';
import 'package:salahly/src/imports/imports.dart';

import '../bloc/auth_bloc.dart';
import '../bloc/session_bloc.dart';
import 'auth_layout.dart';

class AuthScaffold extends StatelessWidget {
  const AuthScaffold({
    super.key,
    required this.title,
    required this.subtitle,
    required this.children,
    this.showDemoCode = false,
    this.backLabel,
    this.onBack,
  });

  final String title;
  final String subtitle;
  final List<Widget> children;
  final bool showDemoCode;
  final String? backLabel;
  final VoidCallback? onBack;

  void _onAuthState(BuildContext context, AuthState state) {
    if (state.status == AuthStatus.confirmationRequired) {
      context.goNamed(
        AppRouteNames.verifyEmail,
        queryParameters: {'email': state.email ?? ''},
      );
    } else if (state.status == AuthStatus.recoveryCodeSent) {
      context.goNamed(
        AppRouteNames.resetPassword,
        queryParameters: {'email': state.email ?? ''},
      );
    } else if (state.status == AuthStatus.authenticated ||
        state.status == AuthStatus.passwordUpdated) {
      TextInput.finishAutofillContext();
      context.read<SessionBloc>().add(const SessionCheckRequested());
    }
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<AuthBloc, AuthState>(
      listener: _onAuthState,
      child: AuthLayout(
        title: title,
        subtitle: subtitle,
        backLabel: backLabel,
        onBack: onBack,
        child: AutofillGroup(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (context.read<AuthRepository>().isDemo) ...[
                _DemoNotice(showCode: showDemoCode),
                SizedBox(height: AppSpacing.ml),
              ],
              BlocBuilder<AuthBloc, AuthState>(
                builder: (context, state) {
                  final message = state.errorMessage;
                  if (message != null) {
                    return Padding(
                      padding: EdgeInsets.only(bottom: AppSpacing.md),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          message.tr(),
                          style: context.textTheme.bodyMedium?.copyWith(
                            color: context.colors.error,
                          ),
                        ),
                      ),
                    );
                  }
                  if (state.status == AuthStatus.confirmationSent) {
                    return Padding(
                      padding: EdgeInsets.only(bottom: AppSpacing.md),
                      child: Semantics(
                        liveRegion: true,
                        child: Text('auth.code_sent'.tr()),
                      ),
                    );
                  }
                  return const SizedBox.shrink();
                },
              ),
              ...children,
            ],
          ),
        ),
      ),
    );
  }
}

class _DemoNotice extends StatelessWidget {
  const _DemoNotice({required this.showCode});

  final bool showCode;

  @override
  Widget build(BuildContext context) {
    const code = DemoAuthRepository.demoCode;
    final message = showCode
        ? 'auth.demo_notice_with_code'.tr(
            context: context,
            namedArgs: {
              // Keep the LTR digits separate from surrounding RTL punctuation.
              'code': Directionality.of(context) == TextDirection.rtl
                  ? '\u2066$code\u2069'
                  : code,
            },
          )
        : 'auth.demo_notice'.tr(context: context);

    final footnote = context.textTheme.bodySmall?.copyWith(
      color: context.colors.onSurfaceVariant,
    );
    return MergeSemantics(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: Icon(
              CupertinoIcons.info_circle,
              size: 18,
              color: context.colors.onSurfaceVariant,
            ),
          ),
          SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'common.demo_title'.tr(context: context),
                  style: footnote?.copyWith(fontWeight: FontWeight.w600),
                ),
                Text(message, style: footnote),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
