import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

abstract final class KlipaColors {
  // Unified Klipa 0.10 Cinema Dark palette (shared across mobile, TV, desktop, web).
  static const ink = Color(0xFF0A0B0D);
  static const inkRaised = Color(0xFF131519);
  static const inkSurface = Color(0xFF1B1E24);
  static const inkHover = Color(0xFF242830);
  static const foreground = Color(0xFFF5F4F0);
  static const foregroundMuted = Color(0xFF9C9B96);
  static const foregroundDim = Color(0xFF8C8B86);

  /// Signature Klipa tally orange for live dots, focus rings and active accents.
  static const tally = Color(0xFFFF5B24);

  /// Darker tally fill for filled buttons/badges with white text (4.67:1 WCAG AA).
  static const tallyFill = Color(0xFFD43E0C);
  static const tallySoft = Color(0x24FF5B24);
  static const onTally = Color(0xFFFFFFFF);

  static const success = Color(0xFF3DDC97);
  static const warning = Color(0xFFFFC53D);
  static const live = tally;
  static const danger = Color(0xFFFF5A69);

  /// Behind logos that are dark marks on a clear background.
  static const logoPlate = Color(0xFFE4E3DF);

  static const border = Color(0x17FFFFFF);
  static const borderStrong = Color(0x29FFFFFF);
}

abstract final class KlipaRadius {
  static const chip = 6.0;
  static const control = 10.0;
  static const card = 16.0;
}

ThemeData buildKlipaTheme() {
  const fontFallback = <String>[
    'Segoe UI',
    'Ubuntu',
    'Cantarell',
    'Noto Sans',
    'sans-serif',
  ];
  const colorScheme = ColorScheme.dark(
    primary: KlipaColors.foreground,
    onPrimary: KlipaColors.ink,
    secondary: KlipaColors.foregroundMuted,
    onSecondary: KlipaColors.ink,
    surface: KlipaColors.ink,
    onSurface: KlipaColors.foreground,
    surfaceContainerHighest: KlipaColors.inkHover,
    outline: KlipaColors.borderStrong,
    outlineVariant: KlipaColors.border,
    secondaryContainer: KlipaColors.inkHover,
    onSecondaryContainer: KlipaColors.foreground,
    onSurfaceVariant: KlipaColors.foregroundMuted,
    error: KlipaColors.danger,
    onError: KlipaColors.onTally,
  );
  return ThemeData(
    brightness: Brightness.dark,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: KlipaColors.ink,
    fontFamily: 'Inter',
    fontFamilyFallback: fontFallback,
    dividerTheme: const DividerThemeData(
      color: KlipaColors.border,
      thickness: 1,
      space: 1,
    ),
    splashFactory: NoSplash.splashFactory,
    textTheme: const TextTheme(
      displaySmall: TextStyle(
        color: KlipaColors.foreground,
        fontSize: 26,
        height: 1.2,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
      ),
      headlineSmall: TextStyle(
        color: KlipaColors.foreground,
        fontSize: 18,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.2,
      ),
      titleMedium: TextStyle(
        color: KlipaColors.foreground,
        fontSize: 15,
        fontWeight: FontWeight.w600,
        letterSpacing: 0,
      ),
      bodyLarge: TextStyle(
        color: KlipaColors.foreground,
        fontSize: 14,
        letterSpacing: 0,
      ),
      bodyMedium: TextStyle(
        color: KlipaColors.foregroundMuted,
        fontSize: 13.5,
        height: 1.45,
        letterSpacing: 0,
      ),
      bodySmall: TextStyle(
        color: KlipaColors.foregroundDim,
        fontSize: 12.5,
        height: 1.4,
        letterSpacing: 0,
      ),
      labelLarge: TextStyle(
        fontSize: 13.5,
        fontWeight: FontWeight.w600,
        letterSpacing: 0,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: KlipaColors.inkSurface,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      hintStyle: const TextStyle(color: KlipaColors.foregroundDim),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(KlipaRadius.control),
        borderSide: const BorderSide(color: KlipaColors.borderStrong),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(KlipaRadius.control),
        borderSide: const BorderSide(color: KlipaColors.borderStrong),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(KlipaRadius.control),
        borderSide: const BorderSide(color: KlipaColors.tally, width: 1.5),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: KlipaColors.tallyFill,
        foregroundColor: KlipaColors.onTally,
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.symmetric(horizontal: 18),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(KlipaRadius.control),
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: KlipaColors.foreground,
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(KlipaRadius.control),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: KlipaColors.foreground,
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        side: const BorderSide(color: KlipaColors.borderStrong),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(KlipaRadius.control),
        ),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        foregroundColor: KlipaColors.foregroundMuted,
        selectedForegroundColor: KlipaColors.foreground,
        selectedBackgroundColor: KlipaColors.inkHover,
        side: const BorderSide(color: KlipaColors.borderStrong),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(KlipaRadius.control),
        ),
      ),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: KlipaColors.foregroundMuted,
      linearTrackColor: KlipaColors.border,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: KlipaColors.inkSurface,
      surfaceTintColor: Colors.transparent,
      elevation: 6,
      menuPadding: const EdgeInsets.symmetric(vertical: 6),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(KlipaRadius.control),
        side: const BorderSide(color: KlipaColors.borderStrong),
      ),
      labelTextStyle: const WidgetStatePropertyAll(
        TextStyle(color: KlipaColors.foreground, fontSize: 13.5),
      ),
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: const WidgetStatePropertyAll(KlipaColors.inkSurface),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(6),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(vertical: 6),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(KlipaRadius.control),
            side: const BorderSide(color: KlipaColors.borderStrong),
          ),
        ),
      ),
    ),
    menuButtonTheme: MenuButtonThemeData(
      style: MenuItemButton.styleFrom(
        foregroundColor: KlipaColors.foreground,
        iconColor: KlipaColors.foregroundMuted,
        disabledForegroundColor: KlipaColors.foregroundDim,
        minimumSize: const Size(220, 40),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        textStyle: const TextStyle(fontFamily: 'Inter', fontSize: 13.5),
        iconSize: 18,
        shape: const RoundedRectangleBorder(),
      ),
    ),
    focusColor: KlipaColors.tallySoft,
    sliderTheme: SliderThemeData(
      activeTrackColor: KlipaColors.foreground,
      inactiveTrackColor: KlipaColors.borderStrong,
      thumbColor: KlipaColors.foreground,
      overlayColor: KlipaColors.border,
      trackHeight: 3,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: KlipaColors.inkRaised,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: const TextStyle(
        fontFamily: 'Inter',
        color: KlipaColors.foreground,
        fontSize: 18,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.2,
      ),
      contentTextStyle: const TextStyle(
        fontFamily: 'Inter',
        color: KlipaColors.foregroundMuted,
        fontSize: 13.5,
        height: 1.45,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(KlipaRadius.card),
        side: const BorderSide(color: KlipaColors.borderStrong),
      ),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: KlipaColors.inkHover,
        borderRadius: BorderRadius.circular(KlipaRadius.chip),
        border: Border.all(color: KlipaColors.borderStrong),
      ),
      textStyle: const TextStyle(color: KlipaColors.foreground, fontSize: 12),
    ),
  );
}

/// Three bars that rise and fall while something loads.
class DesktopTallyLoader extends StatefulWidget {
  const DesktopTallyLoader({
    super.key,
    this.size = 20,
    this.color = KlipaColors.foregroundMuted,
  });

  final double size;
  final Color color;

  @override
  State<DesktopTallyLoader> createState() => _DesktopTallyLoaderState();
}

class _DesktopTallyLoaderState extends State<DesktopTallyLoader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );
  bool _reduced = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (_reduced) {
      _controller.stop();
    } else if (!_controller.isAnimating) {
      unawaited(_controller.repeat());
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final barW = (widget.size * 0.19).clamp(2.2, 4.5);
    final gap = (widget.size * 0.14).clamp(1.8, 4.0);
    Widget bars(double t) => SizedBox(
      width: widget.size,
      height: widget.size,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var i = 0; i < 3; i++) ...[
            if (i > 0) SizedBox(width: gap),
            Builder(
              builder: (_) {
                final wave = _reduced
                    ? (i == 1 ? 0.85 : 0.48)
                    : 0.34 +
                          0.66 *
                              (0.5 +
                                  0.5 * math.sin(t * 2 * math.pi - i * 1.05));
                return Container(
                  width: barW,
                  height: (widget.size * 0.84 * wave).clamp(barW, widget.size),
                  decoration: BoxDecoration(
                    color: widget.color.withValues(alpha: 0.45 + 0.55 * wave),
                    borderRadius: BorderRadius.circular(999),
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
    return ExcludeSemantics(
      child: _reduced
          ? bars(0)
          : AnimatedBuilder(
              animation: _controller,
              builder: (_, _) => bars(_controller.value),
            ),
    );
  }
}

/// Marks the channel that is playing. The only orange in the lists.
class LiveDot extends StatelessWidget {
  const LiveDot({super.key, this.color = KlipaColors.live});

  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 6,
    child: DecoratedBox(
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    ),
  );
}
