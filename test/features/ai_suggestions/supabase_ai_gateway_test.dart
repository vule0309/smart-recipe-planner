import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_recipe_planner/core/quantity/exact_quantity.dart';
import 'package:smart_recipe_planner/core/quantity/measurement_unit.dart';
import 'package:smart_recipe_planner/features/ai_suggestions/data/supabase_ai_gateway.dart';
import 'package:smart_recipe_planner/features/ai_suggestions/domain/ai_suggestion_contract.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

void main() {
  test(
    'SupabaseAiGateway streams chunked SSE events from HTTP server',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((req) async {
        expect(req.uri.path, '/functions/v1/suggest-recipe');
        expect(req.headers.value('authorization'), 'Bearer test-jwt');
        expect(req.headers.value('apikey'), 'test-anon');

        req.response.statusCode = 200;
        req.response.headers.contentType = ContentType(
          'text',
          'event-stream',
          charset: 'utf-8',
        );
        req.response.bufferOutput = false;

        req.response.write(
          'event: progress\ndata: {"message":"Đang xử lý..."}\n\n',
        );
        await req.response.flush();
        await Future<void>.delayed(const Duration(milliseconds: 20));

        req.response.write('event: delta\ndata: {"textChunk":"Đậu phụ "}\n\n');
        await req.response.flush();
        await Future<void>.delayed(const Duration(milliseconds: 20));

        final dishJson = jsonEncode({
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
            'steps': ['Xào cà rốt với đậu phụ.'],
          },
        });
        req.response.write('event: result\ndata: $dishJson\n\n');
        req.response.write(
          'event: done\ndata: {"model":"gemini-3.8-flash"}\n\n',
        );
        await req.response.close();
      });

      final client = sb.SupabaseClient(
        'http://127.0.0.1:${server.port}',
        'test-anon',
        authOptions: const sb.AuthClientOptions(
          authFlowType: sb.AuthFlowType.implicit,
        ),
      );
      // Inject a mock session token by setting accessToken via fake auth?
      // Actually SupabaseClient.auth.currentSession is read-only unless signed in;
      // so for unauthenticated client we verify unauthorized error event first!
      addTearDown(client.dispose);

      final gateway = SupabaseAiGateway(
        client: client,
        baseUrl: 'http://127.0.0.1:${server.port}',
        anonKey: 'test-anon',
        accessTokenProvider: () => 'test-jwt',
      );
      final req = AiSuggestionRequest(
        availableIngredients: [
          AiPantryItemInput(
            ingredientId: 'ing-carrot',
            name: 'Cà rốt',
            quantity: ExactQuantity.fromDecimal(100, MeasurementUnit.gram),
          ),
        ],
        servings: 2,
        maxMinutes: 20,
        dietaryPreference: 'Món chay',
        excludedIngredients: ['thịt', 'cá'],
      );

      final events = await gateway.streamSuggestion(req).toList();
      expect(events, hasLength(4));
      expect(events[0], isA<AiStreamProgressEvent>());
      expect(events[1], isA<AiStreamDeltaEvent>());
      expect(events[2], isA<AiStreamResultEvent>());
      expect(
        (events[2] as AiStreamResultEvent).dish.name,
        'Đậu phụ xào cà rốt',
      );
      expect(events[3], isA<AiStreamDoneEvent>());
    },
  );
}
