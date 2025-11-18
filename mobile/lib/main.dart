import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'firebase_options.dart';
import 'package:device_preview/device_preview.dart';
import 'map.dart'; // defines MapScreen
import 'theme_controller.dart';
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
  await prefs.setBool('loggedIn', false);
  final loggedIn = prefs.getBool('loggedIn') ?? false;

  runApp(
    DevicePreview(
      enabled: false,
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
    const uvaBlue = Color(0xFF232D4B); // UVA Blue
    const uvaBlue25 = Color(0xFFC8CBD2); // UVA Blue 25%
    const uvaOrange = Color(0xFFE57200); // UVA Orange
    const uvaOrange25 = Color(0xFFF9DCBF); // UVA Orange 25%

    final scheme = ColorScheme.fromSeed(seedColor: uvaBlue).copyWith(
      secondary: uvaOrange,
      primary: uvaBlue,
      onPrimary: Colors.white,
      onSecondary: Colors.white,
    );

    return ValueListenableBuilder<ThemeMode>(
      valueListenable: ThemeController.instance.mode,
      builder: (context, themeMode, _) {
        return MaterialApp(
          locale: DevicePreview.locale(context),
          builder: DevicePreview.appBuilder,
          debugShowCheckedModeBanner: false,
          title: 'WahooWay',
          theme: ThemeData(
        colorScheme: scheme,
        useMaterial3: true,
        brightness: Brightness.light,
        appBarTheme: AppBarTheme(
          backgroundColor: Colors.white,
          foregroundColor: uvaBlue,
          elevation: 1,
          iconTheme: const IconThemeData(color: uvaBlue),
          titleTextStyle: const TextStyle(color: uvaBlue, fontSize: 20, fontWeight: FontWeight.w600),
        ),
        bottomNavigationBarTheme: BottomNavigationBarThemeData(
          backgroundColor: Colors.white,
          selectedItemColor: uvaOrange,
          unselectedItemColor: uvaBlue25,
        ),
        floatingActionButtonTheme: FloatingActionButtonThemeData(
          backgroundColor: uvaOrange,
          foregroundColor: Colors.white,
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: uvaBlue,
            foregroundColor: Colors.white,
          ),
        ),
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.dark(
          primary: uvaOrange,
          secondary: uvaBlue,
          surface: const Color(0xFF121212),
          background: const Color(0xFF121212),
        ),
        useMaterial3: true,
        brightness: Brightness.dark,
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF121212),
          foregroundColor: Colors.white,
          elevation: 1,
          iconTheme: IconThemeData(color: Colors.white),
          titleTextStyle: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w600),
        ),
        bottomNavigationBarTheme: BottomNavigationBarThemeData(
          backgroundColor: const Color(0xFF121212),
          selectedItemColor: uvaOrange,
          unselectedItemColor: Colors.white70,
        ),
        floatingActionButtonTheme: FloatingActionButtonThemeData(
          backgroundColor: uvaOrange,
          foregroundColor: Colors.white,
        ),
      ),
          themeMode: themeMode,
          home: _chooseHome(),
        );
      },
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
