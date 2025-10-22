# Firebase setup (FlutterFire) for this project

This project uses Firebase Authentication. To complete the Firebase integration you must configure the project locally using the FlutterFire CLI. Follow these steps on your development machine:

1) Install the FlutterFire CLI (if not already installed):

```powershell
dart pub global activate flutterfire_cli
```

Make sure that the `dart pub global` bin directory is on your PATH. On Windows that's typically `%USERPROFILE%\.pub-cache\bin`.

2) Run the configuration step (replace with your Firebase project id):

```powershell
flutterfire configure --project "<YOUR_FIREBASE_PROJECT_ID>"
```

This will:
- Generate `lib/firebase_options.dart` with platform-specific FirebaseOptions.
- Add platform configuration files:
  - Android: `android/app/google-services.json`
  - iOS: `ios/Runner/GoogleService-Info.plist`
- Suggest any minor Gradle/manifest changes required.

3) Run package get and verify:

```powershell
flutter pub get
flutter analyze
```

4) Run the app and test signup/login flows:

```powershell
flutter run
```

Notes:
- The repo currently contains a placeholder `lib/firebase_options.dart`. Replace it by running the FlutterFire CLI as shown above.
- After successful configuration, the app will use Firebase Auth for signup/login. The project also keeps a `loggedIn` SharedPreferences boolean for the initial route selection; you can remove that in favor of checking `FirebaseAuth.instance.currentUser` if you prefer.

If you want, I can then:
- Remove the placeholder `lib/firebase_options.dart` and commit the generated file once you paste it here.
- Replace the SharedPreferences-based initial route check with a `FirebaseAuth`-based auto-login.

Tell me when you've run `flutterfire configure` and `flutter pub get`, and I'll run `flutter analyze` and test flows in the workspace.
