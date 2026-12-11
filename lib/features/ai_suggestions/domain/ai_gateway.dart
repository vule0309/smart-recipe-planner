import 'ai_suggestion_contract.dart';

/// Pure-Dart gateway for streaming recipe suggestions from the authenticated backend.
abstract interface class AiSuggestionGateway {
  Stream<AiStreamEvent> streamSuggestion(AiSuggestionRequest request);
}
