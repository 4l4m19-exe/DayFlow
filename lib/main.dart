import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'notes/notes_canvas_page.dart';
import 'notes/notes_home_page.dart';
import 'notes/notes_models.dart';
import 'notes/notes_repository.dart';

const appName = 'Day Flow';

void showAutoDismissSnackBar(
  BuildContext context,
  String message, {
  SnackBarAction? action,
  Duration duration = const Duration(seconds: 3),
}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger.clearSnackBars();
  final controller = messenger.showSnackBar(
    SnackBar(
      content: Text(message),
      action: action,
      duration: duration,
    ),
  );
  Future<void>.delayed(duration, () {
    try {
      controller.close();
    } catch (_) {}
  });
}

final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

@pragma('vm:entry-point')
Future<void> notificationTapBackground(NotificationResponse response) async {
  try {
    final payload = response.payload;
    if (payload == null || payload.isEmpty) return;
    final decoded = jsonDecode(payload);
    if (decoded is Map && decoded['stage'] == 'alarm') {
      final key = '${decoded['type'] ?? 'Task'}:${decoded['id'] ?? ''}:${decoded['when'] ?? ''}';
      final prefs = await SharedPreferences.getInstance();
      final list = (prefs.getStringList('dayflow_dismissed_alarms_v1') ?? <String>[]).toSet()..add(key);
      await prefs.setStringList('dayflow_dismissed_alarms_v1', list.take(200).toList());
    }
  } catch (_) {}
}

class AppPalette {
  final Color bg, panel, panel2, accent, mint, orange;
  final bool isLight;
  const AppPalette({
    required this.bg,
    required this.panel,
    required this.panel2,
    required this.accent,
    required this.mint,
    required this.orange,
    this.isLight = false,
  });
  Color get foreground => isLight ? const Color(0xFF121826) : const Color(0xFFF6F8FF);
  Color get muted => isLight ? const Color(0xFF526075) : const Color(0xFFA8B3C9);
  Color get subtle => isLight ? const Color(0xFF7B879B) : const Color(0xFF7E89A3);
  Color get outline => isLight ? const Color(0xFFE3E8F2) : Colors.white.withValues(alpha: .08);
  Color get cardShadow => isLight ? const Color(0xFF121826).withValues(alpha: .05) : Colors.black.withValues(alpha: .28);
}

class AppPreferences {
  static const _themeKey = 'studyflow_theme_preset';
  static const _remindersKey = 'studyflow_reminders_enabled';
  static const _offsetsKey = 'studyflow_reminder_offsets';
  static const _preMinutesKey = 'dayflow_pre_reminder_minutes_v2';
  static const _alarmEnabledKey = 'dayflow_exact_alarm_enabled';
  static const _reviewedKey = 'studyflow_reviewed_reminders';
  static const _focusPrefix = 'studyflow_focus_';
  static const _timeFormatKey = 'dayflow_use_24_hour_time';
  static const _weekStartKey = 'dayflow_week_starts_monday';
  static const _defaultMinutesKey = 'dayflow_default_task_minutes';
  static const _accentKey = 'dayflow_custom_accent';
  static const _showWorkspaceKey = 'dayflow_show_workspace_dashboard';
  static const _showCalendarKey = 'dayflow_show_calendar_dashboard';
  static const _showComingUpKey = 'dayflow_show_coming_up_dashboard';

  static const availablePreMinutes = <int>[5, 15, 30, 60, 360, 1440];

  static final revision = ValueNotifier<int>(0);
  static String themeName = 'Violet Night';
  static bool use24HourTime = false;
  static bool weekStartsMonday = true;
  static bool showWorkspaceTilesOnDashboard = true;
  static bool showCalendarOnDashboard = true;
  static bool showComingUpOnDashboard = true;
  static int defaultTaskMinutes = 25;
  static int? _customAccentColor;
  static SharedPreferences? _store;

  static const palettes = <String, AppPalette>{
    'Violet Night': AppPalette(
      bg: Color(0xFF0A0D18),
      panel: Color(0xFF131829),
      panel2: Color(0xFF1C233B),
      accent: Color(0xFF8E7CFF),
      mint: Color(0xFF3EE6C5),
      orange: Color(0xFFFFB86C),
    ),
    'Midnight': AppPalette(
      bg: Color(0xFF05060A),
      panel: Color(0xFF10121B),
      panel2: Color(0xFF1A1E2D),
      accent: Color(0xFFA794FF),
      mint: Color(0xFF5AE8CC),
      orange: Color(0xFFFFBD6B),
    ),
    'Forest Night': AppPalette(
      bg: Color(0xFF081212),
      panel: Color(0xFF10201F),
      panel2: Color(0xFF18302E),
      accent: Color(0xFF56D9BE),
      mint: Color(0xFF93E8B2),
      orange: Color(0xFFFFCA78),
    ),
    'Cloud White': AppPalette(
      bg: Color(0xFFF3F6FB),
      panel: Color(0xFFFFFFFF),
      panel2: Color(0xFFEAEFF8),
      accent: Color(0xFF5B4CE6),
      mint: Color(0xFF0F9D84),
      orange: Color(0xFFD97706),
      isLight: true,
    ),
    'White': AppPalette(
      bg: Color(0xFFFAFBFD),
      panel: Color(0xFFFFFFFF),
      panel2: Color(0xFFF1F4F9),
      accent: Color(0xFF2B59D9),
      mint: Color(0xFF0A8F7A),
      orange: Color(0xFFC26408),
      isLight: true,
    ),
    'System': AppPalette(
      bg: Color(0xFF0A0D18),
      panel: Color(0xFF131829),
      panel2: Color(0xFF1C233B),
      accent: Color(0xFF8E7CFF),
      mint: Color(0xFF3EE6C5),
      orange: Color(0xFFFFB86C),
    ),
  };

  static AppPalette paletteFor(String name) {
    if (name == 'System') {
      final light = WidgetsBinding.instance.platformDispatcher.platformBrightness == Brightness.light;
      return palettes[light ? 'Cloud White' : 'Violet Night']!;
    }
    return palettes[name] ?? palettes['Violet Night']!;
  }

  static AppPalette get basePalette => paletteFor(themeName);
  static bool get hasCustomAccent => _customAccentColor != null;

  static AppPalette get palette {
    final base = basePalette;
    final custom = _customAccentColor;
    if (custom == null) return base;
    return AppPalette(
      bg: base.bg,
      panel: base.panel,
      panel2: base.panel2,
      accent: Color(custom),
      mint: base.mint,
      orange: base.orange,
      isLight: base.isLight,
    );
  }

  static int get accentColorValue => _customAccentColor ?? basePalette.accent.toARGB32();

  static Future<void> load() async {
    _store = await SharedPreferences.getInstance();
    themeName = _store!.getString(_themeKey) ?? 'Violet Night';
    if (!palettes.containsKey(themeName)) themeName = 'Violet Night';
    use24HourTime = _store!.getBool(_timeFormatKey) ?? false;
    weekStartsMonday = _store!.getBool(_weekStartKey) ?? true;
    showWorkspaceTilesOnDashboard = _store!.getBool(_showWorkspaceKey) ?? true;
    showCalendarOnDashboard = _store!.getBool(_showCalendarKey) ?? true;
    showComingUpOnDashboard = _store!.getBool(_showComingUpKey) ?? true;
    defaultTaskMinutes = (_store!.getInt(_defaultMinutesKey) ?? 25).clamp(10, 240).toInt();
    _customAccentColor = _store!.getInt(_accentKey);
  }

  static Future<void> setAccentColor(int value) async {
    _customAccentColor = value;
    await (_store ??= await SharedPreferences.getInstance()).setInt(_accentKey, value);
    revision.value++;
  }

  static Future<void> clearAccentColor() async {
    _customAccentColor = null;
    await (_store ??= await SharedPreferences.getInstance()).remove(_accentKey);
    revision.value++;
  }

  static Future<void> setTimeFormat24h(bool value) async {
    use24HourTime = value;
    await (_store ??= await SharedPreferences.getInstance()).setBool(_timeFormatKey, value);
    revision.value++;
  }

  static Future<void> setWeekStartsMonday(bool value) async {
    weekStartsMonday = value;
    await (_store ??= await SharedPreferences.getInstance()).setBool(_weekStartKey, value);
    revision.value++;
  }

  static Future<void> setDashboardSection(String section, bool visible) async {
    final store = _store ??= await SharedPreferences.getInstance();
    switch (section) {
      case 'workspace':
        showWorkspaceTilesOnDashboard = visible;
        await store.setBool(_showWorkspaceKey, visible);
        break;
      case 'calendar':
        showCalendarOnDashboard = visible;
        await store.setBool(_showCalendarKey, visible);
        break;
      case 'coming_up':
        showComingUpOnDashboard = visible;
        await store.setBool(_showComingUpKey, visible);
        break;
      default:
        return;
    }
    revision.value++;
  }

  static Future<void> setDefaultTaskMinutes(int value) async {
    defaultTaskMinutes = value.clamp(10, 240).toInt();
    await (_store ??= await SharedPreferences.getInstance()).setInt(_defaultMinutesKey, defaultTaskMinutes);
    revision.value++;
  }

  static Future<void> setTheme(String value) async {
    if (!palettes.containsKey(value)) return;
    themeName = value;
    await (_store ??= await SharedPreferences.getInstance()).setString(_themeKey, value);
    revision.value++;
  }

  static Future<bool> remindersEnabled() async =>
      (_store ??= await SharedPreferences.getInstance()).getBool(_remindersKey) ?? true;

  static Future<void> setRemindersEnabled(bool value) async {
    final store = _store ??= await SharedPreferences.getInstance();
    await store.setBool(_remindersKey, value);
  }

  static Future<bool> alarmEnabled() async =>
      (_store ??= await SharedPreferences.getInstance()).getBool(_alarmEnabledKey) ?? true;

  static Future<void> setAlarmEnabled(bool value) async {
    final store = _store ??= await SharedPreferences.getInstance();
    await store.setBool(_alarmEnabledKey, value);
  }

  static Future<List<int>> preReminderMinutes() async {
    final store = _store ??= await SharedPreferences.getInstance();
    final saved = store.getStringList(_preMinutesKey);
    if (saved != null) {
      final parsed = saved
          .map((v) => int.tryParse(v))
          .whereType<int>()
          .where((v) => availablePreMinutes.contains(v))
          .toSet()
          .toList()
        ..sort((a, b) => b.compareTo(a));
      return parsed.isEmpty ? <int>[15, 60] : parsed;
    }
    // Migrate from legacy hour-only offsets while adding a practical 15-min alert
    final legacyHours = store.getStringList(_offsetsKey);
    if (legacyHours != null && legacyHours.isNotEmpty) {
      final migrated = <int>{15};
      for (final raw in legacyHours) {
        final h = int.tryParse(raw);
        if (h != null && availablePreMinutes.contains(h * 60)) migrated.add(h * 60);
      }
      final list = migrated.toList()..sort((a, b) => b.compareTo(a));
      return list;
    }
    return <int>[1440, 60, 15];
  }

  static Future<void> setPreReminderMinutes(Iterable<int> values) async {
    final store = _store ??= await SharedPreferences.getInstance();
    final cleaned = values.toSet().where((v) => availablePreMinutes.contains(v)).map((v) => '$v').toList();
    await store.setStringList(_preMinutesKey, cleaned.isEmpty ? ['15'] : cleaned);
  }

  static String formatOffsetLabel(int minutes) {
    if (minutes >= 60) {
      final hours = minutes ~/ 60;
      return '$hours hr${hours == 1 ? '' : 's'} before';
    }
    return '$minutes min before';
  }

  static String _reviewedKeyForCurrentUser() => '${_reviewedKey}_${currentUid() ?? 'guest'}';

  static Future<Set<String>> reviewedReminders() async =>
      ((_store ??= await SharedPreferences.getInstance()).getStringList(_reviewedKeyForCurrentUser()) ?? <String>[]).toSet();

  static Future<void> markReminderReviewed(String id) async {
    final store = _store ??= await SharedPreferences.getInstance();
    final key = _reviewedKeyForCurrentUser();
    final values = (store.getStringList(key) ?? <String>[]).toSet()..add(id);
    await store.setStringList(key, values.toList());
  }

  static Future<void> saveFocusState(Map<String, dynamic> state) async {
    final store = _store ??= await SharedPreferences.getInstance();
    await store.setString('$_focusPrefix${currentUid() ?? 'guest'}', jsonEncode(state));
  }

  static Future<Map<String, dynamic>?> readFocusState() async {
    final value = (_store ??= await SharedPreferences.getInstance()).getString('$_focusPrefix${currentUid() ?? 'guest'}');
    if (value == null) return null;
    try {
      return Map<String, dynamic>.from(jsonDecode(value) as Map);
    } catch (_) {
      return null;
    }
  }

  static Future<void> clearFocusState() async {
    final store = _store ??= await SharedPreferences.getInstance();
    await store.remove('$_focusPrefix${currentUid() ?? 'guest'}');
  }

  static const _itemAlarmsPrefix = 'dayflow_item_alarms_v1_';
  static const _dismissedAlarmsKey = 'dayflow_dismissed_alarms_v1';
  static const _scheduledAlarmsKey = 'dayflow_scheduled_alarms_v1';
  static Set<String> _itemAlarmCache = <String>{};

  static String _itemAlarmStoreKey() => '$_itemAlarmsPrefix${currentUid() ?? 'guest'}';
  static String itemAlarmKey(String type, String id) => '$type:$id';

  static Future<Set<String>> loadItemAlarms() async {
    final store = _store ??= await SharedPreferences.getInstance();
    _itemAlarmCache = (store.getStringList(_itemAlarmStoreKey()) ?? <String>[]).toSet();
    return _itemAlarmCache;
  }

  static bool isItemAlarmEnabledSync(String type, String id) =>
      _itemAlarmCache.contains(itemAlarmKey(type, id));

  static Future<bool> isItemAlarmEnabled(String type, String id) async {
    final set = await loadItemAlarms();
    return set.contains(itemAlarmKey(type, id));
  }

  static Future<void> setItemAlarmEnabled(String type, String id, bool enabled) async {
    final store = _store ??= await SharedPreferences.getInstance();
    final set = (store.getStringList(_itemAlarmStoreKey()) ?? <String>[]).toSet();
    final key = itemAlarmKey(type, id);
    if (enabled) {
      set.add(key);
    } else {
      set.remove(key);
    }
    _itemAlarmCache = set;
    await store.setStringList(_itemAlarmStoreKey(), set.toList());
  }

  static Future<Set<String>> dismissedAlarms() async {
    final store = _store ??= await SharedPreferences.getInstance();
    await store.reload();
    return (store.getStringList(_dismissedAlarmsKey) ?? <String>[]).toSet();
  }

  static Future<void> markAlarmDismissed(String key) async {
    final store = _store ??= await SharedPreferences.getInstance();
    final set = (store.getStringList(_dismissedAlarmsKey) ?? <String>[]).toSet()..add(key);
    final trimmed = set.length > 200 ? set.skip(set.length - 200).toList() : set.toList();
    await store.setStringList(_dismissedAlarmsKey, trimmed);
  }

  static Future<void> saveScheduledAlarms(List<Map<String, dynamic>> items) async {
    final store = _store ??= await SharedPreferences.getInstance();
    await store.setString(_scheduledAlarmsKey, jsonEncode(items));
  }

  static Future<List<Map<String, dynamic>>> loadScheduledAlarms() async {
    final store = _store ??= await SharedPreferences.getInstance();
    final raw = store.getString(_scheduledAlarmsKey);
    if (raw == null || raw.isEmpty) return <Map<String, dynamic>>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
      }
    } catch (_) {}
    return <Map<String, dynamic>>[];
  }
}

Color get bg => AppPreferences.palette.bg;
Color get panel => AppPreferences.palette.panel;
Color get panel2 => AppPreferences.palette.panel2;
Color get accent => AppPreferences.palette.accent;
Color get mint => AppPreferences.palette.mint;
Color get orange => AppPreferences.palette.orange;
Color get foreground => AppPreferences.palette.foreground;
Color get mutedText => AppPreferences.palette.muted;
Color get subtleText => AppPreferences.palette.subtle;
Color get outlineColor => AppPreferences.palette.outline;
Color onColor(Color c) => c.computeLuminance() > 0.44 ? const Color(0xFF0A0D18) : Colors.white;
Color get onAccent => onColor(accent);
Color get dangerColor => AppPreferences.palette.isLight ? const Color(0xFFDC2626) : const Color(0xFFFF7A85);
Color get onDanger => onColor(dangerColor);
Color get emphasisPanel => Color.lerp(panel, mint, AppPreferences.palette.isLight ? .14 : .18)!;
Color get emphasisForeground => AppPreferences.palette.isLight ? Color.lerp(mint, const Color(0xFF0A0D18), .35)! : Colors.white;
Color get warningPanel => Color.lerp(panel, orange, AppPreferences.palette.isLight ? .14 : .18)!;
Color get warningForeground => AppPreferences.palette.isLight ? Color.lerp(orange, const Color(0xFF0A0D18), .38)! : Colors.white;

List<Color> get heroGradient {
  final p = AppPreferences.palette;
  if (p.isLight) {
    return [
      Color.lerp(p.panel, p.accent, .14)!,
      Color.lerp(p.panel, p.panel2, .65)!,
      Color.lerp(p.panel, p.mint, .14)!,
    ];
  }
  return [
    Color.lerp(p.panel2, p.accent, .28)!,
    Color.lerp(p.panel, p.panel2, .85)!,
    Color.lerp(p.panel, p.mint, .20)!,
  ];
}
Color get heroForeground => AppPreferences.palette.isLight ? foreground : Colors.white;
Color get heroMuted => AppPreferences.palette.isLight ? mutedText : Colors.white.withValues(alpha: .78);

final supabase = Supabase.instance.client;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppPreferences.load();
  await Supabase.initialize(
    url: 'https://ztsakevvrbualqitanjd.supabase.co',
    publishableKey: 'sb_publishable_qpGaYBjSfYM1L8rQzJqCQA_BJtpLRod',
  );
  try {
    await NotificationService.instance.initialize();
  } catch (e) {
    debugPrint('Notifications could not initialize; the app will continue without local alerts: $e');
  }
  try {
    await NotificationService.instance.checkActiveAlarmOnResume();
  } catch (_) {}
  runApp(const StudyFlowApp());
}

class SetupRequiredApp extends StatelessWidget {
  const SetupRequiredApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildAppTheme(),
        home: Scaffold(
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.auto_awesome_rounded, color: accent, size: 42),
                    const SizedBox(height: 18),
                    const Text('Cloud sync setup', style: TextStyle(fontSize: 25, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 10),
                    const Text('Cloud sync is already configured for this app.'),
                    const SizedBox(height: 20),
                    Text('Run flutter run from the project folder', style: TextStyle(color: accent)),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
}

class _DayFlowPageTransitionsBuilder extends PageTransitionsBuilder {
  const _DayFlowPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.of(context).disableAnimations) return child;
    final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween<Offset>(begin: const Offset(0, 0.035), end: Offset.zero).animate(curved),
        child: child,
      ),
    );
  }
}

ThemeData buildAppTheme() {
  final light = AppPreferences.palette.isLight;
  return ThemeData(
    brightness: light ? Brightness.light : Brightness.dark,
    scaffoldBackgroundColor: bg,
    splashColor: accent.withValues(alpha: light ? .10 : .14),
    highlightColor: accent.withValues(alpha: .06),
    hoverColor: accent.withValues(alpha: .05),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: _DayFlowPageTransitionsBuilder(),
        TargetPlatform.iOS: _DayFlowPageTransitionsBuilder(),
        TargetPlatform.macOS: _DayFlowPageTransitionsBuilder(),
        TargetPlatform.windows: _DayFlowPageTransitionsBuilder(),
        TargetPlatform.linux: _DayFlowPageTransitionsBuilder(),
      },
    ),
    colorScheme: light
        ? ColorScheme.light(
            primary: accent,
            secondary: mint,
            tertiary: orange,
            surface: panel,
            surfaceContainerHighest: panel2,
            onSurface: foreground,
            onPrimary: onAccent,
          )
        : ColorScheme.dark(
            primary: accent,
            secondary: mint,
            tertiary: orange,
            surface: panel,
            surfaceContainer: panel2,
            onSurface: foreground,
            onPrimary: onAccent,
          ),
    useMaterial3: true,
    fontFamily: 'Roboto',
    splashFactory: InkSparkle.splashFactory,
    appBarTheme: AppBarTheme(
      centerTitle: false,
      elevation: 0,
      scrolledUnderElevation: 0,
      backgroundColor: bg,
      surfaceTintColor: Colors.transparent,
      foregroundColor: foreground,
      titleTextStyle: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, letterSpacing: -.4, color: foreground),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 74,
      elevation: 0,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      backgroundColor: panel,
      surfaceTintColor: Colors.transparent,
      indicatorColor: accent.withValues(alpha: light ? .14 : .20),
      indicatorShape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          size: 22,
          color: states.contains(WidgetState.selected) ? accent : subtleText,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontSize: 11,
          letterSpacing: -.1,
          color: states.contains(WidgetState.selected) ? accent : subtleText,
          fontWeight: states.contains(WidgetState.selected) ? FontWeight.w800 : FontWeight.w600,
        ),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 48),
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        textStyle: const TextStyle(fontWeight: FontWeight.w800, letterSpacing: -.1),
      ).copyWith(animationDuration: const Duration(milliseconds: 180)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 46),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        side: BorderSide(color: outlineColor),
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ).copyWith(animationDuration: const Duration(milliseconds: 180)),
    ),
    textButtonTheme: TextButtonThemeData(
      style: const ButtonStyle(animationDuration: Duration(milliseconds: 180)),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: const ButtonStyle(animationDuration: Duration(milliseconds: 180)),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: panel2,
      selectedColor: accent.withValues(alpha: light ? .16 : .24),
      side: BorderSide(color: outlineColor),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      labelStyle: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: foreground),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        animationDuration: const Duration(milliseconds: 180),
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
        side: WidgetStatePropertyAll(BorderSide(color: outlineColor)),
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? accent.withValues(alpha: light ? .15 : .24) : panel2.withValues(alpha: .6),
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? accent : mutedText,
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: panel2.withValues(alpha: light ? .7 : .9),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: outlineColor)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: accent, width: 1.6)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: panel,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26), side: BorderSide(color: outlineColor)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: panel,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: light ? const Color(0xFF1A2233) : const Color(0xFF232B45),
      contentTextStyle: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    cardTheme: CardThemeData(
      color: panel,
      elevation: 0,
      margin: const EdgeInsets.symmetric(vertical: 5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22), side: BorderSide(color: outlineColor)),
    ),
  );
}

class StudyFlowApp extends StatefulWidget {
  const StudyFlowApp({super.key});
  @override
  State<StudyFlowApp> createState() => _StudyFlowAppState();
}

class _StudyFlowAppState extends State<StudyFlowApp> with WidgetsBindingObserver {
  Timer? _connectivityTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _startConnectivityWatcher();
  }

  @override
  void dispose() {
    _connectivityTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    NotificationService.instance.stopForegroundAlarmWatcher();
    super.dispose();
  }

  bool _checkingConnectivity = false;
  DateTime? _lastSilentFlushAt;

  void _startConnectivityWatcher() {
    _connectivityTimer?.cancel();
    _connectivityTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      unawaited(_checkConnectivityAndAutoSync());
    });
  }

  Future<void> _checkConnectivityAndAutoSync() async {
    if (_checkingConnectivity || currentUid() == null) return;
    _checkingConnectivity = true;
    try {
      final wasOffline = !DayFlowConnectivity.isOnline.value;
      final pendingPlanner = await PlannerRepository.pendingCount();
      final pendingNotes = await NotesRepository.pendingCount();
      final pendingProfile = await ProfileRepository.hasPendingProfile();
      final beforeCount = pendingPlanner + pendingNotes + (pendingProfile ? 1 : 0);
      final hasPending = beforeCount > 0;
      if (!wasOffline && !hasPending) return;

      // When already online, throttle background retries so failed items don't spam every 4s.
      if (!wasOffline && _lastSilentFlushAt != null && DateTime.now().difference(_lastSilentFlushAt!).inSeconds < 20) {
        return;
      }

      final nowOnline = await DayFlowConnectivity.probeInternet();
      if (!nowOnline) return;

      // Only show the "Back online — syncing your changes…" banner when actually reconnecting from offline.
      if (wasOffline) {
        DayFlowConnectivity.isSyncing.value = true;
      } else {
        _lastSilentFlushAt = DateTime.now();
      }
      try {
        await ProfileRepository.flushPending();
        await PlannerRepository.flushPending();
        await NotesRepository.flushPending();
        if (wasOffline) {
          await NotificationService.instance.syncForCurrentUser();
        }
        final afterCount = (await PlannerRepository.pendingCount()) +
            (await NotesRepository.pendingCount()) +
            ((await ProfileRepository.hasPendingProfile()) ? 1 : 0);
        if (wasOffline || afterCount < beforeCount) {
          DayFlowConnectivity.notifySynced();
        }
      } catch (e) {
        debugPrint('Auto-sync on reconnect error: $e');
      } finally {
        if (wasOffline) {
          DayFlowConnectivity.isSyncing.value = false;
        }
      }
    } finally {
      _checkingConnectivity = false;
    }
  }

  @override
  void didChangePlatformBrightness() {
    super.didChangePlatformBrightness();
    if (AppPreferences.themeName == 'System') AppPreferences.revision.value++;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    NotificationService.instance.setAppInForeground(state == AppLifecycleState.resumed);
    if (state == AppLifecycleState.resumed) unawaited(_resumePlannerServices());
  }

  Future<void> _resumePlannerServices() async {
    try {
      final found = await NotificationService.instance.checkActiveAlarmOnResume();
      if (!found) {
        // Retry once after 350ms in case Android NotificationManager posts the active notification right after Activity resume
        Future<void>.delayed(const Duration(milliseconds: 350), () {
          unawaited(NotificationService.instance.checkActiveAlarmOnResume());
        });
      }
      final wasOffline = !DayFlowConnectivity.isOnline.value;
      if (await DayFlowConnectivity.probeInternet()) {
        await DayFlowConnectivity.ensureFreshSession();
        if (wasOffline) DayFlowConnectivity.isSyncing.value = true;
        try {
          await ProfileRepository.flushPending();
          await PlannerRepository.flushPending();
          await NotesRepository.flushPending();
          if (wasOffline) DayFlowConnectivity.notifySynced();
        } finally {
          if (wasOffline) DayFlowConnectivity.isSyncing.value = false;
        }
      }
      await NotificationService.instance.syncForCurrentUser();
    } catch (e) {
      debugPrint('Could not refresh planner services after resume: $e');
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
        valueListenable: AppPreferences.revision,
        builder: (context, _, __) => MaterialApp(
          navigatorKey: appNavigatorKey,
          title: appName,
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(),
          themeAnimationDuration: const Duration(milliseconds: 280),
          themeAnimationCurve: Curves.easeOutCubic,
          home: ValueListenableBuilder<PlannerEvent?>(
            valueListenable: NotificationService.instance.activeAlarmNotifier,
            builder: (context, activeAlarm, _) {
              if (activeAlarm != null) {
                return AlarmPopDialog(event: activeAlarm);
              }
              return _DayFlowSplashGate(
                child: StreamBuilder<AuthState>(
                  stream: supabase.auth.onAuthStateChange,
                  builder: (context, snapshot) => supabase.auth.currentSession == null ? const AuthScreen() : const MainShell(),
                ),
              );
            },
          ),
        ),
      );
}

class DayFlowLogo extends StatelessWidget {
  final double size;
  const DayFlowLogo({super.key, this.size = 54});

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFF8E7CFF), Color(0xFF5CE1C6)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(size * 0.28),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF8E7CFF).withValues(alpha: .32),
              blurRadius: size * 0.34,
              offset: Offset(0, size * 0.12),
            ),
          ],
        ),
        child: Icon(Icons.auto_awesome_rounded, color: Colors.white, size: size * 0.54),
      );
}

class _DayFlowSplashGate extends StatefulWidget {
  final Widget child;
  const _DayFlowSplashGate({required this.child});

  @override
  State<_DayFlowSplashGate> createState() => _DayFlowSplashGateState();
}

class _DayFlowSplashGateState extends State<_DayFlowSplashGate> {
  bool _showSplash = true;

  @override
  void initState() {
    super.initState();
    Future<void>.delayed(const Duration(milliseconds: 950), () {
      if (mounted) setState(() => _showSplash = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        widget.child,
        IgnorePointer(
          ignoring: !_showSplash,
          child: AnimatedOpacity(
            opacity: _showSplash ? 1.0 : 0.0,
            duration: const Duration(milliseconds: 360),
            curve: Curves.easeOutCubic,
            child: Container(
              color: const Color(0xFF0D101E),
              alignment: Alignment.center,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const DayFlowLogo(size: 86),
                  const SizedBox(height: 18),
                  const Text(
                    appName,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 28,
                      fontWeight: FontWeight.w900,
                      letterSpacing: -0.6,
                      decoration: TextDecoration.none,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Plan • Focus • Achieve',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: .62),
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.4,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});
  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final email = TextEditingController(),
      password = TextEditingController(),
      username = TextEditingController(),
      fullName = TextEditingController();
  bool register = false, busy = false, hidePassword = true;
  String? error;

  Future<void> submit() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (register) {
        final name = fullName.text.trim(), user = username.text.trim().toLowerCase();
        if (name.isEmpty || user.length < 3) {
          throw Exception('Enter your name and a username of at least 3 characters.');
        }
        final result = await supabase.auth.signUp(
          email: email.text.trim(),
          password: password.text,
          data: {'display_name': name, 'username': user},
        );
        if (result.session == null && mounted) {
          setState(() => error = 'Account created. Check your email to confirm your address, then sign in.');
        }
      } else {
        await supabase.auth.signInWithPassword(email: email.text.trim(), password: password.text);
      }
    } on AuthException catch (e) {
      setState(() => error = e.message);
    } catch (e) {
      setState(() => error = e.toString().replaceFirst('Exception: ', ''));
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  void dispose() {
    email.dispose();
    password.dispose();
    username.dispose();
    fullName.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Stack(
          children: [
            Positioned(
              top: -90,
              right: -70,
              child: Container(
                width: 260,
                height: 260,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(colors: [accent.withValues(alpha: .26), Colors.transparent]),
                ),
              ),
            ),
            Positioned(
              bottom: -100,
              left: -80,
              child: Container(
                width: 280,
                height: 280,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(colors: [mint.withValues(alpha: .18), Colors.transparent]),
                ),
              ),
            ),
            SafeArea(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const DayFlowLogo(size: 54),
                            const SizedBox(width: 14),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(appName, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, letterSpacing: -.5)),
                                Text('Plan • Focus • Achieve', style: TextStyle(fontSize: 12, color: mutedText, fontWeight: FontWeight.w600)),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 28),
                        Text(
                          register ? 'Create your workspace.' : 'Make today count.',
                          style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w900, letterSpacing: -.9, height: 1.1),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          register
                              ? 'Sync tasks, deadlines, events, alarms, and focus sessions across sessions.'
                              : 'Sign in to your personal workspace for tasks, focus, and smart alarms.',
                          style: TextStyle(color: mutedText, fontSize: 14.5, height: 1.4),
                        ),
                        const SizedBox(height: 24),
                        Container(
                          padding: const EdgeInsets.all(20),
                          decoration: BoxDecoration(
                            color: panel,
                            borderRadius: BorderRadius.circular(26),
                            border: Border.all(color: outlineColor),
                            boxShadow: [
                              BoxShadow(color: AppPreferences.palette.cardShadow, blurRadius: 28, offset: const Offset(0, 12)),
                            ],
                          ),
                          child: Column(
                            children: [
                              SegmentedButton<bool>(
                                segments: const [
                                  ButtonSegment(value: false, label: Text('Sign in')),
                                  ButtonSegment(value: true, label: Text('Create account')),
                                ],
                                selected: {register},
                                showSelectedIcon: false,
                                onSelectionChanged: (v) => setState(() {
                                  register = v.first;
                                  error = null;
                                }),
                              ),
                              const SizedBox(height: 18),
                              if (register) ...[
                                TextField(
                                  controller: fullName,
                                  textCapitalization: TextCapitalization.words,
                                  decoration: const InputDecoration(labelText: 'Full name', prefixIcon: Icon(Icons.person_outline_rounded)),
                                ),
                                const SizedBox(height: 12),
                                TextField(
                                  controller: username,
                                  decoration: const InputDecoration(labelText: 'Username', prefixIcon: Icon(Icons.alternate_email_rounded)),
                                ),
                                const SizedBox(height: 12),
                              ],
                              TextField(
                                controller: email,
                                keyboardType: TextInputType.emailAddress,
                                autocorrect: false,
                                decoration: const InputDecoration(labelText: 'Email address', prefixIcon: Icon(Icons.mail_outline_rounded)),
                              ),
                              const SizedBox(height: 12),
                              TextField(
                                controller: password,
                                obscureText: hidePassword,
                                decoration: InputDecoration(
                                  labelText: 'Password',
                                  prefixIcon: const Icon(Icons.lock_outline_rounded),
                                  suffixIcon: IconButton(
                                    onPressed: () => setState(() => hidePassword = !hidePassword),
                                    icon: Icon(hidePassword ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                                  ),
                                ),
                              ),
                              if (error != null) ...[
                                const SizedBox(height: 14),
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: dangerColor.withValues(alpha: .12),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(color: dangerColor.withValues(alpha: .30)),
                                  ),
                                  child: Text(error!, style: TextStyle(color: dangerColor, fontSize: 13, fontWeight: FontWeight.w600)),
                                ),
                              ],
                              const SizedBox(height: 20),
                              SizedBox(
                                width: double.infinity,
                                height: 52,
                                child: FilledButton(
                                  onPressed: busy ? null : submit,
                                  style: FilledButton.styleFrom(backgroundColor: accent, foregroundColor: onAccent),
                                  child: busy
                                      ? SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2.2, color: onAccent))
                                      : Text(register ? 'Create account' : 'Sign in', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 22),
                        Center(
                          child: Text(
                            'YOUR PLAN  •  YOUR PACE  •  YOUR PROGRESS',
                            style: TextStyle(fontSize: 10, letterSpacing: 1.8, color: subtleText, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
}

/// Full-featured in-app alarm pop-up that fires when a scheduled task, deadline,
/// or event reaches its exact start/due time (or when the user taps an alarm).
class AlarmPopDialog extends StatefulWidget {
  final PlannerEvent event;
  final VoidCallback? onOpenPlanner;
  const AlarmPopDialog({super.key, required this.event, this.onOpenPlanner});
  @override
  State<AlarmPopDialog> createState() => _AlarmPopDialogState();
}

class _AlarmPopDialogState extends State<AlarmPopDialog> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;
  final AudioPlayer _alarmPlayer = AudioPlayer();
  Timer? _vibrateLoop;
  Timer? _clockTick;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat(reverse: true);
    unawaited(_startLoopingAlarmSound());
    HapticFeedback.vibrate();
    _vibrateLoop = Timer.periodic(const Duration(milliseconds: 900), (_) {
      if (!mounted) return;
      HapticFeedback.vibrate();
    });
    _clockTick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  Future<File> _ensureAlarmToneFile() async {
    final file = File('${Directory.systemTemp.path}/dayflow_alarm_tone_v1.wav');
    if (await file.exists() && await file.length() > 1000) return file;
    // Synthesize a clear, pleasant 2.0s rising 3-chime alarm WAV (16-bit mono PCM, 22050 Hz)
    const sampleRate = 22050;
    const durationSec = 2.0;
    final numSamples = (sampleRate * durationSec).round();
    final dataSize = numSamples * 2;
    final buf = ByteData(44 + dataSize);
    void writeStr(int offset, String s) {
      for (var i = 0; i < s.length; i++) {
        buf.setUint8(offset + i, s.codeUnitAt(i));
      }
    }

    writeStr(0, 'RIFF');
    buf.setUint32(4, 36 + dataSize, Endian.little);
    writeStr(8, 'WAVE');
    writeStr(12, 'fmt ');
    buf.setUint32(16, 16, Endian.little);
    buf.setUint16(20, 1, Endian.little); // PCM
    buf.setUint16(22, 1, Endian.little); // Mono
    buf.setUint32(24, sampleRate, Endian.little);
    buf.setUint32(28, sampleRate * 2, Endian.little);
    buf.setUint16(32, 2, Endian.little);
    buf.setUint16(34, 16, Endian.little);
    writeStr(36, 'data');
    buf.setUint32(40, dataSize, Endian.little);

    for (var i = 0; i < numSamples; i++) {
      final t = i / sampleRate;
      double freq = 0;
      double localT = 0;
      double noteLen = 0.22;
      if (t < 0.22) {
        freq = 880.0; // A5
        localT = t;
      } else if (t >= 0.28 && t < 0.50) {
        freq = 1108.73; // C#6
        localT = t - 0.28;
      } else if (t >= 0.56 && t < 0.92) {
        freq = 1318.51; // E6
        localT = t - 0.56;
        noteLen = 0.36;
      } else if (t >= 1.05 && t < 1.27) {
        freq = 880.0;
        localT = t - 1.05;
      } else if (t >= 1.33 && t < 1.65) {
        freq = 1318.51;
        localT = t - 1.33;
        noteLen = 0.32;
      }
      var sample = 0.0;
      if (freq > 0) {
        final attack = (localT / 0.015).clamp(0.0, 1.0);
        final release = ((noteLen - localT) / 0.05).clamp(0.0, 1.0);
        final env = attack * release;
        sample = (math.sin(2 * math.pi * freq * t) * 0.72 + math.sin(2 * math.pi * freq * 2 * t) * 0.22) * env * 0.92;
      }
      buf.setInt16(44 + i * 2, (sample * 32767).round().clamp(-32768, 32767), Endian.little);
    }
    await file.writeAsBytes(buf.buffer.asUint8List(), flush: true);
    return file;
  }

  Future<void> _startLoopingAlarmSound() async {
    try {
      final toneFile = await _ensureAlarmToneFile();
      await _alarmPlayer.setAudioContext(
        AudioContext(
          android: const AudioContextAndroid(
            isSpeakerphoneOn: false,
            stayAwake: true,
            contentType: AndroidContentType.sonification,
            usageType: AndroidUsageType.alarm,
            audioFocus: AndroidAudioFocus.gainTransient,
          ),
        ),
      );
      await _alarmPlayer.setReleaseMode(ReleaseMode.loop);
      await _alarmPlayer.setVolume(1.0);
      await _alarmPlayer.play(DeviceFileSource(toneFile.path));
    } catch (e) {
      debugPrint('Could not play looping alarm audio: $e');
    }
  }

  Future<void> _stopAlarmOutputs() async {
    _vibrateLoop?.cancel();
    _clockTick?.cancel();
    try {
      await _alarmPlayer.stop();
    } catch (_) {}
  }

  @override
  void dispose() {
    _vibrateLoop?.cancel();
    _clockTick?.cancel();
    unawaited(_alarmPlayer.stop().then((_) => _alarmPlayer.dispose()));
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.event;
    final badgeColor = e.color;
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: bg,
        body: Container(
          width: double.infinity,
          height: double.infinity,
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(0, -0.35),
              radius: 1.15,
              colors: [badgeColor.withValues(alpha: .26), bg],
            ),
          ),
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 28, 24, 28),
              child: Column(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    decoration: BoxDecoration(
                      color: badgeColor.withValues(alpha: .16),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: badgeColor.withValues(alpha: .35)),
                    ),
                    child: Text(
                      '${displayEventType(e.type).toUpperCase()} ALARM',
                      style: TextStyle(color: badgeColor, fontSize: 11.5, fontWeight: FontWeight.w900, letterSpacing: 1.3),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    timeOnlyLabel(_now),
                    style: const TextStyle(fontSize: 56, fontWeight: FontWeight.w900, letterSpacing: -1.5, height: 1.0),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    DateFormat('EEEE, d MMMM').format(_now),
                    style: TextStyle(color: mutedText, fontSize: 14, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 30),
                  ScaleTransition(
                    scale: Tween<double>(begin: .90, end: 1.10).animate(CurvedAnimation(parent: _pulse, curve: Curves.easeInOut)),
                    child: Container(
                      width: 104,
                      height: 104,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          colors: [badgeColor.withValues(alpha: .32), badgeColor.withValues(alpha: .10)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        border: Border.all(color: badgeColor.withValues(alpha: .72), width: 2.2),
                        boxShadow: [
                          BoxShadow(color: badgeColor.withValues(alpha: .38), blurRadius: 34, spreadRadius: 4),
                        ],
                      ),
                      child: Icon(Icons.alarm_on_rounded, color: badgeColor, size: 50),
                    ),
                  ),
                  const SizedBox(height: 28),
                  Text(
                    e.title,
                    textAlign: TextAlign.center,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900, letterSpacing: -.4),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '${dateTimeLabel(e.when)}${e.subject.isNotEmpty ? '  •  ${e.subject}' : ''}',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: mutedText, fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  const Spacer(),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: () async {
                        await _stopAlarmOutputs();
                        await NotificationService.instance.dismissAlarm(e);
                        NotificationService.instance.clearActiveAlarm();
                        if (context.mounted && Navigator.canPop(context)) {
                          Navigator.pop(context, 'dismiss');
                        }
                      },
                      icon: const Icon(Icons.alarm_off_rounded, size: 22),
                      label: const Text('Dismiss Alarm', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
                      style: FilledButton.styleFrom(
                        backgroundColor: badgeColor,
                        foregroundColor: onColor(badgeColor),
                        padding: const EdgeInsets.symmetric(vertical: 18),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            await _stopAlarmOutputs();
                            await NotificationService.instance.dismissAlarm(e);
                            await NotificationService.instance.scheduleSnooze(e, minutes: 10);
                            NotificationService.instance.clearActiveAlarm();
                            if (context.mounted && Navigator.canPop(context)) {
                              Navigator.pop(context, 'snooze');
                            }
                          },
                          icon: const Icon(Icons.snooze_rounded, size: 19),
                          label: const Text('Snooze 10m', style: TextStyle(fontWeight: FontWeight.w800)),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 15),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                          ),
                        ),
                      ),
                      if (widget.onOpenPlanner != null) ...[
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () async {
                              await _stopAlarmOutputs();
                              await NotificationService.instance.dismissAlarm(e);
                              if (!context.mounted) return;
                              Navigator.pop(context, 'open');
                              widget.onOpenPlanner?.call();
                            },
                            icon: const Icon(Icons.open_in_new_rounded, size: 18),
                            label: const Text('Open Planner', style: TextStyle(fontWeight: FontWeight.w800)),
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 15),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class MainShell extends StatefulWidget {
  const MainShell({super.key});
  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int index = 0;
  int _prevIndex = 0;
  final _dashboardKey = GlobalKey<_DashboardPageState>();
  final _plannerKey = GlobalKey<_PlannerPageState>();
  final _notesKey = GlobalKey<NotesHomePageState>();
  final _insightsKey = GlobalKey<_InsightsPageState>();

  final titles = const ['Day Flow', 'Planner', 'Notes', 'Focus', 'Insights'];

  @override
  void initState() {
    super.initState();
    NotificationService.instance.onAlarmTriggered = _showInAppAlarm;
    NotesRepository.onCountdownAlertsChanged = NotificationService.instance.syncForCurrentUser;
    DayFlowConnectivity.syncRevision.addListener(_onCloudSynced);
    unawaited(AppPreferences.loadItemAlarms());
    unawaited(() async {
      await NotificationService.instance.checkActiveAlarmOnResume();
      await NotificationService.instance.syncForCurrentUser();
    }());
    NotificationService.instance.startForegroundAlarmWatcher();
  }

  void _onCloudSynced() {
    if (mounted) _refreshPage(index);
  }

  @override
  void dispose() {
    DayFlowConnectivity.syncRevision.removeListener(_onCloudSynced);
    if (NotificationService.instance.onAlarmTriggered == _showInAppAlarm) {
      NotificationService.instance.onAlarmTriggered = null;
    }
    super.dispose();
  }

  void _showInAppAlarm(PlannerEvent event) {
    NotificationService.instance.showActiveAlarm(event);
  }

  Future<void> _quickAdd() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      sheetAnimationStyle: DayFlowMotion.sheetAnimation(context),
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(4, 2, 4, 14),
                child: Text('Quick create', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, letterSpacing: -.4)),
              ),
              InkWell(
                borderRadius: BorderRadius.circular(20),
                onTap: () => Navigator.pop(ctx, 'quick'),
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(colors: [accent.withValues(alpha: .18), mint.withValues(alpha: .14)]),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: accent.withValues(alpha: .35)),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(14)),
                        child: Icon(Icons.bolt_rounded, color: onAccent),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Quick task from text', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
                            Text('e.g. “Team call tomorrow at 3 PM, urgent”', style: TextStyle(color: mutedText, fontSize: 12)),
                          ],
                        ),
                      ),
                      Icon(Icons.arrow_forward_ios_rounded, size: 15, color: accent),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(child: _sheetAction(ctx, 'task', Icons.task_alt_rounded, 'Task', accent)),
                  const SizedBox(width: 10),
                  Expanded(child: _sheetAction(ctx, 'deadline', Icons.flag_circle_outlined, 'Deadline', dangerColor)),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(child: _sheetAction(ctx, 'event', Icons.event_rounded, 'Event', orange)),
                  const SizedBox(width: 10),
                  Expanded(child: _sheetAction(ctx, 'note', Icons.dashboard_customize_outlined, 'Note', mint)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (choice == null || !mounted) return;

    if (choice == 'note') {
      setState(() => index = 2);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _notesKey.currentState?.createNewNote();
      });
      return;
    }

    if (choice == 'quick') {
      final text = await showModalBottomSheet<String>(
        context: context,
        sheetAnimationStyle: DayFlowMotion.sheetAnimation(context),
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        builder: (_) => const _QuickTaskSheet(),
      );
      if (text == null || text.trim().isEmpty || !mounted) return;
      try {
        final row = _parseQuickTask(text);
        await PlannerRepository.insertRow('study_tasks', row);
        await NotificationService.instance.syncForCurrentUser();
        _refreshPage(0);
        _refreshPage(1);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Created “${row['title']}” for ${dateTimeLabel(DateTime.tryParse('${row['scheduled_at']}')?.toLocal())}.')),
          );
        }
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not create task: $e')));
      }
      return;
    }

    final initialKind = choice == 'task' ? 'study' : choice == 'deadline' ? 'assignment' : 'exam';
    final result = await showItemEditorSheet(context, kind: initialKind, allowKindSwitch: true);
    if (result == null || !mounted) return;
    final chosenKind = '${result.remove('_kind') ?? initialKind}';
    final alarmOn = result.remove('_alarmEnabled') == true;
    final table = chosenKind == 'study' ? 'study_tasks' : chosenKind == 'assignment' ? 'assignments' : 'exams';
    final eventType = chosenKind == 'study' ? 'Task' : chosenKind == 'assignment' ? 'Assignment' : 'Exam';
    try {
      final saved = await PlannerRepository.insertRow(table, result);
      await AppPreferences.setItemAlarmEnabled(eventType, '${saved['id']}', alarmOn);
      await NotificationService.instance.syncForCurrentUser();
      _refreshPage(0);
      _refreshPage(1);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${chosenKind == 'study' ? 'Task' : chosenKind == 'assignment' ? 'Deadline' : 'Event'} saved${alarmOn ? ' with alarm' : ''}.')),
        );
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not save item: $e')));
    }
  }

  Widget _sheetAction(BuildContext ctx, String value, IconData icon, String label, Color color) => DayFlowPressable(
        haptic: false,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () {
            DayFlowFeedback.confirm();
            Navigator.pop(ctx, value);
          },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 16),
          decoration: BoxDecoration(
            color: panel2.withValues(alpha: .65),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: outlineColor),
          ),
          child: Column(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: color.withValues(alpha: .16), borderRadius: BorderRadius.circular(13)),
                child: Icon(icon, color: color, size: 22),
              ),
              const SizedBox(height: 8),
              Text(label, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5), overflow: TextOverflow.ellipsis),
            ],
          ),
        ),
        ),
      );

  Map<String, dynamic> _parseQuickTask(String raw) {
    var cleaned = raw.trim();
    final lower = cleaned.toLowerCase();
    final now = DateTime.now();
    final hasTomorrow = RegExp(r'\btomorrow\b').hasMatch(lower);
    final hasToday = RegExp(r'\btoday\b').hasMatch(lower);
    var day = DateTime(now.year, now.month, now.day + (hasTomorrow ? 1 : 0));
    var hour = 9;
    var minute = 0;
    var foundTime = false;
    final time12 = RegExp(r'\bat\s+(\d{1,2})(?::(\d{2}))?\s*(am|pm)\b', caseSensitive: false).firstMatch(cleaned);
    final time24 = RegExp(r'\bat\s+([01]?\d|2[0-3]):([0-5]\d)\b', caseSensitive: false).firstMatch(cleaned);
    if (time12 != null) {
      hour = int.parse(time12.group(1)!);
      minute = int.tryParse(time12.group(2) ?? '0') ?? 0;
      final meridiem = time12.group(3)!.toLowerCase();
      if (meridiem == 'pm' && hour < 12) hour += 12;
      if (meridiem == 'am' && hour == 12) hour = 0;
      cleaned = cleaned.replaceRange(time12.start, time12.end, ' ');
      foundTime = true;
    } else if (time24 != null) {
      hour = int.parse(time24.group(1)!);
      minute = int.parse(time24.group(2)!);
      cleaned = cleaned.replaceRange(time24.start, time24.end, ' ');
      foundTime = true;
    }
    if (!hasTomorrow && !hasToday && foundTime && DateTime(now.year, now.month, now.day, hour, minute).isBefore(now)) {
      day = DateTime(now.year, now.month, now.day + 1);
    }
    if (!hasTomorrow && !hasToday && !foundTime) {
      final next = DateTime(now.year, now.month, now.day, now.minute < 30 ? now.hour : now.hour + 1, now.minute < 30 ? 30 : 0);
      day = DateTime(next.year, next.month, next.day);
      hour = next.hour;
      minute = next.minute;
    } else if (!foundTime) {
      hour = 9;
      minute = 0;
    }
    var priority = 'medium';
    if (RegExp(r'\b(urgent|important|high priority)\b', caseSensitive: false).hasMatch(cleaned)) priority = 'high';
    if (RegExp(r'\b(low priority|low)\b', caseSensitive: false).hasMatch(cleaned)) priority = 'low';
    cleaned = cleaned
        .replaceAll(RegExp(r'\b(today|tomorrow)\b', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'\b(urgent|important|high priority|low priority)\b', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'\blow\b', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (cleaned.isEmpty) cleaned = 'New task';
    final scheduled = DateTime(day.year, day.month, day.day, hour, minute);
    return {
      'title': cleaned,
      'subject': '',
      'description': '',
      'priority': priority,
      'scheduled_at': scheduled.toUtc().toIso8601String(),
      'estimated_minutes': AppPreferences.defaultTaskMinutes,
      'status': 'planned',
      'recurrence_rule': 'none',
      'subtasks': <dynamic>[],
      'attachments': <dynamic>[],
    };
  }

  void _refreshPage(int target) {
    switch (target) {
      case 0:
        unawaited(_dashboardKey.currentState?.load() ?? Future<void>.value());
        break;
      case 1:
        unawaited(_plannerKey.currentState?.load() ?? Future<void>.value());
        break;
      case 2:
        unawaited(_notesKey.currentState?.load() ?? Future<void>.value());
        break;
      case 4:
        unawaited(_insightsKey.currentState?.load() ?? Future<void>.value());
        break;
    }
  }

  void _navigateTo(int target, {String? plannerFilter}) {
    if (target < 0 || target >= titles.length) return;
    if (target != index) DayFlowFeedback.tap();
    setState(() {
      _prevIndex = index;
      index = target;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (target == 1 && plannerFilter != null) {
        _plannerKey.currentState?.setCategoryFilter(plannerFilter);
      }
      _refreshPage(target);
    });
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      DashboardPage(key: _dashboardKey, onNavigate: (tab, {String? filter}) => _navigateTo(tab, plannerFilter: filter)),
      PlannerPage(key: _plannerKey),
      NotesHomePage(key: _notesKey),
      const FocusTimerPage(),
      InsightsPage(key: _insightsKey),
    ];
    return Scaffold(
      appBar: AppBar(
        backgroundColor: bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                gradient: LinearGradient(colors: [accent, mint], begin: Alignment.topLeft, end: Alignment.bottomRight),
                borderRadius: BorderRadius.circular(11),
              ),
              child: const Icon(Icons.auto_awesome_rounded, color: Colors.white, size: 18),
            ),
            const SizedBox(width: 10),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, anim) => FadeTransition(
                opacity: anim,
                child: SlideTransition(
                  position: Tween<Offset>(begin: const Offset(0, 0.18), end: Offset.zero).animate(anim),
                  child: child,
                ),
              ),
              child: Text(
                titles[index],
                key: ValueKey<String>(titles[index]),
                style: const TextStyle(fontWeight: FontWeight.w900, letterSpacing: -.4),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Quick create',
            onPressed: () {
              DayFlowFeedback.confirm();
              _quickAdd();
            },
            icon: Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(color: accent.withValues(alpha: .14), borderRadius: BorderRadius.circular(11)),
              child: Icon(Icons.add_rounded, color: accent, size: 20),
            ),
          ),
          IconButton(
            tooltip: 'Alerts & Alarms',
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NotificationsPage())),
            icon: const Icon(Icons.notifications_active_outlined),
          ),
          IconButton(
            tooltip: 'Settings',
            onPressed: () async {
              await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsPage()));
              if (mounted) _refreshPage(index);
            },
            icon: const Icon(Icons.tune_rounded),
          ),
          IconButton(
            tooltip: 'Profile',
            onPressed: () async {
              await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ProfilePage()));
              if (mounted) _refreshPage(index);
            },
            icon: const Icon(Icons.account_circle_outlined),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            ValueListenableBuilder<bool>(
              valueListenable: DayFlowConnectivity.isOnline,
              builder: (ctx, online, _) => ValueListenableBuilder<bool>(
                valueListenable: DayFlowConnectivity.isSyncing,
                builder: (ctx, syncing, _) => AnimatedSize(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  child: (online && !syncing)
                      ? const SizedBox.shrink()
                      : Builder(builder: (_) {
                  final color = syncing ? accent : orange;
                  return Material(
                    color: color.withValues(alpha: .16),
                    child: InkWell(
                      onTap: syncing
                          ? null
                          : () async {
                              final ok = await DayFlowConnectivity.probeInternet();
                              if (ok) {
                                DayFlowConnectivity.isSyncing.value = true;
                                try {
                                  await ProfileRepository.flushPending();
                                  await PlannerRepository.flushPending();
                                  await NotesRepository.flushPending();
                                  _refreshPage(index);
                                } finally {
                                  DayFlowConnectivity.isSyncing.value = false;
                                }
                              }
                            },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                        child: Row(
                          children: [
                            Icon(syncing ? Icons.sync_rounded : Icons.cloud_off_rounded, size: 15, color: color),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                syncing
                                    ? 'Back online — syncing your changes…'
                                    : 'Offline mode — changes save locally & sync when online',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: color),
                              ),
                            ),
                            if (!syncing)
                              Text('Retry', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900, color: color)),
                          ],
                        ),
                      ),
                    ),
                  );
                }),
                ),
              ),
            ),
            Expanded(
              child: TweenAnimationBuilder<double>(
                key: ValueKey<int>(index),
                tween: Tween<double>(begin: 0.0, end: 1.0),
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                builder: (context, t, child) {
                  final dir = index >= _prevIndex ? 1.0 : -1.0;
                  final dx = dir * 32.0 * (1.0 - t);
                  return Opacity(
                    opacity: t.clamp(0.0, 1.0),
                    child: Transform.translate(
                      offset: Offset(dx, 0),
                      child: child,
                    ),
                  );
                },
                child: IndexedStack(index: index, children: pages),
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: panel,
          border: Border(top: BorderSide(color: outlineColor)),
        ),
        child: NavigationBar(
          selectedIndex: index,
          onDestinationSelected: _navigateTo,
          destinations: const [
            NavigationDestination(icon: Icon(Icons.grid_view_outlined), selectedIcon: Icon(Icons.grid_view_rounded), label: 'Home'),
            NavigationDestination(icon: Icon(Icons.calendar_today_outlined), selectedIcon: Icon(Icons.calendar_month_rounded), label: 'Planner'),
            NavigationDestination(icon: Icon(Icons.dashboard_customize_outlined), selectedIcon: Icon(Icons.dashboard_customize_rounded), label: 'Notes'),
            NavigationDestination(icon: Icon(Icons.timer_outlined), selectedIcon: Icon(Icons.timer_rounded), label: 'Focus'),
            NavigationDestination(icon: Icon(Icons.insights_outlined), selectedIcon: Icon(Icons.insights_rounded), label: 'Insights'),
          ],
        ),
      ),
    );
  }
}

String displayEventType(String type) => type == 'Exam' ? 'Event' : type == 'Assignment' ? 'Deadline' : type;

String dateLabel(DateTime d) => DateFormat('EEE, d MMM').format(d);
String dateTimeLabel(DateTime? d) => d == null ? 'No date' : DateFormat(AppPreferences.use24HourTime ? 'd MMM, HH:mm' : 'd MMM, h:mm a').format(d.toLocal());
String timeOnlyLabel(DateTime d) => DateFormat(AppPreferences.use24HourTime ? 'HH:mm' : 'h:mm a').format(d.toLocal());
String durationLabel(int minutes) => minutes >= 60 ? '${minutes ~/ 60}h ${minutes % 60}m' : '${minutes}m';
String? currentUid() => supabase.auth.currentUser?.id;

String relativeCountdownLabel(DateTime when) {
  final diff = when.difference(DateTime.now());
  if (diff.inSeconds < 0) return 'Started';
  if (diff.inMinutes < 1) return 'Now';
  if (diff.inMinutes < 60) return 'In ${diff.inMinutes}m';
  if (diff.inHours < 24) {
    final remM = diff.inMinutes % 60;
    return remM == 0 ? 'In ${diff.inHours}h' : 'In ${diff.inHours}h ${remM}m';
  }
  return 'In ${diff.inDays}d';
}

Color priorityColor(String? priority) {
  final light = AppPreferences.palette.isLight;
  switch ((priority ?? 'medium').toLowerCase()) {
    case 'high':
      return light ? const Color(0xFFDC2626) : const Color(0xFFFF7382);
    case 'low':
      return light ? const Color(0xFF0A8F7A) : const Color(0xFF3EE6C5);
    default:
      return light ? const Color(0xFFC26408) : const Color(0xFFFFB86C);
  }
}

class PlannerEvent {
  final String type;
  final String title;
  final DateTime when;
  final String priority;
  final String subject;
  final String? id;
  final int durationMinutes;
  const PlannerEvent({
    required this.type,
    required this.title,
    required this.when,
    this.priority = 'medium',
    this.subject = '',
    this.id,
    this.durationMinutes = 60,
  });
  Color get color => type == 'Task' ? accent : type == 'Assignment' ? mint : orange;
}

/// Cache-first repository for planner data. Writes are persisted on the device
/// before sync, so temporary connection failures do not lose a user's changes.
class PlannerRepository {
  PlannerRepository._();
  static const String _cachePrefix = 'dayflow_cache_v2_';
  static const String _queuePrefix = 'dayflow_pending_v2_';
  static const String _conflictsPrefix = 'dayflow_conflicts_v2_';
  static const String _historyPrefix = 'dayflow_history_v2_';
  static bool _isFlushing = false;
  static Completer<void>? _flushCompleter;
  static Future<void> _queueWriteGate = Future<void>.value();
  static final math.Random _random = math.Random.secure();

  static Future<SharedPreferences> _prefs() async => SharedPreferences.getInstance();
  static Future<T> _withQueueWriteLock<T>(Future<T> Function() action) async {
    final previous = _queueWriteGate;
    final release = Completer<void>();
    _queueWriteGate = release.future;
    await previous;
    try {
      return await action();
    } finally {
      release.complete();
    }
  }

  static String _uid() => currentUid() ?? (throw StateError('Sign in to use your planner.'));
  static String _cacheKey(String uid, String table) => '$_cachePrefix${uid}_$table';
  static String _queueKey(String uid) => '$_queuePrefix$uid';
  static String _conflictsKey(String uid) => '$_conflictsPrefix$uid';
  static String _historyKey(String uid) => '$_historyPrefix$uid';

  static String _newId() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  static Future<List<Map<String, dynamic>>> _readCached(String uid, String table) async {
    final prefs = await _prefs();
    final raw = prefs.getString(_cacheKey(uid, table));
    if (raw == null) return <Map<String, dynamic>>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <Map<String, dynamic>>[];
      return decoded.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList();
    } catch (_) {
      return <Map<String, dynamic>>[];
    }
  }

  static Future<void> _writeCached(String uid, String table, List<Map<String, dynamic>> rows) async {
    final prefs = await _prefs();
    await prefs.setString(_cacheKey(uid, table), jsonEncode(rows));
  }

  static Future<List<Map<String, dynamic>>> _readQueue(String uid) async {
    final prefs = await _prefs();
    final values = prefs.getStringList(_queueKey(uid)) ?? <String>[];
    final operations = <Map<String, dynamic>>[];
    for (final raw in values) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) operations.add(Map<String, dynamic>.from(decoded));
      } catch (_) {}
    }
    return operations;
  }

  static Future<void> _writeQueue(String uid, List<Map<String, dynamic>> operations) async {
    final prefs = await _prefs();
    await prefs.setStringList(_queueKey(uid), operations.map(jsonEncode).toList());
  }

  static Future<List<Map<String, dynamic>>> _readConflicts(String uid) async {
    final prefs = await _prefs();
    final values = prefs.getStringList(_conflictsKey(uid)) ?? <String>[];
    final conflicts = <Map<String, dynamic>>[];
    for (final raw in values) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) conflicts.add(Map<String, dynamic>.from(decoded));
      } catch (_) {}
    }
    return conflicts;
  }

  static Future<void> _writeConflicts(String uid, List<Map<String, dynamic>> conflicts) async {
    final prefs = await _prefs();
    await prefs.setStringList(_conflictsKey(uid), conflicts.map(jsonEncode).toList());
  }

  static Future<void> clearLocalPlannerData(String uid) async {
    final prefs = await _prefs();
    const tables = <String>[
      'study_tasks', 'assignments', 'exams', 'study_sessions', 'subjects',
      'work_projects', 'goals', 'habits', 'habit_entries', 'planner_templates',
      'activity_history',
    ];
    for (final table in tables) {
      await prefs.remove(_cacheKey(uid, table));
    }
    await prefs.remove(_queueKey(uid));
    await prefs.remove(_conflictsKey(uid));
    await prefs.remove(_historyKey(uid));
    await prefs.remove('studyflow_focus_$uid');
    await prefs.remove('${AppPreferences._reviewedKey}_$uid');
  }

  static List<Map<String, dynamic>> _sortRows(List<Map<String, dynamic>> rows, String? orderBy, bool ascending) {
    if (orderBy == null || orderBy.isEmpty) return rows;
    rows.sort((a, b) {
      final av = a[orderBy];
      final bv = b[orderBy];
      if (av == null && bv == null) return 0;
      if (av == null) return 1;
      if (bv == null) return -1;
      final result = '$av'.compareTo('$bv');
      return ascending ? result : -result;
    });
    return rows;
  }

  static Future<List<Map<String, dynamic>>> selectRows(String table, {String? orderBy, bool ascending = true}) async {
    final uid = _uid();
    if (DayFlowConnectivity.shouldSkipNetwork) {
      return _sortRows(await _readCached(uid, table), orderBy, ascending);
    }
    try {
      await DayFlowConnectivity.ensureFreshSession();
      final result = await supabase.from(table).select().eq('user_id', uid).timeout(const Duration(milliseconds: 2500));
      DayFlowConnectivity.markOnline();
      var rows = (result as List).whereType<Map>().map((r) => Map<String, dynamic>.from(r)).toList();
      final queue = await _readQueue(uid);
      for (final op in queue.where((op) => op['table'] == table)) {
        final id = '${op['id'] ?? (op['row'] as Map?)?['id'] ?? ''}';
        if (id.isEmpty) continue;
        final index = rows.indexWhere((r) => '${r['id']}' == id);
        switch ('${op['action']}') {
          case 'insert':
          case 'update':
            final row = Map<String, dynamic>.from((op['row'] as Map?) ?? const {});
            if (index >= 0) {
              rows[index] = row;
            } else {
              rows.add(row);
            }
            break;
          case 'delete':
            if (index >= 0) rows.removeAt(index);
            break;
        }
      }
      _sortRows(rows, orderBy, ascending);
      await _writeCached(uid, table, rows);
      return rows;
    } catch (e) {
      if (DayFlowConnectivity.isJwtExpiredError(e)) {
        final refreshed = await DayFlowConnectivity.ensureFreshSession(force: true);
        if (refreshed) {
          try {
            final retryRes = await supabase.from(table).select().eq('user_id', uid).timeout(const Duration(milliseconds: 2500));
            DayFlowConnectivity.markOnline();
            final rows = (retryRes as List).whereType<Map>().map((r) => Map<String, dynamic>.from(r)).toList();
            _sortRows(rows, orderBy, ascending);
            await _writeCached(uid, table, rows);
            return rows;
          } catch (_) {}
        }
        return _sortRows(await _readCached(uid, table), orderBy, ascending);
      }
      final message = '$e'.toLowerCase();
      final isDatabaseError = e.runtimeType.toString().toLowerCase().contains('postgrest') ||
          message.contains('pgrst') || message.contains('column') || message.contains('relation') || message.contains('permission denied');
      if (isDatabaseError) rethrow;
      DayFlowConnectivity.markOffline();
      final prefs = await _prefs();
      final hasCache = prefs.containsKey(_cacheKey(uid, table));
      if (hasCache) return _sortRows(await _readCached(uid, table), orderBy, ascending);
      return <Map<String, dynamic>>[];
    }
  }

  static String _queueOperationKey(Map<String, dynamic> operation) => '${operation['queue_id'] ?? jsonEncode(operation)}';

  static Future<void> _enqueue(String uid, Map<String, dynamic> operation) async {
    await _withQueueWriteLock(() async {
      final queue = await _readQueue(uid);
      operation.putIfAbsent('queue_id', _newId);
      queue.add(operation);
      await _writeQueue(uid, queue);
    });
  }

  static Future<void> _recordHistory(String uid, String table, String id, String action, {Map<String, dynamic>? before, Map<String, dynamic>? after}) async {
    final entry = <String, dynamic>{
      'id': _newId(),
      'user_id': uid,
      'entity_type': table,
      'entity_id': id,
      'action': action,
      'summary': '${action[0].toUpperCase()}${action.substring(1)} $table item',
      'before_data': before,
      'after_data': after,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    };
    final prefs = await _prefs();
    final old = <Map<String, dynamic>>[];
    for (final raw in prefs.getStringList(_historyKey(uid)) ?? <String>[]) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) old.add(Map<String, dynamic>.from(decoded));
      } catch (_) {}
    }
    old.insert(0, entry);
    await prefs.setStringList(_historyKey(uid), old.take(250).map(jsonEncode).toList());
    if (table != 'activity_history') {
      await _enqueue(uid, {'action': 'insert', 'table': 'activity_history', 'id': entry['id'], 'user_id': uid, 'row': entry, 'queued_at': DateTime.now().toUtc().toIso8601String()});
    }
  }

  static Future<Map<String, dynamic>> insertRow(String table, Map<String, dynamic> values) async {
    final uid = _uid();
    final now = DateTime.now().toUtc().toIso8601String();
    final row = <String, dynamic>{...values, 'id': values['id'] ?? _newId(), 'user_id': uid};
    row.putIfAbsent('created_at', () => now);
    row.putIfAbsent('updated_at', () => now);
    final cache = await _readCached(uid, table);
    cache.removeWhere((r) => '${r['id']}' == '${row['id']}');
    cache.add(row);
    await _writeCached(uid, table, cache);
    await _enqueue(uid, {'action': 'insert', 'table': table, 'id': row['id'], 'user_id': uid, 'row': row, 'queued_at': now});
    await _recordHistory(uid, table, '${row['id']}', 'created', after: row);
    if (!DayFlowConnectivity.shouldSkipNetwork) unawaited(flushPending());
    return row;
  }

  static Future<Map<String, dynamic>> updateRow(String table, String id, Map<String, dynamic> values) async {
    final uid = _uid();
    final cache = await _readCached(uid, table);
    final index = cache.indexWhere((row) => '${row['id']}' == id);
    Map<String, dynamic> before = index >= 0 ? Map<String, dynamic>.from(cache[index]) : <String, dynamic>{'id': id, 'user_id': uid};
    final now = DateTime.now().toUtc().toIso8601String();
    final after = <String, dynamic>{...before, ...values, 'id': id, 'user_id': uid, 'updated_at': now};
    if (index >= 0) {
      cache[index] = after;
    } else {
      cache.add(after);
    }
    await _writeCached(uid, table, cache);
    await _enqueue(uid, {'action': 'update', 'table': table, 'id': id, 'user_id': uid, 'row': after, 'values': <String, dynamic>{...values, 'updated_at': now}, 'baseUpdatedAt': before['updated_at'], 'queued_at': now});
    await _recordHistory(uid, table, id, 'edited', before: before, after: after);
    if (!DayFlowConnectivity.shouldSkipNetwork) unawaited(flushPending());
    return after;
  }

  static Future<void> deleteRow(String table, String id) async {
    final uid = _uid();
    final cache = await _readCached(uid, table);
    final index = cache.indexWhere((row) => '${row['id']}' == id);
    Map<String, dynamic>? before;
    if (index >= 0) before = Map<String, dynamic>.from(cache.removeAt(index));
    await _writeCached(uid, table, cache);
    // Remove any stale pending insert/update for this exact item so it can never be recreated
    await _withQueueWriteLock(() async {
      final queue = await _readQueue(uid);
      queue.removeWhere((op) => op['table'] == table && '${op['id']}' == id);
      await _writeQueue(uid, queue);
    });
    final now = DateTime.now().toUtc().toIso8601String();
    // Always return immediately (0ms UI) and fire cloud delete in background!
    if (DayFlowConnectivity.shouldSkipNetwork) {
      await _enqueue(uid, {'action': 'delete', 'table': table, 'id': id, 'user_id': uid, 'before': before, 'baseUpdatedAt': null, 'queued_at': now});
    } else {
      unawaited(() async {
        try {
          await supabase.from(table).delete().eq('id', id).eq('user_id', uid).timeout(const Duration(milliseconds: 2500));
        } catch (e) {
          DayFlowConnectivity.markOffline();
          debugPrint('Delete queued for offline sync ($table/$id): $e');
          await _enqueue(uid, {'action': 'delete', 'table': table, 'id': id, 'user_id': uid, 'before': before, 'baseUpdatedAt': null, 'queued_at': now});
        }
      }());
    }
    await _recordHistory(uid, table, id, 'deleted', before: before);
  }

  static bool _timestampsDifferSignificantly(dynamic a, dynamic b) {
    final da = DateTime.tryParse('$a')?.toUtc();
    final db = DateTime.tryParse('$b')?.toUtc();
    if (da == null || db == null) return false;
    return da.difference(db).inSeconds.abs() > 2;
  }

  static bool _isPermanentPlannerError(Object e) {
    final msg = '$e'.toLowerCase();
    return msg.contains('22p02') || msg.contains('pgrst204') || msg.contains('42703') || msg.contains('42p01') || msg.contains('23502') || msg.contains('23503');
  }

  static Future<void> flushPending() async {
    final uid = currentUid();
    if (uid == null) return;
    if (_isFlushing) {
      final activeFlush = _flushCompleter;
      if (activeFlush != null) await activeFlush.future;
      return;
    }
    _isFlushing = true;
    final completed = Completer<void>();
    _flushCompleter = completed;
    var syncedAny = false;
    try {
      await DayFlowConnectivity.ensureFreshSession();
      final queue = await _readQueue(uid);
      if (queue.isEmpty) return;
      final snapshotKeys = queue.map(_queueOperationKey).toSet();
      final remaining = <Map<String, dynamic>>[];
      final conflicts = await _readConflicts(uid);

      Future<void> execPlannerOp(Map<String, dynamic> op) async {
        final table = '${op['table']}';
        final id = '${op['id']}';
        final action = '${op['action']}';
        switch (action) {
          case 'insert':
            final row = Map<String, dynamic>.from((op['row'] as Map?) ?? const {})..['user_id'] = uid;
            await supabase.from(table).upsert(row, onConflict: 'id').timeout(const Duration(seconds: 6));
            break;
          case 'update':
            if (op['row'] is Map) {
              final row = Map<String, dynamic>.from(op['row'] as Map)..['user_id'] = uid;
              await supabase.from(table).upsert(row, onConflict: 'id').timeout(const Duration(seconds: 6));
            } else {
              final values = Map<String, dynamic>.from((op['values'] as Map?) ?? const {});
              await supabase.from(table).update(values).eq('id', id).eq('user_id', uid).timeout(const Duration(seconds: 6));
            }
            break;
          case 'delete':
            await supabase.from(table).delete().eq('id', id).eq('user_id', uid).timeout(const Duration(seconds: 6));
            break;
        }
      }

      for (var i = 0; i < queue.length; i++) {
        final op = queue[i];
        final table = '${op['table']}';
        final id = '${op['id']}';
        final action = '${op['action']}';
        try {
          if (action == 'delete' && op['baseUpdatedAt'] != null) {
            final remote = await supabase.from(table).select().eq('id', id).eq('user_id', uid).maybeSingle().timeout(const Duration(seconds: 6));
            if (remote == null) {
              syncedAny = true;
              continue;
            }
            if (remote['updated_at'] != null && _timestampsDifferSignificantly(remote['updated_at'], op['baseUpdatedAt'])) {
              // Still honor explicit user delete without locking the queue
            }
          }
          await execPlannerOp(op);
          DayFlowConnectivity.markOnline();
          syncedAny = true;
        } catch (e) {
          if (DayFlowConnectivity.isJwtExpiredError(e)) {
            final refreshed = await DayFlowConnectivity.ensureFreshSession(force: true);
            if (refreshed) {
              try {
                await execPlannerOp(op);
                DayFlowConnectivity.markOnline();
                syncedAny = true;
                continue;
              } catch (_) {}
            }
            remaining.addAll(queue.skip(i));
            break;
          }
          // Never let activity_history or permanent schema/orphan errors block user data
          if (table == 'activity_history' || _isPermanentPlannerError(e)) {
            debugPrint('Skipping non-retryable planner sync op ($table/$id): $e');
            continue;
          }
          debugPrint('Offline sync paused at $table/$id: $e');
          DayFlowConnectivity.markOffline();
          remaining.addAll(queue.skip(i));
          break;
        }
      }
      await _withQueueWriteLock(() async {
        final latestQueue = await _readQueue(uid);
        final additions = latestQueue.where((op) => !snapshotKeys.contains(_queueOperationKey(op))).toList();
        await _writeQueue(uid, [...remaining, ...additions]);
      });
      await _writeConflicts(uid, conflicts);
      if (syncedAny) {
        DayFlowConnectivity.notifySynced();
      }
    } finally {
      _isFlushing = false;
      if (identical(_flushCompleter, completed)) _flushCompleter = null;
      if (!completed.isCompleted) completed.complete();
    }
  }

  static Future<void> restoreRow(String table, Map<String, dynamic> rawRow) async {
    final uid = _uid();
    final row = Map<String, dynamic>.from(rawRow)..['user_id'] = uid;
    final id = '${row['id'] ?? _newId()}';
    row['id'] = id;
    final cache = await _readCached(uid, table);
    cache.removeWhere((r) => '${r['id']}' == id);
    cache.add(row);
    await _writeCached(uid, table, cache);
    if (!DayFlowConnectivity.shouldSkipNetwork) {
      try {
        await supabase.from(table).upsert(row, onConflict: 'id').timeout(const Duration(seconds: 6));
        return;
      } catch (_) {}
    }
    await _enqueue(uid, {'action': 'insert', 'table': table, 'id': id, 'user_id': uid, 'row': row, 'queued_at': DateTime.now().toUtc().toIso8601String()});
  }

  static Future<int> pendingCount() async => (await _readQueue(_uid())).length;

  static Future<Set<String>> pendingIdsForTable(String table) async {
    final uid = currentUid();
    if (uid == null) return <String>{};
    final queue = await _readQueue(uid);
    return queue
        .where((op) => op['table'] == table && op['action'] != 'delete')
        .map((op) => '${op['id'] ?? (op['row'] as Map?)?['id'] ?? ''}')
        .where((id) => id.isNotEmpty)
        .toSet();
  }
  static Future<int> conflictCount() async => (await _readConflicts(_uid())).length;
  static Future<List<Map<String, dynamic>>> conflictRows() async => _readConflicts(_uid());

  static Future<void> resolveConflict(Map<String, dynamic> conflict, {required bool useLocal}) async {
    final uid = _uid();
    final activeFlush = _flushCompleter;
    if (activeFlush != null) await activeFlush.future;
    await _withQueueWriteLock(() async {
      final table = '${conflict['table']}';
      final id = '${conflict['id']}';
      final remote = Map<String, dynamic>.from((conflict['remote'] as Map?) ?? const {});
      final local = Map<String, dynamic>.from((conflict['local'] as Map?) ?? const {});
      final queue = await _readQueue(uid);
      final localAction = '${conflict['local_action'] ?? 'update'}';
      final remoteDeleted = conflict['remote_deleted'] == true || remote.isEmpty;
      queue.removeWhere((op) => op['table'] == table && '${op['id']}' == id);
      final cache = await _readCached(uid, table);
      cache.removeWhere((row) => '${row['id']}' == id);
      if (useLocal && localAction == 'delete') {
        try {
          await supabase.from(table).delete().eq('id', id).eq('user_id', uid);
        } catch (_) {
          queue.add({'queue_id': _newId(), 'action': 'delete', 'table': table, 'id': id, 'user_id': uid, 'before': local, 'baseUpdatedAt': remote['updated_at'], 'queued_at': DateTime.now().toUtc().toIso8601String()});
        }
      } else if (useLocal) {
        final merged = <String, dynamic>{...remote, ...local, 'id': id, 'user_id': uid, 'updated_at': DateTime.now().toUtc().toIso8601String()};
        try {
          await supabase.from(table).upsert(merged, onConflict: 'id');
        } catch (_) {
          queue.add({'queue_id': _newId(), 'action': remoteDeleted ? 'insert' : 'update', 'table': table, 'id': id, 'user_id': uid, 'row': merged, 'values': merged, 'baseUpdatedAt': remote['updated_at'], 'queued_at': DateTime.now().toUtc().toIso8601String()});
        }
        cache.add(merged);
      } else if (!remoteDeleted) {
        cache.add(remote);
      }
      await _writeCached(uid, table, cache);
      await _writeQueue(uid, queue);
      final conflicts = await _readConflicts(uid)..removeWhere((c) => c['table'] == table && '${c['id']}' == id);
      await _writeConflicts(uid, conflicts);
    });
  }

}

/// Dual-stage device-local alert system:
/// 1) Pre-task reminder notifications fire ahead of time (e.g. 5m, 15m, 1h, 24h before).
/// 2) Exact-time alarm pops fire right when the scheduled time arrives — both as a
///    high-priority Android full-screen insistent alarm notification (works when the
///    app is closed or screen is off) AND an in-app alarm pop-up when active.
class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();
  final FlutterLocalNotificationsPlugin plugin = FlutterLocalNotificationsPlugin();
  bool _initialized = false;
  bool _permissionRequested = false;
  Future<void>? _syncInFlight;
  bool _syncRequestedWhileRunning = false;
  final ValueNotifier<PlannerEvent?> activeAlarmNotifier = ValueNotifier<PlannerEvent?>(null);
  bool get isAlarmDialogOpen => activeAlarmNotifier.value != null;
  bool _appInForeground = true;
  DateTime _lastResumedAt = DateTime.now();
  Timer? _foregroundWatcher;
  List<PlannerEvent> _trackedEvents = <PlannerEvent>[];
  final Set<String> _firedAlarmKeys = <String>{};
  int? _activeRingingNotificationId;
  void Function(PlannerEvent event)? onAlarmTriggered;

  static const _preChannelId = 'dayflow_pre_reminders_v3';
  static const _alarmChannelId = 'dayflow_exact_alarms_v4';
  static final Int64List _alarmVibrationPattern = Int64List.fromList(<int>[0, 700, 400, 700, 400]);

  void setAppInForeground(bool inForeground) {
    _appInForeground = inForeground;
    if (inForeground) {
      _lastResumedAt = DateTime.now();
    }
  }

  String _alarmKey(PlannerEvent e) => '${e.type}:${e.id ?? ''}:${e.when.toIso8601String()}';

  void showActiveAlarm(PlannerEvent event) {
    if (activeAlarmNotifier.value != null) return;
    activeAlarmNotifier.value = event;
  }

  void clearActiveAlarm() {
    activeAlarmNotifier.value = null;
    unawaited(syncForCurrentUser());
  }

  Future<void> _rememberScheduledAlarm(PlannerEvent e) async {
    final existing = await AppPreferences.loadScheduledAlarms();
    final now = DateTime.now();
    existing.removeWhere((m) {
      final t = DateTime.tryParse('${m['when']}')?.toLocal();
      if (t == null || now.difference(t).inHours > 12) return true;
      return '${m['type']}:${m['id']}' == '${e.type}:${e.id ?? ''}';
    });
    existing.add({
      'id': e.id ?? '',
      'type': e.type,
      'title': e.title,
      'subject': e.subject,
      'when': e.when.toIso8601String(),
    });
    await AppPreferences.saveScheduledAlarms(existing);
  }

  Future<void> dismissAlarm(PlannerEvent event) async {
    final key = _alarmKey(event);
    _firedAlarmKeys.add(key);
    await AppPreferences.markAlarmDismissed(key);
    try {
      if (_activeRingingNotificationId != null) {
        await plugin.cancel(_activeRingingNotificationId!);
        _activeRingingNotificationId = null;
      }
      await plugin.cancel(_stableId('alarm:${event.type}:${event.id ?? ''}'));
      await plugin.cancel(_stableId('snooze:${event.id ?? ''}'));
      await plugin.cancel(_stableId('test:bg_alarm'));
      await plugin.cancel(_stableId('test:alarm'));
      await plugin.cancel(_stableId('fg_alarm:${event.type}:${event.id ?? ''}'));
    } catch (_) {}
  }

  Future<void> initialize() async {
    if (_initialized) return;
    tzdata.initializeTimeZones();
    try {
      final zoneName = await FlutterTimezone.getLocalTimezone();
      tz.setLocalLocation(tz.getLocation(zoneName));
    } catch (_) {
      tz.setLocalLocation(tz.getLocation('UTC'));
    }
    const settings = InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      iOS: DarwinInitializationSettings(),
    );
    await plugin.initialize(
      settings,
      onDidReceiveNotificationResponse: _handleNotificationTap,
      onDidReceiveBackgroundNotificationResponse: notificationTapBackground,
    );
    try {
      final android = plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      if (android != null) {
        await android.createNotificationChannel(
          const AndroidNotificationChannel(
            _preChannelId,
            'Day Flow Pre-Task Reminders',
            description: 'Advance notifications before your tasks, deadlines, and events start',
            importance: Importance.high,
            playSound: true,
            enableVibration: true,
          ),
        );
        await android.createNotificationChannel(
          AndroidNotificationChannel(
            _alarmChannelId,
            'Day Flow Exact Alarms',
            description: 'Full-priority continuous alarm alerts when a task, deadline, or event starts',
            importance: Importance.max,
            playSound: true,
            enableVibration: true,
            vibrationPattern: _alarmVibrationPattern,
            audioAttributesUsage: AudioAttributesUsage.alarm,
          ),
        );
      }
    } catch (e) {
      debugPrint('Could not create Android notification channels: $e');
    }
    _initialized = true;
    try {
      final launchDetails = await plugin.getNotificationAppLaunchDetails();
      if (launchDetails?.didNotificationLaunchApp == true && launchDetails?.notificationResponse != null) {
        Future<void>.delayed(const Duration(milliseconds: 600), () {
          _handleNotificationTap(launchDetails!.notificationResponse!);
        });
      }
    } catch (_) {}
  }

  void _handleNotificationTap(NotificationResponse response) {
    final payload = response.payload;
    if (payload == null || payload.isEmpty) return;
    try {
      final decoded = jsonDecode(payload);
      if (decoded is Map && decoded['stage'] == 'alarm') {
        final event = PlannerEvent(
          id: '${decoded['id'] ?? ''}',
          type: '${decoded['type'] ?? 'Task'}',
          title: '${decoded['title'] ?? 'Scheduled item'}',
          subject: '${decoded['subject'] ?? ''}',
          when: DateTime.tryParse('${decoded['when']}')?.toLocal() ?? DateTime.now(),
        );
        if (response.actionId == 'dismiss_alarm') {
          unawaited(dismissAlarm(event));
          return;
        }
        if (response.actionId == 'snooze_10') {
          unawaited(dismissAlarm(event));
          unawaited(scheduleSnooze(event, minutes: 10));
          return;
        }
        unawaited(_openAlarmIfNotDismissed(event));
      }
    } catch (_) {}
  }

  Future<void> _openAlarmIfNotDismissed(PlannerEvent event) async {
    final key = _alarmKey(event);
    final dismissed = await AppPreferences.dismissedAlarms();
    if (dismissed.contains(key)) return;
    _firedAlarmKeys.add(key);
    // Keep the insistent alarm notification ringing & vibrating until the user taps Dismiss or Snooze!
    _activeRingingNotificationId = _stableId('alarm:${event.type}:${event.id ?? ''}');
    showActiveAlarm(event);
  }

  Future<bool> areNotificationsEnabled() async {
    await initialize();
    try {
      final android = plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      if (android == null) return true;
      return await android.areNotificationsEnabled() ?? true;
    } catch (_) {
      return true;
    }
  }

  Future<bool> canScheduleExactAlarms() async {
    await initialize();
    try {
      final android = plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      if (android == null) return true;
      return await android.canScheduleExactNotifications() ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> requestPermissionsExplicitly() async {
    await initialize();
    _permissionRequested = false;
    await _requestPermission();
  }

  Future<void> requestFullScreenAlarmPermission() async {
    await initialize();
    try {
      final android = plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      await android?.requestFullScreenIntentPermission();
    } catch (e) {
      debugPrint('Full-screen intent permission request was unavailable: $e');
    }
  }

  Future<bool> checkActiveAlarmOnResume() async {
    await initialize();
    if (isAlarmDialogOpen) return true;
    try {
      final dismissed = await AppPreferences.dismissedAlarms();
      final now = DateTime.now();

      // 1) Check Android's active notifications (match any DayFlow alarm channel OR ⏰ prefix!)
      final active = await plugin.getActiveNotifications();
      final activeAlarm = active.where((n) {
        final ch = (n.channelId ?? '').toLowerCase();
        final t = n.title ?? '';
        return ch.contains('exact_alarm') || t.startsWith('⏰');
      }).toList();

      // 2) Also check persisted scheduled alarms (handles cold start when _trackedEvents is empty!)
      final persisted = await AppPreferences.loadScheduledAlarms();
      PlannerEvent? duePersisted;
      for (final raw in persisted) {
        final when = DateTime.tryParse('${raw['when']}')?.toLocal();
        if (when == null) continue;
        final diff = now.difference(when).inSeconds;
        if (diff >= -3 && diff <= 120) {
          final ev = PlannerEvent(
            id: '${raw['id'] ?? ''}',
            type: '${raw['type'] ?? 'Task'}',
            title: '${raw['title'] ?? 'Scheduled Alarm'}',
            subject: '${raw['subject'] ?? ''}',
            when: when,
          );
          if (!dismissed.contains(_alarmKey(ev))) {
            duePersisted = ev;
            break;
          }
        }
      }

      if (activeAlarm.isEmpty && duePersisted == null) return false;

      PlannerEvent event;
      if (duePersisted != null) {
        event = duePersisted;
      } else {
        final n = activeAlarm.first;
        final cleanTitle = (n.title ?? 'Scheduled Alarm')
            .replaceFirst(RegExp(r'^⏰\s*(DayFlow Alarm:|Snoozed Alarm:|Task Alarm:|Deadline Alarm:|Event Alarm:)?\s*'), '')
            .trim();
        event = PlannerEvent(
          id: 'active_${n.id ?? now.millisecondsSinceEpoch}',
          type: 'Task',
          title: cleanTitle.isEmpty ? 'Scheduled Alarm' : cleanTitle,
          subject: n.body ?? '',
          when: now,
        );
      }

      final key = _alarmKey(event);
      if (dismissed.contains(key)) return false;
      _firedAlarmKeys.add(key);
      if (activeAlarm.isNotEmpty) {
        _activeRingingNotificationId = activeAlarm.first.id;
      }
      showActiveAlarm(event);
      return true;
    } catch (e) {
      debugPrint('Could not check active alarm on resume: $e');
      return false;
    }
  }

  Future<void> _requestPermission() async {
    if (_permissionRequested) return;
    _permissionRequested = true;
    try {
      final android = plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      await android?.requestNotificationsPermission();
      await android?.requestExactAlarmsPermission();
      await android?.requestFullScreenIntentPermission();
      await plugin
          .resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()
          ?.requestPermissions(alert: true, badge: true, sound: true);
    } catch (e) {
      _permissionRequested = false;
      debugPrint('Notification permission request was unavailable: $e');
    }
  }

  int _stableId(String source) {
    var hash = 0x811C9DC5;
    for (final code in source.codeUnits) {
      hash ^= code;
      hash = (hash * 0x01000193) & 0x7fffffff;
    }
    return hash == 0 ? 1 : hash;
  }

  NotificationDetails _preReminderDetails() => const NotificationDetails(
        android: AndroidNotificationDetails(
          _preChannelId,
          'Day Flow Pre-Task Reminders',
          channelDescription: 'Advance notifications before your tasks, deadlines, and events start',
          importance: Importance.high,
          priority: Priority.high,
          category: AndroidNotificationCategory.reminder,
          playSound: true,
          enableVibration: true,
          visibility: NotificationVisibility.public,
        ),
        iOS: DarwinNotificationDetails(presentAlert: true, presentSound: true, presentBadge: true),
      );

  NotificationDetails _alarmDetails() => NotificationDetails(
        android: AndroidNotificationDetails(
          _alarmChannelId,
          'Day Flow Exact Alarms',
          channelDescription: 'Full-priority alarm alerts when a task, deadline, or event starts',
          importance: Importance.max,
          priority: Priority.max,
          fullScreenIntent: true,
          category: AndroidNotificationCategory.alarm,
          audioAttributesUsage: AudioAttributesUsage.alarm,
          additionalFlags: Int32List.fromList(<int>[4]), // FLAG_INSISTENT (loops sound & vibration until cancelled)
          playSound: true,
          enableVibration: true,
          vibrationPattern: _alarmVibrationPattern,
          ongoing: true,
          autoCancel: false,
          visibility: NotificationVisibility.public,
          ticker: 'Day Flow Alarm',
          actions: const <AndroidNotificationAction>[
            AndroidNotificationAction('snooze_10', 'Snooze 10m', showsUserInterface: true, cancelNotification: true),
            AndroidNotificationAction('dismiss_alarm', 'Dismiss', cancelNotification: true),
          ],
        ),
        iOS: const DarwinNotificationDetails(presentAlert: true, presentSound: true, presentBadge: true),
      );

  Future<void> _zonedScheduleSafe({
    required int id,
    required String title,
    required String body,
    required DateTime when,
    required NotificationDetails details,
    required bool preferExact,
    required String payload,
  }) async {
    final target = tz.TZDateTime.from(when, tz.local);
    if (preferExact) {
      try {
        await plugin.zonedSchedule(
          id,
          title,
          body,
          target,
          details,
          androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
          payload: payload,
        );
        return;
      } catch (e) {
        debugPrint('Exact alarm unavailable, falling back to inexact schedule: $e');
      }
    }
    await plugin.zonedSchedule(
      id,
      title,
      body,
      target,
      details,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      payload: payload,
    );
  }

  Future<void> _scheduleEvent({
    required String id,
    required String type,
    required String title,
    required String subject,
    required DateTime when,
    required bool remindersOn,
    required bool alarmOnForItem,
    required List<int> preMinutes,
  }) async {
    final now = DateTime.now();
    if (!when.isAfter(now)) return;
    final prettyTime = DateFormat(AppPreferences.use24HourTime ? 'EEE, d MMM • HH:mm' : 'EEE, d MMM • h:mm a').format(when);

    if (remindersOn) {
      final preDetails = _preReminderDetails();
      for (final offsetMin in preMinutes) {
        final reminderTime = when.subtract(Duration(minutes: offsetMin));
        if (!reminderTime.isAfter(now)) continue;
        final label = AppPreferences.formatOffsetLabel(offsetMin);
        final payload = jsonEncode({'stage': 'pre', 'type': type, 'id': id, 'title': title, 'subject': subject, 'when': when.toIso8601String()});
        await _zonedScheduleSafe(
          id: _stableId('pre:$type:$id:$offsetMin'),
          title: 'Upcoming ${displayEventType(type)} ($label)',
          body: '$title • Starts $prettyTime',
          when: reminderTime,
          details: preDetails,
          preferExact: offsetMin <= 60,
          payload: payload,
        );
      }
    }

    if (alarmOnForItem) {
      await _rememberScheduledAlarm(PlannerEvent(id: id, type: type, title: title, subject: subject, when: when));
      final alarmPayload = jsonEncode({'stage': 'alarm', 'type': type, 'id': id, 'title': title, 'subject': subject, 'when': when.toIso8601String()});
      await _zonedScheduleSafe(
        id: _stableId('alarm:$type:$id'),
        title: '⏰ ${displayEventType(type)} Alarm: $title',
        body: 'It\'s time! Scheduled for $prettyTime${subject.isNotEmpty ? ' • $subject' : ''}.',
        when: when,
        details: _alarmDetails(),
        preferExact: true,
        payload: alarmPayload,
      );
    } else if (remindersOn) {
      final startVerb = type == 'Assignment' ? 'due now' : 'starting now';
      final startPayload = jsonEncode({'stage': 'start', 'type': type, 'id': id, 'title': title, 'subject': subject, 'when': when.toIso8601String()});
      await _zonedScheduleSafe(
        id: _stableId('start:$type:$id'),
        title: '${displayEventType(type)} $startVerb: $title',
        body: '$prettyTime${subject.isNotEmpty ? ' • $subject' : ''}',
        when: when,
        details: _preReminderDetails(),
        preferExact: true,
        payload: startPayload,
      );
    }
  }

  Future<void> scheduleSnooze(PlannerEvent event, {int minutes = 10}) async {
    await initialize();
    await _requestPermission();
    final snoozeTime = DateTime.now().add(Duration(minutes: minutes));
    final snoozed = PlannerEvent(
      id: '${event.id ?? 'snooze'}_snooze_${snoozeTime.millisecondsSinceEpoch}',
      type: event.type,
      title: event.title,
      subject: event.subject,
      priority: event.priority,
      when: snoozeTime,
    );
    _trackedEvents.add(snoozed);
    await _rememberScheduledAlarm(snoozed);
    final payload = jsonEncode({
      'stage': 'alarm',
      'type': snoozed.type,
      'id': snoozed.id,
      'title': snoozed.title,
      'subject': snoozed.subject,
      'when': snoozeTime.toIso8601String(),
    });
    await _zonedScheduleSafe(
      id: _stableId('snooze:${snoozed.id}'),
      title: '⏰ Snoozed Alarm: ${snoozed.title}',
      body: 'Snooze finished — time to jump in!',
      when: snoozeTime,
      details: _alarmDetails(),
      preferExact: true,
      payload: payload,
    );
  }

  Future<void> scheduleBackgroundTestAlarm({int seconds = 10}) async {
    await initialize();
    await _requestPermission();
    final when = DateTime.now().add(Duration(seconds: seconds));
    final sample = PlannerEvent(
      id: 'bg_test_${when.millisecondsSinceEpoch}',
      type: 'Task',
      title: 'Background Alarm Test',
      subject: 'Day Flow Exact Alarm',
      when: when,
    );
    _trackedEvents.add(sample);
    await _rememberScheduledAlarm(sample);
    final payload = jsonEncode({
      'stage': 'alarm',
      'type': sample.type,
      'id': sample.id,
      'title': sample.title,
      'subject': sample.subject,
      'when': when.toIso8601String(),
    });
    await _zonedScheduleSafe(
      id: _stableId('test:bg_alarm'),
      title: '⏰ Day Flow Alarm: ${sample.title}',
      body: 'Background alarm fired on time! Tap to open or Snooze.',
      when: when,
      details: _alarmDetails(),
      preferExact: true,
      payload: payload,
    );
  }

  Future<void> sendTestPreReminder() async {
    await initialize();
    await _requestPermission();
    await plugin.show(
      _stableId('test:pre'),
      'Upcoming Task (15 min before)',
      'This is how your pre-task notification looks before a task starts.',
      _preReminderDetails(),
      payload: jsonEncode({'stage': 'pre', 'type': 'Task', 'id': 'test_pre', 'title': 'Sample Task', 'when': DateTime.now().add(const Duration(minutes: 15)).toIso8601String()}),
    );
  }

  Future<void> sendTestAlarm() async {
    await initialize();
    await _requestPermission();
    final now = DateTime.now();
    final sample = PlannerEvent(id: 'test_alarm_${now.millisecondsSinceEpoch}', type: 'Task', title: 'Sample Scheduled Task', subject: 'Day Flow Test', when: now);
    await plugin.show(
      _stableId('test:alarm'),
      '⏰ Task Alarm: ${sample.title}',
      'It\'s time! Tap to open DayFlow alarm controls.',
      _alarmDetails(),
      payload: jsonEncode({'stage': 'alarm', 'type': sample.type, 'id': sample.id, 'title': sample.title, 'subject': sample.subject, 'when': now.toIso8601String()}),
    );
    onAlarmTriggered?.call(sample);
  }

  void startForegroundAlarmWatcher() {
    _foregroundWatcher?.cancel();
    _foregroundWatcher = Timer.periodic(const Duration(seconds: 4), (_) {
      unawaited(_checkDueForegroundAlarms());
    });
  }

  void stopForegroundAlarmWatcher() {
    _foregroundWatcher?.cancel();
    _foregroundWatcher = null;
  }

  Future<void> _checkDueForegroundAlarms() async {
    if (!_appInForeground || isAlarmDialogOpen || currentUid() == null) return;
    if (!await AppPreferences.alarmEnabled()) return;
    final now = DateTime.now();
    final dismissed = await AppPreferences.dismissedAlarms();
    for (final event in List<PlannerEvent>.from(_trackedEvents)) {
      final key = _alarmKey(event);
      if (_firedAlarmKeys.contains(key) || dismissed.contains(key)) continue;
      // Only pop in-app if the alarm became due while the app was ALREADY in foreground.
      // If it already fired while the user was outside the app, don't re-pop on app reopen!
      if (event.when.isBefore(_lastResumedAt)) {
        _firedAlarmKeys.add(key);
        continue;
      }
      final diffSec = now.difference(event.when).inSeconds;
      if (diffSec >= 0 && diffSec <= 60) {
        _firedAlarmKeys.add(key);
        final fgId = _stableId('fg_alarm:${event.type}:${event.id ?? ''}');
        _activeRingingNotificationId = fgId;
        try {
          await plugin.show(
            fgId,
            '⏰ ${displayEventType(event.type)} Alarm: ${event.title}',
            'It\'s time! Tap Dismiss or Snooze.',
            _alarmDetails(),
            payload: jsonEncode({
              'stage': 'alarm',
              'type': event.type,
              'id': event.id ?? '',
              'title': event.title,
              'subject': event.subject,
              'when': event.when.toIso8601String(),
            }),
          );
        } catch (_) {}
        onAlarmTriggered?.call(event);
        break;
      }
    }
  }

  Future<void> syncForCurrentUser() {
    final active = _syncInFlight;
    if (active != null) {
      _syncRequestedWhileRunning = true;
      return active;
    }
    final next = _syncNotificationsForCurrentUser();
    _syncInFlight = next;
    return next.whenComplete(() {
      if (!identical(_syncInFlight, next)) return;
      _syncInFlight = null;
      if (_syncRequestedWhileRunning) {
        _syncRequestedWhileRunning = false;
        unawaited(syncForCurrentUser());
      }
    });
  }

  Future<void> _syncNotificationsForCurrentUser() async {
    final uid = currentUid();
    if (uid == null || isAlarmDialogOpen || _activeRingingNotificationId != null) return;
    try {
      await initialize();
      final remindersOn = await AppPreferences.remindersEnabled();
      final globalAlarmsOn = await AppPreferences.alarmEnabled();
      final itemAlarms = await AppPreferences.loadItemAlarms();
      if (!remindersOn && !globalAlarmsOn) {
        _trackedEvents = <PlannerEvent>[];
        await plugin.cancelAll();
        return;
      }
      await _requestPermission();
      final preMinutes = await AppPreferences.preReminderMinutes();
      final results = await Future.wait<dynamic>([
        PlannerRepository.selectRows('study_tasks'),
        PlannerRepository.selectRows('assignments'),
        PlannerRepository.selectRows('exams'),
      ]);
      await plugin.cancelAll();
      final tracked = <PlannerEvent>[];
      final now = DateTime.now();

      for (final raw in results[0] as List) {
        final row = Map<String, dynamic>.from(raw as Map);
        if (row['status'] == 'completed' || row['status'] == 'skipped' || row['status'] == 'postponed' || row['id'] == null) continue;
        final when = DateTime.tryParse('${row['scheduled_at']}')?.toLocal();
        final id = '${row['id']}';
        final hasAlarm = globalAlarmsOn && itemAlarms.contains(AppPreferences.itemAlarmKey('Task', id));
        if (when != null) {
          if (hasAlarm && when.isAfter(now)) {
            tracked.add(PlannerEvent(id: id, type: 'Task', title: '${row['title'] ?? 'Task'}', subject: '${row['subject'] ?? ''}', priority: '${row['priority'] ?? 'medium'}', when: when));
          }
          await _scheduleEvent(id: id, type: 'Task', title: '${row['title'] ?? 'Task'}', subject: '${row['subject'] ?? ''}', when: when, remindersOn: remindersOn, alarmOnForItem: hasAlarm, preMinutes: preMinutes);
        }
      }
      for (final raw in results[1] as List) {
        final row = Map<String, dynamic>.from(raw as Map);
        if (row['status'] == 'completed' || row['status'] == 'submitted' || row['id'] == null) continue;
        final when = DateTime.tryParse('${row['due_at']}')?.toLocal();
        final id = '${row['id']}';
        final hasAlarm = globalAlarmsOn && itemAlarms.contains(AppPreferences.itemAlarmKey('Assignment', id));
        if (when != null) {
          if (hasAlarm && when.isAfter(now)) {
            tracked.add(PlannerEvent(id: id, type: 'Assignment', title: '${row['title'] ?? 'Deadline'}', subject: '${row['subject'] ?? ''}', priority: '${row['priority'] ?? 'medium'}', when: when));
          }
          await _scheduleEvent(id: id, type: 'Assignment', title: '${row['title'] ?? 'Deadline'}', subject: '${row['subject'] ?? ''}', when: when, remindersOn: remindersOn, alarmOnForItem: hasAlarm, preMinutes: preMinutes);
        }
      }
      for (final raw in results[2] as List) {
        final row = Map<String, dynamic>.from(raw as Map);
        if (row['id'] == null) continue;
        final when = DateTime.tryParse('${row['starts_at']}')?.toLocal();
        final id = '${row['id']}';
        final hasAlarm = globalAlarmsOn && itemAlarms.contains(AppPreferences.itemAlarmKey('Exam', id));
        if (when != null) {
          if (hasAlarm && when.isAfter(now)) {
            tracked.add(PlannerEvent(id: id, type: 'Exam', title: '${row['title'] ?? 'Event'}', subject: '${row['subject'] ?? ''}', priority: 'high', when: when));
          }
          await _scheduleEvent(id: id, type: 'Exam', title: '${row['title'] ?? 'Event'}', subject: '${row['subject'] ?? ''}', when: when, remindersOn: remindersOn, alarmOnForItem: hasAlarm, preMinutes: preMinutes);
        }
      }
      // Schedule Note Countdown alarms & 1h / 1d reminders
      try {
        final noteElementsMap = await NotesRepository.fetchAllElementsByBoard();
        for (final entry in noteElementsMap.entries) {
          for (final el in entry.value) {
            if (el.type != NoteElementType.timer || el.data['mode'] != 'date_countdown') continue;
            final target = DateTime.tryParse('${el.data['target_at']}')?.toLocal();
            if (target == null || !target.isAfter(now)) continue;
            final label = '${el.data['label'] ?? 'Countdown'}'.trim();
            final title = label.isEmpty ? 'Countdown' : label;
            final alarmOnEnd = el.data['alarm_on_end'] == true;
            final notify1h = el.data['notify_1h'] == true;
            final notify1d = el.data['notify_1d'] == true;
            final prettyTime = DateFormat(AppPreferences.use24HourTime ? 'EEE, d MMM • HH:mm' : 'EEE, d MMM • h:mm a').format(target);

            if (alarmOnEnd) {
              final ev = PlannerEvent(id: el.id, type: 'Countdown', title: title, subject: 'Note Countdown', priority: 'high', when: target);
              tracked.add(ev);
              await _rememberScheduledAlarm(ev);
              final payload = jsonEncode({'stage': 'alarm', 'type': 'Countdown', 'id': el.id, 'title': title, 'subject': 'Note Countdown', 'when': target.toIso8601String()});
              await _zonedScheduleSafe(
                id: _stableId('alarm:Countdown:${el.id}'),
                title: '⏰ Countdown Ended: $title',
                body: 'Your note countdown reached zero ($prettyTime).',
                when: target,
                details: _alarmDetails(),
                preferExact: true,
                payload: payload,
              );
            }
            if (notify1h) {
              final at1h = target.subtract(const Duration(hours: 1));
              if (at1h.isAfter(now)) {
                await _zonedScheduleSafe(
                  id: _stableId('pre:Countdown:${el.id}:60'),
                  title: '⏳ 1 hour left: $title',
                  body: 'Ends at $prettyTime',
                  when: at1h,
                  details: _preReminderDetails(),
                  preferExact: true,
                  payload: jsonEncode({'stage': 'pre', 'type': 'Countdown', 'id': el.id, 'title': title, 'when': target.toIso8601String()}),
                );
              }
            }
            if (notify1d) {
              final at1d = target.subtract(const Duration(days: 1));
              if (at1d.isAfter(now)) {
                await _zonedScheduleSafe(
                  id: _stableId('pre:Countdown:${el.id}:1440'),
                  title: '📅 1 day left: $title',
                  body: 'Ends $prettyTime',
                  when: at1d,
                  details: _preReminderDetails(),
                  preferExact: false,
                  payload: jsonEncode({'stage': 'pre', 'type': 'Countdown', 'id': el.id, 'title': title, 'when': target.toIso8601String()}),
                );
              }
            }
          }
        }
      } catch (e) {
        debugPrint('Note countdown alert scheduling skipped: $e');
      }

      tracked.sort((a, b) => a.when.compareTo(b.when));
      _trackedEvents = tracked;
    } catch (e) {
      debugPrint('Notification scheduling skipped: $e');
    }
  }
}

class DashboardPage extends StatefulWidget {
  final void Function(int tab, {String? filter}) onNavigate;
  const DashboardPage({super.key, required this.onNavigate});
  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  bool loading = true;
  String? error;
  List<Map<String, dynamic>> tasks = [], assignments = [], exams = [], sessions = [];
  List<NoteBoard> noteBoards = [];
  Map<String, List<NoteElement>> noteElementsByBoard = {};
  Set<String> pendingNoteIds = {};
  String displayName = 'there';
  late DateTime calendarMonth;
  DateTime selectedDate = DateTime.now();
  String calendarView = 'Month';

  @override
  void initState() {
    super.initState();
    calendarMonth = DateTime.now();
    load();
  }

  Future<void> load() async {
    try {
      final uid = currentUid()!;
      final results = await Future.wait<dynamic>([
        AppPreferences.loadItemAlarms(),
        PlannerRepository.selectRows('study_tasks', orderBy: 'scheduled_at'),
        PlannerRepository.selectRows('assignments', orderBy: 'due_at'),
        PlannerRepository.selectRows('exams', orderBy: 'starts_at'),
        PlannerRepository.selectRows('study_sessions', orderBy: 'started_at', ascending: false),
        ProfileRepository.fetchProfile(uid),
        NotesRepository.fetchBoards().catchError((_) => <NoteBoard>[]),
        NotesRepository.fetchAllElementsByBoard().catchError((_) => <String, List<NoteElement>>{}),
        NotesRepository.pendingBoardIds().catchError((_) => <String>{}),
      ]);
      final profile = results[5] as Map<String, dynamic>?;
      if (!mounted) return;
      setState(() {
        tasks = (results[1] as List).map((item) => Map<String, dynamic>.from(item as Map)).toList();
        assignments = (results[2] as List).map((item) => Map<String, dynamic>.from(item as Map)).toList();
        exams = (results[3] as List).map((item) => Map<String, dynamic>.from(item as Map)).toList();
        sessions = (results[4] as List).take(30).map((item) => Map<String, dynamic>.from(item as Map)).toList();
        noteBoards = (results[6] as List<NoteBoard>).where((b) => !b.archived).toList()..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
        noteElementsByBoard = results[7] as Map<String, List<NoteElement>>;
        pendingNoteIds = results[8] as Set<String>;
        final fullName = (profile?['display_name'] as String?)?.trim();
        displayName = fullName == null || fullName.isEmpty ? 'there' : fullName.split(RegExp(r'\s+')).first;
        loading = false;
        error = null;
      });
    } catch (e) {
      if (mounted) setState(() { loading = false; error = 'Could not refresh your overview right now. Tap retry to try again.'; });
    }
  }

  String _greeting(DateTime now) {
    if (now.hour < 12) return 'Good morning';
    if (now.hour < 17) return 'Good afternoon';
    return 'Good evening';
  }

  @override
  Widget build(BuildContext context) {
    final today = DateTime.now();
    bool isToday(String? raw) {
      final d = DateTime.tryParse('$raw')?.toLocal();
      return d != null && d.year == today.year && d.month == today.month && d.day == today.day;
    }

    final todayAll = tasks.where((t) => t['status'] != 'skipped' && t['status'] != 'postponed' && isToday(t['scheduled_at']?.toString())).toList();
    final todayDone = todayAll.where((t) => t['status'] == 'completed').length;
    final todayRemaining = todayAll.length - todayDone;
    final todayProgress = todayAll.isEmpty ? 0.0 : (todayDone / todayAll.length).clamp(0.0, 1.0).toDouble();
    final seconds = sessions.fold<int>(0, (sum, s) => sum + ((s['duration_seconds'] as num?)?.toInt() ?? 0));
    final hours = seconds / 3600;
    final upcoming = _upcomingEvents();
    final nextUp = upcoming.isEmpty ? null : upcoming.first;
    final activeTaskCount = tasks.where((t) => t['status'] != 'completed' && t['status'] != 'skipped' && t['status'] != 'postponed').length;
    final pendingDeadlines = assignments.where((a) => a['status'] != 'completed' && a['status'] != 'submitted').length;
    final upcomingEventsCount = exams.where((e) {
      final d = DateTime.tryParse('${e['starts_at']}')?.toLocal();
      return d != null && d.isAfter(today);
    }).length;
    final alarmsSetCount = upcoming.where((e) => e.id != null && AppPreferences.isItemAlarmEnabledSync(e.type, e.id!)).length;

    return RefreshIndicator(
      onRefresh: load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(18, 6, 18, 28),
        children: [
          if (error != null)
            Card(
              color: panel2,
              child: ListTile(
                leading: Icon(Icons.cloud_off_outlined, color: orange),
                title: const Text('Some overview data could not load'),
                subtitle: Text(error!, style: TextStyle(color: mutedText)),
                trailing: IconButton(tooltip: 'Retry', onPressed: load, icon: const Icon(Icons.refresh_rounded)),
              ),
            ),
          // Modern Clean Greeting + Progress Card
          Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: heroGradient, begin: Alignment.topLeft, end: Alignment.bottomRight),
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: AppPreferences.palette.isLight ? accent.withValues(alpha: .16) : Colors.white.withValues(alpha: .08)),
              boxShadow: [BoxShadow(color: AppPreferences.palette.cardShadow, blurRadius: 24, offset: const Offset(0, 10))],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            DateFormat('EEEE, d MMM').format(today).toUpperCase(),
                            style: TextStyle(fontSize: 11, letterSpacing: 1.4, fontWeight: FontWeight.w800, color: heroMuted),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '${_greeting(today)}, $displayName',
                            style: TextStyle(fontSize: 25, fontWeight: FontWeight.w900, letterSpacing: -.6, color: heroForeground, height: 1.15),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 64,
                      height: 64,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          SizedBox.expand(
                            child: CircularProgressIndicator(
                              value: todayAll.isEmpty ? .06 : todayProgress,
                              strokeWidth: 6.5,
                              strokeCap: StrokeCap.round,
                              backgroundColor: heroForeground.withValues(alpha: .14),
                              valueColor: AlwaysStoppedAnimation(mint),
                            ),
                          ),
                          Text('${(todayProgress * 100).round()}%', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w900, color: heroForeground)),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
                  decoration: BoxDecoration(
                    color: (AppPreferences.palette.isLight ? Colors.white : Colors.black).withValues(alpha: .22),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Row(
                    children: [
                      Expanded(child: _heroStat('$todayRemaining', 'Left today', accent)),
                      Container(width: 1, height: 28, color: heroForeground.withValues(alpha: .12)),
                      Expanded(child: _heroStat('${hours.toStringAsFixed(1)}h', 'Tracked', mint)),
                      Container(width: 1, height: 28, color: heroForeground.withValues(alpha: .12)),
                      Expanded(child: _heroStat('$alarmsSetCount', 'Alarms set', orange)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // Spotlight Next Up Card
          if (nextUp != null) ...[
            const SizedBox(height: 14),
            Card(
              child: InkWell(
                borderRadius: BorderRadius.circular(22),
                onTap: () => widget.onNavigate(
                  1,
                  filter: nextUp.type == 'Task' ? 'Tasks' : nextUp.type == 'Assignment' ? 'Deadlines' : 'Events',
                ),
                child: Padding(
                  padding: const EdgeInsets.all(15),
                  child: Row(
                    children: [
                      Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(color: nextUp.color.withValues(alpha: .15), borderRadius: BorderRadius.circular(15)),
                        child: Icon(
                          nextUp.id != null && AppPreferences.isItemAlarmEnabledSync(nextUp.type, nextUp.id!)
                              ? Icons.alarm_on_rounded
                              : nextUp.type == 'Task'
                                  ? Icons.task_alt_rounded
                                  : nextUp.type == 'Assignment'
                                      ? Icons.flag_circle_outlined
                                      : Icons.event_rounded,
                          color: nextUp.color,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('NEXT UP • ${displayEventType(nextUp.type).toUpperCase()}', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1.0, color: nextUp.color)),
                            const SizedBox(height: 3),
                            Text(nextUp.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5)),
                            const SizedBox(height: 2),
                            Text(dateTimeLabel(nextUp.when), style: TextStyle(color: mutedText, fontSize: 12, fontWeight: FontWeight.w600)),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(color: nextUp.color.withValues(alpha: .14), borderRadius: BorderRadius.circular(999)),
                        child: Text(relativeCountdownLabel(nextUp.when), style: TextStyle(color: nextUp.color, fontSize: 11.5, fontWeight: FontWeight.w900)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
          if (AppPreferences.showWorkspaceTilesOnDashboard) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: _pillStatTile(Icons.task_alt_rounded, 'Tasks', '$activeTaskCount', accent, () => widget.onNavigate(1, filter: 'Tasks'))),
                const SizedBox(width: 8),
                Expanded(child: _pillStatTile(Icons.flag_circle_outlined, 'Deadlines', '$pendingDeadlines', mint, () => widget.onNavigate(1, filter: 'Deadlines'))),
                const SizedBox(width: 8),
                Expanded(child: _pillStatTile(Icons.event_rounded, 'Events', '$upcomingEventsCount', orange, () => widget.onNavigate(1, filter: 'Events'))),
                const SizedBox(width: 8),
                Expanded(child: _pillStatTile(Icons.dashboard_customize_outlined, 'Notes', '${noteBoards.length}', const Color(0xFF0EA5E9), () => widget.onNavigate(2))),
              ],
            ),
          ],
          const SizedBox(height: 22),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Recent notes', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, letterSpacing: -.3)),
                    const SizedBox(height: 2),
                    Text('Jump back into your visual boards', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: subtleText, fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: () => widget.onNavigate(2),
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                child: const Text('All notes', style: TextStyle(fontWeight: FontWeight.w800)),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _recentNotesStrip(),
          if (AppPreferences.showCalendarOnDashboard) ...[
            const SizedBox(height: 22),
            _sectionHeader('Calendar', 'Tap a day or drag to reschedule'),
            const SizedBox(height: 10),
            _calendarCard(),
          ],
          if (AppPreferences.showComingUpOnDashboard) ...[
            const SizedBox(height: 22),
            _sectionHeader('Coming up', 'Next on your schedule'),
            const SizedBox(height: 10),
            if (loading)
              const Center(child: Padding(padding: EdgeInsets.all(30), child: CircularProgressIndicator()))
            else
              ...upcoming.take(4).map((event) => _compactItem(event)),
            if (!loading && upcoming.isEmpty)
              const EmptyState(
                icon: Icons.event_available_rounded,
                title: 'Your schedule is clear',
                subtitle: 'Tap + above to add a task, deadline, or event.',
              ),
          ],
        ],
      ),
    );
  }

  Widget _recentNotesStrip() {
    if (noteBoards.isEmpty) {
      return Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: () => widget.onNavigate(2),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(color: accent.withValues(alpha: .15), borderRadius: BorderRadius.circular(14)),
                  child: Icon(Icons.dashboard_customize_outlined, color: accent, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Create your first visual note', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5)),
                      const SizedBox(height: 2),
                      Text('Organize ideas, tables, images, timers & sketches', style: TextStyle(color: mutedText, fontSize: 12)),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: subtleText),
              ],
            ),
          ),
        ),
      );
    }

    return SizedBox(
      height: 152,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: noteBoards.take(6).length,
        separatorBuilder: (_, __) => const SizedBox(width: 10),
        itemBuilder: (ctx, i) {
          final b = noteBoards[i];
          final els = (noteElementsByBoard[b.id] ?? const <NoteElement>[]).where((e) => e.type != NoteElementType.drawing).toList();
          String preview = b.description.trim();
          if (preview.isEmpty) {
            for (final e in els) {
              if (e.type == NoteElementType.text || e.type == NoteElementType.sticky) {
                final t = '${e.data['heading'] ?? ''} ${e.data['text'] ?? ''}'.trim();
                if (t.isNotEmpty) {
                  preview = t;
                  break;
                }
              }
            }
          }
          if (preview.isEmpty) preview = '${els.length} canvas items';
          return SizedBox(
            width: 206,
            child: Card(
              margin: EdgeInsets.zero,
              child: InkWell(
                borderRadius: BorderRadius.circular(22),
                onTap: () async {
                  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => NoteCanvasPage(initialBoard: b)));
                  await load();
                },
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(color: accent.withValues(alpha: .14), borderRadius: BorderRadius.circular(999)),
                              child: Text(b.folder, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: accent, fontSize: 10.5, fontWeight: FontWeight.w800)),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Icon(
                            pendingNoteIds.contains(b.id) ? Icons.cloud_upload_outlined : Icons.cloud_done_outlined,
                            size: 13.5,
                            color: pendingNoteIds.contains(b.id) ? orange : mint.withValues(alpha: .85),
                          ),
                          const SizedBox(width: 5),
                          Text(DateFormat('d MMM').format(b.updatedAt), style: TextStyle(color: subtleText, fontSize: 10.5, fontWeight: FontWeight.w700)),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(b.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14.5)),
                      const SizedBox(height: 5),
                      Expanded(
                        child: Text(preview, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: mutedText, fontSize: 12, height: 1.35)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  List<PlannerEvent> _upcomingEvents() {
    final now = DateTime.now();
    final events = <PlannerEvent>[];
    for (final t in tasks) {
      final d = DateTime.tryParse('${t['scheduled_at']}')?.toLocal();
      if (d != null && !d.isBefore(now) && t['status'] != 'completed' && t['status'] != 'skipped' && t['status'] != 'postponed') {
        events.add(PlannerEvent(type: 'Task', title: '${t['title'] ?? 'Task'}', when: d, priority: '${t['priority'] ?? 'medium'}', subject: '${t['subject'] ?? ''}', id: '${t['id']}', durationMinutes: (t['estimated_minutes'] as num?)?.toInt() ?? 25));
      }
    }
    for (final a in assignments) {
      final d = DateTime.tryParse('${a['due_at']}')?.toLocal();
      if (d != null && !d.isBefore(now) && a['status'] != 'completed' && a['status'] != 'submitted') {
        events.add(PlannerEvent(type: 'Assignment', title: '${a['title'] ?? 'Deadline'}', when: d, priority: '${a['priority'] ?? 'medium'}', subject: '${a['subject'] ?? ''}', id: '${a['id']}'));
      }
    }
    for (final e in exams) {
      final d = DateTime.tryParse('${e['starts_at']}')?.toLocal();
      if (d != null && !d.isBefore(now)) {
        events.add(PlannerEvent(type: 'Exam', title: '${e['title'] ?? 'Event'}', when: d, priority: 'high', subject: '${e['subject'] ?? ''}', id: '${e['id']}'));
      }
    }
    events.sort((a, b) => a.when.compareTo(b.when));
    return events;
  }

  List<PlannerEvent> _eventsForDate(DateTime date) {
    bool sameDay(DateTime? d) => d != null && d.year == date.year && d.month == date.month && d.day == date.day;
    final events = <PlannerEvent>[];
    for (final row in tasks) {
      final when = DateTime.tryParse('${row['scheduled_at']}')?.toLocal();
      if (sameDay(when) && row['status'] != 'completed' && row['status'] != 'skipped' && row['status'] != 'postponed') {
        events.add(PlannerEvent(type: 'Task', title: '${row['title'] ?? 'Task'}', when: when!, priority: '${row['priority'] ?? 'medium'}', subject: '${row['subject'] ?? ''}', id: '${row['id']}', durationMinutes: (row['estimated_minutes'] as num?)?.toInt() ?? 25));
      }
    }
    for (final row in assignments) {
      final when = DateTime.tryParse('${row['due_at']}')?.toLocal();
      if (sameDay(when) && row['status'] != 'completed' && row['status'] != 'submitted') {
        events.add(PlannerEvent(type: 'Assignment', title: '${row['title'] ?? 'Deadline'}', when: when!, priority: '${row['priority'] ?? 'medium'}', subject: '${row['subject'] ?? ''}', id: '${row['id']}'));
      }
    }
    for (final row in exams) {
      final when = DateTime.tryParse('${row['starts_at']}')?.toLocal();
      if (sameDay(when)) {
        events.add(PlannerEvent(type: 'Exam', title: '${row['title'] ?? 'Event'}', when: when!, priority: 'high', subject: '${row['subject'] ?? ''}', id: '${row['id']}'));
      }
    }
    events.sort((a, b) => a.when.compareTo(b.when));
    return events;
  }

  void _shiftCalendar(int direction) {
    setState(() {
      if (calendarView == 'Month') {
        final month = DateTime(calendarMonth.year, calendarMonth.month + direction, 1);
        final lastDay = DateTime(month.year, month.month + 1, 0).day;
        final safeDay = selectedDate.day.clamp(1, lastDay).toInt();
        calendarMonth = month;
        selectedDate = DateTime(month.year, month.month, safeDay, selectedDate.hour, selectedDate.minute);
      } else {
        selectedDate = selectedDate.add(Duration(days: calendarView == 'Week' ? 7 * direction : direction));
        calendarMonth = DateTime(selectedDate.year, selectedDate.month);
      }
    });
  }

  Widget _daySummary(List<PlannerEvent> events) {
    final counts = <(String, int, Color)>[
      ('Tasks', events.where((e) => e.type == 'Task').length, accent),
      ('Deadlines', events.where((e) => e.type == 'Assignment').length, dangerColor),
      ('Events', events.where((e) => e.type == 'Exam').length, orange),
    ];
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
      decoration: BoxDecoration(color: panel2.withValues(alpha: .65), borderRadius: BorderRadius.circular(18)),
      child: Row(
        children: [
          for (final item in counts)
            Expanded(
              child: Column(
                children: [
                  Text('${item.$2}', textAlign: TextAlign.center, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: item.$3)),
                  const SizedBox(height: 2),
                  Text(item.$1, style: TextStyle(fontSize: 11, color: mutedText, fontWeight: FontWeight.w600)),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _calendarCard() {
    final first = DateTime(calendarMonth.year, calendarMonth.month, 1);
    final weekOffset = (first.weekday - (AppPreferences.weekStartsMonday ? 1 : 7)) % 7;
    final start = first.subtract(Duration(days: weekOffset));
    final selectedWeekStart = selectedDate.subtract(Duration(days: (selectedDate.weekday - (AppPreferences.weekStartsMonday ? 1 : 7)) % 7));
    final days = List<DateTime>.generate(42, (i) => start.add(Duration(days: i)));
    final agenda = _eventsForDate(selectedDate);
    final today = DateTime.now();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        calendarView == 'Month'
                            ? DateFormat('MMMM yyyy').format(calendarMonth)
                            : calendarView == 'Week'
                                ? '${DateFormat('d MMM').format(selectedWeekStart)} – ${DateFormat('d MMM').format(selectedWeekStart.add(const Duration(days: 6)))}'
                                : DateFormat('EEE, d MMM').format(selectedDate),
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, letterSpacing: -.3),
                      ),
                    ),
                    TextButton(
                      onPressed: () => setState(() {
                        calendarMonth = DateTime.now();
                        selectedDate = DateTime.now();
                      }),
                      style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                      child: const Text('Today'),
                    ),
                    IconButton(visualDensity: VisualDensity.compact, onPressed: () => _shiftCalendar(-1), tooltip: 'Previous', icon: const Icon(Icons.chevron_left_rounded)),
                    IconButton(visualDensity: VisualDensity.compact, onPressed: () => _shiftCalendar(1), tooltip: 'Next', icon: const Icon(Icons.chevron_right_rounded)),
                  ],
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'Month', label: Text('Month')),
                      ButtonSegment(value: 'Week', label: Text('Week')),
                      ButtonSegment(value: 'Day', label: Text('Day')),
                    ],
                    selected: {calendarView},
                    showSelectedIcon: false,
                    onSelectionChanged: (v) => setState(() => calendarView = v.first),
                  ),
                ),
                const SizedBox(height: 14),
                if (calendarView != 'Day') ...[
                  Row(
                    children: (AppPreferences.weekStartsMonday ? ['M', 'T', 'W', 'T', 'F', 'S', 'S'] : ['S', 'M', 'T', 'W', 'T', 'F', 'S'])
                        .map((d) => Expanded(child: Center(child: Text(d, style: TextStyle(color: subtleText, fontSize: 11, fontWeight: FontWeight.w800)))))
                        .toList(),
                  ),
                  const SizedBox(height: 6),
                  GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: calendarView == 'Month' ? days.length : 7,
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 7,
                      childAspectRatio: calendarView == 'Week' ? .85 : 1.05,
                      crossAxisSpacing: 4,
                      mainAxisSpacing: 4,
                    ),
                    itemBuilder: (context, i) {
                      final day = calendarView == 'Month' ? days[i] : selectedWeekStart.add(Duration(days: i));
                      final events = _eventsForDate(day);
                      final isSelected = day.year == selectedDate.year && day.month == selectedDate.month && day.day == selectedDate.day;
                      final isToday = day.year == today.year && day.month == today.month && day.day == today.day;
                      return DragTarget<PlannerEvent>(
                        onAcceptWithDetails: (details) => _rescheduleEvent(details.data, day),
                        builder: (context, candidates, rejected) => InkWell(
                          borderRadius: BorderRadius.circular(13),
                          onTap: () => setState(() {
                            selectedDate = day;
                            calendarMonth = DateTime(day.year, day.month);
                          }),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 160),
                            decoration: BoxDecoration(
                              color: candidates.isNotEmpty
                                  ? mint.withValues(alpha: .24)
                                  : isSelected
                                      ? accent
                                      : isToday
                                          ? accent.withValues(alpha: .10)
                                          : Colors.transparent,
                              borderRadius: BorderRadius.circular(13),
                              border: isToday && !isSelected ? Border.all(color: accent.withValues(alpha: .55)) : null,
                            ),
                            padding: const EdgeInsets.only(top: 5, bottom: 3),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  calendarView == 'Week' ? DateFormat('d').format(day) : '${day.day}',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: isSelected || isToday ? FontWeight.w900 : FontWeight.w600,
                                    color: isSelected
                                        ? onAccent
                                        : day.month != calendarMonth.month
                                            ? subtleText.withValues(alpha: .45)
                                            : foreground,
                                  ),
                                ),
                                if (calendarView == 'Week')
                                  Text(DateFormat('E').format(day), style: TextStyle(fontSize: 9, color: isSelected ? onAccent.withValues(alpha: .8) : subtleText)),
                                const SizedBox(height: 3),
                                if (events.isNotEmpty)
                                  Wrap(
                                    alignment: WrapAlignment.center,
                                    children: events.take(4).map((e) => Container(
                                      width: 5,
                                      height: 5,
                                      margin: const EdgeInsets.symmetric(horizontal: 1),
                                      decoration: BoxDecoration(shape: BoxShape.circle, color: isSelected ? onAccent : e.color),
                                    )).toList(),
                                  )
                                else
                                  const SizedBox(height: 5),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ] else
                  _daySummary(agenda),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 16,
                  runSpacing: 6,
                  children: [
                    _CalendarLegend(color: accent, label: 'Task'),
                    _CalendarLegend(color: mint, label: 'Deadline'),
                    _CalendarLegend(color: orange, label: 'Event'),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(child: Text(DateFormat('EEEE, d MMMM').format(selectedDate), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800))),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(color: panel2, borderRadius: BorderRadius.circular(999)),
              child: Text('${agenda.length} item${agenda.length == 1 ? '' : 's'}', style: TextStyle(color: mutedText, fontSize: 11, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (agenda.isEmpty)
          Card(
            child: ListTile(
              leading: Icon(Icons.event_available_rounded, color: mint),
              title: const Text('Nothing scheduled', style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text('Free day. Drag an item onto a date to reschedule.', style: TextStyle(color: mutedText, fontSize: 12.5)),
            ),
          ),
        if (_conflictingEvents(agenda).isNotEmpty)
          Card(
            color: warningPanel,
            child: ListTile(
              leading: Icon(Icons.warning_amber_rounded, color: orange),
              title: Text('Schedule is tight', style: TextStyle(fontWeight: FontWeight.w900, color: warningForeground)),
              subtitle: Text('Some items overlap or are less than an hour apart.', style: TextStyle(color: warningForeground.withValues(alpha: .80), fontSize: 12)),
            ),
          ),
        ...agenda.map(
          (event) => Draggable<PlannerEvent>(
            data: event,
            feedback: Material(
              color: Colors.transparent,
              child: SizedBox(width: 260, child: Card(child: ListTile(title: Text(event.title, maxLines: 1, overflow: TextOverflow.ellipsis)))),
            ),
            childWhenDragging: Opacity(opacity: .35, child: _eventCard(event, agenda)),
            child: _eventCard(event, agenda),
          ),
        ),
      ],
    );
  }

  List<PlannerEvent> _conflictingEvents(List<PlannerEvent> events) {
    final conflicts = <PlannerEvent>[];
    for (var i = 0; i < events.length; i++) {
      for (var j = i + 1; j < events.length; j++) {
        final a = events[i], b = events[j];
        final endA = a.when.add(Duration(minutes: a.durationMinutes));
        if (b.when.isBefore(endA) || b.when.difference(a.when).inMinutes.abs() < 60) {
          if (!conflicts.contains(a)) conflicts.add(a);
          if (!conflicts.contains(b)) conflicts.add(b);
        }
      }
    }
    return conflicts;
  }

  Widget _eventCard(PlannerEvent event, List<PlannerEvent> agenda) => Card(
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          leading: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: event.color.withValues(alpha: .14), borderRadius: BorderRadius.circular(13)),
            child: Icon(
              event.type == 'Task' ? Icons.task_alt_rounded : event.type == 'Assignment' ? Icons.flag_circle_outlined : Icons.event_rounded,
              color: event.color,
              size: 20,
            ),
          ),
          title: Text(event.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800)),
          subtitle: Text(
            '${timeOnlyLabel(event.when)} • ${displayEventType(event.type)}${event.subject.isNotEmpty ? ' • ${event.subject}' : ''}',
            maxLines: 2,
            style: TextStyle(color: mutedText, fontSize: 12),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_conflictingEvents(agenda).contains(event)) Icon(Icons.warning_amber_rounded, color: orange, size: 18),
              const SizedBox(width: 6),
              Container(width: 6, height: 30, decoration: BoxDecoration(color: event.type == 'Exam' ? orange : priorityColor(event.priority), borderRadius: BorderRadius.circular(8))),
            ],
          ),
        ),
      );

  Future<void> _rescheduleEvent(PlannerEvent event, DateTime destinationDay) async {
    if (event.id == null) return;
    final updated = DateTime(destinationDay.year, destinationDay.month, destinationDay.day, event.when.hour, event.when.minute);
    final column = event.type == 'Task' ? 'scheduled_at' : event.type == 'Assignment' ? 'due_at' : 'starts_at';
    final table = event.type == 'Task' ? 'study_tasks' : event.type == 'Assignment' ? 'assignments' : 'exams';
    try {
      await PlannerRepository.updateRow(table, event.id!, {column: updated.toUtc().toIso8601String()});
      await NotificationService.instance.syncForCurrentUser();
      if (!mounted) return;
      setState(() {
        selectedDate = destinationDay;
        calendarMonth = DateTime(destinationDay.year, destinationDay.month);
      });
      await load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Moved ${event.title} to ${dateTimeLabel(updated)}')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not reschedule item: $e')));
    }
  }

  Widget _heroStat(String value, String label, Color color) => Column(
        children: [
          Text(value, style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: heroForeground)),
          const SizedBox(height: 2),
          Text(label, style: TextStyle(fontSize: 11, color: heroMuted, fontWeight: FontWeight.w600)),
        ],
      );

  Widget _pillStatTile(IconData icon, String label, String count, Color color, VoidCallback onTap) => InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
          decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(20), border: Border.all(color: outlineColor)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Icon(icon, color: color, size: 20),
                  Text(count, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: foreground)),
                ],
              ),
              const SizedBox(height: 6),
              Text(label, style: TextStyle(color: mutedText, fontSize: 12, fontWeight: FontWeight.w700)),
            ],
          ),
        ),
      );

  Widget _sectionHeader(String a, String b) => Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(a, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, letterSpacing: -.3)),
          Text(b, style: TextStyle(fontSize: 11.5, color: subtleText, fontWeight: FontWeight.w600)),
        ],
      );

  Widget _compactItem(PlannerEvent event) => Card(
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          onTap: () => widget.onNavigate(
            1,
            filter: event.type == 'Task' ? 'Tasks' : event.type == 'Assignment' ? 'Deadlines' : 'Events',
          ),
          leading: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: event.color.withValues(alpha: .14), borderRadius: BorderRadius.circular(13)),
            child: Icon(
              event.type == 'Task' ? Icons.task_alt_rounded : event.type == 'Assignment' ? Icons.flag_circle_outlined : Icons.event_rounded,
              color: event.color,
              size: 20,
            ),
          ),
          title: Text(event.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800)),
          subtitle: Text('${displayEventType(event.type)} • ${dateTimeLabel(event.when)}', style: TextStyle(color: mutedText, fontSize: 12)),
          trailing: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            decoration: BoxDecoration(color: event.color.withValues(alpha: .12), borderRadius: BorderRadius.circular(999)),
            child: Text(relativeCountdownLabel(event.when), style: TextStyle(color: event.color, fontSize: 11, fontWeight: FontWeight.w800)),
          ),
        ),
      );
}

class _CalendarLegend extends StatelessWidget {
  final Color color;
  final String label;
  const _CalendarLegend({required this.color, required this.label});
  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: 6),
          Text(label, style: TextStyle(color: mutedText, fontSize: 11, fontWeight: FontWeight.w700)),
        ],
      );
}

/// Unified Schedule & Planner screen combining Tasks, Deadlines (assignments),
/// and Events (exams) into a clean, chronological, date-filterable timeline.
class PlannerPage extends StatefulWidget {
  const PlannerPage({super.key});
  @override
  State<PlannerPage> createState() => _PlannerPageState();
}

class _PlannerPageState extends State<PlannerPage> {
  List<Map<String, dynamic>> tasks = [];
  List<Map<String, dynamic>> deadlines = [];
  List<Map<String, dynamic>> events = [];
  Set<String> pendingTaskIds = {};
  Set<String> pendingDeadlineIds = {};
  Set<String> pendingEventIds = {};
  bool loading = true;
  bool showCompleted = false;
  bool showPostponed = false;
  String categoryFilter = 'All'; // All, Tasks, Deadlines, Events
  DateTime? selectedDay; // null = All upcoming/scheduled dates
  String? loadError;

  Map<String, dynamic>? activeSession;
  DateTime? activeStartedAt;
  Timer? ticker;
  Timer? _countdownTimer;
  int elapsedSeconds = 0;

  @override
  void initState() {
    super.initState();
    load();
    _countdownTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted && deadlines.isNotEmpty) setState(() {});
    });
  }

  @override
  void dispose() {
    ticker?.cancel();
    _countdownTimer?.cancel();
    super.dispose();
  }

  void setCategoryFilter(String value) {
    if (!const ['All', 'Tasks', 'Deadlines', 'Events'].contains(value)) return;
    if (mounted) setState(() => categoryFilter = value);
  }

  Future<void> load() async {
    try {
      await AppPreferences.loadItemAlarms();
      final results = await Future.wait<dynamic>([
        PlannerRepository.selectRows('study_tasks', orderBy: 'scheduled_at'),
        PlannerRepository.selectRows('assignments', orderBy: 'due_at'),
        PlannerRepository.selectRows('exams', orderBy: 'starts_at'),
        PlannerRepository.selectRows('study_sessions', orderBy: 'started_at', ascending: false),
        PlannerRepository.pendingIdsForTable('study_tasks'),
        PlannerRepository.pendingIdsForTable('assignments'),
        PlannerRepository.pendingIdsForTable('exams'),
      ]);
      if (!mounted) return;
      final openSessions = List<Map<String, dynamic>>.from(results[3])
          .where((session) => session['ended_at'] == null && session['task_id'] != null)
          .take(1)
          .toList();
      setState(() {
        tasks = List<Map<String, dynamic>>.from(results[0]);
        deadlines = List<Map<String, dynamic>>.from(results[1]);
        events = List<Map<String, dynamic>>.from(results[2]);
        pendingTaskIds = results[4] as Set<String>;
        pendingDeadlineIds = results[5] as Set<String>;
        pendingEventIds = results[6] as Set<String>;
        loading = false;
        loadError = null;
        activeSession = openSessions.isEmpty ? null : openSessions.first;
        activeStartedAt = activeSession == null ? null : DateTime.tryParse('${activeSession!['started_at']}')?.toLocal();
        elapsedSeconds = activeStartedAt == null ? 0 : DateTime.now().difference(activeStartedAt!).inSeconds.clamp(0, 86400000).toInt();
      });
      if (activeSession != null) {
        _startTicker();
      } else {
        ticker?.cancel();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          loading = false;
          loadError = 'Could not load planner: $e';
        });
      }
    }
  }

  void _startTicker() {
    ticker?.cancel();
    ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || activeStartedAt == null) return;
      setState(() => elapsedSeconds = DateTime.now().difference(activeStartedAt!).inSeconds.clamp(0, 86400000).toInt());
    });
  }

  String _clock(int seconds) {
    final h = seconds ~/ 3600, m = (seconds % 3600) ~/ 60, s = seconds % 60;
    return h > 0
        ? '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}'
        : '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  Future<void> _addItem() async {
    final initialKind = categoryFilter == 'Deadlines'
        ? 'assignment'
        : categoryFilter == 'Events'
            ? 'exam'
            : 'study';
    final result = await showItemEditorSheet(
      context,
      kind: initialKind,
      allowKindSwitch: true,
      initialDate: selectedDay,
    );
    if (result == null || !mounted) return;
    final chosenKind = '${result.remove('_kind') ?? initialKind}';
    final alarmOn = result.remove('_alarmEnabled') == true;
    final table = chosenKind == 'study' ? 'study_tasks' : chosenKind == 'assignment' ? 'assignments' : 'exams';
    final eventType = chosenKind == 'study' ? 'Task' : chosenKind == 'assignment' ? 'Assignment' : 'Exam';
    try {
      final row = await PlannerRepository.insertRow(table, result);
      await AppPreferences.setItemAlarmEnabled(eventType, '${row['id']}', alarmOn);
      if (chosenKind == 'study' && (row['recurrence_rule'] ?? 'none') != 'none' && row['recurrence_series_id'] == null) {
        await PlannerRepository.updateRow('study_tasks', '${row['id']}', {'recurrence_series_id': row['id']});
      }
      await NotificationService.instance.syncForCurrentUser();
      await load();
    } catch (e) {
      _msg('Could not save item: $e');
    }
  }

  Future<void> _editTask(Map<String, dynamic> item) async {
    if (activeSession?['task_id'] == item['id']) {
      _msg('Stop the active timer before editing this task.');
      return;
    }
    final result = await showItemEditorSheet(context, kind: 'study', existing: item);
    if (result == null || !mounted) return;
    result.remove('_kind');
    final alarmOn = result.remove('_alarmEnabled') == true;
    try {
      await PlannerRepository.updateRow('study_tasks', '${item['id']}', result);
      await AppPreferences.setItemAlarmEnabled('Task', '${item['id']}', alarmOn);
      await NotificationService.instance.syncForCurrentUser();
      await load();
      _msg('Task updated.');
    } catch (e) {
      _msg('Could not update task: $e');
    }
  }

  Future<void> _editDeadline(Map<String, dynamic> item) async {
    final result = await showItemEditorSheet(context, kind: 'assignment', existing: item);
    if (result == null || !mounted) return;
    result.remove('_kind');
    final alarmOn = result.remove('_alarmEnabled') == true;
    try {
      await PlannerRepository.updateRow('assignments', '${item['id']}', result);
      await AppPreferences.setItemAlarmEnabled('Assignment', '${item['id']}', alarmOn);
      await NotificationService.instance.syncForCurrentUser();
      await load();
      _msg('Deadline updated.');
    } catch (e) {
      _msg('Could not update deadline: $e');
    }
  }

  Future<void> _editEvent(Map<String, dynamic> item) async {
    final result = await showItemEditorSheet(context, kind: 'exam', existing: item);
    if (result == null || !mounted) return;
    result.remove('_kind');
    final alarmOn = result.remove('_alarmEnabled') == true;
    try {
      await PlannerRepository.updateRow('exams', '${item['id']}', result);
      await AppPreferences.setItemAlarmEnabled('Exam', '${item['id']}', alarmOn);
      await NotificationService.instance.syncForCurrentUser();
      await load();
      _msg('Event updated.');
    } catch (e) {
      _msg('Could not update event: $e');
    }
  }

  DateTime? _nextOccurrence(Map<String, dynamic> item) {
    final rule = '${item['recurrence_rule'] ?? 'none'}';
    final scheduled = DateTime.tryParse('${item['scheduled_at']}')?.toLocal();
    if (scheduled == null || rule == 'none') return null;
    if (rule == 'daily') return DateTime(scheduled.year, scheduled.month, scheduled.day + 1, scheduled.hour, scheduled.minute);
    if (rule == 'weekdays') {
      var next = DateTime(scheduled.year, scheduled.month, scheduled.day + 1, scheduled.hour, scheduled.minute);
      while (next.weekday == DateTime.saturday || next.weekday == DateTime.sunday) {
        next = next.add(const Duration(days: 1));
      }
      return next;
    }
    if (rule == 'weekly') return DateTime(scheduled.year, scheduled.month, scheduled.day + 7, scheduled.hour, scheduled.minute);
    if (rule == 'biweekly') return DateTime(scheduled.year, scheduled.month, scheduled.day + 14, scheduled.hour, scheduled.minute);
    if (rule == 'monthly') {
      final month = scheduled.month == 12 ? DateTime(scheduled.year + 1, 1, 1) : DateTime(scheduled.year, scheduled.month + 1, 1);
      final lastDay = DateTime(month.year, month.month + 1, 0).day;
      return DateTime(month.year, month.month, scheduled.day > lastDay ? lastDay : scheduled.day, scheduled.hour, scheduled.minute);
    }
    return null;
  }

  Future<void> _createNextOccurrence(Map<String, dynamic> item) async {
    final next = _nextOccurrence(item);
    if (next == null) return;
    final until = DateTime.tryParse('${item['recurrence_until']}')?.toLocal();
    if (until != null && next.isAfter(until)) return;
    final uid = currentUid();
    if (uid == null) return;
    final series = '${item['recurrence_series_id'] ?? item['id']}';
    try {
      final existing = await PlannerRepository.selectRows('study_tasks');
      if (existing.any((r) => '${r['recurrence_series_id'] ?? r['id']}' == series && DateTime.tryParse('${r['scheduled_at']}')?.toLocal().isAtSameMomentAs(next) == true)) {
        return;
      }
      await PlannerRepository.insertRow('study_tasks', {
        'user_id': uid,
        'title': item['title'],
        'subject': item['subject'] ?? '',
        'description': item['description'] ?? '',
        'priority': item['priority'] ?? 'medium',
        'scheduled_at': next.toUtc().toIso8601String(),
        'estimated_minutes': item['estimated_minutes'] ?? 25,
        'status': 'planned',
        'recurrence_rule': item['recurrence_rule'],
        'recurrence_until': item['recurrence_until'],
        'recurrence_series_id': series,
        'subtasks': item['subtasks'] ?? <dynamic>[],
        'project_id': item['project_id'],
        'attachments': item['attachments'] ?? <dynamic>[],
        'depends_on_task_id': item['depends_on_task_id'],
      });
    } catch (e) {
      debugPrint('Next recurring task not created: $e');
    }
  }

  Future<void> _toggleSubtask(Map<String, dynamic> item, int index, bool value) async {
    DayFlowFeedback.complete();
    final list = List<Map<String, dynamic>>.from(((item['subtasks'] as List?) ?? const []).map((x) => Map<String, dynamic>.from(x as Map)));
    if (index < 0 || index >= list.length) return;
    list[index]['completed'] = value;
    try {
      await PlannerRepository.updateRow('study_tasks', '${item['id']}', {'subtasks': list});
      await load();
    } catch (e) {
      _msg('Could not update checklist: $e');
    }
  }

  Future<void> startTask(Map<String, dynamic> item) async {
    if (activeSession != null) {
      _msg('Stop your current timer before starting another task.');
      return;
    }
    final prerequisiteId = item['depends_on_task_id']?.toString();
    if (prerequisiteId != null && prerequisiteId.isNotEmpty) {
      final found = tasks.where((task) => '${task['id']}' == prerequisiteId).toList();
      if (found.isEmpty || found.first['status'] != 'completed') {
        _msg('Complete the prerequisite task before starting this one.');
        return;
      }
    }
    final scheduled = DateTime.tryParse('${item['scheduled_at']}')?.toLocal();
    if (scheduled != null && scheduled.isAfter(DateTime.now())) {
      _msg('Scheduled for ${dateTimeLabel(scheduled)}. You can start it when the time arrives.');
      return;
    }
    final uid = currentUid();
    if (uid == null) {
      _msg('Sign in before starting a task timer.');
      return;
    }
    try {
      final started = DateTime.now();
      final createdSession = await PlannerRepository.insertRow('study_sessions', {
        'task_id': item['id'],
        'title': item['title'],
        'started_at': started.toUtc().toIso8601String(),
        'duration_seconds': 0,
        'ended_at': null,
        'subject': item['subject'] ?? '',
      });
      try {
        await PlannerRepository.updateRow('study_tasks', '${item['id']}', {'status': 'in_progress'});
      } catch (_) {
        try {
          await PlannerRepository.deleteRow('study_sessions', '${createdSession['id']}');
        } catch (cleanupError) {
          debugPrint('Could not roll back task session: $cleanupError');
        }
        rethrow;
      }
      if (!mounted) return;
      setState(() {
        activeSession = createdSession;
        activeStartedAt = started;
        elapsedSeconds = 0;
      });
      _startTicker();
      await load();
      _msg('Timer started: ${item['title']}');
    } catch (e) {
      _msg('Could not start task: $e');
    }
  }

  Future<void> stopTask() async {
    final session = activeSession;
    final started = activeStartedAt;
    if (session == null || started == null) return;
    final ended = DateTime.now();
    final measuredSeconds = ended.difference(started).inSeconds.clamp(0, 86400000).toInt();
    final seconds = measuredSeconds < 1 ? 1 : measuredSeconds;
    final taskId = session['task_id'];
    try {
      await PlannerRepository.updateRow('study_sessions', '${session['id']}', {'ended_at': ended.toUtc().toIso8601String(), 'duration_seconds': seconds});
    } catch (e) {
      _msg('Could not save the timer: $e');
      return;
    }
    ticker?.cancel();
    if (mounted) setState(() { activeSession = null; activeStartedAt = null; elapsedSeconds = 0; });
    try {
      if (taskId != null) {
        await PlannerRepository.updateRow('study_tasks', '$taskId', {'status': 'completed'});
        Map<String, dynamic>? completedTask;
        for (final task in tasks) {
          if ('${task['id']}' == '$taskId') {
            completedTask = task;
            break;
          }
        }
        if (completedTask != null) await _createNextOccurrence(completedTask);
      }
    } catch (e) {
      await load();
      _msg('Your time was saved, but the task could not be marked complete: $e');
      return;
    }
    await NotificationService.instance.syncForCurrentUser();
    await load();
    _msg('Saved ${_clock(seconds)} tracked.');
  }

  Future<void> _toggleTask(Map<String, dynamic> item) async {
    DayFlowFeedback.complete();
    try {
      final completing = item['status'] != 'completed';
      await PlannerRepository.updateRow('study_tasks', '${item['id']}', {'status': completing ? 'completed' : 'planned'});
      if (completing) await _createNextOccurrence(item);
      await NotificationService.instance.syncForCurrentUser();
      await load();
    } catch (e) {
      _msg('$e');
    }
  }

  Future<void> _setTaskDisposition(Map<String, dynamic> item, String status) async {
    if (activeSession?['task_id'] == item['id']) {
      _msg('Stop the active timer before postponing this task.');
      return;
    }
    try {
      await PlannerRepository.updateRow('study_tasks', '${item['id']}', {'status': status});
      await NotificationService.instance.syncForCurrentUser();
      await load();
    } catch (e) {
      _msg('Could not update task status: $e');
    }
  }

  Future<void> _toggleDeadlineChecklistItem(Map<String, dynamic> deadline, int itemIdx) async {
    DayFlowFeedback.complete();
    final raw = (deadline['attachments'] is List)
        ? (deadline['attachments'] as List).map((e) => e is Map ? Map<String, dynamic>.from(e) : e).toList()
        : <dynamic>[];
    Map<String, dynamic>? meta;
    for (final entry in raw) {
      if (entry is Map<String, dynamic> && entry['_dayflow_meta'] == 'deadline') {
        meta = entry;
        break;
      }
    }
    if (meta == null || meta['checklist'] is! List) return;
    final list = (meta['checklist'] as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    if (itemIdx < 0 || itemIdx >= list.length) return;
    list[itemIdx]['completed'] = !(list[itemIdx]['completed'] == true);
    meta['checklist'] = list;
    setState(() => deadline['attachments'] = raw);
    try {
      await PlannerRepository.updateRow('assignments', '${deadline['id']}', {'attachments': raw});
    } catch (e) {
      _msg('Could not update deadline task: $e');
    }
  }

  Future<void> _toggleDeadline(Map<String, dynamic> item) async {
    DayFlowFeedback.complete();
    final oldStatus = '${item['status'] ?? 'pending'}';
    final isComplete = oldStatus == 'completed' || oldStatus == 'submitted';
    final nextStatus = isComplete ? 'pending' : 'completed';
    try {
      await PlannerRepository.updateRow('assignments', '${item['id']}', {'status': nextStatus});
      await NotificationService.instance.syncForCurrentUser();
      await load();
      if (mounted) {
        showAutoDismissSnackBar(
          context,
          isComplete ? 'Deadline reopened.' : 'Deadline completed.',
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () async {
              try {
                await PlannerRepository.updateRow('assignments', '${item['id']}', {'status': oldStatus});
                await NotificationService.instance.syncForCurrentUser();
                await load();
              } catch (e) {
                _msg('Undo failed: $e');
              }
            },
          ),
        );
      }
    } catch (e) {
      _msg('Could not update deadline: $e');
    }
  }

  Future<void> _removeItem(String table, String label, Map<String, dynamic> item) async {
    if (table == 'study_tasks' && activeSession?['task_id'] == item['id']) {
      _msg('Stop the active timer before deleting this task.');
      return;
    }
    DayFlowFeedback.confirm();
    final id = '${item['id']}';
    final snapshot = Map<String, dynamic>.from(item);
    // Remove optimistically from UI in 0ms!
    setState(() {
      if (table == 'study_tasks') {
        tasks.removeWhere((r) => '${r['id']}' == id);
      } else if (table == 'assignments') {
        deadlines.removeWhere((r) => '${r['id']}' == id);
      } else if (table == 'exams') {
        events.removeWhere((r) => '${r['id']}' == id);
      }
    });
    if (mounted) {
      showAutoDismissSnackBar(
        context,
        '$label deleted.',
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () async {
            setState(() {
              if (table == 'study_tasks') {
                tasks.add(snapshot);
              } else if (table == 'assignments') {
                deadlines.add(snapshot);
              } else if (table == 'exams') {
                events.add(snapshot);
              }
            });
            try {
              await PlannerRepository.insertRow(table, snapshot);
              unawaited(NotificationService.instance.syncForCurrentUser());
            } catch (e) {
              _msg('Could not undo deletion: $e');
            }
          },
        ),
      );
    }
    // Persist delete & update alarms silently in background without blocking UI!
    unawaited(() async {
      try {
        await PlannerRepository.deleteRow(table, id);
        await NotificationService.instance.syncForCurrentUser();
      } catch (e) {
        debugPrint('Background delete error ($table/$id): $e');
      }
    }());
  }

  void _msg(String m) {
    if (mounted) showAutoDismissSnackBar(context, m, duration: const Duration(milliseconds: 2500));
  }

  bool _sameDay(DateTime? a, DateTime b) => a != null && a.year == b.year && a.month == b.month && a.day == b.day;

  bool _hasItemsOnDay(DateTime day) {
    for (final t in tasks) {
      if (t['status'] != 'completed' && t['status'] != 'skipped' && t['status'] != 'postponed' && _sameDay(DateTime.tryParse('${t['scheduled_at']}')?.toLocal(), day)) return true;
    }
    for (final a in deadlines) {
      if (a['status'] != 'completed' && a['status'] != 'submitted' && _sameDay(DateTime.tryParse('${a['due_at']}')?.toLocal(), day)) return true;
    }
    for (final e in events) {
      final base = DateTime.tryParse('${e['starts_at']}')?.toLocal();
      final repeat = '${extractEventMeta(e)['repeat']}';
      if (eventOccursOnDay(base, repeat, day)) return true;
    }
    return false;
  }

  List<_UnifiedPlannerItem> _buildUnifiedList() {
    final out = <_UnifiedPlannerItem>[];
    if (categoryFilter == 'All' || categoryFilter == 'Tasks') {
      for (final t in tasks) {
        final isDone = t['status'] == 'completed';
        final isPostponed = t['status'] == 'skipped' || t['status'] == 'postponed';
        if (!showCompleted && isDone) continue;
        if (!showPostponed && isPostponed) continue;
        final when = DateTime.tryParse('${t['scheduled_at']}')?.toLocal();
        if (selectedDay != null && !_sameDay(when, selectedDay!)) continue;
        out.add(_UnifiedPlannerItem(kind: 'Task', when: when, row: t));
      }
    }
    if (categoryFilter == 'All' || categoryFilter == 'Deadlines') {
      for (final a in deadlines) {
        final isDone = a['status'] == 'completed' || a['status'] == 'submitted';
        if (!showCompleted && isDone) continue;
        final when = DateTime.tryParse('${a['due_at']}')?.toLocal();
        if (selectedDay != null && !_sameDay(when, selectedDay!)) continue;
        out.add(_UnifiedPlannerItem(kind: 'Deadline', when: when, row: a));
      }
    }
    if (categoryFilter == 'All' || categoryFilter == 'Events') {
      for (final e in events) {
        final base = DateTime.tryParse('${e['starts_at']}')?.toLocal();
        final repeat = '${extractEventMeta(e)['repeat']}';
        if (selectedDay != null) {
          if (!eventOccursOnDay(base, repeat, selectedDay!)) continue;
          final displayWhen = base == null
              ? selectedDay
              : DateTime(selectedDay!.year, selectedDay!.month, selectedDay!.day, base.hour, base.minute);
          out.add(_UnifiedPlannerItem(kind: 'Event', when: displayWhen, row: e));
        } else {
          final next = nextEventOccurrence(base, repeat);
          out.add(_UnifiedPlannerItem(kind: 'Event', when: next, row: e));
        }
      }
    }
    out.sort((a, b) {
      if (a.when == null && b.when == null) return 0;
      if (a.when == null) return 1;
      if (b.when == null) return -1;
      return a.when!.compareTo(b.when!);
    });
    return out;
  }

  String _daySectionTitle(DateTime? d) {
    if (d == null) return 'Unscheduled';
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(d.year, d.month, d.day);
    final diff = target.difference(today).inDays;
    if (diff == 0) return 'Today • ${DateFormat('d MMM').format(d)}';
    if (diff == 1) return 'Tomorrow • ${DateFormat('d MMM').format(d)}';
    if (diff == -1) return 'Yesterday • ${DateFormat('d MMM').format(d)}';
    return DateFormat('EEE, d MMM').format(d);
  }

  @override
  Widget build(BuildContext context) {
    final unified = _buildUnifiedList();
    final today = DateTime.now();
    final stripDays = List<DateTime>.generate(7, (i) => DateTime(today.year, today.month, today.day + i));
    final activeTaskCount = tasks.where((e) => e['status'] != 'completed' && e['status'] != 'skipped' && e['status'] != 'postponed').length;
    final activeDeadlineCount = deadlines.where((e) => e['status'] != 'completed' && e['status'] != 'submitted').length;
    final eventCount = events.length;

    // Group chronologically by day
    final grouped = <String, List<_UnifiedPlannerItem>>{};
    for (final item in unified) {
      final key = _daySectionTitle(item.when);
      grouped.putIfAbsent(key, () => <_UnifiedPlannerItem>[]).add(item);
    }

    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'planner_new_item_fab',
        onPressed: _addItem,
        backgroundColor: accent,
        foregroundColor: onAccent,
        elevation: 3,
        icon: const Icon(Icons.add_rounded),
        label: const Text('New item', style: TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: Column(
        children: [
          if (activeSession != null)
            Container(
              margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: emphasisPanel,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: mint.withValues(alpha: .45)),
              ),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(color: mint.withValues(alpha: .18), borderRadius: BorderRadius.circular(13)),
                    child: Icon(Icons.timer_rounded, color: mint, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${activeSession!['title']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: emphasisForeground)),
                        Text(_clock(elapsedSeconds), style: TextStyle(color: mint, fontSize: 22, fontWeight: FontWeight.w900)),
                      ],
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: stopTask,
                    icon: const Icon(Icons.stop_rounded, size: 17),
                    label: const Text('Stop'),
                    style: FilledButton.styleFrom(backgroundColor: dangerColor, foregroundColor: onDanger, minimumSize: const Size(0, 40)),
                  ),
                ],
              ),
            ),
          // 7-day quick date strip
          SizedBox(
            height: 66,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              children: [
                _dateStripPill(
                  label: 'ALL',
                  sub: '${activeTaskCount + activeDeadlineCount + eventCount}',
                  selected: selectedDay == null,
                  hasDot: false,
                  onTap: () => setState(() => selectedDay = null),
                ),
                const SizedBox(width: 8),
                for (final day in stripDays) ...[
                  _dateStripPill(
                    label: DateFormat('E').format(day).toUpperCase(),
                    sub: '${day.day}',
                    selected: selectedDay != null && _sameDay(selectedDay, day),
                    hasDot: _hasItemsOnDay(day),
                    onTap: () => setState(() => selectedDay = (selectedDay != null && _sameDay(selectedDay, day)) ? null : day),
                  ),
                  const SizedBox(width: 8),
                ],
              ],
            ),
          ),
          // Type switcher + status toggles
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
            child: Column(
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _typeTab('All', activeTaskCount + activeDeadlineCount + eventCount, accent),
                      const SizedBox(width: 8),
                      _typeTab('Tasks', activeTaskCount, accent),
                      const SizedBox(width: 8),
                      _typeTab('Deadlines', activeDeadlineCount, dangerColor),
                      const SizedBox(width: 8),
                      _typeTab('Events', eventCount, orange),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Text(
                      selectedDay == null ? 'All dates • ${unified.length} shown' : '${DateFormat('EEE, d MMM').format(selectedDay!)} • ${unified.length} shown',
                      style: TextStyle(color: subtleText, fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                    const Spacer(),
                    if (categoryFilter == 'All' || categoryFilter == 'Tasks') ...[
                      _miniToggle('Postponed', showPostponed, (v) => setState(() => showPostponed = v)),
                      const SizedBox(width: 6),
                    ],
                    if (categoryFilter != 'Events') _miniToggle('Done', showCompleted, (v) => setState(() => showCompleted = v)),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: loading
                ? const Center(child: CircularProgressIndicator())
                : loadError != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.cloud_off_outlined, color: orange, size: 38),
                              const SizedBox(height: 12),
                              Text(loadError!, textAlign: TextAlign.center, style: TextStyle(color: mutedText)),
                              const SizedBox(height: 12),
                              FilledButton.icon(onPressed: load, icon: const Icon(Icons.refresh_rounded), label: const Text('Try again')),
                            ],
                          ),
                        ),
                      )
                    : unified.isEmpty
                        ? EmptyState(
                            icon: Icons.calendar_today_rounded,
                            title: selectedDay == null ? 'Your planner is clear' : 'Nothing on this day',
                            subtitle: 'Tap “New item” below to add a task, deadline, or event with smart alarms.',
                          )
                        : RefreshIndicator(
                            onRefresh: load,
                            child: ListView(
                              padding: const EdgeInsets.fromLTRB(16, 2, 16, 108),
                              children: [
                                for (final entry in grouped.entries) ...[
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(4, 10, 4, 8),
                                    child: Row(
                                      children: [
                                        Text(entry.key, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, letterSpacing: .2, color: mutedText)),
                                        const SizedBox(width: 8),
                                        Expanded(child: Divider(color: outlineColor, height: 1)),
                                        const SizedBox(width: 8),
                                        Text('${entry.value.length}', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: subtleText)),
                                      ],
                                    ),
                                  ),
                                  for (var idx = 0; idx < entry.value.length; idx++)
                                    DayFlowEnter(
                                      key: ValueKey<String>('${categoryFilter}_${selectedDay?.toIso8601String() ?? 'all'}_${entry.value[idx].kind}_${entry.value[idx].row['id']}'),
                                      index: idx,
                                      child: entry.value[idx].kind == 'Task'
                                          ? _buildTaskCard(entry.value[idx].row)
                                          : entry.value[idx].kind == 'Deadline'
                                              ? _buildDeadlineCard(entry.value[idx].row)
                                              : _buildEventCard(entry.value[idx].row),
                                    ),
                                ],
                              ],
                            ),
                          ),
          ),
        ],
      ),
    );
  }

  Widget _dateStripPill({required String label, required String sub, required bool selected, required bool hasDot, required VoidCallback onTap}) => DayFlowPressable(
        haptic: false,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () {
            DayFlowFeedback.tap();
            onTap();
          },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          width: 54,
          decoration: BoxDecoration(
            color: selected ? accent : panel,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: selected ? accent : outlineColor),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(label, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: selected ? onAccent.withValues(alpha: .85) : subtleText)),
              const SizedBox(height: 2),
              Text(sub, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: selected ? onAccent : foreground)),
              const SizedBox(height: 2),
              Container(width: 5, height: 5, decoration: BoxDecoration(shape: BoxShape.circle, color: hasDot ? (selected ? onAccent : mint) : Colors.transparent)),
            ],
          ),
        ),
        ),
      );

  Widget _typeTab(String label, int count, Color color) {
    final selected = categoryFilter == label;
    return DayFlowPressable(
      haptic: false,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () {
          DayFlowFeedback.tap();
          setState(() => categoryFilter = label);
        },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? color.withValues(alpha: AppPreferences.palette.isLight ? .16 : .22) : panel,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: selected ? color.withValues(alpha: .55) : outlineColor),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: selected ? color : mutedText)),
            const SizedBox(width: 6),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 160),
              child: Text('$count', key: ValueKey<int>(count), style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: selected ? color : subtleText)),
            ),
          ],
        ),
      ),
      ),
    );
  }

  Widget _miniToggle(String label, bool active, ValueChanged<bool> onChanged) => InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: () {
          DayFlowFeedback.tap();
          onChanged(!active);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: active ? accent.withValues(alpha: .16) : panel2.withValues(alpha: .6),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: active ? accent.withValues(alpha: .45) : outlineColor),
          ),
          child: Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: active ? accent : subtleText)),
        ),
      );

  Widget _syncIcon(bool isLocalOnly) => Padding(
        padding: const EdgeInsets.only(right: 2),
        child: Tooltip(
          message: isLocalOnly ? 'Saved on device — waiting to sync' : 'Synced to cloud',
          child: Icon(
            isLocalOnly ? Icons.cloud_upload_outlined : Icons.cloud_done_outlined,
            size: 15,
            color: isLocalOnly ? orange : mint.withValues(alpha: .82),
          ),
        ),
      );

  Widget _buildTaskCard(Map<String, dynamic> t) {
    final done = t['status'] == 'completed';
    final isActive = activeSession?['task_id'] == t['id'];
    final priority = '${t['priority'] ?? 'medium'}';
    final pColor = priorityColor(priority);
    final scheduled = DateTime.tryParse('${t['scheduled_at']}')?.toLocal();
    final canStart = scheduled == null || !scheduled.isAfter(DateTime.now());
    final subtasks = (t['subtasks'] as List?) ?? const [];
    final doneSubtasks = subtasks.where((x) => x is Map && x['completed'] == true).length;

    return Card(
      margin: const EdgeInsets.only(bottom: 9),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: () => _editTask(t),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            border: Border(left: BorderSide(color: done ? subtleText.withValues(alpha: .35) : accent, width: 4)),
          ),
          padding: const EdgeInsets.fromLTRB(10, 10, 8, 10),
          child: Column(
            children: [
              Row(
                children: [
                  Checkbox(
                    value: done,
                    shape: const CircleBorder(),
                    onChanged: isActive ? null : (_) => _toggleTask(t),
                    activeColor: mint,
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${t['title']}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 15,
                            decoration: done ? TextDecoration.lineThrough : null,
                            color: done ? subtleText : foreground,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (scheduled != null)
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(AppPreferences.isItemAlarmEnabledSync('Task', '${t['id']}') ? Icons.alarm_on_rounded : Icons.schedule_rounded, size: 13, color: AppPreferences.isItemAlarmEnabledSync('Task', '${t['id']}') ? orange : (isActive ? mint : accent)),
                                  const SizedBox(width: 3),
                                  Text(timeOnlyLabel(scheduled), style: TextStyle(color: isActive ? mint : foreground.withValues(alpha: .82), fontSize: 12, fontWeight: FontWeight.w700)),
                                ],
                              ),
                            Text('${t['estimated_minutes'] ?? 25}m', style: TextStyle(color: subtleText, fontSize: 12, fontWeight: FontWeight.w600)),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(width: 7, height: 7, decoration: BoxDecoration(color: pColor, shape: BoxShape.circle)),
                                const SizedBox(width: 4),
                                Text(priority[0].toUpperCase() + priority.substring(1), style: TextStyle(color: pColor, fontSize: 11.5, fontWeight: FontWeight.w700)),
                              ],
                            ),
                            if ((t['subject'] ?? '').toString().isNotEmpty)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(color: panel2, borderRadius: BorderRadius.circular(6)),
                                child: Text('${t['subject']}', style: TextStyle(color: mutedText, fontSize: 11, fontWeight: FontWeight.w700)),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (!done && !isActive && canStart)
                    IconButton.filledTonal(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Start task timer',
                      onPressed: activeSession != null ? null : () => startTask(t),
                      icon: Icon(Icons.play_arrow_rounded, color: accent, size: 20),
                    ),
                  _syncIcon(pendingTaskIds.contains('${t['id']}')),
                  IconButton(
                    tooltip: 'Task options',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(Icons.more_horiz_rounded, size: 20, color: subtleText),
                    onPressed: () => showDayFlowItemActionsSheet(
                      context,
                      title: '${t['title'] ?? 'Task'}',
                      subtitle: 'Task',
                      accentColor: accent,
                      icon: Icons.task_alt_rounded,
                      actions: [
                        DayFlowSheetAction(icon: Icons.edit_outlined, label: 'Edit task', subtitle: 'Update title, time, alarm, or notes', color: accent, onTap: () => _editTask(t)),
                        if (t['status'] != 'skipped' && t['status'] != 'postponed' && !done)
                          DayFlowSheetAction(icon: Icons.schedule_send_rounded, label: 'Postpone', subtitle: 'Pause this task for later', color: orange, onTap: () => _setTaskDisposition(t, 'skipped')),
                        if (t['status'] == 'skipped' || t['status'] == 'postponed')
                          DayFlowSheetAction(icon: Icons.replay_rounded, label: 'Return to planner', subtitle: 'Move back to active tasks', color: mint, onTap: () => _setTaskDisposition(t, 'planned')),
                      ],
                      onDelete: () => _removeItem('study_tasks', 'Task', t),
                    ),
                  ),
                ],
              ),
              if (subtasks.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
                  child: ExpansionTile(
                    tilePadding: const EdgeInsets.symmetric(horizontal: 8),
                    visualDensity: VisualDensity.compact,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    leading: Icon(Icons.checklist_rounded, color: accent, size: 18),
                    title: Text('$doneSubtasks/${subtasks.length} steps', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: mutedText)),
                    children: List.generate(subtasks.length, (si) {
                      final st = Map<String, dynamic>.from(subtasks[si] as Map);
                      return CheckboxListTile(
                        dense: true,
                        value: st['completed'] == true,
                        title: Text('${st['text'] ?? ''}', style: TextStyle(fontSize: 13, decoration: st['completed'] == true ? TextDecoration.lineThrough : null, color: st['completed'] == true ? subtleText : foreground)),
                        onChanged: (v) => _toggleSubtask(t, si, v ?? false),
                        controlAffinity: ListTileControlAffinity.leading,
                      );
                    }),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDeadlineCard(Map<String, dynamic> a) {
    final done = a['status'] == 'completed' || a['status'] == 'submitted';
    final priority = '${a['priority'] ?? 'medium'}';
    final pColor = priorityColor(priority);
    final due = DateTime.tryParse('${a['due_at']}')?.toLocal();
    final prog = computeDeadlineProgress(a, tasks);
    final red = dangerColor;
    final pct = (prog.progress * 100).round();

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      color: done ? null : red.withValues(alpha: .06),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: () => _editDeadline(a),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: done ? outlineColor : red.withValues(alpha: .28)),
          ),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(21),
              border: Border(left: BorderSide(color: done ? subtleText.withValues(alpha: .35) : red, width: 4.5)),
            ),
            padding: const EdgeInsets.fromLTRB(10, 11, 8, 11),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Checkbox(
                      value: done,
                      shape: const CircleBorder(),
                      onChanged: (_) => _toggleDeadline(a),
                      activeColor: red,
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${a['title']}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: FontWeight.w900,
                              fontSize: 15.5,
                              decoration: done ? TextDecoration.lineThrough : null,
                              color: done ? subtleText : foreground,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Wrap(
                            spacing: 7,
                            runSpacing: 5,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                                decoration: BoxDecoration(
                                  color: red.withValues(alpha: .15),
                                  borderRadius: BorderRadius.circular(7),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.flag_rounded, size: 12, color: red),
                                    const SizedBox(width: 4),
                                    Text('Deadline', style: TextStyle(color: red, fontSize: 11, fontWeight: FontWeight.w900)),
                                  ],
                                ),
                              ),
                              if (due != null && !done)
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                                  decoration: BoxDecoration(
                                    color: red.withValues(alpha: .18),
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(color: red.withValues(alpha: .35)),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.hourglass_bottom_rounded, size: 12, color: red),
                                      const SizedBox(width: 4),
                                      Text(
                                        deadlineCountdownLabel(due),
                                        style: TextStyle(
                                          color: red,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w900,
                                          fontFeatures: const [FontFeature.tabularFigures()],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              if (due != null)
                                Text(
                                  'Due ${DateFormat('d MMM').format(due)}, ${timeOnlyLabel(due)}',
                                  style: TextStyle(color: foreground.withValues(alpha: .78), fontSize: 11.5, fontWeight: FontWeight.w700),
                                ),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(width: 7, height: 7, decoration: BoxDecoration(color: pColor, shape: BoxShape.circle)),
                                  const SizedBox(width: 4),
                                  Text(priority[0].toUpperCase() + priority.substring(1), style: TextStyle(color: pColor, fontSize: 11, fontWeight: FontWeight.w700)),
                                ],
                              ),
                              if ((a['subject'] ?? '').toString().isNotEmpty)
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(color: panel2, borderRadius: BorderRadius.circular(6)),
                                  child: Text('${a['subject']}', style: TextStyle(color: mutedText, fontSize: 11, fontWeight: FontWeight.w700)),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    _syncIcon(pendingDeadlineIds.contains('${a['id']}')),
                    IconButton(
                      tooltip: 'Deadline options',
                      visualDensity: VisualDensity.compact,
                      icon: Icon(Icons.more_horiz_rounded, size: 20, color: subtleText),
                      onPressed: () => showDayFlowItemActionsSheet(
                        context,
                        title: '${a['title'] ?? 'Deadline'}',
                        subtitle: 'Deadline',
                        accentColor: red,
                        icon: Icons.flag_rounded,
                        actions: [
                          DayFlowSheetAction(icon: Icons.edit_outlined, label: 'Edit & manage tasks', subtitle: 'Update due time, assigned tasks, or alarm', color: red, onTap: () => _editDeadline(a)),
                        ],
                        onDelete: () => _removeItem('assignments', 'Deadline', a),
                      ),
                    ),
                  ],
                ),
                // Progress tracking & assigned tasks section
                if (prog.total > 0) ...[
                  const SizedBox(height: 10),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 10, 2),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              'Progress',
                              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: mutedText),
                            ),
                            const Spacer(),
                            Text(
                              '${prog.completed}/${prog.total} tasks • $pct%',
                              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900, color: red),
                            ),
                          ],
                        ),
                        const SizedBox(height: 5),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(999),
                          child: TweenAnimationBuilder<double>(
                            tween: Tween<double>(end: prog.progress),
                            duration: const Duration(milliseconds: 320),
                            curve: Curves.easeOutCubic,
                            builder: (_, val, __) => LinearProgressIndicator(
                              value: val,
                              minHeight: 7,
                              backgroundColor: red.withValues(alpha: .15),
                              valueColor: AlwaysStoppedAnimation<Color>(val >= 0.999 ? mint : red),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        for (final t in prog.linkedTasks.take(3))
                          InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: () => _toggleTask(t),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 3),
                              child: Row(
                                children: [
                                  Icon(
                                    t['status'] == 'completed' ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                                    size: 16,
                                    color: t['status'] == 'completed' ? mint : red.withValues(alpha: .75),
                                  ),
                                  const SizedBox(width: 7),
                                  Expanded(
                                    child: Text(
                                      '${t['title']}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                        decoration: t['status'] == 'completed' ? TextDecoration.lineThrough : null,
                                        color: t['status'] == 'completed' ? subtleText : foreground,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        for (var ci = 0; ci < prog.checklist.length && (prog.linkedTasks.length + ci) < 4; ci++)
                          InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: () => _toggleDeadlineChecklistItem(a, ci),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 3),
                              child: Row(
                                children: [
                                  Icon(
                                    prog.checklist[ci]['completed'] == true ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                                    size: 16,
                                    color: prog.checklist[ci]['completed'] == true ? mint : red.withValues(alpha: .75),
                                  ),
                                  const SizedBox(width: 7),
                                  Expanded(
                                    child: Text(
                                      '${prog.checklist[ci]['text']}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                        decoration: prog.checklist[ci]['completed'] == true ? TextDecoration.lineThrough : null,
                                        color: prog.checklist[ci]['completed'] == true ? subtleText : foreground,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        if (prog.total > 4)
                          Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: Text(
                              '+${prog.total - 4} more tasks — tap to view all',
                              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: red.withValues(alpha: .85)),
                            ),
                          ),
                      ],
                    ),
                  ),
                ] else if (!done) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(48, 2, 10, 2),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => _editDeadline(a),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.add_task_rounded, size: 14, color: red.withValues(alpha: .85)),
                          const SizedBox(width: 5),
                          Text(
                            'Add to-do items to track progress',
                            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: red.withValues(alpha: .85)),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEventCard(Map<String, dynamic> e) {
    final baseDate = DateTime.tryParse('${e['starts_at']}')?.toLocal();
    final meta = extractEventMeta(e);
    final repeat = '${meta['repeat']}';
    final displayDate = nextEventOccurrence(baseDate, repeat);
    final typeLabel = eventTypeDisplayLabel(e);
    final typeIcon = eventTypeIcon(e);
    return Card(
      margin: const EdgeInsets.only(bottom: 9),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: () => _editEvent(e),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            border: Border(left: BorderSide(color: orange, width: 4)),
          ),
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: orange.withValues(alpha: .14), borderRadius: BorderRadius.circular(13)),
                child: Icon(typeIcon, color: orange, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${e['title']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 7,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(color: orange.withValues(alpha: .14), borderRadius: BorderRadius.circular(7)),
                          child: Text(typeLabel, style: TextStyle(color: orange, fontSize: 11, fontWeight: FontWeight.w800)),
                        ),
                        if (repeat != 'none')
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(color: accent.withValues(alpha: .13), borderRadius: BorderRadius.circular(7)),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.repeat_rounded, size: 11.5, color: accent),
                                const SizedBox(width: 3),
                                Text(eventRepeatLabel(repeat), style: TextStyle(color: accent, fontSize: 10.5, fontWeight: FontWeight.w800)),
                              ],
                            ),
                          ),
                        if (displayDate != null)
                          Text(timeOnlyLabel(displayDate), style: TextStyle(color: foreground.withValues(alpha: .82), fontSize: 12, fontWeight: FontWeight.w700)),
                        if ((e['subject'] ?? '').toString().isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(color: panel2, borderRadius: BorderRadius.circular(6)),
                            child: Text('${e['subject']}', style: TextStyle(color: mutedText, fontSize: 11, fontWeight: FontWeight.w700)),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              if (displayDate != null && displayDate.isAfter(DateTime.now()))
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(color: orange.withValues(alpha: .14), borderRadius: BorderRadius.circular(999)),
                  child: Text(relativeCountdownLabel(displayDate), style: TextStyle(color: orange, fontSize: 11, fontWeight: FontWeight.w800)),
                ),
              const SizedBox(width: 6),
              _syncIcon(pendingEventIds.contains('${e['id']}')),
              IconButton(
                tooltip: 'Event options',
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.more_horiz_rounded, size: 20, color: subtleText),
                onPressed: () => showDayFlowItemActionsSheet(
                  context,
                  title: '${e['title'] ?? 'Event'}',
                  subtitle: typeLabel,
                  accentColor: orange,
                  icon: typeIcon,
                  actions: [
                    DayFlowSheetAction(icon: Icons.edit_outlined, label: 'Edit event', subtitle: 'Update type, repeat, time, or alarm', color: orange, onTap: () => _editEvent(e)),
                  ],
                  onDelete: () => _removeItem('exams', 'Event', e),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Map<String, dynamic> extractEventMeta(Map<String, dynamic> row) {
  final raw = row['attachments'];
  if (raw is List) {
    for (final item in raw) {
      if (item is Map && item['_dayflow_meta'] == 'event') {
        final type = '${item['eventType'] ?? 'custom'}';
        final repeat = '${item['repeat'] ?? 'none'}';
        return {
          'eventType': const ['birthday', 'anniversary', 'custom'].contains(type) ? type : 'custom',
          'customEventType': '${item['customEventType'] ?? ''}'.trim(),
          'repeat': const ['none', 'weekly', 'monthly', 'yearly'].contains(repeat) ? repeat : 'none',
        };
      }
    }
  }
  return {'eventType': 'custom', 'customEventType': '', 'repeat': 'none'};
}

String eventTypeDisplayLabel(Map<String, dynamic> row) {
  final meta = extractEventMeta(row);
  final type = '${meta['eventType']}';
  if (type == 'birthday') return 'Birthday';
  if (type == 'anniversary') return 'Anniversary';
  final custom = '${meta['customEventType']}'.trim();
  return custom.isNotEmpty ? custom : 'Event';
}

IconData eventTypeIcon(Map<String, dynamic> row) {
  final meta = extractEventMeta(row);
  final type = '${meta['eventType']}';
  if (type == 'birthday') return Icons.cake_rounded;
  if (type == 'anniversary') return Icons.favorite_rounded;
  return Icons.event_rounded;
}

String eventRepeatLabel(String repeat) => switch (repeat) {
      'weekly' => 'Every week',
      'monthly' => 'Every month',
      'yearly' => 'Every year',
      _ => 'Once',
    };

DateTime? nextEventOccurrence(DateTime? base, String repeat) {
  if (base == null || repeat == 'none') return base;
  final now = DateTime.now();
  final todayStart = DateTime(now.year, now.month, now.day);
  var d = base;
  var guard = 0;
  while (d.isBefore(todayStart) && guard < 600) {
    guard++;
    if (repeat == 'weekly') {
      d = DateTime(d.year, d.month, d.day + 7, d.hour, d.minute);
    } else if (repeat == 'monthly') {
      final nextMonth = d.month == 12 ? DateTime(d.year + 1, 1, 1) : DateTime(d.year, d.month + 1, 1);
      final lastDay = DateTime(nextMonth.year, nextMonth.month + 1, 0).day;
      d = DateTime(nextMonth.year, nextMonth.month, base.day > lastDay ? lastDay : base.day, d.hour, d.minute);
    } else if (repeat == 'yearly') {
      final targetYear = d.year + 1;
      final lastDay = DateTime(targetYear, base.month + 1, 0).day;
      d = DateTime(targetYear, base.month, base.day > lastDay ? lastDay : base.day, d.hour, d.minute);
    } else {
      break;
    }
  }
  return d;
}

bool eventOccursOnDay(DateTime? base, String repeat, DateTime day) {
  if (base == null) return false;
  if (base.year == day.year && base.month == day.month && base.day == day.day) return true;
  if (repeat == 'none') return false;
  final baseDay = DateTime(base.year, base.month, base.day);
  final targetDay = DateTime(day.year, day.month, day.day);
  if (targetDay.isBefore(baseDay)) return false;
  if (repeat == 'weekly') return targetDay.weekday == baseDay.weekday;
  if (repeat == 'monthly') {
    final lastDay = DateTime(day.year, day.month + 1, 0).day;
    final expectedDay = base.day > lastDay ? lastDay : base.day;
    return day.day == expectedDay;
  }
  if (repeat == 'yearly') {
    final lastDay = DateTime(day.year, base.month + 1, 0).day;
    final expectedDay = base.day > lastDay ? lastDay : base.day;
    return day.month == base.month && day.day == expectedDay;
  }
  return false;
}

Map<String, dynamic> extractDeadlineMeta(Map<String, dynamic> row) {
  final raw = row['attachments'];
  if (raw is List) {
    for (final item in raw) {
      if (item is Map && item['_dayflow_meta'] == 'deadline') {
        final ids = (item['linkedTaskIds'] is List)
            ? (item['linkedTaskIds'] as List).map((e) => '$e').where((e) => e.isNotEmpty).toList()
            : <String>[];
        final list = <Map<String, dynamic>>[];
        if (item['checklist'] is List) {
          for (final c in item['checklist'] as List) {
            if (c is Map && '${c['text'] ?? ''}'.trim().isNotEmpty) {
              list.add({'text': '${c['text']}'.trim(), 'completed': c['completed'] == true});
            }
          }
        }
        return {'linkedTaskIds': ids, 'checklist': list};
      }
    }
  }
  return {'linkedTaskIds': <String>[], 'checklist': <Map<String, dynamic>>[]};
}

String deadlineCountdownLabel(DateTime due) {
  final now = DateTime.now();
  final diff = due.difference(now);
  if (!diff.isNegative) {
    final d = diff.inDays;
    final h = diff.inHours % 24;
    final m = diff.inMinutes % 60;
    if (d > 0) return '${d}d ${h}h ${m}m left';
    if (h > 0) return '${h}h ${m}m left';
    if (m > 0) return '${m}m left';
    return '< 1m left';
  }
  final past = now.difference(due);
  final d = past.inDays;
  final h = past.inHours % 24;
  final m = past.inMinutes % 60;
  if (d > 0) return 'Overdue ${d}d ${h}h';
  if (h > 0) return 'Overdue ${h}h ${m}m';
  return 'Overdue ${m > 0 ? m : 1}m';
}

({int completed, int total, double progress, List<Map<String, dynamic>> linkedTasks, List<Map<String, dynamic>> checklist}) computeDeadlineProgress(
  Map<String, dynamic> deadline,
  List<Map<String, dynamic>> allTasks,
) {
  final meta = extractDeadlineMeta(deadline);
  final linkedIds = List<String>.from(meta['linkedTaskIds'] as List);
  final checklist = List<Map<String, dynamic>>.from(meta['checklist'] as List);
  final linkedTasks = allTasks.where((t) => linkedIds.contains('${t['id']}')).toList();
  var completed = 0;
  for (final t in linkedTasks) {
    if (t['status'] == 'completed') completed++;
  }
  for (final c in checklist) {
    if (c['completed'] == true) completed++;
  }
  final total = linkedTasks.length + checklist.length;
  final progress = total == 0 ? 0.0 : (completed / total).clamp(0.0, 1.0);
  return (completed: completed, total: total, progress: progress, linkedTasks: linkedTasks, checklist: checklist);
}

class _UnifiedPlannerItem {
  final String kind;
  final DateTime? when;
  final Map<String, dynamic> row;
  const _UnifiedPlannerItem({required this.kind, required this.when, required this.row});
}

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});
  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  final name = TextEditingController(),
      username = TextEditingController(),
      university = TextEditingController(),
      department = TextEditingController(),
      semester = TextEditingController(),
      referenceId = TextEditingController(),
      program = TextEditingController(),
      academicYear = TextEditingController(),
      phone = TextEditingController();
  bool loading = true, saving = false;
  String email = '';
  String error = '';
  int completedTasksCount = 0;
  double trackedHours = 0;
  int activeDaysCount = 0;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    for (final c in [name, username, university, department, semester, referenceId, program, academicYear, phone]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> load() async {
    try {
      final uid = currentUid()!;
      email = supabase.auth.currentUser?.email ?? '';
      final results = await Future.wait<dynamic>([
        ProfileRepository.fetchProfile(uid),
        PlannerRepository.selectRows('study_tasks'),
        PlannerRepository.selectRows('study_sessions'),
      ]);
      final row = results[0] as Map<String, dynamic>?;
      final tasks = List<Map<String, dynamic>>.from(results[1] as List);
      final sessions = List<Map<String, dynamic>>.from(results[2] as List).where((s) => s['ended_at'] != null).toList();
      error = '';
      if (row != null) {
        name.text = '${row['display_name'] ?? ''}';
        username.text = '${row['username'] ?? ''}';
        university.text = '${row['university'] ?? ''}';
        department.text = '${row['department'] ?? ''}';
        semester.text = '${row['semester'] ?? ''}';
        referenceId.text = '${row['student_id'] ?? ''}';
        program.text = '${row['program'] ?? ''}';
        academicYear.text = '${row['academic_year'] ?? ''}';
        phone.text = '${row['phone'] ?? ''}';
      }
      completedTasksCount = tasks.where((t) => t['status'] == 'completed').length;
      final totalSec = sessions.fold<int>(0, (sum, s) => sum + ((s['duration_seconds'] as num?)?.toInt() ?? 0));
      trackedHours = totalSec / 3600.0;
      activeDaysCount = sessions
          .map((s) {
            final d = DateTime.tryParse('${s['started_at']}')?.toLocal();
            return d == null ? '' : DateFormat('yyyy-MM-dd').format(d);
          })
          .where((d) => d.isNotEmpty)
          .toSet()
          .length;
    } catch (e) {
      error = 'Could not load profile: $e';
    }
    if (mounted) setState(() => loading = false);
  }

  Future<bool> _saveProfile() async {
    if (name.text.trim().isEmpty) {
      setState(() => error = 'Please enter your full name.');
      return false;
    }
    setState(() {
      saving = true;
      error = '';
    });
    try {
      final synced = await ProfileRepository.saveProfile(currentUid()!, {
        'id': currentUid(),
        'display_name': name.text.trim(),
        'username': username.text.trim().isEmpty ? null : username.text.trim().toLowerCase(),
        'university': university.text.trim(),
        'department': department.text.trim(),
        'semester': semester.text.trim(),
        'student_id': referenceId.text.trim(),
        'program': program.text.trim(),
        'academic_year': academicYear.text.trim(),
        'phone': phone.text.trim(),
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(synced ? 'Profile updated.' : 'Profile saved offline — will sync when online.')),
        );
      }
      return true;
    } catch (e) {
      if (mounted) setState(() => error = 'Could not save profile: $e');
      return false;
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> _openEditSheet({String initialSection = 'Personal'}) async {
    var section = initialSection;
    var sheetSaving = false;
    String? sheetError;

    await showModalBottomSheet<void>(
      context: context,
      sheetAnimationStyle: DayFlowMotion.sheetAnimation(context),
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: bg,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) {
          final liveName = name.text.trim().isEmpty ? 'Your name' : name.text.trim();
          final liveHandle = username.text.trim();
          final liveInitials = liveName
              .split(RegExp(r'\s+'))
              .where((p) => p.isNotEmpty)
              .take(2)
              .map((p) => p[0].toUpperCase())
              .join();

          Widget modernRowField({
            required TextEditingController controller,
            required String label,
            required String hint,
            required IconData icon,
            required Color iconColor,
            TextCapitalization cap = TextCapitalization.words,
            TextInputType? type,
            bool liveHeader = false,
            bool showClear = true,
          }) =>
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: iconColor.withValues(alpha: .14),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(icon, color: iconColor, size: 19),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(label.toUpperCase(), style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: .9, color: subtleText)),
                          TextField(
                            controller: controller,
                            textCapitalization: cap,
                            keyboardType: type,
                            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                            onChanged: (_) => setModal(() {}),
                            decoration: InputDecoration(
                              isDense: true,
                              filled: false,
                              hintText: hint,
                              hintStyle: TextStyle(color: subtleText.withValues(alpha: .65), fontWeight: FontWeight.w500),
                              contentPadding: const EdgeInsets.only(top: 4, bottom: 2),
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (showClear && controller.text.isNotEmpty)
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        onPressed: () {
                          controller.clear();
                          setModal(() {});
                        },
                        icon: Icon(Icons.close_rounded, size: 17, color: subtleText),
                      ),
                  ],
                ),
              );

          Widget pillTab(String id, String label, IconData icon) {
            final active = section == id;
            return Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => setModal(() => section = id),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  decoration: BoxDecoration(
                    color: active ? accent : Colors.transparent,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(icon, size: 17, color: active ? onAccent : mutedText),
                      const SizedBox(width: 7),
                      Text(label, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: active ? onAccent : mutedText)),
                    ],
                  ),
                ),
              ),
            );
          }

          return Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * .88),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Top Bar
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
                    child: Row(
                      children: [
                        const Expanded(
                          child: Text('Edit profile', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900, letterSpacing: -.4)),
                        ),
                        IconButton.filledTonal(
                          visualDensity: VisualDensity.compact,
                          onPressed: () => Navigator.pop(ctx),
                          icon: const Icon(Icons.close_rounded, size: 19),
                        ),
                      ],
                    ),
                  ),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Live Avatar Preview Strip
                          Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(colors: heroGradient, begin: Alignment.topLeft, end: Alignment.bottomRight),
                              borderRadius: BorderRadius.circular(22),
                              border: Border.all(color: AppPreferences.palette.isLight ? accent.withValues(alpha: .16) : Colors.white.withValues(alpha: .08)),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 52,
                                  height: 52,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    gradient: LinearGradient(colors: [accent, mint], begin: Alignment.topLeft, end: Alignment.bottomRight),
                                  ),
                                  child: Center(
                                    child: Text(liveInitials.isEmpty ? '?' : liveInitials, style: TextStyle(color: onColor(accent), fontSize: 19, fontWeight: FontWeight.w900)),
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(liveName, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w900, color: heroForeground)),
                                      const SizedBox(height: 2),
                                      Text(
                                        liveHandle.isNotEmpty ? '@$liveHandle • $email' : email,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(fontSize: 12, color: heroMuted, fontWeight: FontWeight.w600),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 16),
                          // Modern Pill Switcher
                          Container(
                            padding: const EdgeInsets.all(4),
                            decoration: BoxDecoration(
                              color: panel,
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(color: outlineColor),
                            ),
                            child: Row(
                              children: [
                                pillTab('Personal', 'Personal', Icons.person_outline_rounded),
                                pillTab('Work', 'Work & Groups', Icons.work_outline_rounded),
                              ],
                            ),
                          ),
                          const SizedBox(height: 16),
                          // Grouped Inset Card Fields
                          Container(
                            decoration: BoxDecoration(
                              color: panel,
                              borderRadius: BorderRadius.circular(22),
                              border: Border.all(color: outlineColor),
                            ),
                            child: Column(
                              children: section == 'Personal'
                                  ? [
                                      modernRowField(controller: name, label: 'Full name *', hint: 'Enter your full name', icon: Icons.person_outline_rounded, iconColor: accent, liveHeader: true, showClear: false),
                                      Divider(height: 1, indent: 64, color: outlineColor),
                                      modernRowField(controller: username, label: 'Username', hint: 'e.g. alex_chen', icon: Icons.alternate_email_rounded, iconColor: mint, cap: TextCapitalization.none, liveHeader: true),
                                      Divider(height: 1, indent: 64, color: outlineColor),
                                      modernRowField(controller: phone, label: 'Phone (optional)', hint: 'Add phone number', icon: Icons.phone_outlined, iconColor: orange, type: TextInputType.phone),
                                      Divider(height: 1, indent: 64, color: outlineColor),
                                      modernRowField(controller: referenceId, label: 'Reference ID (optional)', hint: 'ID or handle', icon: Icons.badge_outlined, iconColor: accent, cap: TextCapitalization.none),
                                    ]
                                  : [
                                      modernRowField(controller: university, label: 'Organization / workplace', hint: 'Company, studio, or school', icon: Icons.account_balance_outlined, iconColor: accent),
                                      Divider(height: 1, indent: 64, color: outlineColor),
                                      modernRowField(controller: program, label: 'Role / profession', hint: 'Designer, developer, student…', icon: Icons.work_outline_rounded, iconColor: mint),
                                      Divider(height: 1, indent: 64, color: outlineColor),
                                      modernRowField(controller: department, label: 'Team / department', hint: 'Product, engineering…', icon: Icons.groups_outlined, iconColor: orange),
                                      Divider(height: 1, indent: 64, color: outlineColor),
                                      modernRowField(controller: semester, label: 'Group / planning period', hint: 'Q4, Sprint 12…', icon: Icons.calendar_month_outlined, iconColor: accent),
                                      Divider(height: 1, indent: 64, color: outlineColor),
                                      modernRowField(controller: academicYear, label: 'Year / planning cycle', hint: '2026', icon: Icons.event_note_outlined, iconColor: mint),
                                    ],
                            ),
                          ),
                          if (sheetError != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(color: dangerColor.withValues(alpha: .12), borderRadius: BorderRadius.circular(14)),
                                child: Text(sheetError!, style: TextStyle(color: dangerColor, fontWeight: FontWeight.w700, fontSize: 13)),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  // Pinned Action Bar
                  Container(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                    decoration: BoxDecoration(color: bg, border: Border(top: BorderSide(color: outlineColor))),
                    child: Row(
                      children: [
                        Expanded(
                          child: SizedBox(
                            height: 50,
                            child: OutlinedButton(
                              onPressed: sheetSaving ? null : () => Navigator.pop(ctx),
                              child: const Text('Cancel'),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: SizedBox(
                            height: 50,
                            child: FilledButton(
                              onPressed: sheetSaving
                                  ? null
                                  : () async {
                                      if (name.text.trim().isEmpty) {
                                        setModal(() => sheetError = 'Please enter your full name.');
                                        return;
                                      }
                                      setModal(() {
                                        sheetSaving = true;
                                        sheetError = null;
                                      });
                                      final ok = await _saveProfile();
                                      if (!ctx.mounted) return;
                                      if (ok) {
                                        Navigator.pop(ctx);
                                        if (mounted) setState(() {});
                                      } else {
                                        setModal(() {
                                          sheetSaving = false;
                                          sheetError = error.isNotEmpty ? error : 'Could not save profile.';
                                        });
                                      }
                                    },
                              style: FilledButton.styleFrom(backgroundColor: accent, foregroundColor: onAccent),
                              child: Text(sheetSaving ? 'Saving…' : 'Save changes', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> logout() async {
    final ok = await showDayFlowConfirmSheet(
      context,
      icon: Icons.logout_rounded,
      title: 'Log out?',
      subtitle: 'Sign out of this device',
      message: 'Your saved data stays safely in your account.',
      confirmLabel: 'Log out',
      destructive: true,
    );
    if (ok != true) return;
    try {
      NotificationService.instance.stopForegroundAlarmWatcher();
      await NotificationService.instance.plugin.cancelAll();
    } catch (e) {
      debugPrint('Could not clear local notifications before logout: $e');
    }
    try {
      await supabase.auth.signOut();
      if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
    } catch (e) {
      if (mounted) setState(() => error = 'Could not log out right now. Check your connection and try again.');
    }
  }

  Widget _statCard(String value, String label, IconData icon, Color color) => Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
          decoration: BoxDecoration(
            color: panel,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: outlineColor),
          ),
          child: Column(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(color: color.withValues(alpha: .15), borderRadius: BorderRadius.circular(10)),
                child: Icon(icon, color: color, size: 17),
              ),
              const SizedBox(height: 8),
              Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, letterSpacing: -.3)),
              const SizedBox(height: 2),
              Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: subtleText, fontSize: 11, fontWeight: FontWeight.w700)),
            ],
          ),
        ),
      );

  Widget _infoRow(IconData icon, String label, String value, {Color? iconColor}) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(color: (iconColor ?? accent).withValues(alpha: .13), borderRadius: BorderRadius.circular(11)),
              child: Icon(icon, color: iconColor ?? accent, size: 18),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: TextStyle(fontSize: 11, color: subtleText, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(
                    value.isEmpty ? 'Not added' : value,
                    style: TextStyle(fontSize: 14.5, fontWeight: value.isEmpty ? FontWeight.w500 : FontWeight.w800, color: value.isEmpty ? subtleText : foreground),
                  ),
                ],
              ),
            ),
          ],
        ),
      );

  Widget _sectionHeader(String title, {String? actionLabel, VoidCallback? onAction}) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
        child: Row(
          children: [
            Expanded(child: Text(title, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900, letterSpacing: 1.3, color: subtleText))),
            if (actionLabel != null && onAction != null)
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: onAction,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  child: Text(actionLabel, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: accent)),
                ),
              ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final display = name.text.trim().isEmpty ? 'Your profile' : name.text.trim();
    final handle = username.text.trim();
    final initials = display.split(RegExp(r'\s+')).where((p) => p.isNotEmpty).take(2).map((p) => p[0].toUpperCase()).join();
    final workItems = <(IconData, String, String)>[
      if (university.text.trim().isNotEmpty) (Icons.account_balance_outlined, 'Organization', university.text.trim()),
      if (program.text.trim().isNotEmpty) (Icons.work_outline_rounded, 'Role / profession', program.text.trim()),
      if (department.text.trim().isNotEmpty) (Icons.groups_outlined, 'Team / department', department.text.trim()),
      if (semester.text.trim().isNotEmpty) (Icons.calendar_month_outlined, 'Group / period', semester.text.trim()),
      if (academicYear.text.trim().isNotEmpty) (Icons.event_note_outlined, 'Cycle / year', academicYear.text.trim()),
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('Profile'),
        actions: [
          IconButton(onPressed: loading ? null : () => _openEditSheet(), tooltip: 'Edit profile', icon: const Icon(Icons.edit_outlined)),
          IconButton(onPressed: loading ? null : load, tooltip: 'Refresh', icon: const Icon(Icons.refresh_rounded)),
        ],
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(18, 6, 18, 32),
                children: [
                  // Centered Modern Profile Hero
                  Container(
                    padding: const EdgeInsets.fromLTRB(22, 26, 22, 22),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(colors: heroGradient, begin: Alignment.topLeft, end: Alignment.bottomRight),
                      borderRadius: BorderRadius.circular(30),
                      border: Border.all(color: AppPreferences.palette.isLight ? accent.withValues(alpha: .16) : Colors.white.withValues(alpha: .08)),
                      boxShadow: [BoxShadow(color: AppPreferences.palette.cardShadow, blurRadius: 24, offset: const Offset(0, 10))],
                    ),
                    child: Column(
                      children: [
                        Container(
                          width: 82,
                          height: 82,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: LinearGradient(colors: [accent, mint], begin: Alignment.topLeft, end: Alignment.bottomRight),
                            boxShadow: [BoxShadow(color: accent.withValues(alpha: .35), blurRadius: 20, offset: const Offset(0, 8))],
                          ),
                          child: Center(
                            child: Text(initials.isEmpty ? '?' : initials, style: TextStyle(color: onColor(accent), fontSize: 30, fontWeight: FontWeight.w900, letterSpacing: -.5)),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(display, textAlign: TextAlign.center, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, letterSpacing: -.5, color: heroForeground)),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          alignment: WrapAlignment.center,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (handle.isNotEmpty)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                                decoration: BoxDecoration(color: accent.withValues(alpha: .18), borderRadius: BorderRadius.circular(999)),
                                child: Text('@$handle', style: TextStyle(color: accent, fontSize: 12, fontWeight: FontWeight.w800)),
                              ),
                            Text(email, style: TextStyle(color: heroMuted, fontSize: 13, fontWeight: FontWeight.w600)),
                          ],
                        ),
                        const SizedBox(height: 18),
                        FilledButton.icon(
                          onPressed: () => _openEditSheet(initialSection: 'Personal'),
                          icon: const Icon(Icons.edit_outlined, size: 17),
                          label: const Text('Edit profile'),
                          style: FilledButton.styleFrom(
                            backgroundColor: accent,
                            foregroundColor: onAccent,
                            minimumSize: const Size(160, 42),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  // Personal Stats Strip
                  Row(
                    children: [
                      _statCard('$completedTasksCount', 'Tasks done', Icons.check_circle_outline_rounded, mint),
                      const SizedBox(width: 10),
                      _statCard('${trackedHours.toStringAsFixed(1)}h', 'Tracked', Icons.timer_outlined, accent),
                      const SizedBox(width: 10),
                      _statCard('$activeDaysCount', 'Active days', Icons.local_fire_department_outlined, orange),
                    ],
                  ),
                  if (error.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(color: dangerColor.withValues(alpha: .12), borderRadius: BorderRadius.circular(14)),
                        child: Text(error, style: TextStyle(color: dangerColor, fontWeight: FontWeight.w700, fontSize: 13)),
                      ),
                    ),
                  // Clean View-First Personal Details Card
                  _sectionHeader('ABOUT YOU', actionLabel: 'Edit', onAction: () => _openEditSheet(initialSection: 'Personal')),
                  Card(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(22),
                      onTap: () => _openEditSheet(initialSection: 'Personal'),
                      child: Column(
                        children: [
                          _infoRow(Icons.mail_outline_rounded, 'Email', email, iconColor: accent),
                          if (phone.text.trim().isNotEmpty) ...[
                            Divider(height: 1, indent: 64, color: outlineColor),
                            _infoRow(Icons.phone_outlined, 'Phone', phone.text.trim(), iconColor: mint),
                          ],
                          if (referenceId.text.trim().isNotEmpty) ...[
                            Divider(height: 1, indent: 64, color: outlineColor),
                            _infoRow(Icons.badge_outlined, 'Reference ID', referenceId.text.trim(), iconColor: orange),
                          ],
                        ],
                      ),
                    ),
                  ),
                  // Clean Optional Work & Groups Card
                  _sectionHeader('WORK & GROUPS', actionLabel: workItems.isEmpty ? 'Add' : 'Edit', onAction: () => _openEditSheet(initialSection: 'Work')),
                  Card(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(22),
                      onTap: () => _openEditSheet(initialSection: 'Work'),
                      child: workItems.isEmpty
                          ? ListTile(
                              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                              leading: Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(color: panel2, borderRadius: BorderRadius.circular(13)),
                                child: Icon(Icons.work_outline_rounded, color: mutedText, size: 20),
                              ),
                              title: const Text('Add optional work or group info', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                              subtitle: Text('Organization, role, team, or planning cycle', style: TextStyle(color: subtleText, fontSize: 12)),
                              trailing: Icon(Icons.add_circle_outline_rounded, color: accent),
                            )
                          : Column(
                              children: [
                                for (var i = 0; i < workItems.length; i++) ...[
                                  if (i > 0) Divider(height: 1, indent: 64, color: outlineColor),
                                  _infoRow(workItems[i].$1, workItems[i].$2, workItems[i].$3, iconColor: i.isEven ? mint : accent),
                                ],
                              ],
                            ),
                    ),
                  ),
                  // Quick Account Actions
                  _sectionHeader('ACCOUNT'),
                  Card(
                    child: Column(
                      children: [
                        ListTile(
                          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                          leading: Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(color: accent.withValues(alpha: .14), borderRadius: BorderRadius.circular(12)),
                            child: Icon(Icons.tune_rounded, color: accent, size: 19),
                          ),
                          title: const Text('Appearance & settings', style: TextStyle(fontWeight: FontWeight.w800)),
                          subtitle: Text('Themes, time format, and backups', style: TextStyle(color: mutedText, fontSize: 12)),
                          trailing: Icon(Icons.chevron_right_rounded, color: subtleText),
                          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsPage())),
                        ),
                        Divider(height: 1, indent: 68, color: outlineColor),
                        ListTile(
                          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                          leading: Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(color: orange.withValues(alpha: .14), borderRadius: BorderRadius.circular(12)),
                            child: Icon(Icons.notifications_active_outlined, color: orange, size: 19),
                          ),
                          title: const Text('Alerts & Alarms', style: TextStyle(fontWeight: FontWeight.w800)),
                          subtitle: Text('Pre-task alerts and exact alarms', style: TextStyle(color: mutedText, fontSize: 12)),
                          trailing: Icon(Icons.chevron_right_rounded, color: subtleText),
                          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NotificationsPage())),
                        ),
                        Divider(height: 1, indent: 68, color: outlineColor),
                        ListTile(
                          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                          leading: Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(color: dangerColor.withValues(alpha: .14), borderRadius: BorderRadius.circular(12)),
                            child: Icon(Icons.logout_rounded, color: dangerColor, size: 19),
                          ),
                          title: Text('Log out', style: TextStyle(fontWeight: FontWeight.w800, color: dangerColor)),
                          subtitle: Text('Sign out of your account', style: TextStyle(color: mutedText, fontSize: 12)),
                          trailing: Icon(Icons.chevron_right_rounded, color: dangerColor.withValues(alpha: .7)),
                          onTap: saving ? null : logout,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

class NotificationsPage extends StatefulWidget {
  const NotificationsPage({super.key});
  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage> {
  bool loading = true;
  bool _loadInProgress = false;
  String? error;
  List<PlannerEvent> events = [];
  Set<String> reviewed = {};
  bool remindersEnabled = true;
  bool alarmEnabled = true;
  bool exactAlarmsAllowed = true;
  bool notificationsAllowed = true;
  Set<int> preMinutes = {1440, 60, 15};

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (_loadInProgress) return;
    _loadInProgress = true;
    if (mounted) {
      setState(() {
        if (events.isEmpty) loading = true;
        error = null;
      });
    }
    try {
      final results = await Future.wait<dynamic>([
        AppPreferences.loadItemAlarms(),
        AppPreferences.reviewedReminders(),
        AppPreferences.remindersEnabled(),
        AppPreferences.alarmEnabled(),
        AppPreferences.preReminderMinutes(),
        NotificationService.instance.areNotificationsEnabled(),
        NotificationService.instance.canScheduleExactAlarms(),
        PlannerRepository.selectRows('study_tasks'),
        PlannerRepository.selectRows('assignments'),
        PlannerRepository.selectRows('exams'),
      ]);
      reviewed = results[1] as Set<String>;
      remindersEnabled = results[2] as bool;
      alarmEnabled = results[3] as bool;
      preMinutes = (results[4] as List<int>).toSet();
      notificationsAllowed = results[5] as bool;
      exactAlarmsAllowed = results[6] as bool;
      final now = DateTime.now();
      final list = <PlannerEvent>[];
      for (final raw in results[7] as List) {
        final r = Map<String, dynamic>.from(raw as Map);
        final d = DateTime.tryParse('${r['scheduled_at']}')?.toLocal();
        if (d != null && d.isAfter(now) && r['status'] != 'completed' && r['status'] != 'skipped' && r['status'] != 'postponed') {
          list.add(PlannerEvent(type: 'Task', title: '${r['title'] ?? 'Task'}', when: d, priority: '${r['priority'] ?? 'medium'}', subject: '${r['subject'] ?? ''}', id: '${r['id']}'));
        }
      }
      for (final raw in results[8] as List) {
        final r = Map<String, dynamic>.from(raw as Map);
        final d = DateTime.tryParse('${r['due_at']}')?.toLocal();
        if (d != null && d.isAfter(now) && r['status'] != 'completed' && r['status'] != 'submitted') {
          list.add(PlannerEvent(type: 'Assignment', title: '${r['title'] ?? 'Deadline'}', when: d, priority: '${r['priority'] ?? 'medium'}', subject: '${r['subject'] ?? ''}', id: '${r['id']}'));
        }
      }
      for (final raw in results[9] as List) {
        final r = Map<String, dynamic>.from(raw as Map);
        final d = DateTime.tryParse('${r['starts_at']}')?.toLocal();
        if (d != null && d.isAfter(now)) {
          list.add(PlannerEvent(type: 'Exam', title: '${r['title'] ?? 'Event'}', when: d, priority: 'high', subject: '${r['subject'] ?? ''}', id: '${r['id']}'));
        }
      }
      list.sort((a, b) => a.when.compareTo(b.when));
      if (!mounted) return;
      setState(() { events = list; loading = false; });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(NotificationService.instance.syncForCurrentUser());
      });
    } catch (e) {
      if (mounted) setState(() { error = 'Could not load alerts: $e'; loading = false; });
    } finally {
      _loadInProgress = false;
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Alerts & Alarms'),
          actions: [IconButton(onPressed: load, tooltip: 'Refresh schedule', icon: const Icon(Icons.refresh_rounded))],
        ),
        body: loading && events.isEmpty
            ? const Center(child: CircularProgressIndicator())
            : RefreshIndicator(
                onRefresh: load,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
                  children: [
                    Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(gradient: LinearGradient(colors: heroGradient), borderRadius: BorderRadius.circular(24)),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.alarm_on_rounded, color: mint, size: 26),
                              const SizedBox(width: 10),
                              Expanded(child: Text('Two-stage smart alerts', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: heroForeground))),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Get a heads-up notification before your task starts, then a full alarm right when it\'s time—even when DayFlow is closed.',
                            style: TextStyle(color: heroMuted, height: 1.4),
                          ),
                          const SizedBox(height: 14),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: () async {
                                    await NotificationService.instance.sendTestPreReminder();
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Sent test pre-task notification.')));
                                    }
                                  },
                                  icon: const Icon(Icons.notifications_outlined, size: 17),
                                  label: const Text('Test alert'),
                                  style: OutlinedButton.styleFrom(foregroundColor: heroForeground, side: BorderSide(color: heroForeground.withValues(alpha: .35))),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: FilledButton.icon(
                                  onPressed: () async => NotificationService.instance.sendTestAlarm(),
                                  icon: const Icon(Icons.alarm_rounded, size: 17),
                                  label: const Text('Test pop now'),
                                  style: FilledButton.styleFrom(backgroundColor: mint, foregroundColor: onColor(mint)),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              onPressed: () async {
                                await NotificationService.instance.scheduleBackgroundTestAlarm(seconds: 10);
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('Background alarm scheduled for 10s from now — press Home to test outside the app!')),
                                  );
                                }
                              },
                              icon: const Icon(Icons.schedule_send_rounded, size: 17),
                              label: const Text('Test background alarm in 10s (leave app)'),
                              style: OutlinedButton.styleFrom(foregroundColor: heroForeground, side: BorderSide(color: heroForeground.withValues(alpha: .35))),
                            ),
                          ),
                          const SizedBox(height: 8),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              onPressed: () async {
                                await NotificationService.instance.requestFullScreenAlarmPermission();
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('Enable "Full-screen notifications" so alarms wake your locked screen.')),
                                  );
                                }
                              },
                              icon: const Icon(Icons.phonelink_ring_rounded, size: 17),
                              label: const Text('Allow full-screen lock-screen alarms'),
                              style: OutlinedButton.styleFrom(foregroundColor: heroForeground, side: BorderSide(color: heroForeground.withValues(alpha: .35))),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (!notificationsAllowed || !exactAlarmsAllowed) ...[
                      const SizedBox(height: 14),
                      Card(
                        color: warningPanel,
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(Icons.warning_amber_rounded, color: orange),
                                  const SizedBox(width: 8),
                                  const Expanded(child: Text('Enable background alarm permission', style: TextStyle(fontWeight: FontWeight.w900))),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Android requires Notifications and Exact Alarms permission so alarms ring on time when DayFlow is closed.',
                                style: TextStyle(color: mutedText, fontSize: 12.5, height: 1.35),
                              ),
                              const SizedBox(height: 10),
                              FilledButton.icon(
                                onPressed: () async {
                                  await NotificationService.instance.requestPermissionsExplicitly();
                                  await load();
                                },
                                icon: const Icon(Icons.verified_user_outlined, size: 18),
                                label: const Text('Grant permissions'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    if (error != null) Text(error!, style: TextStyle(color: dangerColor)),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              value: remindersEnabled,
                              title: const Text('Pre-task notifications', style: TextStyle(fontWeight: FontWeight.w800)),
                              subtitle: Text('Heads-up notification before scheduled time', style: TextStyle(color: mutedText, fontSize: 12.5)),
                              onChanged: (v) async {
                                if (mounted) setState(() => remindersEnabled = v);
                                await AppPreferences.setRemindersEnabled(v);
                                await NotificationService.instance.syncForCurrentUser();
                              },
                            ),
                            if (remindersEnabled) ...[
                              const SizedBox(height: 4),
                              Text('Notify me before', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: mutedText)),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                children: [
                                  for (final m in AppPreferences.availablePreMinutes)
                                    FilterChip(
                                      label: Text(AppPreferences.formatOffsetLabel(m).replaceFirst(' before', '')),
                                      selected: preMinutes.contains(m),
                                      onSelected: (v) async {
                                        final next = {...preMinutes};
                                        if (v) {
                                          next.add(m);
                                        } else {
                                          next.remove(m);
                                        }
                                        if (next.isEmpty) next.add(15);
                                        await AppPreferences.setPreReminderMinutes(next);
                                        if (mounted) setState(() => preMinutes = next);
                                        await NotificationService.instance.syncForCurrentUser();
                                      },
                                    ),
                                ],
                              ),
                            ],
                            const Divider(height: 24),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              value: alarmEnabled,
                              title: const Text('Exact-time alarm pop', style: TextStyle(fontWeight: FontWeight.w800)),
                              subtitle: Text('Rings & pops at the exact scheduled time even when closed', style: TextStyle(color: mutedText, fontSize: 12.5)),
                              onChanged: (v) async {
                                if (mounted) setState(() => alarmEnabled = v);
                                await AppPreferences.setAlarmEnabled(v);
                                await NotificationService.instance.syncForCurrentUser();
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Upcoming schedule (${events.where((e) => !reviewed.contains('${e.type}:${e.id}')).length} active)',
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
                    ),
                    const SizedBox(height: 10),
                    if (events.isEmpty)
                      const EmptyState(
                        icon: Icons.notifications_off_outlined,
                        title: 'No upcoming alerts',
                        subtitle: 'Add a task, deadline, or event with a future time to schedule pre-alerts and alarms.',
                      ),
                    ...events.map((e) {
                      final diffMin = e.when.difference(DateTime.now()).inMinutes;
                      final activePre = AppPreferences.availablePreMinutes.where((m) => remindersEnabled && preMinutes.contains(m) && diffMin > m).toList();
                      return Card(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: ListTile(
                            leading: Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(color: e.color.withValues(alpha: .14), borderRadius: BorderRadius.circular(14)),
                              child: Icon(e.type == 'Task' ? Icons.task_alt_rounded : e.type == 'Assignment' ? Icons.flag_circle_outlined : Icons.event_rounded, color: e.color),
                            ),
                            title: Text(e.title, style: const TextStyle(fontWeight: FontWeight.w800)),
                            subtitle: Padding(
                              padding: const EdgeInsets.only(top: 5),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('${displayEventType(e.type)} • ${dateTimeLabel(e.when)}', style: TextStyle(color: mutedText, fontSize: 12)),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 6,
                                    children: [
                                      if (alarmEnabled && e.id != null && AppPreferences.isItemAlarmEnabledSync(e.type, e.id!)) _ReminderChip(label: '⏰ Alarm at ${timeOnlyLabel(e.when)}', color: orange),
                                      for (final m in activePre) _ReminderChip(label: AppPreferences.formatOffsetLabel(m), color: accent),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            trailing: IconButton(
                              tooltip: reviewed.contains('${e.type}:${e.id}') ? 'Reviewed' : 'Mark reviewed',
                              icon: Icon(
                                reviewed.contains('${e.type}:${e.id}') ? Icons.done_all_rounded : Icons.notifications_active_outlined,
                                color: reviewed.contains('${e.type}:${e.id}') ? subtleText : e.color,
                              ),
                              onPressed: () async {
                                final id = '${e.type}:${e.id}';
                                await AppPreferences.markReminderReviewed(id);
                                if (mounted) setState(() => reviewed.add(id));
                              },
                            ),
                          ),
                        ),
                      );
                    }),
                  ],
                ),
              ),
      );
}

class _ReminderChip extends StatelessWidget {
  final String label;
  final Color? color;
  const _ReminderChip({required this.label, this.color});
  @override
  Widget build(BuildContext context) {
    final c = color ?? accent;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: c.withValues(alpha: .13),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: c.withValues(alpha: .25)),
      ),
      child: Text(label, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: c)),
    );
  }
}

class InsightsPage extends StatefulWidget {
  const InsightsPage({super.key});
  @override
  State<InsightsPage> createState() => _InsightsPageState();
}

class _InsightsPageState extends State<InsightsPage> {
  bool loading = true;
  String? error;
  List<Map<String, dynamic>> sessions = [], tasks = [], assignments = [], exams = [];
  List<NoteBoard> noteBoards = [];
  Map<String, List<NoteElement>> noteElementsByBoard = {};
  DateTimeRange? selectedRange;
  String periodPreset = 'All'; // 7d, 30d, All, Custom
  String chartView = 'Week';

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final r = await Future.wait<dynamic>([
        PlannerRepository.selectRows('study_sessions', orderBy: 'started_at', ascending: false),
        PlannerRepository.selectRows('study_tasks'),
        PlannerRepository.selectRows('assignments'),
        PlannerRepository.selectRows('exams'),
        NotesRepository.fetchBoards().catchError((_) => <NoteBoard>[]),
        NotesRepository.fetchAllElementsByBoard().catchError((_) => <String, List<NoteElement>>{}),
      ]);
      if (mounted) {
        setState(() {
          sessions = List<Map<String, dynamic>>.from(r[0]);
          tasks = List<Map<String, dynamic>>.from(r[1]);
          assignments = List<Map<String, dynamic>>.from(r[2]);
          exams = List<Map<String, dynamic>>.from(r[3]);
          noteBoards = r[4] as List<NoteBoard>;
          noteElementsByBoard = r[5] as Map<String, List<NoteElement>>;
          loading = false;
          error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() { loading = false; error = 'Could not load insights: $e'; });
    }
  }

  void _selectPreset(String preset) {
    final now = DateTime.now();
    final todayEnd = DateTime(now.year, now.month, now.day);
    setState(() {
      periodPreset = preset;
      if (preset == '7d') {
        selectedRange = DateTimeRange(start: todayEnd.subtract(const Duration(days: 6)), end: todayEnd);
        chartView = 'Week';
      } else if (preset == '30d') {
        selectedRange = DateTimeRange(start: todayEnd.subtract(const Duration(days: 29)), end: todayEnd);
        chartView = 'Month';
      } else if (preset == 'All') {
        selectedRange = null;
      }
    });
  }

  bool inRange(Map<String, dynamic> s) {
    final d = DateTime.tryParse('${s['started_at']}')?.toLocal();
    if (d == null) return false;
    if (selectedRange == null) return true;
    final a = selectedRange!.start, b = selectedRange!.end;
    return !d.isBefore(DateTime(a.year, a.month, a.day)) && d.isBefore(DateTime(b.year, b.month, b.day).add(const Duration(days: 1)));
  }

  @override
  Widget build(BuildContext context) {
    final filtered = sessions.where((s) => s['ended_at'] != null && inRange(s)).toList();
    int seconds(Map<String, dynamic> session) => (session['duration_seconds'] as num?)?.toInt() ?? 0;
    final totalSeconds = filtered.fold<int>(0, (a, b) => a + seconds(b));
    final taskSeconds = filtered.where((s) => s['task_id'] != null).fold<int>(0, (a, b) => a + seconds(b));
    final focusOnly = filtered.where((s) => s['task_id'] == null).toList();
    final completedTasks = tasks.where((t) => t['status'] == 'completed').length;
    final completedAssignments = assignments.where((a) => a['status'] == 'completed' || a['status'] == 'submitted').length;
    final completion = tasks.isEmpty ? 0.0 : completedTasks / tasks.length;
    final avgSeconds = filtered.isEmpty ? 0 : totalSeconds ~/ filtered.length;
    final longest = filtered.fold<int>(0, (a, b) => seconds(b) > a ? seconds(b) : a);
    final dailySecondsByDate = <DateTime, int>{};
    for (final session in filtered) {
      final startedAt = DateTime.tryParse('${session['started_at']}')?.toLocal();
      if (startedAt == null) continue;
      final date = DateTime(startedAt.year, startedAt.month, startedAt.day);
      dailySecondsByDate.update(date, (total) => total + seconds(session), ifAbsent: () => seconds(session));
    }
    final studyDays = dailySecondsByDate.length;
    final chartDays = chartView == 'Month' ? 30 : 7;
    final chartEnd = selectedRange?.end ?? DateTime.now();
    final daily = List<int>.generate(chartDays, (i) {
      final d = DateTime(chartEnd.year, chartEnd.month, chartEnd.day).subtract(Duration(days: chartDays - 1 - i));
      return dailySecondsByDate[d] ?? 0;
    });
    final tasksById = {for (final t in tasks) '${t['id']}': t};
    final subjectSeconds = <String, int>{};
    for (final session in filtered) {
      final task = tasksById['${session['task_id']}'];
      final subject = '${session['subject'] ?? task?['subject'] ?? ''}'.trim();
      final key = subject.isEmpty ? 'General focus' : subject;
      subjectSeconds[key] = (subjectSeconds[key] ?? 0) + seconds(session);
    }
    final plannedSeconds = tasks.where((t) {
      final d = DateTime.tryParse('${t['scheduled_at']}')?.toLocal();
      if (d == null) return false;
      if (selectedRange == null) return true;
      final a = selectedRange!.start, b = selectedRange!.end;
      return !d.isBefore(DateTime(a.year, a.month, a.day)) && d.isBefore(DateTime(b.year, b.month, b.day).add(const Duration(days: 1)));
    }).fold<int>(0, (sum, t) => sum + (((t['estimated_minutes'] as num?)?.toInt() ?? 0) * 60));

    return loading
        ? const Center(child: CircularProgressIndicator())
        : RefreshIndicator(
            onRefresh: load,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 6, 18, 28),
              children: [
                // Modern Hero Progress Card with Completion Ring
                Container(
                  padding: const EdgeInsets.all(22),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(colors: heroGradient, begin: Alignment.topLeft, end: Alignment.bottomRight),
                    borderRadius: BorderRadius.circular(28),
                    border: Border.all(color: AppPreferences.palette.isLight ? accent.withValues(alpha: .16) : Colors.white.withValues(alpha: .08)),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('PROGRESS OVERVIEW', style: TextStyle(letterSpacing: 1.4, fontSize: 10.5, fontWeight: FontWeight.w800, color: mint)),
                            const SizedBox(height: 8),
                            Text('${(totalSeconds / 3600).toStringAsFixed(1)} hrs', style: TextStyle(fontSize: 32, fontWeight: FontWeight.w900, letterSpacing: -.8, color: heroForeground)),
                            const SizedBox(height: 4),
                            Text('${filtered.length} sessions across $studyDays active day${studyDays == 1 ? '' : 's'}', style: TextStyle(color: heroMuted, fontSize: 13, fontWeight: FontWeight.w600)),
                          ],
                        ),
                      ),
                      const SizedBox(width: 14),
                      SizedBox(
                        width: 78,
                        height: 78,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            SizedBox.expand(
                              child: CircularProgressIndicator(
                                value: tasks.isEmpty ? .06 : completion.clamp(0.0, 1.0).toDouble(),
                                strokeWidth: 7.5,
                                strokeCap: StrokeCap.round,
                                backgroundColor: heroForeground.withValues(alpha: .14),
                                valueColor: AlwaysStoppedAnimation(mint),
                              ),
                            ),
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text('${(completion * 100).round()}%', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: heroForeground)),
                                Text('done', style: TextStyle(fontSize: 9.5, color: heroMuted, fontWeight: FontWeight.w700)),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                // 1-tap period filter pills
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final p in const [('7d', 'Last 7 days'), ('30d', 'Last 30 days'), ('All', 'All time')]) ...[
                        ChoiceChip(
                          label: Text(p.$2),
                          selected: periodPreset == p.$1,
                          onSelected: (_) => _selectPreset(p.$1),
                        ),
                        const SizedBox(width: 8),
                      ],
                      ActionChip(
                        avatar: Icon(Icons.date_range_rounded, size: 16, color: periodPreset == 'Custom' ? accent : mutedText),
                        label: Text(
                          periodPreset == 'Custom' && selectedRange != null
                              ? '${DateFormat('d MMM').format(selectedRange!.start)} – ${DateFormat('d MMM').format(selectedRange!.end)}'
                              : 'Custom',
                        ),
                        onPressed: () async {
                          final r = await showDateRangePicker(
                            context: context,
                            firstDate: DateTime(2020),
                            lastDate: DateTime.now().add(const Duration(days: 365)),
                            initialDateRange: selectedRange,
                          );
                          if (mounted && r != null) setState(() { selectedRange = r; periodPreset = 'Custom'; });
                        },
                      ),
                    ],
                  ),
                ),
                if (error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(error!, style: TextStyle(color: dangerColor))),
                const SizedBox(height: 14),
                // Clean 2x2 Primary KPI Grid
                GridView.count(
                  crossAxisCount: 2,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                  childAspectRatio: 1.42,
                  children: [
                    _kpiCard('Completed', '${completedTasks + completedAssignments}', '$completedTasks tasks • $completedAssignments deadlines', Icons.check_circle_outline_rounded, mint),
                    _kpiCard('Task vs Focus', '${(taskSeconds / 3600).toStringAsFixed(1)}h', '${focusOnly.length} focus sessions', Icons.spa_outlined, accent),
                    _kpiCard('Avg Session', _shortDuration(avgSeconds), 'Best: ${_shortDuration(longest)}', Icons.av_timer_rounded, orange),
                    _kpiCard('Active Days', '$studyDays', 'Planned: ${(plannedSeconds / 3600).toStringAsFixed(1)}h', Icons.local_fire_department_outlined, dangerColor),
                  ],
                ),
                const SizedBox(height: 22),
                // Activity Chart
                Row(
                  children: [
                    const Expanded(child: Text('Daily activity', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17.5, letterSpacing: -.3))),
                    SegmentedButton<String>(
                      segments: const [ButtonSegment(value: 'Week', label: Text('7D')), ButtonSegment(value: 'Month', label: Text('30D'))],
                      selected: {chartView},
                      showSelectedIcon: false,
                      onSelectionChanged: (v) => setState(() => chartView = v.first),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
                    child: LayoutBuilder(builder: (context, constraints) {
                      final double barWidth = chartView == 'Month' ? 20.0 : (constraints.maxWidth / 7).clamp(24.0, 46.0).toDouble();
                      final chartWidth = chartView == 'Month' ? chartDays * barWidth : constraints.maxWidth;
                      final maxValue = daily.fold<int>(1, (a, b) => a > b ? a : b);
                      return SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: SizedBox(
                          width: chartWidth,
                          height: 165,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: List.generate(chartDays, (i) {
                              final height = daily[i] == 0 ? 8.0 : (14.0 + 104.0 * daily[i] / maxValue);
                              final day = chartEnd.subtract(Duration(days: chartDays - 1 - i));
                              final isLatest = i == chartDays - 1;
                              return SizedBox(
                                width: barWidth,
                                child: Padding(
                                  padding: EdgeInsets.symmetric(horizontal: chartView == 'Month' ? 2.5 : 6),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                      Text(daily[i] == 0 ? '' : '${(daily[i] / 60).round()}m', maxLines: 1, overflow: TextOverflow.clip, style: TextStyle(fontSize: chartView == 'Month' ? 7 : 10, color: subtleText, fontWeight: FontWeight.w700)),
                                      const SizedBox(height: 6),
                                      Container(
                                        height: height,
                                        decoration: BoxDecoration(
                                          gradient: daily[i] == 0
                                              ? null
                                              : LinearGradient(
                                                  colors: isLatest ? [mint, accent] : [accent, accent.withValues(alpha: .45)],
                                                  begin: Alignment.topCenter,
                                                  end: Alignment.bottomCenter,
                                                ),
                                          color: daily[i] == 0 ? panel2 : null,
                                          borderRadius: BorderRadius.circular(10),
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      Text(
                                        chartView == 'Week' ? DateFormat('E').format(day).substring(0, 1) : '${day.day}',
                                        maxLines: 1,
                                        style: TextStyle(color: isLatest ? foreground : subtleText, fontWeight: isLatest ? FontWeight.w900 : FontWeight.w600, fontSize: chartView == 'Month' ? 7.5 : 11),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            }),
                          ),
                        ),
                      );
                    }),
                  ),
                ),
                const SizedBox(height: 20),
                const Text('Planned vs actual', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17.5, letterSpacing: -.3)),
                const SizedBox(height: 10),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text('Planned', style: TextStyle(color: mutedText, fontWeight: FontWeight.w700)), Text(_shortDuration(plannedSeconds), style: const TextStyle(fontWeight: FontWeight.w900))]),
                        const SizedBox(height: 7),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: LinearProgressIndicator(
                            value: plannedSeconds <= 0 ? 0 : (plannedSeconds / (plannedSeconds > totalSeconds ? plannedSeconds : totalSeconds)).clamp(0.0, 1.0).toDouble(),
                            minHeight: 10,
                            backgroundColor: panel2,
                            color: accent,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text('Actual tracked', style: TextStyle(color: mutedText, fontWeight: FontWeight.w700)), Text(_shortDuration(totalSeconds), style: const TextStyle(fontWeight: FontWeight.w900))]),
                        const SizedBox(height: 7),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: LinearProgressIndicator(
                            value: totalSeconds <= 0 ? 0 : (totalSeconds / (plannedSeconds > totalSeconds ? plannedSeconds : totalSeconds)).clamp(0.0, 1.0).toDouble(),
                            minHeight: 10,
                            backgroundColor: panel2,
                            color: mint,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (subjectSeconds.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  const Text('Time by category', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17.5, letterSpacing: -.3)),
                  const SizedBox(height: 10),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        children: (subjectSeconds.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).map((entry) {
                          final maximum = subjectSeconds.values.fold<int>(1, (a, b) => a > b ? a : b);
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(children: [Expanded(child: Text(entry.key, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700))), Text(_shortDuration(entry.value), style: TextStyle(color: mutedText, fontSize: 12, fontWeight: FontWeight.w800))]),
                                const SizedBox(height: 6),
                                ClipRRect(borderRadius: BorderRadius.circular(8), child: LinearProgressIndicator(value: entry.value / maximum, minHeight: 8, backgroundColor: panel2, color: accent)),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                const Text('Notes workspace', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17.5, letterSpacing: -.3)),
                const SizedBox(height: 10),
                _notesInsightsCard(),
              ],
            ),
          );
  }

  Widget _notesInsightsCard() {
    final activeBoards = noteBoards.where((b) => !b.archived).toList();
    final archivedCount = noteBoards.length - activeBoards.length;
    final allEls = noteElementsByBoard.values.expand((list) => list).toList();
    final visibleEls = allEls.where((e) => e.type != NoteElementType.drawing).toList();
    final folders = activeBoards.map((b) => b.folder).toSet().length;
    final typeCounts = <NoteElementType, int>{};
    for (final e in allEls) {
      typeCounts[e.type] = (typeCounts[e.type] ?? 0) + 1;
    }
    final topBoards = [...activeBoards]
      ..sort((a, b) => (noteElementsByBoard[b.id]?.length ?? 0).compareTo(noteElementsByBoard[a.id]?.length ?? 0));
    final maxItems = topBoards.isEmpty
        ? 1
        : math.max(1, noteElementsByBoard[topBoards.first.id]?.where((e) => e.type != NoteElementType.drawing).length ?? 1);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
              decoration: BoxDecoration(color: panel2.withValues(alpha: .65), borderRadius: BorderRadius.circular(16)),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      children: [
                        Text('${activeBoards.length}', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: accent)),
                        const SizedBox(height: 2),
                        Text(archivedCount > 0 ? 'Notes (+$archivedCount arch)' : 'Active notes', style: TextStyle(fontSize: 11, color: mutedText, fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Column(
                      children: [
                        Text('${visibleEls.length}', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: mint)),
                        const SizedBox(height: 2),
                        Text('Canvas items', style: TextStyle(fontSize: 11, color: mutedText, fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Column(
                      children: [
                        Text('$folders', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: orange)),
                        const SizedBox(height: 2),
                        Text('Folders', style: TextStyle(fontSize: 11, color: mutedText, fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (typeCounts.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text('CONTENT BREAKDOWN', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: .8, color: subtleText)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final entry in (typeCounts.entries.toList()..sort((a, b) => b.value.compareTo(a.value))))
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: panel2,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: outlineColor),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(entry.key.icon, size: 14, color: accent),
                          const SizedBox(width: 6),
                          Text('${entry.key.label} • ${entry.value}', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
                        ],
                      ),
                    ),
                ],
              ),
            ],
            if (topBoards.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text('MOST ACTIVE BOARDS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: .8, color: subtleText)),
              const SizedBox(height: 10),
              for (final b in topBoards.take(3)) ...[
                Builder(
                  builder: (_) {
                    final count = (noteElementsByBoard[b.id] ?? const <NoteElement>[]).where((e) => e.type != NoteElementType.drawing).length;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(child: Text(b.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13))),
                              Text('$count items', style: TextStyle(color: mutedText, fontSize: 11.5, fontWeight: FontWeight.w800)),
                            ],
                          ),
                          const SizedBox(height: 5),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: LinearProgressIndicator(
                              value: (count / maxItems).clamp(0.05, 1.0).toDouble(),
                              minHeight: 7,
                              backgroundColor: panel2,
                              color: mint,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ],
            ] else ...[
              const SizedBox(height: 12),
              Text('No notes created yet. Start a board in the Notes tab to track your visual workspace here.', style: TextStyle(color: mutedText, fontSize: 12.5)),
            ],
          ],
        ),
      ),
    );
  }

  String _shortDuration(int secs) {
    if (secs <= 0) return '0m';
    final mins = (secs / 60).round();
    return mins >= 60 ? '${mins ~/ 60}h ${mins % 60}m' : '${mins}m';
  }

  Widget _kpiCard(String title, String value, String sub, IconData icon, Color color) => Card(
        child: Padding(
          padding: const EdgeInsets.all(15),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(color: color.withValues(alpha: .15), borderRadius: BorderRadius.circular(11)),
                    child: Icon(icon, color: color, size: 18),
                  ),
                  Text(value, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, letterSpacing: -.4)),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                  const SizedBox(height: 1),
                  Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: subtleText, fontSize: 11, fontWeight: FontWeight.w600)),
                ],
              ),
            ],
          ),
        ),
      );
}

class FocusTimerPage extends StatefulWidget {
  const FocusTimerPage({super.key});
  @override
  State<FocusTimerPage> createState() => _FocusTimerPageState();
}

class _FocusTimerPageState extends State<FocusTimerPage> {
  Timer? ticker;
  int elapsed = 0, targetMinutes = 25, accumulatedSeconds = 0;
  bool running = false, saving = false, loading = false, targetPromptShown = false;
  bool customDurationMode = false;
  bool onBreak = false;
  DateTime? startedAt, segmentStartedAt, breakEndsAt;
  Timer? breakTicker;
  int breakRemainingSeconds = 0;
  String? sessionId;
  String selectedSubject = 'General';
  List<String> availableSubjects = <String>[];
  final notes = TextEditingController();
  final customMinCtrl = TextEditingController(text: '25');

  static const presetMinutes = <int>[15, 25, 45, 60, 90];

  @override
  void initState() {
    super.initState();
    _restore();
  }

  @override
  void dispose() {
    ticker?.cancel();
    breakTicker?.cancel();
    notes.dispose();
    customMinCtrl.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    try {
      // 1. Restore local focus state immediately (~1ms) so Focus tab never waits on network!
      var state = await AppPreferences.readFocusState();
      if (state != null && currentUid() != null && mounted) {
        setState(() {
          selectedSubject = '${state!['subject'] ?? 'General'}';
          onBreak = state['onBreak'] == true;
          breakEndsAt = DateTime.tryParse('${state['breakEndsAt']}')?.toLocal();
          sessionId = state['sessionId']?.toString();
          final restoredTarget = ((state['targetMinutes'] as num?)?.toInt() ?? 25).clamp(1, 240).toInt();
          targetMinutes = restoredTarget;
          customDurationMode = !presetMinutes.contains(targetMinutes);
          customMinCtrl.text = '$targetMinutes';
          accumulatedSeconds = (state['accumulatedSeconds'] as num?)?.toInt() ?? 0;
          startedAt = DateTime.tryParse('${state['startedAt']}')?.toLocal();
          segmentStartedAt = DateTime.tryParse('${state['segmentStartedAt']}')?.toLocal();
          running = state['running'] == true && segmentStartedAt != null;
          notes.text = '${state['notes'] ?? ''}';
          elapsed = accumulatedSeconds + (running ? DateTime.now().difference(segmentStartedAt!).inSeconds.clamp(0, 86400000).toInt() : 0);
        });
        if (running) _startTicker();
      }
      // 2. Load subjects silently in background
      if (currentUid() != null) {
        try {
          final subjects = await PlannerRepository.selectRows('subjects', orderBy: 'name');
          availableSubjects = subjects.map((s) => '${s['name']}').where((s) => s.isNotEmpty).toList();
          if (mounted) setState(() {});
        } catch (_) {
          availableSubjects = <String>[];
        }
      }
      final uid = currentUid();
      if (state != null && uid != null && state['sessionId'] != null && !DayFlowConnectivity.shouldSkipNetwork) {
        try {
          final serverSession = await supabase
              .from('study_sessions')
              .select('id,ended_at')
              .eq('id', state['sessionId'])
              .eq('user_id', uid)
              .maybeSingle()
              .timeout(const Duration(seconds: 3));
          if (serverSession == null || serverSession['ended_at'] != null) {
            await AppPreferences.clearFocusState();
            state = null;
          }
        } catch (validationError) {
          debugPrint('Could not validate saved focus session: $validationError');
        }
      }
      if (state != null && currentUid() != null) {
        selectedSubject = '${state['subject'] ?? 'General'}';
        onBreak = state['onBreak'] == true;
        breakEndsAt = DateTime.tryParse('${state['breakEndsAt']}')?.toLocal();
        if (onBreak && breakEndsAt != null) {
          breakRemainingSeconds = breakEndsAt!.difference(DateTime.now()).inSeconds.clamp(0, 300).toInt();
          if (breakRemainingSeconds > 0) {
            _startBreakTicker();
          } else {
            onBreak = false;
          }
        }
        sessionId = state['sessionId']?.toString();
        final restoredTarget = ((state['targetMinutes'] as num?)?.toInt() ?? 25).clamp(1, 240).toInt();
        targetMinutes = restoredTarget;
        customDurationMode = !presetMinutes.contains(targetMinutes);
        customMinCtrl.text = '$targetMinutes';
        accumulatedSeconds = (state['accumulatedSeconds'] as num?)?.toInt() ?? 0;
        startedAt = DateTime.tryParse('${state['startedAt']}')?.toLocal();
        segmentStartedAt = DateTime.tryParse('${state['segmentStartedAt']}')?.toLocal();
        running = state['running'] == true && segmentStartedAt != null;
        notes.text = '${state['notes'] ?? ''}';
        elapsed = accumulatedSeconds + (running ? DateTime.now().difference(segmentStartedAt!).inSeconds.clamp(0, 86400000).toInt() : 0);
        if (running) _startTicker();
      } else if (currentUid() != null) {
        final rows = (await PlannerRepository.selectRows('study_sessions', orderBy: 'started_at', ascending: false))
            .where((row) => row['ended_at'] == null && row['task_id'] == null)
            .toList();
        if (rows.isNotEmpty) {
          final row = Map<String, dynamic>.from(rows.first);
          sessionId = '${row['id']}';
          startedAt = DateTime.tryParse('${row['started_at']}')?.toLocal();
          selectedSubject = '${row['subject'] ?? 'General'}';
          elapsed = ((row['duration_seconds'] as num?)?.toInt() ?? 0);
          accumulatedSeconds = elapsed;
          running = false;
          notes.text = '${row['notes'] ?? ''}';
          await _persist();
        }
      }
    } catch (e) {
      debugPrint('Could not restore focus timer: $e');
    }
    if (mounted) setState(() => loading = false);
  }

  Future<void> _persist() async => AppPreferences.saveFocusState({
        'sessionId': sessionId,
        'targetMinutes': targetMinutes,
        'accumulatedSeconds': accumulatedSeconds,
        'startedAt': startedAt?.toIso8601String(),
        'segmentStartedAt': segmentStartedAt?.toIso8601String(),
        'running': running,
        'notes': notes.text,
        'subject': selectedSubject,
        'onBreak': onBreak,
        'breakEndsAt': breakEndsAt?.toIso8601String(),
      });

  void _startTicker() {
    ticker?.cancel();
    ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final value = accumulatedSeconds + (running && segmentStartedAt != null ? DateTime.now().difference(segmentStartedAt!).inSeconds.clamp(0, 86400000).toInt() : 0);
      setState(() => elapsed = value);
      if (elapsed >= targetMinutes * 60 && !targetPromptShown) {
        targetPromptShown = true;
        HapticFeedback.heavyImpact();
        SystemSound.play(SystemSoundType.alert);
        showAutoDismissSnackBar(
          context,
          'Focus target reached! Save your session or take a 5-min break.',
          duration: const Duration(seconds: 4),
          action: SnackBarAction(label: '5m break', onPressed: () => unawaited(startBreak())),
        );
      }
    });
  }

  void _startBreakTicker() {
    breakTicker?.cancel();
    breakTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || !onBreak || breakEndsAt == null) return;
      final remaining = breakEndsAt!.difference(DateTime.now()).inSeconds;
      if (remaining <= 0) {
        breakTicker?.cancel();
        setState(() { onBreak = false; breakRemainingSeconds = 0; breakEndsAt = null; });
        unawaited(_persist());
        HapticFeedback.mediumImpact();
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Break finished. Ready to focus again?')));
      } else {
        setState(() => breakRemainingSeconds = remaining);
      }
    });
  }

  Future<void> startBreak() async {
    if (running) await pause();
    onBreak = true;
    breakEndsAt = DateTime.now().add(const Duration(minutes: 5));
    breakRemainingSeconds = 300;
    await _persist();
    _startBreakTicker();
    if (mounted) setState(() {});
  }

  Future<void> startOrResume() async {
    if (running || saving) return;
    if (onBreak) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Finish or end your break before resuming focus.')));
      return;
    }
    final now = DateTime.now();
    try {
      if (sessionId == null) {
        final row = await PlannerRepository.insertRow('study_sessions', {
          'title': 'Focus session ($targetMinutes min target)',
          'started_at': now.toUtc().toIso8601String(),
          'ended_at': null,
          'duration_seconds': 0,
          'notes': notes.text.trim(),
          'subject': selectedSubject,
        });
        sessionId = '${row['id']}';
        startedAt = now;
        accumulatedSeconds = 0;
        elapsed = 0;
      }
      segmentStartedAt = now;
      running = true;
      await _persist();
      _startTicker();
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not start focus session: $e')));
    }
  }

  Future<void> pause() async {
    if (!running || segmentStartedAt == null) return;
    final end = DateTime.now();
    accumulatedSeconds += end.difference(segmentStartedAt!).inSeconds.clamp(0, 86400000).toInt();
    elapsed = accumulatedSeconds;
    segmentStartedAt = null;
    running = false;
    ticker?.cancel();
    try {
      if (sessionId != null) {
        await PlannerRepository.updateRow('study_sessions', sessionId!, {'duration_seconds': elapsed, 'notes': notes.text.trim(), 'subject': selectedSubject});
      }
    } catch (e) {
      debugPrint('Focus pause checkpoint failed: $e');
    }
    await _persist();
    if (mounted) setState(() {});
  }

  Future<void> finish() async {
    if (saving || sessionId == null) return;
    if (running && segmentStartedAt != null) {
      accumulatedSeconds += DateTime.now().difference(segmentStartedAt!).inSeconds.clamp(0, 86400000).toInt();
    }
    final ended = DateTime.now();
    final seconds = accumulatedSeconds < 1 ? 1 : accumulatedSeconds;
    accumulatedSeconds = seconds;
    segmentStartedAt = null;
    elapsed = seconds;
    setState(() { saving = true; running = false; });
    ticker?.cancel();
    try {
      await PlannerRepository.updateRow('study_sessions', sessionId!, {'ended_at': ended.toUtc().toIso8601String(), 'duration_seconds': seconds, 'notes': notes.text.trim(), 'subject': selectedSubject});
      try {
        await AppPreferences.clearFocusState();
      } catch (_) {}
      breakTicker?.cancel();
      onBreak = false;
      breakEndsAt = null;
      breakRemainingSeconds = 0;
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Saved ${durationLabel((seconds / 60).floor())} to Insights.')));
      setState(() { elapsed = 0; accumulatedSeconds = 0; startedAt = null; segmentStartedAt = null; sessionId = null; targetPromptShown = false; notes.clear(); });
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not save focus session: $e')));
      await _persist();
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> reset() async {
    if (elapsed > 0 || sessionId != null) {
      final confirm = await showDayFlowConfirmSheet(
        context,
        icon: Icons.timer_off_outlined,
        title: 'Discard focus session?',
        subtitle: 'Reset current timer progress',
        message: 'Discard this session and reset the timer?',
        cancelLabel: 'Keep session',
        confirmLabel: 'Discard',
        destructive: true,
      );
      if (confirm != true) return;
    }
    if (sessionId != null) {
      try {
        await PlannerRepository.deleteRow('study_sessions', sessionId!);
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not discard session: $e')));
        return;
      }
    }
    ticker?.cancel();
    breakTicker?.cancel();
    onBreak = false;
    breakEndsAt = null;
    breakRemainingSeconds = 0;
    try {
      await AppPreferences.clearFocusState();
    } catch (_) {}
    if (mounted) {
      setState(() { running = false; elapsed = 0; accumulatedSeconds = 0; startedAt = null; segmentStartedAt = null; sessionId = null; targetPromptShown = false; notes.clear(); });
    }
  }

  String get timeText {
    if (onBreak) {
      final value = breakRemainingSeconds;
      return '${(value ~/ 60).toString().padLeft(2, '0')}:${(value % 60).toString().padLeft(2, '0')}';
    }
    final target = targetMinutes * 60;
    final value = elapsed < target ? target - elapsed : elapsed - target;
    return '${(value ~/ 60).toString().padLeft(2, '0')}:${(value % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final target = targetMinutes * 60;
    final progress = (elapsed / target).clamp(0.0, 1.0).toDouble();
    final overtime = elapsed >= target;
    final ringColor = onBreak ? mint : overtime ? orange : accent;
    final locked = running || elapsed > 0 || sessionId != null;
    final categories = <String>['General', ...availableSubjects.where((c) => c != 'General')];
    if (!categories.contains(selectedSubject)) categories.add(selectedSubject);

    if (loading) return const Center(child: CircularProgressIndicator());
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 6, 18, 28),
      children: [
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          child: !onBreak
              ? const SizedBox.shrink()
              : DayFlowEnter(
                  child: Card(
                    color: emphasisPanel,
                    child: ListTile(
                      leading: Icon(Icons.coffee_rounded, color: mint),
                      title: Text('Short break', style: TextStyle(fontWeight: FontWeight.w900, color: emphasisForeground)),
                      subtitle: Text('Resume in ${(breakRemainingSeconds ~/ 60).toString().padLeft(2, '0')}:${(breakRemainingSeconds % 60).toString().padLeft(2, '0')}', style: TextStyle(color: emphasisForeground.withValues(alpha: .85))),
                      trailing: TextButton(
                        onPressed: () async {
                          DayFlowFeedback.confirm();
                          breakTicker?.cancel();
                          setState(() => onBreak = false);
                          breakEndsAt = null;
                          breakRemainingSeconds = 0;
                          await _persist();
                        },
                        child: const Text('End break'),
                      ),
                    ),
                  ),
                ),
        ),
        // Modern Zen Focus Timer Hero Card
        Container(
          padding: const EdgeInsets.fromLTRB(20, 26, 20, 24),
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: heroGradient, begin: Alignment.topLeft, end: Alignment.bottomRight),
            borderRadius: BorderRadius.circular(30),
            border: Border.all(color: AppPreferences.palette.isLight ? accent.withValues(alpha: .16) : Colors.white.withValues(alpha: .08)),
            boxShadow: [BoxShadow(color: AppPreferences.palette.cardShadow, blurRadius: 24, offset: const Offset(0, 10))],
          ),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                    decoration: BoxDecoration(
                      color: ringColor.withValues(alpha: .16),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 220),
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(color: ringColor, shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 6),
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 180),
                          child: Text(
                            onBreak
                                ? 'SHORT BREAK'
                                : overtime
                                    ? 'OVERTIME +${((elapsed - target) / 60).floor()}M'
                                    : running
                                        ? 'IN FLOW'
                                        : elapsed > 0
                                            ? 'PAUSED'
                                            : 'FOCUS MODE',
                            key: ValueKey<String>('$onBreak:$overtime:$running:${elapsed > 0}'),
                            style: TextStyle(letterSpacing: 1.1, fontSize: 10.5, fontWeight: FontWeight.w900, color: ringColor),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Text('$targetMinutes min goal', style: TextStyle(color: heroMuted, fontSize: 12, fontWeight: FontWeight.w700)),
                ],
              ),
              const SizedBox(height: 22),
              AnimatedScale(
                scale: running ? 1.03 : 1.0,
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeOutCubic,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeOutCubic,
                  width: 236,
                  height: 236,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: panel.withValues(alpha: AppPreferences.palette.isLight ? .90 : .72),
                    boxShadow: [
                      BoxShadow(color: ringColor.withValues(alpha: running ? .28 : .10), blurRadius: running ? 34 : 18, spreadRadius: running ? 2 : 0),
                    ],
                  ),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      SizedBox.expand(
                        child: TweenAnimationBuilder<double>(
                          tween: Tween<double>(end: progress == 0 ? .015 : progress),
                          duration: const Duration(milliseconds: 320),
                          curve: Curves.easeOutCubic,
                          builder: (_, val, __) => CircularProgressIndicator(
                            value: val,
                            strokeWidth: 10,
                            backgroundColor: panel2,
                            valueColor: AlwaysStoppedAnimation(ringColor),
                            strokeCap: StrokeCap.round,
                          ),
                        ),
                      ),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(timeText, style: const TextStyle(fontSize: 48, fontWeight: FontWeight.w900, letterSpacing: -1.6, fontFeatures: [FontFeature.tabularFigures()])),
                        const SizedBox(height: 4),
                        Text(selectedSubject, style: TextStyle(color: mutedText, fontSize: 12.5, fontWeight: FontWeight.w700)),
                        if (elapsed > 0 && !onBreak) ...[
                          const SizedBox(height: 2),
                          Text('${(progress * 100).round()}% complete', style: TextStyle(color: ringColor, fontSize: 11, fontWeight: FontWeight.w800)),
                        ],
                      ],
                    ),
                  ],
                ),
                ),
              ),
              const SizedBox(height: 24),
              Row(
                children: [
                  Expanded(
                    child: DayFlowPressable(
                      haptic: false,
                      child: SizedBox(
                        height: 52,
                        child: FilledButton.icon(
                          onPressed: onBreak
                              ? null
                              : () {
                                  DayFlowFeedback.confirm();
                                  if (running) {
                                    pause();
                                  } else {
                                    startOrResume();
                                  }
                                },
                          icon: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 180),
                            transitionBuilder: (c, a) => ScaleTransition(scale: a, child: FadeTransition(opacity: a, child: c)),
                            child: Icon(running ? Icons.pause_rounded : Icons.play_arrow_rounded, key: ValueKey<bool>(running), size: 22),
                          ),
                          label: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 180),
                            child: Text(
                              running ? 'Pause' : elapsed > 0 ? 'Resume' : 'Start focus',
                              key: ValueKey<String>('$running:${elapsed > 0}'),
                              style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w900),
                            ),
                          ),
                          style: FilledButton.styleFrom(backgroundColor: accent, foregroundColor: onAccent),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  DayFlowPressable(
                    haptic: false,
                    child: SizedBox(
                      height: 52,
                      width: 52,
                      child: IconButton.filledTonal(
                        onPressed: onBreak
                            ? null
                            : () {
                                DayFlowFeedback.confirm();
                                unawaited(startBreak());
                              },
                        icon: const Icon(Icons.coffee_outlined),
                        tooltip: '5-min break',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  DayFlowPressable(
                    haptic: false,
                    child: SizedBox(
                      height: 52,
                      width: 52,
                      child: IconButton.filledTonal(
                        onPressed: elapsed == 0 && sessionId == null
                            ? null
                            : () {
                                DayFlowFeedback.tap();
                                reset();
                              },
                        icon: const Icon(Icons.restart_alt_rounded),
                        tooltip: 'Reset / discard',
                      ),
                    ),
                  ),
                ],
              ),
              if (sessionId != null) ...[
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: OutlinedButton.icon(
                    onPressed: saving ? null : finish,
                    icon: saving ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.check_circle_outline_rounded, size: 19),
                    label: const Text('Finish & save to Insights'),
                    style: OutlinedButton.styleFrom(foregroundColor: heroForeground, side: BorderSide(color: heroForeground.withValues(alpha: .28))),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 18),
        // Duration Selector Card
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('SESSION LENGTH', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: 1.2, color: subtleText)),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final m in presetMinutes)
                      ChoiceChip(
                        label: Text('${m}m'),
                        selected: !customDurationMode && targetMinutes == m,
                        onSelected: locked
                            ? null
                            : (_) => setState(() {
                                  customDurationMode = false;
                                  targetMinutes = m;
                                  customMinCtrl.text = '$m';
                                }),
                      ),
                    ChoiceChip(
                      label: const Text('Custom'),
                      selected: customDurationMode,
                      onSelected: locked ? null : (_) => setState(() => customDurationMode = true),
                    ),
                  ],
                ),
                if (customDurationMode) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(color: panel2.withValues(alpha: .7), borderRadius: BorderRadius.circular(14), border: Border.all(color: accent.withValues(alpha: .4))),
                    child: Row(
                      children: [
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          onPressed: locked ? null : () => setState(() { targetMinutes = (targetMinutes - 5).clamp(5, 240); customMinCtrl.text = '$targetMinutes'; }),
                          icon: const Icon(Icons.remove_circle_outline),
                        ),
                        Expanded(
                          child: TextField(
                            controller: customMinCtrl,
                            enabled: !locked,
                            keyboardType: TextInputType.number,
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                            decoration: const InputDecoration(isDense: true, filled: false, border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none, suffixText: 'min'),
                            onChanged: (v) {
                              final p = int.tryParse(v.trim());
                              if (p != null && p >= 1 && p <= 240) setState(() => targetMinutes = p);
                            },
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          onPressed: locked ? null : () => setState(() { targetMinutes = (targetMinutes + 5).clamp(5, 240); customMinCtrl.text = '$targetMinutes'; }),
                          icon: const Icon(Icons.add_circle_outline),
                        ),
                      ],
                    ),
                  ),
                ],
                const Divider(height: 24),
                Text('CATEGORY', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: 1.2, color: subtleText)),
                const SizedBox(height: 10),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final cat in categories) ...[
                        ChoiceChip(
                          label: Text(cat),
                          selected: selectedSubject == cat,
                          onSelected: locked ? null : (_) => setState(() => selectedSubject = cat),
                        ),
                        const SizedBox(width: 8),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: notes,
          maxLines: 2,
          onChanged: (_) => unawaited(_persist()),
          decoration: const InputDecoration(labelText: 'Session notes (optional)', prefixIcon: Icon(Icons.notes_rounded), hintText: 'What are you focusing on?'),
        ),
      ],
    );
  }
}

Future<Map<String, dynamic>?> showItemEditorSheet(
  BuildContext context, {
  required String kind,
  Map<String, dynamic>? existing,
  bool allowKindSwitch = false,
  DateTime? initialDate,
}) =>
    showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      sheetAnimationStyle: DayFlowMotion.sheetAnimation(context),
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: panel,
      builder: (_) => ItemDialog(
        kind: kind,
        existing: existing,
        allowKindSwitch: allowKindSwitch,
        initialDate: initialDate,
      ),
    );

class ItemDialog extends StatefulWidget {
  final String kind;
  final Map<String, dynamic>? existing;
  final bool allowKindSwitch;
  final DateTime? initialDate;
  const ItemDialog({
    super.key,
    required this.kind,
    this.existing,
    this.allowKindSwitch = false,
    this.initialDate,
  });
  @override
  State<ItemDialog> createState() => _ItemDialogState();
}

class _ItemDialogState extends State<ItemDialog> {
  final title = TextEditingController(),
      subject = TextEditingController(),
      details = TextEditingController(),
      attachmentLinks = TextEditingController(),
      customMinutesCtrl = TextEditingController(),
      newSubtaskCtrl = TextEditingController(),
      customEventTypeCtrl = TextEditingController(),
      newDeadlineTaskCtrl = TextEditingController();
  late String currentKind;
  late DateTime date;
  String priority = 'medium';
  int minutes = AppPreferences.defaultTaskMinutes;
  bool customDurationMode = false;
  bool setAlarm = false;
  bool busy = false;
  bool showAdvanced = false;
  String recurrence = 'none';
  String eventType = 'birthday'; // birthday, anniversary, custom
  String eventRepeat = 'none'; // none, weekly, monthly, yearly
  String? dependsOnTaskId;
  List<Map<String, dynamic>> allPlannerTasks = [];
  List<Map<String, dynamic>> selectableTasks = [];
  final Set<String> deadlineLinkedTaskIds = <String>{};
  final List<TextEditingController> deadlineChecklistCtrls = [];
  final List<bool> deadlineChecklistDone = [];
  List<String> savedCategories = [];
  DateTime? recurrenceUntil;
  final List<TextEditingController> subtaskControllers = [];
  final List<bool> subtaskCompleted = [];

  static const presetDurations = <int>[15, 25, 45, 60, 90];

  bool get isEditing => widget.existing != null;
  Color get _kindColor => currentKind == 'study' ? accent : currentKind == 'assignment' ? dangerColor : orange;

  Future<void> _loadLinks() async {
    try {
      final results = await Future.wait<dynamic>([
        PlannerRepository.selectRows('study_tasks', orderBy: 'scheduled_at'),
        PlannerRepository.selectRows('subjects', orderBy: 'name'),
      ]);
      if (!mounted) return;
      final loadedTasks = List<Map<String, dynamic>>.from(results[0] as List);
      setState(() {
        allPlannerTasks = loadedTasks;
        selectableTasks = loadedTasks
            .where((t) => t['status'] != 'completed' && '${t['id']}' != '${widget.existing?['id']}')
            .toList();
        savedCategories = List<Map<String, dynamic>>.from(results[1] as List)
            .map((s) => '${s['name'] ?? ''}')
            .where((n) => n.isNotEmpty)
            .toList();
      });
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    currentKind = widget.kind;
    final base = widget.initialDate;
    final now = DateTime.now();
    date = base != null
        ? DateTime(base.year, base.month, base.day, now.hour + 1 >= 23 ? 9 : now.hour + 1, 0)
        : now.add(const Duration(hours: 1));
    _loadLinks();
    final row = widget.existing;
    if (row == null) {
      customMinutesCtrl.text = '$minutes';
      return;
    }
    title.text = '${row['title'] ?? ''}';
    subject.text = '${row['subject'] ?? ''}';
    details.text = '${row['description'] ?? ''}';
    final rawAttachments = row['attachments'];
    if (rawAttachments is List) {
      attachmentLinks.text = rawAttachments
          .map((v) => v is Map ? '${v['url'] ?? ''}' : '$v')
          .where((v) => v.startsWith('http://') || v.startsWith('https://'))
          .join('\n');
    }
    dependsOnTaskId = row['depends_on_task_id']?.toString();
    final dateKey = currentKind == 'study' ? 'scheduled_at' : currentKind == 'assignment' ? 'due_at' : 'starts_at';
    date = DateTime.tryParse('${row[dateKey]}')?.toLocal() ?? date;
    final existingPriority = '${row['priority'] ?? 'medium'}';
    priority = const ['low', 'medium', 'high'].contains(existingPriority) ? existingPriority : 'medium';
    final estimated = (row['estimated_minutes'] as num?)?.toInt();
    if (estimated != null && estimated > 0 && estimated <= 1440) minutes = estimated;
    customDurationMode = !presetDurations.contains(minutes);
    customMinutesCtrl.text = '$minutes';
    final alarmKind = currentKind == 'study' ? 'Task' : currentKind == 'assignment' ? 'Assignment' : 'Exam';
    if (row['id'] != null) {
      setAlarm = AppPreferences.isItemAlarmEnabledSync(alarmKind, '${row['id']}');
    }
    final rule = '${row['recurrence_rule'] ?? 'none'}';
    recurrence = const ['none', 'daily', 'weekdays', 'weekly', 'biweekly', 'monthly'].contains(rule) ? rule : 'none';
    recurrenceUntil = DateTime.tryParse('${row['recurrence_until']}')?.toLocal();
    final rawSubtasks = row['subtasks'];
    if (rawSubtasks is List) {
      for (final raw in rawSubtasks) {
        if (raw is Map) {
          final item = Map<String, dynamic>.from(raw);
          subtaskControllers.add(TextEditingController(text: '${item['text'] ?? ''}'));
          subtaskCompleted.add(item['completed'] == true);
        }
      }
    }
    if (currentKind == 'exam') {
      final meta = extractEventMeta(row);
      eventType = '${meta['eventType']}';
      customEventTypeCtrl.text = '${meta['customEventType']}';
      eventRepeat = '${meta['repeat']}';
    } else if (currentKind == 'assignment') {
      final meta = extractDeadlineMeta(row);
      deadlineLinkedTaskIds
        ..clear()
        ..addAll(List<String>.from(meta['linkedTaskIds'] as List));
      for (final c in List<Map<String, dynamic>>.from(meta['checklist'] as List)) {
        deadlineChecklistCtrls.add(TextEditingController(text: '${c['text'] ?? ''}'));
        deadlineChecklistDone.add(c['completed'] == true);
      }
    }
    if (recurrence != 'none' || dependsOnTaskId != null || subtaskControllers.isNotEmpty || attachmentLinks.text.isNotEmpty) {
      showAdvanced = true;
    }
  }

  String get heading {
    final verb = isEditing ? 'Edit' : 'New';
    if (currentKind == 'study') return '$verb task';
    if (currentKind == 'assignment') return '$verb deadline';
    return '$verb event';
  }

  Future<void> _pickDateOnly() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: date,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    final updated = DateTime(picked.year, picked.month, picked.day, date.hour, date.minute);
    setState(() {
      date = updated;
      if (recurrenceUntil != null && recurrenceUntil!.isBefore(updated)) recurrenceUntil = null;
    });
  }

  Future<void> _pickTimeOnly() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(date),
      builder: (ctx, child) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: AppPreferences.use24HourTime),
        child: child ?? const SizedBox.shrink(),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() => date = DateTime(date.year, date.month, date.day, picked.hour, picked.minute));
  }

  Future<void> pickRecurrenceEnd() async {
    final d = await showDatePicker(
      context: context,
      initialDate: recurrenceUntil ?? date.add(const Duration(days: 90)),
      firstDate: DateTime(date.year, date.month, date.day),
      lastDate: DateTime(2100),
    );
    if (d != null && mounted) setState(() => recurrenceUntil = DateTime(d.year, d.month, d.day, 23, 59, 59));
  }

  void _applyQuickTime(DateTime next) {
    setState(() {
      date = next;
      if (recurrenceUntil != null && recurrenceUntil!.isBefore(next)) recurrenceUntil = null;
    });
  }

  void _addSubtaskFromInput() {
    final text = newSubtaskCtrl.text.trim();
    if (text.isEmpty) return;
    setState(() {
      subtaskControllers.add(TextEditingController(text: text));
      subtaskCompleted.add(false);
      newSubtaskCtrl.clear();
    });
  }

  void _addDeadlineTaskFromInput() {
    final text = newDeadlineTaskCtrl.text.trim();
    if (text.isEmpty) return;
    setState(() {
      deadlineChecklistCtrls.add(TextEditingController(text: text));
      deadlineChecklistDone.add(false);
      newDeadlineTaskCtrl.clear();
    });
  }

  void save() {
    if (busy) return;
    if (title.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Please enter a title.')));
      return;
    }
    if (customDurationMode) {
      final parsed = int.tryParse(customMinutesCtrl.text.trim());
      if (parsed == null || parsed < 1 || parsed > 1440) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter a custom duration between 1 and 1440 minutes.')));
        return;
      }
      minutes = parsed;
    }
    if (newSubtaskCtrl.text.trim().isNotEmpty) {
      subtaskControllers.add(TextEditingController(text: newSubtaskCtrl.text.trim()));
      subtaskCompleted.add(false);
    }
    if (newDeadlineTaskCtrl.text.trim().isNotEmpty) {
      deadlineChecklistCtrls.add(TextEditingController(text: newDeadlineTaskCtrl.text.trim()));
      deadlineChecklistDone.add(false);
    }
    setState(() => busy = true);
    final urlAttachments = attachmentLinks.text
        .split('\n')
        .map((v) => v.trim())
        .where((v) => v.startsWith('http://') || v.startsWith('https://'))
        .toSet()
        .map<Map<String, dynamic>>((url) => {'url': url, 'label': url})
        .toList();
    final common = <String, dynamic>{
      '_kind': currentKind,
      '_alarmEnabled': setAlarm,
      'title': title.text.trim(),
      'subject': subject.text.trim(),
      'description': details.text.trim(),
      'attachments': urlAttachments,
    };
    Map<String, dynamic> result;
    if (currentKind == 'study') {
      result = {
        ...common,
        'priority': priority,
        'scheduled_at': date.toUtc().toIso8601String(),
        'estimated_minutes': minutes,
        'status': widget.existing?['status'] ?? 'planned',
        'recurrence_rule': recurrence,
        'recurrence_until': recurrenceUntil?.toUtc().toIso8601String(),
        'project_id': widget.existing?['project_id'],
        'depends_on_task_id': dependsOnTaskId,
        'subtasks': [
          for (var i = 0; i < subtaskControllers.length; i++)
            if (subtaskControllers[i].text.trim().isNotEmpty)
              {'text': subtaskControllers[i].text.trim(), 'completed': i < subtaskCompleted.length ? subtaskCompleted[i] : false},
        ],
      };
    } else if (currentKind == 'assignment') {
      final deadlineMeta = <String, dynamic>{
        '_dayflow_meta': 'deadline',
        'linkedTaskIds': deadlineLinkedTaskIds.toList(),
        'checklist': [
          for (var i = 0; i < deadlineChecklistCtrls.length; i++)
            if (deadlineChecklistCtrls[i].text.trim().isNotEmpty)
              {
                'text': deadlineChecklistCtrls[i].text.trim(),
                'completed': i < deadlineChecklistDone.length ? deadlineChecklistDone[i] : false,
              },
        ],
      };
      result = {
        ...common,
        'attachments': [...urlAttachments, deadlineMeta],
        'priority': priority,
        'due_at': date.toUtc().toIso8601String(),
        'status': widget.existing?['status'] ?? 'pending',
      };
    } else {
      final eventMeta = <String, dynamic>{
        '_dayflow_meta': 'event',
        'eventType': eventType,
        'customEventType': eventType == 'custom' ? customEventTypeCtrl.text.trim() : '',
        'repeat': eventRepeat,
      };
      // Do not send exams.priority or exams.status (not in live schema).
      result = {
        ...common,
        'attachments': [...urlAttachments, eventMeta],
        'starts_at': date.toUtc().toIso8601String(),
      };
    }
    Navigator.pop(context, result);
  }

  @override
  void dispose() {
    title.dispose();
    subject.dispose();
    details.dispose();
    attachmentLinks.dispose();
    customMinutesCtrl.dispose();
    newSubtaskCtrl.dispose();
    customEventTypeCtrl.dispose();
    newDeadlineTaskCtrl.dispose();
    for (final c in subtaskControllers) {
      c.dispose();
    }
    for (final c in deadlineChecklistCtrls) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * .90),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 12, 10),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(color: _kindColor.withValues(alpha: .16), borderRadius: BorderRadius.circular(13)),
                    child: Icon(
                      currentKind == 'study' ? Icons.task_alt_rounded : currentKind == 'assignment' ? Icons.flag_circle_outlined : Icons.event_rounded,
                      color: _kindColor,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: Text(heading, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, letterSpacing: -.3))),
                  IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (widget.allowKindSwitch && !isEditing) ...[
                      SizedBox(
                        width: double.infinity,
                        child: SegmentedButton<String>(
                          segments: const [
                            ButtonSegment(value: 'study', label: Text('Task'), icon: Icon(Icons.task_alt_rounded, size: 17)),
                            ButtonSegment(value: 'assignment', label: Text('Deadline'), icon: Icon(Icons.flag_circle_outlined, size: 17)),
                            ButtonSegment(value: 'exam', label: Text('Event'), icon: Icon(Icons.event_rounded, size: 17)),
                          ],
                          selected: {currentKind},
                          showSelectedIcon: false,
                          onSelectionChanged: (v) => setState(() => currentKind = v.first),
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                    if (currentKind == 'exam') ...[
                      Text('Event type', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: mutedText)),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          for (final opt in const [
                            ('birthday', 'Birthday', Icons.cake_rounded),
                            ('anniversary', 'Anniversary', Icons.favorite_rounded),
                            ('custom', 'Custom', Icons.edit_calendar_rounded),
                          ]) ...[
                            Expanded(
                              child: InkWell(
                                borderRadius: BorderRadius.circular(14),
                                onTap: () => setState(() {
                                  eventType = opt.$1;
                                  if (!isEditing && (opt.$1 == 'birthday' || opt.$1 == 'anniversary') && eventRepeat == 'none') {
                                    eventRepeat = 'yearly';
                                  }
                                }),
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 140),
                                  padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
                                  decoration: BoxDecoration(
                                    color: eventType == opt.$1 ? orange.withValues(alpha: .16) : panel2.withValues(alpha: .6),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(color: eventType == opt.$1 ? orange : outlineColor, width: eventType == opt.$1 ? 1.6 : 1),
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(opt.$3, size: 18, color: eventType == opt.$1 ? orange : mutedText),
                                      const SizedBox(height: 4),
                                      Text(
                                        opt.$2,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: eventType == opt.$1 ? orange : mutedText),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            if (opt.$1 != 'custom') const SizedBox(width: 8),
                          ],
                        ],
                      ),
                      AnimatedSize(
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        child: eventType != 'custom'
                            ? const SizedBox.shrink()
                            : Padding(
                                padding: const EdgeInsets.only(top: 10),
                                child: TextField(
                                  controller: customEventTypeCtrl,
                                  textCapitalization: TextCapitalization.words,
                                  decoration: const InputDecoration(
                                    labelText: 'Custom event type',
                                    hintText: 'e.g. Meeting, Holiday, Appointment, Trip',
                                    prefixIcon: Icon(Icons.label_outline_rounded, size: 19),
                                  ),
                                ),
                              ),
                      ),
                      const SizedBox(height: 14),
                    ],
                    TextField(
                      controller: title,
                      autofocus: !isEditing,
                      textCapitalization: TextCapitalization.sentences,
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                      decoration: InputDecoration(
                        hintText: currentKind == 'study'
                            ? 'What needs to get done?'
                            : currentKind == 'assignment'
                                ? 'Deadline title (e.g. Final Report)'
                                : eventType == 'birthday'
                                    ? 'Whose birthday? (e.g. Mom’s Birthday)'
                                    : eventType == 'anniversary'
                                        ? 'Anniversary name (e.g. Wedding Anniversary)'
                                        : 'Event name',
                        labelText: currentKind == 'exam' ? 'Event name *' : 'Title *',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: details,
                      maxLines: 2,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(labelText: 'Notes (optional)', hintText: 'Add agenda, location, or details...'),
                    ),
                    const SizedBox(height: 18),
                    // Modern Split Date & Time Cards
                    Text('Date & time', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: mutedText)),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          flex: 6,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(18),
                            onTap: _pickDateOnly,
                            child: Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: panel2.withValues(alpha: .75),
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(color: outlineColor),
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: 36,
                                    height: 36,
                                    decoration: BoxDecoration(color: _kindColor.withValues(alpha: .16), borderRadius: BorderRadius.circular(11)),
                                    child: Icon(Icons.calendar_month_rounded, color: _kindColor, size: 19),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text('Date', style: TextStyle(fontSize: 10.5, color: subtleText, fontWeight: FontWeight.w700)),
                                        Text(DateFormat('EEE, d MMM').format(date), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14)),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 5,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(18),
                            onTap: _pickTimeOnly,
                            child: Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: panel2.withValues(alpha: .75),
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(color: outlineColor),
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: 36,
                                    height: 36,
                                    decoration: BoxDecoration(color: _kindColor.withValues(alpha: .16), borderRadius: BorderRadius.circular(11)),
                                    child: Icon(Icons.schedule_rounded, color: _kindColor, size: 19),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text('Time', style: TextStyle(fontSize: 10.5, color: subtleText, fontWeight: FontWeight.w700)),
                                        Text(timeOnlyLabel(date), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14)),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _quickTimeChip('In 30m', () => _applyQuickTime(now.add(const Duration(minutes: 30)))),
                          const SizedBox(width: 8),
                          _quickTimeChip('In 1 hr', () => _applyQuickTime(now.add(const Duration(hours: 1)))),
                          const SizedBox(width: 8),
                          _quickTimeChip('Tonight 8 PM', () => _applyQuickTime(DateTime(now.year, now.month, now.day, 20, 0).isBefore(now) ? DateTime(now.year, now.month, now.day + 1, 20, 0) : DateTime(now.year, now.month, now.day, 20, 0))),
                          const SizedBox(width: 8),
                          _quickTimeChip('Tomorrow 9 AM', () => _applyQuickTime(DateTime(now.year, now.month, now.day + 1, 9, 0))),
                        ],
                      ),
                    ),
                    if (currentKind == 'assignment') ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
                        decoration: BoxDecoration(
                          color: dangerColor.withValues(alpha: .12),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: dangerColor.withValues(alpha: .35)),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.hourglass_bottom_rounded, size: 18, color: dangerColor),
                            const SizedBox(width: 8),
                            Text('Time remaining:', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: mutedText)),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                deadlineCountdownLabel(date),
                                textAlign: TextAlign.right,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w900,
                                  color: dangerColor,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (currentKind == 'exam') ...[
                      const SizedBox(height: 16),
                      Text('Repeat', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: mutedText)),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final r in const [
                            ('none', 'Once'),
                            ('weekly', 'Every week'),
                            ('monthly', 'Every month'),
                            ('yearly', 'Every year'),
                          ])
                            ChoiceChip(
                              label: Text(r.$2),
                              selected: eventRepeat == r.$1,
                              selectedColor: orange.withValues(alpha: .20),
                              onSelected: (_) => setState(() => eventRepeat = r.$1),
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 14),
                    // Optional Set Alarm Tick Card
                    InkWell(
                      borderRadius: BorderRadius.circular(18),
                      onTap: () {
                        DayFlowFeedback.tap();
                        setState(() => setAlarm = !setAlarm);
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                        decoration: BoxDecoration(
                          color: setAlarm ? orange.withValues(alpha: .14) : panel2.withValues(alpha: .55),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: setAlarm ? orange.withValues(alpha: .55) : outlineColor),
                        ),
                        child: Row(
                          children: [
                            Icon(setAlarm ? Icons.alarm_on_rounded : Icons.alarm_add_rounded, color: setAlarm ? orange : mutedText),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('Set alarm', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5, color: setAlarm ? orange : foreground)),
                                  Text(
                                    setAlarm ? 'Alarm will ring at ${timeOnlyLabel(date)}' : 'Tick to ring an alarm when this time arrives',
                                    style: TextStyle(fontSize: 12, color: mutedText),
                                  ),
                                ],
                              ),
                            ),
                            Checkbox(
                              value: setAlarm,
                              activeColor: orange,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                              onChanged: (v) => setState(() => setAlarm = v ?? false),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (currentKind != 'exam') ...[
                      const SizedBox(height: 18),
                      Text('Priority', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: mutedText)),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          for (final p in const ['low', 'medium', 'high']) ...[
                            Expanded(
                              child: InkWell(
                                borderRadius: BorderRadius.circular(14),
                                onTap: () => setState(() => priority = p),
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 140),
                                  padding: const EdgeInsets.symmetric(vertical: 11),
                                  decoration: BoxDecoration(
                                    color: priority == p ? priorityColor(p).withValues(alpha: .18) : panel2.withValues(alpha: .6),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(color: priority == p ? priorityColor(p) : outlineColor, width: priority == p ? 1.6 : 1),
                                  ),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Container(width: 8, height: 8, decoration: BoxDecoration(color: priorityColor(p), shape: BoxShape.circle)),
                                      const SizedBox(width: 6),
                                      Text(
                                        p[0].toUpperCase() + p.substring(1),
                                        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: priority == p ? priorityColor(p) : mutedText),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            if (p != 'high') const SizedBox(width: 8),
                          ],
                        ],
                      ),
                    ],
                    if (currentKind == 'assignment') ...[
                      const SizedBox(height: 18),
                      Builder(
                        builder: (_) {
                          var doneCnt = 0;
                          var totalCnt = 0;
                          for (var i = 0; i < deadlineChecklistCtrls.length; i++) {
                            if (deadlineChecklistCtrls[i].text.trim().isNotEmpty) {
                              totalCnt++;
                              if (i < deadlineChecklistDone.length && deadlineChecklistDone[i]) doneCnt++;
                            }
                          }
                          final ratio = totalCnt == 0 ? 0.0 : (doneCnt / totalCnt).clamp(0.0, 1.0);
                          return Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: dangerColor.withValues(alpha: .07),
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(color: dangerColor.withValues(alpha: .28)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(Icons.checklist_rounded, size: 18, color: dangerColor),
                                    const SizedBox(width: 8),
                                    const Expanded(
                                      child: Text('To-do list & progress', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w900)),
                                    ),
                                    if (totalCnt > 0)
                                      Text(
                                        '$doneCnt/$totalCnt • ${(ratio * 100).round()}%',
                                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: dangerColor),
                                      ),
                                  ],
                                ),
                                if (totalCnt > 0) ...[
                                  const SizedBox(height: 8),
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(999),
                                    child: LinearProgressIndicator(
                                      value: ratio,
                                      minHeight: 7,
                                      backgroundColor: dangerColor.withValues(alpha: .16),
                                      valueColor: AlwaysStoppedAnimation<Color>(ratio >= 1.0 ? mint : dangerColor),
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 12),
                                for (var i = 0; i < deadlineChecklistCtrls.length; i++)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 6),
                                    child: Row(
                                      children: [
                                        Checkbox(
                                          value: i < deadlineChecklistDone.length ? deadlineChecklistDone[i] : false,
                                          activeColor: dangerColor,
                                          shape: const CircleBorder(),
                                          visualDensity: VisualDensity.compact,
                                          onChanged: (v) => setState(() => deadlineChecklistDone[i] = v ?? false),
                                        ),
                                        Expanded(
                                          child: TextField(
                                            controller: deadlineChecklistCtrls[i],
                                            style: TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w700,
                                              decoration: (i < deadlineChecklistDone.length && deadlineChecklistDone[i]) ? TextDecoration.lineThrough : null,
                                              color: (i < deadlineChecklistDone.length && deadlineChecklistDone[i]) ? subtleText : foreground,
                                            ),
                                            decoration: InputDecoration(
                                              isDense: true,
                                              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                                              hintText: 'Task ${i + 1}',
                                            ),
                                          ),
                                        ),
                                        IconButton(
                                          visualDensity: VisualDensity.compact,
                                          onPressed: () => setState(() {
                                            deadlineChecklistCtrls[i].dispose();
                                            deadlineChecklistCtrls.removeAt(i);
                                            if (i < deadlineChecklistDone.length) deadlineChecklistDone.removeAt(i);
                                          }),
                                          icon: Icon(Icons.close_rounded, size: 18, color: dangerColor),
                                        ),
                                      ],
                                    ),
                                  ),
                                Row(
                                  children: [
                                    Expanded(
                                      child: TextField(
                                        controller: newDeadlineTaskCtrl,
                                        textCapitalization: TextCapitalization.sentences,
                                        textInputAction: TextInputAction.done,
                                        onSubmitted: (_) => _addDeadlineTaskFromInput(),
                                        decoration: const InputDecoration(
                                          isDense: true,
                                          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                          hintText: 'Add a to-do item…',
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    IconButton(
                                      onPressed: _addDeadlineTaskFromInput,
                                      style: IconButton.styleFrom(
                                        backgroundColor: dangerColor.withValues(alpha: .18),
                                        foregroundColor: dangerColor,
                                      ),
                                      icon: const Icon(Icons.add_rounded),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ],
                    if (currentKind == 'study') ...[
                      const SizedBox(height: 18),
                      Text('Estimated duration', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: mutedText)),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final m in presetDurations)
                            ChoiceChip(
                              label: Text(m >= 60 ? '${m ~/ 60}h${m % 60 == 0 ? '' : ' ${m % 60}m'}' : '${m}m'),
                              selected: !customDurationMode && minutes == m,
                              onSelected: (_) => setState(() {
                                customDurationMode = false;
                                minutes = m;
                                customMinutesCtrl.text = '$m';
                              }),
                            ),
                          ChoiceChip(
                            label: const Text('Custom'),
                            selected: customDurationMode,
                            onSelected: (_) => setState(() {
                              customDurationMode = true;
                              customMinutesCtrl.text = '$minutes';
                            }),
                          ),
                        ],
                      ),
                      if (customDurationMode) ...[
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color: panel2.withValues(alpha: .7),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: accent.withValues(alpha: .4)),
                          ),
                          child: Row(
                            children: [
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                onPressed: () => setState(() {
                                  minutes = (minutes - 5).clamp(5, 1440);
                                  customMinutesCtrl.text = '$minutes';
                                }),
                                icon: const Icon(Icons.remove_circle_outline),
                              ),
                              Expanded(
                                child: TextField(
                                  controller: customMinutesCtrl,
                                  keyboardType: TextInputType.number,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                                  decoration: const InputDecoration(
                                    isDense: true,
                                    filled: false,
                                    border: InputBorder.none,
                                    enabledBorder: InputBorder.none,
                                    focusedBorder: InputBorder.none,
                                    suffixText: 'min',
                                  ),
                                  onChanged: (v) {
                                    final parsed = int.tryParse(v.trim());
                                    if (parsed != null && parsed >= 1 && parsed <= 1440) minutes = parsed;
                                  },
                                ),
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                onPressed: () => setState(() {
                                  minutes = (minutes + 5).clamp(5, 1440);
                                  customMinutesCtrl.text = '$minutes';
                                }),
                                icon: const Icon(Icons.add_circle_outline),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                    const SizedBox(height: 18),
                    Text('Category (optional)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: mutedText)),
                    const SizedBox(height: 8),
                    if (savedCategories.isNotEmpty) ...[
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          for (final cat in savedCategories)
                            ChoiceChip(
                              label: Text(cat),
                              selected: subject.text.trim() == cat,
                              onSelected: (sel) => setState(() => subject.text = sel ? cat : ''),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                    ],
                    TextField(
                      controller: subject,
                      decoration: const InputDecoration(hintText: 'Work, Personal, Health, Study...', prefixIcon: Icon(Icons.category_outlined, size: 19)),
                    ),
                    const SizedBox(height: 16),
                    // Modern Collapsible More Options Card
                    InkWell(
                      borderRadius: BorderRadius.circular(18),
                      onTap: () {
                        DayFlowFeedback.tap();
                        setState(() => showAdvanced = !showAdvanced);
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        decoration: BoxDecoration(
                          color: showAdvanced ? accent.withValues(alpha: .10) : panel2.withValues(alpha: .55),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: showAdvanced ? accent.withValues(alpha: .35) : outlineColor),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.tune_rounded, color: accent, size: 19),
                            const SizedBox(width: 10),
                            const Expanded(child: Text('More options', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14))),
                            Text(showAdvanced ? 'Hide' : 'Repeat, steps, links', style: TextStyle(color: subtleText, fontSize: 12, fontWeight: FontWeight.w600)),
                            const SizedBox(width: 4),
                            AnimatedRotation(
                              turns: showAdvanced ? 0.5 : 0.0,
                              duration: const Duration(milliseconds: 200),
                              curve: Curves.easeOutCubic,
                              child: Icon(Icons.keyboard_arrow_down_rounded, color: subtleText),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (showAdvanced) ...[
                      const SizedBox(height: 14),
                      if (currentKind == 'study') ...[
                        // Modern Repeat Pills
                        Text('Repeat', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: mutedText)),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final r in const [
                              ('none', 'Once'),
                              ('daily', 'Daily'),
                              ('weekdays', 'Weekdays'),
                              ('weekly', 'Weekly'),
                              ('biweekly', '2 Weeks'),
                              ('monthly', 'Monthly'),
                            ])
                              ChoiceChip(
                                label: Text(r.$2),
                                selected: recurrence == r.$1,
                                onSelected: (_) => setState(() {
                                  recurrence = r.$1;
                                  if (recurrence == 'none') recurrenceUntil = null;
                                }),
                              ),
                          ],
                        ),
                        if (recurrence != 'none') ...[
                          const SizedBox(height: 10),
                          InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: pickRecurrenceEnd,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                              decoration: BoxDecoration(color: panel2.withValues(alpha: .65), borderRadius: BorderRadius.circular(14), border: Border.all(color: outlineColor)),
                              child: Row(
                                children: [
                                  Icon(Icons.event_repeat_rounded, size: 18, color: accent),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      recurrenceUntil == null ? 'Set optional repeat end date' : 'Ends ${DateFormat('d MMM yyyy').format(recurrenceUntil!)}',
                                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                                    ),
                                  ),
                                  if (recurrenceUntil != null)
                                    IconButton(
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () => setState(() => recurrenceUntil = null),
                                      icon: const Icon(Icons.close_rounded, size: 18),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),
                        // Modern Checklist Builder Card
                        Text('Checklist / steps', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: mutedText)),
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(color: panel2.withValues(alpha: .55), borderRadius: BorderRadius.circular(18), border: Border.all(color: outlineColor)),
                          child: Column(
                            children: [
                              for (var i = 0; i < subtaskControllers.length; i++)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: Row(
                                    children: [
                                      Icon(Icons.check_circle_outline, size: 18, color: accent),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: TextField(
                                          controller: subtaskControllers[i],
                                          decoration: InputDecoration(
                                            isDense: true,
                                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                            hintText: 'Step ${i + 1}',
                                          ),
                                        ),
                                      ),
                                      IconButton(
                                        visualDensity: VisualDensity.compact,
                                        onPressed: () => setState(() {
                                          subtaskControllers[i].dispose();
                                          subtaskControllers.removeAt(i);
                                          if (i < subtaskCompleted.length) subtaskCompleted.removeAt(i);
                                        }),
                                        icon: Icon(Icons.close_rounded, size: 18, color: dangerColor),
                                      ),
                                    ],
                                  ),
                                ),
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: newSubtaskCtrl,
                                      textInputAction: TextInputAction.done,
                                      onSubmitted: (_) => _addSubtaskFromInput(),
                                      decoration: const InputDecoration(
                                        isDense: true,
                                        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                        hintText: 'Add a checklist step...',
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  IconButton.filledTonal(
                                    onPressed: _addSubtaskFromInput,
                                    icon: Icon(Icons.add_rounded, color: accent),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        if (selectableTasks.isNotEmpty) ...[
                          const SizedBox(height: 16),
                          Text('Wait for another task', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: mutedText)),
                          const SizedBox(height: 8),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                ChoiceChip(
                                  label: const Text('None'),
                                  selected: dependsOnTaskId == null,
                                  onSelected: (_) => setState(() => dependsOnTaskId = null),
                                ),
                                const SizedBox(width: 8),
                                for (final t in selectableTasks.take(10)) ...[
                                  ChoiceChip(
                                    label: Text('${t['title']}', overflow: TextOverflow.ellipsis),
                                    selected: dependsOnTaskId == '${t['id']}',
                                    onSelected: (sel) => setState(() => dependsOnTaskId = sel ? '${t['id']}' : null),
                                  ),
                                  const SizedBox(width: 8),
                                ],
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),
                      ],
                      Text('Reference links', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: mutedText)),
                      const SizedBox(height: 8),
                      TextField(
                        controller: attachmentLinks,
                        maxLines: 2,
                        decoration: const InputDecoration(hintText: 'Paste URLs (one per line)', prefixIcon: Icon(Icons.link_rounded, size: 19)),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            // Pinned Save CTA — clean "Save" label
            Container(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
              decoration: BoxDecoration(border: Border(top: BorderSide(color: outlineColor))),
              child: SizedBox(
                width: double.infinity,
                height: 52,
                child: FilledButton(
                  onPressed: busy ? null : save,
                  style: FilledButton.styleFrom(
                    backgroundColor: _kindColor,
                    foregroundColor: onColor(_kindColor),
                  ),
                  child: Text(busy ? 'Saving…' : isEditing ? 'Save changes' : 'Save', style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w900)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _quickTimeChip(String label, VoidCallback onTap) => ActionChip(
        label: Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
        onPressed: onTap,
      );
}

class SubjectManagerPage extends StatefulWidget {
  const SubjectManagerPage({super.key});
  @override
  State<SubjectManagerPage> createState() => _SubjectManagerPageState();
}

class _SubjectManagerPageState extends State<SubjectManagerPage> {
  bool loading = true;
  String? error;
  List<Map<String, dynamic>> subjects = [];
  static const colors = <int>[0xFF8E7CFF, 0xFF3EE6C5, 0xFFFFB86C, 0xFFFF7382, 0xFF60A5FA, 0xFFC084FC, 0xFF93E8B2];

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final rows = await PlannerRepository.selectRows('subjects', orderBy: 'name');
      if (mounted) setState(() { subjects = List<Map<String, dynamic>>.from(rows); loading = false; error = null; });
    } catch (e) {
      if (mounted) setState(() { loading = false; error = 'Could not load categories: $e'; });
    }
  }

  Future<void> edit([Map<String, dynamic>? existing]) async {
    final result = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      sheetAnimationStyle: DayFlowMotion.sheetAnimation(context),
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      builder: (_) => _CategoryEditorSheet(
        existing: existing,
        colors: colors,
      ),
    );
    if (result == null) return;
    if ((result['name'] as String).isEmpty) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter a category name.')));
      return;
    }
    try {
      if (existing == null) {
        await PlannerRepository.insertRow('subjects', result);
      } else {
        await PlannerRepository.updateRow('subjects', '${existing['id']}', result);
      }
      await load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not save category: $e')));
    }
  }

  Future<void> remove(Map<String, dynamic> row) async {
    final ok = await showDayFlowConfirmSheet(
      context,
      icon: Icons.delete_outline_rounded,
      title: 'Delete category?',
      subtitle: '${row['name'] ?? 'Category'}',
      message: 'Remove “${row['name']}” from your categories?',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (ok != true) return;
    try {
      await PlannerRepository.deleteRow('subjects', '${row['id']}');
      await load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Categories & groups'), actions: [IconButton(onPressed: load, icon: const Icon(Icons.refresh_rounded))]),
        floatingActionButton: FloatingActionButton.extended(heroTag: 'categories_add_fab', onPressed: () => edit(), icon: const Icon(Icons.add), label: const Text('Add category')),
        body: loading
            ? const Center(child: CircularProgressIndicator())
            : RefreshIndicator(
                onRefresh: load,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
                  children: [
                    if (error != null) Padding(padding: const EdgeInsets.all(10), child: Text(error!, style: TextStyle(color: dangerColor))),
                    if (subjects.isEmpty && error == null) const EmptyState(icon: Icons.category_outlined, title: 'No categories yet', subtitle: 'Create color-coded categories for areas of work and life.'),
                    ...subjects.map((r) {
                      final c = Color((r['color_value'] as num?)?.toInt() ?? colors.first);
                      return Card(
                        child: ListTile(
                          leading: Container(width: 44, height: 44, decoration: BoxDecoration(color: c.withValues(alpha: .15), borderRadius: BorderRadius.circular(14)), child: Icon(Icons.category_outlined, color: c)),
                          title: Text('${r['name']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                          subtitle: Text('${(r['semester'] ?? '').toString().isEmpty ? 'No group assigned' : r['semester']}', style: TextStyle(color: mutedText)),
                          trailing: Wrap(children: [IconButton(onPressed: () => edit(r), icon: const Icon(Icons.edit_outlined)), IconButton(onPressed: () => remove(r), icon: Icon(Icons.delete_outline, color: dangerColor))]),
                        ),
                      );
                    }),
                  ],
                ),
              ),
      );
}

class ConflictReviewPage extends StatefulWidget {
  const ConflictReviewPage({super.key});
  @override
  State<ConflictReviewPage> createState() => _ConflictReviewPageState();
}

class _ConflictReviewPageState extends State<ConflictReviewPage> {
  bool loading = true, resolving = false;
  String? error;
  List<Map<String, dynamic>> conflicts = [];
  @override
  void initState() { super.initState(); load(); }
  Future<void> load() async {
    try {
      final rows = await PlannerRepository.conflictRows();
      if (!mounted) return;
      setState(() { conflicts = rows; loading = false; error = null; });
    } catch (e) {
      if (mounted) setState(() { loading = false; error = '$e'; });
    }
  }
  String _prettyTable(String value) => switch (value) {
        'study_tasks' => 'Task',
        'assignments' => 'Deadline / deliverable',
        'exams' => 'Event',
        'work_projects' => 'Project',
        'goals' => 'Goal',
        'habits' => 'Habit',
        'subjects' => 'Category',
        _ => value.replaceAll('_', ' '),
      };
  List<String> _changedKeys(Map<String, dynamic> local, Map<String, dynamic> remote) {
    final keys = <String>{...local.keys, ...remote.keys}..removeAll({'id', 'user_id', 'created_at', 'updated_at'});
    return keys.where((key) => jsonEncode(local[key]) != jsonEncode(remote[key])).take(5).toList();
  }
  Future<void> _resolve(Map<String, dynamic> conflict, bool useLocal) async {
    if (resolving) return;
    setState(() => resolving = true);
    try {
      await PlannerRepository.resolveConflict(conflict, useLocal: useLocal);
      await load();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(useLocal ? 'Your local version was kept.' : 'The server version was kept.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not resolve conflict: $e')));
    } finally {
      if (mounted) setState(() => resolving = false);
    }
  }
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Resolve sync conflicts'), actions: [IconButton(onPressed: load, icon: const Icon(Icons.refresh_rounded), tooltip: 'Refresh')]),
        body: loading
            ? const Center(child: CircularProgressIndicator())
            : error != null
                ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(error!, style: TextStyle(color: dangerColor))))
                : conflicts.isEmpty
                    ? const EmptyState(icon: Icons.verified_rounded, title: 'All caught up', subtitle: 'There are no changes waiting for conflict review.')
                    : ListView(
                        padding: const EdgeInsets.all(16),
                        children: [
                          Text('These records changed on this device and on the server. Choose which version to keep.', style: TextStyle(color: mutedText, height: 1.4)),
                          const SizedBox(height: 12),
                          for (final conflict in conflicts)
                            Builder(builder: (context) {
                              final local = Map<String, dynamic>.from((conflict['local'] as Map?) ?? const {});
                              final remote = Map<String, dynamic>.from((conflict['remote'] as Map?) ?? const {});
                              final keys = _changedKeys(local, remote);
                              return Card(
                                child: Padding(
                                  padding: const EdgeInsets.all(15),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text('${_prettyTable('${conflict['table']}')} • ${local['title'] ?? remote['title'] ?? conflict['id']}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
                                      const SizedBox(height: 8),
                                      if (keys.isEmpty)
                                        Text('The record has competing versions.', style: TextStyle(color: mutedText))
                                      else
                                        for (final key in keys)
                                          Padding(
                                            padding: const EdgeInsets.only(bottom: 8),
                                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                              Text(key.replaceAll('_', ' '), style: TextStyle(color: subtleText, fontSize: 11, fontWeight: FontWeight.w800)),
                                              Text('On this device: ${jsonEncode(local[key] ?? '—')}', maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: foreground, fontSize: 12)),
                                              Text('On server: ${jsonEncode(remote[key] ?? '—')}', maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: mutedText, fontSize: 12)),
                                            ]),
                                          ),
                                      const SizedBox(height: 8),
                                      Wrap(spacing: 8, runSpacing: 8, children: [OutlinedButton(onPressed: resolving ? null : () => _resolve(conflict, false), child: const Text('Use server version')), FilledButton(onPressed: resolving ? null : () => _resolve(conflict, true), child: const Text('Keep my changes'))]),
                                    ],
                                  ),
                                ),
                              );
                            }),
                        ],
                      ),
      );
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool reminders = true, alarms = true, exporting = false, syncing = false, use24 = AppPreferences.use24HourTime, monday = AppPreferences.weekStartsMonday;
  bool showWorkspace = AppPreferences.showWorkspaceTilesOnDashboard, showCalendar = AppPreferences.showCalendarOnDashboard, showComingUp = AppPreferences.showComingUpOnDashboard;
  int defaultMinutes = AppPreferences.defaultTaskMinutes, pending = 0, conflicts = 0;
  Set<int> preMinutes = {1440, 60, 15};
  static const accentChoices = <int>[0xFF8E7CFF, 0xFF2B59D9, 0xFF0F9D84, 0xFFE05D8A, 0xFFD97706, 0xFF0EA5E9];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    reminders = await AppPreferences.remindersEnabled();
    alarms = await AppPreferences.alarmEnabled();
    preMinutes = (await AppPreferences.preReminderMinutes()).toSet();
    use24 = AppPreferences.use24HourTime;
    monday = AppPreferences.weekStartsMonday;
    showWorkspace = AppPreferences.showWorkspaceTilesOnDashboard;
    showCalendar = AppPreferences.showCalendarOnDashboard;
    showComingUp = AppPreferences.showComingUpOnDashboard;
    defaultMinutes = AppPreferences.defaultTaskMinutes;
    pending = (await PlannerRepository.pendingCount()) + (await NotesRepository.pendingCount());
    conflicts = await PlannerRepository.conflictCount();
    if (mounted) setState(() {});
  }

  Future<void> _export() async {
    if (exporting) return;
    setState(() => exporting = true);
    try {
      final uid = currentUid();
      if (uid == null) throw StateError('Sign in first.');
      // Best-effort sync first if online, but NEVER block exporting!
      if (!DayFlowConnectivity.shouldSkipNetwork) {
        try {
          await DayFlowConnectivity.ensureFreshSession();
          await PlannerRepository.flushPending();
          await NotesRepository.flushPending();
        } catch (_) {}
      }
      const coreTables = <String>['study_tasks', 'assignments', 'exams', 'study_sessions', 'subjects'];
      const extraTables = <String>['work_projects', 'goals', 'habits', 'habit_entries', 'planner_templates', 'activity_history'];
      final profile = await ProfileRepository.fetchProfile(uid);
      final backup = <String, dynamic>{
        'app': 'Day Flow',
        'version': 6,
        'exported_at': DateTime.now().toUtc().toIso8601String(),
        'profile': profile,
      };
      for (final table in coreTables) {
        try {
          backup[table] = await PlannerRepository.selectRows(table);
        } catch (_) {
          backup[table] = <dynamic>[];
        }
      }
      for (final table in extraTables) {
        try {
          if (!DayFlowConnectivity.shouldSkipNetwork) {
            backup[table] = await supabase.from(table).select().eq('user_id', uid).timeout(const Duration(seconds: 3));
          } else {
            backup[table] = <dynamic>[];
          }
        } catch (_) {
          backup[table] = <dynamic>[];
        }
      }
      final notesBackup = await NotesRepository.exportForBackup();
      backup.addAll(notesBackup);

      final prettyJson = const JsonEncoder.withIndent('  ').convert(backup);
      final ts = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
      final dir = Directory('${Directory.systemTemp.path}/dayflow_backups');
      if (!await dir.exists()) await dir.create(recursive: true);
      final file = File('${dir.path}/dayflow_backup_$ts.json');
      await file.writeAsString(prettyJson);
      await Clipboard.setData(ClipboardData(text: prettyJson));
      if (mounted) {
        showAutoDismissSnackBar(context, 'Backup ready & copied to clipboard.');
      }
      try {
        await SharePlus.instance.share(ShareParams(files: [XFile(file.path)], text: 'Day Flow backup ($ts)'));
      } catch (_) {}
    } catch (e) {
      if (mounted) showAutoDismissSnackBar(context, 'Could not export backup right now.');
    } finally {
      if (mounted) setState(() => exporting = false);
    }
  }

  Future<void> _restore() async {
    final jsonText = await showModalBottomSheet<String>(
      context: context,
      sheetAnimationStyle: DayFlowMotion.sheetAnimation(context),
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      builder: (_) => const _RestoreBackupSheet(),
    );
    if (!mounted || jsonText == null || jsonText.trim().isEmpty) return;
    try {
      final decoded = jsonDecode(jsonText.trim());
      final appTag = decoded is Map ? '${decoded['app'] ?? ''}'.trim().toLowerCase() : '';
      if (decoded is! Map || (appTag != 'dayflow' && appTag != 'day flow')) {
        throw const FormatException('This does not look like a Day Flow backup.');
      }
      final uid = currentUid();
      if (uid == null) throw StateError('Sign in first.');
      final confirmed = await showDayFlowConfirmSheet(
        context,
        icon: Icons.merge_type_rounded,
        title: 'Restore this backup?',
        subtitle: 'Merge records into your Day Flow account',
        message: 'Matching items will be updated and missing ones added.',
        confirmLabel: 'Restore backup',
      );
      if (!mounted || confirmed != true) return;
      if (!DayFlowConnectivity.shouldSkipNetwork) {
        await DayFlowConnectivity.ensureFreshSession();
      }
      var restored = 0;
      var skipped = 0;
      const coreTables = ['subjects', 'study_tasks', 'assignments', 'exams', 'study_sessions'];
      const extraTables = ['work_projects', 'goals', 'habits', 'habit_entries', 'planner_templates', 'activity_history'];

      for (final table in coreTables) {
        final value = decoded[table];
        if (value is! List) continue;
        for (final raw in value) {
          if (raw is! Map) { skipped++; continue; }
          try {
            await PlannerRepository.restoreRow(table, Map<String, dynamic>.from(raw));
            restored++;
          } catch (e) {
            skipped++;
            debugPrint('Skipped backup row in $table: $e');
          }
        }
      }
      for (final table in extraTables) {
        final value = decoded[table];
        if (value is! List) continue;
        for (final raw in value) {
          if (raw is! Map) { skipped++; continue; }
          final row = Map<String, dynamic>.from(raw)..['user_id'] = uid;
          try {
            if (!DayFlowConnectivity.shouldSkipNetwork) {
              await supabase.from(table).upsert(row, onConflict: 'id').timeout(const Duration(seconds: 4));
            }
            restored++;
          } catch (_) {
            skipped++;
          }
        }
      }
      final notesRestore = await NotesRepository.restoreFromBackup(Map<String, dynamic>.from(decoded));
      restored += notesRestore.restored;
      skipped += notesRestore.skipped;
      if (decoded['profile'] is Map) {
        try {
          await ProfileRepository.saveProfile(uid, {...Map<String, dynamic>.from(decoded['profile'] as Map), 'id': uid});
        } catch (_) {}
      }
      await NotificationService.instance.syncForCurrentUser();
      DayFlowConnectivity.notifySynced();
      if (mounted) {
        await _load();
        if (!mounted) return;
        final message = skipped == 0 ? 'Restored $restored items.' : 'Restored $restored items ($skipped skipped).';
        showAutoDismissSnackBar(context, message);
      }
    } catch (e) {
      if (mounted) showAutoDismissSnackBar(context, 'Could not restore backup: invalid format.');
    }
  }

  Future<void> _reviewConflicts() async { await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ConflictReviewPage())); await _load(); }

  Future<void> _sync() async {
    if (syncing) return;
    setState(() => syncing = true);
    try {
      final online = await DayFlowConnectivity.probeInternet();
      if (online) {
        await DayFlowConnectivity.ensureFreshSession();
        await ProfileRepository.flushPending();
        await PlannerRepository.flushPending();
        await NotesRepository.flushPending();
        await NotificationService.instance.syncForCurrentUser();
        DayFlowConnectivity.notifySynced();
      }
      await _load();
      if (mounted) {
        showAutoDismissSnackBar(
          context,
          pending == 0 ? 'All synced up.' : '$pending changes still waiting for connection.',
        );
      }
    } catch (_) {
      if (mounted) showAutoDismissSnackBar(context, 'Could not sync right now. Check your connection.');
    } finally {
      if (mounted) setState(() => syncing = false);
    }
  }

  Future<void> _deletePlannerData() async {
    final first = await showDayFlowConfirmSheet(
      context,
      icon: Icons.warning_amber_rounded,
      title: 'Delete all app data?',
      subtitle: 'Step 1 of 2',
      message: 'Deletes all tasks, deadlines, events, focus logs, and notes. Your account stays intact.',
      confirmLabel: 'Continue',
      destructive: true,
    );
    if (first != true || !mounted) return;
    final finalConfirm = await showDayFlowConfirmSheet(
      context,
      icon: Icons.delete_forever_rounded,
      title: 'Confirm permanent deletion',
      subtitle: 'Step 2 of 2 — cannot be undone',
      message: 'Are you sure you want to delete all of your DayFlow data?',
      cancelLabel: 'Keep data',
      confirmLabel: 'Delete everything',
      destructive: true,
    );
    if (finalConfirm != true || !mounted) return;
    final uid = currentUid();
    if (uid == null) return;
    await PlannerRepository.flushPending();
    if (await PlannerRepository.pendingCount() > 0 || await PlannerRepository.conflictCount() > 0) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Sync pending changes and resolve conflicts first.')));
      return;
    }
    const tables = <String>['habit_entries', 'study_sessions', 'study_tasks', 'assignments', 'exams', 'work_projects', 'goals', 'habits', 'planner_templates', 'subjects', 'activity_history'];
    final failed = <String>[];
    for (final table in tables) {
      try { await supabase.from(table).delete().eq('user_id', uid); } catch (_) { failed.add(table); }
    }
    failed.addAll(await NotesRepository.deleteAllNotesForUser(uid));
    if (failed.isEmpty) {
      await PlannerRepository.clearLocalPlannerData(uid);
      try { await NotificationService.instance.plugin.cancelAll(); } catch (_) {}
      await AppPreferences.clearFocusState();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Planner data deleted. Your profile and account remain.')));
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Deletion was incomplete for: ${failed.join(', ')}. Local data was kept.')));
    }
  }

  Widget _sectionLabel(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
        child: Text(text, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900, letterSpacing: 1.3, color: subtleText)),
      );

  Widget _iconTile({required IconData icon, required Color color, required String title, required String subtitle, Widget? trailing, VoidCallback? onTap, Color? titleColor}) => ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        leading: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(color: color.withValues(alpha: .15), borderRadius: BorderRadius.circular(13)),
          child: Icon(icon, color: color, size: 20),
        ),
        title: Text(title, style: TextStyle(fontWeight: FontWeight.w800, color: titleColor ?? foreground)),
        subtitle: Text(subtitle, style: TextStyle(color: mutedText, fontSize: 12)),
        trailing: trailing ?? Icon(Icons.chevron_right_rounded, color: subtleText),
        onTap: onTap,
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Settings')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(18, 4, 18, 32),
          children: [
            _sectionLabel('APPEARANCE'),
            // Visual Theme Preview Strip
            SizedBox(
              height: 112,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final name in AppPreferences.palettes.keys) ...[
                    Builder(builder: (_) {
                      final p = AppPreferences.paletteFor(name);
                      final selected = AppPreferences.themeName == name;
                      return DayFlowPressable(
                        haptic: false,
                        child: AnimatedScale(
                          scale: selected ? 1.03 : 0.98,
                          duration: const Duration(milliseconds: 200),
                          curve: Curves.easeOutCubic,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(20),
                            onTap: () async {
                              DayFlowFeedback.confirm();
                              await AppPreferences.setTheme(name);
                              if (mounted) setState(() {});
                            },
                            child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          width: 108,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: p.bg,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: selected ? accent : p.outline, width: selected ? 2.2 : 1.2),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Container(
                                height: 36,
                                padding: const EdgeInsets.all(6),
                                decoration: BoxDecoration(color: p.panel, borderRadius: BorderRadius.circular(11), border: Border.all(color: p.outline)),
                                child: Row(
                                  children: [
                                    Container(width: 14, height: 14, decoration: BoxDecoration(color: p.accent, shape: BoxShape.circle)),
                                    const SizedBox(width: 5),
                                    Container(width: 10, height: 10, decoration: BoxDecoration(color: p.mint, shape: BoxShape.circle)),
                                    const Spacer(),
                                    if (selected) Icon(Icons.check_circle_rounded, size: 15, color: p.accent),
                                  ],
                                ),
                              ),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.foreground, fontWeight: FontWeight.w800, fontSize: 12)),
                                  Text(name == 'System' ? 'Auto' : p.isLight ? 'Light' : 'Dark', style: TextStyle(color: p.muted, fontSize: 10, fontWeight: FontWeight.w600)),
                                ],
                              ),
                            ],
                          ),
                        ),
                          ),
                        ),
                      );
                    }),
                    const SizedBox(width: 10),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Expanded(child: Text('Accent color', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5))),
                        if (AppPreferences.hasCustomAccent)
                          TextButton(
                            style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                            onPressed: () async {
                              await AppPreferences.clearAccentColor();
                              if (mounted) setState(() {});
                            },
                            child: const Text('Reset to theme'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 12,
                      runSpacing: 10,
                      children: [
                        for (final c in accentChoices)
                          AnimatedScale(
                            scale: AppPreferences.accentColorValue == c ? 1.14 : 1.0,
                            duration: const Duration(milliseconds: 180),
                            curve: Curves.easeOutCubic,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(999),
                              onTap: () async {
                                DayFlowFeedback.tap();
                                await AppPreferences.setAccentColor(c);
                                if (mounted) setState(() {});
                              },
                              child: AnimatedContainer(
                              duration: const Duration(milliseconds: 140),
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: Color(c),
                                shape: BoxShape.circle,
                                border: AppPreferences.accentColorValue == c ? Border.all(color: foreground, width: 3) : null,
                                boxShadow: AppPreferences.accentColorValue == c ? [BoxShadow(color: Color(c).withValues(alpha: .45), blurRadius: 10)] : null,
                              ),
                              child: AnimatedSwitcher(
                                duration: const Duration(milliseconds: 160),
                                child: AppPreferences.accentColorValue == c
                                    ? Icon(Icons.check_rounded, key: const ValueKey('chk'), size: 18, color: onColor(Color(c)))
                                    : const SizedBox.shrink(),
                              ),
                            ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            _sectionLabel('PREFERENCES & DASHBOARD'),
            Card(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: use24,
                      title: const Text('24-hour clock', style: TextStyle(fontWeight: FontWeight.w700)),
                      onChanged: (v) async {
                        if (mounted) setState(() => use24 = v);
                        await AppPreferences.setTimeFormat24h(v);
                      },
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: monday,
                      title: const Text('Week starts on Monday', style: TextStyle(fontWeight: FontWeight.w700)),
                      onChanged: (v) async {
                        if (mounted) setState(() => monday = v);
                        await AppPreferences.setWeekStartsMonday(v);
                      },
                    ),
                    const Divider(height: 16),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: showWorkspace,
                      title: const Text('Home quick-stat pills', style: TextStyle(fontWeight: FontWeight.w700)),
                      onChanged: (v) async {
                        if (mounted) setState(() => showWorkspace = v);
                        await AppPreferences.setDashboardSection('workspace', v);
                      },
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: showCalendar,
                      title: const Text('Home calendar', style: TextStyle(fontWeight: FontWeight.w700)),
                      onChanged: (v) async {
                        if (mounted) setState(() => showCalendar = v);
                        await AppPreferences.setDashboardSection('calendar', v);
                      },
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: showComingUp,
                      title: const Text('Home upcoming list', style: TextStyle(fontWeight: FontWeight.w700)),
                      onChanged: (v) async {
                        if (mounted) setState(() => showComingUp = v);
                        await AppPreferences.setDashboardSection('coming_up', v);
                      },
                    ),
                    const Divider(height: 18),
                    Text('Default task duration', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: mutedText)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final m in const [15, 25, 30, 45, 60])
                          ChoiceChip(
                            label: Text('${m}m'),
                            selected: defaultMinutes == m,
                            onSelected: (_) async {
                              await AppPreferences.setDefaultTaskMinutes(m);
                              if (mounted) setState(() => defaultMinutes = m);
                            },
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            _sectionLabel('ALERTS & ALARMS'),
            Card(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: reminders,
                      title: const Text('Pre-task notifications', style: TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text('Heads-up alert before scheduled time', style: TextStyle(color: mutedText, fontSize: 12)),
                      onChanged: (v) async {
                        if (mounted) setState(() => reminders = v);
                        await AppPreferences.setRemindersEnabled(v);
                        await NotificationService.instance.syncForCurrentUser();
                      },
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final m in AppPreferences.availablePreMinutes)
                          FilterChip(
                            label: Text(AppPreferences.formatOffsetLabel(m).replaceFirst(' before', '')),
                            selected: preMinutes.contains(m),
                            onSelected: (v) async {
                              final next = {...preMinutes};
                              if (v) { next.add(m); } else { next.remove(m); }
                              if (next.isEmpty) next.add(15);
                              await AppPreferences.setPreReminderMinutes(next);
                              if (mounted) setState(() => preMinutes = next);
                              await NotificationService.instance.syncForCurrentUser();
                            },
                          ),
                      ],
                    ),
                    const Divider(height: 20),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: alarms,
                      title: const Text('Exact-time alarms', style: TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text('Allow alarms on items where “Set alarm” is ticked', style: TextStyle(color: mutedText, fontSize: 12)),
                      onChanged: (v) async {
                        if (mounted) setState(() => alarms = v);
                        await AppPreferences.setAlarmEnabled(v);
                        await NotificationService.instance.syncForCurrentUser();
                      },
                    ),
                  ],
                ),
              ),
            ),
            _sectionLabel('DATA & SYNC'),
            Card(
              child: Column(
                children: [
                  _iconTile(
                    icon: Icons.category_outlined,
                    color: accent,
                    title: 'Categories',
                    subtitle: 'Color-code areas of work and life',
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SubjectManagerPage())),
                  ),
                  Divider(height: 1, indent: 68, color: outlineColor),
                  _iconTile(
                    icon: Icons.sync_rounded,
                    color: mint,
                    title: 'Sync & conflicts',
                    subtitle: '$pending pending • $conflicts conflicts',
                    trailing: syncing ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : conflicts > 0 ? TextButton(onPressed: _reviewConflicts, child: Text('Review $conflicts')) : Icon(Icons.sync_rounded, color: mint),
                    onTap: conflicts > 0 ? _reviewConflicts : _sync,
                  ),
                  Divider(height: 1, indent: 68, color: outlineColor),
                  _iconTile(
                    icon: Icons.ios_share_rounded,
                    color: orange,
                    title: 'Export backup',
                    subtitle: 'Share a JSON copy of your data',
                    trailing: exporting ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : null,
                    onTap: exporting ? null : _export,
                  ),
                  Divider(height: 1, indent: 68, color: outlineColor),
                  _iconTile(
                    icon: Icons.restore_rounded,
                    color: accent,
                    title: 'Restore backup',
                    subtitle: 'Merge a DayFlow JSON backup',
                    onTap: _restore,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Card(
              child: _iconTile(
                icon: Icons.delete_forever_outlined,
                color: dangerColor,
                title: 'Delete planner data',
                titleColor: dangerColor,
                subtitle: 'Remove all planner records (account remains)',
                onTap: _deletePlannerData,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 12, 6, 4),
              child: Text('Backups may contain private information. Offline edits stay on this device until synced.', style: TextStyle(fontSize: 11.5, color: subtleText, height: 1.4)),
            ),
          ],
        ),
      );
}

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title, subtitle;
  const EmptyState({super.key, required this.icon, required this.title, required this.subtitle});
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(22),
                decoration: BoxDecoration(color: accent.withValues(alpha: .10), borderRadius: BorderRadius.circular(26), border: Border.all(color: accent.withValues(alpha: .18))),
                child: Icon(icon, size: 36, color: accent),
              ),
              const SizedBox(height: 18),
              Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900), textAlign: TextAlign.center),
              const SizedBox(height: 7),
              Text(subtitle, style: TextStyle(color: mutedText, height: 1.4), textAlign: TextAlign.center),
            ],
          ),
        ),
      );
}

Future<bool?> showDayFlowConfirmSheet(
  BuildContext context, {
  required IconData icon,
  required String title,
  required String message,
  String? subtitle,
  String cancelLabel = 'Cancel',
  required String confirmLabel,
  bool destructive = false,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    sheetAnimationStyle: DayFlowMotion.sheetAnimation(context),
    showDragHandle: true,
    backgroundColor: Theme.of(context).scaffoldBackgroundColor,
    builder: (ctx) {
      final badgeColor = destructive ? dangerColor : accent;
      final btnFg = destructive ? onDanger : onAccent;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: badgeColor.withValues(alpha: .15),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(icon, color: badgeColor, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
                        if (subtitle != null && subtitle.isNotEmpty)
                          Text(subtitle, style: TextStyle(fontSize: 12.5, color: mutedText)),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: panel2,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: outlineColor),
                ),
                child: Text(message, style: TextStyle(fontSize: 13.5, height: 1.45, color: foreground.withValues(alpha: .88))),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      ),
                      child: Text(cancelLabel, style: const TextStyle(fontWeight: FontWeight.w800)),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      style: FilledButton.styleFrom(
                        backgroundColor: badgeColor,
                        foregroundColor: btnFg,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      ),
                      child: Text(confirmLabel, style: const TextStyle(fontWeight: FontWeight.w900)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}

class DayFlowSheetAction {
  final IconData icon;
  final String label;
  final String subtitle;
  final Color color;
  final VoidCallback onTap;
  const DayFlowSheetAction({
    required this.icon,
    required this.label,
    required this.subtitle,
    required this.color,
    required this.onTap,
  });
}

Future<void> showDayFlowItemActionsSheet(
  BuildContext context, {
  required String title,
  required String subtitle,
  required Color accentColor,
  required IconData icon,
  required List<DayFlowSheetAction> actions,
  required VoidCallback onDelete,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    sheetAnimationStyle: DayFlowMotion.sheetAnimation(context),
    showDragHandle: true,
    backgroundColor: Theme.of(context).scaffoldBackgroundColor,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(color: accentColor.withValues(alpha: .15), borderRadius: BorderRadius.circular(13)),
                  child: Icon(icon, color: accentColor, size: 21),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
                      Text(subtitle, style: TextStyle(fontSize: 12.5, color: mutedText)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Container(
              decoration: BoxDecoration(
                color: panel2,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: outlineColor),
              ),
              child: Column(
                children: [
                  for (var i = 0; i < actions.length; i++) ...[
                    if (i > 0) Divider(height: 1, indent: 66, color: outlineColor),
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                      leading: Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(color: actions[i].color.withValues(alpha: .14), borderRadius: BorderRadius.circular(12)),
                        child: Icon(actions[i].icon, color: actions[i].color, size: 19),
                      ),
                      title: Text(actions[i].label, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5)),
                      subtitle: Text(actions[i].subtitle, style: TextStyle(fontSize: 12, color: mutedText)),
                      trailing: Icon(Icons.chevron_right_rounded, size: 20, color: subtleText),
                      onTap: () {
                        Navigator.pop(ctx);
                        actions[i].onTap();
                      },
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            Container(
              decoration: BoxDecoration(
                color: panel2,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: dangerColor.withValues(alpha: .25)),
              ),
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                leading: Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(color: dangerColor.withValues(alpha: .14), borderRadius: BorderRadius.circular(12)),
                  child: Icon(Icons.delete_outline_rounded, color: dangerColor, size: 19),
                ),
                title: Text('Delete', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5, color: dangerColor)),
                subtitle: Text('Remove this item', style: TextStyle(fontSize: 12, color: mutedText)),
                trailing: Icon(Icons.chevron_right_rounded, size: 20, color: dangerColor.withValues(alpha: .5)),
                onTap: () {
                  Navigator.pop(ctx);
                  onDelete();
                },
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _QuickTaskSheet extends StatefulWidget {
  const _QuickTaskSheet();

  @override
  State<_QuickTaskSheet> createState() => _QuickTaskSheetState();
}

class _QuickTaskSheetState extends State<_QuickTaskSheet> {
  final _input = TextEditingController();

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _submit() => Navigator.pop(context, _input.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, MediaQuery.of(context).viewInsets.bottom + 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: mint.withValues(alpha: .15), borderRadius: BorderRadius.circular(14)),
                child: Icon(Icons.bolt_rounded, color: mint, size: 24),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Quick Task', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
                    Text('Type naturally with a time or priority', style: TextStyle(fontSize: 12.5, color: mutedText)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
            decoration: BoxDecoration(
              color: panel2,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: outlineColor),
            ),
            child: TextField(
              controller: _input,
              autofocus: true,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submit(),
              decoration: const InputDecoration(
                hintText: 'e.g. Call tomorrow at 3 PM, urgent',
                prefixIcon: Icon(Icons.edit_note_rounded, size: 22),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final hint in const ['today at 6 PM', 'tomorrow at 10 AM', 'urgent'])
                ActionChip(
                  label: Text('+ $hint', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                  onPressed: () {
                    final cur = _input.text.trim();
                    _input.text = cur.isEmpty ? hint : '$cur $hint';
                    _input.selection = TextSelection.collapsed(offset: _input.text.length);
                  },
                ),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(context),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                  child: const Text('Cancel', style: TextStyle(fontWeight: FontWeight.w800)),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: FilledButton(
                  onPressed: _submit,
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                  child: const Text('Create Task', style: TextStyle(fontWeight: FontWeight.w900)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CategoryEditorSheet extends StatefulWidget {
  final Map<String, dynamic>? existing;
  final List<int> colors;
  const _CategoryEditorSheet({required this.existing, required this.colors});

  @override
  State<_CategoryEditorSheet> createState() => _CategoryEditorSheetState();
}

class _CategoryEditorSheetState extends State<_CategoryEditorSheet> {
  late final TextEditingController _name;
  late final TextEditingController _semester;
  late int _color;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: '${widget.existing?['name'] ?? ''}');
    _semester = TextEditingController(text: '${widget.existing?['semester'] ?? ''}');
    _color = (widget.existing?['color_value'] as num?)?.toInt() ?? widget.colors.first;
  }

  @override
  void dispose() {
    _name.dispose();
    _semester.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final activeColor = Color(_color);
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, MediaQuery.of(context).viewInsets.bottom + 24),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(color: activeColor.withValues(alpha: .18), borderRadius: BorderRadius.circular(14)),
                  child: Icon(Icons.category_rounded, color: activeColor, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(widget.existing == null ? 'New Category' : 'Edit Category', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
                      Text('Organize tasks, deadlines, and focus sessions', style: TextStyle(fontSize: 12.5, color: mutedText)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: panel2,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: outlineColor),
              ),
              child: Column(
                children: [
                  TextField(
                    controller: _name,
                    autofocus: widget.existing == null,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      labelText: 'Category name *',
                      hintText: 'e.g. Work, Personal, Health',
                      prefixIcon: Icon(Icons.label_outline_rounded, size: 20),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _semester,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      labelText: 'Group / term (optional)',
                      hintText: 'e.g. Q4, Team, Fall',
                      prefixIcon: Icon(Icons.folder_open_rounded, size: 20),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Text('ACCENT COLOR', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: .8, color: mutedText)),
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final c in widget.colors)
                  InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: () => setState(() => _color = c),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: Color(c),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: _color == c ? foreground : Colors.transparent,
                          width: _color == c ? 3 : 0,
                        ),
                      ),
                      child: _color == c ? Icon(Icons.check_rounded, size: 18, color: onColor(Color(c))) : null,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 22),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(context),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    ),
                    child: const Text('Cancel', style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: FilledButton(
                    onPressed: () => Navigator.pop(context, {
                      'name': _name.text.trim(),
                      'semester': _semester.text.trim(),
                      'color_value': _color,
                    }),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    ),
                    child: Text(widget.existing == null ? 'Add Category' : 'Save Changes', style: const TextStyle(fontWeight: FontWeight.w900)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _RestoreBackupSheet extends StatefulWidget {
  const _RestoreBackupSheet();

  @override
  State<_RestoreBackupSheet> createState() => _RestoreBackupSheetState();
}

class _RestoreBackupSheetState extends State<_RestoreBackupSheet> {
  final _input = TextEditingController();
  List<File> _savedBackups = <File>[];

  @override
  void initState() {
    super.initState();
    _loadSavedBackups();
  }

  Future<void> _loadSavedBackups() async {
    try {
      final dir = Directory('${Directory.systemTemp.path}/dayflow_backups');
      if (!await dir.exists()) return;
      final files = dir.listSync().whereType<File>().where((f) => f.path.endsWith('.json')).toList()
        ..sort((a, b) => b.statSync().modified.compareTo(a.statSync().modified));
      if (mounted) setState(() => _savedBackups = files.take(5).toList());
    } catch (_) {}
  }

  Future<void> _pasteClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isNotEmpty && mounted) {
      setState(() => _input.text = text);
    }
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, MediaQuery.of(context).viewInsets.bottom + 24),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(color: accent.withValues(alpha: .15), borderRadius: BorderRadius.circular(14)),
                  child: Icon(Icons.restore_rounded, color: accent, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Restore Backup', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
                      Text('Paste your exported DayFlow JSON backup', style: TextStyle(fontSize: 12.5, color: mutedText)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ActionChip(
                  avatar: Icon(Icons.content_paste_rounded, size: 16, color: accent),
                  label: const Text('Paste from clipboard', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
                  onPressed: _pasteClipboard,
                ),
                for (final f in _savedBackups.take(2))
                  ActionChip(
                    avatar: Icon(Icons.description_outlined, size: 16, color: mint),
                    label: Text(
                      f.path.split(Platform.pathSeparator).last.replaceFirst('dayflow_backup_', '').replaceFirst('.json', ''),
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                    ),
                    onPressed: () async {
                      final content = await f.readAsString();
                      if (mounted) setState(() => _input.text = content);
                    },
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: panel2,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: outlineColor),
              ),
              child: TextField(
                controller: _input,
                maxLines: 7,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
                decoration: const InputDecoration(
                  hintText: 'Paste your Day Flow JSON backup here, or tap a quick option above…',
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(context),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    ),
                    child: const Text('Cancel', style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: FilledButton(
                    onPressed: () => Navigator.pop(context, _input.text),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    ),
                    child: const Text('Continue', style: TextStyle(fontWeight: FontWeight.w900)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}


class ProfileRepository {
  static String _cacheKey(String uid) => 'dayflow_profile_cache_$uid';
  static String _dirtyKey(String uid) => 'dayflow_profile_dirty_$uid';

  static Future<Map<String, dynamic>?> fetchProfile(String uid) async {
    final prefs = await SharedPreferences.getInstance();
    Map<String, dynamic>? cached;
    final raw = prefs.getString(_cacheKey(uid));
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) cached = Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    if (DayFlowConnectivity.shouldSkipNetwork) return cached;
    try {
      final remote = await supabase
          .from('profiles')
          .select()
          .eq('id', uid)
          .maybeSingle()
          .timeout(const Duration(seconds: 4));
      DayFlowConnectivity.markOnline();
      if (remote != null) {
        final map = Map<String, dynamic>.from(remote);
        // If local offline edits are pending, preserve them until flushed
        if (prefs.getBool(_dirtyKey(uid)) == true && cached != null) {
          return cached;
        }
        await prefs.setString(_cacheKey(uid), jsonEncode(map));
        return map;
      }
      return cached;
    } catch (_) {
      DayFlowConnectivity.markOffline();
      return cached;
    }
  }

  static Future<bool> saveProfile(String uid, Map<String, dynamic> row) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_cacheKey(uid), jsonEncode(row));
    await prefs.setBool(_dirtyKey(uid), true);
    if (DayFlowConnectivity.shouldSkipNetwork) return false;
    try {
      await supabase.from('profiles').upsert(row).timeout(const Duration(seconds: 4));
      await prefs.setBool(_dirtyKey(uid), false);
      DayFlowConnectivity.markOnline();
      return true;
    } catch (_) {
      DayFlowConnectivity.markOffline();
      return false;
    }
  }

  static Future<bool> hasPendingProfile() async {
    final uid = currentUid();
    if (uid == null) return false;
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_dirtyKey(uid)) == true;
  }

  static Future<void> flushPending() async {
    final uid = currentUid();
    if (uid == null || DayFlowConnectivity.shouldSkipNetwork) return;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_dirtyKey(uid)) != true) return;
    final raw = prefs.getString(_cacheKey(uid));
    if (raw == null || raw.isEmpty) return;
    try {
      final row = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      await supabase.from('profiles').upsert(row).timeout(const Duration(seconds: 4));
      await prefs.setBool(_dirtyKey(uid), false);
      DayFlowConnectivity.markOnline();
    } catch (_) {
      DayFlowConnectivity.markOffline();
    }
  }
}
