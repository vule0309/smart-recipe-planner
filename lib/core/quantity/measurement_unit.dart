import '../errors/app_failure.dart';

/// Broad compatibility family for ingredient quantities.
enum UnitGroup {
  mass('Khối lượng'),
  volume('Thể tích'),
  count('Đơn vị đếm');

  const UnitGroup(this.labelVi);
  final String labelVi;
}

/// Canonical measurement units supported by pantry lots and recipes.
enum MeasurementUnit {
  gram(code: 'g', labelVi: 'g', group: UnitGroup.mass, factorToCanonical: 1),
  kilogram(
    code: 'kg',
    labelVi: 'kg',
    group: UnitGroup.mass,
    factorToCanonical: 1000,
  ),
  milliliter(
    code: 'ml',
    labelVi: 'ml',
    group: UnitGroup.volume,
    factorToCanonical: 1,
  ),
  liter(
    code: 'l',
    labelVi: 'l',
    group: UnitGroup.volume,
    factorToCanonical: 1000,
  ),
  tablespoon(
    code: 'tbsp',
    labelVi: 'muỗng canh',
    group: UnitGroup.volume,
    factorToCanonical: 15,
  ),
  teaspoon(
    code: 'tsp',
    labelVi: 'muỗng cà phê',
    group: UnitGroup.volume,
    factorToCanonical: 5,
  ),
  piece(
    code: 'piece',
    labelVi: 'cái',
    group: UnitGroup.count,
    factorToCanonical: 1,
  ),
  fruit(
    code: 'fruit',
    labelVi: 'quả',
    group: UnitGroup.count,
    factorToCanonical: 1,
  ),
  clove(
    code: 'clove',
    labelVi: 'tép',
    group: UnitGroup.count,
    factorToCanonical: 1,
  ),
  bunch(
    code: 'bunch',
    labelVi: 'bó',
    group: UnitGroup.count,
    factorToCanonical: 1,
  ),
  pack(
    code: 'pack',
    labelVi: 'gói',
    group: UnitGroup.count,
    factorToCanonical: 1,
  ),
  slice(
    code: 'slice',
    labelVi: 'lát',
    group: UnitGroup.count,
    factorToCanonical: 1,
  ),
  can(
    code: 'can',
    labelVi: 'lon',
    group: UnitGroup.count,
    factorToCanonical: 1,
  );

  const MeasurementUnit({
    required this.code,
    required this.labelVi,
    required this.group,
    required this.factorToCanonical,
  });

  final String code;
  final String labelVi;
  final UnitGroup group;

  /// Multiplier to the group's canonical base unit (`g` for mass, `ml` for volume).
  /// Count units are only comparable with themselves (`factorToCanonical == 1`).
  final int factorToCanonical;

  /// Canonical base unit for mass/volume; count units return themselves.
  MeasurementUnit get canonicalUnit => switch (group) {
    UnitGroup.mass => MeasurementUnit.gram,
    UnitGroup.volume => MeasurementUnit.milliliter,
    UnitGroup.count => this,
  };

  /// Whether [other] can be losslessly converted to/from this unit.
  ///
  /// Mass converts within mass; volume converts within volume; count units
  /// only match the exact same count unit (never `quả` <-> `gói` or `quả` <-> `g`).
  bool isCompatibleWith(MeasurementUnit other) {
    if (group != other.group) return false;
    if (group == UnitGroup.count) return this == other;
    return true;
  }

  static MeasurementUnit fromCode(String code) {
    final normalized = code.trim().toLowerCase();
    for (final unit in MeasurementUnit.values) {
      if (unit.code == normalized || unit.labelVi.toLowerCase() == normalized) {
        return unit;
      }
    }
    throw ValidationFailure(
      'Đơn vị không được hỗ trợ: $code',
      code: 'unsupported_unit',
    );
  }
}
