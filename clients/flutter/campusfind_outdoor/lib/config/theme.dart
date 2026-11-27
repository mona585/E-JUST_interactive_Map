import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// App-wide theme for CampusFind.
///
/// Light mode preserves the existing CampusFind visual identity.
/// Dark mode uses a coordinated dark palette while keeping the same
/// brand red and semantic intent.
class AppTheme {
  AppTheme._();

  // Brand constants (intentional across themes)
  static const Color primary = Color(0xFFD32F2F);
  static const Color primaryDark = Color(0xFFEF5350);
  static const Color markerSelected = Color(0xFFFFA000);

  // Legacy light constants kept for compatibility with existing code.
  // Prefer Theme.of(context).colorScheme / AppSemanticColors for themed UI.
  static const Color error = Color(0xFFD32F2F);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color background = Color(0xFFF8F8F8);
  static const Color cardBorder = Color(0xFFE8E8E8);
  static const Color textPrimary = Color(0xFF1A1A1A);
  static const Color textSecondary = Color(0xFF666666);
  static const Color textTertiary = Color(0xFF999999);

  static ThemeData light() {
    const colors = AppSemanticColors.light;
    final scheme = const ColorScheme.light(
      primary: primary,
      onPrimary: Colors.white,
      primaryContainer: Color(0xFFFDECEC),
      onPrimaryContainer: Color(0xFF7F1D1D),
      secondary: Color(0xFF5F6368),
      onSecondary: Colors.white,
      error: Color(0xFFD32F2F),
      onError: Colors.white,
      surface: Color(0xFFFFFFFF),
      onSurface: Color(0xFF1A1A1A),
      onSurfaceVariant: Color(0xFF666666),
      outline: Color(0xFFE8E8E8),
      outlineVariant: Color(0xFFEFEFEF),
      surfaceContainerLowest: Color(0xFFFFFFFF),
      surfaceContainerLow: Color(0xFFF8F8F8),
      surfaceContainer: Color(0xFFF3F3F3),
      surfaceContainerHigh: Color(0xFFEDEDED),
      surfaceContainerHighest: Color(0xFFE6E6E6),
    );
    return _themeFrom(scheme: scheme, colors: colors, dark: false);
  }

  static ThemeData dark() {
    const colors = AppSemanticColors.dark;
    final scheme = const ColorScheme.dark(
      primary: primaryDark,
      onPrimary: Color(0xFF1A1A1A),
      primaryContainer: Color(0xFF5C1B1B),
      onPrimaryContainer: Color(0xFFFFDAD7),
      secondary: Color(0xFFB0B7C3),
      onSecondary: Color(0xFF1A1A1A),
      error: Color(0xFFFF6B6B),
      onError: Color(0xFF1A1A1A),
      surface: Color(0xFF1C1F24),
      onSurface: Color(0xFFF1F3F5),
      onSurfaceVariant: Color(0xFFB8BDC7),
      outline: Color(0xFF3A3F47),
      outlineVariant: Color(0xFF2F343B),
      surfaceContainerLowest: Color(0xFF14171B),
      surfaceContainerLow: Color(0xFF191C21),
      surfaceContainer: Color(0xFF20242A),
      surfaceContainerHigh: Color(0xFF282D35),
      surfaceContainerHighest: Color(0xFF313742),
    );
    return _themeFrom(scheme: scheme, colors: colors, dark: true);
  }

  static ThemeData _themeFrom({
    required ColorScheme scheme,
    required AppSemanticColors colors,
    required bool dark,
  }) {
    final base = ThemeData(
      useMaterial3: true,
      brightness: dark ? Brightness.dark : Brightness.light,
      colorScheme: scheme,
      extensions: <ThemeExtension<dynamic>>[colors],
    );

    final textTheme = base.textTheme.apply(
      bodyColor: scheme.onSurface,
      displayColor: scheme.onSurface,
    );

    return base.copyWith(
      scaffoldBackgroundColor: colors.scaffoldBackground,
      canvasColor: colors.scaffoldBackground,
      textTheme: textTheme,
      appBarTheme: AppBarTheme(
        backgroundColor: colors.scaffoldBackground,
        foregroundColor: scheme.onSurface,
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 0,
        systemOverlayStyle:
            dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
        titleTextStyle: TextStyle(
          color: scheme.onSurface,
          fontSize: 22,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.3,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: colors.cardBackground,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: colors.cardBorder, width: 1),
        ),
        margin: const EdgeInsets.symmetric(vertical: 4),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: colors.cardBackground,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: TextStyle(
          color: scheme.onSurface,
          fontSize: 20,
          fontWeight: FontWeight.w700,
        ),
        contentTextStyle: TextStyle(
          color: scheme.onSurfaceVariant,
          fontSize: 14,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: colors.cardBackground,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
        side: BorderSide(color: colors.cardBorder),
        selectedColor: scheme.primary,
        backgroundColor: colors.cardBackground,
        checkmarkColor: scheme.onPrimary,
        labelStyle: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: scheme.onSurface,
        ),
        secondaryLabelStyle: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: scheme.onPrimary,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colors.inputFill,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        hintStyle: TextStyle(color: colors.textTertiary, fontSize: 15),
        labelStyle: TextStyle(color: scheme.onSurfaceVariant),
        prefixIconColor: colors.textTertiary,
        suffixIconColor: colors.textTertiary,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: colors.cardBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: colors.cardBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
      ),
      dividerTheme: DividerThemeData(color: colors.divider, thickness: 1),
      listTileTheme: ListTileThemeData(
        iconColor: scheme.onSurfaceVariant,
        textColor: scheme.onSurface,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: colors.cardBackground,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        height: 70,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        indicatorColor: Colors.transparent,
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected ? scheme.primary : colors.textTertiary,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 11,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? scheme.primary : colors.textTertiary,
          );
        }),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: dark ? const Color(0xFF32373F) : null,
        contentTextStyle: TextStyle(
          color: dark ? const Color(0xFFF1F3F5) : null,
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: colors.cardBackground,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return scheme.onPrimary;
          return dark ? const Color(0xFFB8BDC7) : null;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return scheme.primary;
          return dark ? const Color(0xFF4A515C) : null;
        }),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(foregroundColor: scheme.onSurfaceVariant),
      ),
    );
  }
}

/// Theme-aware semantic colors used across CampusFind widgets.
@immutable
class AppSemanticColors extends ThemeExtension<AppSemanticColors> {
  const AppSemanticColors({
    required this.scaffoldBackground,
    required this.cardBackground,
    required this.cardBorder,
    required this.divider,
    required this.inputFill,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
    required this.shadow,
    required this.success,
    required this.onSuccess,
    required this.successContainer,
    required this.warning,
    required this.onWarning,
    required this.warningContainer,
    required this.danger,
    required this.onDanger,
    required this.dangerContainer,
    required this.info,
    required this.infoContainer,
  });

  final Color scaffoldBackground;
  final Color cardBackground;
  final Color cardBorder;
  final Color divider;
  final Color inputFill;
  final Color textPrimary;
  final Color textSecondary;
  final Color textTertiary;
  final Color shadow;
  final Color success;
  final Color onSuccess;
  final Color successContainer;
  final Color warning;
  final Color onWarning;
  final Color warningContainer;
  final Color danger;
  final Color onDanger;
  final Color dangerContainer;
  final Color info;
  final Color infoContainer;

  static const light = AppSemanticColors(
    scaffoldBackground: Color(0xFFFFFFFF),
    cardBackground: Color(0xFFFFFFFF),
    cardBorder: Color(0xFFE8E8E8),
    divider: Color(0xFFEFEFEF),
    inputFill: Color(0xFFFFFFFF),
    textPrimary: Color(0xFF1A1A1A),
    textSecondary: Color(0xFF666666),
    textTertiary: Color(0xFF999999),
    shadow: Color(0x1A000000),
    success: Color(0xFF059669),
    onSuccess: Colors.white,
    successContainer: Color(0xFFE8F7F1),
    warning: Color(0xFFB45309),
    onWarning: Colors.white,
    warningContainer: Color(0xFFFFF3E0),
    danger: Color(0xFFDC2626),
    onDanger: Colors.white,
    dangerContainer: Color(0xFFFEE2E2),
    info: Color(0xFF0E9F6E),
    infoContainer: Color(0xFFE6F6F1),
  );

  static const dark = AppSemanticColors(
    scaffoldBackground: Color(0xFF14171B),
    cardBackground: Color(0xFF1C1F24),
    cardBorder: Color(0xFF3A3F47),
    divider: Color(0xFF2F343B),
    inputFill: Color(0xFF20242A),
    textPrimary: Color(0xFFF1F3F5),
    textSecondary: Color(0xFFB8BDC7),
    textTertiary: Color(0xFF8A909A),
    shadow: Color(0x66000000),
    success: Color(0xFF34D399),
    onSuccess: Color(0xFF062016),
    successContainer: Color(0xFF16382C),
    warning: Color(0xFFFBBF24),
    onWarning: Color(0xFF2A1A00),
    warningContainer: Color(0xFF3A2E12),
    danger: Color(0xFFF87171),
    onDanger: Color(0xFF2A0B0B),
    dangerContainer: Color(0xFF3A1A1A),
    info: Color(0xFF2DD4BF),
    infoContainer: Color(0xFF163836),
  );

  @override
  AppSemanticColors copyWith({
    Color? scaffoldBackground,
    Color? cardBackground,
    Color? cardBorder,
    Color? divider,
    Color? inputFill,
    Color? textPrimary,
    Color? textSecondary,
    Color? textTertiary,
    Color? shadow,
    Color? success,
    Color? onSuccess,
    Color? successContainer,
    Color? warning,
    Color? onWarning,
    Color? warningContainer,
    Color? danger,
    Color? onDanger,
    Color? dangerContainer,
    Color? info,
    Color? infoContainer,
  }) {
    return AppSemanticColors(
      scaffoldBackground: scaffoldBackground ?? this.scaffoldBackground,
      cardBackground: cardBackground ?? this.cardBackground,
      cardBorder: cardBorder ?? this.cardBorder,
      divider: divider ?? this.divider,
      inputFill: inputFill ?? this.inputFill,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textTertiary: textTertiary ?? this.textTertiary,
      shadow: shadow ?? this.shadow,
      success: success ?? this.success,
      onSuccess: onSuccess ?? this.onSuccess,
      successContainer: successContainer ?? this.successContainer,
      warning: warning ?? this.warning,
      onWarning: onWarning ?? this.onWarning,
      warningContainer: warningContainer ?? this.warningContainer,
      danger: danger ?? this.danger,
      onDanger: onDanger ?? this.onDanger,
      dangerContainer: dangerContainer ?? this.dangerContainer,
      info: info ?? this.info,
      infoContainer: infoContainer ?? this.infoContainer,
    );
  }

  @override
  AppSemanticColors lerp(ThemeExtension<AppSemanticColors>? other, double t) {
    if (other is! AppSemanticColors) return this;
    return AppSemanticColors(
      scaffoldBackground:
          Color.lerp(scaffoldBackground, other.scaffoldBackground, t)!,
      cardBackground: Color.lerp(cardBackground, other.cardBackground, t)!,
      cardBorder: Color.lerp(cardBorder, other.cardBorder, t)!,
      divider: Color.lerp(divider, other.divider, t)!,
      inputFill: Color.lerp(inputFill, other.inputFill, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textTertiary: Color.lerp(textTertiary, other.textTertiary, t)!,
      shadow: Color.lerp(shadow, other.shadow, t)!,
      success: Color.lerp(success, other.success, t)!,
      onSuccess: Color.lerp(onSuccess, other.onSuccess, t)!,
      successContainer:
          Color.lerp(successContainer, other.successContainer, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      onWarning: Color.lerp(onWarning, other.onWarning, t)!,
      warningContainer:
          Color.lerp(warningContainer, other.warningContainer, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      onDanger: Color.lerp(onDanger, other.onDanger, t)!,
      dangerContainer: Color.lerp(dangerContainer, other.dangerContainer, t)!,
      info: Color.lerp(info, other.info, t)!,
      infoContainer: Color.lerp(infoContainer, other.infoContainer, t)!,
    );
  }
}

extension AppThemeContext on BuildContext {
  AppSemanticColors get appColors =>
      Theme.of(this).extension<AppSemanticColors>() ?? AppSemanticColors.light;
}
