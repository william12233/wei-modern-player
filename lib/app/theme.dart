/// The two settled app themes. Depends on design tokens + settings.
library;

import 'package:material_ui/material_ui.dart';

import '../settings_store.dart';
import 'design_tokens.dart';

/// App theme (both settled palettes). Top-level so the UI
/// self-check can render pages with the real theme.
ThemeData wmpTheme(AppTheme t) {
  final scheme = switch (t) {
    // 石墨柔和 (default)
    AppTheme.graphite => const ColorScheme.dark(
        primary: Color(0xFFD7E3EE),
        onPrimary: Color(0xFF14181D),
        primaryContainer: Color(0xFF46627E),
        onPrimaryContainer: Color(0xFFFFFFFF),
        secondary: Color(0xFF9FB0BE),
        secondaryContainer: Color(0xFF3A4654),
        onSecondaryContainer: Color(0xFFE8ECEF),
        surface: Color(0xFF0C0F13),
        onSurface: Color(0xFFEDF0F3),
        onSurfaceVariant: Color(0xFFB4C0CC),
        surfaceContainerLowest: Color(0xFF080A0D),
        surfaceContainerLow: Color(0xFF141920),
        surfaceContainer: Color(0xFF1D242E),
        surfaceContainerHigh: Color(0xFF28313D),
        surfaceContainerHighest: Color(0xFF333E4B),
        outline: Color(0xFF6B7A89),
        outlineVariant: Color(0xFF3D4856),
      ),
    // 影院黑金
    AppTheme.blackGold => const ColorScheme.dark(
        primary: Color(0xFFD8B36A),
        onPrimary: Color(0xFF1A1408),
        primaryContainer: Color(0xFF7A5E26),
        onPrimaryContainer: Color(0xFFFFFFFF),
        secondary: Color(0xFFC9A85C),
        secondaryContainer: Color(0xFF55431F),
        onSecondaryContainer: Color(0xFFF2EDE3),
        surface: Color(0xFF0B0A08),
        onSurface: Color(0xFFF3EEE2),
        onSurfaceVariant: Color(0xFFC6B995),
        surfaceContainerLowest: Color(0xFF080706),
        surfaceContainerLow: Color(0xFF171410),
        surfaceContainer: Color(0xFF211C14),
        surfaceContainerHigh: Color(0xFF2E2719),
        surfaceContainerHighest: Color(0xFF3D3420),
        outline: Color(0xFF8A7648),
        outlineVariant: Color(0xFF4A3F27),
      ),
  };
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    fontFamilyFallback: const ['Noto Sans TC', 'Microsoft JhengHei'],
    textTheme: TextTheme(
      titleLarge: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.2,
          color: scheme.onSurface),
      titleMedium: TextStyle(
          fontSize: 14, fontWeight: FontWeight.w600, color: scheme.onSurface),
      bodyMedium: TextStyle(fontSize: 13, color: scheme.onSurface),
      bodySmall: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
      labelLarge: TextStyle(fontSize: 13, color: scheme.onSurface),
    ),
    cardTheme: CardThemeData(
      color: scheme.surfaceContainer,
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(settingsCardRadius),
        side: BorderSide(color: scheme.outlineVariant, width: 0.7),
      ),
    ),
    iconTheme: IconThemeData(color: scheme.onSurface, size: 20),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStatePropertyAll(scheme.onSurface),
        visualDensity: VisualDensity.compact,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        ),
        textStyle: const WidgetStatePropertyAll(
            TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        ),
        textStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 13)),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: scheme.surfaceContainerHighest,
      selectedColor: scheme.primaryContainer,
      checkmarkColor: scheme.onPrimaryContainer,
      side: BorderSide(color: scheme.outlineVariant, width: 0.7),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      labelStyle: TextStyle(fontSize: 12, color: scheme.onSurface),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: scheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: scheme.outlineVariant, width: 0.7),
      ),
      textStyle: TextStyle(fontSize: 13, color: scheme.onSurface),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: scheme.primary,
      linearTrackColor: scheme.surfaceContainerHighest,
    ),
    // Big title aligns with section titles below (12 padding + 4),
    // same position on every page.
    appBarTheme: AppBarTheme(
      titleSpacing: 16,
      leadingWidth: 48,
      centerTitle: false,
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.2,
          color: scheme.onSurface),
      iconTheme: IconThemeData(color: scheme.onSurface, size: 20),
      actionsIconTheme: IconThemeData(color: scheme.onSurface, size: 20),
    ),
    // Rounded rectangles everywhere, never pills/capsules.
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(settingsInnerRadius)),
        ),
        backgroundColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected)
                ? scheme.primaryContainer
                : scheme.surfaceContainerHighest),
        foregroundColor: WidgetStatePropertyAll(scheme.onSurface),
        side: WidgetStatePropertyAll(BorderSide(color: scheme.outline)),
        visualDensity: VisualDensity.compact,
        textStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 13)),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 60,
      backgroundColor: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      indicatorColor: scheme.primaryContainer,
      indicatorShape:
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      indicatorColor: scheme.primaryContainer,
      indicatorShape:
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: scheme.primary,
      thumbColor: scheme.primary,
      inactiveTrackColor: scheme.surfaceContainerHighest,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.selected)
              ? scheme.onPrimary
              : scheme.onSurfaceVariant),
      trackColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.surfaceContainerHighest),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outlineVariant, width: 0.7),
      ),
      titleTextStyle: TextStyle(
          fontSize: 16, fontWeight: FontWeight.w700, color: scheme.onSurface),
      contentTextStyle: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant),
    listTileTheme: ListTileThemeData(
      dense: true,
      visualDensity: VisualDensity.compact,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    // No tooltips anywhere in the app.
    tooltipTheme: const TooltipThemeData(
      triggerMode: TooltipTriggerMode.manual,
      showDuration: Duration.zero,
      waitDuration: Duration(days: 365),
    ),
  );
}
