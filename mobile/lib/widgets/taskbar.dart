import 'package:flutter/material.dart';

/// Callback type for handling taskbar navigation taps.
/// [index] represents the selected bottom navigation bar item (0=Profile, 1=Map, 2=Alerts).
typedef TaskbarTap = void Function(int index);

/// Bottom navigation bar widget for the main app navigation.
/// Displays three main sections: Profile, Map, and Alerts.
/// The taskbar persists at the bottom of the screen and allows users to switch between screens.
class Taskbar extends StatelessWidget {
  /// Index of the currently active navigation item.
  /// 0 = Profile, 1 = Map, 2 = Alerts.
  final int currentIndex;
  /// Callback function triggered when a navigation item is tapped.
  final TaskbarTap? onTap;

  const Taskbar({super.key, this.currentIndex = 0, this.onTap});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: BottomNavigationBar(
        currentIndex: currentIndex,
        onTap: (i) => onTap?.call(i),
        items: const [
          // Profile on the left
          BottomNavigationBarItem(icon: Icon(Icons.person), label: 'Profile'),
          // Map centered
          BottomNavigationBarItem(icon: Icon(Icons.map), label: 'Map'),
          // Alerts on the right
          BottomNavigationBarItem(icon: Icon(Icons.notifications), label: 'Alerts'),
        ],
      ),
    );
  }
}
