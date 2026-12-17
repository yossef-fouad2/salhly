import '../../imports/imports.dart';

class ListingLocationHeader extends StatelessWidget {
  const ListingLocationHeader({
    super.key,
    required this.category,
    required this.location,
    required this.locationSemanticsLabel,
  });

  final String category;
  final String location;
  final String locationSemanticsLabel;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: AppSpacing.sm,
    children: [
      Flexible(
        child: Text(
          category,
          style: context.textTheme.labelLarge?.copyWith(
            color: context.colors.secondary,
          ),
        ),
      ),
      Flexible(
        child: Text(
          location,
          semanticsLabel: locationSemanticsLabel,
          textAlign: TextAlign.end,
          style: context.textTheme.labelLarge?.copyWith(
            color: context.colors.onSurfaceVariant,
          ),
        ),
      ),
    ],
  );
}
