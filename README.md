# Day Flow

Day Flow is an Android-first personal organization app built with Flutter. Its vision is to bring a calendar, alarms, planner, and notes together in one place, with the extra tools needed to organize everyday work without switching between separate apps. Use it to schedule events, manage tasks and deadlines, create visual notes, set reminders, focus on a task, and review activity from a single workspace.

Day Flow is not limited to study planning. Its calendar, planner, alarms, notes, categories, and backup tools can support personal routines, projects, appointments, and general day-to-day planning. The goal is a flexible home for the information and actions people need to keep their day organized.

## Contents

- [What Day Flow helps with](#what-day-flow-helps-with)
- [Features](#features)
- [How to use the app](#how-to-use-the-app)
- [How it is implemented](#how-it-is-implemented)
- [Technology](#technology)
- [Requirements](#requirements)
- [Run on an Android emulator](#run-on-an-android-emulator)
- [Build and export an APK](#build-and-export-an-apk)
- [Supabase setup and security](#supabase-setup-and-security)
- [Project layout](#project-layout)
- [Current limitations](#current-limitations)

## What Day Flow helps with

Calendars, to-do lists, notes, timers, and alarms are often spread across separate apps. Day Flow brings those tools into one workflow so people can:

- Capture tasks, deadlines, and events in one planner.
- See what is coming up on a dashboard and calendar.
- Keep visual notes and related study material in boards.
- Focus for a chosen duration and record completed sessions.
- Get local reminders and alarms for scheduled work.
- Review study time and completion progress in Insights.
- Continue working offline and sync queued changes when a connection returns.

## Features

### Dashboard

The dashboard gives a quick view of the current workload, progress, calendar, and upcoming items. Quick-stat, calendar, and upcoming-list sections can be enabled or hidden in Settings. Shortcuts let you open a filtered planner view or create an item without navigating through several screens.

### Planner

The Planner brings together study tasks, assignment deadlines, and exams or other events. It supports priorities, categories, estimated durations, repeat settings, notes and checklist steps where applicable. Use the calendar in month, week, or day views to understand when work is due. Items can be opened to edit, marked complete, postponed, or returned to the active plan.

Quick create includes a text-based task entry that can recognize common date, time, and priority phrases, then creates a task for review in the planner.

### Notes and visual canvas

The Notes tab organizes boards using folders and tags. Search can find board details and supported canvas content; boards can also be sorted, archived, duplicated, or opened in the editor.

Each board has a movable canvas with these element types:

- Text cards and sticky notes
- Images from the gallery or camera
- Audio recordings and playback
- Tables
- Timers and date countdowns
- Website links and YouTube links
- Freehand drawings

Canvas controls include selection, panning, drawing, editing, grouping, undo and redo, grid snapping, and view-only mode. Image and audio attachments can be staged locally while offline and uploaded when connectivity is available.

### Focus timer

The Focus tab provides a study timer with start, pause, resume, and break controls. Completed sessions can be associated with a task and saved for later reporting in Insights.

### Alerts and alarms

Day Flow schedules local pre-task reminders and exact-time alarms for tasks, deadlines, events, and configured note countdowns. Reminder lead times are configurable. On Android, alarm behavior depends on notification and exact-alarm permissions; the app includes permission guidance and test actions.

### Insights

Insights summarizes recorded focus sessions and planner progress. Choose a recent period or a custom date range to review time spent, completed work, active study days, and time by category. It also surfaces note-workspace information alongside study data.

### Categories, profile, and settings

- **Categories & groups:** create and color-code categories used to organize work.
- **Profile:** manage account and student profile details and see study activity summaries.
- **Settings:** choose the theme and accent, 12/24-hour time, week start day, dashboard sections, default task length, reminder timing, and alarm behavior.
- **Sync & conflicts:** review pending changes and resolve records changed both locally and remotely.

### Backup and restore

The app can export planner, profile, and note data as a Day Flow JSON backup and restore from a backup file or pasted JSON. Treat backup files as private: they can contain personal profile information, schedules, notes, and study history.

## How to use the app

1. Start the app and create an account or sign in.
2. Add a task, deadline, or event from Quick create or the Planner tab. Add a schedule, priority, category, repeat rule, checklist, or alarm as needed.
3. Use the dashboard and calendar to choose what to work on next.
4. Create a Notes board for lecture notes, reference images, recordings, links, or other study material.
5. Start a focus session while studying. Save the session when finished so it can appear in Insights.
6. Set reminder lead times and Android alarm permissions in Alerts & Alarms.
7. Review progress in Insights. Use Settings for display preferences, sync, backup, and account options.

An internet connection is needed for authentication and cloud sync. Planner edits and note operations use local caches and queues so work can continue during temporary connectivity loss; queued changes sync when the app reconnects. Device-local notifications and timers still depend on Android permissions and device settings.

## How it is implemented

### App structure

The app is a Flutter Material application. Its main navigation contains Dashboard, Planner, Notes, Focus, and Insights. Planner and profile screens share the same app-level data and preferences; the Notes workspace has its own board, element, and attachment repository.

### Data and offline behavior

- **Supabase Auth** manages account sessions.
- **Supabase Postgres** stores profiles, planner records, and note-board data.
- **Supabase Storage** stores private note media such as images and audio; the app resolves storage paths to temporary signed URLs.
- **SharedPreferences** stores preferences, local caches, pending operation queues, alarm choices, and focus state.
- Repository classes apply local pending changes to fetched records, keep local copies, and retry queued writes when connectivity returns. Sync conflicts are stored for review rather than silently discarded.

The primary cloud records used by the app are `profiles`, `study_tasks`, `assignments`, `exams`, `study_sessions`, `subjects`, `note_boards`, and `note_elements`. Private media files use the `note_assets` storage bucket. User-owned records must be protected with policies that scope access to the authenticated user.

The planner and notes repositories are separate because they handle different record types and attachment workflows. Profile data has its own local cache and pending-save state. A connectivity watcher checks for reconnection and flushes pending profile, planner, and notes work.

### Notifications and Android integration

`NotificationService` uses Flutter Local Notifications to schedule local reminders and alarms. Time-zone conversion uses `flutter_timezone` and `timezone`. Android manifest entries register notification receivers and request internet, notification, exact-alarm, camera, audio, vibration, and boot permissions used by the app.

### Animation and interaction feedback

Shared motion helpers provide page transitions, staggered entrances, and press feedback. The app also uses haptic and system-click feedback for selected actions and respects Android's reduced-motion preference for custom motion.

## Technology

| Technology | Role in Day Flow |
| --- | --- |
| Flutter and Dart | Android app UI, navigation, state, and business logic |
| Supabase Flutter | Authentication, Postgres data, and private storage access |
| SharedPreferences | Local preferences, caches, and offline queues |
| Flutter Local Notifications | Device-local reminders and alarms |
| `flutter_timezone` and `timezone` | Schedule notifications using the device time zone |
| `intl` | Date, time, and duration formatting |
| `image_picker` | Choose or capture note images |
| `record` and `audioplayers` | Record and play audio notes |
| `share_plus`, `cross_file`, `path_provider` | Export and share backup/media files |
| `url_launcher` and `webview_flutter` | Open or display links and embedded web content |

Exact package constraints are listed in [`pubspec.yaml`](pubspec.yaml); [`pubspec.lock`](pubspec.lock) records the resolved dependency versions.

## Requirements

- Windows 10/11 64-bit (the commands below use PowerShell)
- Flutter stable SDK with Dart, with the Flutter `bin` directory on `PATH`
- Android Studio with the Android SDK, Android SDK Platform-Tools, Android SDK Build-Tools, Android SDK Command-line Tools, and Android Emulator installed through SDK Manager
- An Android Virtual Device (AVD) created in Android Studio Device Manager, or an Android phone with USB debugging enabled
- Android Studio's bundled JDK (the Android project compiles Java and Kotlin code for JVM 17)
- Internet access for package resolution, Supabase authentication, and cloud sync

The Dart SDK constraint in this project is `>=3.3.0 <4.0.0`. Android Gradle Plugin, Kotlin Gradle Plugin, and Gradle wrapper versions are declared in the Android project files. Flutter's Android setup guide covers the SDK components and license checks: [Set up Android development](https://docs.flutter.dev/platform-integration/android/setup).

## Run on an Android emulator

1. Install Flutter and Android Studio, then add `<flutter-sdk>\bin` to the Windows `PATH`.
2. In Android Studio, open **SDK Manager** and install the Android SDK platform and tools. In **Device Manager**, create and start an Android Virtual Device. See [Create and manage virtual devices](https://developer.android.com/studio/run/managing-avds).
3. Open PowerShell in the project folder and run:

```powershell
$env:PUB_CACHE = "D:\PubCache"
flutter doctor
flutter doctor --android-licenses
flutter pub get
flutter analyze
flutter devices
flutter run -d emulator-5554
```

Accept the Android SDK licenses when prompted. `flutter devices` lists the connected emulator IDs; replace `emulator-5554` with the ID shown on your computer if it differs. You can also start the emulator from Android Studio before running the command.

To run the same flow as a compact command sequence after setup:

```powershell
$env:PUB_CACHE = "D:\PubCache"; flutter analyze; flutter run -d emulator-5554
```

## Build and export an APK

With an Android SDK installed and dependencies resolved, run:

```powershell
$env:PUB_CACHE = "D:\PubCache"; flutter analyze; flutter build apk --release
```

The APK is written to:

```text
build\app\outputs\flutter-apk\app-release.apk
```

Flutter's Android build guide documents APK and split-ABI outputs: [Build and release an Android app](https://docs.flutter.dev/deployment/android). A single APK includes multiple ABIs and is larger. To build separate APKs for supported CPU architectures, use:

```powershell
$env:PUB_CACHE = "D:\PubCache"; flutter build apk --release --split-per-abi
```

The split APKs are also placed under `build\app\outputs\flutter-apk\`.

**Signing note:** the current Android Gradle configuration uses the debug signing configuration for release builds. This is suitable for local installation and evaluation, but configure a private release keystore and release signing configuration before distributing the app publicly or uploading it to Google Play. Never commit keystore files or signing passwords.

To install a built APK on a connected device, use `flutter install` or install `app-release.apk` directly from the device's file manager.

## Supabase setup and security

The checked-in app currently targets the Day Flow Supabase project configured in `lib/main.dart`. The app uses a client publishable key; client-side publishable keys are expected to be present in a mobile app. Authorization must be enforced by Supabase Row Level Security (RLS) policies and private storage policies. Never place a Supabase service-role key in Flutter code or a public repository.

The repository currently does **not** include a database migration or complete Supabase provisioning script. A fresh Supabase project must be configured with the tables and policies expected by the app before sign-up, cloud data, sync, and media storage will work. If you fork the app, configure your own project URL and publishable key, create the matching database schema and RLS policies, and set up the private `note_assets` storage bucket and its access policies.

## Project layout

```text
lib/
  main.dart                 App startup, screens, planner, focus, insights, sync, alerts
  notes/
    notes_home_page.dart    Notes board browser and board editor entry points
    notes_canvas_page.dart  Interactive visual canvas
    notes_elements.dart     Canvas element editors and renderers
    notes_models.dart       Note models, animation, and feedback helpers
    notes_repository.dart   Notes cache, sync queue, and media storage
    notes_sheets.dart       Shared note sheets and properties panels
android/                    Android activity, manifest, Gradle configuration, launcher assets
pubspec.yaml                Flutter and Dart dependencies
pubspec.lock                Resolved Dart dependency versions
analysis_options.yaml       Dart analyzer and lint configuration
```

Generated build output, Dart tool state, local Android SDK paths, keystores, and IDE metadata are excluded by `.gitignore`.

## Current limitations

- Android is the maintained target; other platforms have not been set up as complete runnable targets in this repository.
- New Supabase deployments need external schema, RLS, and storage setup because migrations are not included here.
- Release APKs use debug signing until a release keystore is configured.
