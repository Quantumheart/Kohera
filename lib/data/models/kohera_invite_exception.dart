/// Errors from the Synapse registration-token admin API.
sealed class KoheraInviteException implements Exception {
  const KoheraInviteException(this.message);

  final String message;

  @override
  String toString() => 'KoheraInviteException: $message';
}

/// The account is not a Synapse server admin (403 from the admin API).
class InviteNotAdminException extends KoheraInviteException {
  const InviteNotAdminException([super.message = 'Not a server admin']);
}

/// The referenced token does not exist on the server (404).
class InviteTokenNotFoundException extends KoheraInviteException {
  const InviteTokenNotFoundException([super.message = 'Unknown token']);
}

/// The homeserver could not be reached.
class InviteNetworkException extends KoheraInviteException {
  const InviteNetworkException([super.message = 'Could not reach server']);
}

/// Any other non-success response or malformed payload.
class InviteServerException extends KoheraInviteException {
  const InviteServerException(super.message, {this.statusCode});

  final int? statusCode;
}
