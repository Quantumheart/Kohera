import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' as http_testing;
import 'package:kohera/core/services/server_admin_service.dart';
import 'package:kohera/data/services/matrix_client_service.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/utils/cached_stream_controller.dart';
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';

import 'server_admin_service_test.mocks.dart';

@GenerateNiceMocks([MockSpec<Client>()])
void main() {
  const userId = '@alice:example.org';
  const token = 'syt_test_token';
  final homeserver = Uri.parse('https://example.org');

  late MockClient client;
  late CachedStreamController<LoginState> loginState;

  http_testing.MockClient httpMock({
    int versionsStatus = 200,
    String versionsBody =
        '{"versions":["v1.11"],"server":{"name":"Synapse","version":"1.120.0"}}',
    int adminStatus = 200,
    String adminBody = '{"admin":true}',
    List<http.Request>? requests,
    bool throwOnRequest = false,
  }) {
    return http_testing.MockClient((request) async {
      requests?.add(request);
      if (throwOnRequest) throw Exception('network down');
      if (request.url.path.endsWith('/_matrix/client/versions')) {
        return http.Response(versionsBody, versionsStatus);
      }
      if (request.url.path.contains('/_synapse/admin/v2/users/')) {
        return http.Response(adminBody, adminStatus);
      }
      return http.Response('{}', 404);
    });
  }

  ServerAdminService buildService(http.Client httpClient) {
    when(client.homeserver).thenReturn(homeserver);
    when(client.userID).thenReturn(userId);
    when(client.accessToken).thenReturn(token);
    return ServerAdminService(
      matrixClientService: MatrixClientService(client),
      httpClient: httpClient,
    );
  }

  setUp(() {
    client = MockClient();
    loginState = CachedStreamController<LoginState>();
    when(client.onLoginStateChanged).thenReturn(loginState);
  });

  test('synapse admin account is detected', () async {
    final service = buildService(httpMock());
    addTearDown(service.dispose);

    await service.probe();

    expect(service.isServerAdmin, isTrue);
    expect(service.probed, isTrue);
  });

  test('403 from admin endpoint means not admin', () async {
    final service = buildService(httpMock(adminStatus: 403));
    addTearDown(service.dispose);

    await service.probe();

    expect(service.isServerAdmin, isFalse);
  });

  test('admin false in response means not admin', () async {
    final service = buildService(httpMock(adminBody: '{"admin":false}'));
    addTearDown(service.dispose);

    await service.probe();

    expect(service.isServerAdmin, isFalse);
  });

  test('non-synapse server skips the admin probe', () async {
    final requests = <http.Request>[];
    final service = buildService(
      httpMock(
        requests: requests,
        versionsBody:
            '{"versions":["v1.11"],"server":{"name":"conduwuit","version":"0.7"}}',
      ),
    );
    addTearDown(service.dispose);

    await service.probe();

    expect(service.isServerAdmin, isFalse);
    expect(requests, hasLength(1));
    expect(requests.single.url.path, endsWith('/_matrix/client/versions'));
  });

  test('session without access token never sends requests', () async {
    final requests = <http.Request>[];
    when(client.accessToken).thenReturn(null);
    final service = buildService(httpMock(requests: requests));
    addTearDown(service.dispose);
    when(client.accessToken).thenReturn(null);

    await service.probe();

    expect(service.isServerAdmin, isFalse);
    expect(requests, isEmpty);
  });

  test('network failure reports not admin', () async {
    final service = buildService(httpMock(throwOnRequest: true));
    addTearDown(service.dispose);

    await service.probe();

    expect(service.isServerAdmin, isFalse);
    expect(service.probed, isTrue);
  });

  test('probe result is cached for the session', () async {
    final requests = <http.Request>[];
    final service = buildService(httpMock(requests: requests));
    addTearDown(service.dispose);

    await service.probe();
    await service.probe();

    expect(requests, hasLength(2));
  });

  test('sends bearer token to the admin endpoint', () async {
    final requests = <http.Request>[];
    final service = buildService(httpMock(requests: requests));
    addTearDown(service.dispose);

    await service.probe();

    final adminRequest = requests.firstWhere(
      (r) => r.url.path.contains('/_synapse/'),
    );
    expect(adminRequest.headers['authorization'], 'Bearer $token');
    expect(
      adminRequest.url.path,
      '/_synapse/admin/v2/users/${Uri.encodeComponent(userId)}',
    );
  });

  test('notifies listeners when admin state changes', () async {
    final service = buildService(httpMock());
    addTearDown(service.dispose);
    var notifications = 0;
    service.addListener(() => notifications++);

    await service.probe();

    expect(notifications, 1);
  });

  test('logout resets state and re-login re-probes', () async {
    final requests = <http.Request>[];
    final service = buildService(httpMock(requests: requests));
    addTearDown(service.dispose);

    loginState.add(LoginState.loggedIn);
    await pumpEventQueue();
    expect(service.isServerAdmin, isTrue);
    expect(requests, hasLength(2));

    loginState.add(LoginState.loggedOut);
    await pumpEventQueue();
    expect(service.isServerAdmin, isFalse);
    expect(service.probed, isFalse);

    loginState.add(LoginState.loggedIn);
    await pumpEventQueue();
    expect(service.isServerAdmin, isTrue);
    expect(requests, hasLength(4));
  });

  test('malformed versions response means not synapse', () async {
    final service = buildService(httpMock(versionsBody: 'not json'));
    addTearDown(service.dispose);

    await service.probe();

    expect(service.isServerAdmin, isFalse);
  });

  test('versions response without server key means not synapse', () async {
    final service = buildService(
      httpMock(versionsBody: jsonEncode({'versions': <String>[]})),
    );
    addTearDown(service.dispose);

    await service.probe();

    expect(service.isServerAdmin, isFalse);
  });
}
