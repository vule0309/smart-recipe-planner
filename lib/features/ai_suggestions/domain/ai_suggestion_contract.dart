import '../../../core/errors/app_failure.dart';
import '../../../core/quantity/exact_quantity.dart';
import '../../../core/quantity/measurement_unit.dart';

/// Supported AI suggestion contract version shared with the Edge Function.
const int aiSuggestionContractVersion = 1;

/// Distinguishes whether a missing ingredient is absent or only partially in stock.
enum AiMissingStatus {
  none,
  partial,
  full;

  static AiMissingStatus fromCode(String code) {
    return switch (code.trim().toLowerCase()) {
      'none' => AiMissingStatus.none,
      'partial' => AiMissingStatus.partial,
      'full' => AiMissingStatus.full,
      _ => throw ValidationFailure(
        'Trạng thái thiếu nguyên liệu không hợp lệ: $code',
        code: 'invalid_missing_status',
      ),
    };
  }
}

/// Pantry ingredient item sent from the app to the AI Edge Function.
class AiPantryItemInput {
  const AiPantryItemInput({
    required this.ingredientId,
    required this.name,
    required this.quantity,
  });

  final String ingredientId;
  final String name;
  final ExactQuantity quantity;

  Map<String, dynamic> toJson() => {
    'ingredientId': ingredientId,
    'name': name,
    'quantity': quantity.toDouble(),
    'unit': quantity.unit.code,
  };
}

/// Request payload sent to the authenticated `suggest-recipe` Edge Function.
class AiSuggestionRequest {
  const AiSuggestionRequest({
    required this.availableIngredients,
    required this.servings,
    required this.maxMinutes,
    this.dietaryPreference,
    this.excludedIngredients = const [],
    this.note,
  });

  final List<AiPantryItemInput> availableIngredients;
  final int servings;
  final int maxMinutes;

  /// User dietary style or requirement (e.g. "Món chay", "Ít dầu mỡ").
  final String? dietaryPreference;

  /// Ingredients or categories to strictly avoid (e.g. ["thịt", "cá"]).
  final List<String> excludedIngredients;

  final String? note;

  /// Validates request invariants before calling the backend.
  void validate() {
    if (servings <= 0 || servings > 20) {
      throw const ValidationFailure('Số người ăn phải từ 1 đến 20.');
    }
    if (maxMinutes <= 0 || maxMinutes > 480) {
      throw const ValidationFailure(
        'Thời gian nấu tối đa phải từ 1 đến 480 phút.',
      );
    }
    if (availableIngredients.isEmpty &&
        (dietaryPreference == null || dietaryPreference!.trim().isEmpty)) {
      throw const ValidationFailure(
        'Vui lòng chọn ít nhất 1 nguyên liệu hoặc nhập yêu cầu món ăn.',
      );
    }
  }

  Map<String, dynamic> toJson() {
    validate();
    return {
      'contractVersion': aiSuggestionContractVersion,
      'servings': servings,
      'maxMinutes': maxMinutes,
      'availableIngredients': availableIngredients
          .map((item) => item.toJson())
          .toList(growable: false),
      if (dietaryPreference != null && dietaryPreference!.trim().isNotEmpty)
        'dietaryPreference': dietaryPreference!.trim(),
      'excludedIngredients': excludedIngredients
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList(growable: false),
      if (note != null && note!.trim().isNotEmpty) 'note': note!.trim(),
    };
  }
}

/// Ingredient line inside an AI-suggested dish.
class AiDishIngredient {
  const AiDishIngredient({
    required this.name,
    this.matchedIngredientId,
    this.quantityMillis,
    this.unit,
    this.rawUnit,
    this.isOptional = false,
    this.note,
  });

  factory AiDishIngredient.fromJson(Map<String, dynamic> json) {
    final name = (json['name'] as String?)?.trim() ?? '';
    if (name.isEmpty) {
      throw const ValidationFailure(
        'Nguyên liệu gợi ý bị thiếu tên.',
        code: 'invalid_ai_ingredient',
      );
    }
    final rawQty = json['quantity'];
    final rawUnit = (json['unit'] as String?)?.trim();
    final parsedUnit = _tryParseUnit(rawUnit);
    final int? qtyMillis;
    if (rawQty is num && rawQty > 0) {
      qtyMillis = (rawQty * ExactQuantity.scale).round();
    } else {
      qtyMillis = null;
    }

    return AiDishIngredient(
      matchedIngredientId: (json['matchedIngredientId'] as String?)?.trim(),
      name: name,
      quantityMillis: qtyMillis,
      unit: parsedUnit,
      rawUnit: rawUnit,
      isOptional: json['isOptional'] as bool? ?? false,
      note: (json['note'] as String?)?.trim(),
    );
  }

  final String? matchedIngredientId;
  final String name;
  final int? quantityMillis;
  final MeasurementUnit? unit;
  final String? rawUnit;
  final bool isOptional;
  final String? note;

  bool get hasValidQuantityAndUnit =>
      quantityMillis != null && quantityMillis! > 0 && unit != null;

  ExactQuantity? get quantity => hasValidQuantityAndUnit
      ? ExactQuantity.fromMillis(quantityMillis!, unit!)
      : null;
}

/// Missing or partially missing ingredient reported by AI.
class AiMissingIngredient {
  const AiMissingIngredient({
    required this.name,
    required this.missingMillis,
    required this.missingStatus,
    this.ingredientId,
    this.unit,
    this.rawUnit,
  });

  factory AiMissingIngredient.fromJson(Map<String, dynamic> json) {
    final name = (json['name'] as String?)?.trim() ?? '';
    if (name.isEmpty) {
      throw const ValidationFailure(
        'Nguyên liệu cần bổ sung bị thiếu tên.',
        code: 'invalid_ai_missing_ingredient',
      );
    }
    final statusRaw = (json['missingStatus'] as String?)?.trim() ?? '';
    final status = AiMissingStatus.fromCode(statusRaw);
    if (status == AiMissingStatus.none) {
      throw const ValidationFailure(
        'Nguyên liệu cần bổ sung phải có trạng thái partial hoặc full.',
        code: 'invalid_ai_missing_status',
      );
    }
    final rawQty = json['missingQuantity'];
    if (rawQty is! num || rawQty <= 0) {
      throw ValidationFailure(
        'Nguyên liệu cần bổ sung "$name" thiếu định lượng hợp lệ.',
        code: 'invalid_ai_missing_quantity',
      );
    }
    final rawUnit = (json['unit'] as String?)?.trim() ?? '';
    if (rawUnit.isEmpty) {
      throw ValidationFailure(
        'Nguyên liệu cần bổ sung "$name" thiếu đơn vị.',
        code: 'invalid_ai_missing_unit',
      );
    }

    return AiMissingIngredient(
      ingredientId: (json['ingredientId'] as String?)?.trim(),
      name: name,
      missingMillis: (rawQty * ExactQuantity.scale).round(),
      unit: _tryParseUnit(rawUnit),
      rawUnit: rawUnit,
      missingStatus: status,
    );
  }

  final String? ingredientId;
  final String name;
  final int missingMillis;
  final MeasurementUnit? unit;
  final String? rawUnit;
  final AiMissingStatus missingStatus;

  ExactQuantity? get quantity =>
      unit != null ? ExactQuantity.fromMillis(missingMillis, unit!) : null;
}

/// Complete, schema-validated AI dish suggestion.
class AiSuggestedDish {
  const AiSuggestedDish({
    required this.name,
    required this.servings,
    required this.estimatedMinutes,
    required this.ingredients,
    required this.missingIngredients,
    required this.steps,
    this.summary,
    this.dietaryTags = const [],
  });

  factory AiSuggestedDish.fromJson(Map<String, dynamic> json) {
    final name = (json['name'] as String?)?.trim() ?? '';
    if (name.isEmpty) {
      throw const ValidationFailure(
        'Kết quả AI thiếu tên món ăn.',
        code: 'invalid_ai_schema',
      );
    }
    final servings = (json['servings'] as num?)?.toInt() ?? 0;
    if (servings <= 0) {
      throw const ValidationFailure(
        'Kết quả AI có số khẩu phần không hợp lệ.',
        code: 'invalid_ai_schema',
      );
    }
    final estimatedMinutes = (json['estimatedMinutes'] as num?)?.toInt() ?? 0;
    if (estimatedMinutes <= 0) {
      throw const ValidationFailure(
        'Kết quả AI có thời gian nấu không hợp lệ.',
        code: 'invalid_ai_schema',
      );
    }

    final rawIngredients = json['ingredients'];
    if (rawIngredients is! List || rawIngredients.isEmpty) {
      throw const ValidationFailure(
        'Kết quả AI thiếu danh sách nguyên liệu.',
        code: 'invalid_ai_schema',
      );
    }
    final ingredients = rawIngredients
        .map((e) => AiDishIngredient.fromJson(e as Map<String, dynamic>))
        .toList(growable: false);

    final rawMissing = json['missingIngredients'];
    if (rawMissing is! List) {
      throw const ValidationFailure(
        'Kết quả AI thiếu trường nguyên liệu cần bổ sung.',
        code: 'invalid_ai_schema',
      );
    }
    final missingIngredients = rawMissing
        .map((e) => AiMissingIngredient.fromJson(e as Map<String, dynamic>))
        .toList(growable: false);

    final rawSteps = json['steps'];
    if (rawSteps is! List || rawSteps.isEmpty) {
      throw const ValidationFailure(
        'Kết quả AI thiếu các bước chế biến.',
        code: 'invalid_ai_schema',
      );
    }
    final steps = rawSteps
        .map((s) => s.toString().trim())
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
    if (steps.isEmpty) {
      throw const ValidationFailure(
        'Kết quả AI không có bước chế biến hợp lệ.',
        code: 'invalid_ai_schema',
      );
    }

    final tags = (json['dietaryTags'] as List<dynamic>? ?? const [])
        .map((t) => t.toString().trim())
        .where((t) => t.isNotEmpty)
        .toList(growable: false);

    return AiSuggestedDish(
      name: name,
      servings: servings,
      estimatedMinutes: estimatedMinutes,
      summary: (json['summary'] as String?)?.trim(),
      ingredients: ingredients,
      missingIngredients: missingIngredients,
      steps: steps,
      dietaryTags: tags,
    );
  }

  final String name;
  final int servings;
  final int estimatedMinutes;
  final String? summary;
  final List<AiDishIngredient> ingredients;
  final List<AiMissingIngredient> missingIngredients;
  final List<String> steps;
  final List<String> dietaryTags;

  bool get hasMissingIngredients => missingIngredients.isNotEmpty;

  /// Checks whether the dish name, ingredients, or steps violate any user exclusion.
  List<String> findViolatedExclusions(
    List<String> excludedIngredients, {
    Iterable<String> mappedNames = const [],
  }) {
    if (excludedIngredients.isEmpty) return const [];
    final haystack = [
      name,
      ...ingredients.map((i) => i.name),
      ...mappedNames,
      ...steps,
    ].join(' ').toLowerCase();

    final violations = <String>[];
    for (final raw in excludedIngredients) {
      final term = raw.trim().toLowerCase();
      if (term.isEmpty) continue;
      final pattern = RegExp(
        '(^|[^\\p{L}\\p{N}])${RegExp.escape(term)}([^\\p{L}\\p{N}]|\$)',
        unicode: true,
        caseSensitive: false,
      );
      if (pattern.hasMatch(haystack)) {
        violations.add(raw.trim());
      }
    }
    return violations;
  }
}

/// Sealed union of streaming events emitted by the `suggest-recipe` Edge Function.
sealed class AiStreamEvent {
  const AiStreamEvent();
}

class AiStreamProgressEvent extends AiStreamEvent {
  const AiStreamProgressEvent({required this.message, this.progress});

  final String message;
  final double? progress;
}

class AiStreamDeltaEvent extends AiStreamEvent {
  const AiStreamDeltaEvent({required this.textChunk});

  final String textChunk;
}

class AiStreamResultEvent extends AiStreamEvent {
  const AiStreamResultEvent({required this.dish});

  final AiSuggestedDish dish;
}

class AiStreamDoneEvent extends AiStreamEvent {
  const AiStreamDoneEvent({this.model, this.latencyMs});

  final String? model;
  final int? latencyMs;
}

class AiStreamErrorEvent extends AiStreamEvent {
  const AiStreamErrorEvent({
    required this.code,
    required this.message,
    this.retryable = true,
  });

  final String code;
  final String message;
  final bool retryable;
}

MeasurementUnit? _tryParseUnit(String? raw) {
  if (raw == null || raw.trim().isEmpty) return null;
  try {
    return MeasurementUnit.fromCode(raw);
  } on ValidationFailure {
    return null;
  }
}
