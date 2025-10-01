import 'package:flutter/material.dart';
import 'package:device_preview/device_preview.dart';
import 'login_page.dart';

void main() {
  runApp(
    DevicePreview(
      enabled: true, // Set to false to disable Device Preview
      builder: (context) => const MyApp(),
    ),
  );
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      locale: DevicePreview.locale(context), // For Device Preview
      builder: DevicePreview.appBuilder,     // For Device Preview
      debugShowCheckedModeBanner: false,     // Remove debug banner
      title: 'Login Demo',
      theme: ThemeData(
        primarySwatch: Colors.blue,          // App theme
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
      ),
      home: const LoginPage(),               // Start with LoginPage
    );
  }
}
