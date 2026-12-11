import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_recipe_planner/features/sync/data/supabase_sync_gateway.dart';
import 'package:smart_recipe_planner/features/sync/domain/outbox_entry.dart';
import 'package:smart_recipe_planner/features/sync/domain/sync_remote_gateway.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test(
    'uploads referenced owner starter ingredients before recipe children',
    () async {
      final requests =
          <({String method, Uri url, String body, String? prefer})>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final subscription = server.listen((request) async {
        final body = await utf8.decoder.bind(request).join();
        requests.add((
          method: request.method,
          url: request.uri,
          body: body,
          prefer: request.headers.value('prefer'),
        ));
        request.response.headers.contentType = ContentType.json;
        request.response.write('[]');
        await request.response.close();
      });
      final client = SupabaseClient(
        'http://127.0.0.1:${server.port}',
        'test-key',
      );
      addTearDown(() async {
        await client.dispose();
        await server.close(force: true);
        await subscription.cancel();
      });
      final now = DateTime.now().toUtc();
      final result = await SupabaseSyncGateway(client).pushOperation(
        ownerId: 'owner-a',
        entry: OutboxEntry(
          operationId: 'op',
          ownerId: 'owner-a',
          aggregateType: 'recipe',
          aggregateId: 'recipe',
          operationType: 'create',
          payloadVersion: 1,
          status: OutboxStatus.pending,
          retryCount: 0,
          createdAtUtc: now,
          updatedAtUtc: now,
          payloadJson: jsonEncode({
            'name': 'Món thử',
            'baseServings': 2,
            'source': 'manual',
            'ingredients': [
              {
                'id': 'i1',
                'ingredientId': 'starter_owner-a_pork',
                'displayName': 'Thịt heo',
              },
              {
                'id': 'i2',
                'ingredientId': 'starter_owner-b_tomato',
                'displayName': 'Khác chủ',
              },
            ],
            'steps': [
              {'id': 's1', 'stepNumber': 1, 'instruction': 'Nấu chín'},
            ],
          }),
        ),
      );
      expect(
        result.outcome,
        SyncPushOutcome.accepted,
        reason: result.errorMessage,
      );
      final seedRequest = requests.singleWhere(
        (r) => r.url.path.endsWith('/ingredients'),
      );
      final seeds = jsonDecode(seedRequest.body) as List;
      expect(seeds, hasLength(1));
      expect(seeds.single['id'], 'starter_owner-a_pork');
      expect(seeds.single['owner_id'], 'owner-a');
      expect(seedRequest.prefer, contains('resolution=ignore-duplicates'));
      final recipeWrite = requests.firstWhere(
        (r) => r.method == 'POST' && r.url.path.endsWith('/recipes'),
      );
      expect(
        requests.indexOf(seedRequest),
        lessThan(requests.indexOf(recipeWrite)),
      );
      expect(
        requests.any(
          (r) => r.method == 'POST' && r.url.path.endsWith('/recipe_steps'),
        ),
        isTrue,
      );
    },
  );
}
