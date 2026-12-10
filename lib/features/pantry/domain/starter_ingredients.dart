import '../../../core/quantity/measurement_unit.dart';

/// Seed definition for starter Vietnamese cooking ingredients.
class StarterIngredientSeed {
  const StarterIngredientSeed({
    required this.key,
    required this.name,
    required this.defaultUnit,
  });

  final String key;
  final String name;
  final MeasurementUnit defaultUnit;

  UnitGroup get unitGroup => defaultUnit.group;
}

/// Initial canonical ingredient catalog seeded per owner for consistent IDs
/// between pantry lots, manual recipes, and AI ingredient mapping.
abstract final class StarterIngredientCatalog {
  static const List<StarterIngredientSeed> items = [
    StarterIngredientSeed(
      key: 'egg',
      name: 'Trứng gà',
      defaultUnit: MeasurementUnit.fruit,
    ),
    StarterIngredientSeed(
      key: 'tomato',
      name: 'Cà chua',
      defaultUnit: MeasurementUnit.fruit,
    ),
    StarterIngredientSeed(
      key: 'rice',
      name: 'Gạo',
      defaultUnit: MeasurementUnit.gram,
    ),
    StarterIngredientSeed(
      key: 'pork',
      name: 'Thịt heo',
      defaultUnit: MeasurementUnit.gram,
    ),
    StarterIngredientSeed(
      key: 'chicken',
      name: 'Thịt gà',
      defaultUnit: MeasurementUnit.gram,
    ),
    StarterIngredientSeed(
      key: 'tofu',
      name: 'Đậu phụ',
      defaultUnit: MeasurementUnit.piece,
    ),
    StarterIngredientSeed(
      key: 'carrot',
      name: 'Cà rốt',
      defaultUnit: MeasurementUnit.fruit,
    ),
    StarterIngredientSeed(
      key: 'scallion',
      name: 'Hành lá',
      defaultUnit: MeasurementUnit.bunch,
    ),
    StarterIngredientSeed(
      key: 'garlic',
      name: 'Tỏi',
      defaultUnit: MeasurementUnit.clove,
    ),
    StarterIngredientSeed(
      key: 'cooking_oil',
      name: 'Dầu ăn',
      defaultUnit: MeasurementUnit.milliliter,
    ),
    StarterIngredientSeed(
      key: 'fish_sauce',
      name: 'Nước mắm',
      defaultUnit: MeasurementUnit.milliliter,
    ),
    StarterIngredientSeed(
      key: 'water',
      name: 'Nước lọc',
      defaultUnit: MeasurementUnit.milliliter,
    ),
  ];
}
