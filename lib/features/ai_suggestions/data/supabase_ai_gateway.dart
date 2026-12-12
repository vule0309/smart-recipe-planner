import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../../core/config/supabase_config.dart';
import '../domain/ai_gateway.dart';
import '../domain/ai_sse_parser.dart';
import '../domain/ai_suggestion_contract.dart';

/// Streams AI recipe suggestions from the Supabase `suggest-recipe` Edge Function
/// using the active user's JWT and `dart:io` [HttpClient] for true chunked SSE.
class SupabaseAiGateway implements AiSuggestionGateway {
  SupabaseAiGateway({
    required this._client,
    String? baseUrl,
    String? anonKey,
    this._accessTokenProvider,
    this._parser = const AiSseParser(),
  }) : _baseUrl = baseUrl ?? SupabaseConfig.url,
       _anonKey = anonKey ?? SupabaseConfig.anonKey;

  final sb.SupabaseClient _client;
  final String _baseUrl;
  final String _anonKey;
  final String? Function()? _accessTokenProvider;
  final AiSseParser _parser;

  @override
  Stream<AiStreamEvent> streamSuggestion(AiSuggestionRequest request) {
    final controller = StreamController<AiStreamEvent>();
    HttpClient? httpClient;
    StreamSubscription<AiStreamEvent>? parseSub;
    var cancelled = false;

    controller.onCancel = () async {
      cancelled = true;
      await parseSub?.cancel();
      httpClient?.close(force: true);
    };

    () async {
      try {
        final accessToken =
            _accessTokenProvider?.call() ??
            _client.auth.currentSession?.accessToken;
        if (accessToken == null || accessToken.isEmpty) {
          controller.add(
            const AiStreamErrorEvent(
              code: 'unauthorized',
              message: 'Vui lòng đăng nhập để sử dụng gợi ý AI.',
              retryable: false,
            ),
          );
          await controller.close();
          return;
        }

        final bodyJson = jsonEncode(request.toJson());
        final uri = Uri.parse('$_baseUrl/functions/v1/suggest-recipe');
        httpClient = HttpClient()
          ..connectionTimeout = const Duration(seconds: 15);

        final httpReq = await httpClient!.postUrl(uri);
        httpReq.headers
          ..set(HttpHeaders.authorizationHeader, 'Bearer $accessToken')
          ..set('apikey', _anonKey)
          ..set(
            HttpHeaders.contentTypeHeader,
            'application/json; charset=utf-8',
          )
          ..set(HttpHeaders.acceptHeader, 'text/event-stream');
        httpReq.add(utf8.encode(bodyJson));

        final httpRes = await httpReq.close();
        if (cancelled) return;

        if (httpRes.statusCode != 200) {
          final errBody = await utf8.decoder.bind(httpRes).join();
          var code = 'http_${httpRes.statusCode}';
          var message = 'Yêu cầu AI thất bại (${httpRes.statusCode}).';
          try {
            final parsed = jsonDecode(errBody);
            if (parsed is Map<String, dynamic>) {
              code = (parsed['code'] as String?) ?? code;
              message = (parsed['message'] as String?) ?? message;
            }
          } catch (_) {
            if (errBody.trim().isNotEmpty) {
              message = '$message ${errBody.trim()}';
            }
          }
          controller.add(
            AiStreamErrorEvent(
              code: code,
              message: message,
              retryable: httpRes.statusCode >= 500 || httpRes.statusCode == 429,
            ),
          );
          await controller.close();
          httpClient?.close();
          return;
        }

        parseSub = _parser
            .parseBytes(httpRes)
            .listen(
              (event) {
                if (!controller.isClosed) {
                  controller.add(event);
                }
              },
              onError: (Object err) {
                if (!controller.isClosed) {
                  controller.add(
                    AiStreamErrorEvent(
                      code: 'stream_error',
                      message: 'Mất kết nối khi đang nhận gợi ý AI: $err',
                    ),
                  );
                }
              },
              onDone: () async {
                httpClient?.close();
                if (!controller.isClosed) {
                  await controller.close();
                }
              },
            );
      } on SocketException catch (e) {
        if (!controller.isClosed && !cancelled) {
          controller.add(
            AiStreamErrorEvent(
              code: 'network_error',
              message: 'Không có kết nối mạng để gọi AI: ${e.message}',
            ),
          );
          await controller.close();
        }
        httpClient?.close(force: true);
      } catch (e) {
        if (!controller.isClosed && !cancelled) {
          controller.add(
            AiStreamErrorEvent(
              code: 'ai_client_error',
              message: 'Lỗi gọi AI: $e',
            ),
          );
          await controller.close();
        }
        httpClient?.close(force: true);
      }
    }();

    return controller.stream;
  }
}

class _UnconfiguredAiGateway implements AiSuggestionGateway {
  @override
  Stream<AiStreamEvent> streamSuggestion(AiSuggestionRequest request) async* {
    yield const AiStreamErrorEvent(
      code: 'supabase_not_configured',
      message: 'Chưa cấu hình kết nối Supabase cho tính năng AI.',
      retryable: false,
    );
  }
}

/// Provides the active [AiSuggestionGateway] for streaming recipe suggestions.
final aiSuggestionGatewayProvider = Provider<AiSuggestionGateway>((ref) {
  if (SupabaseConfig.isConfigured) {
    return SupabaseAiGateway(client: sb.Supabase.instance.client);
  }
  return _UnconfiguredAiGateway();
});
