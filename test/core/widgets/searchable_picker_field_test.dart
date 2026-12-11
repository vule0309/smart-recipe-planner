import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_recipe_planner/core/widgets/searchable_picker_field.dart';

void main() {
  group('SearchablePickerField', () {
    testWidgets('opens compact scrollable sheet and searches Vietnamese text', (
      WidgetTester tester,
    ) async {
      String? selected = 'ing-1';
      final options = [
        const PickerOption<String?>(
          value: 'ing-1',
          label: 'Cà chua',
          subtitle: 'Đơn vị mặc định: quả',
        ),
        const PickerOption<String?>(
          value: 'ing-2',
          label: 'Đậu phụ',
          subtitle: 'Đơn vị mặc định: g',
        ),
        for (var i = 3; i <= 30; i++)
          PickerOption<String?>(
            value: 'ing-$i',
            label: 'Nguyên liệu $i',
            subtitle: 'Đơn vị mặc định: g',
          ),
        const PickerOption<String?>(
          value: null,
          label: 'Gia vị / tùy chọn khác',
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: StatefulBuilder(
                builder: (context, setState) {
                  return SearchablePickerField<String?>(
                    labelText: 'Nguyên liệu',
                    sheetTitle: 'Chọn nguyên liệu',
                    selectedValue: selected,
                    options: options,
                    onChanged: (value) => setState(() => selected = value),
                  );
                },
              ),
            ),
          ),
        ),
      );

      expect(find.text('Cà chua'), findsOneWidget);

      await tester.tap(find.text('Cà chua'));
      await tester.pumpAndSettle();

      expect(find.text('Chọn nguyên liệu'), findsOneWidget);
      expect(find.byType(ListView), findsOneWidget);

      // Verify sheet height stays bounded rather than expanding full screen.
      final sheetRect = tester.getRect(find.byType(ListView));
      expect(sheetRect.height, lessThan(500));

      // Search without Vietnamese diacritics.
      await tester.enterText(find.byType(TextField), 'dau phu');
      await tester.pumpAndSettle();

      expect(find.text('Đậu phụ'), findsOneWidget);
      expect(find.text('Nguyên liệu 3'), findsNothing);

      // Select filtered item.
      await tester.tap(find.text('Đậu phụ'));
      await tester.pumpAndSettle();

      expect(selected, 'ing-2');
      expect(find.text('Đậu phụ'), findsOneWidget);

      // Re-open and test empty state + clear + selecting null option.
      await tester.tap(find.text('Đậu phụ'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'khong co mon nay');
      await tester.pumpAndSettle();
      expect(find.text('Không tìm thấy nguyên liệu phù hợp.'), findsOneWidget);

      await tester.tap(find.text('Xóa từ khóa'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'gia vi');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Gia vị / tùy chọn khác'));
      await tester.pumpAndSettle();

      expect(selected, isNull);
      expect(find.text('Gia vị / tùy chọn khác'), findsOneWidget);
    });

    testWidgets('does not open sheet when disabled', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SearchablePickerField<String>(
              labelText: 'Nguyên liệu',
              sheetTitle: 'Chọn nguyên liệu',
              selectedValue: 'ing-1',
              enabled: false,
              options: const [
                PickerOption<String>(value: 'ing-1', label: 'Cà chua'),
              ],
              onChanged: (_) {},
            ),
          ),
        ),
      );

      await tester.tap(find.text('Cà chua'));
      await tester.pumpAndSettle();

      expect(find.text('Chọn nguyên liệu'), findsNothing);
    });
  });
}
