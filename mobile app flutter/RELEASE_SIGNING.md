# Android Release Signing

## Keystore location

Place the release keystore at:

`android/app/elyon-release-key.jks`

After you generate it, set `storeFile=app/elyon-release-key.jks` in `android/key.properties`. The path is relative to the Android project directory (`mobile app flutter/android`).

## Local signing properties

Copy `android/key.properties.example` to `android/key.properties` and fill in the values locally:

```properties
storePassword=
keyPassword=
keyAlias=
storeFile=app/elyon-release-key.jks
```

Gradle loads `android/key.properties` for the release signing config. If that file is missing, Gradle prints a warning and uses the Android debug signing key so local release builds can still run. Such an APK is debug-signed and is not suitable for customer distribution. With the real local properties and keystore present, `flutter build apk --release` produces a release-signed APK.

## Build

Run these commands from the repository root:

```bash
cd "mobile app flutter"
flutter clean
flutter pub get
flutter build apk --release
```

Expected output:

`build/app/outputs/flutter-apk/app-release.apk`

The output is not named `app-release-unsigned.apk`. It is signed using the release key when `android/key.properties` and the keystore are present; otherwise it is debug-signed as described above.

## Security

Do not commit `android/key.properties`, keystore files (`.jks` or `.keystore`), or signing passwords to Git. Keep secure backups of the keystore and credentials.
