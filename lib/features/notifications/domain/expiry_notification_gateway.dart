import 'expiry_notification_planner.dart';

enum NotificationPermissionStatus { granted, denied, unsupported }

/// Pure-Dart gateway abstracting OS local notification scheduling.
abstract interface class ExpiryNotificationGateway {
  Future<NotificationPermissionStatus> checkPermission();

  Future<NotificationPermissionStatus> requestPermission();

  Future<void> syncScheduledNotifications(
    List<ScheduledExpiryNotification> desired,
  );

  Future<void> cancelAll();
}
