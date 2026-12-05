// Lokala notiser och larm. Larmet schemaläggs i mottagarens egen telefon
// när tillfället startar, så att det går även utan nät och även om den som
// är ute har död telefon.
import 'dart:typed_data';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;
import 'store.dart';
import 'strings.dart';

/// Larmet upprepas var 10:e minut i 3 timmar, tills någon reagerar.
const alarmRepeatMinutes = 10;
const alarmRepeats = 18;
/// Påminnelse till den som är ute, före senaste incheckningstid.
const selfReminderMinutes = 15;

// Android-flaggan FLAG_INSISTENT: ljudet går om och om igen tills notisen öppnas.
const _flagInsistent = 4;

class Alarms {
  static final plugin = FlutterLocalNotificationsPlugin();
  static bool _ready = false;
  static const subNotifId = 900;

  static AndroidFlutterLocalNotificationsPlugin? get _android =>
      plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();

  static IOSFlutterLocalNotificationsPlugin? get _ios =>
      plugin.resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin>();

  static Future<void> init({
    DidReceiveNotificationResponseCallback? onTap,
  }) async {
    if (_ready && onTap == null) return;
    await plugin.initialize(
      settings: const InitializationSettings(
          android: AndroidInitializationSettings('ic_stat_once'),
          // På iPhone frågar vi om tillstånd först vid ihopkopplingen.
          iOS: DarwinInitializationSettings(
              requestAlertPermission: false,
              requestBadgePermission: false,
              requestSoundPermission: false)),
      onDidReceiveNotificationResponse: onTap,
    );
    _ready = true;
  }

  /// Stabilt id per koppling (String.hashCode är inte stabilt mellan körningar).
  static int baseId(String pairId) {
    var h = 0x811c9dc5;
    for (final c in pairId.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xFFFFFFFF;
    }
    return (h % 20000) * 100 + 1000; // plats för 100 id per koppling
  }

  static AndroidNotificationDetails _alarmDetails() => AndroidNotificationDetails(
        'once_alarm_v1',
        tr('channel_alarm'),
        importance: Importance.max,
        priority: Priority.max,
        category: AndroidNotificationCategory.alarm,
        fullScreenIntent: true,
        // Spelas via larmljudet, som hörs även när telefonen står på ljudlöst.
        audioAttributesUsage: AudioAttributesUsage.alarm,
        sound: const UriAndroidNotificationSound(
            'content://settings/system/alarm_alert'),
        additionalFlags: Int32List.fromList([_flagInsistent]),
        vibrationPattern: Int64List.fromList([0, 800, 400, 800, 400, 800]),
        ongoing: true,
        autoCancel: false,
        visibility: NotificationVisibility.public,
      );

  // iPhone: larmet är tidskänsligt och kommer fram även när Fokus är på.
  // (Att ringa genom ljudlöst läge kräver Apples särskilda tillstånd för
  // kritiska varningar, som vi inte har.)
  static NotificationDetails _alarmNd() => NotificationDetails(
        android: _alarmDetails(),
        iOS: const DarwinNotificationDetails(
          presentAlert: true,
          presentBanner: true,
          presentList: true,
          presentSound: true,
          interruptionLevel: InterruptionLevel.timeSensitive,
        ),
      );

  static NotificationDetails _infoNd() => NotificationDetails(
        android: _infoDetails(),
        iOS: const DarwinNotificationDetails(
          presentAlert: true,
          presentBanner: true,
          presentList: true,
          presentSound: true,
        ),
      );

  static AndroidNotificationDetails _infoDetails() => AndroidNotificationDetails(
        'once_info',
        tr('channel_info'),
        importance: Importance.high,
        priority: Priority.high,
      );

  static Future<AndroidScheduleMode> _mode() async {
    final exact = await _android?.canScheduleExactNotifications() ?? false;
    // alarmClock = som en väckarklocka: exakt tid, även i viloläge.
    return exact ? AndroidScheduleMode.alarmClock : AndroidScheduleMode.inexactAllowWhileIdle;
  }

  static Future<void> showInfo(int id, String title, String body,
      {String? payload}) async {
    await init();
    await plugin.show(
        id: id,
        title: title,
        body: body,
        payload: payload,
        notificationDetails: _infoNd());
  }

  /// Mottagaren: schemalägg larmet (med upprepningar) för ett tillfälle.
  static Future<void> scheduleAlarm(Session s) async {
    await init();
    await cancelAlarm(s.pairId);
    final mode = await _mode();
    final base = baseId(s.pairId);
    final now = DateTime.now().millisecondsSinceEpoch;
    Future<void> at(int id, int when) => plugin.zonedSchedule(
          id: id,
          scheduledDate: tz.TZDateTime.fromMillisecondsSinceEpoch(tz.UTC, when),
          title: tr('alarm_title', {'name': s.name}),
          body: tr('alarm_body', {'name': s.name}),
          payload: 'alarm|${s.pairId}',
          notificationDetails: _alarmNd(),
          androidScheduleMode: mode,
        );
    // Har tiden redan passerat (t.ex. push kom sent): larma direkt.
    if (s.deadline <= now) await at(base, now + 2000);
    for (var k = 0; k < alarmRepeats; k++) {
      final when = s.deadline + k * alarmRepeatMinutes * 60000;
      if (when > now) await at(base + k, when);
    }
  }

  /// Tysta larm som redan har gått, men låt kommande upprepningar ligga kvar.
  static Future<void> silenceRinging(Session s) async {
    await init();
    final base = baseId(s.pairId);
    final now = DateTime.now().millisecondsSinceEpoch;
    for (var k = 0; k < alarmRepeats; k++) {
      if (s.deadline + k * alarmRepeatMinutes * 60000 <= now) {
        await plugin.cancel(id: base + k);
      }
    }
  }

  static Future<void> cancelAlarm(String pairId) async {
    await init();
    final base = baseId(pairId);
    for (var k = 0; k < alarmRepeats; k++) {
      await plugin.cancel(id: base + k);
    }
  }

  /// Den som är ute: påminnelse en kvart före och vid senaste incheckningstid.
  static Future<void> scheduleSelfReminders(Session s) async {
    await init();
    await cancelSelfReminders(s.pairId);
    final mode = await _mode();
    final base = baseId(s.pairId);
    final now = DateTime.now().millisecondsSinceEpoch;
    final before = s.deadline - selfReminderMinutes * 60000;
    final args = {'time': fmtTime(s.deadline), 'name': s.name};
    if (before > now) {
      await plugin.zonedSchedule(
        id: base + 90,
        scheduledDate: tz.TZDateTime.fromMillisecondsSinceEpoch(tz.UTC, before),
        title: tr('self_remind_title'),
        body: tr('self_remind_body', args),
        payload: 'self|${s.pairId}',
        notificationDetails: _infoNd(),
        androidScheduleMode: mode,
      );
    }
    if (s.deadline > now) {
      await plugin.zonedSchedule(
        id: base + 91,
        scheduledDate: tz.TZDateTime.fromMillisecondsSinceEpoch(tz.UTC, s.deadline),
        title: tr('self_due_title'),
        body: tr('self_due_body', args),
        payload: 'self|${s.pairId}',
        notificationDetails: _infoNd(),
        androidScheduleMode: mode,
      );
    }
  }

  static Future<void> cancelSelfReminders(String pairId) async {
    await init();
    final base = baseId(pairId);
    await plugin.cancel(id: base + 90);
    await plugin.cancel(id: base + 91);
  }

  /// Är allt som behövs för larmet tillåtet?
  static Future<bool> permissionsOk() async {
    final i = _ios;
    if (i != null) return (await i.checkPermissions())?.isEnabled ?? false;
    final a = _android;
    if (a == null) return true;
    final notif = await a.areNotificationsEnabled() ?? false;
    final exact = await a.canScheduleExactNotifications() ?? false;
    return notif && exact;
  }

  /// Be om tillstånden (görs vid ihopkopplingen).
  static Future<void> requestPermissions() async {
    final i = _ios;
    if (i != null) {
      await i.requestPermissions(alert: true, sound: true, badge: true);
      return;
    }
    final a = _android;
    if (a == null) return;
    await a.requestNotificationsPermission();
    if (!(await a.canScheduleExactNotifications() ?? false)) {
      await a.requestExactAlarmsPermission();
    }
    await a.requestFullScreenIntentPermission();
  }
}
