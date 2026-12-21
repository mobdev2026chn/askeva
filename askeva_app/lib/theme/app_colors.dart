import 'package:flutter/material.dart';

/// AskEva palette — the new UI (AskEVA-New-UI-Prototype.html).
/// Names are kept from the previous palette so every screen picks up the
/// new colours; the prototype's token is noted beside each.
class AppColors {
  AppColors._();

  // ---------- Brand greens ----------
  static const Color evaGreen = Color(0xFF56C221); // --green
  static const Color evaGreenDark = Color(0xFF44A019); // --deeper: pressed, text on tint
  static const Color evaGreenDeep = Color(0xFF56C221); // --deep: headings / active nav
  static const Color evaLime = Color(0xFF67CB1D); // gradient middle
  static const Color evaLimeGlow = Color(0xFFC8FF4A); // --lime: badges on green, glows
  static const Color evaGreen50 = Color(0xFFF1FBE7); // --tint: surfaces, pills
  static const Color evaGreen100 = Color(0xFFE3F3D2); // unread avatar / hover chips
  static const Color evaGreen200 = Color(0xFFD6F0C0); // tint border

  // Semantic accent aliases
  static const Color accent = evaGreen;
  static const Color accentDeep = evaGreenDark;
  static const Color accentSoft = evaGreen50;

  // ---------- Neutrals ----------
  static const Color ink = Color(0xFF15231A); // --ink: titles, primary text
  static const Color ink2 = Color(0xFF3F4D44); // --body: body / secondary
  static const Color ink3 = Color(0xFF66746A); // --muted: labels, times
  static const Color ink4 = Color(0xFF8D9384); // inactive tabs, faintest
  static const Color line = Color(0xFFE2E8DF); // --line: borders
  static const Color line2 = Color(0xFFEDF1EA); // --line2: card borders, dividers
  static const Color surface = Color(0xFFFFFFFF); // cards
  static const Color surface2 = Color(0xFFF6F8F5); // --page: page background
  static const Color surface3 = Color(0xFFECF1E8); // --paper: avatars, icon tiles, tracks

  // ---------- WhatsApp / chat context ----------
  static const Color waHeader = Color(0xFF56C221);
  static const Color waBg = Color(0xFFEFEAE2); // chat wallpaper / composer
  static const Color waBubbleOut = Color(0xFFD9FDD3);
  static const Color waBubbleIn = Color(0xFFFFFFFF);
  static const Color waTickBlue = Color(0xFF1E88C8);

  // ---------- Semantic ----------
  static const Color success = Color(0xFF56C221);
  static const Color warning = Color(0xFFF5B829);
  static const Color danger = Color(0xFFA33415); // --danger
  static const Color dangerBg = Color(0xFFFDEAE3); // --dangerBg
  static const Color info = Color(0xFF3B82F6);

  // ---------- Gradients ----------
  /// Header bar: green to lime (--gradBar's base).
  static const LinearGradient evaGradient = LinearGradient(
    begin: Alignment(-1, -0.6),
    end: Alignment(1, 0.6),
    colors: [Color(0xFF56C221), Color(0xFF67CB1D), Color(0xFF95E10F)],
    stops: [0, 0.55, 1],
  );

  /// Primary buttons, FABs and the active menu item (--gradBtn).
  static const LinearGradient buttonGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF56C221), Color(0xFF67CB1D)],
  );

  // ---------- Lead status tints ----------
  static const Color hotFg = Color(0xFFC23A18);
  static const Color hotBg = Color(0xFFFDEAE3);
  static const Color warmFg = Color(0xFF9A6B05);
  static const Color warmBg = Color(0xFFFBF1D8);
  static const Color newFg = Color(0xFF2563EB);
  static const Color newBg = Color(0xFFE5EEFD);
  static const Color convertedFg = evaGreenDark;
  static const Color convertedBg = evaGreen50;
  static const Color coldFg = Color(0xFF1E7FB0);
  static const Color coldBg = Color(0xFFE3F2FB);

  // ---------- Shadows ----------
  static const List<BoxShadow> shadowXs = [
    BoxShadow(color: Color(0x1415231A), blurRadius: 2, offset: Offset(0, 1)),
  ];
  static const List<BoxShadow> shadowSm = [
    BoxShadow(color: Color(0x1F15231A), blurRadius: 8, offset: Offset(0, 2)),
  ];
  static const List<BoxShadow> shadowMd = [
    BoxShadow(color: Color(0x4D09180E), blurRadius: 50, offset: Offset(0, 20)),
  ];

  /// Green glow under primary buttons and the header (--glow).
  static const List<BoxShadow> shadowEva = [
    BoxShadow(color: Color(0x5C56C221), blurRadius: 26, offset: Offset(0, 10)),
  ];
}
