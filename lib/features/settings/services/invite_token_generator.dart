import 'dart:math';

const _charset =
    'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';

/// Default length for generated invite token strings.
const inviteTokenLength = 16;

/// Returns a cryptographically random alphanumeric string of [length]
/// characters, suitable as a registration token prefill.
String generateTokenString([int length = inviteTokenLength, Random? random]) {
  final rand = random ?? Random.secure();
  return List.generate(
    length,
    (_) => _charset[rand.nextInt(_charset.length)],
  ).join();
}
