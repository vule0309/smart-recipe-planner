import '../../../core/quantity/measurement_unit.dart';

/// Canonical ingredient shared across pantry lots, recipes, and meal plans.
class Ingredient {
  const Ingredient({
    required this.id,
    required this.ownerId,
    required this.name,
    required this.normalizedName,
    required this.unitGroup,
    required this.defaultUnit,
    required this.isStarterCatalog,
    required this.createdAtUtc,
    required this.updatedAtUtc,
    this.version,
    this.isDeleted = false,
  });

  final String id;
  final String ownerId;
  final String name;
  final String normalizedName;
  final UnitGroup unitGroup;
  final MeasurementUnit defaultUnit;
  final bool isStarterCatalog;
  final int? version;
  final bool isDeleted;
  final DateTime createdAtUtc;
  final DateTime updatedAtUtc;

  static String normalizeName(String raw) {
    return raw.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  }
}
