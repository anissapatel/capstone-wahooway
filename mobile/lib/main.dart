import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'firebase_options.dart';
import 'package:device_preview/device_preview.dart';
import 'map.dart'; // defines MapScreen
import 'login_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await setup(); // Load Mapbox API key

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
  const MyApp({
    super.key,
    this.initialLoggedIn = false,
    this.firebaseConfigured = true,
  });

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      locale: DevicePreview.locale(context),
      builder: DevicePreview.appBuilder,
      debugShowCheckedModeBanner: false,
      title: 'Login Demo',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
      ),
      home: _chooseHome(),
    );
  }

  Widget _chooseHome() {
    if (!firebaseConfigured) {
      return Scaffold(
        appBar: AppBar(title: const Text('Firebase not configured')),
        body: const Padding(
          padding: EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Firebase does not appear to be configured for this project.',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              SizedBox(height: 12),
              Text('Run the FlutterFire CLI to configure Firebase:'),
              SizedBox(height: 8),
              Text('1) dart pub global activate flutterfire_cli'),
              Text('2) flutterfire configure --project "<YOUR_FIREBASE_PROJECT_ID>"'),
              SizedBox(height: 12),
              Text('This will generate lib/firebase_options.dart and platform configs.'),
            ],
          ),
        ),
      );
    }
    return initialLoggedIn ? const MapScreen() : const LoginPage();
  }
}
