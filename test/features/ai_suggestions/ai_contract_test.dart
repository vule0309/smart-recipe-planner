import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_recipe_planner/core/errors/app_failure.dart';
import 'package:smart_recipe_planner/core/quantity/exact_quantity.dart';
import 'package:smart_recipe_planner/core/quantity/measurement_unit.dart';
import 'package:smart_recipe_planner/features/ai_suggestions/domain/ai_sse_parser.dart';
import 'package:smart_recipe_planner/features/ai_suggestions/domain/ai_suggestion_contract.dart';

void main() {
  group('AiSuggestionRequest', () {
    test('serializes request with dietary preference and exclusions', () {
      final request = AiSuggestionRequest(
        availableIngredients: [
          AiPantryItemInput(
            ingredientId: 'ing-rice',
            name: 'Cơm',
            quantity: ExactQuantity.fromDecimal(300, MeasurementUnit.gram),
          ),
          AiPantryItemInput(
            ingredientId: 'ing-carrot',
            name: 'Cà rốt',
            quantity: ExactQuantity.fromDecimal(100, MeasurementUnit.gram),
          ),
        ],
        servings: 2,
        maxMinutes: 20,
        dietaryPreference: 'Món chay có đậu phụ',
        excludedIngredients: ['thịt', 'cá'],
      );

      final json = request.toJson();
      expect(json['contractVersion'], aiSuggestionContractVersion);
      expect(json['servings'], 2);
      expect(json['maxMinutes'], 20);
      expect(json['dietaryPreference'], 'Món chay có đậu phụ');
      expect(json['excludedIngredients'], ['thịt', 'cá']);
      expect(json['availableIngredients'], hasLength(2));
    });

    test('validates servings, maxMinutes, and empty inputs', () {
      expect(
        () => const AiSuggestionRequest(
          availableIngredients: [],
          servings: 0,
          maxMinutes: 20,
          dietaryPreference: 'Món chay',
        ).validate(),
        throwsA(isA<ValidationFailure>()),
      );

      expect(
        () => const AiSuggestionRequest(
          availableIngredients: [],
          servings: 2,
          maxMinutes: 0,
          dietaryPreference: 'Món chay',
        ).validate(),
        throwsA(isA<ValidationFailure>()),
      );

      expect(
        () => const AiSuggestionRequest(
          availableIngredients: [],
          servings: 2,
          maxMinutes: 20,
        ).validate(),
        throwsA(isA<ValidationFailure>()),
      );
    });
  });

  group('AiSuggestedDish', () {
    test('parses valid dish with partial and full missing ingredients', () {
      final dish = AiSuggestedDish.fromJson({
        'name': 'Đậu phụ xào cơm cà rốt',
        'servings': 2,
        'estimatedMinutes': 18,
        'summary': 'Món chay nhanh từ cơm và cà rốt.',
        'dietaryTags': ['chay'],
        'ingredients': [
          {
            'matchedIngredientId': 'ing-rice',
            'name': 'Cơm',
            'quantity': 300,
            'unit': 'g',
            'isOptional': false,
          },
          {
            'matchedIngredientId': 'ing-carrot',
            'name': 'Cà rốt',
            'quantity': 150,
            'unit': 'g',
            'isOptional': false,
          },
          {
            'name': 'Đậu phụ',
            'quantity': 200,
            'unit': 'g',
            'isOptional': false,
          },
        ],
        'missingIngredients': [
          {
            'ingredientId': 'ing-carrot',
            'name': 'Cà rốt',
            'missingQuantity': 50,
            'unit': 'g',
            'missingStatus': 'partial',
          },
          {
            'name': 'Đậu phụ',
            'missingQuantity': 200,
            'unit': 'g',
            'missingStatus': 'full',
          },
        ],
        'steps': [
          'Cắt hạt lựu cà rốt và đậu phụ.',
          'Áp chảo đậu phụ rồi đảo cùng cà rốt và cơm.',
        ],
      });

      expect(dish.name, 'Đậu phụ xào cơm cà rốt');
      expect(dish.hasMissingIngredients, isTrue);
      expect(dish.missingIngredients, hasLength(2));
      expect(dish.missingIngredients[0].missingStatus, AiMissingStatus.partial);
      expect(dish.missingIngredients[0].quantity?.millis, 50000);
      expect(dish.missingIngredients[1].missingStatus, AiMissingStatus.full);
      expect(dish.missingIngredients[1].quantity?.unit, MeasurementUnit.gram);
      expect(dish.findViolatedExclusions(['thịt', 'cá']), isEmpty);
    });

    test(
      'detects excluded ingredients in dish name, ingredients, or steps',
      () {
        final dish = AiSuggestedDish.fromJson({
          'name': 'Cơm chiên hải sản',
          'servings': 2,
          'estimatedMinutes': 15,
          'ingredients': [
            {'name': 'Cơm', 'quantity': 300, 'unit': 'g'},
            {'name': 'Thịt ba chỉ', 'quantity': 100, 'unit': 'g'},
          ],
          'missingIngredients': const [],
          'steps': ['Phi thơm hành rồi cho nước mắm cá vào đảo đều.'],
        });

        final violations = dish.findViolatedExclusions(['thịt', 'cá']);
        expect(violations, containsAll(['thịt', 'cá']));
      },
    );

    test('rejects invalid schema or missing quantity/status', () {
      expect(
        () => AiSuggestedDish.fromJson({
          'name': 'Món thiếu bước',
          'servings': 2,
          'estimatedMinutes': 15,
          'ingredients': [
            {'name': 'Cơm', 'quantity': 300, 'unit': 'g'},
          ],
          'missingIngredients': const [],
          'steps': const [],
        }),
        throwsA(isA<ValidationFailure>()),
      );

      expect(
        () => AiSuggestedDish.fromJson({
          'name': 'Món thiếu status',
          'servings': 2,
          'estimatedMinutes': 15,
          'ingredients': [
            {'name': 'Đậu phụ', 'quantity': 200, 'unit': 'g'},
          ],
          'missingIngredients': [
            {
              'name': 'Đậu phụ',
              'missingQuantity': 200,
              'unit': 'g',
              'missingStatus': 'none',
            },
          ],
          'steps': ['Chiên đậu phụ'],
        }),
        throwsA(isA<ValidationFailure>()),
      );
    });
  });

  group('AiSseParser', () {
    test(
      'parses split UTF-8 Vietnamese chunks and multiple SSE frames cleanly',
      () async {
        final resultJson = jsonEncode({
          'dish': {
            'name': 'Đậu phụ xào cà rốt',
            'servings': 2,
            'estimatedMinutes': 20,
            'ingredients': [
              {'name': 'Cà rốt', 'quantity': 100, 'unit': 'g'},
              {'name': 'Đậu phụ', 'quantity': 200, 'unit': 'g'},
            ],
            'missingIngredients': [
              {
                'name': 'Đậu phụ',
                'missingQuantity': 200,
                'unit': 'g',
                'missingStatus': 'full',
              },
            ],
            'steps': ['Xào cà rốt với đậu phụ trong 10 phút.'],
          },
        });

        final fullPayload =
            'event: progress\r\n'
            'data: {"message":"Đang gợi ý món chay..."}\r\n\r\n'
            'event: delta\n'
            'data: {"textChunk":"Đậu phụ xào "}\n\n'
            'event: result\n'
            'data: $resultJson\n\n'
            'event: done\n'
            'data: {"model":"gemini-3.8-flash","latencyMs":420}\n\n';

        // Split into tiny 5-byte chunks so multi-byte UTF-8 Vietnamese chars &
        // SSE frame boundaries are cut mid-sequence.
        final bytes = utf8.encode(fullPayload);
        final chunkedStream = Stream<List<int>>.fromIterable([
          for (var i = 0; i < bytes.length; i += 5)
            bytes.sublist(i, (i + 5).clamp(0, bytes.length)),
        ]);

        final events = await const AiSseParser()
            .parseBytes(chunkedStream)
            .toList();

        expect(events, hasLength(4));
        expect(events[0], isA<AiStreamProgressEvent>());
        expect(
          (events[0] as AiStreamProgressEvent).message,
          'Đang gợi ý món chay...',
        );
        expect(events[1], isA<AiStreamDeltaEvent>());
        expect((events[1] as AiStreamDeltaEvent).textChunk, 'Đậu phụ xào ');
        expect(events[2], isA<AiStreamResultEvent>());
        expect(
          (events[2] as AiStreamResultEvent).dish.name,
          'Đậu phụ xào cà rốt',
        );
        expect(events[3], isA<AiStreamDoneEvent>());
        expect((events[3] as AiStreamDoneEvent).model, 'gemini-3.8-flash');
      },
    );

    test('emits AiStreamErrorEvent on malformed JSON or error event', () async {
      const payload =
          'event: delta\ndata: {bad-json\n\n'
          'event: error\ndata: {"code":"rate_limited","message":"Quá giới hạn yêu cầu","retryable":true}\n\n';
      final stream = Stream<List<int>>.value(utf8.encode(payload));

      final events = await const AiSseParser().parseBytes(stream).toList();
      expect(events, hasLength(2));
      expect(events[0], isA<AiStreamErrorEvent>());
      expect((events[0] as AiStreamErrorEvent).code, 'invalid_sse_json');
      expect(events[1], isA<AiStreamErrorEvent>());
      expect((events[1] as AiStreamErrorEvent).code, 'rate_limited');
    });
  });
}
