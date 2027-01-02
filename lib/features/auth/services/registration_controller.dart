import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:kohera/core/services/client_manager.dart';
import 'package:kohera/core/services/matrix_service.dart';
import 'package:kohera/core/utils/network_error.dart';
import 'package:kohera/data/models/kohera_auth_exception.dart';
import 'package:kohera/data/models/kohera_uia_auth.dart';
import 'package:kohera/data/repositories/auth_repository.dart';
import 'package:kohera/features/auth/services/recaptcha_server.dart';
import 'package:kohera/features/e2ee/services/bootstrap_controller.dart' show BootstrapController;

/// States for the registration flow state machine.
enum RegistrationState {
  checkingServer,
  registrationDisabled,
  formReady,
  enterEmail,
  recaptcha,
  acceptTerms,
  registering,
  done,
  error,
}

/// Business logic for the registration flow.
///
/// Follows the same ChangeNotifier state-machine pattern as
/// [BootstrapController]. The screen listens to [notifyListeners]
/// and reads the public getters.
class RegistrationController extends ChangeNotifier {
  RegistrationController({
    required this.matrixService,
    required this.authRepository,
    required this.clientManager,
    required String homeserver,
    String? inviteToken,
  })  : _homeserver = homeserver,
        _inviteToken = inviteToken;

  final MatrixService matrixService;
  final AuthRepository authRepository;
  final ClientManager clientManager;

  String _homeserver;
  String get homeserver => _homeserver;

  /// Token carried by an invite deep link, pre-validated after each
  /// successful server check. Unverified until proven otherwise.
  final String? _inviteToken;

  // ── State fields ──────────────────────────────────────────────

  RegistrationState _state = RegistrationState.checkingServer;
  RegistrationState get state => _state;

  String? _error;
  String? get error => _error;

  String? _usernameError;
  String? get usernameError => _usernameError;

  String? _passwordError;
  String? get passwordError => _passwordError;

  String? _tokenError;
  String? get tokenError => _tokenError;

  String _username = '';
  String _password = '';
  String _token = '';

  List<String> _registrationStages = [];

  /// Whether the server requires a registration token.
  bool get requiresToken =>
      _registrationStages.contains('m.login.registration_token');

  // UIA tracking
  String? _session;
  List<List<String>> _flows = [];
  List<String> _completedStages = [];
  Map<String, dynamic> _uiaParams = {};

  // ── reCAPTCHA ───────────────────────────────────────────────
  RecaptchaServer? _recaptchaServer;
  bool _recaptchaWaiting = false;

  /// True while the system browser is open waiting for the user.
  bool get recaptchaWaiting => _recaptchaWaiting;

  /// Public key for the reCAPTCHA widget, from UIA params.
  String? get recaptchaPublicKey {
    final p = _uiaParams['m.login.recaptcha'];
    return p is Map ? p['public_key'] as String? : null;
  }

  /// Policy list from UIA params for the Terms of Service stage.
  List<({String name, String url})> get termsOfServicePolicies {
    final termsParams = _uiaParams['m.login.terms'];
    if (termsParams is! Map) return const [];
    final policies = termsParams['policies'];
    if (policies is! Map) return const [];

    final result = <({String name, String url})>[];
    for (final entry in policies.entries) {
      final policy = entry.value;
      if (policy is! Map) continue;
      // Each policy has locale keys (e.g. 'en') mapping to {name, url},
      // plus a 'version' key (String). Find the first locale entry.
      for (final localeEntry in policy.entries) {
        if (localeEntry.value is! Map) continue;
        final localised = localeEntry.value as Map;
        final name = localised['name'] as String?;
        final url = localised['url'] as String?;
        if (name != null && url != null) {
          result.add((name: name, url: url));
          break;
        }
      }
    }
    return result;
  }

  bool _isDisposed = false;

  /// Whether the server has been checked and supports registration.
  bool get serverReady => _state == RegistrationState.formReady;

  // ── Server check ──────────────────────────────────────────────

  int _checkGeneration = 0;

  Future<void> updateHomeserver(String newHomeserver) async {
    _homeserver = newHomeserver;
    _usernameError = null;
    _passwordError = null;
    _tokenError = null;
    _error = null;
    await checkServer();
  }

  Future<void> checkServer() async {
    _state = RegistrationState.checkingServer;
    _notify();

    final generation = ++_checkGeneration;

    try {
      final caps =
          await authRepository.getServerAuthCapabilities(_homeserver);
      if (_isDisposed || generation != _checkGeneration) return;

      if (!caps.supportsRegistration) {
        _state = RegistrationState.registrationDisabled;
        _registrationStages = const [];
      } else {
        _registrationStages = caps.registrationStages;
        _state = RegistrationState.formReady;
      }
      _notify();
      if (_state == RegistrationState.formReady &&
          _inviteToken != null &&
          requiresToken) {
        unawaited(_validateInviteToken());
      }
    } catch (e) {
      if (_isDisposed || generation != _checkGeneration) return;
      _state = RegistrationState.error;
      _error = e.toString();
      _notify();
    }
  }

  /// Pre-validates the invite token. An invalid token surfaces an inline
  /// error while leaving the field editable; an unsupported endpoint or a
  /// network failure skips pre-validation silently.
  Future<void> _validateInviteToken() async {
    final token = _inviteToken;
    if (token == null) return;
    try {
      final valid = await authRepository.validateRegistrationToken(token);
      if (_isDisposed) return;
      if (valid == false) {
        _tokenError = 'This invite has expired or was already used';
        _notify();
      }
    } catch (e) {
      debugPrint('[Kohera] Invite token pre-validation failed: $e');
    }
  }

  /// Clears the inline token error (e.g. when the user edits the field).
  void clearTokenError() {
    if (_tokenError == null) return;
    _tokenError = null;
    _notify();
  }

  // ── Form submission ─────────────────────────────────────────────

  Future<void> submitForm({
    required String username,
    required String password,
    String token = '',
  }) async {
    if (_state != RegistrationState.formReady) return;

    _usernameError = null;
    _passwordError = null;
    _tokenError = null;
    _error = null;

    if (username.trim().isEmpty) {
      _usernameError = 'Please enter a username';
      _notify();
      return;
    }
    if (password.isEmpty) {
      _passwordError = 'Please enter a password';
      _notify();
      return;
    }
    if (password.length < 8) {
      _passwordError = 'Password must be at least 8 characters';
      _notify();
      return;
    }
    if (requiresToken && token.trim().isEmpty) {
      _tokenError = 'Please enter a registration token';
      _notify();
      return;
    }

    _username = username.trim();
    _password = password;
    _token = token.trim();

    _state = RegistrationState.registering;
    _notify();

    // Ensure the client homeserver is set before making API calls.
    var hs = _homeserver.trim();
    if (!hs.startsWith('http')) hs = 'https://$hs';
    try {
      await authRepository.checkHomeserver(Uri.parse(hs));
    } catch (e) {
      _state = RegistrationState.error;
      _error = e.toString();
      _notify();
      return;
    }

    if (_isDisposed) return;
    await _attemptRegister();
  }

  Future<void> _attemptRegister({KoheraUiaAuth? auth}) async {
    _state = RegistrationState.registering;
    _notify();

    try {
      await authRepository.registerAndComplete(
        username: _username,
        password: _password,
        initialDeviceDisplayName: 'Kohera Flutter',
        auth: auth,
      );

      if (_isDisposed) return;
      if (!clientManager.services.contains(matrixService)) {
        await clientManager.commitPendingService();
      }
      _clearCredentials();
      _state = RegistrationState.done;
      _notify();
    } on KoheraAuthException catch (e) {
      if (_isDisposed) return;

      // UIA challenge — parse flows and advance to next stage.
      if (e.raw.containsKey('flows')) {
        _session = e.raw['session'] as String?;
        _completedStages =
            List<String>.from(e.raw['completed'] as List? ?? []);
        _flows = (e.raw['flows'] as List?)
                ?.map((f) =>
                    List<String>.from((f as Map)['stages'] as List? ?? []),)
                .toList() ??
            [];
        _uiaParams = Map<String, dynamic>.from(
          e.raw['params'] as Map? ?? {},
        );
        await _advanceToNextStage();
        return;
      }

      // Route username/password errors to their respective fields
      // so they display inline rather than as a generic error.
      if (_isUsernameError(e.errcode)) {
        _usernameError = _humanReadableError(e);
        _state = RegistrationState.formReady;
      } else {
        _state = RegistrationState.error;
        _error = _humanReadableError(e);
      }
      _notify();
    } catch (e) {
      if (_isDisposed) return;
      _state = RegistrationState.error;
      _error = _friendlyError(e);
      _notify();
    }
  }

  Future<void> _advanceToNextStage() async {
    final bestFlow = _findBestFlow();
    final nextStage = bestFlow.firstWhere(
      (s) => !_completedStages.contains(s),
      orElse: () => '',
    );

    switch (nextStage) {
      case kUiaDummy:
        // Auto-complete dummy stage.
        await _attemptRegister(
          auth: KoheraUiaAuth(
            type: kUiaDummy,
            session: _session,
          ),
        );
        return;
      case 'm.login.registration_token':
        // Auto-complete with the token collected from the form.
        await _attemptRegister(
          auth: KoheraUiaAuth(
            type: kUiaRegistrationToken,
            session: _session,
            params: {'token': _token},
          ),
        );
        return;
      case kUiaEmailIdentity:
        _state = RegistrationState.enterEmail;
      case kUiaRecaptcha:
        _state = RegistrationState.recaptcha;
      case 'm.login.terms':
        _state = RegistrationState.acceptTerms;
      case '':
        // All stages completed but no success response — shouldn't happen.
        _state = RegistrationState.error;
        _error = 'Registration failed unexpectedly';
      default:
        _state = RegistrationState.error;
        _error = 'Unsupported registration step: $nextStage';
    }
    _notify();
  }

  static const Set<String> _supportedStages = {
    kUiaDummy,
    kUiaEmailIdentity,
    kUiaRecaptcha,
    kUiaTerms,
    kUiaRegistrationToken,
  };

  List<String> _findBestFlow() {
    if (_flows.isEmpty) return [];
    // Prefer flows where all remaining stages are supported, then fewest remaining.
    return _flows.reduce((a, b) {
      final aRemaining = a.where((s) => !_completedStages.contains(s));
      final bRemaining = b.where((s) => !_completedStages.contains(s));
      final aSupported = aRemaining.every((s) => _supportedStages.contains(s));
      final bSupported = bRemaining.every((s) => _supportedStages.contains(s));
      if (aSupported != bSupported) return aSupported ? a : b;
      return aRemaining.length <= bRemaining.length ? a : b;
    });
  }

  // ── reCAPTCHA submission ──────────────────────────────────────

  Future<void> submitRecaptcha() async {
    if (_state != RegistrationState.recaptcha) return;

    final publicKey = recaptchaPublicKey;
    if (publicKey == null || publicKey.isEmpty) {
      _state = RegistrationState.error;
      _error = 'Server did not provide a reCAPTCHA site key';
      _notify();
      return;
    }

    _recaptchaServer?.dispose();

    final server = RecaptchaServer(siteKey: publicKey);
    _recaptchaServer = server;

    try {
      final url = await server.start();
      debugPrint('[Kohera] Opening reCAPTCHA page: $url');

      await server.launch(Uri.parse(url));

      _recaptchaWaiting = true;
      _notify();

      final token = await server.tokenFuture;
      _recaptchaWaiting = false;
      _recaptchaServer = null;

      if (_isDisposed) return;

      await _attemptRegister(
        auth: KoheraUiaAuth(
          type: kUiaRecaptcha,
          session: _session,
          params: {'response': token},
        ),
      );
    } on RecaptchaException catch (e) {
      if (_isDisposed) return;
      _recaptchaWaiting = false;
      _recaptchaServer = null;
      _state = RegistrationState.error;
      _error = e.message;
      _notify();
    } catch (e) {
      if (_isDisposed) return;
      _recaptchaWaiting = false;
      _recaptchaServer = null;
      _state = RegistrationState.error;
      _error = _friendlyError(e);
      _notify();
    }
  }

  // ── Terms submission ────────────────────────────────────────

  Future<void> submitTerms() async {
    if (_state != RegistrationState.acceptTerms) return;

    await _attemptRegister(
      auth: KoheraUiaAuth(
        type: kUiaTerms,
        session: _session,
      ),
    );
  }

  // ── Error mapping ──────────────────────────────────────────────

  static const _usernameErrcodes = {
    'M_USER_IN_USE',
    'M_INVALID_USERNAME',
    'M_EXCLUSIVE',
  };

  bool _isUsernameError(String? errcode) =>
      _usernameErrcodes.contains(errcode);

  String _humanReadableError(KoheraAuthException e) {
    switch (e.errcode) {
      case 'M_USER_IN_USE':
        return 'This username is already taken';
      case 'M_INVALID_USERNAME':
        return 'Username contains invalid characters';
      case 'M_EXCLUSIVE':
        return 'This username is reserved';
      case 'M_FORBIDDEN':
        return 'Registration is not allowed on this server';
      case 'M_THREEPID_IN_USE':
        return 'This email is already registered';
      case 'M_THREEPID_DENIED':
        return 'This email domain is not allowed';
      default:
        return e.message;
    }
  }

  /// Converts common non-Matrix exceptions to user-friendly messages.
  static String _friendlyError(Object e) {
    if (isNetworkError(e)) return 'Could not reach server';
    if (e is TimeoutException) return 'Connection timed out';
    if (e is FormatException) return 'Invalid server response';
    return e.toString();
  }

  // ── Cancel ──────────────────────────────────────────────────────

  /// Resets the controller from a UIA dead-end back to [RegistrationState.formReady].
  void cancelRegistration() {
    _recaptchaServer?.dispose();
    _recaptchaServer = null;
    _recaptchaWaiting = false;
    _session = null;
    _flows = [];
    _completedStages = [];
    _uiaParams = {};
    _error = null;
    _state = RegistrationState.formReady;
    _notify();
  }

  // ── Internals ──────────────────────────────────────────────────

  void _clearCredentials() {
    _username = '';
    _password = '';
    _token = '';
  }

  void _notify() {
    if (!_isDisposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _recaptchaServer?.dispose();
    _recaptchaServer = null;
    _clearCredentials();
    super.dispose();
  }
}

/// [AuthenticationData] subclass for the `m.login.recaptcha` UIA stage.

/// [AuthenticationData] subclass for the `m.login.registration_token` UIA stage.
