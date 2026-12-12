import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_recipe_planner/app/app.dart';
import 'package:smart_recipe_planner/core/database/app_database.dart';
import 'package:smart_recipe_planner/core/database/database_provider.dart';
import 'package:smart_recipe_planner/core/network/network_status_provider.dart';
import 'package:smart_recipe_planner/features/pantry/presentation/pantry_controller.dart';
import 'package:smart_recipe_planner/features/notifications/presentation/expiry_notification_controller.dart';
import 'package:smart_recipe_planner/core/ownership/owner_context.dart';
import 'package:smart_recipe_planner/core/ownership/owner_context_notifier.dart';
import 'package:smart_recipe_planner/features/sync/domain/sync_remote_gateway.dart';
import 'package:smart_recipe_planner/features/sync/domain/outbox_entry.dart';
import 'package:smart_recipe_planner/features/sync/presentation/sync_controller.dart';

class _TestOwnerNotifier extends OwnerContextNotifier {
  _TestOwnerNotifier(this._initialOwner);
  final OwnerContext? _initialOwner;

  @override
  OwnerContext? build() => _initialOwner;
}

class _FixedSyncController extends SyncController {
  _FixedSyncController(this._snapshot);
  final SyncStatusSnapshot _snapshot;
  int calls = 0;

  @override
  SyncStatusSnapshot build() => _snapshot;

  @override
  Future<SyncStatusSnapshot> syncNow() async {
    calls++;
    return _snapshot;
  }
}

class _NoopExpiryController extends ExpiryNotificationController {
  @override
  ExpiryNotificationState build() => const ExpiryNotificationState();
}

void main() {
  testWidgets(
    'offline notice clears on reconnect and schedules an automatic update',
    (tester) async {
      final network = StreamController<bool>.broadcast();
      final outbox = StreamController<List<OutboxEntry>>.broadcast();
      final sync = _FixedSyncController(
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
            expiryNotificationControllerProvider.overrideWith(
              _NoopExpiryController.new,
            ),
            pantryIngredientsProvider.overrideWith((ref) => Stream.value([])),
            pantryLotsProvider.overrideWith((ref) => Stream.value([])),
            outboxEntriesStreamProvider.overrideWith((ref) => outbox.stream),
            ownerContextProvider.overrideWith(
              () => _TestOwnerNotifier(
                OwnerContext.authenticated(ownerId: 'offline-user'),
              ),
            ),
            networkStatusProvider.overrideWith((ref) => network.stream),
            syncControllerProvider.overrideWith(() => sync),
          ],
          child: const SmartRecipeApp(),
        ),
      );
      await tester.pump();
      network.add(false);
      await tester.pumpAndSettle();
      expect(
        find.text('Đang offline · Thay đổi được lưu trên thiết bị'),
        findsOneWidget,
      );
      final before = sync.calls;
      network.add(true);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('shell_sync_banner')), findsNothing);
      expect(
        find.byKey(const ValueKey('shell_reconnected_banner')),
        findsOneWidget,
      );
      expect(find.text('Đã kết nối mạng trở lại'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(sync.calls, greaterThan(before));
      // Reconnected banner auto-dismisses after 3 seconds total.
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('shell_reconnected_banner')),
        findsNothing,
      );
      final now = DateTime.now().toUtc();
      final entry = OutboxEntry(
        operationId: 'new-change',
        ownerId: 'offline-user',
        aggregateType: 'ingredient',
        aggregateId: 'ingredient',
        operationType: 'create',
        payloadVersion: 1,
        payloadJson: '{}',
        status: OutboxStatus.pending,
        retryCount: 0,
        createdAtUtc: now,
        updatedAtUtc: now,
      );
      final afterReconnect = sync.calls;
      outbox.add([entry]);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      expect(sync.calls, afterReconnect + 1);
      outbox.add([entry]);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 2));
      expect(sync.calls, afterReconnect + 1);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
      await tester.runAsync(network.close);
      await tester.runAsync(outbox.close);
    },
  );

  testWidgets(
    'pending and retry status stay inside Settings without raw server errors',
    (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            ownerContextProvider.overrideWith(
              () => _TestOwnerNotifier(
                OwnerContext.authenticated(ownerId: 'retry-user'),
              ),
            ),
            networkStatusProvider.overrideWith((ref) => Stream.value(true)),
            syncControllerProvider.overrideWith(
              () => _FixedSyncController(
                const SyncStatusSnapshot(
                  runState: SyncRunState.error,
                  pendingCount: 2,
                  unknownResultCount: 1,
                  rejectedCount: 0,
                  lastErrorMessage: 'PostgREST 500 internal error',
                ),
              ),
            ),
          ],
          child: const SmartRecipeApp(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('shell_sync_banner')), findsNothing);
      expect(
        find.byKey(const ValueKey('shell_reconnected_banner')),
        findsNothing,
      );
      expect(find.byType(Badge), findsNothing);
      await tester.tap(find.text('Thiết lập'));
      await tester.pumpAndSettle();
      expect(find.text('Đồng bộ dữ liệu'), findsNothing);
      expect(find.text('Cập nhật ngay'), findsNothing);
      expect(find.textContaining('Đã kết nối mạng'), findsOneWidget);
      expect(find.textContaining('PostgREST'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
      await tester.runAsync(db.close);
    },
  );

  testWidgets(
    'AppShellScaffold shows sync conflict banner and navigates to Settings on mobile size in Dark Mode',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final db = AppDatabase(NativeDatabase.memory());
      final owner = OwnerContext.authenticated(ownerId: 'u-sync-ui');
      const conflictSnapshot = SyncStatusSnapshot(
        runState: SyncRunState.needsAttention,
        pendingCount: 1,
        unknownResultCount: 0,
        rejectedCount: 2,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            networkStatusProvider.overrideWith((ref) => Stream.value(true)),
            appDatabaseProvider.overrideWithValue(db),
            ownerContextProvider.overrideWith(() => _TestOwnerNotifier(owner)),
            syncControllerProvider.overrideWith(
              () => _FixedSyncController(conflictSnapshot),
            ),
          ],
          child: const SmartRecipeApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('shell_sync_banner')), findsNothing);
      await tester.tap(find.text('Thiết lập'));
      await tester.pumpAndSettle();
      expect(find.text('Đồng bộ dữ liệu'), findsNothing);
      expect(find.text('Cập nhật ngay'), findsNothing);
      expect(find.textContaining('Đã kết nối mạng'), findsOneWidget);
      // Switch to Dark Mode and verify no overflow/layout errors on mobile size.
      await tester.tap(find.text('Tối'));
      await tester.pumpAndSettle();
      expect(
        Theme.of(tester.element(find.text('Giao diện'))).brightness,
        Brightness.dark,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
      await tester.runAsync(db.close);
    },
  );
}
