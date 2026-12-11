import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_recipe_planner/core/database/app_database.dart';
import 'package:smart_recipe_planner/core/database/database_provider.dart';
import 'package:smart_recipe_planner/core/ownership/owner_context.dart';
import 'package:smart_recipe_planner/core/ownership/owner_context_notifier.dart';
import 'package:smart_recipe_planner/features/meal_plans/presentation/meal_plan_page.dart';
import 'package:smart_recipe_planner/features/pantry/presentation/pantry_page.dart';
import 'package:smart_recipe_planner/features/recipes/presentation/recipes_page.dart';
import 'package:smart_recipe_planner/features/sync/domain/sync_remote_gateway.dart';
import 'package:smart_recipe_planner/features/sync/presentation/sync_controller.dart';

class _TestOwnerNotifier extends OwnerContextNotifier {
  _TestOwnerNotifier(this._owner);

  final OwnerContext? _owner;

  @override
  OwnerContext? build() => _owner;
}

class _SpySyncController extends SyncController {
  int syncCalls = 0;

  @override
  SyncStatusSnapshot build() {
    return const SyncStatusSnapshot(
      runState: SyncRunState.idle,
      pendingCount: 0,
      unknownResultCount: 0,
      rejectedCount: 0,
    );
  }

  @override
  Future<SyncStatusSnapshot> syncNow() async {
    syncCalls += 1;
    return state;
  }
}

void main() {
  Future<void> verifyPullToRefresh(
    WidgetTester tester, {
    required Widget page,
    required Finder dragTarget,
  }) async {
    final db = AppDatabase(NativeDatabase.memory());
    final owner = OwnerContext.authenticated(ownerId: 'test-user');
    final spySync = _SpySyncController();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          ownerContextProvider.overrideWith(() => _TestOwnerNotifier(owner)),
          syncControllerProvider.overrideWith(() => spySync),
        ],
        child: MaterialApp(home: page),
      ),
    );
    await tester.pumpAndSettle();

    expect(spySync.syncCalls, 0);
    await tester.fling(dragTarget, const Offset(0, 300), 1000);
    await tester.pumpAndSettle();
    expect(spySync.syncCalls, 1);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
    await tester.runAsync(db.close);
  }

  testWidgets('pull-to-refresh triggers syncNow on Pantry, Recipes, MealPlan', (
    WidgetTester tester,
  ) async {
    await verifyPullToRefresh(
      tester,
      page: const PantryPage(),
      dragTarget: find.byType(SingleChildScrollView).first,
    );
    await verifyPullToRefresh(
      tester,
      page: const RecipesPage(),
      dragTarget: find.byType(SingleChildScrollView).first,
    );
    await verifyPullToRefresh(
      tester,
      page: const MealPlanPage(),
      dragTarget: find.byType(ListView).first,
    );
  });
}
