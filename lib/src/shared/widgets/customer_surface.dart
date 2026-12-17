// Customer presentation follows Unslop by Damir Sokolovsky (@heydamir), CC BY 4.0.
import 'package:flutter/material.dart';

class CustomerSurface extends StatelessWidget {
  const CustomerSurface({super.key, required this.child});

  final Widget child;

  static ThemeData themeOf(BuildContext context) {
    final base = Theme.of(context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final colors = base.colorScheme;
    final dark = base.brightness == Brightness.dark;
    final page = Color.alphaBlend(
      colors.onSurface.withValues(alpha: dark ? 0.025 : 0.02),
      colors.surfaceContainerLowest,
    );
    final raised = Color.alphaBlend(
      colors.onSurface.withValues(alpha: dark ? 0.055 : 0.04),
      colors.surfaceContainerLowest,
    );
    final hairline = colors.onSurface.withValues(alpha: 0.09);
    final text = base.textTheme;
    final adjusted = text.copyWith(
      headlineMedium: text.headlineMedium?.copyWith(
        fontWeight: FontWeight.w500,
        letterSpacing: 0,
        height: rtl ? 1.4 : 1.2,
      ),
      headlineSmall: text.headlineSmall?.copyWith(
        fontWeight: FontWeight.w600,
        letterSpacing: 0,
        height: rtl ? 1.4 : 1.3,
      ),
      titleLarge: text.titleLarge?.copyWith(
        fontWeight: FontWeight.w500,
        letterSpacing: 0,
        height: rtl ? 1.5 : 1.3,
      ),
      titleMedium: text.titleMedium?.copyWith(
        fontWeight: FontWeight.w500,
        letterSpacing: 0,
        height: rtl ? 1.6 : 1.4,
      ),
      bodyLarge: text.bodyLarge?.copyWith(
        letterSpacing: 0,
        height: rtl ? 1.7 : 1.5,
      ),
      bodyMedium: text.bodyMedium?.copyWith(
        fontSize: rtl ? 15 : text.bodyMedium?.fontSize,
        letterSpacing: 0,
        height: rtl ? 1.7 : 1.5,
      ),
      bodySmall: text.bodySmall?.copyWith(
        fontSize: 13,
        letterSpacing: 0,
        height: rtl ? 1.65 : 1.5,
      ),
      labelLarge: text.labelLarge?.copyWith(
        fontWeight: FontWeight.w500,
        letterSpacing: 0,
        height: rtl ? 1.6 : 1.4,
      ),
      labelMedium: text.labelMedium?.copyWith(
        fontSize: 13,
        fontWeight: FontWeight.w500,
        letterSpacing: 0,
        height: rtl ? 1.6 : 1.4,
      ),
      labelSmall: text.labelSmall?.copyWith(
        fontSize: 13,
        fontWeight: FontWeight.w500,
        letterSpacing: 0,
        height: rtl ? 1.6 : 1.4,
      ),
    );
    return base.copyWith(
      colorScheme: colors.copyWith(
        surface: page,
        surfaceContainerLow: raised,
        outlineVariant: hairline,
      ),
      scaffoldBackgroundColor: page,
      textTheme: adjusted,
      dividerTheme: base.dividerTheme.copyWith(color: hairline, thickness: 1),
      cardTheme: base.cardTheme.copyWith(
        color: dark ? raised : colors.surfaceContainerLowest,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: hairline),
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        labelStyle: adjusted.labelLarge,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      inputDecorationTheme: base.inputDecorationTheme.copyWith(
        filled: true,
        fillColor: dark ? raised : colors.surfaceContainerLowest,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 16,
        ),
        hintStyle: adjusted.bodyMedium?.copyWith(
          color: colors.onSurfaceVariant,
        ),
        labelStyle: adjusted.bodyMedium?.copyWith(
          color: colors.onSurfaceVariant,
        ),
        floatingLabelStyle: adjusted.labelLarge?.copyWith(
          color: colors.primary,
        ),
        errorStyle: adjusted.bodySmall?.copyWith(color: colors.error),
        helperStyle: adjusted.bodySmall?.copyWith(
          color: colors.onSurfaceVariant,
        ),
        counterStyle: adjusted.bodySmall?.copyWith(
          color: colors.onSurfaceVariant,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: hairline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: hairline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: colors.primary, width: 2),
        ),
        disabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: hairline),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: colors.error),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: colors.error, width: 2),
        ),
      ),
    );
  }

  static TextStyle? actionStyle(BuildContext context) =>
      Theme.of(context).textTheme.labelLarge?.copyWith(
        fontSize: 14,
        fontWeight: FontWeight.w500,
        letterSpacing: 0,
        height: Directionality.of(context) == TextDirection.rtl ? 1.6 : 1.4,
      );

  @override
  Widget build(BuildContext context) {
    final theme = themeOf(context);
    return Theme(
      data: theme,
      child: ColoredBox(color: theme.colorScheme.surface, child: child),
    );
  }
}
