import 'package:flutter/material.dart';

import 'app_colors.dart';
import 'app_fonts.dart';

/// The app's type helpers. Fonts come from [AppFonts] (lib/theme/app_fonts.dart):
/// change `AppFonts.current` there to restyle the whole app.
class AppText {
  AppText._();

  /// Text in the app's text font. (Named after the app's former font; it now
  /// follows [AppFonts.sans].) Weights are mapped by [AppFonts.weight].
  static TextStyle poppins({
    double size = 14,
    FontWeight weight = FontWeight.w500,
    Color color = AppColors.ink,
    double? height,
    double? letterSpacing,
  }) =>
      sans(size: size, weight: weight, color: color, height: height, letterSpacing: letterSpacing);

  /// Text in the app's text font.
  static TextStyle sans({
    double size = 14,
    FontWeight weight = FontWeight.w500,
    Color color = AppColors.ink,
    double? height,
    double? letterSpacing,
  }) {
    return TextStyle(
      fontFamily: AppFonts.sans,
      fontSize: size,
      fontWeight: AppFonts.weight(weight),
      color: color,
      height: height,
      letterSpacing: letterSpacing,
    );
  }

  /// The heading font: screen titles, section titles, big numbers, tabs and
  /// avatar initials. The weight is used as given (the design's 600 mostly).
  static TextStyle display({
    double size = 19,
    FontWeight weight = FontWeight.w600,
    Color color = AppColors.ink,
    double? height,
    double? letterSpacing,
  }) {
    return TextStyle(
      fontFamily: AppFonts.display,
      fontSize: size,
      fontWeight: weight,
      color: color,
      height: height,
      letterSpacing: letterSpacing,
    );
  }

  // Display / hero
  static TextStyle heroTitle(Color color) =>
      display(size: 33, height: 0.96, weight: FontWeight.w600, letterSpacing: -0.4, color: color);

  // Headings
  static TextStyle get h3 => display(size: 24, weight: FontWeight.w600, letterSpacing: -0.3);
  static TextStyle get screenTitle => display(size: 22, weight: FontWeight.w600, letterSpacing: -0.2);
  static TextStyle get sectionTitle => display(size: 17, weight: FontWeight.w600, letterSpacing: -0.2);

  // Overline / labels
  static TextStyle get overline => poppins(
        size: 11.5,
        weight: FontWeight.w800,
        color: AppColors.ink4,
        letterSpacing: 1.0,
      );

  static TextStyle get body => poppins(size: 14.5, weight: FontWeight.w600, color: AppColors.ink2, height: 1.5);
  static TextStyle get caption => poppins(size: 12.5, weight: FontWeight.w600, color: AppColors.ink3);

  // ── Chat screens ───────────────────────────────────────────────────────
  // Live Chat, the conversation and its Profile Details panel use the text
  // font, the heading font for names and headings, and Space Mono for codes.

  static String? get chatFont => AppFonts.sans;
  static String? get serifFont => AppFonts.display;
  static const monoFont = AppFonts.mono;

  /// Text in the chat screens (the text font, weights mapped like [sans]).
  static TextStyle chat({
    double size = 14,
    FontWeight weight = FontWeight.w500,
    Color color = AppColors.ink,
    double? height,
    double? letterSpacing,
  }) =>
      sans(size: size, weight: weight, color: color, height: height, letterSpacing: letterSpacing);

  /// Chat names, headings and avatar initials (the heading font).
  static TextStyle serif({
    double size = 19,
    FontWeight weight = FontWeight.w500,
    Color color = AppColors.ink,
    double? height,
    double? letterSpacing,
  }) =>
      display(size: size, weight: weight, color: color, height: height, letterSpacing: letterSpacing);

  /// Space Mono, for quick-reply shortcuts and template names.
  static TextStyle mono({
    double size = 12.5,
    FontWeight weight = FontWeight.w400,
    Color color = AppColors.ink,
    double? height,
  }) {
    return TextStyle(fontFamily: monoFont, fontSize: size, fontWeight: weight, color: color, height: height);
  }

  /// A weight as the screens wrote it → the weight the current font uses.
  static FontWeight chatWeight(FontWeight w) => AppFonts.weight(w);
}
