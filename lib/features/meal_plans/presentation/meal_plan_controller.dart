import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/errors/result.dart';
import '../../../core/time/local_date.dart';
import '../../pantry/presentation/pantry_controller.dart';
import '../../recipes/domain/recipe.dart';
import '../data/drift_meal_plan_repository.dart';
import '../domain/cooking_event.dart';
import '../domain/meal_entry.dart';
import '../domain/meal_plan_repository.dart';

/// Currently selected calendar date on the weekly meal planner.
class SelectedMealDateNotifier extends Notifier<LocalDate> {
  @override
  LocalDate build() => LocalDate.today();

  void selectDate(LocalDate date) => state = date;

  void previousWeek() => state = state.addDays(-7);

  void nextWeek() => state = state.addDays(7);

  void goToToday() => state = LocalDate.today();
}

final selectedMealDateProvider =
    NotifierProvider<SelectedMealDateNotifier, LocalDate>(
      SelectedMealDateNotifier.new,
    );

/// Streams all [MealEntry] items for the week (Monday..Sunday) containing [selectedMealDateProvider].
final weekMealEntriesProvider = StreamProvider<List<MealEntry>>((ref) async* {
  await ref.watch(pantryStarterInitProvider.future);
  final selectedDate = ref.watch(selectedMealDateProvider);
  final weekStart = selectedDate.startOfWeekMonday();
  yield* ref.read(mealPlanRepositoryProvider).watchWeek(weekStart);
});

/// Streams all [MealEntry] items across the 6-week (42-day) grid of [monthFirstDay].
final monthGridMealEntriesProvider =
    StreamProvider.family<List<MealEntry>, LocalDate>((
      ref,
      monthFirstDay,
    ) async* {
      await ref.watch(pantryStarterInitProvider.future);
      final gridStart = monthFirstDay.firstDayOfMonth.startOfWeekMonday();
      final gridEnd = gridStart.addDays(41);
      yield* ref
          .read(mealPlanRepositoryProvider)
          .watchRange(gridStart, gridEnd);
    });

/// Finds a single [MealEntry] reactively from [weekMealEntriesProvider].
final mealEntryByIdProvider = Provider.family<AsyncValue<MealEntry?>, String>((
  ref,
  entryId,
) {
  final weekAsync = ref.watch(weekMealEntriesProvider);
  return weekAsync.whenData((entries) {
    for (final entry in entries) {
      if (entry.id == entryId) return entry;
    }
    return null;
  });
});

/// Presentation controller delegating meal-plan mutations to [MealPlanRepository].
class MealPlanController {
  MealPlanController(this._repository);

  final MealPlanRepository _repository;

  Future<Result<MealEntry>> addMealEntry({
    required LocalDate mealDate,
    required MealSlot mealSlot,
    required Recipe recipe,
    int? plannedServings,
  }) async {
    try {
      final created = await _repository.addMealEntry(
        mealDate: mealDate,
        mealSlot: mealSlot,
        recipe: recipe,
        plannedServings: plannedServings,
      );
      return Success(created);
    } on AppFailure catch (e) {
      return FailureResult(e);
    } catch (e) {
      return FailureResult(StorageFailure('Không thể thêm món vào lịch: $e'));
    }
  }

  Future<Result<MealEntry>> updateServings(
    String entryId,
    int plannedServings,
  ) async {
    try {
      final updated = await _repository.updateServings(
        entryId,
        plannedServings,
      );
      return Success(updated);
    } on AppFailure catch (e) {
      return FailureResult(e);
    } catch (e) {
      return FailureResult(StorageFailure('Không thể cập nhật khẩu phần: $e'));
    }
  }

  Future<Result<MealEntry>> replaceRecipe(
    String entryId,
    Recipe newRecipe, {
    int? plannedServings,
  }) async {
    try {
      final updated = await _repository.replaceRecipe(
        entryId,
        newRecipe,
        plannedServings: plannedServings,
      );
      return Success(updated);
    } on AppFailure catch (e) {
      return FailureResult(e);
    } catch (e) {
      return FailureResult(StorageFailure('Không thể thay món: $e'));
    }
  }

  Future<Result<void>> removeMealEntry(String entryId) async {
    try {
      await _repository.removeMealEntry(entryId);
      return const Success(null);
    } on AppFailure catch (e) {
      return FailureResult(e);
    } catch (e) {
      return FailureResult(
        StorageFailure('Không thể xóa món khỏi thực đơn: $e'),
      );
    }
  }

  Future<Result<CookingEvent>> confirmCooked({
    required String entryId,
    required List<ActualIngredientUsage> actualUsages,
  }) async {
    try {
      final event = await _repository.confirmCooked(
        entryId: entryId,
        actualUsages: actualUsages,
      );
      return Success(event);
    } on AppFailure catch (e) {
      return FailureResult(e);
    } catch (e) {
      return FailureResult(StorageFailure('Không thể ghi nhận đã nấu: $e'));
    }
  }

  Future<Result<CookingEvent>> undoCooked(String entryId) async {
    try {
      final event = await _repository.undoCooked(entryId);
      return Success(event);
    } on AppFailure catch (e) {
      return FailureResult(e);
    } catch (e) {
      return FailureResult(
        StorageFailure('Không thể hoàn tác ghi nhận đã nấu: $e'),
      );
    }
  }
}

final mealPlanControllerProvider = Provider<MealPlanController>((ref) {
  return MealPlanController(ref.watch(mealPlanRepositoryProvider));
});
