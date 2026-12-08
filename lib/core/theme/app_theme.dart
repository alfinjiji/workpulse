import 'package:material_ui/material_ui.dart';

/// Colour tokens taken from the UI prototype. Widgets use these (or the
/// [ThemeData] built from them) rather than raw hex values.
abstract final class AppColors {
  // Surfaces, darkest to lightest.
  static const titleBar = Color(0xFF090C10);
  static const sidebar = Color(0xFF0B0E13);
  static const background = Color(0xFF0E1116);
  static const input = Color(0xFF10151C);
  static const column = Color(0xFF121720);

  /// Kanban lane: a step lighter than the page so columns read as separate.
  static const lane = Color(0xFF141A23);
  static const surface = Color(0xFF151A21);
  static const card = Color(0xFF181E27);
  static const navActive = Color(0xFF1A2333);
  static const avatar = Color(0xFF2A3446);

  // Lines.
  static const border = Color(0xFF1F2630);
  static const borderStrong = Color(0xFF252D39);
  static const borderInput = Color(0xFF2C3542);

  // Text.
  static const text = Color(0xFFE6EAF0);
  static const textStrong = Color(0xFFFFFFFF);
  static const textSecondary = Color(0xFFB8C1CF);
  static const textBody = Color(0xFFC9D1DD);
  static const textNav = Color(0xFFA3ADBD);
  static const textMuted = Color(0xFF95A0B2);
  static const textFaint = Color(0xFF7D8798);
  static const idle = Color(0xFF4A5465);

  // Accent and status.
  static const accent = Color(0xFF5B8CFF);
  static const accentSoft = Color(0xFF9DB8FF);
  static const accentBg = Color(0xFF14213A);
  static const onAccent = Color(0xFF0B0E13);
  static const success = Color(0xFF34C98B);
  static const successText = Color(0xFF8FE3BC);
  static const successBg = Color(0xFF0F1A17);
  static const successBorder = Color(0xFF1E3A2F);
  static const warning = Color(0xFFF2B33D);
  static const danger = Color(0xFFF25F6B);
  static const dangerText = Color(0xFFF7A1A9);
  static const dangerBorder = Color(0xFF5A2A31);
  static const prodBg = Color(0xFF3A1218);
  static const prodText = Color(0xFFFFB3BA);
  static const purple = Color(0xFFA78BFA);

  /// One colour per project (sidebar, board picker, cards, PRs, vault).
  /// Picked to stay apart from each other and readable on the dark surfaces;
  /// shown as rounded squares so they never read as the round status dots.
  static const projectPalette = [
    Color(0xFF38BDF8), // sky
    Color(0xFFA78BFA), // violet
    Color(0xFFFBBF24), // amber
    Color(0xFFF472B6), // pink
    Color(0xFF2DD4BF), // teal
    Color(0xFFFB923C), // orange
    Color(0xFF818CF8), // indigo
    Color(0xFFA3E635), // lime
    Color(0xFFFB7185), // rose
    Color(0xFFD6A77A), // sand
  ];
  static const projectPaletteNames = [
    'Sky',
    'Violet',
    'Amber',
    'Pink',
    'Teal',
    'Orange',
    'Indigo',
    'Lime',
    'Rose',
    'Sand',
  ];
}

abstract final class AppRadii {
  static const sm = 6.0;
  static const md = 8.0;
  static const lg = 10.0;
  static const xl = 12.0;
  static const xxl = 14.0;
}

abstract final class AppFonts {
  static const sans = 'Inter';
  static const mono = 'JetBrainsMono';
}

/// Type scale from the prototype (sizes in logical px).
abstract final class AppText {
  static const pageTitle = TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.2);
  static const dialogTitle = TextStyle(fontSize: 17, fontWeight: FontWeight.w600);
  static const body = TextStyle(fontSize: 14, height: 1.35);
  static const small = TextStyle(fontSize: 13);
  static const caption = TextStyle(fontSize: 12);
  static const overline = TextStyle(fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 0.9);
  static const mono = TextStyle(fontFamily: AppFonts.mono, fontSize: 12);
}

abstract final class AppTheme {
  static ThemeData dark() {
    const scheme = ColorScheme.dark(
      primary: AppColors.accent,
      onPrimary: AppColors.onAccent,
      secondary: AppColors.accentSoft,
      onSecondary: AppColors.onAccent,
      surface: AppColors.surface,
      onSurface: AppColors.text,
      error: AppColors.danger,
      onError: AppColors.onAccent,
      outline: AppColors.borderStrong,
      outlineVariant: AppColors.border,
    );
    final base = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      fontFamily: AppFonts.sans,
      scaffoldBackgroundColor: AppColors.background,
      canvasColor: AppColors.background,
      dividerColor: AppColors.border,
      visualDensity: VisualDensity.compact,
    );
    OutlineInputBorder border(Color c) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppRadii.md),
      borderSide: BorderSide(color: c),
    );
    return base.copyWith(
      textTheme: base.textTheme.apply(bodyColor: AppColors.text, displayColor: AppColors.text),
      dividerTheme: const DividerThemeData(color: AppColors.border, thickness: 1, space: 1),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.input,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        hintStyle: const TextStyle(color: AppColors.textFaint, fontSize: 13),
        border: border(AppColors.borderInput),
        enabledBorder: border(AppColors.borderInput),
        focusedBorder: border(AppColors.accent),
        errorBorder: border(AppColors.danger),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.accent,
          foregroundColor: AppColors.onAccent,
          minimumSize: const Size(0, 36),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, fontFamily: AppFonts.sans),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadii.md)),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.textBody,
          backgroundColor: AppColors.surface,
          minimumSize: const Size(0, 36),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          side: const BorderSide(color: AppColors.borderStrong),
          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500, fontFamily: AppFonts.sans),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadii.md)),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: AppColors.accentSoft,
          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, fontFamily: AppFonts.sans),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xxl),
          side: const BorderSide(color: AppColors.borderInput),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(color: const Color(0xFFF0F3F7), borderRadius: BorderRadius.circular(7)),
        textStyle: const TextStyle(color: AppColors.onAccent, fontSize: 12, fontWeight: FontWeight.w500),
      ),
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: AppColors.card,
        contentTextStyle: TextStyle(color: AppColors.text, fontSize: 13),
        // The default (inverse primary) is dark on this dark surface.
        actionTextColor: AppColors.accentSoft,
        behavior: SnackBarBehavior.floating,
        // Every toast can be closed by hand.
        showCloseIcon: true,
        closeIconColor: AppColors.textMuted,
      ),
      // Menus open under their button as compact, rounded panels (Material's
      // default covers the button with tall, square rows).
      popupMenuTheme: PopupMenuThemeData(
        color: AppColors.surface,
        elevation: 12,
        position: PopupMenuPosition.under,
        menuPadding: const EdgeInsets.all(4),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xl),
          side: const BorderSide(color: AppColors.borderInput),
        ),
        labelTextStyle: const WidgetStatePropertyAll(
          TextStyle(fontSize: 13, color: AppColors.text, fontFamily: AppFonts.sans),
        ),
      ),
      scrollbarTheme: const ScrollbarThemeData(
        thumbColor: WidgetStatePropertyAll(AppColors.borderInput),
        radius: Radius.circular(4),
      ),
    );
  }
}
