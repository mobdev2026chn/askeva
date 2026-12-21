import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_colors.dart';
import 'app_fonts.dart';

/// Material theme wiring for AskEva — the new UI. Light-only (the design is light).
/// Fonts follow [AppFonts]; colours follow [AppColors].
class AppTheme {
  AppTheme._();

  static ThemeData get light {
    final base = ThemeData(
      useMaterial3: true,
      fontFamily: AppFonts.sans,
      brightness: Brightness.light,
      scaffoldBackgroundColor: AppColors.surface2,
      colorScheme: ColorScheme.fromSeed(
        seedColor: AppColors.evaGreen,
        primary: AppColors.evaGreen,
        onPrimary: Colors.white,
        secondary: AppColors.evaGreenDark,
        surface: AppColors.surface,
        onSurface: AppColors.ink,
        error: AppColors.danger,
        outline: AppColors.line,
        outlineVariant: AppColors.line2,
        brightness: Brightness.light,
      ),
    );

    final radius14 = BorderRadius.circular(14);
    TextStyle label(double size, FontWeight w, Color c) =>
        TextStyle(fontFamily: AppFonts.sans, fontSize: size, fontWeight: w, color: c);

    return base.copyWith(
      splashColor: AppColors.evaGreen.withValues(alpha: 0.08),
      highlightColor: AppColors.evaGreen.withValues(alpha: 0.04),
      dividerColor: AppColors.line2,
      dividerTheme: const DividerThemeData(color: AppColors.line2, thickness: 1, space: 1),
      iconTheme: const IconThemeData(color: AppColors.ink2),

      // Inputs: a 14-radius outline (green when focused) for fields that
      // don't set their own border. Only `border` is themed: a themed
      // enabledBorder/focusedBorder would override fields that hide their
      // border (`border: InputBorder.none`, e.g. search boxes).
      inputDecorationTheme: InputDecorationTheme(
        hintStyle: label(14, FontWeight.w500, AppColors.ink3),
        labelStyle: label(13, FontWeight.w600, AppColors.ink2),
        border: OutlineInputBorder(borderRadius: radius14, borderSide: const BorderSide(color: AppColors.line, width: 1.5)),
        errorStyle: label(11.5, FontWeight.w600, AppColors.danger),
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: AppColors.evaGreen,
        selectionColor: AppColors.evaGreen.withValues(alpha: 0.25),
        selectionHandleColor: AppColors.evaGreen,
      ),

      // Buttons: pills. Primary green, outline green, text green.
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.evaGreen,
          foregroundColor: Colors.white,
          disabledBackgroundColor: AppColors.evaGreen.withValues(alpha: 0.5),
          disabledForegroundColor: Colors.white,
          elevation: 0,
          shape: const StadiumBorder(),
          textStyle: label(14, FontWeight.w700, Colors.white),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.evaGreen,
          foregroundColor: Colors.white,
          shape: const StadiumBorder(),
          textStyle: label(14, FontWeight.w700, Colors.white),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.evaGreenDark,
          backgroundColor: Colors.white,
          side: const BorderSide(color: AppColors.evaGreen, width: 1.5),
          shape: const StadiumBorder(),
          textStyle: label(14, FontWeight.w700, AppColors.evaGreenDark),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: AppColors.evaGreenDark,
          shape: const StadiumBorder(),
          textStyle: label(14, FontWeight.w700, AppColors.evaGreenDark),
        ),
      ),
      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        backgroundColor: AppColors.evaGreen,
        foregroundColor: Colors.white,
        elevation: 6,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(20))),
      ),

      // Chips: white pills with a hairline; selected = green with white text.
      chipTheme: ChipThemeData(
        backgroundColor: Colors.white,
        selectedColor: AppColors.evaGreen,
        disabledColor: AppColors.surface3,
        side: const BorderSide(color: AppColors.line),
        shape: const StadiumBorder(),
        labelStyle: label(12.5, FontWeight.w600, AppColors.ink2),
        secondaryLabelStyle: label(12.5, FontWeight.w600, Colors.white),
        checkmarkColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      ),

      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((s) => Colors.white),
        trackColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? AppColors.evaGreen : const Color(0xFFD5DDD1)),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? AppColors.evaGreen : Colors.transparent),
        side: const BorderSide(color: AppColors.line, width: 1.5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? AppColors.evaGreen : AppColors.ink4),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(color: AppColors.evaGreen, linearTrackColor: AppColors.surface3),

      // Sheets and dialogs.
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        showDragHandle: false,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        titleTextStyle: TextStyle(fontFamily: AppFonts.display, fontSize: 20, fontWeight: FontWeight.w600, color: AppColors.ink),
        contentTextStyle: label(13.5, FontWeight.w500, AppColors.ink2),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 10,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        textStyle: label(14, FontWeight.w600, AppColors.ink2),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: AppColors.ink,
        contentTextStyle: label(13, FontWeight.w600, Colors.white),
        actionTextColor: AppColors.evaLimeGlow,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(color: AppColors.ink, borderRadius: BorderRadius.circular(10)),
        textStyle: label(12, FontWeight.w600, Colors.white),
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: AppColors.ink,
        unselectedLabelColor: AppColors.ink4,
        indicatorColor: AppColors.evaGreen,
        dividerColor: Colors.transparent,
        labelStyle: TextStyle(fontFamily: AppFonts.display, fontSize: 14, fontWeight: FontWeight.w600),
        unselectedLabelStyle: TextStyle(fontFamily: AppFonts.display, fontSize: 14, fontWeight: FontWeight.w600),
      ),
      datePickerTheme: DatePickerThemeData(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
    );
  }

  static ThemeData get dark {
    final base = ThemeData(
      useMaterial3: true,
      fontFamily: AppFonts.sans,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: const Color(0xFF121813),
      colorScheme: ColorScheme.fromSeed(
        seedColor: AppColors.evaGreen,
        primary: AppColors.evaGreen,
        secondary: AppColors.evaLimeGlow,
        brightness: Brightness.dark,
      ),
    );
    return base.copyWith(
      splashColor: AppColors.evaGreen.withValues(alpha: 0.10),
    );
  }

  /// Light icons (for the green header) vs dark icons (for white sheets).
  static const SystemUiOverlayStyle statusLight = SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    statusBarBrightness: Brightness.dark,
  );

  static const SystemUiOverlayStyle statusDark = SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.dark,
    statusBarBrightness: Brightness.light,
  );
}
