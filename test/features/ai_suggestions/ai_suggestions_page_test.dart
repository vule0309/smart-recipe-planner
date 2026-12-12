import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_recipe_planner/core/network/network_checker.dart';
import 'package:smart_recipe_planner/core/quantity/exact_quantity.dart';
import 'package:smart_recipe_planner/core/quantity/measurement_unit.dart';
import 'package:smart_recipe_planner/features/ai_suggestions/domain/ai_gateway.dart';
import 'package:smart_recipe_planner/features/ai_suggestions/domain/ai_suggestion_contract.dart';
import 'package:smart_recipe_planner/features/ai_suggestions/presentation/ai_suggestions_controller.dart';
import 'package:smart_recipe_planner/features/ai_suggestions/presentation/ai_suggestions_page.dart';
import 'package:smart_recipe_planner/features/pantry/domain/ingredient.dart';
import 'package:smart_recipe_planner/features/pantry/domain/pantry_lot.dart';
import 'package:smart_recipe_planner/features/pantry/domain/pantry_summary.dart';
import 'package:smart_recipe_planner/features/pantry/presentation/pantry_controller.dart';

class _FakeNetworkChecker implements NetworkChecker {
  _FakeNetworkChecker(this.online);

  bool online;

  @override
  Future<bool> hasConnection() async => online;
}

class _ControlledAiGateway implements AiSuggestionGateway {
  final List<AiSuggestionRequest> capturedRequests = [];
  StreamController<AiStreamEvent>? activeController;
  bool cancelled = false;

  @override
  Stream<AiStreamEvent> streamSuggestion(AiSuggestionRequest request) {
    capturedRequests.add(request);
    cancelled = false;
    final controller = StreamController<AiStreamEvent>(
      onCancel: () {
        cancelled = true;
      },
    );
    activeController = controller;
    return controller.stream;
  }
}

AiSuggestedDish _sampleDish() {
  return AiSuggestedDish(
    name: 'Đậu phụ sốt cà rốt chay',
    servings: 2,
    estimatedMinutes: 18,
    summary: 'Món chay thanh đạm, nhanh gọn.',
    ingredients: [
      AiDishIngredient(
        name: 'Cà rốt',
        quantityMillis: 200 * ExactQuantity.scale,
        unit: MeasurementUnit.gram,
        rawUnit: 'g',
      ),
      AiDishIngredient(
        name: 'Đậu phụ',
        quantityMillis: 2 * ExactQuantity.scale,
        unit: MeasurementUnit.piece,
        rawUnit: 'miếng',
      ),
    ],
    missingIngredients: [
      AiMissingIngredient(
        name: 'Đậu phụ',
        missingMillis: 2 * ExactQuantity.scale,
        unit: MeasurementUnit.piece,
        rawUnit: 'miếng',
        missingStatus: AiMissingStatus.full,
      ),
    ],
    steps: const ['Thái nhỏ cà rốt và đậu phụ.', 'Áp chảo và om 10 phút.'],
    dietaryTags: const ['Món chay'],
  );
}

IngredientPantrySummary _sampleCarrotSummary() {
  final now = DateTime.utc(2026, 12, 11);
  final ingredient = Ingredient(
    id: 'ing-carrot',
    ownerId: 'test-user',
    name: 'Cà rốt',
    normalizedName: 'ca rot',
    unitGroup: UnitGroup.mass,
    defaultUnit: MeasurementUnit.gram,
    isStarterCatalog: true,
    createdAtUtc: now,
    updatedAtUtc: now,
  );
  final lot = PantryLot(
    id: 'lot-1',
    ownerId: 'test-user',
    ingredientId: 'ing-carrot',
    quantityMillis: 300 * ExactQuantity.scale,
    unit: MeasurementUnit.gram,
    hasHistory: false,
    createdAtUtc: now,
    updatedAtUtc: now,
  );
  return IngredientPantrySummary(ingredient: ingredient, lots: [lot]);
}

void main() {
  Future<(_ControlledAiGateway, _FakeNetworkChecker)> mountPage(
    WidgetTester tester, {
    bool online = true,
  }) async {
    final gateway = _ControlledAiGateway();
    final networkChecker = _FakeNetworkChecker(online);

    final summary = _sampleCarrotSummary();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pantrySummariesProvider.overrideWithValue(AsyncData([summary])),
          pantryIngredientsProvider.overrideWithValue(
            AsyncData([summary.ingredient]),
          ),
          pantryLotsProvider.overrideWithValue(AsyncData(summary.lots)),
          aiSuggestionGatewayProvider.overrideWithValue(gateway),
          networkCheckerProvider.overrideWithValue(networkChecker),
        ],
        child: const MaterialApp(home: AiSuggestionsPage()),
      ),
    );
    await tester.pumpAndSettle();
    return (gateway, networkChecker);
  }

  testWidgets(
    'submits pantry/options, streams deltas progressively, and shows result',
    (tester) async {
      final (gateway, _) = await mountPage(tester);

      await tester.tap(find.text('Cà rốt (300 g)'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Tăng khẩu phần'));
      await tester.pump();
      expect(find.text('3'), findsOneWidget);

      await tester.tap(find.text('30 phút'));
      await tester.pump();

      await tester.enterText(
        find.byKey(const ValueKey('ai_dietary_field')),
        'Món chay',
      );
      await tester.enterText(
        find.byKey(const ValueKey('ai_excluded_field')),
        'thịt, cá',
      );
      final addExclusionFinder = find.byKey(
        const ValueKey('ai_add_exclusion_button'),
      );
      await tester.ensureVisible(addExclusionFinder);
      await tester.tap(addExclusionFinder);
      await tester.pump();

      final submitFinder = find.byKey(const ValueKey('ai_submit_button'));
      await tester.ensureVisible(submitFinder);
      await tester.tap(submitFinder);
      await tester.pump();

      expect(gateway.capturedRequests, hasLength(1));
      final req = gateway.capturedRequests.single;
      expect(req.servings, 3);
      expect(req.maxMinutes, 30);
      expect(req.dietaryPreference, 'Món chay');
      expect(req.excludedIngredients, ['thịt', 'cá']);
      expect(req.availableIngredients.single.name, 'Cà rốt');
      expect(req.availableIngredients.single.quantity.toDouble(), 300);

      gateway.activeController!.add(
        const AiStreamProgressEvent(message: 'Đang sinh công thức...'),
      );
      gateway.activeController!.add(
        const AiStreamDeltaEvent(textChunk: '{"name":"Đậu phụ '),
      );
      await tester.pump();

      expect(
        find.byKey(const ValueKey('ai_streaming_preview_card')),
        findsOneWidget,
      );
      expect(find.textContaining('Đậu phụ '), findsOneWidget);
      expect(find.textContaining('{"name"'), findsNothing);

      gateway.activeController!.add(AiStreamResultEvent(dish: _sampleDish()));
      gateway.activeController!.add(const AiStreamDoneEvent(model: 'gemini'));
      unawaited(gateway.activeController!.close());
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('ai_result_dish_card')), findsOneWidget);
      expect(find.text('Đậu phụ sốt cà rốt chay'), findsOneWidget);
      expect(find.textContaining('Chưa có trong kho'), findsOneWidget);
    },
  );

  testWidgets('blocks AI call when offline and allows retry once back online', (
    tester,
  ) async {
    final (gateway, networkChecker) = await mountPage(tester, online: false);

    await tester.enterText(
      find.byKey(const ValueKey('ai_dietary_field')),
      'Món chay',
    );
    final submitFinder = find.byKey(const ValueKey('ai_submit_button'));
    await tester.ensureVisible(submitFinder);
    await tester.tap(submitFinder);
    await tester.pumpAndSettle();

    expect(gateway.capturedRequests, isEmpty);
    expect(find.text('Không có kết nối mạng'), findsOneWidget);
    expect(find.byKey(const ValueKey('ai_retry_button')), findsOneWidget);

    networkChecker.online = true;
    final retryFinder = find.byKey(const ValueKey('ai_retry_button'));
    await tester.ensureVisible(retryFinder);
    await tester.tap(retryFinder);
    await tester.pump();

    expect(gateway.capturedRequests, hasLength(1));
    gateway.activeController!.add(AiStreamResultEvent(dish: _sampleDish()));
    gateway.activeController!.add(const AiStreamDoneEvent());
    unawaited(gateway.activeController!.close());
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('ai_result_dish_card')), findsOneWidget);
  });

  testWidgets('supports cancelling an active stream and retrying', (
    tester,
  ) async {
    final (gateway, _) = await mountPage(tester, online: true);

    await tester.enterText(
      find.byKey(const ValueKey('ai_dietary_field')),
      'Nhanh gọn',
    );
    final submitFinder = find.byKey(const ValueKey('ai_submit_button'));
    await tester.ensureVisible(submitFinder);
    await tester.tap(submitFinder);
    await tester.pump();

    final cancelFinder = find.byKey(const ValueKey('ai_cancel_button'));
    await tester.ensureVisible(cancelFinder);
    await tester.tap(cancelFinder);
    await tester.pumpAndSettle();

    expect(gateway.cancelled, isTrue);
    expect(find.text('Đã hủy yêu cầu gợi ý AI.'), findsOneWidget);
    expect(find.byKey(const ValueKey('ai_retry_button')), findsOneWidget);

    // Collapsible request summary card allows reopening form to edit parameters.
    expect(
      find.byKey(const ValueKey('ai_collapsed_summary_card')),
      findsOneWidget,
    );
    await tester.tap(find.text('Chỉnh sửa'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('ai_collapsed_summary_card')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('ai_dietary_field')), findsOneWidget);
  });
}
