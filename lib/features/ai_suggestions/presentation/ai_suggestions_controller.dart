import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../../core/config/supabase_config.dart';
import '../../../core/errors/app_failure.dart';
import '../../../core/errors/result.dart';
import '../../../core/network/network_checker.dart';
import '../../../core/ownership/owner_context.dart';
import '../../../core/ownership/owner_context_notifier.dart';
import '../../../core/time/local_date.dart';
import '../../pantry/data/drift_pantry_repository.dart';
import '../../pantry/domain/ingredient.dart';
import '../../pantry/presentation/pantry_controller.dart';
import '../../recipes/data/drift_recipe_repository.dart';
import '../../recipes/domain/recipe.dart';
import '../data/supabase_ai_gateway.dart';
import '../domain/ai_dish_pantry_reconciler.dart';
import '../domain/ai_gateway.dart';
import '../domain/ai_suggestion_contract.dart';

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

/// Provides connectivity checks before starting online-only AI requests.
final networkCheckerProvider = Provider<NetworkChecker>((ref) {
  return const IoNetworkChecker();
});

/// Lifecycle states of an AI suggestion request.
enum AiSuggestionStatus {
  idle,
  checkingNetwork,
  streaming,
  completed,
  cancelled,
  error,
}

/// Immutable UI state for AI suggestion streaming, cancellation, and errors.
class AiSuggestionsState {
  const AiSuggestionsState({
    this.status = AiSuggestionStatus.idle,
    this.progressMessage,
    this.progressValue,
    this.streamedText = '',
    this.resultDish,
    this.editableIngredients = const [],
    this.excludedViolations = const [],
    this.errorMessage,
    this.errorCode,
    this.canRetry = false,
    this.lastRequest,
    this.modelName,
    this.latencyMs,
    this.isSaving = false,
    this.savedRecipe,
    this.saveErrorMessage,
  });

  final AiSuggestionStatus status;
  final String? progressMessage;
  final double? progressValue;
  final String streamedText;
  final AiSuggestedDish? resultDish;
  final List<AiEditableDishIngredient> editableIngredients;
  final List<String> excludedViolations;
  final String? errorMessage;
  final String? errorCode;
  final bool canRetry;
  final AiSuggestionRequest? lastRequest;
  final String? modelName;
  final int? latencyMs;
  final bool isSaving;
  final Recipe? savedRecipe;
  final String? saveErrorMessage;

  bool get isBusy =>
      status == AiSuggestionStatus.checkingNetwork ||
      status == AiSuggestionStatus.streaming;

  AiSuggestionsState copyWith({
    AiSuggestionStatus? status,
    String? progressMessage,
    bool clearProgressMessage = false,
    double? progressValue,
    bool clearProgressValue = false,
    String? streamedText,
    AiSuggestedDish? resultDish,
    bool clearResultDish = false,
    List<AiEditableDishIngredient>? editableIngredients,
    List<String>? excludedViolations,
    String? errorMessage,
    bool clearErrorMessage = false,
    String? errorCode,
    bool clearErrorCode = false,
    bool? canRetry,
    AiSuggestionRequest? lastRequest,
    String? modelName,
    bool clearModelName = false,
    int? latencyMs,
    bool clearLatencyMs = false,
    bool? isSaving,
    Recipe? savedRecipe,
    bool clearSavedRecipe = false,
    String? saveErrorMessage,
    bool clearSaveErrorMessage = false,
  }) {
    return AiSuggestionsState(
      status: status ?? this.status,
      progressMessage: clearProgressMessage
          ? null
          : (progressMessage ?? this.progressMessage),
      progressValue: clearProgressValue
          ? null
          : (progressValue ?? this.progressValue),
      streamedText: streamedText ?? this.streamedText,
      resultDish: clearResultDish ? null : (resultDish ?? this.resultDish),
      editableIngredients: editableIngredients ?? this.editableIngredients,
      excludedViolations: excludedViolations ?? this.excludedViolations,
      errorMessage: clearErrorMessage
          ? null
          : (errorMessage ?? this.errorMessage),
      errorCode: clearErrorCode ? null : (errorCode ?? this.errorCode),
      canRetry: canRetry ?? this.canRetry,
      lastRequest: lastRequest ?? this.lastRequest,
      modelName: clearModelName ? null : (modelName ?? this.modelName),
      latencyMs: clearLatencyMs ? null : (latencyMs ?? this.latencyMs),
      isSaving: isSaving ?? this.isSaving,
      savedRecipe: clearSavedRecipe ? null : (savedRecipe ?? this.savedRecipe),
      saveErrorMessage: clearSaveErrorMessage
          ? null
          : (saveErrorMessage ?? this.saveErrorMessage),
    );
  }
}

/// Manages AI suggestion form submissions, offline blocking, and SSE streaming.
class AiSuggestionsController extends Notifier<AiSuggestionsState> {
  StreamSubscription<AiStreamEvent>? _subscription;
  int _generation = 0;

  @override
  AiSuggestionsState build() {
    ref.watch(ownerContextProvider);
    ref.onDispose(() {
      _generation++;
      unawaited(_subscription?.cancel());
      _subscription = null;
    });
    return const AiSuggestionsState();
  }

  /// Validates [request], checks connectivity, and streams events from the AI gateway.
  Future<void> generateSuggestion(AiSuggestionRequest request) async {
    try {
      request.validate();
    } on ValidationFailure catch (e) {
      state = state.copyWith(
        status: AiSuggestionStatus.error,
        errorMessage: e.message,
        errorCode: e.code ?? 'validation_error',
        canRetry: false,
        lastRequest: request,
      );
      return;
    }

    final owner = ref.read(ownerContextProvider);
    final currentGen = ++_generation;
    await _cancelActiveSubscription();
    if (!_isCurrent(owner, currentGen)) return;

    state = AiSuggestionsState(
      status: AiSuggestionStatus.checkingNetwork,
      progressMessage: 'Đang kiểm tra kết nối mạng...',
      lastRequest: request,
    );

    final hasNetwork = await ref.read(networkCheckerProvider).hasConnection();
    if (!_isCurrent(owner, currentGen)) return;

    if (!hasNetwork) {
      state = state.copyWith(
        status: AiSuggestionStatus.error,
        clearProgressMessage: true,
        clearProgressValue: true,
        errorCode: 'offline',
        errorMessage: 'Đang ngoại tuyến. Không thể tạo gợi ý AI mới khi không có kết nối mạng.',
        canRetry: true,
      );
      return;
    }

    state = state.copyWith(
      status: AiSuggestionStatus.streaming,
      progressMessage: 'Đang gửi yêu cầu tới AI...',
      clearProgressValue: true,
      clearErrorMessage: true,
      clearErrorCode: true,
    );

    final gateway = ref.read(aiSuggestionGatewayProvider);
    final stream = gateway.streamSuggestion(request);

    _subscription = stream.listen(
      (event) {
        if (!_isCurrent(owner, currentGen)) return;
        _handleStreamEvent(event, request);
      },
      onError: (Object err) {
        if (!_isCurrent(owner, currentGen)) return;
        state = state.copyWith(
          status: AiSuggestionStatus.error,
          clearProgressMessage: true,
          clearProgressValue: true,
          errorCode: 'stream_error',
          errorMessage: 'Lỗi khi nhận dữ liệu AI: $err',
          canRetry: true,
        );
      },
      onDone: () {
        if (!_isCurrent(owner, currentGen)) return;
        _subscription = null;
        if (state.status == AiSuggestionStatus.streaming) {
          if (state.resultDish != null) {
            state = state.copyWith(
              status: AiSuggestionStatus.completed,
              clearProgressMessage: true,
              progressValue: 1.0,
            );
          } else {
            state = state.copyWith(
              status: AiSuggestionStatus.error,
              clearProgressMessage: true,
              clearProgressValue: true,
              errorCode: 'incomplete_stream',
              errorMessage:
                  'Luồng phản hồi AI kết thúc trước khi có món ăn hoàn chỉnh.',
              canRetry: true,
            );
          }
        }
      },
      cancelOnError: false,
    );
  }

  /// Cancels the active AI stream if one is in progress.
  Future<void> cancel() async {
    _generation++;
    if (state.isBusy) {
      state = state.copyWith(
        status: AiSuggestionStatus.cancelled,
        progressMessage: 'Đã hủy yêu cầu gợi ý AI.',
        clearProgressValue: true,
        canRetry: state.lastRequest != null,
      );
    }
    await _cancelActiveSubscription();
  }

  /// Retries the most recent valid AI suggestion request.
  Future<void> retry() async {
    final request = state.lastRequest;
    if (request == null) return;
    await generateSuggestion(request);
  }

  static const _reconciler = AiDishPantryReconciler();

  /// Updates an ingredient row after user mapping or quantity editing.
  void updateIngredientAt(int index, AiEditableDishIngredient updated) {
    if (index < 0 || index >= state.editableIngredients.length) return;
    final next = List<AiEditableDishIngredient>.of(state.editableIngredients);
    next[index] = updated;
    state = state.copyWith(
      editableIngredients: next,
      excludedViolations: state.resultDish?.findViolatedExclusions(
        state.lastRequest?.excludedIngredients ?? const [],
        mappedNames: next.map((item) => item.displayName),
      ),
      clearSaveErrorMessage: true,
    );
  }

  /// Validates mappings/quantities, creates missing canonical ingredients if needed,
  /// and saves the completed AI dish into the local recipe notebook.
  Future<Result<Recipe>> saveDishToNotebook() async {
    final dish = state.resultDish;
    if (state.status != AiSuggestionStatus.completed || dish == null) {
      const failure = ValidationFailure(
        'Chỉ có thể lưu món ăn khi AI đã gợi ý hoàn chỉnh.',
      );
      state = state.copyWith(saveErrorMessage: failure.message);
      return const FailureResult(failure);
    }
    if (state.isSaving) {
      return const FailureResult(
        ValidationFailure('Đang lưu món ăn, vui lòng đợi.'),
      );
    }
    if (state.savedRecipe != null) {
      return Success(state.savedRecipe!);
    }
    if (state.excludedViolations.isNotEmpty) {
      final failure = ValidationFailure(
        'Món có thành phần cần tránh (${state.excludedViolations.join(', ')}). '
        'Hãy yêu cầu AI gợi ý món khác.',
      );
      state = state.copyWith(saveErrorMessage: failure.message);
      return FailureResult(failure);
    }

    final lots = ref.read(pantryLotsProvider).value ?? const [];
    final reconciliation = _reconciler.reconcile(
      ingredients: state.editableIngredients,
      pantryLots: lots,
      today: LocalDate.today(),
    );
    if (!reconciliation.canSave) {
      final firstIssue = reconciliation.incompleteItems.firstOrNull;
      final msg = firstIssue == null
          ? 'Món ăn cần có ít nhất một nguyên liệu trước khi lưu.'
          : 'Vui lòng bổ sung định lượng/đơn vị hợp lệ trước khi lưu (${firstIssue.displayName}: ${firstIssue.reason}).';
      state = state.copyWith(saveErrorMessage: msg);
      return FailureResult(ValidationFailure(msg));
    }

    final owner = ref.read(ownerContextProvider);
    final generation = _generation;
    final updatedEditable = List<AiEditableDishIngredient>.of(
      state.editableIngredients,
    );
    const staleSave = FailureResult<Recipe>(
      ConflictFailure('Phiên hoặc gợi ý đã thay đổi trong lúc lưu.'),
    );
    state = state.copyWith(isSaving: true, clearSaveErrorMessage: true);

    try {
      final pantryRepo = ref.read(pantryRepositoryProvider);
      final recipeRepo = ref.read(recipeRepositoryProvider);
      final existingCatalog = await pantryRepo.listIngredients();
      if (!_isCurrent(owner, generation)) return staleSave;
      final catalogByNormalized = {
        for (final ing in existingCatalog) ing.normalizedName: ing,
      };

      final drafts = <RecipeIngredientDraft>[];

      for (var i = 0; i < updatedEditable.length; i++) {
        final item = updatedEditable[i];
        var matched = item.matchedIngredient;

        if (!item.isOptional && matched == null && item.quantity != null) {
          final normalized = Ingredient.normalizeName(item.name);
          matched = catalogByNormalized[normalized];
          if (matched == null) {
            matched = await pantryRepo.createIngredient(
              name: item.name,
              defaultUnit: item.quantity!.unit,
            );
            if (!_isCurrent(owner, generation)) return staleSave;
            catalogByNormalized[matched.normalizedName] = matched;
          }
          updatedEditable[i] = item.copyWith(matchedIngredient: matched);
        }

        drafts.add(
          RecipeIngredientDraft(
            ingredientId: matched?.id,
            displayName: matched?.name ?? item.name,
            quantity: item.quantity,
            isOptional: item.isOptional,
            note: item.note,
          ),
        );
      }

      final created = await recipeRepo.createRecipe(
        RecipeDraft(
          name: dish.name,
          baseServings: dish.servings,
          estimatedMinutes: dish.estimatedMinutes,
          source: RecipeSource.ai,
          ingredients: drafts,
          steps: dish.steps,
        ),
      );
      if (!_isCurrent(owner, generation)) return staleSave;

      state = state.copyWith(
        isSaving: false,
        savedRecipe: created,
        editableIngredients: updatedEditable,
        clearSaveErrorMessage: true,
      );
      return Success(created);
    } on AppFailure catch (e) {
      if (!_isCurrent(owner, generation)) return staleSave;
      state = state.copyWith(isSaving: false, saveErrorMessage: e.message);
      return FailureResult(e);
    } catch (e) {
      if (!_isCurrent(owner, generation)) return staleSave;
      final failure = StorageFailure('Không thể lưu món AI vào sổ tay: $e');
      state = state.copyWith(
        isSaving: false,
        saveErrorMessage: failure.message,
      );
      return FailureResult(failure);
    }
  }

  /// Resets the current result/error state back to idle.
  void reset() {
    _generation++;
    unawaited(_cancelActiveSubscription());
    state = const AiSuggestionsState();
  }

  Future<void> _cancelActiveSubscription() async {
    final sub = _subscription;
    _subscription = null;
    if (sub != null) {
      await sub.cancel();
    }
  }

  bool _isCurrent(OwnerContext? owner, int generation) =>
      ref.mounted &&
      _generation == generation &&
      ref.read(ownerContextProvider) == owner;

  void _handleStreamEvent(AiStreamEvent event, AiSuggestionRequest request) {
    switch (event) {
      case AiStreamProgressEvent(:final message, :final progress):
        state = state.copyWith(
          progressMessage: message,
          progressValue: progress,
        );
      case AiStreamDeltaEvent(:final textChunk):
        state = state.copyWith(streamedText: '${state.streamedText}$textChunk');
      case AiStreamResultEvent(:final dish):
        final catalog = ref.read(pantryIngredientsProvider).value ?? const [];
        final mapped = _reconciler.mapDishIngredients(
          dish: dish,
          catalog: catalog,
        );
        final violations = dish.findViolatedExclusions(
          request.excludedIngredients,
          mappedNames: mapped.map((item) => item.displayName),
        );
        state = state.copyWith(
          resultDish: dish,
          editableIngredients: mapped,
          excludedViolations: violations,
          clearSavedRecipe: true,
          clearSaveErrorMessage: true,
        );
      case AiStreamDoneEvent(:final model, :final latencyMs):
        if (state.resultDish != null) {
          state = state.copyWith(
            status: AiSuggestionStatus.completed,
            clearProgressMessage: true,
            progressValue: 1.0,
            modelName: model,
            latencyMs: latencyMs,
          );
        } else {
          state = state.copyWith(
            status: AiSuggestionStatus.error,
            clearProgressMessage: true,
            clearProgressValue: true,
            errorCode: 'missing_result',
            errorMessage: 'AI hoàn tất nhưng chưa trả về công thức hợp lệ. Vui lòng thử lại.',
            canRetry: true,
          );
        }
      case AiStreamErrorEvent(:final code, :final message, :final retryable):
        state = state.copyWith(
          status: AiSuggestionStatus.error,
          clearProgressMessage: true,
          clearProgressValue: true,
          errorCode: code,
          errorMessage: message,
          canRetry: retryable,
        );
    }
  }
}

final aiSuggestionsControllerProvider =
    NotifierProvider<AiSuggestionsController, AiSuggestionsState>(
      AiSuggestionsController.new,
    );

/// Computes real-time pantry availability and missing amounts for the
/// currently mapped AI dish ingredients using local business rules.
final aiReconciliationProvider = Provider<AiReconciliationResult?>((ref) {
  final aiState = ref.watch(aiSuggestionsControllerProvider);
  if (aiState.resultDish == null) return null;
  final lots = ref.watch(pantryLotsProvider).value ?? const [];
  return const AiDishPantryReconciler().reconcile(
    ingredients: aiState.editableIngredients,
    pantryLots: lots,
    today: LocalDate.today(),
  );
});
