import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/material.dart' show FontWeight;
import 'package:shared_preferences/shared_preferences.dart';

/// The app's fonts: one text font ([AppFonts.sans]) and one heading font
/// ([AppFonts.display]) for titles, big numbers, tabs and avatar initials.
///
/// **To change the font of the whole app, call [AppFonts.set] (or change the
/// default value of [AppFonts.notifier]).**
/// The options are the ones the new-UI prototype offers; all of them are
/// bundled (pubspec.yaml › fonts). Remove the families you don't use from
/// pubspec.yaml before a release to keep the app small.
enum AppFontPair {
  /// Bricolage Grotesque headings + Plus Jakarta Sans text (the prototype's default).
  bricolage('PlusJakartaSans', 'BricolageGrotesque', 'Bricolage', 'Bricolage Grotesque + Plus Jakarta Sans'),
  outfit('Outfit', 'Outfit', 'Outfit', 'Outfit · Headings & Body'),
  manrope('Manrope', 'Manrope', 'Manrope', 'Manrope · Headings & Body'),

  /// Sora headings + Inter text.
  sora('Inter', 'Sora', 'Sora + Inter', 'Sora headings · Inter body'),

  /// DM Serif Display headings + DM Sans text.
  dm('DMSans', 'DMSerifDisplay', 'DM Serif + Sans', 'DM Serif Display · DM Sans'),
  figtree('Figtree', 'Figtree', 'Figtree', 'Figtree · Headings & Body'),

  /// Space Grotesk headings + Inter text.
  space('Inter', 'SpaceGrotesk', 'Space Grotesk', 'Space Grotesk · Inter body'),

  /// Lora headings + Albert Sans text.
  albert('AlbertSans', 'Lora', 'Lora + Albert', 'Lora headings · Albert Sans'),

  /// The app's previous font.
  poppins('Poppins', 'Poppins', 'Poppins', 'Poppins · Classic app font'),

  /// The phone's own font (Roboto on Android, SF Pro on iPhone), like LinkedIn.
  system(null, null, 'System Default', 'Device native font (SF Pro / Roboto)'),
  inter('Inter', 'Inter', 'Inter', 'Inter · Headings & Body'),
  plex('IBMPlexSans', 'IBMPlexSans', 'IBM Plex Sans', 'IBM Plex Sans · Headings & Body'),
  source('SourceSans3', 'SourceSans3', 'Source Sans 3', 'Source Sans 3 · Headings & Body'),
  openSans('OpenSans', 'OpenSans', 'Open Sans', 'Open Sans · Headings & Body'),
  lato('Lato', 'Lato', 'Lato', 'Lato · Headings & Body'),

  /// Montserrat headings + Lato text.
  montserratLato('Lato', 'Montserrat', 'Montserrat + Lato', 'Montserrat headings · Lato body'),
  publicSans('PublicSans', 'PublicSans', 'Public Sans', 'Public Sans · Headings & Body');

  const AppFontPair(this.sans, this.display, this.label, this.subtitle);

  /// Text font family (null = the phone's own font).
  final String? sans;

  /// Heading font family (null = the phone's own font).
  final String? display;

  /// Short display name for Settings / pickers.
  final String label;

  /// Descriptive subtitle for Settings / pickers.
  final String subtitle;
}

class AppFonts {
  AppFonts._();

  static const String _prefKey = 'app_font_pair';

  /// Live font selection for the whole app; persisted via [SharedPreferences].
  static final ValueNotifier<AppFontPair> notifier = ValueNotifier<AppFontPair>(AppFontPair.manrope);

  static AppFontPair get current => notifier.value;

  static String? get sans => current.sans;
  static String? get display => current.display;

  /// Loads the saved font preference on app launch.
  static Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_prefKey);
      if (saved != null && saved.isNotEmpty) {
        for (final pair in AppFontPair.values) {
          if (pair.name == saved) {
            notifier.value = pair;
            return;
          }
        }
      }
    } catch (_) {}
  }

  /// Switches the app's font immediately and persists the choice.
  static Future<void> set(AppFontPair pair) async {
    if (notifier.value != pair) {
      notifier.value = pair;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefKey, pair.name);
    } catch (_) {}
  }

  /// Code-like text (quick-reply shortcuts, template names, keys).
  static const String mono = 'SpaceMono';

  /// The screens were laid out with Poppins, which looks heavier than the
  /// new fonts at the same weight; the new design uses lighter weights. So
  /// for any other font a weight is set one step lighter (800 → 700,
  /// 700 → 600, 600 → 500), matching how the prototype reads.
  static FontWeight weight(FontWeight w) {
    if (current == AppFontPair.poppins) return w;
    if (w.value >= 800) return FontWeight.w700;
    if (w.value == 700) return FontWeight.w600;
    if (w.value == 600) return FontWeight.w500;
    return w;
  }
}
