import 'package:salahly/src/imports/imports.dart';

import 'bloc/session_bloc.dart';
import 'widgets/auth_controls.dart';
import 'widgets/auth_layout.dart';

class SessionGatePage extends StatelessWidget {
  const SessionGatePage({super.key});

  @override
  Widget build(BuildContext context) {
    final session = context.watch<SessionBloc>().state;
    final failed = session.status == SessionStatus.failure;
    return AuthLayout(
      title: 'auth.session_title'.tr(),
      subtitle:
          (failed ? 'auth.session_failed_subtitle' : 'auth.session_subtitle')
              .tr(),
      child: failed
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                AuthGroup(
                  children: [
                    Semantics(
                      liveRegion: true,
                      child: ListTile(
                        leading: Icon(
                          CupertinoIcons.exclamationmark_circle,
                          color: context.colors.error,
                        ),
                        title: Text('common.error'.tr()),
                        subtitle: Text(
                          (session.errorMessage ?? 'errors.unexpected').tr(),
                        ),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: AppSpacing.lg),
                AuthPrimaryButton(
                  label: 'common.retry'.tr(),
                  isLoading: session.isLoading,
                  onPressed: () => context.read<SessionBloc>().add(
                    const SessionCheckRequested(),
                  ),
                ),
                SizedBox(height: AppSpacing.sm),
                TextButton(
                  onPressed: session.isLoading
                      ? null
                      : () => context.read<SessionBloc>().add(
                          const SessionLogoutRequested(),
                        ),
                  child: Text('profile.sign_out'.tr()),
                ),
              ],
            )
          : AuthGroup(
              children: [
                ListTile(
                  leading: CupertinoActivityIndicator(
                    animating: !MediaQuery.disableAnimationsOf(context),
                  ),
                  title: Text('common.loading'.tr()),
                ),
              ],
            ),
    );
  }
}
