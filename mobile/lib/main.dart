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
  bool firebaseConfigured = true;
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
  } catch (e, st) {
    firebaseConfigured = false;
    print('⚠️ Firebase initialization failed: $e');
    print(st);
  }

  // Determine initial route
  final prefs = await SharedPreferences.getInstance();
  final loggedIn = prefs.getBool('loggedIn') ?? false;

  runApp(
    DevicePreview(
      enabled: true,
      builder: (context) => MyApp(
        initialLoggedIn: loggedIn,
        firebaseConfigured: firebaseConfigured,
      ),
    ),
  );
}

Future<void> setup() async {
  await dotenv.load(fileName: ".env");
  if (!kIsWeb) {
    MapboxOptions.setAccessToken(dotenv.env['MAPBOX_ACCESS_TOKEN']!);
  }
}


class MyApp extends StatelessWidget {
  final bool initialLoggedIn;
  final bool firebaseConfigured;
  const MyApp({super.key, this.initialLoggedIn = false, this.firebaseConfigured = true});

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
      home: _chooseHome(),
    );
  }

  Widget _chooseHome() {
    if (!firebaseConfigured) {
      // Show a simple screen with instructions for generating firebase_options.dart
      return Scaffold(
        appBar: AppBar(title: const Text('Firebase not configured')),
        body: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: const [
              Text('Firebase does not appear to be configured for this project.', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              SizedBox(height: 12),
              Text('Run the FlutterFire CLI to configure Firebase for this project:'),
              SizedBox(height: 8),
              Text('1) dart pub global activate flutterfire_cli'),
              Text('2) flutterfire configure --project "<YOUR_FIREBASE_PROJECT_ID>"'),
              SizedBox(height: 12),
              Text('This will generate lib/firebase_options.dart and add platform config files (google-services.json / GoogleService-Info.plist).'),
            ],
          ),
        ),
      );
    }

    return initialLoggedIn ? const Map() : const LoginPage();
  }
}
