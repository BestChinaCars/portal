import 'package:material_ui/material_ui.dart';

/// StartScreen colours. Surface steps stay ordered for menus, sheets and the
/// raised surfaces used by settings. Bright accents always take dark ink.
abstract final class PortalPalette {
  static const page = Color(0xFF160337);
  static const panel = Color(0xFF29164E);
  static const muted = Color(0xFFD8C6FB);
  static const cyan = Color(0xFF38F3FF);
  static const magenta = Color(0xFFFF79CB);
  static const violet = Color(0xFF9254FF);
  static const lavender = Color(0xFFC299FF);
  static const divider = Color(0x4CBB85FF);
  static const brand = 'portal-connect';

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

/// Shared low-contrast surface for the status, mode and server list.
class PortalPanel extends StatelessWidget {
  const PortalPanel({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainer.withValues(alpha: 0.76),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
      clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              scheme.secondary.withValues(alpha: 0.05),
              scheme.surface.withValues(alpha: 0.22),
            ],
          ),
        ),
        child: child,
      ),
    );
  }
}
