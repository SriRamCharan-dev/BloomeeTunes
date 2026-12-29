import 'package:flutter/material.dart';

/// Canonical app theme — Afterglow Liquid Glass palette.
///
/// Use [AppTheme] in new code. The [Default_Theme] typedef at the bottom of
/// this file provides backward-compatible access for existing callers while
/// imports are being migrated.
class AppTheme {
  // ── Text Styles ─────────────────────────────────────────────────────────────
  static const primaryTextStyle = TextStyle(
      fontFamily: "Unageo", fontWeight: FontWeight.w800, letterSpacing: -0.6);
  static const secondoryTextStyle = TextStyle(fontFamily: "Gilroy");
  static const secondoryTextStyleMedium =
      TextStyle(fontFamily: "Gilroy", fontWeight: FontWeight.w700);
  static const tertiaryTextStyle = TextStyle(fontFamily: "CodePro");
  static const fontAwesomeRegularFont =
      TextStyle(fontFamily: "FontAwesome-Regular");
  static const fontAwesomeSolidFont =
      TextStyle(fontFamily: "FontAwesome-Solids");

  // ── Colors (Afterglow Liquid Glass) ─────────────────────────────────────────
  static const themeColor = Color(0xFF0B090E);
  static const primaryColor1 = Color(0xFFFAF8FC);
  static const primaryColor2 = Color(0xFFE0D9E6);
  static const mutedColor = Color(0xFFC9C6D0);
  static const accentColor1 = Color(0xFFFFB2BE); // Rose Petal
  static const accentColor1light = Color(0xFFFFE2EC);
  static const accentColor2 = Color(0xFFFFB2BE); // Unified Rose Petal accent
  static const accentGlow = Color(0xFFFF8BB8);
  static const successColor = Color(0xFF5EFF43);
  static const ambientGlow = Color(0xFF88344F);
  static const ambientSpill = Color(0xFF462F78);

  // Quiet glass row container matching Afterglow's divide-y track panels.
  static BoxDecoration panel(double radius, {bool selected = false}) =>
      BoxDecoration(
        color: selected ? const Color(0x28FFB2BE) : const Color(0x0AFFFFFF),
        border: Border.all(
          color: selected ? const Color(0x45FFB2BE) : const Color(0x17FFFFFF),
          width: 0.9,
        ),
        borderRadius: BorderRadius.circular(radius),
      );

  // Clean smoked `.glass-pill` decoration for active pills, badges, and buttons.
  static BoxDecoration glassPill({
    double radius = 999,
    bool active = false,
  }) =>
      BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: active ? const Color(0x2CFFFFFF) : const Color(0x1EFFFFFF),
          width: 0.85,
        ),
        gradient: LinearGradient(
          begin: const Alignment(-0.4, -1.0),
          end: const Alignment(0.4, 1.0),
          colors: active
              ? const [
                  Color(0x1FFFFFFF),
                  Color(0x0CFFFFFF),
                  Color(0x14FFFFFF),
                ]
              : const [
                  Color(0x14FFFFFF),
                  Color(0x07FFFFFF),
                  Color(0x0CFFFFFF),
                ],
          stops: const [0.0, 0.62, 1.0],
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x24000000),
            blurRadius: 10,
            offset: Offset(0, 3),
          ),
        ],
      );

  // ── Theme Data ───────────────────────────────────────────────────────────────
  ThemeData get defaultThemeData {
    const darkScheme = ColorScheme.dark(
      primary: accentColor1,
      secondary: accentColor1,
      surface: themeColor,
      surfaceContainerHighest: Color(0xFF1D1826),
      onPrimary: themeColor,
      onSecondary: themeColor,
      onSurface: primaryColor1,
    );

    return ThemeData(
      useMaterial3: true,
      scaffoldBackgroundColor: themeColor,
      // Eliminate stiff Material grey ripples globally so every control adopts
      // Afterglow's soft rose-tinted liquid glass feedback.
      splashFactory: NoSplash.splashFactory,
      splashColor: Colors.transparent,
      highlightColor: const Color(0x14FFB2BE),
      hoverColor: const Color(0x0DFFFFFF),
      focusColor: const Color(0x1AFFB2BE),
      dialogTheme: const DialogThemeData(
        backgroundColor: Color(0xF514101B),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(26)),
          side: BorderSide(color: Color(0x28FFFFFF), width: 0.9),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: Color(0xF0120E18),
        surfaceTintColor: Colors.transparent,
        dragHandleColor: Color(0x52FFFFFF),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
      ),
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: Color(0xEB181320),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(18)),
          side: BorderSide(color: Color(0x28FFFFFF), width: 0.8),
        ),
        contentTextStyle: TextStyle(color: primaryColor1, fontFamily: 'Gilroy'),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          foregroundColor: const WidgetStatePropertyAll(primaryColor1),
          overlayColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.pressed)) {
              return const Color(0x22FFFFFF);
            }
            if (states.contains(WidgetState.hovered)) {
              return const Color(0x12FFFFFF);
            }
            return Colors.transparent;
          }),
          splashFactory: NoSplash.splashFactory,
        ),
      ),
      elevatedButtonTheme: const ElevatedButtonThemeData(
        style: ButtonStyle(
          elevation: WidgetStatePropertyAll(0),
          backgroundColor: WidgetStatePropertyAll(Color(0x26FFFFFF)),
          foregroundColor: WidgetStatePropertyAll(primaryColor1),
          overlayColor: WidgetStatePropertyAll(Color(0x22FFB2BE)),
          splashFactory: NoSplash.splashFactory,
          padding: WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          ),
          shape: WidgetStatePropertyAll(
            StadiumBorder(
              side: BorderSide(color: Color(0x36FFFFFF), width: 0.9),
            ),
          ),
          textStyle: WidgetStatePropertyAll(
            TextStyle(
              fontFamily: 'Unageo',
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
      filledButtonTheme: const FilledButtonThemeData(
        style: ButtonStyle(
          elevation: WidgetStatePropertyAll(0),
          backgroundColor: WidgetStatePropertyAll(Color(0x2EFFB2BE)),
          foregroundColor: WidgetStatePropertyAll(primaryColor1),
          overlayColor: WidgetStatePropertyAll(Color(0x24FFFFFF)),
          splashFactory: NoSplash.splashFactory,
          padding: WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          ),
          shape: WidgetStatePropertyAll(
            StadiumBorder(
              side: BorderSide(color: Color(0x48FFB2BE), width: 0.9),
            ),
          ),
          textStyle: WidgetStatePropertyAll(
            TextStyle(
              fontFamily: 'Unageo',
              fontSize: 14,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
      outlinedButtonTheme: const OutlinedButtonThemeData(
        style: ButtonStyle(
          foregroundColor: WidgetStatePropertyAll(primaryColor1),
          backgroundColor: WidgetStatePropertyAll(Color(0x0FFFFFFF)),
          overlayColor: WidgetStatePropertyAll(Color(0x1EFFFFFF)),
          splashFactory: NoSplash.splashFactory,
          side: WidgetStatePropertyAll(
            BorderSide(color: Color(0x30FFFFFF), width: 0.9),
          ),
          shape: WidgetStatePropertyAll(StadiumBorder()),
          padding: WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          ),
          textStyle: WidgetStatePropertyAll(
            TextStyle(
              fontFamily: 'Unageo',
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
      textButtonTheme: const TextButtonThemeData(
        style: ButtonStyle(
          foregroundColor: WidgetStatePropertyAll(accentColor1),
          overlayColor: WidgetStatePropertyAll(Color(0x1AFFB2BE)),
          splashFactory: NoSplash.splashFactory,
          shape: WidgetStatePropertyAll(StadiumBorder()),
          textStyle: WidgetStatePropertyAll(
            TextStyle(
              fontFamily: 'Unageo',
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
      primaryColorDark: accentColor1,
      fontFamily: 'Gilroy',
      primarySwatch: MaterialColor(
        accentColor1.toARGB32(),
        {
          50: accentColor1.withValues(alpha: 0.1),
          100: accentColor1.withValues(alpha: 0.2),
          200: accentColor1.withValues(alpha: 0.3),
          300: accentColor1.withValues(alpha: 0.4),
          400: accentColor1.withValues(alpha: 0.5),
          500: accentColor1.withValues(alpha: 0.6),
          600: accentColor1.withValues(alpha: 0.7),
          700: accentColor1.withValues(alpha: 0.8),
          800: accentColor1.withValues(alpha: 0.9),
          900: accentColor1,
        },
      ),
      colorScheme: darkScheme,
      iconTheme: const IconThemeData(color: primaryColor1),
      scrollbarTheme: ScrollbarThemeData(
        thumbColor: WidgetStateProperty.all(accentColor1),
        interactive: true,
        radius: const Radius.circular(10),
        thickness: WidgetStateProperty.all(5),
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: themeColor,
        foregroundColor: primaryColor1,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        iconTheme: IconThemeData(color: primaryColor1),
      ),
      progressIndicatorTheme:
          const ProgressIndicatorThemeData(color: accentColor1),
      textSelectionTheme: const TextSelectionThemeData(
        cursorColor: accentColor1,
        selectionColor: accentColor1,
        selectionHandleColor: accentColor1,
      ),
      brightness: Brightness.dark,
      switchTheme: SwitchThemeData(
        thumbColor: const WidgetStatePropertyAll(primaryColor1),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.white12),
        trackColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected)
                ? const Color(0xFFB85C78)
                : const Color(0xFF393244)),
      ),
      searchBarTheme: const SearchBarThemeData(
        backgroundColor: WidgetStatePropertyAll(themeColor),
      ),
      popupMenuTheme: const PopupMenuThemeData(
        color: Color(0xF5191422),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(22)),
            side: BorderSide(color: Color(0x28FFFFFF), width: 0.8)),
        textStyle: TextStyle(color: primaryColor1),
      ),
      dropdownMenuTheme: const DropdownMenuThemeData(
        menuStyle: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(Color(0xFF191422)),
        ),
        textStyle: TextStyle(color: primaryColor1),
      ),
      menuTheme: const MenuThemeData(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(Color(0xFF191422)),
        ),
      ),
      cardTheme: const CardThemeData(
        color: Color(0xFF14101B),
        surfaceTintColor: Colors.transparent,
      ),
    );
  }
}

/// Backward-compat alias for [AppTheme].
/// Prefer importing from [core/theme/app_theme.dart] and using [AppTheme] directly.
// ignore: camel_case_types
typedef Default_Theme = AppTheme;
