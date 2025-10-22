Firebase + Mapbox Setup (for teammates)

Follow these steps after pulling main to run the app and use Firebase Auth/Firestore without errors.

0) Prereqs

Flutter: recent stable (flutter --version)

Android Studio: with SDKs & tools (next section)

Node.js: v22.x (or >=20) for the Firebase CLI

Java: comes with Android Studio; ensure Gradle builds work (gradlew -v inside android/)

1) Android SDKs & Build Tools

In Android Studio → Settings → Appearance & Behavior → System Settings → Android SDK:

SDK Platforms: check Android 16 (API 36) (plus Google Play system image if using emulator).
It’s fine to also have API 34/35 installed.

SDK Tools: ensure Android SDK Build-Tools 36.x is installed.

If you see an AGP warning about compileSdk = 36, it’s just a warning with our current AGP. You can silence it by adding this to android/gradle.properties:

android.suppressUnsupportedCompileSdk=36

2) Node.js + Firebase CLI

If you don’t already have Node 20+:

Option A — nvm-windows (recommended)
# Install nvm-windows from: https://github.com/coreybutler/nvm-windows/releases
nvm install 22
nvm use 22
node -v       # should show v22.x
npm -v

Install the Firebase CLI
npm install -g firebase-tools
firebase --version
firebase login

3) Flutter deps

From project root:

flutter pub get


If any Firebase packages are missing locally:

flutter pub add firebase_core firebase_auth cloud_firestore

4) Build & Run

The normal flow (now that the project is fixed):

flutter clean    
flutter pub get
flutter run


If Flutter ever complains it can’t find an APK, do a manual build once:

cd android
.\gradlew.bat :app:packageDebug
cd ..
flutter run