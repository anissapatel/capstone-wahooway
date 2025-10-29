import 'package:flutter/material.dart';

typedef TaskbarTap = void Function(int index);

class Taskbar extends StatelessWidget {
  final int currentIndex;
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
