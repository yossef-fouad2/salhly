import '../../imports/imports.dart';

class AppAvatar extends StatelessWidget {
  const AppAvatar({super.key, required this.name, this.url, this.bytes});

  final String name;
  final String? url;
  final Uint8List? bytes;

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
    final fallback = CircleAvatar(
      radius: AppSpacing.xl,
      backgroundColor: context.colors.primaryContainer,
      foregroundColor: context.colors.onPrimaryContainer,
      child: Text(
        initials,
        style: context.textTheme.titleLarge?.copyWith(
          color: context.colors.onPrimaryContainer,
        ),
      ),
    );
    return ExcludeSemantics(
      child: ClipOval(
        child: SizedBox.square(
          dimension: AppSpacing.xl * 2,
          child: bytes != null
              ? Image.memory(
                  bytes!,
                  fit: BoxFit.cover,
                  cacheWidth: 128,
                  errorBuilder: (_, _, _) => fallback,
                )
              : url != null
              ? Image.network(
                  url!,
                  fit: BoxFit.cover,
                  cacheWidth: 128,
                  errorBuilder: (_, _, _) => fallback,
                  loadingBuilder: (_, child, progress) =>
                      progress == null ? child : fallback,
                )
              : fallback,
        ),
      ),
    );
  }
}
