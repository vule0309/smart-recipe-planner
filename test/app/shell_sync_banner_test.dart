import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_recipe_planner/app/app.dart';
import 'package:smart_recipe_planner/core/database/app_database.dart';
import 'package:smart_recipe_planner/core/database/database_provider.dart';
import 'package:smart_recipe_planner/core/ownership/owner_context.dart';
import 'package:smart_recipe_planner/core/ownership/owner_context_notifier.dart';
import 'package:smart_recipe_planner/features/sync/domain/sync_remote_gateway.dart';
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

  @override
  SyncStatusSnapshot build() => _snapshot;

  @override
  Future<SyncStatusSnapshot> syncNow() async => _snapshot;
}

void main() {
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

      expect(find.byKey(const ValueKey('shell_sync_banner')), findsOneWidget);
      expect(find.text('2 xung đột đồng bộ cần xử lý'), findsOneWidget);

      await tester.tap(find.text('Xử lý'));
      await tester.pumpAndSettle();
      expect(find.text('Giao diện'), findsOneWidget);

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
