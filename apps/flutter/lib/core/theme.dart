import 'package:flutter/material.dart';

abstract final class AppColors {
  static const navy = Color(0xFF17324D);
  static const green = Color(0xFF2F6654);
  static const canvas = Color(0xFFF4F7F8);
  static const muted = Color(0xFF718394);
  static const border = Color(0xFFE0E8EB);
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

ThemeData appTheme() => ThemeData(
  useMaterial3: true,
  fontFamily: 'NotoSansArabic',
  scaffoldBackgroundColor: AppColors.canvas,
  colorScheme: ColorScheme.fromSeed(
    seedColor: AppColors.navy,
    primary: AppColors.navy,
    secondary: AppColors.green,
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
  cardTheme: CardThemeData(
    color: Colors.white,
    elevation: 0,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: const BorderSide(color: AppColors.border),
    ),
  ),
);
