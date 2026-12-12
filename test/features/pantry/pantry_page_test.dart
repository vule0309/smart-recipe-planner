import 'package:drift/native.dart';
import 'package:flutter/material.dart';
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
import 'package:smart_recipe_planner/features/pantry/data/drift_pantry_repository.dart';
import 'package:smart_recipe_planner/features/pantry/presentation/pantry_page.dart';
import 'package:smart_recipe_planner/features/sync/data/drift_outbox_repository.dart';

class _TestOwnerNotifier extends OwnerContextNotifier {
  _TestOwnerNotifier(this._initialOwner);
  final OwnerContext? _initialOwner;

  @override
  OwnerContext? build() => _initialOwner;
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
  testWidgets('cancels new ingredient and lot without saving or widget errors', (
    tester,
  ) async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final owner = OwnerContext.authenticated(ownerId: 'test-cancel');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          ownerContextProvider.overrideWith(() => _TestOwnerNotifier(owner)),
        ],
        child: const MaterialApp(home: PantryPage()),
      ),
    );
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(PantryPage)),
    );
    final initialIngredients = await container
        .read(pantryRepositoryProvider)
        .listIngredients();

    await tester.tap(find.text('Thêm lô'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, '5');
    for (final dismissal in ['cancel', 'back', 'barrier']) {
      await tester.tap(find.byTooltip('Tạo nguyên liệu mới'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        'Nguyên liệu chưa lưu',
      );
      if (dismissal == 'cancel') {
        await tester.tap(find.text('Hủy'));
      } else if (dismissal == 'back') {
        Navigator.of(tester.element(find.byType(AlertDialog))).pop();
      } else {
        await tester.tapAt(const Offset(5, 5));
      }
      // Rebuild during the closing animation while the text field still exists.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Thêm lô nguyên liệu'), findsOneWidget);
    }
    Navigator.of(tester.element(find.text('Thêm lô nguyên liệu'))).pop();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Kho nguyên liệu đang trống'), findsOneWidget);
    expect(await container.read(pantryRepositoryProvider).listLots(), isEmpty);
    expect(
      (await container.read(pantryRepositoryProvider).listIngredients()).length,
      initialIngredients.length,
    );
    expect(await container.read(outboxRepositoryProvider).listAll(), isEmpty);

    // Reopen after cancellation and verify that entered names still save.
    await tester.tap(find.text('Thêm lô'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Tạo nguyên liệu mới'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'Nấm hương',
    );
    await tester.tap(find.text('Tạo'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Nấm hương'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).first, '100');
    await tester.tap(find.text('Thêm vào kho'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Nấm hương'), findsOneWidget);
    expect(find.text('100 g'), findsOneWidget);
    expect(
      await container.read(outboxRepositoryProvider).listAll(),
      hasLength(2),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
    await tester.runAsync(db.close);
  });

  testWidgets(
    'shows empty state, validates negative input, adds, edits, and deletes lot with outbox',
    (WidgetTester tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final owner = OwnerContext.authenticated(ownerId: 'test-user');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            ownerContextProvider.overrideWith(() => _TestOwnerNotifier(owner)),
          ],
          child: const MaterialApp(home: PantryPage()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Kho nguyên liệu đang trống'), findsOneWidget);

      // Open Add Lot sheet.
      await tester.tap(find.text('Thêm lô'));
      await tester.pumpAndSettle();

      // Reject negative quantity on submit.
      await tester.enterText(find.byType(TextFormField).first, '-5');
      await tester.tap(find.text('Thêm vào kho'));
      await tester.pumpAndSettle();
      expect(find.text('Không được âm'), findsOneWidget);

      // Enter valid quantity and save.
      await tester.enterText(find.byType(TextFormField).first, '6');
      await tester.tap(find.text('Thêm vào kho'));
      await tester.pumpAndSettle();

      // First alphabetical starter ingredient is "Cà chua" (6 quả).
      expect(find.text('Cà chua'), findsOneWidget);
      expect(find.text('6 quả'), findsOneWidget);

      // Open detail page, edit lot to 8, then delete lot.
      await tester.tap(find.text('Cà chua'));
      await tester.pumpAndSettle();
      expect(find.text('Tổng tồn kho'), findsOneWidget);

      await tester.tap(find.byTooltip('Sửa lô'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, '8');
      await tester.tap(find.text('Lưu thay đổi'));
      await tester.pumpAndSettle();
      expect(find.text('8 quả'), findsWidgets);

      await tester.tap(find.byTooltip('Xóa lô'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Xóa'));
      await tester.pumpAndSettle();

      expect(find.text('Chưa có lô nào cho nguyên liệu này.'), findsOneWidget);

      // Verify outbox recorded create, update, and soft_delete for test-user.
      final container = ProviderScope.containerOf(
        tester.element(find.byType(Scaffold).first),
      );
      final outbox = await container.read(outboxRepositoryProvider).listAll();
      expect(outbox.length, 3);
      expect(outbox.every((e) => e.ownerId == 'test-user'), isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
      await tester.runAsync(db.close);
    },
  );

  testWidgets('shows error state when owner context is missing', (
    WidgetTester tester,
  ) async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          ownerContextProvider.overrideWith(() => _TestOwnerNotifier(null)),
        ],
        child: const MaterialApp(home: PantryPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Không thể tải kho nguyên liệu'),
      findsOneWidget,
    );
    expect(find.text('Thử lại'), findsOneWidget);
  });

  testWidgets(
    'classifies and filters expired, expiring soon (today), and unknown expiry lots',
    (WidgetTester tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      final owner = OwnerContext.authenticated(ownerId: 'test-user');
      final repo = DriftPantryRepository(
        database: db,
        ownerContextProvider: _StaticOwnerProvider(owner),
        idGenerator: UuidV4Generator(),
      );

      final today = LocalDate.today();
      final todayDt = DateTime(today.year, today.month, today.day);
      final yesterday = LocalDate.fromDateTime(
        todayDt.subtract(const Duration(days: 1)),
      );

      await repo.ensureStarterCatalog();
      final ingredients = await repo.listIngredients();
      final tomato = ingredients.firstWhere((e) => e.name == 'Cà chua');
      final egg = ingredients.firstWhere((e) => e.name == 'Trứng gà');
      final rice = ingredients.firstWhere((e) => e.name == 'Gạo');

      await repo.addLot(
        ingredientId: tomato.id,
        quantity: ExactQuantity.fromDecimal(2, MeasurementUnit.fruit),
        expiryDate: yesterday,
      );
      await repo.addLot(
        ingredientId: egg.id,
        quantity: ExactQuantity.fromDecimal(4, MeasurementUnit.fruit),
        expiryDate: today,
      );
      await repo.addLot(
        ingredientId: rice.id,
        quantity: ExactQuantity.fromDecimal(1000, MeasurementUnit.gram),
        expiryDate: null,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            ownerContextProvider.overrideWith(() => _TestOwnerNotifier(owner)),
          ],
          child: const MaterialApp(home: PantryPage()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Tất cả (3)'), findsOneWidget);
      expect(find.text('Sắp hết hạn (1)'), findsOneWidget);
      expect(find.text('Đã hết hạn (1)'), findsOneWidget);
      expect(find.text('Chưa rõ hạn (1)'), findsOneWidget);

      await tester.tap(find.text('Sắp hết hạn (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Trứng gà'), findsOneWidget);
      expect(find.text('Cà chua'), findsNothing);
      expect(find.text('Gạo'), findsNothing);

      await tester.tap(find.text('Đã hết hạn (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Cà chua'), findsOneWidget);
      expect(find.text('Trứng gà'), findsNothing);

      await tester.scrollUntilVisible(
        find.text('Chưa rõ hạn (1)'),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Chưa rõ hạn (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Gạo'), findsOneWidget);
      expect(find.textContaining('Chưa có thông tin hạn dùng'), findsOneWidget);

      // Switch back to all and verify search filtering + clear button.
      await tester.scrollUntilVisible(
        find.text('Tất cả (3)'),
        -100,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tất cả (3)'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Tìm nguyên liệu trong kho...'),
        'trứng',
      );
      await tester.pumpAndSettle();
      expect(find.text('Trứng gà'), findsOneWidget);
      expect(find.text('Cà chua'), findsNothing);
      await tester.tap(find.byTooltip('Xóa tìm kiếm'));
      await tester.pumpAndSettle();
      expect(find.text('Cà chua'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
      await tester.runAsync(db.close);
    },
  );
}
