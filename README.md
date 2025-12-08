# WahooWay - Accessible Navigation for UVA
WahooWay is a campus navigation app designed to help users (especially those with mobility needs) navigate the University of Virginia campus using wheelchair-accessible paths, elevator awareness, alerts/obstacles, and real-time routing.

Users can select routing mode (wheelchair / crutches / walking), avoid steep terrain, and view user-generated accessibility alerts on campus buildings and paths.


## Team Members
1. Caitlin Fram (mvn5yd)
2. Ethan Nguyen (bga6xn)
3. Karina Yakubisin (yby5pg)
4. Anissa Patel (enr2jy)


Build/Downloads
Github Repository: https://github.com/uva-cs4971-f25/capstone-blue-3.git

Building the Mobile App:
`cd mobile; flutter build apk`

Run the App in an optimized release mode (still connected to device):
`flutter run --release`

## Installation Instructions

1. Android Studio Setup
    - Download and install **Android Studio**: https://developer.android.com/studio
    - Open Android Studio go to **Tools** and then **SDK Manager**
        - In **Android SDK**, make sure **Android SDK Platform-Tools**, **Android SDK Build-Tools**, **Android Emulator**, **NDK**, and **Android SDK Command-line Tools**, and **CMake** are all checked.
          
    **(a) Create and start an Android emulator:**
      1. Open **Device Manager** in Android Studio.
      2. Click the '+' and **Create Virtual Device**, choose Pixel 8 Pro
      3. Select **Android 14.0 ("UpsideDownCake")**
      4. After it’s created, click **Play ▶** to start the emulator.

         _You should keep the emulator running when you launch the Flutter app._

    **(b) Connect a physical Android Device via cord.**
      1. Open **Settings** on your Android device.
      2. Scroll to **About Phone**.
      3. Tap **Build Number** **7 times** until you see: "You are now a developer!"
      4. Go back to **Settings**.
      5. Open **Developer Options**.
      6. Turn on:
         -  **USB Debugging**
      7. Use a **USB cable** to connect your phone to your computer.
      8. Go to **USB Settings** in phone **Settings** and select **Transferring Files/Android Auto** and when prompted on your phone, select:
         - **Allow USB Debugging**
      9. Run the following command to verify:
      flutter devices

2. Node.js Setup
    - Install Node.js (LTS version recommended) from: https://nodejs.org/
    - Verify
      `node -v`
      `npm -v`
    - Install backend dependencies
      `cd backend; npm install`

3. Flutter Setup
    - Install Flutter by following the official instructions: https://docs.flutter.dev/get-started/install
    - Add Flutter to your system `PATH`
    - Verify your setup:
      `flutter doctor`
    - install Flutter dependencies
      `cd mobile; flutter pub get`
    - run
      `flutter run --release`


## Testing Account

Email: test@gmail.com

Password: 123456
- Or create your own account using the signup flow

## Usage Instructions
1. Create an account and login
2. Select Accessibility Mode
    - Go to Profile page from the bottom bar
    - Select a mode
3. Generate a route
    - Switch back to the map
    - Search a building on E-Way
    - Follow turn-by-turn directions
4. Favorite a route
    - Select the star icon after generating a route
    - Go into the star icon in the top right to see favorite routes
5. Submit an Alert
    - Go to alerts page
    - Add title, description, location, and date
    - Alert will appear for all users


## Key Features
- Accessibility-focused routing
- Mapbox navigation
- Firebase user authentication
- User-generated hazard alerts
- Community verification system
- Dark Mode + Light Mode
- Profile customization
- Persistent favorites
- Dynamic alert updates


## Sources Used
- Firebase docs
- Mapbox Navigation SDK
- Flutter documentation
  University Resources
- UVA ADA Accessibility Maps
- UVA Engineering E-Way accessibility mapping
  Generative AI & Tools
- ChatGPT (OpenAI)
- Github Copilot
- Cursor AI


License

Academic project for UVA CS4971 – Accessible Navigation Systems.

All rights reserved for educational use
