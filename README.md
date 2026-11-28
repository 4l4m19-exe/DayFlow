# Dayflow

Dayflow is a Flutter study planner for Android, with Supabase-backed accounts and data.

## Requirements

- Flutter SDK (stable) and Dart, with Flutter's `bin` directory on `PATH`
- Android Studio with an Android SDK and an emulator or Android device

## Run

```sh
flutter pub get
flutter run
```

Open an emulator in Android Studio first, or connect an Android device with USB debugging enabled. `pubspec.lock` is included so dependency versions stay consistent.

## Supabase

The app is configured to use the Dayflow Supabase project with a client publishable key. That key is intended for client apps; never put a Supabase service-role key in the Flutter app or this repository. Database access should be protected by the project's row-level security policies.

The SQL migration under `supabase/migrations` documents the database setup. Apply it only when setting up a matching Supabase project.

## Repository contents

The repository keeps the Flutter app source, dependency manifests, Android build configuration and required launcher assets. Generated build output, local SDK paths, Android Studio/IDE metadata, and machine-specific files are excluded by `.gitignore`.
