import 'package:salahly/src/imports/imports.dart';
import 'package:salahly/src/shared/motion/staggered_entrance.dart';

class AuthLayout extends StatelessWidget {
  const AuthLayout({
    super.key,
    required this.title,
    required this.subtitle,
    required this.child,
    this.backLabel,
    this.onBack,
  });

  final String title;
  final String subtitle;
  final Widget child;
  final String? backLabel;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final text = context.textTheme;
    final arabic = context.locale.languageCode == 'ar';
    final nextLocale = Locale(arabic ? 'en' : 'ar');
    final wide = MediaQuery.sizeOf(context).width >= 600;
    final navStyle = TextButton.styleFrom(
      padding: EdgeInsets.symmetric(horizontal: AppSpacing.xs),
    );

    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsetsDirectional.fromSTEB(
            AppSpacing.ml,
            AppSpacing.sm,
            AppSpacing.ml,
            AppSpacing.xl,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: AppSpacing.ms,
                    children: [
                      if (backLabel case final label?)
                        TextButton.icon(
                          style: navStyle,
                          onPressed: onBack,
                          icon: const Icon(CupertinoIcons.back, size: 20),
                          label: Text(label),
                        )
                      else
                        AppBrand(textStyle: text.titleMedium),
                      TextButton.icon(
                        style: navStyle,
                        onPressed: () => context.setLocale(nextLocale),
                        icon: const Icon(CupertinoIcons.globe, size: 18),
                        label: Text(
                          'auth.switch_language'.tr(context: context),
                          locale: nextLocale,
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: wide ? AppSpacing.xl : AppSpacing.ml),
                  StaggeredEntrance(
                    itemCount: 2,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        EntranceItem(
                          index: 0,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Semantics(
                                header: true,
                                child: Text(
                                  title,
                                  style: text.headlineLarge?.copyWith(
                                    letterSpacing: arabic ? 0 : -0.7,
                                    height: arabic ? 1.35 : 1.15,
                                  ),
                                ),
                              ),
                              SizedBox(height: AppSpacing.sm),
                              Text(
                                subtitle,
                                style: text.bodyLarge?.copyWith(
                                  color: context.colors.onSurfaceVariant,
                                  height: arabic ? 1.55 : 1.4,
                                ),
                              ),
                            ],
                          ),
                        ),
                        SizedBox(height: AppSpacing.lg),
                        EntranceItem(index: 1, child: child),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
