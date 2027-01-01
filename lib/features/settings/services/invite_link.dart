/// Builds the Kohera invite deep link handed to invitees.
///
/// Format: `io.github.quantumheart.kohera://invite?server=<homeserver>&token=<token>`.
/// Query values are percent-encoded by [Uri]. The invitee-side handler is
/// tracked separately; this side only produces the link.
String buildInviteLink({required String server, required String token}) {
  return Uri(
    scheme: 'io.github.quantumheart.kohera',
    host: 'invite',
    queryParameters: {'server': server, 'token': token},
  ).toString();
}
