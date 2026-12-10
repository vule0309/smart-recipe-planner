import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/errors/result.dart';
import '../../../core/ownership/owner_context_notifier.dart';
import '../../../core/quantity/exact_quantity.dart';
import '../../../core/quantity/measurement_unit.dart';
import '../../../core/time/local_date.dart';
import '../data/drift_pantry_repository.dart';
import '../domain/ingredient.dart';
import '../domain/pantry_lot.dart';
import '../domain/pantry_repository.dart';
import '../domain/pantry_summary.dart';

/// Persists the user's preferred expiry warning window (in days).
class ExpiryWarningDaysNotifier extends Notifier<int> {
  static const int defaultDays = 3;
  static const String _prefsKey = 'pantry_expiry_warning_days';

  @override
  int build() {
    _loadSavedDays();
    return defaultDays;
  }

  Future<void> _loadSavedDays() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getInt(_prefsKey);
      if (saved != null && saved > 0) {
        state = saved;
      }
    } catch (_) {
      // Ignore preference read errors in environments without platform channels.
    }
  }

  Future<void> setDays(int days) async {
    if (days <= 0) return;
    state = days;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_prefsKey, days);
    } catch (_) {
      // Ignore preference write errors in environments without platform channels.
    }
  }
}

final expiryWarningDaysProvider =
    NotifierProvider<ExpiryWarningDaysNotifier, int>(
      ExpiryWarningDaysNotifier.new,
    );

/// Active expiry filter selected on the Pantry screen.
class PantryFilterNotifier extends Notifier<PantryFilter> {
  @override
  PantryFilter build() => PantryFilter.all;

  void setFilter(PantryFilter filter) {
    state = filter;
  }
}

final pantryFilterProvider =
    NotifierProvider<PantryFilterNotifier, PantryFilter>(
      PantryFilterNotifier.new,
    );

/// Ensures the active owner's starter ingredient catalog is initialized.
final pantryStarterInitProvider = FutureProvider<void>((ref) async {
  final owner = ref.watch(ownerContextProvider);
  if (owner == null) {
    throw const OwnerRequiredFailure();
  }
  await ref.read(pantryRepositoryProvider).ensureStarterCatalog();
});

/// Streams all active canonical ingredients for the current owner.
final pantryIngredientsProvider = StreamProvider<List<Ingredient>>((
  ref,
) async* {
  await ref.watch(pantryStarterInitProvider.future);
  yield* ref.read(pantryRepositoryProvider).watchIngredients();
});

/// Streams all active pantry lots for the current owner.
final pantryLotsProvider = StreamProvider<List<PantryLot>>((ref) async* {
  await ref.watch(pantryStarterInitProvider.future);
  yield* ref.read(pantryRepositoryProvider).watchLots();
});

/// Groups active lots by ingredient and computes total quantities.
final pantrySummariesProvider =
    Provider<AsyncValue<List<IngredientPantrySummary>>>((ref) {
      final ingredientsAsync = ref.watch(pantryIngredientsProvider);
      final lotsAsync = ref.watch(pantryLotsProvider);

      return ingredientsAsync.when(
        loading: () => const AsyncLoading(),
        error: AsyncError.new,
        data: (ingredients) {
          return lotsAsync.when(
            loading: () => const AsyncLoading(),
            error: AsyncError.new,
            data: (lots) {
              final lotsByIngredient = <String, List<PantryLot>>{};
              for (final lot in lots) {
                lotsByIngredient
                    .putIfAbsent(lot.ingredientId, () => [])
                    .add(lot);
              }
              final summaries = <IngredientPantrySummary>[];
              for (final ingredient in ingredients) {
                final ingredientLots = lotsByIngredient[ingredient.id];
                if (ingredientLots == null || ingredientLots.isEmpty) continue;
                summaries.add(
                  IngredientPantrySummary(
                    ingredient: ingredient,
                    lots: ingredientLots,
                  ),
                );
              }
              return AsyncData(summaries);
            },
          );
        },
      );
    });

/// Presentation controller delegating pantry mutations to [PantryRepository].
class PantryController {
  PantryController(this._repository);

  final PantryRepository _repository;

  Future<Result<Ingredient>> createIngredient({
    required String name,
    required MeasurementUnit defaultUnit,
  }) async {
    try {
      final created = await _repository.createIngredient(
        name: name,
        defaultUnit: defaultUnit,
      );
      return Success(created);
    } on AppFailure catch (e) {
      return FailureResult(e);
    } catch (e) {
      return FailureResult(StorageFailure('Không thể tạo nguyên liệu: $e'));
    }
  }

  Future<Result<PantryLot>> addLot({
    required String ingredientId,
    required ExactQuantity quantity,
    LocalDate? expiryDate,
  }) async {
    try {
      final created = await _repository.addLot(
        ingredientId: ingredientId,
        quantity: quantity,
        expiryDate: expiryDate,
      );
      return Success(created);
    } on AppFailure catch (e) {
      return FailureResult(e);
    } catch (e) {
      return FailureResult(StorageFailure('Không thể thêm lô nguyên liệu: $e'));
    }
  }

  Future<Result<PantryLot>> updateLot({
    required String lotId,
    required ExactQuantity quantity,
    LocalDate? expiryDate,
  }) async {
    try {
      final updated = await _repository.updateLot(
        lotId: lotId,
        quantity: quantity,
        expiryDate: expiryDate,
      );
      return Success(updated);
    } on AppFailure catch (e) {
      return FailureResult(e);
    } catch (e) {
      return FailureResult(StorageFailure('Không thể cập nhật lô: $e'));
    }
  }

  Future<Result<void>> removeOrZeroLot(String lotId) async {
    try {
      await _repository.removeOrZeroLot(lotId);
      return const Success(null);
    } on AppFailure catch (e) {
      return FailureResult(e);
    } catch (e) {
      return FailureResult(StorageFailure('Không thể xóa lô: $e'));
    }
  }
}

final pantryControllerProvider = Provider<PantryController>((ref) {
  return PantryController(ref.watch(pantryRepositoryProvider));
});
