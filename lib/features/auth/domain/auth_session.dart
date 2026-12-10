/// Pure-Dart representation of an authenticated user session.
class AuthSession {
  const AuthSession({
    required this.userId,
    required this.email,
    this.isCachedOffline = false,
  });

  final String userId;
  final String email;
  final bool isCachedOffline;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AuthSession &&
          runtimeType == other.runtimeType &&
          userId == other.userId &&
          email == other.email &&
          isCachedOffline == other.isCachedOffline;

  @override
  int get hashCode => Object.hash(userId, email, isCachedOffline);
}
