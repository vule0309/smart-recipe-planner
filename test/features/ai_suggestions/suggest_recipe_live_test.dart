import 'package:flutter_test/flutter_test.dart';
import 'package:smart_recipe_planner/core/config/supabase_config.dart';
import 'package:smart_recipe_planner/core/quantity/exact_quantity.dart';
import 'package:smart_recipe_planner/core/quantity/measurement_unit.dart';
import 'package:smart_recipe_planner/core/utils/id_generator.dart';
import 'package:smart_recipe_planner/features/ai_suggestions/data/supabase_ai_gateway.dart';
import 'package:smart_recipe_planner/features/ai_suggestions/domain/ai_suggestion_contract.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

void main() {
  const runLiveAi = bool.fromEnvironment('RUN_SUPABASE_LIVE_AI_TESTS');
  final skipLiveAi = SupabaseConfig.isConfigured && runLiveAi
      ? false
      : 'Requires .env.supabase.json and --dart-define=RUN_SUPABASE_LIVE_AI_TESTS=true';

  test(
    'live F05.2 suggest-recipe Edge Function streams real Gemini response',
    () async {
      final client = sb.SupabaseClient(
        SupabaseConfig.url,
        SupabaseConfig.anonKey,
        authOptions: const sb.AuthClientOptions(
          authFlowType: sb.AuthFlowType.implicit,
        ),
      );
      addTearDown(client.dispose);

      final ts = DateTime.now().toUtc().millisecondsSinceEpoch;
      final email = 'srp.f052.$ts@gmail.com';
      final password = 'SrpAa1!${UuidV4Generator().nextId()}';
      final authRes = await client.auth.signUp(
        email: email,
        password: password,
      );
      expect(authRes.session, isNotNull);

      final gateway = SupabaseAiGateway(client: client);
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
        excludedIngredients: const ['thịt', 'cá'],
      );

      final events = await gateway.streamSuggestion(request).toList();
      final errors = events.whereType<AiStreamErrorEvent>().toList();
      expect(
        errors,
        isEmpty,
        reason: errors.isEmpty
            ? ''
            : '${errors.first.code}: ${errors.first.message}',
      );

      expect(events.whereType<AiStreamDeltaEvent>(), isNotEmpty);
      final results = events.whereType<AiStreamResultEvent>().toList();
      expect(results, hasLength(1));
      expect(events.whereType<AiStreamDoneEvent>(), hasLength(1));

      final dish = results.single.dish;
      expect(dish.estimatedMinutes, lessThanOrEqualTo(20));
      expect(dish.findViolatedExclusions(const ['thịt', 'cá']), isEmpty);
      expect(dish.missingIngredients, isNotEmpty);
    },
    skip: skipLiveAi,
    timeout: const Timeout(Duration(seconds: 60)),
  );
}
