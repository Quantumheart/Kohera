import 'dart:async';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:kohera/core/brand/brand_constants.dart';
import 'package:kohera/core/routing/active_matrix_listenable.dart';
import 'package:kohera/core/routing/app_router.dart';
import 'package:kohera/core/services/app_config.dart';
import 'package:kohera/core/services/client_manager.dart';
import 'package:kohera/core/services/deep_link_service.dart';
import 'package:kohera/core/services/desktop_shell.dart';
import 'package:kohera/core/services/desktop_tray_service.dart';
import 'package:kohera/core/services/draft_store.dart';
import 'package:kohera/core/services/github_releases_service.dart';
import 'package:kohera/core/services/matrix_service.dart';
import 'package:kohera/core/services/preferences_service.dart';
import 'package:kohera/core/services/server_admin_service.dart';
import 'package:kohera/core/services/web_shell_sync.dart';
import 'package:kohera/core/state/key_backup_setup_state.dart';
import 'package:kohera/core/state/selection_controller.dart';
import 'package:kohera/core/theme/kohera_theme.dart';
import 'package:kohera/core/theme/theme_presets.dart';
import 'package:kohera/core/utils/platform_info.dart';
import 'package:kohera/core/utils/vodozemac_init.dart';
import 'package:kohera/data/repositories/auth_repository.dart';
import 'package:kohera/data/repositories/call_repository.dart';
import 'package:kohera/data/repositories/invite_repository.dart';
import 'package:kohera/data/repositories/key_backup_repository.dart';
import 'package:kohera/data/repositories/media_repository.dart';
import 'package:kohera/data/repositories/message_repository.dart';
import 'package:kohera/data/repositories/message_search_repository.dart';
import 'package:kohera/data/repositories/outbox_repository.dart';
import 'package:kohera/data/repositories/push_repository.dart';
import 'package:kohera/data/repositories/room_repository.dart';
import 'package:kohera/data/repositories/space_repository.dart';
import 'package:kohera/data/repositories/space_tree_repository.dart';
import 'package:kohera/data/repositories/sticker_pack_repository.dart';
import 'package:kohera/data/repositories/user_repository.dart';
import 'package:kohera/features/auth/services/sso_web_init.dart';
import 'package:kohera/features/calling/services/call_service.dart';
import 'package:kohera/features/calling/services/push_to_talk_service.dart';
import 'package:kohera/features/calling/services/ringtone_service.dart';
import 'package:kohera/features/calling/widgets/incoming_call_overlay.dart';
import 'package:kohera/features/chat/services/media_playback_service.dart';
import 'package:kohera/features/chat/services/opengraph_service.dart';
import 'package:kohera/features/e2ee/widgets/verification_request_listener.dart';
import 'package:kohera/features/notifications/services/inbox_controller.dart';
import 'package:kohera/features/notifications/widgets/notification_lifecycle_observer.dart';
import 'package:kohera/features/share_in/services/avatar_cache_service.dart';
import 'package:kohera/features/share_in/services/room_snapshot_service.dart';
import 'package:kohera/features/share_in/services/share_in_store.dart';
import 'package:kohera/features/share_in/services/share_intake_controller.dart';
import 'package:kohera/features/spaces/services/space_discovery_data_source.dart';
import 'package:kohera/features/spaces/services/space_rooms_controller.dart';
import 'package:kohera/shared/widgets/init_error_view.dart';
import 'package:kohera/shared/widgets/kohera_loader.dart';
import 'package:kohera/shared/widgets/pixelation_scope.dart';
import 'package:kohera/shared/widgets/scanline_overlay.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:media_kit/media_kit.dart';
import 'package:provider/provider.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Cap the image cache to prevent OOM on devices with many media-rich
  // chat rooms. Default is 100MB / 1000 images; 50MB / 250 is safer for
  // mobile while still allowing smooth scrolling.
  PaintingBinding.instance.imageCache.maximumSizeBytes = 50 * 1024 * 1024;
  PaintingBinding.instance.imageCache.maximumSize = 250;
  runApp(const KoheraApp());
}

class KoheraApp extends StatefulWidget {
  const KoheraApp({super.key});

  @override
  State<KoheraApp> createState() => _KoheraAppState();
}

class _KoheraAppState extends State<KoheraApp> {
  ClientManager? _clientManager;
  PreferencesService? _preferencesService;
  GoRouter? _router;
  ActiveMatrixListenable? _refreshListenable;
  Object? _initError;
  MatrixService? _displayedService;
  ThemeData? _splashLight;
  ThemeData? _splashDark;
  final _ringtoneService = RingtoneService();
  RoomSnapshotService? _roomSnapshotService;
  RoomRepository? _shareInRooms;
  AvatarCacheService? _avatarCacheService;
  ShareIntakeController? _shareIntake;
  DeepLinkService? _deepLinkService;
  DesktopTrayService? _desktopTray;

  @override
  void initState() {
    super.initState();
    unawaited(_init());
  }

  Future<String?> _getAppGroupPath() async {
    try {
      return await const MethodChannel(
        'kohera/apns',
      ).invokeMethod<String>('getAppGroupPath');
    } on PlatformException catch (e) {
      debugPrint('[Kohera] App Group path lookup failed: $e');
      return null;
    }
  }

  void _bindShareIn(MatrixService service) {
    _roomSnapshotService?.dispose();
    _shareIntake?.dispose();
    _shareInRooms?.dispose();
    unawaited(_avatarCacheService?.dispose());
    _avatarCacheService = AvatarCacheService(
      mediaResolver: service.mediaResolver,
      getAppGroupPath: _getAppGroupPath,
    );
    _shareInRooms = RoomRepository(clientService: service.matrixClientService);
    _roomSnapshotService = RoomSnapshotService(
      rooms: _shareInRooms!,
      sink: ShareInStore(),
      avatarCache: _avatarCacheService,
    )..start();
    unawaited(ShareInStore().writeActiveAccountId(service.clientName));
  }

  void _retryInit() {
    setState(() => _initError = null);
    unawaited(_init());
  }

  Future<void> _init() async {
    // Keep the branded splash up long enough for its growth animation to play.
    final minSplash = Future<void>.delayed(const Duration(seconds: 3));
    try {
      if (isNativeDesktop) MediaKit.ensureInitialized();

      final prefs = PreferencesService();
      await prefs.init();
      if (!mounted) return;
      _applySplashTheme(prefs);

      _desktopTray ??= DesktopTrayService(
        preferences: prefs,
        shell: createDesktopShell(),
      );
      await _desktopTray!.init();

      await Future.wait([initVodozemac(), AppConfig.load()]);

      final clientManager = ClientManager();
      await clientManager.init();

      final pendingSso = await checkPendingSsoLogin();
      if (pendingSso != null) {
        await clientManager.activeService.completeSsoLogin(
          homeserver: pendingSso.homeserver,
          loginToken: pendingSso.loginToken,
        );
      }

      await minSplash;
      if (!mounted) return;
      clientManager.addListener(_onActiveServiceChanged);
      final refreshListenable = ActiveMatrixListenable(clientManager);
      setState(() {
        _clientManager = clientManager;
        _preferencesService = prefs;
        _displayedService = clientManager.activeService;
        _refreshListenable = refreshListenable;
        _router = buildRouter(
          clientManager,
          refreshListenable: refreshListenable,
        );
      });
      _bindShareIn(clientManager.activeService);
      // The router is rebuilt on account switch (see _onActiveServiceChanged),
      // so these long-lived services resolve it lazily instead of capturing a
      // now-stale instance.
      _shareIntake = ShareIntakeController(
        rooms: _shareInRooms!,
        router: () => _router!,
      )..start();
      // Start deep-link listener now that the router exists. The shared
      // refreshListenable lets queued links replay once login / E2EE setup
      // completes instead of being dropped by the router redirect.
      _deepLinkService = DeepLinkService(
        router: () => _router!,
        clientManager: clientManager,
        refreshListenable: refreshListenable,
      )..init();
      unawaited(_deepLinkService!.processInitialLink());
    } catch (e) {
      debugPrint('[Kohera] Initialization failed: $e');
      if (!mounted) return;
      setState(() => _initError = e);
    }
  }

  void _applySplashTheme(PreferencesService prefs) {
    final isCustom = prefs.themePreset == 'custom';
    final preset = isCustom ? null : getPreset(prefs.themePreset);
    final customScheme = isCustom ? prefs.customTheme : null;
    setState(() {
      _splashLight = customScheme != null
          ? KoheraTheme.light(
              dynamic: customScheme.toColorScheme(Brightness.light),
              palette: customScheme.toKoheraPalette(Brightness.light),
            )
          : KoheraTheme.light(preset: preset);
      _splashDark = customScheme != null
          ? KoheraTheme.dark(
              dynamic: customScheme.toColorScheme(Brightness.dark),
              palette: customScheme.toKoheraPalette(Brightness.dark),
            )
          : KoheraTheme.dark(preset: preset);
    });
  }

  void _onActiveServiceChanged() {
    final manager = _clientManager;
    if (manager == null) return;
    if (identical(manager.activeService, _displayedService)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final current = _clientManager?.activeService;
      if (current == null || identical(current, _displayedService)) return;
      _bindShareIn(current);
      // Rebuild the router on switch. The keyed provider subtree remounts the
      // account's repositories, but go_router's navigators are GlobalKey-backed
      // and would otherwise survive that remount, leaving screens bound to the
      // previous account. A fresh router gives fresh navigators, so the whole
      // screen tree tears down and rebinds to the switched-in AccountSession.
      final oldRouter = _router;
      setState(() {
        _displayedService = current;
        _router = buildRouter(
          manager,
          refreshListenable: _refreshListenable!,
        );
      });
      if (oldRouter != null) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => oldRouter.dispose(),
        );
      }
    });
  }

  @override
  void dispose() {
    _clientManager?.removeListener(_onActiveServiceChanged);
    _router?.dispose();
    _refreshListenable?.dispose();
    _deepLinkService?.dispose();
    _roomSnapshotService?.dispose();
    unawaited(_avatarCacheService?.dispose());
    unawaited(_ringtoneService.dispose());
    unawaited(_desktopTray?.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final clientManager = _clientManager;
    if (clientManager == null) {
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        theme:
            _splashLight ??
            ThemeData(
              colorScheme: ColorScheme.fromSeed(
                seedColor: BrandConstants.brandColor,
              ),
            ),
        darkTheme:
            _splashDark ??
            ThemeData(
              colorScheme: ColorScheme.fromSeed(
                seedColor: BrandConstants.brandColor,
                brightness: Brightness.dark,
              ),
            ),
        home: Scaffold(
          body: Center(
            child: _initError != null
                ? InitErrorView(error: _initError!, onRetry: _retryInit)
                // Loader defaults to colorScheme.primary; the splash theme is
                // seeded by the brand color so it renders brand-blue before the
                // Kohera theme (prefs) is loaded.
                : const KoheraLoader(size: 96),
          ),
        ),
      );
    }

    return MultiProvider(
      providers: [
        ChangeNotifierProvider<ClientManager>.value(
          value: clientManager,
        ),
        ChangeNotifierProvider<PreferencesService>.value(
          value: _preferencesService!,
        ),
        ChangeNotifierProvider(create: (_) => MediaPlaybackService()),
        Provider(
          create: (_) => GitHubReleasesService(),
          dispose: (_, service) => service.dispose(),
        ),
      ],
      child: DynamicColorBuilder(
        builder: (lightDynamic, darkDynamic) {
          return Consumer2<ClientManager, PreferencesService>(
            builder: (context, manager, prefs, _) {
              final matrix = _displayedService ?? manager.activeService;
              final router = _router!;

              return MultiProvider(
                key: ValueKey(matrix.clientName),
                providers: [
                  ChangeNotifierProvider<MatrixService>.value(
                    value: matrix,
                  ),
                  Provider<OpenGraphService>(
                    create: (ctx) {
                      final client =
                          ctx.read<MatrixService>().session.client;
                      return OpenGraphService(
                        accessToken: client.accessToken,
                        baseUri: client.baseUri,
                        resolveDownloadUri: (mxc) =>
                            mxc.getDownloadUri(client),
                      );
                    },
                    dispose: (_, service) => service.dispose(),
                  ),
                  ChangeNotifierProvider<SpaceTreeRepository>.value(
                    value: matrix.spaceTree,
                  ),
                  ChangeNotifierProvider<SelectionController>.value(
                    value: matrix.selectionController,
                  ),
                  ChangeNotifierProvider<SpaceRepository>(
                    create: (ctx) => SpaceRepository(
                      clientService: ctx
                          .read<MatrixService>()
                          .session
                          .matrixClientService,
                    ),
                  ),
                  Provider<SpaceDiscoveryDataSource>(
                    create: (ctx) =>
                        LiveSpaceDiscoveryDataSource(ctx.read<SpaceRepository>()),
                  ),
                  ChangeNotifierProvider<SpaceRoomsController>(
                    create: (ctx) {
                      final controller = SpaceRoomsController(
                        dataSource: ctx.read<SpaceDiscoveryDataSource>(),
                      );
                      controller.listenToSync();
                      return controller;
                    },
                  ),
                  ChangeNotifierProvider<KeyBackupSetupState>.value(
                    value: matrix.keyBackupSetupState,
                  ),
                  ChangeNotifierProvider<OutboxRepository>.value(
                    value: matrix.session.outboxRepository,
                  ),
                  ChangeNotifierProvider<StickerPackRepository>.value(
                    value: matrix.session.stickerPackRepository,
                  ),
                  ChangeNotifierProvider<ServerAdminService>.value(
                    value: matrix.session.serverAdmin,
                  ),
                  Provider<InviteRepository>.value(
                    value: matrix.session.inviteRepository,
                  ),
                  ChangeNotifierProvider<DraftStore>(
                    create: (_) => DraftStore(clientName: matrix.clientName),
                  ),
                  ChangeNotifierProvider<PushRepository>(
                    create: (ctx) => PushRepository(
                      clientService: ctx
                          .read<MatrixService>()
                          .session
                          .matrixClientService,
                    ),
                  ),
                  ChangeNotifierProxyProvider<PushRepository, InboxController>(
                    create: (ctx) => InboxController(
                      pushRepository: ctx.read<PushRepository>(),
                    ),
                    update: (_, pushRepo, previous) {
                      if (previous == null) {
                        return InboxController(pushRepository: pushRepo);
                      }
                      previous.updateRepository(pushRepo);
                      return previous;
                    },
                  ),
                  Provider<CallRepository>(
                    create: (ctx) => CallRepository(
                      clientService: ctx
                          .read<MatrixService>()
                          .session
                          .matrixClientService,
                    ),
                  ),
                  ChangeNotifierProxyProvider<MatrixService, CallService>(
                    create: (ctx) {
                      final cs = CallService(
                        callRepository: ctx.read<CallRepository>(),
                        ringtoneService: _ringtoneService,
                      )..preferencesService = prefs;
                      if (ctx.read<MatrixService>().isLoggedIn) cs.init();
                      return cs;
                    },
                    update: (_, matrix, previous) {
                      if (previous == null) {
                        final cs = CallService(
                          callRepository: CallRepository(
                            clientService:
                                matrix.session.matrixClientService,
                          ),
                          ringtoneService: _ringtoneService,
                        )..preferencesService = prefs;
                        if (matrix.isLoggedIn) cs.init();
                        return cs;
                      }
                      previous
                        ..updateRepository(CallRepository(
                          clientService: matrix.session.matrixClientService,
                        ))
                        ..preferencesService = prefs;
                      if (matrix.isLoggedIn) {
                        previous.init();
                      }
                      return previous;
                    },
                  ),
                  ChangeNotifierProvider<RoomRepository>(
                    create: (ctx) => RoomRepository(
                      clientService: ctx
                          .read<MatrixService>()
                          .session
                          .matrixClientService,
                    ),
                  ),
                  ChangeNotifierProvider<UserRepository>.value(
                    value: matrix.session.userRepository,
                  ),
                  ChangeNotifierProvider<MessageRepository>.value(
                    value: matrix.session.messageRepository,
                  ),
                  Provider<MessageSearchRepository>.value(
                    value: matrix.session.messageSearchRepository,
                  ),
                  ChangeNotifierProvider<AuthRepository>(
                    create: (ctx) => AuthRepository(
                      clientService: ctx
                          .read<MatrixService>()
                          .session
                          .matrixClientService,
                      auth: ctx.read<MatrixService>().session.auth,
                      setupState: ctx
                          .read<MatrixService>()
                          .session
                          .keyBackupSetupState,
                    ),
                  ),
                  ChangeNotifierProvider<KeyBackupRepository>.value(
                    value: matrix.keyBackupRepository,
                  ),
                  ChangeNotifierProvider<MediaRepository>(
                    create: (ctx) => MediaRepository(
                      avatarResolver: ctx
                          .read<MatrixService>()
                          .session
                          .avatarResolver,
                      mediaResolver: ctx
                          .read<MatrixService>()
                          .session
                          .mediaResolver,
                    ),
                  ),
                ],
                child: ChangeNotifierProvider(
                  create: (ctx) => PushToTalkService(
                    callService: ctx.read<CallService>(),
                    prefs: prefs,
                    ringtoneService: _ringtoneService,
                  ),
                  child: Builder(
                    builder: (context) {
                      final callService = context.read<CallService>();
                      final isCustom = prefs.themePreset == 'custom';
                      final preset = isCustom
                          ? null
                          : getPreset(prefs.themePreset);
                      final customScheme = isCustom ? prefs.customTheme : null;

                      final theme = customScheme != null
                          ? KoheraTheme.light(
                              dynamic: customScheme.toColorScheme(
                                Brightness.light,
                              ),
                              palette: customScheme.toKoheraPalette(
                                Brightness.light,
                              ),
                            )
                          : KoheraTheme.light(
                              dynamic: lightDynamic,
                              preset: preset,
                            );
                      final darkTheme = customScheme != null
                          ? KoheraTheme.dark(
                              dynamic: customScheme.toColorScheme(
                                Brightness.dark,
                              ),
                              palette: customScheme.toKoheraPalette(
                                Brightness.dark,
                              ),
                            )
                          : KoheraTheme.dark(
                              dynamic: darkDynamic,
                              preset: preset,
                            );

                      final themeMode = isCustom
                          ? prefs.customThemeMode
                          : (preset?.forcedMode ?? prefs.themeMode);

                      return NotificationLifecycleObserver(
                        matrixService: matrix,
                        pushRepository: context.read<PushRepository>(),
                        preferencesService: prefs,
                        callService: callService,
                        router: router,
                        desktopTrayService: _desktopTray,
                        child: MaterialApp.router(
                          title: BrandConstants.appName,
                          debugShowCheckedModeBanner: false,
                          theme: theme,
                          darkTheme: darkTheme,
                          themeMode: themeMode,
                          routerConfig: router,
                          builder: (context, child) {
                            final theme = Theme.of(context);
                            final isDark = theme.brightness == Brightness.dark;
                            setWebShellAccent(theme.colorScheme.primary);
                            final mq = MediaQuery.of(context);
                            final webBottom = webSafeAreaInsets().bottom;
                            final effectiveWebBottom = mq.viewInsets.bottom > 0
                                ? 0.0
                                : webBottom;
                            final paddedMq = effectiveWebBottom > 0
                                ? mq.copyWith(
                                    padding: mq.padding.copyWith(
                                      bottom:
                                          mq.padding.bottom > effectiveWebBottom
                                          ? mq.padding.bottom
                                          : effectiveWebBottom,
                                    ),
                                  )
                                : mq;
                            // Bridge maps the material_ui theme for legacy
                            // dependencies still on package:flutter/material.dart.
                            // Remove once all dependencies migrate.
                            // ignore: deprecated_member_use
                            return MaterialUiCompatibilityBridge(
                              child: MediaQuery(
                                data: paddedMq,
                                child: AnnotatedRegion<SystemUiOverlayStyle>(
                                  value: SystemUiOverlayStyle(
                                    statusBarColor: Colors.transparent,
                                    statusBarIconBrightness: isDark
                                        ? Brightness.light
                                        : Brightness.dark,
                                    statusBarBrightness: isDark
                                        ? Brightness.light
                                        : Brightness.dark,
                                    systemNavigationBarColor:
                                        theme.colorScheme.surface,
                                    systemNavigationBarIconBrightness: isDark
                                        ? Brightness.light
                                        : Brightness.dark,
                                  ),
                                  child: ScanlineOverlay(
                                    enabled: prefs.scanlinesEnabled,
                                    child: PixelationScope(
                                      enabled: prefs.pixelateGraphics,
                                      child: VerificationRequestListener(
                                        router: router,
                                        child: IncomingCallOverlay(
                                          router: router,
                                          child:
                                              child ?? const SizedBox.shrink(),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      );
                    },
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
