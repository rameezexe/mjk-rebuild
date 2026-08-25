import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// The 2 pm reminder the NGO asked for.
///
/// A courier's collected count and submitted count differing means samples are
/// still in their bag rather than at a lab. At 2 pm that is worth interrupting
/// them over: a specimen that misses the lab's cut-off waits until tomorrow,
/// and TB diagnosis is already slow enough.
///
/// This is a *local* notification, scheduled on the phone, not a push from the
/// server. That is deliberate. The pending count only changes when this courier
/// records a collection or a handover — both of which happen in this app — so
/// the phone always knows the true number without asking anyone. It also means
/// the reminder still fires with no signal, which is the case in exactly the
/// areas where a courier is most likely to be running late.
class Reminders {
  Reminders._();

  static final _plugin = FlutterLocalNotificationsPlugin();

  /// Fixed id: scheduling again replaces the pending reminder rather than
  /// stacking a second one on top of it.
  static const _pendingSamplesId = 2001;

  static const _channel = AndroidNotificationChannel(
    'pending_samples',
    'Samples not yet at the lab',
    description:
        'A daily 2 pm reminder when collected samples have not been handed '
        'over to a lab.',
    importance: Importance.high,
  );

  static bool _ready = false;

  /// Prepares the plugin and the timezone database. Safe to call more than once.
  static Future<void> init() async {
    if (_ready || kIsWeb) return;

    tzdata.initializeTimeZones();
    // 2 pm has to mean 2 pm where the courier is standing, so the schedule is
    // built in the phone's own zone rather than UTC.
    final zone = await FlutterTimezone.getLocalTimezone();
    tz.setLocalLocation(tz.getLocation(zone.identifier));

    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: DarwinInitializationSettings(),
      ),
    );

    await _plugin
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(_channel);

    _ready = true;
  }

  /// Asks for the notification permission Android 13+ requires. Returns false
  /// if the courier said no — the app carries on either way, a reminder is not
  /// worth blocking a run over.
  static Future<bool> requestPermission() async {
    if (kIsWeb) return false;
    await init();
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (android != null) {
      final granted = await android.requestNotificationsPermission() ?? false;
      // Only worth asking about exact timing once they have agreed to
      // notifications at all — two system dialogs back to back reads as
      // nagging, and the second one is meaningless if the first was refused.
      if (granted && !(await android.canScheduleExactNotifications() ?? false)) {
        await android.requestExactAlarmsPermission();
      }
      return granted;
    }
    final ios = _plugin.resolvePlatformSpecificImplementation<
        IOSFlutterLocalNotificationsPlugin>();
    return await ios?.requestPermissions(alert: true, badge: true, sound: true) ??
        false;
  }

  /// Called after every queue refresh: books today's reminder when samples are
  /// outstanding, and withdraws it the moment the last one reaches a lab.
  static Future<void> syncPendingSamples(int pending) async {
    if (kIsWeb) return;
    try {
      await init();
      if (pending <= 0) {
        await _plugin.cancel(id: _pendingSamplesId);
        return;
      }

      final at = _next2pm();
      await _plugin.zonedSchedule(
        id: _pendingSamplesId,
        title: pending == 1
            ? '1 sample not yet at the lab'
            : '$pending samples not yet at the lab',
        body: pending == 1
            ? 'You collected it but have not handed it over yet.'
            : 'You collected them but have not handed them over yet.',
        scheduledDate: at,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            _channel.id,
            _channel.name,
            channelDescription: _channel.description,
            importance: Importance.high,
            priority: Priority.high,
            category: AndroidNotificationCategory.reminder,
          ),
          iOS: const DarwinNotificationDetails(),
        ),
        androidScheduleMode: await _scheduleMode(),
      );
    } catch (e) {
      // A reminder failing to schedule must never break the home screen.
      debugPrint('Reminder scheduling failed: $e');
    }
  }

  /// Exact if Android will allow it, inexact if not.
  ///
  /// An inexact alarm is given an hour-wide delivery window, so a "2 pm"
  /// reminder can arrive at 2:50 — late enough to be useless for catching a
  /// lab's afternoon cut-off. Exact delivery needs SCHEDULE_EXACT_ALARM, which
  /// Android 14 makes the user grant by hand, so we ask; if they decline, an
  /// inexact reminder is still far better than none.
  static Future<AndroidScheduleMode> _scheduleMode() async {
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (android == null) return AndroidScheduleMode.exactAllowWhileIdle;
    final allowed = await android.canScheduleExactNotifications() ?? false;
    return allowed
        ? AndroidScheduleMode.exactAllowWhileIdle
        : AndroidScheduleMode.inexactAllowWhileIdle;
  }

  /// Clears everything — used on sign-out, so the next courier to use this
  /// handset does not inherit the last one's reminders.
  static Future<void> cancelAll() async {
    if (kIsWeb) return;
    try {
      await init();
      await _plugin.cancelAll();
    } catch (_) {
      // Nothing scheduled, or no plugin. Either way there is nothing to clear.
    }
  }

  /// Today at 14:00 if that is still ahead, otherwise tomorrow at 14:00.
  ///
  /// Not a daily repeat: the count in the text would go stale, and a courier
  /// with an empty bag would still be nagged. Every refresh re-books the next
  /// one, so the reminder is only ever as old as the last time the app was open.
  static tz.TZDateTime _next2pm() {
    final now = tz.TZDateTime.now(tz.local);
    var at = tz.TZDateTime(tz.local, now.year, now.month, now.day, 14);
    if (!at.isAfter(now)) at = at.add(const Duration(days: 1));
    return at;
  }
}
