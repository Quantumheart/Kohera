import 'package:flutter_test/flutter_test.dart';
import 'package:kohera/features/settings/services/invite_link.dart';

void main() {
  test('builds the documented invite link format', () {
    final link = buildInviteLink(
      server: 'https://matrix.example.org',
      token: 'abc123',
    );

    expect(
      link,
      'io.github.quantumheart.kohera://invite'
      '?server=https%3A%2F%2Fmatrix.example.org&token=abc123',
    );
  });

  test('query values are percent-encoded', () {
    final link = buildInviteLink(
      server: 'https://matrix.example.org:8448/path',
      token: 'tok+en/with=chars',
    );

    final uri = Uri.parse(link);
    expect(uri.scheme, 'io.github.quantumheart.kohera');
    expect(uri.host, 'invite');
    expect(
      uri.queryParameters['server'],
      'https://matrix.example.org:8448/path',
    );
    expect(uri.queryParameters['token'], 'tok+en/with=chars');
  });
}
