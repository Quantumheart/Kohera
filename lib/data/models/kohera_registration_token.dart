/// A Synapse registration token as returned by the admin API.
///
/// `GET /_synapse/admin/v1/registration_tokens` returns these objects.
/// [usesAllowed] of null means unlimited uses; [expiryTime] of null means
/// the token never expires.
class KoheraRegistrationToken {
  const KoheraRegistrationToken({
    required this.token,
    required this.pending,
    required this.completed,
    this.usesAllowed,
    this.expiryTime,
  });

  factory KoheraRegistrationToken.fromJson(Map<String, Object?> json) {
    final expiry = json['expiry_time'];
    return KoheraRegistrationToken(
      token: json['token'] as String? ?? '',
      usesAllowed: json['uses_allowed'] as int?,
      pending: json['pending'] as int? ?? 0,
      completed: json['completed'] as int? ?? 0,
      expiryTime: expiry is int
          ? DateTime.fromMillisecondsSinceEpoch(expiry, isUtc: true)
          : null,
    );
  }

  /// The token string invitees enter during registration.
  final String token;

  /// Maximum registrations allowed; null means unlimited.
  final int? usesAllowed;

  /// Registrations started but not completed with this token.
  final int pending;

  /// Registrations completed with this token.
  final int completed;

  /// Expiry instant; null means the token never expires.
  final DateTime? expiryTime;

  /// Uses still available; null when unlimited.
  int? get usesRemaining =>
      usesAllowed == null ? null : usesAllowed! - pending - completed;

  bool get isExpired =>
      expiryTime != null && DateTime.now().isAfter(expiryTime!);

  @override
  String toString() =>
      'KoheraRegistrationToken(token: $token, usesAllowed: $usesAllowed, '
      'pending: $pending, completed: $completed, expiryTime: $expiryTime)';
}
