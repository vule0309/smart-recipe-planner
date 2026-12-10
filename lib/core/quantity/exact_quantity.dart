import '../errors/app_failure.dart';
import 'measurement_unit.dart';

/// Fixed-point quantity stored in milli-units (`1 unit = 1000 millis`)
/// to avoid floating-point rounding drift in inventory and recipe math.
class ExactQuantity implements Comparable<ExactQuantity> {
  const ExactQuantity._(this.millis, this.unit);

  factory ExactQuantity.fromMillis(int millis, MeasurementUnit unit) {
    return ExactQuantity._(millis, unit);
  }

  factory ExactQuantity.fromDecimal(num value, MeasurementUnit unit) {
    if (value.isNaN || value.isInfinite) {
      throw const ValidationFailure('Số lượng không hợp lệ.');
    }
    final millis = (value * scale).round();
    return ExactQuantity._(millis, unit);
  }

  factory ExactQuantity.parse(String input, MeasurementUnit unit) {
    final normalized = input.trim().replaceAll(',', '.');
    final parsed = double.tryParse(normalized);
    if (parsed == null || parsed.isNaN || parsed.isInfinite) {
      throw ValidationFailure('Số lượng không hợp lệ: $input');
    }
    return ExactQuantity.fromDecimal(parsed, unit);
  }

  static const int scale = 1000;

  final int millis;
  final MeasurementUnit unit;

  bool get isZero => millis == 0;
  bool get isPositive => millis > 0;
  bool get isNegative => millis < 0;

  double toDouble() => millis / scale;

  /// Converts this quantity to [targetUnit] if compatible, otherwise throws [ValidationFailure].
  ExactQuantity convertTo(MeasurementUnit targetUnit) {
    if (unit == targetUnit) return this;
    if (!unit.isCompatibleWith(targetUnit)) {
      throw ValidationFailure(
        'Không thể quy đổi từ ${unit.labelVi} sang ${targetUnit.labelVi}.',
        code: 'incompatible_units',
      );
    }
    final canonicalMillis = millis * unit.factorToCanonical;
    final targetMillis = canonicalMillis ~/ targetUnit.factorToCanonical;
    return ExactQuantity._(targetMillis, targetUnit);
  }

  /// Uses [preferredUnit] if it represents this quantity exactly, or the base unit otherwise.
  ExactQuantity inPreferredUnit(MeasurementUnit preferredUnit) {
    final canonical = convertTo(unit.canonicalUnit);
    final preferred = canonical.convertTo(preferredUnit);
    return canonical.millis % preferredUnit.factorToCanonical == 0
        ? preferred
        : canonical;
  }

  /// Adds [other] after converting to this quantity's unit (or canonical unit if needed).
  ExactQuantity operator +(ExactQuantity other) {
    final converted = other.convertTo(unit);
    return ExactQuantity._(millis + converted.millis, unit);
  }

  /// Subtracts [other] after converting to this quantity's unit.
  ExactQuantity operator -(ExactQuantity other) {
    final converted = other.convertTo(unit);
    return ExactQuantity._(millis - converted.millis, unit);
  }

  /// Scales this quantity by [targetServings] / [baseServings] using exact integer math.
  ExactQuantity scaleByServings({
    required int baseServings,
    required int targetServings,
  }) {
    if (baseServings <= 0 || targetServings <= 0) {
      throw const ValidationFailure('Số khẩu phần phải lớn hơn 0.');
    }
    final scaled =
        (millis * targetServings + (baseServings ~/ 2)) ~/ baseServings;
    return ExactQuantity._(scaled, unit);
  }

  /// Formats the quantity for display without trailing unnecessary zeros.
  String formatDisplay({int maxDecimals = 2}) {
    final value = toDouble();
    final factor = switch (maxDecimals) {
      0 => 1,
      1 => 10,
      2 => 100,
      _ => 1000,
    };
    final rounded = (value * factor).round() / factor;
    var text = rounded.toStringAsFixed(maxDecimals);
    if (text.contains('.')) {
      text = text
          .replaceFirst(RegExp(r'0+$'), '')
          .replaceFirst(RegExp(r'\.$'), '');
    }
    return '$text ${unit.labelVi}';
  }

  @override
  int compareTo(ExactQuantity other) {
    final converted = other.convertTo(unit);
    return millis.compareTo(converted.millis);
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! ExactQuantity) return false;
    if (!unit.isCompatibleWith(other.unit)) return false;
    return millis == other.convertTo(unit).millis;
  }

  @override
  int get hashCode =>
      Object.hash(millis * unit.factorToCanonical, unit.canonicalUnit);

  @override
  String toString() => formatDisplay(maxDecimals: 3);
}
