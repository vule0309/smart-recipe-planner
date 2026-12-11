import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_recipe_planner/app/app.dart';
import 'package:smart_recipe_planner/core/database/app_database.dart';
import 'package:smart_recipe_planner/core/database/database_provider.dart';
import 'package:smart_recipe_planner/core/network/network_status_provider.dart';

void main() {
  testWidgets('navigates across 5 shells and switches Light/Dark theme', (
    WidgetTester tester,
  ) async {
    final db = AppDatabase(NativeDatabase.memory());

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          networkStatusProvider.overrideWith((ref) => Stream.value(true)),
        ],
        child: const SmartRecipeApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Kho nguyên liệu'), findsOneWidget);
    expect(find.byType(NavigationBar), findsOneWidget);

    await tester.tap(find.text('AI'));
    await tester.pumpAndSettle();
    expect(find.text('AI gợi ý món ăn'), findsOneWidget);

    await tester.tap(find.text('Sổ tay'));
    await tester.pumpAndSettle();
    expect(find.text('Sổ tay món ăn'), findsOneWidget);

    await tester.tap(find.text('Thực đơn'));
    await tester.pumpAndSettle();
    expect(find.text('Thực đơn tuần'), findsOneWidget);

    await tester.tap(find.text('Thiết lập'));
    await tester.pumpAndSettle();
    expect(find.text('Giao diện'), findsOneWidget);

    await tester.tap(find.text('Tối'));
    await tester.pumpAndSettle();
    final darkMaterialApp = tester.widget<MaterialApp>(
      find.byType(MaterialApp),
    );
    expect(darkMaterialApp.themeMode, ThemeMode.dark);
    expect(
      Theme.of(tester.element(find.text('Giao diện'))).brightness,
      Brightness.dark,
    );

    await tester.tap(find.text('Sáng'));
    await tester.pumpAndSettle();
    final lightMaterialApp = tester.widget<MaterialApp>(
      find.byType(MaterialApp),
    );
    expect(lightMaterialApp.themeMode, ThemeMode.light);
    expect(
      Theme.of(tester.element(find.text('Giao diện'))).brightness,
      Brightness.light,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
    await tester.runAsync(db.close);
  });
}
