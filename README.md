Flutter set up:

1. Click this link to download Flutter
2. Extract into C:\src\
3. Add Flutter to PATH
    Open Start Menu → search for Environment Variables.
    Click Edit the system environment variables.
    In the System Properties window → bottom right → Environment Variables….
    Under System variables, find and select Path, then click Edit.
    Click New, then add:
    C:\src\flutter\bin
    Hit OK until all windows are closed.
4. Open a new PowerShell window (important, so it reloads PATH).
    Run: 
        flutter --version 
    Expected output: 
        Flutter 3.35.4 • Dart 3.9.2
    In the same PowerShell window run:
        flutter config --enable-web
        flutter doctor


Running the app:

cd into mobile:
    flutter run
