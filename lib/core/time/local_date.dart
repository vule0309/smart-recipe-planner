import '../errors/app_failure.dart';

/// Pure-Dart calendar date (`YYYY-MM-DD`) in the device's local timezone.
class LocalDate implements Comparable<LocalDate> {
  LocalDate(this.year, this.month, this.day) {
    if (month < 1 || month > 12 || day < 1 || day > 31) {
      throw ValidationFailure('Ngày không hợp lệ: $year-$month-$day');
    }
    final normalized = DateTime(year, month, day);
    if (normalized.year != year ||
        normalized.month != month ||
        normalized.day != day) {
      throw ValidationFailure('Ngày lịch không tồn tại: $year-$month-$day');
    }
  }

  factory LocalDate.fromDateTime(DateTime dt) {
    final local = dt.isUtc ? dt.toLocal() : dt;
    return LocalDate(local.year, local.month, local.day);
  }

  factory LocalDate.today() => LocalDate.fromDateTime(DateTime.now());

  factory LocalDate.parse(String isoDate) {
    final parts = isoDate.trim().split('-');
    if (parts.length != 3) {
      throw ValidationFailure('Định dạng ngày không hợp lệ: $isoDate');
    }
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y == null || m == null || d == null) {
      throw ValidationFailure('Định dạng ngày không hợp lệ: $isoDate');
    }
    return LocalDate(y, m, d);
  }

  final int year;
  final int month;
  final int day;

  String toIsoString() {
    final y = year.toString().padLeft(4, '0');
    final m = month.toString().padLeft(2, '0');
    final d = day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  int daysUntil(LocalDate other) {
    final a = DateTime.utc(year, month, day);
    final b = DateTime.utc(other.year, other.month, other.day);
    return b.difference(a).inDays;
  }

  LocalDate addDays(int days) {
    final dt = DateTime.utc(year, month, day).add(Duration(days: days));
    return LocalDate(dt.year, dt.month, dt.day);
  }

  /// Returns the number of days in [year]-[month].
  static int daysInMonth(int year, int month) {
    if (month < 1 || month > 12) {
      throw ValidationFailure('Tháng không hợp lệ: $month');
    }
    return DateTime.utc(year, month + 1, 0).day;
  }

  /// First day of the month containing this date.
  LocalDate get firstDayOfMonth => LocalDate(year, month, 1);

  /// Shifts this date by [months], clamping the day to the target month's length.
  LocalDate addMonths(int months) {
    final totalMonths = (year * 12 + (month - 1)) + months;
    final targetYear =
        totalMonths ~/ 12 - (totalMonths < 0 && totalMonths % 12 != 0 ? 1 : 0);
    final targetMonth = ((totalMonths % 12) + 12) % 12 + 1;
    final maxDay = daysInMonth(targetYear, targetMonth);
    return LocalDate(targetYear, targetMonth, day > maxDay ? maxDay : day);
  }

  /// ISO weekday: 1 = Monday .. 7 = Sunday.
  int get weekday => DateTime.utc(year, month, day).weekday;

  /// Returns the Monday of the week containing this date.
  LocalDate startOfWeekMonday() => addDays(-(weekday - DateTime.monday));

  bool isBefore(LocalDate other) => compareTo(other) < 0;
  bool isAfter(LocalDate other) => compareTo(other) > 0;

  @override
  int compareTo(LocalDate other) {
    if (year != other.year) return year.compareTo(other.year);
    if (month != other.month) return month.compareTo(other.month);
    return day.compareTo(other.day);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LocalDate &&
          runtimeType == other.runtimeType &&
          year == other.year &&
          month == other.month &&
          day == other.day;

  @override
  int get hashCode => Object.hash(year, month, day);

  @override
  String toString() => toIsoString();
}
