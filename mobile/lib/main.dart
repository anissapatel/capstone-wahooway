import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'firebase_options.dart';
import 'package:device_preview/device_preview.dart';
import 'map.dart';
import 'login_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await setup(); // Load Mapbox API key
  // Initialize Firebase
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );
  // Determine initial route based on persisted login state
  final prefs = await SharedPreferences.getInstance();
  final loggedIn = prefs.getBool('loggedIn') ?? false;

  runApp(
    DevicePreview(
      enabled: true, // Set to false to disable Device Preview
      builder: (context) => MyApp(initialLoggedIn: loggedIn),
    ),
  );
}

Future<void> setup() async {
  await dotenv.load(fileName: ".env",);
  // Don't set Mapbox access token on web - the package uses
  // `bool.fromEnvironment` which isn't allowed at runtime in web builds.
  if (!kIsWeb) {
    MapboxOptions.setAccessToken(dotenv.env['MAPBOX_ACCESS_TOKEN']!);
  }
}

class MyApp extends StatelessWidget {
  final bool initialLoggedIn;
  const MyApp({super.key, this.initialLoggedIn = false});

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
      home: initialLoggedIn ? const Map() : const LoginPage(),               
    );
  }
}
