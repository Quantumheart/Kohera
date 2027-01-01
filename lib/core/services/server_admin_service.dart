import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:kohera/data/services/matrix_client_service.dart';
import 'package:matrix/matrix.dart';

/// Detects whether the signed-in account is a Synapse server admin.
///
/// Matrix has no client-server endpoint for admin status, so detection
/// probes the Synapse admin API: a 200 from
/// `GET /_synapse/admin/v2/users/<userId>` with `admin: true` means admin,
/// a 403 means not. The probe only runs when the server software reports
/// Synapse in `GET /_matrix/client/versions`, and never for sessions
/// without an access token (guests, logged-out). The result is cached for
/// the session lifetime and re-probed on login or restore.
class ServerAdminService extends ChangeNotifier {
  ServerAdminService({
    required MatrixClientService matrixClientService,
    http.Client? httpClient,
  })  : _matrixClientService = matrixClientService,
        _http = httpClient ?? http.Client() {
    _loginStateSub = _matrixClientService.client.onLoginStateChanged.stream
        .listen(_onLoginState);
    if (_matrixClientService.client.onLoginStateChanged.value ==
        LoginState.loggedIn) {
      unawaited(probe());
    }
  }

  final MatrixClientService _matrixClientService;
  final http.Client _http;

  StreamSubscription<LoginState>? _loginStateSub;

  bool _isServerAdmin = false;

  /// Whether the signed-in account is a Synapse server admin.
  bool get isServerAdmin => _isServerAdmin;

  bool _probed = false;

  /// Whether detection has completed for the current login session.
  bool get probed => _probed;

  bool _disposed = false;

  void _onLoginState(LoginState state) {
    switch (state) {
      case LoginState.loggedIn:
        unawaited(probe());
      case LoginState.loggedOut:
      case LoginState.softLoggedOut:
        _reset();
    }
  }

  void _reset() {
    _probed = false;
    if (_isServerAdmin) {
      _isServerAdmin = false;
      _notify();
    }
  }

  Future<void> probe() async {
    if (_probed || _disposed) return;
    _probed = true;

    final client = _matrixClientService.client;
    final homeserver = client.homeserver;
    final userId = client.userID;
    final token = client.accessToken;

    // Guests and unauthenticated sessions have no admin surface.
    if (homeserver == null || userId == null || token == null) {
      _setAdmin(false);
      return;
    }

    try {
      if (!await _isSynapse(homeserver)) {
        _setAdmin(false);
        return;
      }
      _setAdmin(await _probeSynapseAdmin(homeserver, userId, token));
    } catch (e) {
      debugPrint('[Kohera] Server admin probe failed: $e');
      _setAdmin(false);
    }
  }

  Future<bool> _isSynapse(Uri homeserver) async {
    final response = await _http.get(
      homeserver.replace(path: '/_matrix/client/versions'),
    );
    if (response.statusCode != 200) return false;
    final json = jsonDecode(response.body);
    if (json is! Map) return false;
    final server = json['server'];
    if (server is! Map) return false;
    final name = server['name'];
    return name is String && name.toLowerCase().contains('synapse');
  }

  Future<bool> _probeSynapseAdmin(
    Uri homeserver,
    String userId,
    String accessToken,
  ) async {
    final response = await _http.get(
      homeserver.replace(
        path: '/_synapse/admin/v2/users/${Uri.encodeComponent(userId)}',
      ),
      headers: {'authorization': 'Bearer $accessToken'},
    );
    if (response.statusCode == 403) return false;
    if (response.statusCode != 200) {
      debugPrint(
        '[Kohera] Unexpected admin probe status: ${response.statusCode}',
      );
      return false;
    }
    final json = jsonDecode(response.body);
    return json is Map && json['admin'] == true;
  }

  void _setAdmin(bool value) {
    if (_disposed || _isServerAdmin == value) return;
    _isServerAdmin = value;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_loginStateSub?.cancel());
    _loginStateSub = null;
    _http.close();
    super.dispose();
  }
}
