import 'package:flutter/cupertino.dart' show CupertinoColors;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;

import 'app_borders.dart';
import 'app_spacing.dart';

/// The account flow uses inset grouped surfaces without retheming the marketplace.
class AuthTheme extends StatelessWidget {
  const AuthTheme({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context);
    final canvas = CupertinoColors.systemGroupedBackground.resolveFrom(context);
    final cell = CupertinoColors.secondarySystemGroupedBackground.resolveFrom(
      context,
    );
    final ink = CupertinoColors.label.resolveFrom(context);
    final separator = CupertinoColors.separator.resolveFrom(context);
    final secondaryInk = Color.alphaBlend(ink.withValues(alpha: 0.66), cell);
    // System blue needs a small contrast adjustment for normal-sized button text.
    final tint = Color.alphaBlend(
      ink.withValues(alpha: 0.14),
      CupertinoColors.systemBlue.resolveFrom(context),
    );
    final colors = base.colorScheme.copyWith(
      primary: tint,
      onPrimary: CupertinoColors.systemBackground.resolveFrom(context),
      surface: canvas,
      surfaceContainerLowest: cell,
      onSurface: ink,
      onSurfaceVariant: secondaryInk,
      outlineVariant: separator,
    );
    final text = base.textTheme.apply(bodyColor: ink, displayColor: ink);
    final body = text.bodyLarge?.copyWith(
      fontSize: 17,
      height: 1.35,
      letterSpacing: 0,
    );
    final footnote = text.bodySmall?.copyWith(
      fontSize: 13,
      height: 1.45,
      letterSpacing: 0,
    );
    final label = body?.copyWith(color: secondaryInk);
    final focus = UnderlineInputBorder(
      borderRadius: BorderRadius.zero,
      borderSide: BorderSide(color: tint, width: 2),
    );
    final invalid = focus.copyWith(
      borderSide: BorderSide(color: colors.error, width: 2),
    );

    return Theme(
      data: base.copyWith(
        colorScheme: colors,
        scaffoldBackgroundColor: canvas,
        iconTheme: base.iconTheme.copyWith(color: secondaryInk),
        textTheme: text.copyWith(
          headlineLarge: text.headlineLarge?.copyWith(
            fontSize: 34,
            fontWeight: FontWeight.w700,
          ),
          titleMedium: body?.copyWith(fontWeight: FontWeight.w600),
          titleSmall: text.titleSmall?.copyWith(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            letterSpacing: 0,
          ),
          bodyLarge: body,
          bodyMedium: text.bodyMedium?.copyWith(
            fontSize: 15,
            height: 1.4,
            letterSpacing: 0,
          ),
          bodySmall: footnote,
        ),
        dividerTheme: DividerThemeData(
          color: separator,
          thickness: 0,
          space: 1,
        ),
        listTileTheme: base.listTileTheme.copyWith(
          contentPadding: EdgeInsets.symmetric(horizontal: AppSpacing.md),
          minTileHeight: 52,
          titleTextStyle: body,
          subtitleTextStyle: footnote?.copyWith(color: secondaryInk),
          iconColor: secondaryInk,
        ),
        iconButtonTheme: IconButtonThemeData(
          style: IconButton.styleFrom(
            minimumSize: const Size.square(48),
            foregroundColor: secondaryInk,
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
            foregroundColor: tint,
            minimumSize: const Size(48, 48),
            textStyle: body?.copyWith(fontWeight: FontWeight.w500),
            shape: AppBorders.shapeSm,
          ),
        ),
        textSelectionTheme: TextSelectionThemeData(
          cursorColor: tint,
          selectionColor: tint.withValues(alpha: 0.22),
          selectionHandleColor: tint,
        ),
        inputDecorationTheme: InputDecorationThemeData(
          constraints: const BoxConstraints(minHeight: 52),
          contentPadding: EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.ms,
          ),
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          disabledBorder: InputBorder.none,
          focusedBorder: focus,
          errorBorder: invalid,
          focusedErrorBorder: invalid,
          errorMaxLines: 4,
          errorStyle: footnote?.copyWith(color: colors.error),
          labelStyle: label,
          hintStyle: label,
          suffixIconColor: secondaryInk,
        ),
      ),
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value:
            (base.brightness == Brightness.dark
                    ? SystemUiOverlayStyle.light
                    : SystemUiOverlayStyle.dark)
                .copyWith(
                  statusBarColor: Colors.transparent,
                  systemNavigationBarColor: canvas,
                  systemNavigationBarIconBrightness:
                      base.brightness == Brightness.dark
                      ? Brightness.light
                      : Brightness.dark,
                ),
        child: child,
      ),
    );
  }
}
