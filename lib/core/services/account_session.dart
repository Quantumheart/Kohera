import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:kohera/core/services/auth_service.dart';
import 'package:kohera/core/services/client_avatar_resolver.dart';
import 'package:kohera/core/services/client_media_resolver.dart';
import 'package:kohera/core/services/draft_store.dart';
import 'package:kohera/core/services/secure_storage.dart';
import 'package:kohera/core/services/server_admin_service.dart';
import 'package:kohera/core/services/sync_service.dart';
import 'package:kohera/core/state/key_backup_setup_state.dart';
import 'package:kohera/core/state/selection_controller.dart';
import 'package:kohera/core/state/uia_interaction_controller.dart';
import 'package:kohera/data/repositories/invite_repository.dart';
import 'package:kohera/data/repositories/key_backup_repository.dart';
import 'package:kohera/data/repositories/message_repository.dart';
import 'package:kohera/data/repositories/message_search_repository.dart';
import 'package:kohera/data/repositories/outbox_repository.dart';
import 'package:kohera/data/repositories/push_rule_repository.dart';
import 'package:kohera/data/repositories/space_tree_repository.dart';
import 'package:kohera/data/repositories/sticker_pack_repository.dart';
import 'package:kohera/data/repositories/user_repository.dart';
import 'package:kohera/data/services/avatar_resolver.dart';
import 'package:kohera/data/services/matrix_client_service.dart';
import 'package:kohera/data/services/media_resolver.dart';
import 'package:kohera/data/services/message_indexer_service.dart';
import 'package:kohera/data/services/password_cache.dart';
import 'package:kohera/data/services/presence_service.dart';
import 'package:matrix/matrix.dart';

/// Per-account composition root. Builds the sub-service graph in dependency
/// order and owns its disposal. One [AccountSession] exists per account;
/// [ClientManager] holds N of them and [MatrixService] coordinates one.
class AccountSession {
  final MatrixClientService _matrixClientService;
  final FlutterSecureStorage _flutterSecureStorage;

  MatrixClientService get matrixClientService => _matrixClientService;
  Client get client => _matrixClientService.client;
  String? get userID => _matrixClientService.client.userID;

  late final PasswordCache passwordCache;
  late final UiaInteractionController uia;
  late final KeyBackupSetupState keyBackupSetupState;
  late final SpaceTreeRepository spaceTree;
  late final SelectionController selectionController;
  late final PresenceService presence;
  late final SyncService sync;
  late final AuthService auth;
  late final AvatarResolver avatarResolver;
  late final MediaResolver mediaResolver;
  late final MessageRepository messageRepository;
  late final MessageSearchRepository messageSearchRepository;
  late final KeyBackupRepository keyBackupRepository;
  late final UserRepository userRepository;
  late final OutboxRepository outboxRepository;
  late final PushRuleRepository pushRuleRepository;
  late final StickerPackRepository stickerPackRepository;
  late final InviteRepository inviteRepository;
  late final ServerAdminService serverAdmin;

  final String clientName;

  bool _disposed = false;
  bool get disposed => _disposed;

  AccountSession({
    required MatrixClientService matrixClientService,
    FlutterSecureStorage? storage,
    this.clientName = 'default',
  }) : _matrixClientService = matrixClientService,
       _flutterSecureStorage =
           storage ??
           KoheraSecureStorage(
             iOptions: const IOSOptions(
               groupId: AppConstants.groupId,
               accessibility: KeychainAccessibility.first_unlock,
             ),
             webOptions: const WebOptions(
               dbName: AccountSessionConstants.dbName,
               publicKey: AccountSessionConstants.publicKey,
             ),
           ) {
    passwordCache = PasswordCache();
    uia = UiaInteractionController(
      matrixClientService: _matrixClientService,
      passwordCache: passwordCache,
    );
    keyBackupSetupState = KeyBackupSetupState(
      clientService: _matrixClientService,
      storage: _flutterSecureStorage,
    );
    spaceTree = SpaceTreeRepository(clientService: matrixClientService);
    selectionController =
        SelectionController(clientService: matrixClientService);
    presence = PresenceService(matrixClientService: matrixClientService);
    sync = SyncService(
      matrixClientService: matrixClientService,
      onPostSyncBackup: () async {
        await keyBackupRepository.tryAutoUnlockBackup();
      },
      shouldRetryBackup: () =>
          keyBackupRepository.chatBackupNeeded != false,
    );
    auth = AuthService(
      matrixClientService: matrixClientService,
      storage: _flutterSecureStorage,
      clientName: clientName,
      sync: sync,
      presence: presence,
      passwordCache: passwordCache,
      onLogoutCleanup: () async {
        await keyBackupRepository.deleteStoredRecoveryKey();
        await keyBackupSetupState.deleteDismissalState();
        await DraftStore.clearAccount(clientName);
      },
    );
    avatarResolver = ClientAvatarResolver(_matrixClientService);
    mediaResolver = ClientMediaResolver(_matrixClientService);
    final indexer = MessageIndexerService(
      matrixClientService: _matrixClientService,
      clientName: clientName,
    );
    messageRepository = MessageRepository(
      clientService: _matrixClientService,
      clientName: clientName,
      indexerOverride: indexer,
    );
    messageSearchRepository = MessageSearchRepository(
      clientService: _matrixClientService,
      indexer: indexer,
    );
    keyBackupRepository = KeyBackupRepository(
      clientService: _matrixClientService,
      clientName: clientName,
      storage: _flutterSecureStorage,
      passwordCache: passwordCache,
    );
    userRepository = UserRepository(
      clientService: _matrixClientService,
      presenceOverride: presence,
    );
    outboxRepository = OutboxRepository(
      clientService: _matrixClientService,
      clientName: clientName,
    );
    pushRuleRepository = PushRuleRepository(
      clientService: _matrixClientService,
    );
    stickerPackRepository = StickerPackRepository(
      clientService: _matrixClientService,
    );
    serverAdmin = ServerAdminService(
      matrixClientService: _matrixClientService,
    );
    inviteRepository = InviteRepository(
      clientService: _matrixClientService,
    );
  }

  void dispose() {
    _disposed = true;
    messageRepository.dispose();
    keyBackupRepository.dispose();
    userRepository.dispose();
    outboxRepository.dispose();
    uia.dispose();
    passwordCache.dispose();
    spaceTree.dispose();
    selectionController.dispose();
    presence.dispose();
    keyBackupSetupState.dispose();
    sync.dispose();
    stickerPackRepository.dispose();
    serverAdmin.dispose();
    inviteRepository.dispose();
  }
}

class AccountSessionConstants {
  static const String dbName = 'KoheraEncryptedStorage';
  static const String publicKey = 'KoheraSecureStorage';
}

class AppConstants {
  static const String groupId = 'group.io.github.quantumheart.kohera';
}
