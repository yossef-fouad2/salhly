import '../../data/models/offer_provider.dart';
import '../../imports/imports.dart';
import '../../shared/widgets/app_avatar.dart';

class OfferProviderIdentity extends StatelessWidget {
  const OfferProviderIdentity({
    super.key,
    required this.name,
    required this.specialty,
    this.profile,
  });
  final String name;
  final String specialty;
  final OfferProvider? profile;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AppAvatar(
          name: name,
          url: profile?.avatarUrl,
          bytes: profile?.avatarBytes,
        ),
        SizedBox(width: AppSpacing.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, style: context.textTheme.titleLarge),
              Text(specialty, style: context.textTheme.bodyMedium),
              SizedBox(height: AppSpacing.xs),
              Row(
                children: [
                  ExcludeSemantics(
                    child: Icon(
                      profile?.hasRating == true
                          ? Icons.star_rounded
                          : Icons.star_outline_rounded,
                      size: 18,
                      color: profile?.hasRating == true
                          ? context.colors.primary
                          : context.colors.onSurfaceVariant,
                    ),
                  ),
                  SizedBox(width: AppSpacing.xs),
                  Flexible(
                    child: Text(
                      profile?.hasRating == true
                          ? 'offer_profile.rating_value'.tr(
                              namedArgs: {
                                'rating': NumberFormat(
                                  '0.0',
                                  context.locale.languageCode,
                                ).format(profile!.averageRating),
                                'count': NumberFormat.decimalPattern(
                                  context.locale.languageCode,
                                ).format(profile!.reviewCount),
                              },
                            )
                          : (profile?.reviewCount == 0
                                    ? 'offer_profile.no_reviews'
                                    : 'offer_profile.reviews_unavailable')
                                .tr(),
                      style: context.textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
              if (profile?.sample == true)
                Text(
                  'offer_profile.sample'.tr(),
                  style: context.textTheme.labelLarge,
                ),
              if (profile?.verified == true && profile?.sample == false)
                Text(
                  'offer_profile.verified'.tr(),
                  style: context.textTheme.labelLarge,
                ),
            ],
          ),
        ),
      ],
    );
  }
}
