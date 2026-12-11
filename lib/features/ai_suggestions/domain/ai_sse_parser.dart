import 'dart:async';
import 'dart:convert';

import '../../../core/errors/app_failure.dart';
import 'ai_suggestion_contract.dart';

/// Parses Server-Sent Events (`text/event-stream`) from arbitrary UTF-8 byte
/// chunks into typed [AiStreamEvent] instances without assuming chunk alignment.
class AiSseParser {
  const AiSseParser();

  Stream<AiStreamEvent> parseBytes(Stream<List<int>> byteStream) async* {
    final buffer = StringBuffer();
    await for (final chunk in utf8.decoder.bind(byteStream)) {
      buffer.write(chunk.replaceAll('\r\n', '\n').replaceAll('\r', '\n'));
      var current = buffer.toString();
      var separatorIndex = current.indexOf('\n\n');
      while (separatorIndex != -1) {
        final rawFrame = current.substring(0, separatorIndex);
        current = current.substring(separatorIndex + 2);
        final event = _parseFrame(rawFrame);
        if (event != null) {
          yield event;
        }
        separatorIndex = current.indexOf('\n\n');
      }
      buffer
        ..clear()
        ..write(current);
    }

    final trailing = buffer.toString().trim();
    if (trailing.isNotEmpty) {
      final event = _parseFrame(trailing);
      if (event != null) {
        yield event;
      }
    }
  }

  AiStreamEvent? _parseFrame(String rawFrame) {
    final trimmed = rawFrame.trim();
    if (trimmed.isEmpty) return null;

    var eventName = 'message';
    final dataLines = <String>[];

    for (final line in rawFrame.split('\n')) {
      if (line.isEmpty || line.startsWith(':')) continue;
      if (line.startsWith('event:')) {
        eventName = line.substring(6).trim();
      } else if (line.startsWith('data:')) {
        var value = line.substring(5);
        if (value.startsWith(' ')) {
          value = value.substring(1);
        }
        dataLines.add(value);
      }
    }

    if (dataLines.isEmpty) return null;
    final dataText = dataLines.join('\n');

    try {
      final decoded = jsonDecode(dataText);
      if (decoded is! Map<String, dynamic>) {
        return const AiStreamErrorEvent(
          code: 'invalid_sse_payload',
          message: 'Dữ liệu sự kiện AI không đúng định dạng JSON.',
        );
      }
      return parseEventPayload(eventName, decoded);
    } on FormatException catch (e) {
      return AiStreamErrorEvent(
        code: 'invalid_sse_json',
        message: 'Không đọc được JSON từ sự kiện AI: ${e.message}',
      );
    } on AppFailure catch (e) {
      return AiStreamErrorEvent(
        code: e.code ?? 'invalid_ai_schema',
        message: e.message,
      );
    }
  }

  /// Converts a decoded JSON event payload into a typed [AiStreamEvent].
  AiStreamEvent parseEventPayload(
    String eventName,
    Map<String, dynamic> payload,
  ) {
    switch (eventName) {
      case 'progress':
        return AiStreamProgressEvent(
          message:
              (payload['message'] as String?)?.trim() ?? 'Đang xử lý gợi ý...',
          progress: (payload['progress'] as num?)?.toDouble(),
        );
      case 'delta':
        return AiStreamDeltaEvent(
          textChunk: payload['textChunk'] as String? ?? '',
        );
      case 'result':
        final dishJson = payload['dish'];
        if (dishJson is! Map<String, dynamic>) {
          throw const ValidationFailure(
            'Sự kiện result thiếu đối tượng dish hợp lệ.',
            code: 'invalid_ai_schema',
          );
        }
        return AiStreamResultEvent(dish: AiSuggestedDish.fromJson(dishJson));
      case 'done':
        return AiStreamDoneEvent(
          model: payload['model'] as String?,
          latencyMs: (payload['latencyMs'] as num?)?.toInt(),
        );
      case 'error':
        return AiStreamErrorEvent(
          code: (payload['code'] as String?)?.trim() ?? 'ai_error',
          message:
              (payload['message'] as String?)?.trim() ??
              'Không thể tạo gợi ý món ăn.',
          retryable: payload['retryable'] as bool? ?? true,
        );
      default:
        return AiStreamErrorEvent(
          code: 'unknown_sse_event',
          message: 'Sự kiện AI không hỗ trợ: $eventName',
        );
    }
  }
}
