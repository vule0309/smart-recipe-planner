import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_recipe_planner/core/database/app_database.dart';
import 'package:smart_recipe_planner/core/database/database_provider.dart';
import 'package:smart_recipe_planner/core/ownership/owner_context.dart';
import 'package:smart_recipe_planner/core/ownership/owner_context_notifier.dart';
import 'package:smart_recipe_planner/core/quantity/exact_quantity.dart';
import 'package:smart_recipe_planner/core/quantity/measurement_unit.dart';
import 'package:smart_recipe_planner/core/time/local_date.dart';
import 'package:smart_recipe_planner/core/utils/id_generator.dart';
import 'package:smart_recipe_planner/features/notifications/domain/expiry_notification_gateway.dart';
import 'package:smart_recipe_planner/features/notifications/domain/expiry_notification_planner.dart';
import 'package:smart_recipe_planner/features/notifications/presentation/expiry_notification_controller.dart';
import 'package:smart_recipe_planner/features/pantry/data/drift_pantry_repository.dart';
import 'package:smart_recipe_planner/features/pantry/domain/ingredient.dart';
import 'package:smart_recipe_planner/features/pantry/domain/pantry_lot.dart';
import 'package:smart_recipe_planner/features/pantry/domain/pantry_summary.dart';
import 'package:smart_recipe_planner/features/pantry/presentation/pantry_controller.dart';

class _FakeNotificationGateway implements ExpiryNotificationGateway {
  _FakeNotificationGateway({
    this.permission = NotificationPermissionStatus.granted,
  });

  NotificationPermissionStatus permission;
  List<ScheduledExpiryNotification> lastSynced = const [];
  int syncCalls = 0;
  int cancelAllCalls = 0;
  Completer<void>? blockedScheduleStarted;
  Completer<void>? releaseBlockedSchedule;

  @override
  Future<NotificationPermissionStatus> checkPermission() async => permission;

  @override
  Future<NotificationPermissionStatus> requestPermission() async => permission;

  @override
  Future<void> syncScheduledNotifications(
    List<ScheduledExpiryNotification> desired,
  ) async {
    syncCalls++;
    if (desired.isNotEmpty && releaseBlockedSchedule != null) {
      final started = blockedScheduleStarted!;
      if (!started.isCompleted) started.complete();
      await releaseBlockedSchedule!.future;
    }
    lastSynced = List<ScheduledExpiryNotification>.unmodifiable(desired);
  }

  @override
  Future<void> cancelAll() async {
    cancelAllCalls++;
    lastSynced = const [];
  }
}

class _TestOwnerNotifier extends OwnerContextNotifier {
  _TestOwnerNotifier(this._initialOwner);
  final OwnerContext? _initialOwner;

  @override
  OwnerContext? build() => _initialOwner;

  @override
  Future<void> setOwner(OwnerContext? owner) async {
    state = owner;
  }
}

class _StaticOwnerProvider implements OwnerContextProvider {
  _StaticOwnerProvider(this.currentOwner);

  @override
  final OwnerContext? currentOwner;

  @override
  OwnerContext requireOwner() => currentOwner!;

  @override
  Stream<OwnerContext?> watchOwner() => Stream.value(currentOwner);
}

void main() {
  const planner = ExpiryNotificationPlanner();
  final nowLocal = DateTime(2026, 12, 11, 10, 0);
  final nowUtc = DateTime.utc(2026, 12, 11, 3, 0);

  test('ExpiryNotificationPlanner schedules future and in-window lots and skips expired/zero/null expiry', () {
    final ingredient = Ingredient(
      id: 'ing-milk',
      ownerId: 'u1',
      name: 'Sữa tươi',
      normalizedName: 'sữa tươi',
      unitGroup: UnitGroup.volume,
      defaultUnit: MeasurementUnit.milliliter,
      isStarterCatalog: true,
      createdAtUtc: nowUtc,
      updatedAtUtc: nowUtc,
    );

    final summaries = [
      IngredientPantrySummary(
        ingredient: ingredient,
        lots: [
          // Future lot: expires Dec 16, warning 3 days -> Dec 13 at 08:00
          PantryLot(
            id: 'lot-future',
            ownerId: 'u1',
            ingredientId: 'ing-milk',
            quantityMillis: 500 * ExactQuantity.scale,
            unit: MeasurementUnit.milliliter,
            expiryDate: LocalDate(2026, 12, 16),
            hasHistory: false,
            createdAtUtc: nowUtc,
            updatedAtUtc: nowUtc,
          ),
          // In-window lot: expires Dec 12, warning 3 days -> now + 1 min
          PantryLot(
            id: 'lot-soon',
            ownerId: 'u1',
            ingredientId: 'ing-milk',
            quantityMillis: 250 * ExactQuantity.scale,
            unit: MeasurementUnit.milliliter,
            expiryDate: LocalDate(2026, 12, 12),
            hasHistory: false,
            createdAtUtc: nowUtc,
            updatedAtUtc: nowUtc,
          ),
          // Expired yesterday -> skipped
          PantryLot(
            id: 'lot-expired',
            ownerId: 'u1',
            ingredientId: 'ing-milk',
            quantityMillis: 200 * ExactQuantity.scale,
            unit: MeasurementUnit.milliliter,
            expiryDate: LocalDate(2026, 12, 10),
            hasHistory: false,
            createdAtUtc: nowUtc,
            updatedAtUtc: nowUtc,
          ),
          // Zero quantity -> skipped
          PantryLot(
            id: 'lot-zero',
            ownerId: 'u1',
            ingredientId: 'ing-milk',
            quantityMillis: 0,
            unit: MeasurementUnit.milliliter,
            expiryDate: LocalDate(2026, 12, 15),
            hasHistory: true,
            createdAtUtc: nowUtc,
            updatedAtUtc: nowUtc,
          ),
          // Unknown expiry -> skipped
          PantryLot(
            id: 'lot-unknown',
            ownerId: 'u1',
            ingredientId: 'ing-milk',
            quantityMillis: 300 * ExactQuantity.scale,
            unit: MeasurementUnit.milliliter,
            expiryDate: null,
            hasHistory: false,
            createdAtUtc: nowUtc,
            updatedAtUtc: nowUtc,
          ),
        ],
      ),
    ];

    final planned = planner.plan(
      summaries: summaries,
      warningDays: 3,
      nowLocal: nowLocal,
    );

    expect(planned, hasLength(2));
    expect(planned[0].lotId, 'lot-soon');
    expect(planned[0].scheduledLocal, nowLocal.add(const Duration(minutes: 1)));
    expect(planned[1].lotId, 'lot-future');
    expect(planned[1].scheduledLocal, DateTime(2026, 12, 13, 8, 0));
    expect(
      ExpiryNotificationPlanner.stableNotificationIdForLot('lot-future'),
      ExpiryNotificationPlanner.stableNotificationIdForLot('lot-future'),
    );
  });

  test('ExpiryNotificationController updates schedule on add/edit/delete/warningDays/signOut without blocking when denied', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    final owner = OwnerContext.authenticated(ownerId: 'u-notif');
    final ownerNotifier = _TestOwnerNotifier(owner);
    final pantryRepo = DriftPantryRepository(
      database: db,
      ownerContextProvider: _StaticOwnerProvider(owner),
      idGenerator: UuidV4Generator(),
    );
    final gateway = _FakeNotificationGateway(
      permission: NotificationPermissionStatus.denied,
    );

    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        ownerContextProvider.overrideWith(() => ownerNotifier),
        pantryRepositoryProvider.overrideWithValue(pantryRepo),
        expiryNotificationGatewayProvider.overrideWithValue(gateway),
      ],
    );
    addTearDown(container.dispose);

    await pantryRepo.ensureStarterCatalog();

    // Keep controller alive and wait for initial permission & stream load.
    final sub = container.listen(
      expiryNotificationControllerProvider,
      (_, _) {},
    );
    addTearDown(sub.close);
    await Future<void>.delayed(const Duration(milliseconds: 80));

    expect(
      container.read(expiryNotificationControllerProvider).permissionStatus,
      NotificationPermissionStatus.denied,
    );

    // Even when notification permission is denied, adding a lot succeeds.
    final ingredients = await pantryRepo.listIngredients();
    final item = ingredients.first;
    final today = LocalDate.today();
    final lot = await pantryRepo.addLot(
      ingredientId: item.id,
      quantity: ExactQuantity.fromDecimal(2, item.defaultUnit),
      expiryDate: today.addDays(4),
    );
    await Future<void>.delayed(const Duration(milliseconds: 80));

    expect(gateway.lastSynced, hasLength(1));
    expect(gateway.lastSynced.single.lotId, lot.id);

    // Update warning window -> reschedules.
    await container.read(expiryWarningDaysProvider.notifier).setDays(5);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(gateway.syncCalls, greaterThanOrEqualTo(2));

    // Delete/consume lot -> clears scheduled notification.
    await pantryRepo.removeOrZeroLot(lot.id);
    for (var i = 0; i < 25 && gateway.lastSynced.isNotEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(gateway.lastSynced, isEmpty);

    // Sign-out cleanup must follow an OS schedule that is still in progress.
    final started = gateway.blockedScheduleStarted = Completer<void>();
    final release = gateway.releaseBlockedSchedule = Completer<void>();
    addTearDown(() {
      if (!release.isCompleted) release.complete();
    });
    await pantryRepo.addLot(
      ingredientId: item.id,
      quantity: ExactQuantity.fromDecimal(2, item.defaultUnit),
      expiryDate: today.addDays(4),
    );
    await started.future.timeout(const Duration(seconds: 3));
    await ownerNotifier.setOwner(null);
    await container.pump();
    expect(gateway.cancelAllCalls, 0);

    release.complete();
    for (var i = 0; i < 25 && gateway.cancelAllCalls == 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(gateway.cancelAllCalls, greaterThanOrEqualTo(1));
    expect(gateway.lastSynced, isEmpty);
  });

  test('setPhoneNotificationsEnabled toggles OS schedules and requests permission when denied', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    final owner = OwnerContext.authenticated(ownerId: 'u-toggle');
    final ownerNotifier = _TestOwnerNotifier(owner);
    final pantryRepo = DriftPantryRepository(
      database: db,
      ownerContextProvider: _StaticOwnerProvider(owner),
      idGenerator: UuidV4Generator(),
    );
    final gateway = _FakeNotificationGateway(
      permission: NotificationPermissionStatus.granted,
    );

    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        ownerContextProvider.overrideWith(() => ownerNotifier),
        pantryRepositoryProvider.overrideWithValue(pantryRepo),
        expiryNotificationGatewayProvider.overrideWithValue(gateway),
      ],
    );
    addTearDown(container.dispose);

    await pantryRepo.ensureStarterCatalog();
    final sub = container.listen(
      expiryNotificationControllerProvider,
      (_, _) {},
    );
    addTearDown(sub.close);

    final item = (await pantryRepo.listIngredients()).first;
    await pantryRepo.addLot(
      ingredientId: item.id,
      quantity: ExactQuantity.fromDecimal(1, item.defaultUnit),
      expiryDate: LocalDate.today().addDays(3),
    );
    await Future<void>.delayed(const Duration(milliseconds: 80));

    expect(
      container.read(expiryNotificationControllerProvider).scheduledCount,
      1,
    );
    expect(gateway.lastSynced, hasLength(1));

    // Disable phone notifications -> cancels OS schedules and zeros count.
    await container
        .read(expiryNotificationControllerProvider.notifier)
        .setPhoneNotificationsEnabled(false);
    await Future<void>.delayed(const Duration(milliseconds: 80));

    expect(container.read(expiryNotificationsEnabledProvider), isFalse);
    expect(
      container.read(expiryNotificationControllerProvider).scheduledCount,
      0,
    );
    expect(gateway.cancelAllCalls, greaterThanOrEqualTo(1));
    expect(gateway.lastSynced, isEmpty);

    // Re-enable -> reschedules existing lots.
    await container
        .read(expiryNotificationControllerProvider.notifier)
        .setPhoneNotificationsEnabled(true);
    await Future<void>.delayed(const Duration(milliseconds: 80));

    expect(container.read(expiryNotificationsEnabledProvider), isTrue);
    expect(
      container.read(expiryNotificationControllerProvider).scheduledCount,
      1,
    );
    expect(gateway.lastSynced, hasLength(1));
  });
}
