import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:kohera/core/utils/network_error.dart';
import 'package:kohera/data/models/kohera_invite_exception.dart';
import 'package:kohera/data/models/kohera_registration_token.dart';
import 'package:kohera/data/services/matrix_client_service.dart';

/// Wraps the Synapse registration-token admin API.
///
/// The `matrix` SDK does not expose these endpoints, so this repository is
/// the only place the `/_synapse/admin/v1/registration_tokens` URLs appear.
/// Every call requires a server-admin access token; the server enforces
/// authorization and a 403 surfaces as [InviteNotAdminException].
class InviteRepository {
  InviteRepository({
    required MatrixClientService clientService,
    http.Client? httpClient,
  })  : _clientService = clientService,
        _http = httpClient ?? http.Client();

  final MatrixClientService _clientService;
  final http.Client _http;

  /// Base URL of the connected homeserver, for building invite links.
  String? get homeserverUrl => _clientService.client.homeserver?.toString();

  static const _basePath = '/_synapse/admin/v1/registration_tokens';

  Uri _url(String path, [Map<String, String>? query]) {
    final homeserver = _clientService.client.homeserver;
    if (homeserver == null) {
      throw const InviteServerException('No homeserver configured');
    }
    return homeserver.replace(path: path, queryParameters: query);
  }

  Map<String, String> get _headers {
    final token = _clientService.client.accessToken;
    if (token == null) {
      throw const InviteServerException('Not authenticated');
    }
    return {
      'authorization': 'Bearer $token',
      'content-type': 'application/json',
    };
  }

  /// Lists registration tokens; [valid] restricts to tokens still usable.
  Future<List<KoheraRegistrationToken>> listTokens({bool valid = true}) async {
    final json = await _request(
      (h) => _http.get(
        _url(_basePath, {'valid': valid.toString()}),
        headers: h,
      ),
    );
    final tokens = json['registration_tokens'];
    if (tokens is! List) {
      throw const InviteServerException('Malformed token list response');
    }
    return tokens
        .whereType<Map<String, Object?>>()
        .map(KoheraRegistrationToken.fromJson)
        .toList();
  }

  /// Creates a token. When [token] is provided the server stores it
  /// as-is and [length] is ignored; otherwise the server generates a
  /// random string of [length] characters. Defaults: one use, expires 24
  /// hours after creation when [expiryTime] is null.
  Future<KoheraRegistrationToken> createToken({
    String? token,
    int length = 16,
    int usesAllowed = 1,
    DateTime? expiryTime,
  }) async {
    final expiry =
        expiryTime ?? DateTime.now().add(const Duration(hours: 24));
    final json = await _request(
      (h) => _http.post(
        _url('$_basePath/new'),
        headers: h,
        body: jsonEncode({
          if (token != null) 'token': token else 'length': length,
          'uses_allowed': usesAllowed,
          'expiry_time': expiry.toUtc().millisecondsSinceEpoch,
        }),
      ),
    );
    return _parseToken(json);
  }

  /// Fetches a single token by its string.
  Future<KoheraRegistrationToken> getToken(String token) async {
    final json = await _request(
      (h) => _http.get(_url(_tokenPath(token)), headers: h),
    );
    return _parseToken(json);
  }

  /// Updates [usesAllowed] and/or [expiryTime] for an existing token.
  Future<KoheraRegistrationToken> updateToken(
    String token, {
    int? usesAllowed,
    DateTime? expiryTime,
  }) async {
    final json = await _request(
      (h) => _http.put(
        _url(_tokenPath(token)),
        headers: h,
        body: jsonEncode({
          'uses_allowed': ?usesAllowed,
          'expiry_time': ?expiryTime?.toUtc().millisecondsSinceEpoch,
        }),
      ),
    );
    return _parseToken(json);
  }

  /// Revokes a token. Deleting an already-gone token is a no-op.
  Future<void> deleteToken(String token) async {
    await _request(
      (h) => _http.delete(_url(_tokenPath(token)), headers: h),
      allowNotFound: true,
    );
  }

  String _tokenPath(String token) =>
      '$_basePath/${Uri.encodeComponent(token)}';

  Future<Map<String, Object?>> _request(
    Future<http.Response> Function(Map<String, String> headers) send, {
    bool allowNotFound = false,
  }) async {
    final http.Response response;
    try {
      response = await send(_headers);
    } catch (e) {
      if (isNetworkError(e) || e is TimeoutException) {
        throw const InviteNetworkException();
      }
      rethrow;
    }

    if (response.statusCode == 403) {
      throw const InviteNotAdminException();
    }
    if (response.statusCode == 404 && allowNotFound) {
      return const {};
    }
    if (response.statusCode == 404) {
      throw const InviteTokenNotFoundException();
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw InviteServerException(
        'HTTP ${response.statusCode}',
        statusCode: response.statusCode,
      );
    }
    if (response.body.isEmpty) return const {};
    final json = jsonDecode(response.body);
    if (json is! Map) {
      throw const InviteServerException('Malformed response');
    }
    return json.cast<String, Object?>();
  }

  KoheraRegistrationToken _parseToken(Map<String, Object?> json) {
    if (json['token'] is! String) {
      throw const InviteServerException('Malformed token response');
    }
    return KoheraRegistrationToken.fromJson(json);
  }

  void dispose() {
    _http.close();
  }
}
