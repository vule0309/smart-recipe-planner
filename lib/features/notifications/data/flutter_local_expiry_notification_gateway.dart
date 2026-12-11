import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../domain/expiry_notification_gateway.dart';
import '../domain/expiry_notification_planner.dart';

/// Android/OS local notification gateway powered by `flutter_local_notifications`.
class FlutterLocalExpiryNotificationGateway
    implements ExpiryNotificationGateway {
  FlutterLocalExpiryNotificationGateway({
    FlutterLocalNotificationsPlugin? plugin,
  }) : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  static const String _channelId = 'pantry_expiry_reminders';
  static const String _channelName = 'Nhắc hạn nguyên liệu';
  static const String _channelDescription =
      'Thông báo khi nguyên liệu trong kho sắp đến hạn sử dụng.';

  final FlutterLocalNotificationsPlugin _plugin;
  bool _initialized = false;
  bool _tzInitialized = false;

  bool get _isSupportedPlatform =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<bool> _ensureInitialized() async {
    if (!_isSupportedPlatform) return false;
    if (_initialized) return true;

    try {
      if (!_tzInitialized) {
        tz_data.initializeTimeZones();
        _tzInitialized = true;
      }
      const settings = InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      );
      await _plugin.initialize(settings: settings);
      _initialized = true;
      return true;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<NotificationPermissionStatus> checkPermission() async {
    final ready = await _ensureInitialized();
    if (!ready) return NotificationPermissionStatus.unsupported;

    try {
      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      if (android == null) return NotificationPermissionStatus.unsupported;
      final enabled = await android.areNotificationsEnabled();
      return enabled == true
          ? NotificationPermissionStatus.granted
          : NotificationPermissionStatus.denied;
    } on MissingPluginException {
      return NotificationPermissionStatus.unsupported;
    } catch (_) {
      return NotificationPermissionStatus.denied;
    }
  }

  @override
  Future<NotificationPermissionStatus> requestPermission() async {
    final ready = await _ensureInitialized();
    if (!ready) return NotificationPermissionStatus.unsupported;

    try {
      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      if (android == null) return NotificationPermissionStatus.unsupported;
      final granted = await android.requestNotificationsPermission();
      if (granted == true) {
        return NotificationPermissionStatus.granted;
      }
      final enabled = await android.areNotificationsEnabled();
      return enabled == true
          ? NotificationPermissionStatus.granted
          : NotificationPermissionStatus.denied;
    } on MissingPluginException {
      return NotificationPermissionStatus.unsupported;
    } catch (_) {
      return NotificationPermissionStatus.denied;
    }
  }

  @override
  Future<void> syncScheduledNotifications(
    List<ScheduledExpiryNotification> desired,
  ) async {
    final status = await checkPermission();
    if (status == NotificationPermissionStatus.unsupported) return;
    if (status == NotificationPermissionStatus.denied) {
      await cancelAll();
      return;
    }

    try {
      final desiredIds = desired.map((n) => n.notificationId).toSet();
      final pending = await _plugin.pendingNotificationRequests();
      for (final req in pending) {
        if (!desiredIds.contains(req.id)) {
          await _plugin.cancel(id: req.id);
        }
      }

      const androidDetails = AndroidNotificationDetails(
        _channelId,
        _channelName,
        channelDescription: _channelDescription,
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
      );
      const details = NotificationDetails(android: androidDetails);

      for (final item in desired) {
        final tzDate = tz.TZDateTime.from(item.scheduledLocal, tz.local);
        await _plugin.zonedSchedule(
          id: item.notificationId,
          title: item.title,
          body: item.body,
          scheduledDate: tzDate,
          notificationDetails: details,
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          payload: item.payload,
        );
      }
    } on MissingPluginException {
      // Ignore in test/unsupported environments.
    } catch (_) {
      // Never block pantry operations if OS notification scheduling fails.
    }
  }

  @override
  Future<void> cancelAll() async {
    final ready = await _ensureInitialized();
    if (!ready) return;
    try {
      await _plugin.cancelAll();
    } on MissingPluginException {
      // Ignore in test/unsupported environments.
    } catch (_) {
      // Ignore errors on cleanup.
    }
  }
}
