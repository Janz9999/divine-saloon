// lib/theme/app_text.dart
//
// The app's typography, shared by the customer, worker and manager screens.
//
// One font everywhere: Inter — a clean sans-serif that closely matches the
// iPhone's system font, bundled in assets/fonts (see pubspec.yaml) so it works
// offline and looks identical on iOS and Android. Headings are simply bold.
//
// Usage:
//   • Normal text needs nothing — it picks up Inter from the theme.
//   • A heading:          style: heading(24)
//   • Button `textStyle:` must set fontFamily: AppFonts.body itself, because
//     Flutter uses a button's textStyle as-is instead of inheriting the theme.

import 'package:flutter/material.dart';

abstract final class AppFonts {
  static const String body = 'Inter';
}

/// Heading text: bold Inter, like "Choose Specialist" on the salon page.
TextStyle heading(
  double size, {
  Color? color,
  FontWeight weight = FontWeight.w600,
  double height = 1.2,
}) => TextStyle(
  fontFamily: AppFonts.body,
  fontSize: size,
  fontWeight: weight,
  color: color,
  height: height,
);

/// Material text theme: Inter for every style.
TextTheme buildAppTextTheme(TextTheme base, Color textColor) => base.apply(
  fontFamily: AppFonts.body,
  bodyColor: textColor,
  displayColor: textColor,
);
