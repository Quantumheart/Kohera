/// Prefill values for the registration flow, carried as `GoRouterState.extra`
/// when an invite deep link routes to `/register` or `/add-account/register`.
class RegistrationPrefill {
  const RegistrationPrefill({required this.homeserver, this.token});

  /// Homeserver the account will be created on. Comes from an unverified
  /// link — the registration screen must display it prominently and never
  /// auto-submit.
  final String homeserver;

  /// Invite (registration) token carried by the link, if present.
  final String? token;
}
