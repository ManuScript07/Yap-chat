import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:yap_chat/app/app_connection_coordinator.dart';
import 'package:yap_chat/app/app_config.dart';
import 'package:yap_chat/app/cached_avatar_frames.dart';
import 'package:yap_chat/app/location_tracking_coordinator.dart';
import 'package:yap_chat/app/permission_reminder_coordinator.dart';
import 'package:yap_chat/app/repository_container.dart';
import 'package:yap_chat/app/user_data_cleanup_coordinator.dart';
import 'package:yap_chat/core/services/services.dart';
import 'package:yap_chat/features/auth/auth.dart';
import 'package:yap_chat/features/blocks/blocks.dart';
import 'package:yap_chat/features/presence/presence.dart';
import 'package:yap_chat/features/profile/profile.dart';
import 'package:yap_chat/features/recommendations/bloc/bloc.dart';
import 'package:yap_chat/features/notifications/notifications.dart';
import 'package:yap_chat/features/settings/settings.dart';
import 'package:yap_chat/repositories/repositories.dart';

/// Центральная точка Dependency Injection.
///
/// Здесь регистрируются репозитории по интерфейсам и глобальные BLoC/Cubit.
class AppInitializer extends StatefulWidget {
  const AppInitializer({super.key, required this.config, required this.child});

  final AppConfig config;
  final Widget child;

  @override
  State<AppInitializer> createState() => _AppInitializerState();
}

class _AppInitializerState extends State<AppInitializer>
    with WidgetsBindingObserver {
  late final AppConnectionStatus _connectionStatus;
  StreamSubscription<PlatformNetworkSnapshot>? _networkSubscription;
  late final RepositoryContainer _repositories;
  late final AppConnectionCoordinator _connectionCoordinator;
  late final LocationTrackingCoordinator _locationTrackingCoordinator;
  late final PermissionReminderCoordinator _permissionReminderCoordinator;
  late final UserDataCleanupCoordinator _userDataCleanupCoordinator;
  late final IAppPublicContentRepository _appPublicContentRepository;
  bool _firstFrameDeferred = false;

  @override
  void initState() {
    super.initState();
    _connectionStatus = AppConnectionStatus(
      accountSessionController: widget.config.accountSessionController,
      enabled: !widget.config.isDev,
    );
    if (!widget.config.isDev) {
      final client = widget.config.supabaseClient;
      if (client != null) {
        _connectionStatus.watchHeartbeats(client.realtime.onHeartbeat);
      }
      _networkSubscription = const PlatformNetworkStatus()
          .watchSnapshots()
          .listen(
            (event) => _connectionStatus.reportNetworkAvailability(
              event.available,
              generation: event.generation,
            ),
          );
    }
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null) didChangeAppLifecycleState(lifecycle);
    _repositories = widget.config.isDev
        ? RepositoryContainer.dev(config: widget.config)
        : RepositoryContainer.prod(
            config: widget.config,
            connectionStatus: _connectionStatus,
          );
    _appPublicContentRepository = widget.config.isDev
        ? const MockAppPublicContentRepository()
        : AppPublicContentRepository(
            cache: AppPublicContentCacheDataSource(
              preferences: widget.config.preferences,
              environment: widget.config.environment.name,
            ),
            remote: AppPublicContentRemoteDataSource(
              client: widget.config.requireSupabaseClient(),
            ),
          );
    _connectionCoordinator = AppConnectionCoordinator(
      chatsRepository: _repositories.chatsRepository,
      chatRepository: _repositories.chatRepository,
      presenceRepository: _repositories.presenceRepository,
      friendsRepository: _repositories.friendsRepository,
      feedCommentOutbox: widget.config.feedEnabled
          ? _repositories.feedCommentOutbox
          : null,
      talker: widget.config.talker,
    );
    _locationTrackingCoordinator = LocationTrackingCoordinator(
      locationRepository: _repositories.locationRepository,
      talker: widget.config.talker,
    );
    _permissionReminderCoordinator = PermissionReminderCoordinator(
      preferences: widget.config.preferences,
      notificationsRepository: _repositories.pushNotificationsRepository,
      locationRepository: _repositories.locationRepository,
      talker: widget.config.talker,
    );
    _userDataCleanupCoordinator = UserDataCleanupCoordinator(
      preferences: widget.config.preferences,
      environment: widget.config.environment.name,
      accountSessionController: widget.config.accountSessionController,
      localMediaRepository: _repositories.localMediaRepository,
      mediaCache: _repositories.mediaCache,
      settingsRepository: _repositories.settingsRepository,
      blocklistRepository: _repositories.blocklistRepository,
      userReportsRepository: _repositories.userReportsRepository,
      nearbyRepository: _repositories.nearbyRepository,
      feedPostSnapshots: _repositories.feedPostSnapshots,
      feedTimelines: _repositories.feedTimelines,
      feedInboxStore: _repositories.feedInboxStore,
      feedCommentOutbox: _repositories.feedCommentOutbox,
      feedPostPublisher: _repositories.feedPostPublisher,
      talker: widget.config.talker,
    );
    if (widget.config.feedEnabled && _repositories.feedTimelines != null) {
      widget.config.accountSessionController.generationChanges.addListener(
        _prepareFeedTimelines,
      );
      _prepareFeedTimelines();
    }
    _prepareFirstAvatarFrames();
  }

  void _prepareFeedTimelines() {
    final accounts = widget.config.accountSessionController;
    _repositories.feedTimelines?.prepareRecommendations(
      accounts.userId == null ? null : accounts.capture(),
    );
  }

  void _prepareFirstAvatarFrames() {
    final binding = WidgetsBinding.instance;
    final account = widget.config.accountSessionController;
    final view = binding.platformDispatcher.implicitView;
    if (widget.config.isDev ||
        account.userId == null ||
        view == null ||
        binding.firstFrameRasterized) {
      return;
    }
    final scope = account.capture();
    // Keep the native launch screen for bounded, local-only image preparation.
    // The widget tree/auth/router continue initializing concurrently; there is
    // no second loading gate or spinner after the chat list has appeared.
    binding.deferFirstFrame();
    _firstFrameDeferred = true;
    unawaited(
      CachedAvatarFrames(
            database: widget.config.database,
            mediaCache: _repositories.mediaCache,
          )
          .prepare(
            ownerUserId: scope.userId,
            devicePixelRatio: view.devicePixelRatio,
            viewportHeight: view.physicalSize.height / view.devicePixelRatio,
            isCurrent: () => mounted && account.isCurrent(scope),
          )
          .catchError((Object error, StackTrace stackTrace) {
            widget.config.talker.handle(error, stackTrace);
          })
          .whenComplete(_releaseFirstFrame),
    );
  }

  void _releaseFirstFrame() {
    if (!_firstFrameDeferred) return;
    _firstFrameDeferred = false;
    WidgetsBinding.instance.allowFirstFrame();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _connectionStatus.setForeground(
      state == AppLifecycleState.resumed,
      suspended:
          state == AppLifecycleState.paused ||
          state == AppLifecycleState.hidden ||
          state == AppLifecycleState.detached,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.config.accountSessionController.generationChanges.removeListener(
      _prepareFeedTimelines,
    );
    unawaited(_networkSubscription?.cancel());
    _connectionStatus.dispose();
    _releaseFirstFrame();
    unawaited(() async {
      await _connectionCoordinator.dispose();
      await _locationTrackingCoordinator.dispose();
      await _repositories.dispose();
    }());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiRepositoryProvider(
      providers: [
        RepositoryProvider<AppConfig>.value(value: widget.config),
        RepositoryProvider<AppConnectionStatus>.value(value: _connectionStatus),
        if (widget.config.diagnostics != null)
          RepositoryProvider<AppDiagnostics>.value(
            value: widget.config.diagnostics!,
          ),
        RepositoryProvider<AccountSessionController>.value(
          value: widget.config.accountSessionController,
        ),
        if (widget.config.feedEnabled)
          RepositoryProvider<IFeedRepository>.value(
            value: _repositories.feedRepository,
          ),
        if (_repositories.feedPostPublisher case final publisher?)
          RepositoryProvider<FeedPostPublisher>.value(value: publisher),
        if (widget.config.feedEnabled)
          RepositoryProvider<FeedAccountScope>(
            create: (_) {
              final friends = _repositories.friendsRepository;
              return FeedAccountScope(
                widget.config.accountSessionController,
                _repositories.feedRepository,
                postSnapshots: _repositories.feedPostSnapshots,
                timelines: _repositories.feedTimelines,
                inboxStore: _repositories.feedInboxStore,
                outbox: _repositories.feedCommentOutbox,
                networkAvailable: () =>
                    _connectionStatus.networkAvailability.value,
                networkChanges: _connectionStatus.networkAvailability,
                blocks: _repositories.blocklistRepository,
                friends: friends is IFriendAccessRepository
                    ? friends as IFriendAccessRepository
                    : null,
              );
            },
            dispose: (scope) => scope.dispose(),
          ),
        RepositoryProvider<AppConnectionCoordinator>.value(
          value: _connectionCoordinator,
        ),
        RepositoryProvider<LocationTrackingCoordinator>.value(
          value: _locationTrackingCoordinator,
        ),
        RepositoryProvider<PermissionReminderCoordinator>.value(
          value: _permissionReminderCoordinator,
        ),
        RepositoryProvider<IChatsRepository>.value(
          value: _repositories.chatsRepository,
        ),
        RepositoryProvider<IChatRepository>.value(
          value: _repositories.chatRepository,
        ),
        RepositoryProvider<ILocalMediaRepository>.value(
          value: _repositories.localMediaRepository,
        ),
        RepositoryProvider<ILocationRepository>.value(
          value: _repositories.locationRepository,
        ),
        RepositoryProvider<IAudioRecorderRepository>.value(
          value: _repositories.audioRecorderRepository,
        ),
        RepositoryProvider<IAudioPlayerRepository>.value(
          value: _repositories.audioPlayerRepository,
        ),
        RepositoryProvider<IAuthRepository>.value(
          value: _repositories.authRepository,
        ),
        RepositoryProvider<IProfileRepository>.value(
          value: _repositories.profileRepository,
        ),
        RepositoryProvider<IPresenceRepository>.value(
          value: _repositories.presenceRepository,
        ),
        RepositoryProvider<IPushNotificationsRepository>.value(
          value: _repositories.pushNotificationsRepository,
        ),
        RepositoryProvider<IFriendsRepository>.value(
          value: _repositories.friendsRepository,
        ),
        RepositoryProvider<IBlocklistRepository>.value(
          value: _repositories.blocklistRepository,
        ),
        RepositoryProvider<IUserReportsRepository>.value(
          value: _repositories.userReportsRepository,
        ),
        RepositoryProvider<IContactsRepository>.value(
          value: _repositories.contactsRepository,
        ),
        RepositoryProvider<ISettingsRepository>.value(
          value: _repositories.settingsRepository,
        ),
        RepositoryProvider<INearbyRepository>.value(
          value: _repositories.nearbyRepository,
        ),
        RepositoryProvider<IAppPublicContentRepository>.value(
          value: _appPublicContentRepository,
        ),
      ],
      child: MultiBlocProvider(
        providers: [
          BlocProvider<AuthBloc>(
            create: (context) => AuthBloc(
              authRepository: context.read<IAuthRepository>(),
              profileRepository: context.read<IProfileRepository>(),
              accountSessionController: widget.config.accountSessionController,
              resumePendingCleanup: () async {
                final authRepository = _repositories.authRepository;
                final session = authRepository.currentSession;
                if (session != null &&
                    _userDataCleanupCoordinator.isPending(session.userId)) {
                  widget.config.accountSessionController.setAuthenticatedUser(
                    null,
                  );
                  try {
                    await authRepository.signOut().timeout(
                      const Duration(seconds: 12),
                    );
                  } catch (_) {
                    final remainingSession = authRepository.currentSession;
                    widget.config.accountSessionController.setAuthenticatedUser(
                      remainingSession?.userId,
                    );
                    if (remainingSession != null) rethrow;
                  }
                }
                await _userDataCleanupCoordinator.resumePendingCleanup();
              },
              markUserCleanupPending: _userDataCleanupCoordinator.markPending,
              clearUserCache: _userDataCleanupCoordinator.clearUser,
              beforeSignOut: (userId) async {
                _connectionStatus.synchronizeSession(active: false);
                await Future.wait([
                  _connectionCoordinator.setAuthenticatedUser(null),
                  _locationTrackingCoordinator.setAuthenticatedUser(null),
                  _repositories.pushNotificationsRepository
                      .unregisterCurrentDevice(),
                ]);
              },
            )..add(const AuthStarted()),
          ),
          BlocProvider<ProfileMutationCubit>(
            create: (context) => ProfileMutationCubit(
              repository: context.read<IProfileRepository>(),
            ),
          ),
          BlocProvider<PresenceCubit>(
            create: (context) =>
                PresenceCubit(repository: context.read<IPresenceRepository>()),
          ),
          BlocProvider<BlocklistCubit>(
            lazy: false,
            create: (context) => BlocklistCubit(
              repository: context.read<IBlocklistRepository>(),
            ),
          ),
          BlocProvider<NotificationsCubit>(
            create: (context) => NotificationsCubit(
              repository: context.read<IPushNotificationsRepository>(),
            ),
          ),
          BlocProvider<AppLanguageCubit>(
            create: (context) => AppLanguageCubit(
              repository: context.read<ISettingsRepository>(),
              initialLanguage: AppLanguage.tryParse(
                widget.config.startupLanguageCode,
              ),
            ),
          ),
          BlocProvider<AppPublicContentCubit>(
            create: (context) => AppPublicContentCubit(
              repository: context.read<IAppPublicContentRepository>(),
            )..load(),
          ),
        ],
        child: widget.child,
      ),
    );
  }
}
