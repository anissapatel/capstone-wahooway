import 'package:flutter/material.dart';
import '../theme_controller.dart';

class WahooLogo extends StatelessWidget {
  final double height;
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