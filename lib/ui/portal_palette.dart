import 'package:material_ui/material_ui.dart';

/// Portal Space colours. Surface steps stay ordered for menus, sheets and the
/// raised surfaces used by settings. Bright accents always take dark ink.
abstract final class PortalPalette {
  // Space dashboard only. Choose 1..5 at build time; no runtime configuration.
  static const styles = [
    (
      sky: 0xFF100933,
      haze: 0xFF291665,
      panel: 0xFF21194B,
      active: 0xFF39338C,
      ice: 0xFF9BBFFF,
      cable: 0xFF563EB2,
    ),
    (
      sky: 0xFF080B29,
      haze: 0xFF1E1656,
      panel: 0xFF151B43,
      active: 0xFF253F99,
      ice: 0xFF65DAFF,
      cable: 0xFF5040AF,
    ),
    (
      sky: 0xFF13082F,
      haze: 0xFF341574,
      panel: 0xFF271855,
      active: 0xFF532DAC,
      ice: 0xFFCEADFF,
      cable: 0xFF754AD6,
    ),
    (
      sky: 0xFF080F33,
      haze: 0xFF152A66,
      panel: 0xFF122453,
      active: 0xFF214BA5,
      ice: 0xFF93C9FF,
      cable: 0xFF6559DE,
    ),
    (
      sky: 0xFF080520,
      haze: 0xFF20104A,
      panel: 0xFF161036,
      active: 0xFF332569,
      ice: 0xFF87F1FF,
      cable: 0xFF49328E,
    ),
  ];
  static const variant = int.fromEnvironment('PORTAL_WALL', defaultValue: 2);
  static final wall = styles[variant >= 1 && variant <= 5 ? variant - 1 : 1];
  static ColorScheme dashboardScheme(int index) {
    final s = styles[index];
    final base = Color(s.sky),
        panelColor = Color(s.panel),
        accent = Color(s.ice);
    return dark.copyWith(
      surface: base,
      surfaceDim: base,
      surfaceContainerLowest: base,
      surfaceContainerLow: Color.lerp(base, panelColor, .62),
      surfaceContainer: panelColor,
      surfaceContainerHigh: Color.lerp(panelColor, accent, .085),
      surfaceContainerHighest: Color.lerp(panelColor, accent, .16),
      surfaceBright: Color.lerp(panelColor, accent, .22),
      primary: accent,
      onPrimary: base,
      primaryContainer: Color(s.active),
      onPrimaryContainer: const Color(0xFFE7EEFF),
      onSurfaceVariant: const Color(0xFFC4C9F5),
      outlineVariant: Color.lerp(panelColor, accent, .29),
      surfaceTint: accent,
      tertiary: const Color(0xFFA8A4FF),
    );
  }

  static final dashboard = dashboardScheme(styles.indexOf(wall));
  static const page = Color(0xFF160337);
  static const panel = Color(0xFF29164E);
  static const muted = Color(0xFFD8C6FB);
  static const cyan = Color(0xFF38F3FF);
  static const magenta = Color(0xFFFF79CB);
  static const violet = Color(0xFF9254FF);
  static const lavender = Color(0xFFC299FF);
  static const divider = Color(0x4CBB85FF);
  static const brand = 'portal-connect';
  static const readoutShadows = [
    Shadow(blurRadius: 4, color: Color(0xff00143d)),
  ];

  // Use darker ink for the same accents on light settings pages.
  static final light = ColorScheme.fromSeed(seedColor: violet).copyWith(
    primary: const Color(0xff006673),
    onPrimary: Colors.white,
    primaryContainer: const Color(0xff98f1ff),
    onPrimaryContainer: const Color(0xff00272e),
    secondary: const Color(0xff6633ab),
    tertiary: const Color(0xff932264),
    surfaceTint: const Color(0xff006673),
  );

  static final dark =
      ColorScheme.fromSeed(
        seedColor: violet,
        brightness: Brightness.dark,
      ).copyWith(
        surface: page,
        surfaceDim: page,
        surfaceContainerLowest: const Color(0xff100127),
        surfaceContainerLow: const Color(0xff201040),
        surfaceContainer: panel,
        surfaceContainerHigh: const Color(0xff382262),
        surfaceContainerHighest: const Color(0xff483071),
        surfaceBright: const Color(0xff513678),
        onSurface: Colors.white,
        onSurfaceVariant: muted,
        primary: cyan,
        onPrimary: const Color(0xff00272E),
        primaryContainer: const Color(0xff144E65),
        onPrimaryContainer: const Color(0xffC6FAFF),
        surfaceTint: cyan,
        secondary: lavender,
        onSecondary: page,
        secondaryContainer: const Color(0xff563492),
        onSecondaryContainer: Colors.white,
        tertiary: magenta,
        onTertiary: const Color(0xff43002E),
        outline: const Color(0xffAB91CB),
        outlineVariant: const Color(0xff614385),
      );
}
