import 'package:flutter/material.dart';

class _StablePageTransitionsBuilder extends PageTransitionsBuilder {
  const _StablePageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => child;
}

@immutable
class AppFontMetricTextScaler extends TextScaler {
  AppFontMetricTextScaler({required this.parent, this.factor = 0.88});

  final TextScaler parent;
  final double factor;

  @override
  double scale(double fontSize) => parent.scale(fontSize) * factor;

  @override
  double get textScaleFactor => scale(1.0);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppFontMetricTextScaler &&
          other.parent == parent &&
          other.factor == factor;

  @override
  int get hashCode => Object.hash(parent, factor);
}

abstract final class AppColors {
  static const navy = Color(0xFF17324D);
  static const green = Color(0xFF2F6654);
  static const canvas = Color(0xFFF4F7F8);
  static const muted = Color(0xFF718394);
  static const border = Color(0xFFE0E8EB);
}

ThemeData appTheme() => ThemeData(
  useMaterial3: true,
  fontFamily: 'NotoSansArabic',
  scaffoldBackgroundColor: AppColors.canvas,
  colorScheme: ColorScheme.fromSeed(
    seedColor: AppColors.navy,
    primary: AppColors.navy,
    secondary: AppColors.green,
  ),
  textTheme: const TextTheme(
    bodyLarge: TextStyle(height: 1.45),
    bodyMedium: TextStyle(height: 1.45),
    bodySmall: TextStyle(height: 1.4),
    titleMedium: TextStyle(height: 1.3, fontWeight: FontWeight.w700),
  ),
  pageTransitionsTheme: const PageTransitionsTheme(
    builders: {
      TargetPlatform.android: _StablePageTransitionsBuilder(),
      TargetPlatform.iOS: _StablePageTransitionsBuilder(),
      TargetPlatform.linux: _StablePageTransitionsBuilder(),
      TargetPlatform.macOS: _StablePageTransitionsBuilder(),
      TargetPlatform.windows: _StablePageTransitionsBuilder(),
      TargetPlatform.fuchsia: _StablePageTransitionsBuilder(),
    },
  ),
  appBarTheme: const AppBarTheme(
    backgroundColor: AppColors.canvas,
    foregroundColor: AppColors.navy,
    centerTitle: false,
  ),
  inputDecorationTheme: InputDecorationTheme(
    filled: true,
    fillColor: Colors.white,
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: AppColors.border),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: AppColors.border),
    ),
  ),
  filledButtonTheme: FilledButtonThemeData(
    style: FilledButton.styleFrom(
      minimumSize: const Size(0, 44),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      textStyle: const TextStyle(fontWeight: FontWeight.w700, height: 1.2),
    ),
  ),
  outlinedButtonTheme: OutlinedButtonThemeData(
    style: OutlinedButton.styleFrom(
      minimumSize: const Size(0, 44),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      side: const BorderSide(color: AppColors.border),
      textStyle: const TextStyle(fontWeight: FontWeight.w700, height: 1.2),
    ),
  ),
  textButtonTheme: TextButtonThemeData(
    style: TextButton.styleFrom(
      minimumSize: const Size(0, 42),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      textStyle: const TextStyle(fontWeight: FontWeight.w700, height: 1.2),
    ),
  ),
  cardTheme: CardThemeData(
    color: Colors.white,
    elevation: 0,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: const BorderSide(color: AppColors.border),
    ),
  ),
  expansionTileTheme: ExpansionTileThemeData(
    tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
    childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    collapsedShape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    iconColor: AppColors.navy,
    collapsedIconColor: AppColors.navy,
    textColor: AppColors.navy,
    collapsedTextColor: AppColors.navy,
  ),
);
