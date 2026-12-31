import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:kohera/core/services/preferences_service.dart';
import 'package:kohera/core/utils/notification_filter.dart';
import 'package:kohera/core/utils/platform_info.dart';
import 'package:kohera/core/utils/poll_content.dart';
import 'package:kohera/data/models/call_constants.dart';
import 'package:kohera/data/models/kohera_event_types.dart';
import 'package:kohera/data/models/kohera_sync_event.dart';
import 'package:kohera/data/repositories/push_repository.dart';
import 'package:kohera/features/calling/services/call_service.dart';
import 'package:kohera/features/notifications/models/notification_constants.dart';
import 'package:kohera/features/notifications/services/notification_service.dart';
import 'package:unifiedpush/unifiedpush.dart';


class PushService {
  PushService({
    required this.pushRepository,
    required this.preferencesService,
    required this.notificationService,
    required this.callService,
  });

  final PushRepository pushRepository;
  final PreferencesService preferencesService;
  final NotificationService notificationService;
  final CallService callService;

  String? _currentEndpoint;
  bool _initialized = false;
  bool _disposed = false;

  static const String _appId = NotificationChannel.appId;
  static const String _defaultGatewayUrl =
      NotificationChannel.defaultGatewayUrl;

  // ── Initialization ───────────────────────────────────────────

  Future<void> init() async {
    if (!isNativeAndroid) return;
    if (_initialized) return;
    _initialized = true;

    await UnifiedPush.initialize(
      onNewEndpoint: _onNewEndpoint,
      onRegistrationFailed: _onRegistrationFailed,
      onUnregistered: _onUnregistered,
      onMessage: _onMessage,
    );

    final savedDistributor = preferencesService.pushDistributor;
    if (savedDistributor != null) {
      await UnifiedPush.saveDistributor(savedDistributor);
    }

    debugPrint('[Kohera] PushService initialized');
  }

  // ── Registration ─────────────────────────────────────────────

  Future<void> register() async {
    if (!isNativeAndroid) return;
    if (!preferencesService.pushEnabled) return;

    final hasDistributor = await UnifiedPush.tryUseCurrentOrDefaultDistributor();
    if (!hasDistributor) {
      debugPrint('[Kohera] No UnifiedPush distributor available');
      return;
    }

    await UnifiedPush.register();
    debugPrint('[Kohera] UnifiedPush registration requested');
  }

  Future<void> unregister() async {
    if (!isNativeAndroid) return;
    try {
      await _unregisterPusher();
    } catch (e) {
      debugPrint('[Kohera] Failed to unregister pusher: $e');
    }
    try {
      await UnifiedPush.unregister();
    } catch (e) {
      debugPrint('[Kohera] Failed to unregister from distributor: $e');
    }
    _currentEndpoint = null;
    debugPrint('[Kohera] UnifiedPush unregistered');
  }

  // ── UnifiedPush callbacks ────────────────────────────────────

  void _onNewEndpoint(PushEndpoint endpoint, String instance) {
    final url = endpoint.url;
    debugPrint('[Kohera] New push endpoint: $url');
    _currentEndpoint = url;
    unawaited(_registerPusher(url));
  }

  void _onRegistrationFailed(FailedReason reason, String instance) {
    debugPrint('[Kohera] Push registration failed: $reason');
  }

  void _onUnregistered(String instance) {
    debugPrint('[Kohera] Push unregistered by distributor');
    _currentEndpoint = null;
  }

  void _onMessage(PushMessage message, String instance) {
    unawaited(_processPushMessage(message.content));
  }

  // ── Pusher registration ──────────────────────────────────────

  Future<void> _registerPusher(String endpoint) async {
    if (_disposed) return;
    if (pushRepository.userId == null) return;

    final gatewayUrl = _gatewayUrl;

    try {
      await pushRepository.registerHttpPusher(
        appId: _appId,
        pushkey: endpoint,
        appDisplayName: NotificationChannel.appName,
        deviceDisplayName:
            pushRepository.deviceName ?? NotificationChannel.defaultDeviceName,
        lang: NotificationChannel.defaultLang,
        gatewayUrl: Uri.parse(gatewayUrl),
        profileTag: pushRepository.deviceId,
        format: 'event_id_only',
      );
      debugPrint('[Kohera] Pusher registered with gateway $gatewayUrl');
    } catch (e) {
      debugPrint('[Kohera] Failed to register pusher: $e');
    }
  }

  Future<void> _unregisterPusher() async {
    final endpoint = _currentEndpoint;
    if (endpoint == null) return;

    await pushRepository.deletePusherByKey(_appId, endpoint);
    debugPrint('[Kohera] Pusher unregistered from homeserver');
  }

  // ── Push message processing ──────────────────────────────────

  Future<void> _processPushMessage(Uint8List rawContent) async {
    if (_disposed) return;
    if (!preferencesService.osNotificationsEnabled) return;
    if (preferencesService.notificationLevel == NotificationLevel.off) return;

    try {
      final payload =
          json.decode(utf8.decode(rawContent)) as Map<String, dynamic>;
      final notification =
          payload['notification'] as Map<String, dynamic>?;
      if (notification == null) return;

      final eventId = notification['event_id'] as String?;
      final roomId = notification['room_id'] as String?;
      if (roomId == null) return;

      if (pushRepository.roomMutesNotifications(roomId)) return;

      if (eventId == null) {
        await notificationService.showPushNotification(
          roomId: roomId,
          title: pushRepository.roomDisplayName(roomId) ??
              NotificationText.newMessageTitle,
          body: NotificationText.newMessageBody,
        );
        return;
      }

      KoheraSyncEvent syncEvent;
      try {
        syncEvent = await pushRepository.roomEvent(roomId, eventId);
      } catch (e) {
        debugPrint('[Kohera] Failed to fetch push event: $e');
        await notificationService.showPushNotification(
          roomId: roomId,
          title: pushRepository.roomDisplayName(roomId) ??
              NotificationText.newMessageTitle,
          body: NotificationText.newMessageBody,
        );
        return;
      }

      if (syncEvent.type == KoheraEventTypes.callMemberMsc) {
        _handleCallEvent(roomId, syncEvent);
        return;
      }

      if (!pushRepository.roomExists(roomId)) {
        await notificationService.showPushNotification(
          roomId: roomId,
          title: NotificationText.newMessageTitle,
          body: NotificationText.newMessageBody,
        );
        return;
      }

      await _handleMessageEvent(roomId, syncEvent);
    } catch (e) {
      debugPrint('[Kohera] Push message processing error: $e');
    }
  }

  Future<void> _handleMessageEvent(
    String roomId,
    KoheraSyncEvent syncEvent,
  ) async {
    if (syncEvent.senderId == pushRepository.userId) return;

    String body;

    if (syncEvent.type == KoheraEventTypes.encrypted) {
      body = await _tryDecrypt(roomId, syncEvent);
    } else {
      body = pollBodyFromContent(syncEvent.type, syncEvent.content) ??
          syncEvent.body;
    }

    if (!shouldNotifyForEvent(
      eventBody: body,
      senderId: syncEvent.senderId,
      ownUserId: pushRepository.userId,
      ownLowerDisplayName: pushRepository
          .userDisplayName(roomId, pushRepository.userId ?? '')
          ?.toLowerCase(),
      prefs: preferencesService,
    )) {
      return;
    }

    final senderDisplayName = pushRepository.userDisplayName(
          roomId,
          syncEvent.senderId,
        ) ??
        syncEvent.senderId;
    final isDirect = pushRepository.isDirectChatRoom(roomId);

    await notificationService.showPushNotification(
      roomId: roomId,
      title: pushRepository.roomDisplayName(roomId) ?? roomId,
      subtitle: isDirect ? null : senderDisplayName,
      senderName: isDirect ? '' : senderDisplayName,
      body: body,
      androidMessages: [
        (
          senderName: senderDisplayName,
          body: body,
          timestamp: syncEvent.originServerTs ??
              DateTime.fromMillisecondsSinceEpoch(0),
        ),
      ],
      isGroupConversation: !isDirect,
    );
  }

  void _handleCallEvent(String roomId, KoheraSyncEvent event) {
    final content = event.content;
    if (content.isEmpty) return;
    final callId = content['call_id'] as String? ?? '';
    final callerName = pushRepository.roomDisplayName(roomId) ?? roomId;
    final isVideo = content[kIoKoheraIsVideo] == true;

    callService.handlePushCallInvite(
      roomId: roomId,
      callId: callId,
      callerName: callerName,
      isVideo: isVideo,
    );
  }

  // ── Decryption ───────────────────────────────────────────────

  Future<String> _tryDecrypt(String roomId, KoheraSyncEvent event) async {
    try {
      final decrypted = await pushRepository.decryptEvent(roomId, event)
          .timeout(const Duration(seconds: 3));
      if (decrypted != null) {
        final poll = pollBodyFromContent(decrypted.type, decrypted.content);
        if (poll != null) return poll;
      }
      return decrypted?.body ?? NotificationText.encryptedMessage;
    } catch (e) {
      debugPrint('[Kohera] Push decryption failed: $e');
      return NotificationText.encryptedMessage;
    }
  }

  // ── Gateway resolution ───────────────────────────────────────

  String get _gatewayUrl => _defaultGatewayUrl;

  // ── Distributor management ───────────────────────────────────

  Future<List<String>> getDistributors() => UnifiedPush.getDistributors();

  Future<void> selectDistributor(String distributor) async {
    await UnifiedPush.saveDistributor(distributor);
    await preferencesService.setPushDistributor(distributor);
    await unregister();
    await register();
  }

  // ── Lifecycle ────────────────────────────────────────────────

  void dispose() {
    _disposed = true;
    _initialized = false;
  }
}
