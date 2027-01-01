import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

const appFontFamilyPreferenceKey = 'dounhi_app_font_family';
const appDefaultFontFamily = 'Cairo';
const appFontFamilyOptions = <String, String>{
  'NotoSansArabic': 'Noto Sans Arabic — الخط السابق',
  'Cairo': 'Cairo',
  'Amiri': 'Amiri',
};
final ValueNotifier<String> appFontFamily = ValueNotifier(
  appDefaultFontFamily,
);

Future<void> loadAppFontFamilyPreference() async {
  final preferences = await SharedPreferences.getInstance();
  final savedFamily = preferences.getString(appFontFamilyPreferenceKey);
  if (appFontFamilyOptions.containsKey(savedFamily)) {
    appFontFamily.value = savedFamily!;
  }
}

Future<void> saveAppFontFamilyPreference(String family) async {
  if (!appFontFamilyOptions.containsKey(family)) {
    throw ArgumentError.value(family, 'family', 'Unsupported font family');
  }
  final preferences = await SharedPreferences.getInstance();
  await preferences.setString(appFontFamilyPreferenceKey, family);
  appFontFamily.value = family;
}

ThemeData appTheme({String? fontFamily}) {
  final selectedFontFamily = fontFamily ?? appFontFamily.value;
  return ThemeData(
    useMaterial3: true,
    fontFamily: selectedFontFamily,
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
    ).apply(fontFamily: selectedFontFamily),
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
    appBarTheme: AppBarTheme(
      backgroundColor: AppColors.canvas,
      foregroundColor: AppColors.navy,
      centerTitle: false,
      titleTextStyle: TextStyle(
        color: AppColors.navy,
        fontFamily: selectedFontFamily,
        fontSize: 20,
        fontWeight: FontWeight.w700,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      labelStyle: TextStyle(fontFamily: selectedFontFamily),
      hintStyle: TextStyle(fontFamily: selectedFontFamily),
      helperStyle: TextStyle(fontFamily: selectedFontFamily),
      errorStyle: TextStyle(fontFamily: selectedFontFamily),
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
        textStyle: TextStyle(
          fontFamily: selectedFontFamily,
          fontWeight: FontWeight.w700,
          height: 1.2,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        side: const BorderSide(color: AppColors.border),
        textStyle: TextStyle(
          fontFamily: selectedFontFamily,
          fontWeight: FontWeight.w700,
          height: 1.2,
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(0, 42),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        textStyle: TextStyle(
          fontFamily: selectedFontFamily,
          fontWeight: FontWeight.w700,
          height: 1.2,
        ),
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
      collapsedShape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
      ),
      iconColor: AppColors.navy,
      collapsedIconColor: AppColors.navy,
      textColor: AppColors.navy,
      collapsedTextColor: AppColors.navy,
    ),
  );
}
