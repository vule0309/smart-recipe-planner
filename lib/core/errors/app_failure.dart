/// Domain-level failure hierarchy (pure Dart, no Flutter/DB/SDK dependencies).
sealed class AppFailure implements Exception {
  const AppFailure(this.message, {this.code});

  final String message;
  final String? code;

  @override
  String toString() =>
      code == null ? '$runtimeType: $message' : '$runtimeType($code): $message';
}

final class ValidationFailure extends AppFailure {
  const ValidationFailure(super.message, {super.code});
}

final class OwnerRequiredFailure extends AppFailure {
  const OwnerRequiredFailure([
    super.message =
        'Chưa có tài khoản hoạt động để thực hiện thao tác dữ liệu.',
  ]) : super(code: 'owner_required');
}

final class NotFoundFailure extends AppFailure {
  const NotFoundFailure(super.message, {super.code});
}

final class ConflictFailure extends AppFailure {
  const ConflictFailure(super.message, {super.code});
}

final class StorageFailure extends AppFailure {
  const StorageFailure(super.message, {super.code});
}

final class NetworkUnknownFailure extends AppFailure {
  const NetworkUnknownFailure(super.message, {super.code});
}

final class ServerRejectedFailure extends AppFailure {
  const ServerRejectedFailure(super.message, {super.code});
}

final class UnauthorizedFailure extends AppFailure {
  const UnauthorizedFailure(super.message, {super.code});
}
