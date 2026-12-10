import 'package:flutter_test/flutter_test.dart';
import 'package:smart_recipe_planner/core/errors/app_failure.dart';
import 'package:smart_recipe_planner/core/quantity/exact_quantity.dart';
import 'package:smart_recipe_planner/core/quantity/measurement_unit.dart';
import 'package:smart_recipe_planner/core/time/local_date.dart';
import 'package:smart_recipe_planner/features/pantry/domain/pantry_lot.dart';

void main() {
  group('MeasurementUnit compatibility', () {
    test('allows conversions within mass and within volume', () {
      expect(
        MeasurementUnit.gram.isCompatibleWith(MeasurementUnit.kilogram),
        isTrue,
      );
      expect(
        MeasurementUnit.milliliter.isCompatibleWith(MeasurementUnit.liter),
        isTrue,
      );
      expect(
        MeasurementUnit.tablespoon.isCompatibleWith(MeasurementUnit.milliliter),
        isTrue,
      );
    });

    test('rejects cross-group and cross-count-unit conversions', () {
      expect(
        MeasurementUnit.fruit.isCompatibleWith(MeasurementUnit.gram),
        isFalse,
      );
      expect(
        MeasurementUnit.fruit.isCompatibleWith(MeasurementUnit.pack),
        isFalse,
      );
      expect(
        MeasurementUnit.gram.isCompatibleWith(MeasurementUnit.milliliter),
        isFalse,
      );
      expect(
        MeasurementUnit.fruit.isCompatibleWith(MeasurementUnit.fruit),
        isTrue,
      );
    });
  });

  group('ExactQuantity', () {
    test('avoids floating-point drift and converts compatible units', () {
      final a = ExactQuantity.fromDecimal(0.1, MeasurementUnit.kilogram);
      final b = ExactQuantity.fromDecimal(0.2, MeasurementUnit.kilogram);
      final sum = a + b;
      expect(sum.millis, 300);
      expect(sum.formatDisplay(), '0.3 kg');

      final mass1 = ExactQuantity.fromDecimal(1.5, MeasurementUnit.kilogram);
      final mass2 = ExactQuantity.fromDecimal(500, MeasurementUnit.gram);
      expect((mass1 + mass2).formatDisplay(), '2 kg');
      expect((mass2 + mass1).formatDisplay(), '2000 g');
    });

    test('throws ValidationFailure when converting incompatible units', () {
      final eggs = ExactQuantity.fromDecimal(3, MeasurementUnit.fruit);
      expect(
        () => eggs.convertTo(MeasurementUnit.gram),
        throwsA(isA<ValidationFailure>()),
      );
      expect(
        () => eggs + ExactQuantity.fromDecimal(1, MeasurementUnit.pack),
        throwsA(isA<ValidationFailure>()),
      );
    });

    test('scales by servings accurately', () {
      final base = ExactQuantity.fromDecimal(200, MeasurementUnit.gram);
      final scaled = base.scaleByServings(baseServings: 2, targetServings: 3);
      expect(scaled.millis, 300000);
      expect(scaled.formatDisplay(), '300 g');
    });
  });

  group('PantryLot local expiry dates', () {
    test(
      'treats today as usable, yesterday as expired, and null as unknown',
      () {
        final today = LocalDate(2026, 12, 10);
        final yesterday = LocalDate(2026, 12, 9);
        final tomorrow = LocalDate(2026, 12, 11);
        final nowUtc = DateTime.utc(2026, 12, 10);

        final lotToday = PantryLot(
          id: '1',
          ownerId: 'u1',
          ingredientId: 'egg',
          quantityMillis: 4000,
          unit: MeasurementUnit.fruit,
          expiryDate: today,
          hasHistory: false,
          createdAtUtc: nowUtc,
          updatedAtUtc: nowUtc,
        );
        final lotYesterday = PantryLot(
          id: '2',
          ownerId: 'u1',
          ingredientId: 'egg',
          quantityMillis: 2000,
          unit: MeasurementUnit.fruit,
          expiryDate: yesterday,
          hasHistory: false,
          createdAtUtc: nowUtc,
          updatedAtUtc: nowUtc,
        );
        final lotUnknown = PantryLot(
          id: '3',
          ownerId: 'u1',
          ingredientId: 'egg',
          quantityMillis: 6000,
          unit: MeasurementUnit.fruit,
          expiryDate: null,
          hasHistory: false,
          createdAtUtc: nowUtc,
          updatedAtUtc: nowUtc,
        );
        final lotTomorrow = PantryLot(
          id: '4',
          ownerId: 'u1',
          ingredientId: 'egg',
          quantityMillis: 3000,
          unit: MeasurementUnit.fruit,
          expiryDate: tomorrow,
          hasHistory: false,
          createdAtUtc: nowUtc,
          updatedAtUtc: nowUtc,
        );

        expect(lotToday.isExpiredOn(today), isFalse);
        expect(lotToday.isExpiringSoonOn(today, warningDays: 3), isTrue);
        expect(lotYesterday.isExpiredOn(today), isTrue);
        expect(lotUnknown.isExpiredOn(today), isFalse);
        expect(lotUnknown.isExpiringSoonOn(today, warningDays: 3), isFalse);
        expect(lotTomorrow.isExpiringSoonOn(today, warningDays: 3), isTrue);
      },
    );
  });
}
