import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config.dart';
import 'data.dart';
import 'ui.dart';

/// Live updates + alerts.
/// - Screens refresh by themselves when anything changes (App.changes).
/// - A new message (day closed, Short/Excess/Matched, stock count sent) shows a
///   notification on the phone and a message bar on the computer.
class Live {
  static RealtimeChannel? _chan;
  static Timer? _timer;
  static final _plugin = FlutterLocalNotificationsPlugin();
  static bool _ready = false, _tried = false;
  static int _nextId = 1;

  static bool get notifySupported => !kIsWeb && Platform.isAndroid;

  static Future<bool> initNotifications({bool ask = false}) async {
    if (!notifySupported) return false;
    if (!_tried) {
      _tried = true;
      try {
        await _plugin.initialize(const InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')));
        _ready = true;
      } catch (e) {
        debugPrint('Notifications could not start: $e');
      }
    }
    if (_ready && ask) {
      final a = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      final ok = await a?.requestNotificationsPermission();
      return ok ?? true;
    }
    return _ready;
  }

  static Future<void> _show(String title, String body) async {
    final alarm = RegExp('short|excess', caseSensitive: false).hasMatch(body);
    toast('$title: $body', ms: 4500);
    try {
      HapticFeedback.heavyImpact();
      SystemSound.play(SystemSoundType.alert);
    } catch (_) {}
    if (!_ready) return;
    try {
      await _plugin.show(
        _nextId++,
        title,
        body,
        NotificationDetails(
          android: AndroidNotificationDetails(
            alarm ? 'dayclose_alarm' : 'dayclose',
            alarm ? 'Short / Excess' : 'Day close',
            channelDescription: 'Day close results and messages',
            importance: alarm ? Importance.max : Importance.high,
            priority: Priority.high,
            ongoing: false,
            autoCancel: true,
            playSound: true,
            enableVibration: true,
          ),
        ),
      );
    } catch (_) {}
  }

  static void start() {
    stop();
    final staff = App.role == 'staff';
    final myOutlet = App.myOutlet;
    PostgresChangeFilter? f() =>
        staff && myOutlet != null ? PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'outlet_id', value: myOutlet) : null;

    _chan = supabase.channel('dayclose-plus-live')
      ..onPostgresChanges(
        event: PostgresChangeEvent.insert,
        schema: 'public',
        table: 'messages',
        filter: f(),
        callback: (p) {
          final m = p.newRecord;
          if (m['from_user'] != App.user?.id) {
            final o = App.outletName(m['outlet_id'] as String?);
            _show(o.isEmpty ? appName : '$appName · $o', '${m['body'] ?? ''}');
          }
          _bump();
        },
      )
      ..onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'days', filter: f(), callback: (_) => _bump())
      ..onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'entries', filter: f(), callback: (_) => _bump())
      ..subscribe();
    // backup: check every 30 seconds and send entries kept on the phone
    _timer = Timer.periodic(const Duration(seconds: 30), (_) async {
      final sent = await Outbox.flush();
      if (sent > 0) {
        toast('Pending entries sent ✓');
        _bump();
      }
    });
  }

  static Timer? _deb;
  static void _bump() {
    _deb?.cancel();
    _deb = Timer(const Duration(milliseconds: 400), () => App.changes.value++);
  }

  static void stop() {
    _timer?.cancel();
    _timer = null;
    if (_chan != null) {
      supabase.removeChannel(_chan!);
      _chan = null;
    }
  }
}

/// "Turn on alerts" button.
Future<void> turnOnAlerts() async {
  if (!Live.notifySupported) {
    toast('On this computer alerts show as a message bar while $appName is open.', ms: 4000);
    return;
  }
  final ok = await Live.initNotifications(ask: true);
  toast(ok ? 'Alerts on ✓ — while $appName is open or in the background · अलर्ट चालू' : 'Alerts blocked — allow notifications for $appName in phone settings',
      ms: 4000);
}
