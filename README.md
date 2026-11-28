# Day Flow

Day Flow is an Android-first personal organization app built with Flutter. It brings a calendar, planner, alarms, notes, focus tools, and activity insights into one place. Its goal is to help people plan their day, remember commitments, capture information, and keep everyday tools in a single workspace.

The app supports personal routines, appointments, projects, deadlines, and day-to-day tasks. Its calendar, reminders, visual notes, and planning tools can be used together or on their own.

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

Calendars, task lists, notes, timers, and alarms are often scattered across separate apps. Day Flow combines them so people can capture tasks and events, see what is coming up, keep related notes, set reminders, focus for a chosen period, and review activity. Local caches and queues also help preserve work through temporary connection loss.

## Features

### Dashboard
See current tasks, progress, calendar, and upcoming items. Quick-stat, calendar, and upcoming-list sections can be configured in Settings. Shortcuts open a filtered planner view or create an item.

### Planner
Manage tasks, deadlines, appointments, and events with priorities, categories, estimated durations, repeat settings, notes, and checklist steps where applicable. Month, week, and day calendar views show how commitments fit together. Items can be edited, completed, postponed, or returned to the active plan. Quick create can recognize common date, time, and priority phrases in text and create an item for review.

### Notes and visual canvas
Organize boards with folders and tags, search supported board and canvas content, and sort, archive, duplicate, or edit boards. The movable canvas supports text cards, sticky notes, gallery or camera images, audio recordings, tables, timers, date countdowns, website and YouTube links, and freehand drawings. Canvas tools include selection, panning, drawing, editing, grouping, undo and redo, grid snapping, and view-only mode. Attachments can be staged locally offline and uploaded when a connection is available.

### Focus timer
Start, pause, resume, and take breaks with the Focus timer. Completed sessions can be associated with a task and reviewed in Insights.

### Alerts and alarms
Schedule local reminders and exact-time alarms for tasks, deadlines, events, and configured note countdowns. Reminder lead times are configurable. Android notification and exact-alarm permissions affect delivery; the app includes permission guidance and test actions.

### Insights
Review recorded focus time and planner progress over a recent period or custom date range. Insights includes time spent, completed items, active days, category summaries, and Notes workspace information.

### Categories, profile, and settings
- **Categories and groups:** create and color-code categories to organize items.
- **Profile:** manage account and profile details and view activity summaries.
- **Settings:** choose theme and accent, 12/24-hour time, week start, dashboard sections, default task length, reminder timing, and alarm behavior.
- **Sync and conflicts:** review pending changes and resolve records changed both locally and remotely.

### Backup and restore
Export planner, profile, and notes as a Day Flow JSON backup, then restore from a file or pasted JSON. Keep backup files private because they may contain personal details, schedules, notes, and activity history.

## How to use the app

1. Create an account or sign in.
2. Add a task, deadline, appointment, or event from Quick create or Planner. Add a schedule, priority, category, repeat rule, checklist, or alarm as needed.
3. Use the dashboard and calendar to decide what needs attention next.
4. Create a Notes board for plans, images, recordings, links, or information you want to keep together.
5. Start and save a focus session to review it later in Insights.
6. Set reminder lead times and Android alarm permissions in Alerts & Alarms.
7. Review activity in Insights. Use Settings for display preferences, sync, backup, and account options.

Authentication and cloud sync require internet. Planner edits and note operations use local caches and queues through temporary connectivity loss; queued changes sync after reconnection. Device-local notifications and timers depend on Android permissions and device settings.

## How it is implemented

### App structure and data
Day Flow is a Flutter Material application with Dashboard, Planner, Notes, Focus, and Insights navigation. Planner and profile screens share app-level data and preferences. Notes has separate board, element, and attachment repositories.

- **Supabase Auth** manages account sessions.
- **Supabase Postgres** stores profiles, planner records, and note-board data.
- **Supabase Storage** stores private note media such as images and audio; storage paths are resolved to temporary signed URLs.
- **SharedPreferences** stores preferences, local caches, pending operation queues, alarm choices, and focus state.
- Repositories combine local pending changes with fetched records and retry queued writes after connectivity returns. Sync conflicts are retained for review.

Cloud data includes profiles, tasks, deadlines, calendar events, focus records, categories, note boards, and canvas elements. Private media uses the note_assets storage bucket. User-owned records must be protected by policies scoped to the authenticated user. A connectivity watcher flushes pending profile, planner, and notes work after reconnection.

### Notifications and Android integration
NotificationService and Flutter Local Notifications schedule local reminders and alarms. flutter_timezone and timezone handle device time-zone scheduling. Android manifest entries register notification receivers and declare internet, notification, exact-alarm, camera, audio, vibration, and boot permissions used by the app.

### Animation and interaction feedback
Shared motion helpers provide page transitions, staggered entrances, and press feedback. Selected actions use haptic and system-click feedback. Custom motion respects Android's reduced-motion preference.

## Technology

| Technology | Role |
| --- | --- |
| Flutter and Dart | Android interface, navigation, state, and app logic |
| Supabase Flutter | Authentication, Postgres data, and private storage |
| SharedPreferences | Preferences, caches, and offline queues |
| Flutter Local Notifications | Device-local reminders and alarms |
| flutter_timezone and timezone | Notification scheduling in device time zone |
| intl | Date, time, and duration formatting |
| image_picker | Choose or capture note images |
| record and audioplayers | Record and play audio notes |
| share_plus, cross_file, path_provider | Export and share backup or media files |
| url_launcher and webview_flutter | Open links and embedded web content |

Package constraints are in [pubspec.yaml](pubspec.yaml); resolved versions are recorded in [pubspec.lock](pubspec.lock).

## Requirements

- Windows 10/11 64-bit (commands below use PowerShell)
- Flutter stable SDK with Dart and Flutter bin on PATH
- Android Studio with Android SDK, Platform-Tools, Build-Tools, Command-line Tools, and Android Emulator installed from SDK Manager
- An Android Virtual Device created in Device Manager, or an Android phone with USB debugging
- Android Studio's bundled JDK; Android code compiles for JVM 17
- Internet for package resolution, authentication, and cloud sync

The Dart SDK constraint is >=3.3.0 <4.0.0. Android Gradle Plugin, Kotlin Gradle Plugin, and Gradle wrapper versions are declared in the Android project files. See [Flutter Android setup](https://docs.flutter.dev/platform-integration/android/setup) for SDK and license setup.

## Run on an Android emulator

1. Install Flutter and Android Studio, then add <flutter-sdk>\bin to Windows PATH.
2. In Android Studio, install the Android SDK platform and tools through SDK Manager. Create and start an AVD in Device Manager. See [Create and manage virtual devices](https://developer.android.com/studio/run/managing-avds).
3. Open PowerShell in the project directory and run:

```powershell
$env:PUB_CACHE = "D:\PubCache"
flutter doctor
flutter doctor --android-licenses
flutter pub get
flutter analyze
flutter devices
flutter run -d emulator-5554
```

Accept Android SDK licenses when prompted. Replace emulator-5554 with the ID shown by flutter devices if needed. The emulator can also be started from Android Studio.

Compact run command after setup:

```powershell
$env:PUB_CACHE = "D:\PubCache"; flutter analyze; flutter run -d emulator-5554
```

## Build and export an APK

With the Android SDK installed and dependencies resolved, run:

```powershell
$env:PUB_CACHE = "D:\PubCache"; flutter analyze; flutter build apk --release
```

The APK is created at:

```text
build\app\outputs\flutter-apk\app-release.apk
```

See [Flutter Android deployment](https://docs.flutter.dev/deployment/android) for APK and split-ABI builds. To create one APK per supported CPU architecture:

```powershell
$env:PUB_CACHE = "D:\PubCache"; flutter build apk --release --split-per-abi
```

Split APKs are also placed in build\app\outputs\flutter-apk\.

**Signing:** The current Android Gradle configuration uses debug signing for release builds. This is suitable for local installation and evaluation. Configure a private release keystore before public distribution or Google Play upload. Never commit keystores or signing passwords. Install a built APK with flutter install or from the device's file manager.

## Supabase setup and security

The app targets the Day Flow Supabase project configured in lib/main.dart. It uses a client publishable key, which is expected in a mobile app. Enforce authorization with Supabase Row Level Security policies and private storage policies. Never put a service-role key in Flutter code or a public repository.

This repository does not include a database migration or complete Supabase provisioning script. A new Supabase project needs the tables and policies expected by the app before account creation, cloud data, sync, and media storage work. For a fork, configure its project URL and publishable key, create the matching schema and RLS policies, and set up the private note_assets bucket and access policies.

## Project layout

```text
lib/
  main.dart                 App startup, screens, planner, focus, insights, sync, alerts
  notes/
    notes_home_page.dart    Notes board browser and editor entry points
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

Generated build output, Dart tool state, local Android SDK paths, keystores, and IDE metadata are excluded by .gitignore.

## Current limitations

- Android is the maintained target; other platforms are not configured as complete runnable targets in this repository.
- New Supabase deployments need external schema, RLS, and storage setup because migrations are not included.
- Release APKs use debug signing until a release keystore is configured.
