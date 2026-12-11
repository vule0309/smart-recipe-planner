import '../../../core/quantity/exact_quantity.dart';
import '../../../core/time/local_date.dart';
import '../../pantry/domain/ingredient.dart';
import '../../pantry/domain/pantry_lot.dart';
import 'ai_suggestion_contract.dart';

/// Editable ingredient row produced from an [AiSuggestedDish] for mapping,
/// validation, and saving into the user's recipe notebook.
class AiEditableDishIngredient {
  const AiEditableDishIngredient({
    required this.name,
    this.matchedIngredient,
    this.quantity,
    this.rawUnit,
    this.isOptional = false,
    this.note,
  });

  final String name;
  final Ingredient? matchedIngredient;
  final ExactQuantity? quantity;
  final String? rawUnit;
  final bool isOptional;
  final String? note;

  String get displayName => matchedIngredient?.name ?? name;

  bool get hasUnitConflict =>
      matchedIngredient != null &&
      quantity != null &&
      !quantity!.unit.isCompatibleWith(matchedIngredient!.defaultUnit);

  bool get isValidForSave =>
      isOptional ||
      (quantity != null && quantity!.isPositive && !hasUnitConflict);

  AiEditableDishIngredient copyWith({
    String? name,
    Ingredient? matchedIngredient,
    bool clearMatchedIngredient = false,
    ExactQuantity? quantity,
    bool clearQuantity = false,
    String? rawUnit,
    bool isOptional = false,
    String? note,
  }) {
    return AiEditableDishIngredient(
      name: name ?? this.name,
      matchedIngredient: clearMatchedIngredient
          ? null
          : (matchedIngredient ?? this.matchedIngredient),
      quantity: clearQuantity ? null : (quantity ?? this.quantity),
      rawUnit: rawUnit ?? this.rawUnit,
      isOptional: isOptional,
      note: note ?? this.note,
    );
  }
}

/// Standardized ingredient that is fully covered by usable pantry stock.
class AiStockAvailableItem {
  const AiStockAvailableItem({
    required this.ingredientId,
    required this.displayName,
    required this.requiredQuantity,
    required this.availableQuantity,
  });

  final String ingredientId;
  final String displayName;
  final ExactQuantity requiredQuantity;
  final ExactQuantity availableQuantity;
}

/// Ingredient that is partially or completely missing from usable pantry stock.
class AiStockMissingItem {
  const AiStockMissingItem({
    required this.displayName,
    required this.missingStatus,
    this.ingredientId,
    this.requiredQuantity,
    this.availableQuantity,
    this.missingQuantity,
    this.rawUnit,
  });

  final String? ingredientId;
  final String displayName;
  final ExactQuantity? requiredQuantity;
  final ExactQuantity? availableQuantity;
  final ExactQuantity? missingQuantity;
  final String? rawUnit;
  final AiMissingStatus missingStatus;
}

/// Required ingredient lacking valid quantity or unit compatibility before saving.
class AiIncompleteIngredient {
  const AiIncompleteIngredient({
    required this.index,
    required this.displayName,
    required this.reason,
  });

  final int index;
  final String displayName;
  final String reason;
}

/// Full deterministic pantry reconciliation result for an AI-suggested dish.
class AiReconciliationResult {
  const AiReconciliationResult({
    required this.editableIngredients,
    required this.availableItems,
    required this.missingItems,
    required this.incompleteItems,
    required this.optionalItems,
  });

  final List<AiEditableDishIngredient> editableIngredients;
  final List<AiStockAvailableItem> availableItems;
  final List<AiStockMissingItem> missingItems;
  final List<AiIncompleteIngredient> incompleteItems;
  final List<AiEditableDishIngredient> optionalItems;

  bool get canSave => incompleteItems.isEmpty && editableIngredients.isNotEmpty;

  bool get hasMissing => missingItems.isNotEmpty;
}

/// Maps AI dish ingredients against the owner's canonical catalog and
/// computes exact available vs missing quantities from usable pantry lots.
class AiDishPantryReconciler {
  const AiDishPantryReconciler();

  List<AiEditableDishIngredient> mapDishIngredients({
    required AiSuggestedDish dish,
    required List<Ingredient> catalog,
  }) {
    final byId = {for (final item in catalog) item.id: item};
    final byNormalized = {
      for (final item in catalog) item.normalizedName: item,
    };
    final byAscii = {
      for (final item in catalog) _stripDiacritics(item.normalizedName): item,
    };

    return dish.ingredients
        .map((raw) {
          Ingredient? matched;
          if (raw.matchedIngredientId != null &&
              raw.matchedIngredientId!.isNotEmpty) {
            matched = byId[raw.matchedIngredientId!];
          }
          if (matched == null) {
            final normalized = Ingredient.normalizeName(raw.name);
            matched =
                byNormalized[normalized] ??
                byAscii[_stripDiacritics(normalized)];
          }
          return AiEditableDishIngredient(
            name: raw.name.trim(),
            matchedIngredient: matched,
            quantity: raw.quantity,
            rawUnit: raw.rawUnit,
            isOptional: raw.isOptional,
            note: raw.note,
          );
        })
        .toList(growable: false);
  }

  AiReconciliationResult reconcile({
    required List<AiEditableDishIngredient> ingredients,
    required List<PantryLot> pantryLots,
    required LocalDate today,
  }) {
    final usableLotsByIngredient = <String, List<PantryLot>>{};
    for (final lot in pantryLots) {
      if (lot.isDeleted || lot.quantityMillis <= 0) continue;
      if (lot.isExpiredOn(today)) continue;
      usableLotsByIngredient
          .putIfAbsent(lot.ingredientId, () => <PantryLot>[])
          .add(lot);
    }

    final incompleteItems = <AiIncompleteIngredient>[];
    final optionalItems = <AiEditableDishIngredient>[];
    final groupedRequired = <String, _RequiredGroup>{};
    final uncatalogedValid = <AiEditableDishIngredient>[];

    for (var i = 0; i < ingredients.length; i++) {
      final item = ingredients[i];
      if (item.isOptional) {
        optionalItems.add(item);
        continue;
      }

      if (item.quantity == null || !item.quantity!.isPositive) {
        incompleteItems.add(
          AiIncompleteIngredient(
            index: i,
            displayName: item.displayName,
            reason: item.rawUnit != null && item.rawUnit!.isNotEmpty
                ? 'Đơn vị "${item.rawUnit}" chưa chuẩn hóa hoặc thiếu định lượng.'
                : 'Thiếu định lượng hoặc đơn vị chuẩn.',
          ),
        );
        continue;
      }

      final matched = item.matchedIngredient;
      if (matched == null) {
        uncatalogedValid.add(item);
        continue;
      }

      if (item.hasUnitConflict) {
        incompleteItems.add(
          AiIncompleteIngredient(
            index: i,
            displayName: item.displayName,
            reason:
                'Đơn vị ${item.quantity!.unit.labelVi} không tương thích với đơn vị kho (${matched.defaultUnit.labelVi}).',
          ),
        );
        continue;
      }

      final normalizedQty = item.quantity!.convertTo(
        matched.defaultUnit.canonicalUnit,
      );
      final existing = groupedRequired[matched.id];
      if (existing == null) {
        groupedRequired[matched.id] = _RequiredGroup(
          ingredient: matched,
          requiredQuantity: normalizedQty,
        );
      } else {
        groupedRequired[matched.id] = _RequiredGroup(
          ingredient: matched,
          requiredQuantity: existing.requiredQuantity + normalizedQty,
        );
      }
    }

    final availableItems = <AiStockAvailableItem>[];
    final missingItems = <AiStockMissingItem>[];

    for (final group in groupedRequired.values) {
      final ingredient = group.ingredient;
      final lots = usableLotsByIngredient[ingredient.id] ?? const [];
      final preferredUnit = ingredient.defaultUnit;
      var available = ExactQuantity.fromMillis(0, preferredUnit.canonicalUnit);
      for (final lot in lots) {
        if (lot.unit.isCompatibleWith(preferredUnit)) {
          available = available + lot.quantity;
        }
      }

      final requiredQuantity = group.requiredQuantity.inPreferredUnit(
        preferredUnit,
      );
      final availableQuantity = available.inPreferredUnit(preferredUnit);
      if (available.millis >= group.requiredQuantity.millis) {
        availableItems.add(
          AiStockAvailableItem(
            ingredientId: ingredient.id,
            displayName: ingredient.name,
            requiredQuantity: requiredQuantity,
            availableQuantity: availableQuantity,
          ),
        );
      } else {
        final missingQty = (group.requiredQuantity - available).inPreferredUnit(
          preferredUnit,
        );
        missingItems.add(
          AiStockMissingItem(
            ingredientId: ingredient.id,
            displayName: ingredient.name,
            requiredQuantity: requiredQuantity,
            availableQuantity: availableQuantity,
            missingQuantity: missingQty,
            missingStatus: available.isPositive
                ? AiMissingStatus.partial
                : AiMissingStatus.full,
          ),
        );
      }
    }

    for (final item in uncatalogedValid) {
      missingItems.add(
        AiStockMissingItem(
          displayName: item.displayName,
          requiredQuantity: item.quantity,
          availableQuantity: item.quantity != null
              ? ExactQuantity.fromMillis(0, item.quantity!.unit)
              : null,
          missingQuantity: item.quantity,
          rawUnit: item.rawUnit,
          missingStatus: AiMissingStatus.full,
        ),
      );
    }

    return AiReconciliationResult(
      editableIngredients: ingredients,
      availableItems: availableItems,
      missingItems: missingItems,
      incompleteItems: incompleteItems,
      optionalItems: optionalItems,
    );
  }
}

class _RequiredGroup {
  const _RequiredGroup({
    required this.ingredient,
    required this.requiredQuantity,
  });

  final Ingredient ingredient;
  final ExactQuantity requiredQuantity;
}

String _stripDiacritics(String input) {
  const replacements = {
    'à': 'a',
    'á': 'a',
    'ạ': 'a',
    'ả': 'a',
    'ã': 'a',
    'â': 'a',
    'ầ': 'a',
    'ấ': 'a',
    'ậ': 'a',
    'ẩ': 'a',
    'ẫ': 'a',
    'ă': 'a',
    'ằ': 'a',
    'ắ': 'a',
    'ặ': 'a',
    'ẳ': 'a',
    'ẵ': 'a',
    'è': 'e',
    'é': 'e',
    'ẹ': 'e',
    'ẻ': 'e',
    'ẽ': 'e',
    'ê': 'e',
    'ề': 'e',
    'ế': 'e',
    'ệ': 'e',
    'ể': 'e',
    'ễ': 'e',
    'ì': 'i',
    'í': 'i',
    'ị': 'i',
    'ỉ': 'i',
    'ĩ': 'i',
    'ò': 'o',
    'ó': 'o',
    'ọ': 'o',
    'ỏ': 'o',
    'õ': 'o',
    'ô': 'o',
    'ồ': 'o',
    'ố': 'o',
    'ộ': 'o',
    'ổ': 'o',
    'ỗ': 'o',
    'ơ': 'o',
    'ờ': 'o',
    'ớ': 'o',
    'ợ': 'o',
    'ở': 'o',
    'ỡ': 'o',
    'ù': 'u',
    'ú': 'u',
    'ụ': 'u',
    'ủ': 'u',
    'ũ': 'u',
    'ư': 'u',
    'ừ': 'u',
    'ứ': 'u',
    'ự': 'u',
    'ử': 'u',
    'ữ': 'u',
    'ỳ': 'y',
    'ý': 'y',
    'ỵ': 'y',
    'ỷ': 'y',
    'ỹ': 'y',
    'đ': 'd',
  };
  final buffer = StringBuffer();
  for (final rune in input.runes) {
    final ch = String.fromCharCode(rune);
    buffer.write(replacements[ch] ?? ch);
  }
  return buffer.toString();
}
