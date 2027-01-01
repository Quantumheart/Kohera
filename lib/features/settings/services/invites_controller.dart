import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:kohera/data/models/kohera_invite_exception.dart';
import 'package:kohera/data/models/kohera_registration_token.dart';
import 'package:kohera/data/repositories/invite_repository.dart';

/// States for the invites screen.
enum InvitesState { loading, ready, error }

/// Business logic for the invites screen: loads the server's registration
/// tokens and revokes them. Follows the [RegistrationController]
/// ChangeNotifier state-machine pattern.
class InvitesController extends ChangeNotifier {
  InvitesController({required InviteRepository inviteRepository})
      : _inviteRepository = inviteRepository {
    unawaited(refresh());
  }

  final InviteRepository _inviteRepository;

  InvitesState _state = InvitesState.loading;
  InvitesState get state => _state;

  List<KoheraRegistrationToken> _tokens = const [];
  List<KoheraRegistrationToken> get tokens => _tokens;

  String? _error;
  String? get error => _error;

  bool _isDisposed = false;

  Future<void> refresh() async {
    _state = InvitesState.loading;
    _error = null;
    _notify();
    try {
      final tokens = await _inviteRepository.listTokens();
      if (_isDisposed) return;
      _tokens = tokens;
      _state = InvitesState.ready;
    } on InviteNotAdminException {
      if (_isDisposed) return;
      _state = InvitesState.error;
      _error = 'This account is not a server admin';
    } on InviteNetworkException {
      if (_isDisposed) return;
      _state = InvitesState.error;
      _error = 'Could not reach server';
    } catch (e) {
      if (_isDisposed) return;
      _state = InvitesState.error;
      _error = e.toString();
    }
    _notify();
  }

  /// Revokes [token] and refreshes the list on success.
  Future<void> revoke(String token) async {
    try {
      await _inviteRepository.deleteToken(token);
    } on InviteTokenNotFoundException {
      // Already gone server-side; refresh to converge.
    } catch (e) {
      if (_isDisposed) return;
      _state = InvitesState.error;
      _error = e is InviteNetworkException
          ? 'Could not reach server'
          : e.toString();
      _notify();
      return;
    }
    if (_isDisposed) return;
    await refresh();
  }

  void _notify() {
    if (!_isDisposed) notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }
}
