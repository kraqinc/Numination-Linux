import 'package:flutter/material.dart';

class AppColors {
  static const obsidian = Color(0xFF0A0D11);
  static const panel = Color(0xFF11161D);
  static const card = Color(0xFF181E26);
  static const sidebar = Color(0xFF0F1319);
  static const border = Color(0xFF29313D);
  static const text = Color(0xFFF4F6FA);
  static const muted = Color(0xFF9AA4B2);
  static const cyan = Color(0xFF4C8DFF);
  static const cyanSoft = Color(0xFF8AB7FF);
  static const purple = Color(0xFF4C8DFF);
  static const purpleSoft = Color(0xFF8AB7FF);
  static const green = Color(0xFF30D158);
  static const yellow = Color(0xFFFFD60A);
  static const red = Color(0xFFFF453A);
  static const screenBackground = Color(0xFFF4F6FA);
}

/// Los valores antiguos se conservan para migrar preferencias guardadas.
enum AppThemeMode { dark, gray, light, midnight }

extension AppThemeModeLabel on AppThemeMode {
  String get label => this == AppThemeMode.light ? 'Claro' : 'Oscuro';

  String get storageKey => this == AppThemeMode.light ? 'light' : 'dark';

  static AppThemeMode fromStorageKey(String? key) {
    if (key == 'dark' || key == 'gray' || key == 'midnight') {
      return AppThemeMode.dark;
    }
    return AppThemeMode.light;
  }
}

class AppPalette {
  final AppThemeMode mode;
  final Color background;
  final Color surface;
  final Color surfaceAlt;
  final Color textPrimary;
  final Color textSecondary;
  final Color border;
  final Color accent;
  final bool isDark;

  const AppPalette({
    required this.mode,
    required this.background,
    required this.surface,
    required this.surfaceAlt,
    required this.textPrimary,
    required this.textSecondary,
    required this.border,
    required this.accent,
    required this.isDark,
  });

  factory AppPalette.of(AppThemeMode mode) {
    if (mode == AppThemeMode.light) {
      return const AppPalette(
        mode: AppThemeMode.light,
        background: Color(0xFFF4F6FA),
        surface: Colors.white,
        surfaceAlt: Color(0xFFF0F2F5),
        textPrimary: Color(0xFF191C22),
        textSecondary: Color(0xFF707783),
        border: Color(0xFFE1E5EB),
        accent: Color(0xFF3478F6),
        isDark: false,
      );
    }

    return AppPalette(
      mode: mode,
      background: const Color(0xFF0A0D11),
      surface: const Color(0xFF11161D),
      surfaceAlt: const Color(0xFF1B222C),
      textPrimary: const Color(0xFFF4F6FA),
      textSecondary: const Color(0xFF9AA4B2),
      border: const Color(0xFF29313D),
      accent: const Color(0xFF4C8DFF),
      isDark: true,
    );
  }
}

ThemeData buildTheme(AppPalette palette, {bool desktop = false}) {
  final base = palette.isDark
      ? ThemeData.dark(useMaterial3: true)
      : ThemeData.light(useMaterial3: true);

  final textPrimary = palette.textPrimary;
  final textSecondary = palette.textSecondary;
  final radius = desktop ? 13.0 : 14.0;

  return base.copyWith(
    visualDensity: desktop ? VisualDensity.comfortable : VisualDensity.standard,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    scaffoldBackgroundColor: palette.background,
    dividerTheme: DividerThemeData(
      color: palette.border,
      thickness: 0.7,
      space: 1,
    ),
    iconTheme: IconThemeData(color: textSecondary),
    primaryIconTheme: IconThemeData(color: textPrimary),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: palette.accent,
      selectionColor: palette.accent.withValues(alpha: 0.2),
      selectionHandleColor: palette.accent,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: palette.accent,
      linearTrackColor: palette.border,
    ),
    listTileTheme: ListTileThemeData(
      iconColor: textSecondary,
      textColor: textPrimary,
      minVerticalPadding: desktop ? 7 : 9,
      horizontalTitleGap: desktop ? 10 : 12,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
      ),
    ),
    cardTheme: CardThemeData(
      color: palette.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(desktop ? 14 : 16),
        side: BorderSide(color: palette.border),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: palette.accent,
        foregroundColor: Colors.white,
        minimumSize: Size(desktop ? 40 : 44, desktop ? 40 : 44),
        padding: EdgeInsets.symmetric(horizontal: desktop ? 15 : 17, vertical: desktop ? 10 : 12),
        elevation: 0,
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: textPrimary,
        side: BorderSide(color: palette.border),
        minimumSize: const Size(44, 44),
        padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 12),
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: palette.accent,
        minimumSize: const Size(44, 40),
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(11),
        ),
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: palette.accent,
      foregroundColor: Colors.white,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(desktop ? 13 : 16),
      ),
    ),
    colorScheme: base.colorScheme.copyWith(
      primary: palette.accent,
      secondary: palette.accent,
      surface: palette.surface,
      surfaceTint: Colors.transparent,
      surfaceContainerLowest: palette.surface,
      surfaceContainerLow: palette.surfaceAlt,
      surfaceContainer: palette.surfaceAlt,
      surfaceContainerHigh: palette.surfaceAlt,
      surfaceContainerHighest: palette.surfaceAlt,
      onSurface: textPrimary,
      outline: palette.border,
      outlineVariant: palette.border,
      error: AppColors.red,
    ),
    textTheme: base.textTheme.apply(
      bodyColor: textPrimary,
      displayColor: textPrimary,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: palette.background,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
      foregroundColor: textPrimary,
      iconTheme: IconThemeData(color: textPrimary),
      titleTextStyle: TextStyle(
        color: textPrimary,
        fontSize: desktop ? 14.5 : 17,
        fontWeight: FontWeight.w600,
        letterSpacing: desktop ? -0.35 : -0.25,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: palette.surfaceAlt,
      contentPadding: EdgeInsets.symmetric(
        horizontal: desktop ? 17 : 15,
        vertical: desktop ? 13 : 13,
      ),
      hintStyle: TextStyle(color: textSecondary),
      labelStyle: TextStyle(color: textSecondary),
      floatingLabelStyle: TextStyle(color: palette.accent),
      prefixIconColor: textSecondary,
      suffixIconColor: textSecondary,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(radius),
        borderSide: BorderSide(color: palette.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(radius),
        borderSide: BorderSide(color: palette.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(radius),
        borderSide: BorderSide(color: palette.accent, width: 1.2),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(radius),
        borderSide: BorderSide(color: AppColors.red),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(radius),
        borderSide: BorderSide(color: AppColors.red, width: 1.2),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: palette.surface,
      modalBackgroundColor: palette.surface,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: palette.textSecondary.withValues(alpha: 0.4),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(desktop ? 16 : 22),
        ),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: palette.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(desktop ? 13 : 14),
        side: BorderSide(color: palette.border),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: palette.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(desktop ? 16 : 20),
        side: BorderSide(color: palette.border),
      ),
      titleTextStyle: TextStyle(
        color: textPrimary,
        fontSize: 17,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.25,
      ),
      contentTextStyle: TextStyle(
        color: textSecondary,
        fontSize: 13,
        height: 1.5,
      ),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thickness: WidgetStatePropertyAll(desktop ? 7 : 5),
      radius: const Radius.circular(8),
      thumbColor: WidgetStatePropertyAll(
        palette.textSecondary.withValues(alpha: 0.30),
      ),
      trackVisibility: const WidgetStatePropertyAll(false),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: palette.surfaceAlt,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: palette.border),
      ),
      textStyle: TextStyle(color: textPrimary, fontSize: 12),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: palette.surfaceAlt,
      contentTextStyle: TextStyle(color: textPrimary, fontSize: 13.5),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(desktop ? 12 : 14),
        side: BorderSide(color: palette.border),
      ),
      insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
    ),
  );
}

/// Tarjeta compartida de superficie plana, con borde discreto y sin efecto vidrio.
class GlassCard extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;
  final VoidCallback? onTap;

  const GlassCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(14);

    return Material(
      color: scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        child: Padding(
          padding: padding,
          child: child,
        ),
      ),
    );
  }
}

/// Paleta fija del flujo de autenticación.
class AuthColors {
  static const background = Color(0xFF000000);
  static const surface = Color(0xFF0A0A0A);
  static const card = Color(0xFF111111);
  static const border = Color(0xFF232323);
  static const borderStrong = Color(0xFF313131);
  static const text = Color(0xFFF5F5F5);
  static const muted = Color(0xFF8A8A8A);
  static const mutedSoft = Color(0xFF5C5C5C);
  static const accent = Color(0xFFFFFFFF);
  static const error = Color(0xFFFF6B6B);
  static const success = Color(0xFF4ADE80);
}
