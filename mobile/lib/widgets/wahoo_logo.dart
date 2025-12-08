import 'package:flutter/material.dart';
import '../theme_controller.dart';

/// UVA WahooWay logo widget that adapts to light/dark theme.
/// Displays the white logo in dark mode and the blue logo in light mode.
/// Supports customizable height and opacity for flexible UI placement.
class WahooLogo extends StatelessWidget {
  /// Height of the logo image in logical pixels.
  /// Defaults to 40.
  final double height;
  /// Opacity level of the logo, ranging from 0.0 (transparent) to 1.0 (opaque).
  /// Defaults to 1.0 (fully opaque).
  final double opacity;

  const WahooLogo({
    super.key,
    this.height = 40,
    this.opacity = 1.0,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: ThemeController.instance.mode,
      builder: (context, mode, _) {
        return Opacity(
          opacity: opacity,
          child: Image.asset(
            mode == ThemeMode.dark ? 'assets/WahooWayWhite.png' : 'assets/WahooWayBlue.png',
            height: height,
          ),
        );
      },
    );
  }
}