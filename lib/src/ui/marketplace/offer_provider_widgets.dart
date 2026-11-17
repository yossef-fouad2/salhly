import '../../data/models/offer_provider.dart';
import '../../imports/imports.dart';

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
    final initials = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .take(2)
        .map((part) => part.characters.first)
        .join()
        .toUpperCase();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ExcludeSemantics(child: CircleAvatar(child: Text(initials))),
        SizedBox(width: AppSpacing.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, style: context.textTheme.titleLarge),
              Text(specialty, style: context.textTheme.bodyMedium),
              Text(
                'offer_profile.reviews_unavailable'.tr(),
                style: context.textTheme.bodySmall,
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
