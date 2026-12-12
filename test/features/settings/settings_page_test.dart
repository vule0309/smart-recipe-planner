import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_recipe_planner/app/theme/app_theme.dart';
import 'package:smart_recipe_planner/app/theme/theme_mode_provider.dart';
import 'package:smart_recipe_planner/core/network/network_status_provider.dart';
import 'package:smart_recipe_planner/core/ownership/owner_context.dart';
import 'package:smart_recipe_planner/core/ownership/owner_context_notifier.dart';
import 'package:smart_recipe_planner/features/auth/domain/auth_session.dart';
import 'package:smart_recipe_planner/features/auth/presentation/auth_controller.dart';
import 'package:smart_recipe_planner/features/notifications/domain/expiry_notification_gateway.dart';
import 'package:smart_recipe_planner/features/notifications/presentation/expiry_notification_controller.dart';
import 'package:smart_recipe_planner/features/pantry/presentation/pantry_controller.dart';
import 'package:smart_recipe_planner/features/settings/presentation/settings_page.dart';
import 'package:smart_recipe_planner/features/sync/domain/sync_remote_gateway.dart';
import 'package:smart_recipe_planner/features/sync/presentation/sync_controller.dart';

class _TestOwnerNotifier extends OwnerContextNotifier {
  _TestOwnerNotifier(this._owner);
  final OwnerContext _owner;

  @override
  OwnerContext? build() => _owner;
}

class _TestSyncController extends SyncController {
  _TestSyncController(this._snapshot);
  final SyncStatusSnapshot _snapshot;
  int syncCalls = 0;

  @override
  SyncStatusSnapshot build() => _snapshot;

  @override
  Future<SyncStatusSnapshot> syncNow() async {
    syncCalls++;
    return _snapshot;
  }
}

class _TestExpiryNotificationController extends ExpiryNotificationController {
  _TestExpiryNotificationController(this._initial);
  final ExpiryNotificationState _initial;

  @override
  ExpiryNotificationState build() => _initial;

  @override
  Future<NotificationPermissionStatus> requestPermission() async {
    state = state.copyWith(
      permissionStatus: NotificationPermissionStatus.granted,
    );
    return NotificationPermissionStatus.granted;
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'renders user-friendly account, sync, notifications, theme, and quick guide on mobile dark mode',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final sync = _TestSyncController(
        SyncStatusSnapshot(
          runState: SyncRunState.idle,
          pendingCount: 0,
          unknownResultCount: 0,
          rejectedCount: 0,
          lastSyncedAtUtc: DateTime.now().toUtc(),
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authSessionProvider.overrideWith(
              (ref) => Stream.value(
                const AuthSession(userId: 'u-1', email: 'bepnha@example.com'),
              ),
            ),
            ownerContextProvider.overrideWith(
              () => _TestOwnerNotifier(
                OwnerContext.authenticated(ownerId: 'u-1'),
              ),
            ),
            networkStatusProvider.overrideWith((ref) => Stream.value(true)),
            syncControllerProvider.overrideWith(() => sync),
            expiryNotificationControllerProvider.overrideWith(
              () => _TestExpiryNotificationController(
                const ExpiryNotificationState(
                  permissionStatus: NotificationPermissionStatus.denied,
                  scheduledCount: 0,
                ),
              ),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            darkTheme: AppTheme.dark(),
            themeMode: ThemeMode.dark,
            home: const SettingsPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Account hero card
      expect(find.text('bepnha'), findsOneWidget);
      expect(find.text('Đã đăng nhập: bepnha@example.com'), findsOneWidget);
      expect(find.text('Đăng xuất'), findsOneWidget);
      expect(find.text('Đăng nhập'), findsNothing);

      // Theme switching works inside the appearance card
      await tester.tap(find.text('Sáng'));
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(SettingsPage)),
      );
      expect(container.read(themeModeProvider), ThemeMode.light);

      // Sync & network card
      expect(find.text('Đã kết nối mạng'), findsOneWidget);
      expect(find.text('Vừa xong'), findsOneWidget);
      await tester.ensureVisible(find.text('Đồng bộ ngay'));
      await tester.tap(find.text('Đồng bộ ngay'));
      await tester.pumpAndSettle();
      expect(sync.syncCalls, 1);
      expect(find.text('Đã đồng bộ dữ liệu với tài khoản.'), findsOneWidget);

      // Expiry notification switch & warning-day chips
      await tester.scrollUntilVisible(find.byType(Switch), 200);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
      expect(
        find.text('Đã bật thông báo nhắc hạn ra điện thoại.'),
        findsOneWidget,
      );

      await tester.ensureVisible(find.text('5 ngày'));
      await tester.tap(find.text('5 ngày'));
      await tester.pumpAndSettle();
      expect(container.read(expiryWarningDaysProvider), 5);

      // Quick guide sheet
      await tester.scrollUntilVisible(
        find.text('Hướng dẫn sử dụng nhanh'),
        200,
      );
      await tester.tap(find.text('Hướng dẫn sử dụng nhanh'));
      await tester.pumpAndSettle();
      expect(find.text('1. Quản lý kho nguyên liệu'), findsOneWidget);
      expect(find.text('4. Lên thực đơn & trừ kho'), findsOneWidget);

      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
      expect(find.text('1. Quản lý kho nguyên liệu'), findsNothing);
    },
  );

  testWidgets('disables manual sync button when offline', (tester) async {
    final sync = _TestSyncController(
      const SyncStatusSnapshot(
        runState: SyncRunState.idle,
        pendingCount: 0,
        unknownResultCount: 0,
        rejectedCount: 0,
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authSessionProvider.overrideWith(
            (ref) => Stream.value(
              const AuthSession(userId: 'u-1', email: 'offline@example.com'),
            ),
          ),
          ownerContextProvider.overrideWith(
            () =>
                _TestOwnerNotifier(OwnerContext.authenticated(ownerId: 'u-1')),
          ),
          networkStatusProvider.overrideWith((ref) => Stream.value(false)),
          syncControllerProvider.overrideWith(() => sync),
          expiryNotificationControllerProvider.overrideWith(
            () => _TestExpiryNotificationController(
              const ExpiryNotificationState(
                permissionStatus: NotificationPermissionStatus.granted,
                scheduledCount: 2,
              ),
            ),
          ),
        ],
        child: MaterialApp(theme: AppTheme.light(), home: const SettingsPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Ngoại tuyến'), findsOneWidget);
    expect(find.text('Tự động đồng bộ khi có mạng'), findsOneWidget);
    await tester.tap(find.text('Đồng bộ ngay'));
    await tester.pumpAndSettle();
    expect(sync.syncCalls, 0);

    // Toggling notification switch off disables phone alerts cleanly.
    await tester.scrollUntilVisible(find.byType(Switch), 200);
    expect(find.text('Đã bật (2 lịch nhắc)'), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    expect(
      find.text('Đã tắt thông báo điện thoại (chỉ hiển thị trong kho)'),
      findsOneWidget,
    );
  });
}
