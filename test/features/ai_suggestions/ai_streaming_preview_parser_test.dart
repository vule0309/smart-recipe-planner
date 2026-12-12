import 'package:flutter_test/flutter_test.dart';
import 'package:smart_recipe_planner/features/ai_suggestions/domain/ai_streaming_preview_parser.dart';

void main() {
  const parser = AiStreamingPreviewParser();

  test('returns empty preview when only JSON opening syntax arrived', () {
    final p1 = parser.parse('{');
    expect(p1.hasContent, isFalse);

    final p2 = parser.parse('{"na');
    expect(p2.hasContent, isFalse);
  });

  test(
    'extracts partial Vietnamese dish fields progressively without raw JSON',
    () {
      final p1 = parser.parse('{"name":"Đậu phụ ');
      expect(p1.hasContent, isTrue);
      expect(p1.name, 'Đậu phụ ');

      final p2 = parser.parse(
        '{"name":"Đậu phụ sốt cà","servings":2,"estimatedMinutes":18,'
        '"summary":"Món chay \\"nhanh gọn\\"","ingredients":['
        '{"name":"Đậu phụ","quantity":200,"unit":"g"},'
        '{"name":"Cà chua","quantity":2',
      );
      expect(p2.name, 'Đậu phụ sốt cà');
      expect(p2.servings, 2);
      expect(p2.estimatedMinutes, 18);
      expect(p2.summary, 'Món chay "nhanh gọn"');
      expect(p2.ingredients.length, 2);
      expect(p2.ingredients[0].formattedLine, 'Đậu phụ: 200 g');
      expect(p2.ingredients[1].formattedLine, 'Cà chua');

      final p3 = parser.parse(
        '{"name":"Đậu phụ sốt cà","ingredients":[{"name":"Đậu phụ","quantity":200,"unit":"g"}],'
        '"steps":["Rán vàng đậu phụ.","Sốt cùng cà ',
      );
      expect(p3.steps, ['Rán vàng đậu phụ.', 'Sốt cùng cà ']);
    },
  );

  test('handles markdown json code fence prefix safely', () {
    final preview = parser.parse('```json\n{"name":"Canh chua"');
    expect(preview.hasContent, isTrue);
    expect(preview.name, 'Canh chua');
  });
}
