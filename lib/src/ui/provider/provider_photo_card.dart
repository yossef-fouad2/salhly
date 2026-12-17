import '../../imports/imports.dart';
import '../../shared/widgets/app_avatar.dart';
import '../auth/bloc/session_bloc.dart';
import 'provider_onboarding_cubit.dart';

class ProviderPhotoCard extends StatelessWidget {
  const ProviderPhotoCard({super.key});

  @override
  Widget build(BuildContext context) {
    final name = context.select(
      (SessionBloc bloc) => bloc.state.user?.name ?? '',
    );
    return BlocBuilder<ProviderOnboardingCubit, ProviderOnboardingState>(
      buildWhen: (previous, current) =>
          previous.avatar != current.avatar ||
          previous.avatarDraft != current.avatarDraft ||
          previous.avatarConsent != current.avatarConsent ||
          previous.avatarLoaded != current.avatarLoaded ||
          previous.avatarError != current.avatarError ||
          previous.avatarUncertain != current.avatarUncertain ||
          previous.isBusy != current.isBusy,
      builder: (context, state) {
        final cubit = context.read<ProviderOnboardingCubit>();
        return AppCard(
          title: 'provider.photo_title'.tr(),
          subtitle: 'provider.photo_hint'.tr(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(height: AppSpacing.md),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: AppAvatar(
                  name: name,
                  url: state.avatarDraft == null ? state.avatar?.url : null,
                  bytes: state.avatarDraft ?? state.avatar?.bytes,
                ),
              ),
              SizedBox(height: AppSpacing.md),
              if (state.avatarError != null) ...[
                Text(
                  state.avatarError!.tr(),
                  style: context.textTheme.bodySmall,
                ),
                SizedBox(height: AppSpacing.sm),
              ],
              if (state.avatarUncertain)
                AppButton(
                  key: const ValueKey('provider-photo-retry'),
                  label: 'common.retry'.tr(),
                  isLoading: state.operation == ProviderOperation.savingAvatar,
                  onPressed: state.operation == ProviderOperation.idle
                      ? () => cubit.saveAvatar(retry: true)
                      : null,
                )
              else ...[
                AppButton(
                  key: const ValueKey('provider-photo-pick'),
                  label: 'provider.choose_photo'.tr(),
                  variant: ButtonVariant.outline,
                  isLoading: state.operation == ProviderOperation.pickingAvatar,
                  onPressed: state.isBusy ? null : cubit.pickAvatar,
                ),
                if (state.avatarDraft != null) ...[
                  CheckboxListTile(
                    key: const ValueKey('provider-photo-consent'),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text('provider.photo_consent'.tr()),
                    value: state.avatarConsent,
                    onChanged: state.isBusy
                        ? null
                        : (value) => cubit.setAvatarConsent(value ?? false),
                  ),
                  AppButton(
                    key: const ValueKey('provider-photo-save'),
                    label: 'provider.save_photo'.tr(),
                    isLoading:
                        state.operation == ProviderOperation.savingAvatar,
                    onPressed: state.isBusy ? null : () => cubit.saveAvatar(),
                  ),
                  TextButton(
                    onPressed: state.isBusy ? null : cubit.discardAvatar,
                    child: Text('provider.discard_photo'.tr()),
                  ),
                ] else if (state.avatar != null)
                  TextButton(
                    key: const ValueKey('provider-photo-remove'),
                    onPressed: state.isBusy
                        ? null
                        : () => cubit.saveAvatar(remove: true),
                    child: Text('provider.remove_photo'.tr()),
                  )
                else if (!state.avatarLoaded)
                  TextButton(
                    onPressed: state.isBusy ? null : cubit.load,
                    child: Text('common.retry'.tr()),
                  ),
              ],
            ],
          ),
        );
      },
    );
  }
}
