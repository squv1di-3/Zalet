import 'package:flutter/material.dart';

import 'app_colors.dart';

const kTextFont = 'Inter';
const kHeadingFont = 'Unbounded';

/// Поки шрифтів немає в assets/fonts, Flutter бере Segoe UI.
const kFontFallback = ['Segoe UI'];

const kRadius = 12.0;
const kRadiusLarge = 16.0;

TextStyle headingStyle(double size, {Color color = AppColors.text}) => TextStyle(
      fontFamily: kHeadingFont,
      fontFamilyFallback: kFontFallback,
      fontSize: size,
      fontWeight: FontWeight.w600,
      color: color,
    );

ThemeData buildTheme() {
  const scheme = ColorScheme.dark(
    primary: AppColors.lime,
    onPrimary: AppColors.onLime,
    secondary: AppColors.violet,
    onSecondary: AppColors.text,
    tertiary: AppColors.teal,
    error: AppColors.orange,
    onError: AppColors.onLime,
    surface: AppColors.panel,
    onSurface: AppColors.text,
    surfaceContainerHighest: AppColors.card,
    outline: AppColors.border,
    outlineVariant: AppColors.border,
  );

  final base = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    fontFamily: kTextFont,
    fontFamilyFallback: kFontFallback,
    scaffoldBackgroundColor: AppColors.background,
    canvasColor: AppColors.background,
  );

  final roundedShape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(kRadius));
  OutlineInputBorder inputBorder(Color color) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(kRadius),
        borderSide: BorderSide(color: color),
      );

  return base.copyWith(
    textTheme: base.textTheme
        .copyWith(
          headlineSmall: headingStyle(22),
          titleLarge: headingStyle(18),
          titleMedium: base.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
        )
        .apply(bodyColor: AppColors.text, displayColor: AppColors.text),
    dividerColor: AppColors.border,
    dividerTheme: const DividerThemeData(color: AppColors.border, thickness: 1, space: 1),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.background,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      hintStyle: const TextStyle(color: AppColors.textMuted),
      border: inputBorder(AppColors.border),
      enabledBorder: inputBorder(AppColors.border),
      focusedBorder: inputBorder(AppColors.lime),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.lime,
        foregroundColor: AppColors.onLime,
        shape: roundedShape,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        // Шрифт явно: textStyle кнопки не успадковує шрифт теми.
        textStyle: const TextStyle(
          fontFamily: kTextFont,
          fontFamilyFallback: kFontFallback,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.text,
        side: const BorderSide(color: AppColors.border),
        shape: roundedShape,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: AppColors.lime, shape: roundedShape),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: AppColors.card,
      contentTextStyle: const TextStyle(color: AppColors.text),
      behavior: SnackBarBehavior.floating,
      shape: roundedShape,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      textStyle: const TextStyle(color: AppColors.text),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: AppColors.lime),
  );
}
