import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' as http_testing;
import 'package:kohera/data/models/kohera_invite_exception.dart';
import 'package:kohera/data/models/kohera_registration_token.dart';
import 'package:kohera/data/repositories/invite_repository.dart';
import 'package:kohera/data/services/matrix_client_service.dart';
import 'package:matrix/matrix.dart';
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';

import 'invite_repository_test.mocks.dart';

@GenerateNiceMocks([MockSpec<Client>()])
void main() {
  const tokenJson =
      '{"token":"abc123","uses_allowed":1,"pending":0,"completed":0,'
      '"expiry_time":1893456000000}';

  late MockClient client;

  InviteRepository buildRepo(http.Client httpClient) {
    when(client.homeserver).thenReturn(Uri.parse('https://example.org'));
    when(client.accessToken).thenReturn('syt_test');
    return InviteRepository(
      clientService: MatrixClientService(client),
      httpClient: httpClient,
    );
  }

  http_testing.MockClient responder(
    Map<String, (int, String)> routes, {
    List<http.Request>? requests,
  }) {
    return http_testing.MockClient((request) async {
      requests?.add(request);
      for (final entry in routes.entries) {
        if (request.url.path.endsWith(entry.key)) {
          return http.Response(entry.value.$2, entry.value.$1);
        }
      }
      return http.Response('{}', 404);
    });
  }

  setUp(() {
    client = MockClient();
  });

  group('listTokens', () {
    test('parses the token list', () async {
      final repo = buildRepo(
        responder({
          '/_synapse/admin/v1/registration_tokens': (
            200,
            '{"registration_tokens":[$tokenJson]}',
          ),
        }),
      );
      addTearDown(repo.dispose);

      final tokens = await repo.listTokens();

      expect(tokens, hasLength(1));
      final t = tokens.single;
      expect(t.token, 'abc123');
      expect(t.usesAllowed, 1);
      expect(t.usesRemaining, 1);
      expect(t.expiryTime, DateTime.utc(2030));
    });

    test('requests only valid tokens by default', () async {
      final requests = <http.Request>[];
      final repo = buildRepo(
        responder(
          {
            '/_synapse/admin/v1/registration_tokens': (
              200,
              '{"registration_tokens":[]}',
            ),
          },
          requests: requests,
        ),
      );
      addTearDown(repo.dispose);

      await repo.listTokens();

      expect(requests.single.url.queryParameters['valid'], 'true');
    });

    test('malformed list throws InviteServerException', () async {
      final repo = buildRepo(
        responder({
          '/_synapse/admin/v1/registration_tokens': (200, '{}'),
        }),
      );
      addTearDown(repo.dispose);

      expect(repo.listTokens(), throwsA(isA<InviteServerException>()));
    });
  });

  group('createToken', () {
    test('sends defaults and parses the created token', () async {
      final requests = <http.Request>[];
      final repo = buildRepo(
        responder(
          {
            '/_synapse/admin/v1/registration_tokens/new': (200, tokenJson),
          },
          requests: requests,
        ),
      );
      addTearDown(repo.dispose);

      final created = await repo.createToken();

      expect(created.token, 'abc123');
      final request = requests.single;
      expect(request.method, 'POST');
      expect(request.headers['authorization'], 'Bearer syt_test');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['uses_allowed'], 1);
      final expiry = body['expiry_time'] as int;
      final expected = DateTime.now()
          .add(const Duration(hours: 24))
          .millisecondsSinceEpoch;
      expect((expiry - expected).abs(), lessThan(60000));
    });

    test('sends an explicit token without a length', () async {
      final requests = <http.Request>[];
      final repo = buildRepo(
        responder(
          {
            '/_synapse/admin/v1/registration_tokens/new': (200, tokenJson),
          },
          requests: requests,
        ),
      );
      addTearDown(repo.dispose);
      final expiry = DateTime.utc(2030);

      await repo.createToken(
        token: 'customtok',
        usesAllowed: 5,
        expiryTime: expiry,
      );

      final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
      expect(body['token'], 'customtok');
      expect(body.containsKey('length'), isFalse);
      expect(body['uses_allowed'], 5);
      expect(
        body['expiry_time'],
        expiry.toUtc().millisecondsSinceEpoch,
      );
    });

    test('sends a length when no token is provided', () async {
      final requests = <http.Request>[];
      final repo = buildRepo(
        responder(
          {
            '/_synapse/admin/v1/registration_tokens/new': (200, tokenJson),
          },
          requests: requests,
        ),
      );
      addTearDown(repo.dispose);

      await repo.createToken(length: 24);

      final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
      expect(body['length'], 24);
      expect(body.containsKey('token'), isFalse);
    });
  });

  group('getToken', () {
    test('fetches a single token', () async {
      final repo = buildRepo(
        responder({
          '/_synapse/admin/v1/registration_tokens/abc123': (200, tokenJson),
        }),
      );
      addTearDown(repo.dispose);

      final token = await repo.getToken('abc123');

      expect(token.token, 'abc123');
    });

    test('404 throws InviteTokenNotFoundException', () async {
      final repo = buildRepo(responder({}));
      addTearDown(repo.dispose);

      expect(repo.getToken('nope'), throwsA(isA<InviteTokenNotFoundException>()));
    });
  });

  group('updateToken', () {
    test('sends only provided fields', () async {
      final requests = <http.Request>[];
      final repo = buildRepo(
        responder(
          {
            '/_synapse/admin/v1/registration_tokens/abc123': (200, tokenJson),
          },
          requests: requests,
        ),
      );
      addTearDown(repo.dispose);

      await repo.updateToken('abc123', usesAllowed: 5);

      final request = requests.single;
      expect(request.method, 'PUT');
      expect(jsonDecode(request.body), {'uses_allowed': 5});
    });
  });

  group('deleteToken', () {
    test('succeeds on 200', () async {
      final requests = <http.Request>[];
      final repo = buildRepo(
        responder(
          {
            '/_synapse/admin/v1/registration_tokens/abc123': (200, '{}'),
          },
          requests: requests,
        ),
      );
      addTearDown(repo.dispose);

      await repo.deleteToken('abc123');

      expect(requests.single.method, 'DELETE');
    });

    test('404 is a no-op', () async {
      final repo = buildRepo(responder({}));
      addTearDown(repo.dispose);

      await repo.deleteToken('gone');
    });
  });

  group('error mapping', () {
    test('403 throws InviteNotAdminException', () async {
      final repo = buildRepo(
        responder({
          '/_synapse/admin/v1/registration_tokens': (403, '{}'),
        }),
      );
      addTearDown(repo.dispose);

      expect(repo.listTokens(), throwsA(isA<InviteNotAdminException>()));
    });

    test('500 throws InviteServerException with status', () async {
      final repo = buildRepo(
        responder({
          '/_synapse/admin/v1/registration_tokens': (500, 'oops'),
        }),
      );
      addTearDown(repo.dispose);

      expect(
        repo.listTokens(),
        throwsA(
          isA<InviteServerException>()
              .having((e) => e.statusCode, 'statusCode', 500),
        ),
      );
    });

    test('network error throws InviteNetworkException', () async {
      final repo = buildRepo(
        http_testing.MockClient(
          (_) async => throw const SocketException('socket closed'),
        ),
      );
      addTearDown(repo.dispose);

      expect(repo.listTokens(), throwsA(isA<InviteNetworkException>()));
    });

    test('missing access token throws InviteServerException', () async {
      when(client.homeserver).thenReturn(Uri.parse('https://example.org'));
      when(client.accessToken).thenReturn(null);
      final repo = InviteRepository(
        clientService: MatrixClientService(client),
        httpClient: http_testing.MockClient((_) async => http.Response('{}', 200)),
      );
      addTearDown(repo.dispose);

      expect(repo.listTokens(), throwsA(isA<InviteServerException>()));
    });
  });

  test('KoheraRegistrationToken computes expiry and remaining uses', () {
    const token = KoheraRegistrationToken(
      token: 'x',
      usesAllowed: 3,
      pending: 1,
      completed: 1,
    );
    expect(token.usesRemaining, 1);

    final expired = KoheraRegistrationToken(
      token: 'y',
      pending: 0,
      completed: 0,
      expiryTime: DateTime.now().subtract(const Duration(days: 1)),
    );
    expect(expired.isExpired, isTrue);
  });
}
