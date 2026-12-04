import 'package:path_provider/path_provider.dart';
import 'package:yap_chat/app/app_config.dart';
import 'package:yap_chat/core/services/services.dart';
import 'package:yap_chat/repositories/repositories.dart';

/// Контейнер репозиториев приложения.
///
/// Он хранит только абстрактные контракты, а выбор конкретных реализаций
/// делается фабриками [prod] и [dev].
class RepositoryContainer {
  const RepositoryContainer({
    required this.mediaCache,
    required this.chatsRepository,
    required this.chatRepository,
    required this.localMediaRepository,
    required this.locationRepository,
    required this.audioRecorderRepository,
    required this.audioPlayerRepository,
    required this.authRepository,
    required this.profileRepository,
    required this.presenceRepository,
    required this.pushNotificationsRepository,
    required this.friendsRepository,
    required this.blocklistRepository,
    required this.userReportsRepository,
    required this.contactsRepository,
    required this.settingsRepository,
    required this.nearbyRepository,
    required this.feedRepository,
    this.feedPostSnapshots,
    this.feedTimelines,
    this.feedInboxStore,
    this.feedCommentOutbox,
    this.feedPostPublisher,
  });

  factory RepositoryContainer.prod({
    required AppConfig config,
    AppConnectionStatus? connectionStatus,
  }) {
    final client = config.requireSupabaseClient();
    final localMediaRepository = LocalMediaRepository(
      preferences: config.preferences,
      database: config.database,
      ownerUserIdProvider: () => client.auth.currentUser?.id,
      environment: config.environment.name,
      accountSessionController: config.accountSessionController,
    );
    final mediaCache = MediaCacheService(
      database: config.database,
      client: client,
      environment: config.environment.name,
      talker: config.talker,
    );
    final chatsCache = ChatsCacheDataSource(
      database: config.database,
      mediaCache: mediaCache,
      userIdProvider: () => client.auth.currentUser!.id,
    );
    final chatCache = ChatCacheDataSource(
      database: config.database,
      userIdProvider: () => client.auth.currentUser!.id,
    );
    final presenceStore = PresenceStatusStore();
    final userRealtime = UserRealtimeDataSource(
      client: client,
      talker: config.talker,
      diagnostics: config.diagnostics,
      connectionStatus: connectionStatus,
    );
    final chatsRemote = ChatsRemoteDataSource(
      client: client,
      talker: config.talker,
      userRealtime: userRealtime,
      presenceStore: presenceStore,
      diagnostics: config.diagnostics,
      connectionStatus: connectionStatus,
    );
    final friendsRemote = FriendsRemoteDataSource(
      client: client,
      talker: config.talker,
      presenceStore: presenceStore,
      diagnostics: config.diagnostics,
      connectionStatus: connectionStatus,
    );
    final friendsCache = FriendsCacheDataSource(
      database: config.database,
      mediaCache: mediaCache,
      userIdProvider: () => client.auth.currentUser!.id,
    );
    final contactMatchCache = ContactMatchCacheDataSource(
      database: config.database,
      userIdProvider: () => client.auth.currentUser!.id,
      keyService: ContactCacheKeyService(),
    );
    final settingsRepository = SettingsRepository(
      cache: SettingsCacheDataSource(database: config.database),
      remote: SettingsRemoteDataSource(
        client: client,
        diagnostics: config.diagnostics,
      ),
      accountSessionController: config.accountSessionController,
    );
    final nearbyRepository = NearbyRepository(
      cache: NearbyCacheDataSource(
        preferences: config.preferences,
        environment: config.environment.name,
      ),
      remote: NearbyRemoteDataSource(
        client: client,
        presenceStore: presenceStore,
        diagnostics: config.diagnostics,
      ),
      mediaCache: mediaCache,
      accountSessionController: config.accountSessionController,
      config: config,
    );
    final profileCache = ProfileCacheDataSource(database: config.database);
    final blocklistCache = BlocklistCacheDataSource(
      database: config.database,
      preferences: config.preferences,
      namespace: config.environment.name,
    );
    final viewedProfileCache = ViewedProfileCacheDataSource(
      database: config.database,
      profileCache: profileCache,
    );
    final chatRemote = ChatRemoteDataSource(
      client: client,
      diagnostics: config.diagnostics,
      connectionStatus: connectionStatus,
    );
    final messageHydrator = ChatMessageHydrator(
      config: config,
      remote: chatRemote,
      mediaCache: mediaCache,
    );
    final conversationSync = ConversationSyncService(
      cache: chatCache,
      remote: chatRemote,
      hydrator: messageHydrator,
      chatsCache: chatsCache,
      accountSessionController: config.accountSessionController,
      diagnostics: config.diagnostics,
      onReactionError: (error, stack) =>
          config.talker.handle(error, stack, 'Reaction queue failed'),
    );
    final feedRepository = FeedRepository(
      client: client,
      accounts: config.accountSessionController,
      connection: connectionStatus,
      diagnostics: config.diagnostics,
      mediaCache: mediaCache,
    );
    final feedPostSnapshots = FeedPostSnapshotStore(
      config.database,
      config.accountSessionController,
      blocklist: blocklistCache,
    );
    return RepositoryContainer(
      mediaCache: mediaCache,
      chatsRepository: ChatsRepository(
        enableListPagination: true,
        config: config,
        cache: chatsCache,
        remote: chatsRemote,
        mediaCache: mediaCache,
        chatCache: chatCache,
        conversationSync: conversationSync,
        accountSessionController: config.accountSessionController,
      ),
      chatRepository: ChatRepository(
        config: config,
        userRealtime: userRealtime,
        cache: chatCache,
        remote: chatRemote,
        mediaProcessor: const ChatMediaProcessor(),
        mediaCache: mediaCache,
        syncService: conversationSync,
        chatsCache: chatsCache,
        localMediaRepository: localMediaRepository,
        accountSessionController: config.accountSessionController,
      ),
      localMediaRepository: localMediaRepository,
      locationRepository: LocationRepository(
        preferences: config.preferences,
        client: client,
        diagnostics: config.diagnostics,
      ),
      audioRecorderRepository: AudioRecorderRepository(),
      audioPlayerRepository: AudioPlayerRepository(),
      authRepository: AuthRepository(
        client: client,
        redirectUrl: config.authRedirectUrl,
        useAnonymousSignIn: config.isLocal,
        oauthAttemptCoordinator: config.oauthAttemptCoordinator,
        accountSessionController: config.accountSessionController,
        diagnostics: config.diagnostics,
        accountAccessCache: AuthAccountAccessCacheDataSource(
          preferences: config.preferences,
          environment: config.environment.name,
        ),
      ),
      profileRepository: ProfileRepository(
        client: client,
        cache: profileCache,
        viewedProfileCache: viewedProfileCache,
        mediaCache: mediaCache,
        talker: config.talker,
        avatarStorage: AvatarStorageDataSource(
          client: client,
          imageProcessor: const AvatarImageProcessor(),
        ),
        accountSessionController: config.accountSessionController,
        presenceStore: presenceStore,
        diagnostics: config.diagnostics,
      ),
      presenceRepository: PresenceRepository(
        client: client,
        talker: config.talker,
        userRealtime: userRealtime,
        statusStore: presenceStore,
        diagnostics: config.diagnostics,
        connectionStatus: connectionStatus,
      ),
      pushNotificationsRepository:
          config.isLocal || config.firebaseMessaging == null
          ? const MockPushNotificationsRepository()
          : PushNotificationsRepository(
              client: client,
              messaging: config.firebaseMessaging!,
              preferences: config.preferences,
              talker: config.talker,
              accountSessionController: config.accountSessionController,
              diagnostics: config.diagnostics,
            ),
      friendsRepository: FriendsRepository(
        config: config,
        cache: friendsCache,
        contactMatchCache: contactMatchCache,
        remote: friendsRemote,
        mediaCache: mediaCache,
        accountSessionController: config.accountSessionController,
      ),
      blocklistRepository: BlocklistRepository(
        cache: blocklistCache,
        remote: BlocklistRemoteDataSource(
          client: client,
          diagnostics: config.diagnostics,
        ),
        accountSessionController: config.accountSessionController,
      ),
      userReportsRepository: UserReportsRepository(
        remote: UserReportsRemoteDataSource(
          client: client,
          diagnostics: config.diagnostics,
        ),
        cache: UserReportsCacheDataSource(
          preferences: config.preferences,
          environment: config.environment.name,
        ),
        accountSessionController: config.accountSessionController,
      ),
      contactsRepository: ContactsRepository(),
      settingsRepository: settingsRepository,
      nearbyRepository: nearbyRepository,
      feedRepository: feedRepository,
      feedPostSnapshots: feedPostSnapshots,
      feedTimelines: FeedTimelineStore(
        config.database,
        config.accountSessionController,
        blocklist: blocklistCache,
      ),
      feedInboxStore: FeedInboxStore(
        config.database,
        config.accountSessionController,
        mediaCache: mediaCache,
      ),
      feedCommentOutbox: FeedCommentOutbox(
        config.database,
        config.accountSessionController,
        feedRepository,
        connectionStatus?.networkAvailability,
        feedPostSnapshots,
      ),
      feedPostPublisher: config.feedEnabled
          ? FeedPostPublisher(
              accounts: config.accountSessionController,
              repository: feedRepository,
              supportDirectory: getApplicationSupportDirectory,
              environment: config.environment.name,
              online: connectionStatus?.networkAvailability,
              apiReadyGeneration: connectionStatus?.apiReadyGeneration,
            )
          : null,
    );
  }

  factory RepositoryContainer.dev({required AppConfig config}) {
    final authRepository = MockAuthRepository(preferences: config.preferences);
    final localMediaRepository = LocalMediaRepository(
      preferences: config.preferences,
      database: config.database,
      ownerUserIdProvider: () => authRepository.currentSession?.userId,
      environment: config.environment.name,
      accountSessionController: config.accountSessionController,
    );
    final mediaCache = MediaCacheService(
      database: config.database,
      client: config.supabaseClient,
      environment: config.environment.name,
      talker: config.talker,
    );
    return RepositoryContainer(
      mediaCache: mediaCache,
      chatsRepository: MockChatsRepository(),
      chatRepository: MockChatRepository(),
      localMediaRepository: localMediaRepository,
      locationRepository: LocationRepository(
        preferences: config.preferences,
        client: config.supabaseClient,
      ),
      audioRecorderRepository: AudioRecorderRepository(),
      audioPlayerRepository: AudioPlayerRepository(),
      authRepository: authRepository,
      profileRepository: MockProfileRepository(preferences: config.preferences),
      presenceRepository: MockPresenceRepository(),
      pushNotificationsRepository: const MockPushNotificationsRepository(),
      friendsRepository: MockFriendsRepository(),
      blocklistRepository: MockBlocklistRepository(),
      userReportsRepository: const MockUserReportsRepository(),
      contactsRepository: const MockContactsRepository(),
      settingsRepository: MockSettingsRepository(),
      nearbyRepository: MockNearbyRepository(),
      feedRepository: const MockFeedRepository(),
    );
  }

  final MediaCacheService mediaCache;
  final IChatsRepository chatsRepository;
  final IChatRepository chatRepository;
  final ILocalMediaRepository localMediaRepository;
  final ILocationRepository locationRepository;
  final IAudioRecorderRepository audioRecorderRepository;
  final IAudioPlayerRepository audioPlayerRepository;
  final IAuthRepository authRepository;
  final IProfileRepository profileRepository;
  final IPresenceRepository presenceRepository;
  final IPushNotificationsRepository pushNotificationsRepository;
  final IFriendsRepository friendsRepository;
  final IBlocklistRepository blocklistRepository;
  final IUserReportsRepository userReportsRepository;
  final IContactsRepository contactsRepository;
  final ISettingsRepository settingsRepository;
  final INearbyRepository nearbyRepository;
  final IFeedRepository feedRepository;
  final FeedPostSnapshotStore? feedPostSnapshots;
  final FeedTimelineStore? feedTimelines;
  final FeedInboxStore? feedInboxStore;
  final FeedCommentOutbox? feedCommentOutbox;
  final FeedPostPublisher? feedPostPublisher;

  Future<void> dispose() async {
    mediaCache.dispose();
    await Future.wait([
      if (feedCommentOutbox case final outbox?) outbox.dispose(),
      if (feedPostPublisher case final publisher?) publisher.dispose(),
      chatsRepository.pauseRealtime(),
      chatRepository.pauseNetwork(),
      presenceRepository.disconnect(),
      pushNotificationsRepository.dispose(),
      friendsRepository.pauseRealtime(),
    ]);
  }
}
