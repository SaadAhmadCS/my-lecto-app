import 'package:flutter/material.dart';

/// Typography — Plus Jakarta Sans.
///
/// Rounded and slightly geometric, which suits the soft cards and warm
/// background better than a neutral grotesque.
class AppTypography {
  AppTypography._();

  /// Shipped inside the app, one variable font for every weight.
  ///
  /// It used to be downloaded from Google the first time the app opened. A
  /// first launch with no signal (a new student in a basement lecture hall)
  /// drew every screen in the phone's own font, and the app that says it
  /// talks to nobody without asking made a call to Google on every install.
  static const family = 'PlusJakartaSans';

  static TextStyle _jakarta({
    double? fontSize,
    FontWeight? fontWeight,
    double? letterSpacing,
    double? height,
  }) => TextStyle(
    fontFamily: family,
    fontSize: fontSize,
    fontWeight: fontWeight,
    letterSpacing: letterSpacing,
    height: height,
  );

  /// Built once, not on every theme lookup.
  ///
  /// It was a getter, so every widget that asked for the theme rebuilt all
  /// nineteen styles — six times during a single launch, and the first of
  /// those cost 87ms because it is also what initialises the font.
  static final TextTheme textTheme = _build();

  static TextTheme _build() => TextTheme(
    // Display
    displayLarge: _jakarta(
      fontSize: 32,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.5,
      height: 1.2,
    ),
    displayMedium: _jakarta(
      fontSize: 28,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.5,
      height: 1.2,
    ),
    displaySmall: _jakarta(
      fontSize: 24,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.25,
      height: 1.3,
    ),

    // Headline
    headlineLarge: _jakarta(
      fontSize: 22,
      fontWeight: FontWeight.w600,
      height: 1.3,
    ),
    headlineMedium: _jakarta(
      fontSize: 20,
      fontWeight: FontWeight.w600,
      height: 1.3,
    ),
    headlineSmall: _jakarta(
      fontSize: 18,
      fontWeight: FontWeight.w600,
      height: 1.4,
    ),

    // Title
    titleLarge: _jakarta(
      fontSize: 16,
      fontWeight: FontWeight.w600,
      height: 1.4,
    ),
    titleMedium: _jakarta(
      fontSize: 14,
      fontWeight: FontWeight.w600,
      height: 1.4,
    ),
    titleSmall: _jakarta(
      fontSize: 12,
      fontWeight: FontWeight.w600,
      height: 1.4,
    ),

    // Body
    bodyLarge: _jakarta(fontSize: 16, fontWeight: FontWeight.w400, height: 1.5),
    bodyMedium: _jakarta(
      fontSize: 14,
      fontWeight: FontWeight.w400,
      height: 1.5,
    ),
    bodySmall: _jakarta(fontSize: 12, fontWeight: FontWeight.w400, height: 1.5),

    // Label
    labelLarge: _jakarta(
      fontSize: 14,
      fontWeight: FontWeight.w500,
      height: 1.4,
      letterSpacing: 0.1,
    ),
    labelMedium: _jakarta(
      fontSize: 12,
      fontWeight: FontWeight.w500,
      height: 1.4,
      letterSpacing: 0.5,
    ),
    labelSmall: _jakarta(
      fontSize: 11,
      fontWeight: FontWeight.w500,
      height: 1.4,
      letterSpacing: 0.5,
    ),
  );
}
