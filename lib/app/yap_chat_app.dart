import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:yap_chat/app/chat_navigation_coordinator.dart';
import 'package:yap_chat/router/chat_route_navigation.dart';
import 'package:yap_chat/router/feed_post_route_navigation.dart';
import 'package:yap_chat/app/profile_navigation_coordinator.dart';
import 'package:yap_chat/app/profile_share_link_coordinator.dart';
import 'package:yap_chat/app/app_connection_coordinator.dart';
import 'package:yap_chat/app/app_config.dart';
import 'package:yap_chat/app/app_initializer.dart';
import 'package:yap_chat/app/location_tracking_coordinator.dart';
import 'package:yap_chat/app/permission_reminder_coordinator.dart';
import 'package:yap_chat/core/core.dart';
import 'package:yap_chat/l10n/app_localizations.dart';
import 'package:yap_chat/router/router.dart';
import 'package:yap_chat/router/router.gr.dart';
import 'package:yap_chat/features/auth/auth.dart';
import 'package:yap_chat/features/blocks/blocks.dart';
import 'package:yap_chat/features/notifications/notifications.dart';
import 'package:yap_chat/features/profile/profile.dart';
import 'package:yap_chat/features/recommendations/recommendations.dart';
import 'package:yap_chat/features/settings/bloc/bloc.dart';
import 'package:yap_chat/repositories/repositories.dart';
import 'package:yap_chat/ui/ui.dart';

/// Корневой виджет приложения: держит роутер и конфигурацию MaterialApp.
class App extends StatefulWidget {
  const App({super.key, required this.config});

  final AppConfig config;

  @override
  State<App> createState() => _AppState();
}

class _AppState extends State<App> {
  final _appRouter = AppRouter();

  @override
  void dispose() {
    unawaited(widget.config.database.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppInitializer(
      config: widget.config,
      child: _AppContent(router: _appRouter),
    );
  }
}

class _AppContent extends StatefulWidget {
  const _AppContent({required this.router});

  final AppRouter router;

  @override
  State<_AppContent> createState() => _AppContentState();
}

class _AppContentState extends State<_AppContent> with WidgetsBindingObserver {
  bool _pendingChatRestored = false;
  bool _permissionReminderScheduled = false;
  bool _isForeground = true;
  DateTime? _inactiveSince;
  late final ChatNavigationCoordinator _chatNavigator;
  late final ProfileNavigationCoordinator _profileNavigator;
  late final ProfileShareLinkCoordinator _profileShareLinkCoordinator;
  bool _dependenciesInitialized = false;
  final _branding = NativeAppBranding();
  String? _activeUserId;
  String? _servicesStartedForUserId;
  String? _blocklistHydratedUserId;
  final Set<String> _openingNotificationChatIds = <String>{};
  final Set<String> _openingNotificationProfileIds = <String>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_dependenciesInitialized) return;
    _dependenciesInitialized = true;
    unawaited(
      _branding.initialize(
        context.read<AppLanguageCubit>().state.language.code,
        cachedLanguage: context.read<AppConfig>().startupLanguageCode,
      ),
    );

    final chatsRepository = context.read<IChatsRepository>();
    final talker = context.read<AppConfig>().talker;
    _chatNavigator = ChatNavigationCoordinator(
      loadChat: chatsRepository.getChatById,
      navigateToChat: (chat) async {
        if (!mounted) return;
        final authRouter = await _authenticatedRouter;
        if (!mounted || authRouter == null) return;

        await openChatRoute(authRouter, chat);
      },
      isConversationVisible: _isConversationVisible,
      isPeerVisible: _isPeerVisible,
      isActive: () => mounted,
      onError: talker.handle,
    );
    _profileNavigator = ProfileNavigationCoordinator(
      navigateToProfile: (userId) async {
        if (!mounted) return;
        final authRouter = await _authenticatedRouter;
        if (!mounted || authRouter == null) return;

        final originChatId = _visibleChatIdForPeer(userId);
        unawaited(
          authRouter.push<Object?>(
            ViewedProfileRoute(
              key: ValueKey('profile:$userId'),
              userId: userId,
              originChatId: originChatId,
            ),
          ),
        );
        await WidgetsBinding.instance.endOfFrame;
      },
      isProfileVisible: _isProfileVisible,
      isActive: () => mounted,
      onError: talker.handle,
    );
    final appLinks = AppLinks();
    _profileShareLinkCoordinator = ProfileShareLinkCoordinator(
      preferences: context.read<AppConfig>().preferences,
      initialUri: appLinks.getInitialLink,
      uriStream: appLinks.uriLinkStream,
      isAuthenticated: () =>
          mounted &&
          context.read<AuthBloc>().state.status == AuthStatus.authenticated,
      resolveUserId: context
          .read<IProfileRepository>()
          .resolveSharedProfileUsername,
      openProfile: _openSharedProfile,
      openPost: _openSharedPost,
      onError: talker.handle,
    );
    unawaited(_profileShareLinkCoordinator.start());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _restoreAuthenticatedServicesForCurrentAuthState();
    });
  }

  Future<bool> _openSharedProfile(String userId) async {
    // The authenticated router is created by AuthGate a frame after the auth
    // state. Do not discard a valid browser link during that small interval.
    for (var attempt = 0; attempt < 20; attempt++) {
      if (!mounted ||
          context.read<AuthBloc>().state.status != AuthStatus.authenticated) {
        return false;
      }
      if (await _authenticatedRouter != null) {
        await _profileNavigator.open(userId);
        return true;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return false;
  }

  Future<bool> _openSharedPost(String id) async {
    if (!context.read<AppConfig>().feedEnabled) return true;
    final auth = context.read<AuthBloc>();
    final accounts = context.read<AccountSessionController>();
    final user = auth.state.session?.userId;
    if (user == null) return false;
    bool current() =>
        mounted &&
        auth.state.status == AuthStatus.authenticated &&
        auth.state.session?.userId == user;
    for (var attempt = 0; attempt < 20; attempt++) {
      if (!current()) return false;
      final account = accounts.userId == user ? accounts.capture() : null;
      final router = await _authenticatedRouter;
      if (!current() || account != null && !accounts.isCurrent(account)) {
        return false;
      }
      if (router != null && accounts.userId == user) {
        await openFeedPostRoute(router, id);
        return true;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return false;
  }

  /// [AuthBloc] can restore a cached authenticated state before this widget's
  /// listener is mounted (most noticeably on a cold start). In that case no
  /// state transition reaches the listener below, so bootstrap the same
  /// account-scoped services from the current state after the first frame.
  ///
  /// The normal listener also uses [_startAuthenticatedServices]. Its user-id
  /// guard deliberately makes the two paths one idempotent operation rather
  /// than two independent startup sequences.
  void _restoreAuthenticatedServicesForCurrentAuthState() {
    final authState = context.read<AuthBloc>().state;
    final userId = authState.session?.userId;
    if (authState.status != AuthStatus.authenticated || userId == null) {
      return;
    }
    _startAuthenticatedServices(userId);
  }

  void _startAuthenticatedServices(String userId) {
    if (_servicesStartedForUserId == userId) return;
    _servicesStartedForUserId = userId;

    _profileShareLinkCoordinator.onAuthenticationOrForegroundChanged();

    context.read<AccountSessionController>().setAuthenticatedUser(userId);
    context.read<AppConnectionStatus>().synchronizeSession();
    _hydrateBlocklistForUser(userId);
    unawaited(
      context.read<AppConnectionCoordinator>().setAuthenticatedUser(userId),
    );
    unawaited(
      context.read<LocationTrackingCoordinator>().setAuthenticatedUser(userId),
    );
    unawaited(_initializeNotificationsAndReminder(userId));
    unawaited(_restoreForegroundAfterAuthentication(userId));
  }

  /// Android may deliver the OAuth deep link while the previous activity is
  /// still transitioning out of the browser. In that narrow window the auth
  /// session is already available, but the regular `resumed` callback can be
  /// delivered before this widget observes it. The connection coordinator then
  /// remains paused until the user backgrounds the app once more.
  ///
  /// This is only a lifecycle reconciliation: it never forces foreground work
  /// while Android reports the app as paused or hidden, and all delegates are
  /// idempotent. Consequently it creates no duplicate Realtime channel or
  /// network synchronization on a normal sign-in.
  Future<void> _restoreForegroundAfterAuthentication(String userId) async {
    for (var attempt = 0; attempt < 15; attempt++) {
      if (!mounted ||
          context.read<AuthBloc>().state.status != AuthStatus.authenticated ||
          context.read<AuthBloc>().state.session?.userId != userId) {
        return;
      }
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        _isForeground = true;
        await Future.wait([
          context.read<AppConnectionCoordinator>().setForeground(true),
          context.read<LocationTrackingCoordinator>().setForeground(true),
          context.read<NotificationsCubit>().setAppForeground(true),
        ]);
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  void _hydrateBlocklistForUser(String userId) {
    if (_blocklistHydratedUserId == userId) return;
    _blocklistHydratedUserId = userId;
    unawaited(context.read<BlocklistCubit>().hydrateAndRefresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_profileShareLinkCoordinator.dispose());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final connections = context.read<AppConnectionCoordinator>();
    final locationTracking = context.read<LocationTrackingCoordinator>();
    final notifications = context.read<NotificationsCubit>();
    if (state == AppLifecycleState.resumed) {
      final language = context.read<AppLanguageCubit>().state;
      if (!language.isSaving && !language.isLoading) {
        unawaited(_branding.applyLanguage(language.language.code));
      }
      final inactiveSince = _inactiveSince;
      _inactiveSince = null;
      _isForeground = true;
      if (AppConnectionCoordinator.shouldRecoverAfterInactive(
        inactiveSince,
        DateTime.now(),
      )) {
        context.read<AppConnectionStatus>().invalidatePendingRequests();
        // Some devices skip `paused` when suspending an inactive app. The
        // coordinator then still believes the old channel is connected.
        // Recreate it once on a long return and catch up open conversations;
        // short permission/browser interruptions do not churn the channel.
        unawaited(() async {
          await connections.setForeground(false);
          if (mounted && _isForeground) {
            await connections.setForeground(true);
          }
        }());
      } else {
        unawaited(connections.setForeground(true));
      }
      unawaited(locationTracking.setForeground(true));
      unawaited(notifications.setAppForeground(true));
      _profileShareLinkCoordinator.onAuthenticationOrForegroundChanged();
      return;
    }
    if (state == AppLifecycleState.inactive) {
      _inactiveSince ??= DateTime.now();
      _isForeground = false;
      unawaited(notifications.setAppForeground(false));
      return;
    }
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _inactiveSince = null;
      _isForeground = false;
      unawaited(connections.setForeground(false));
      unawaited(locationTracking.setForeground(false));
      unawaited(notifications.setAppForeground(false));
    }
  }

  Future<void> _restorePendingChat() async {
    final repository = context.read<ILocalMediaRepository>();
    final pendingChatId = await repository.consumePendingChatId();
    if (!mounted || pendingChatId == null) return;

    await _chatNavigator.openById(pendingChatId);
  }

  Future<void> _openNotificationChat(String conversationId) async {
    final notifications = context.read<NotificationsCubit>();
    if (notifications.state.pendingConversationId != conversationId) return;
    if (!_openingNotificationChatIds.add(conversationId)) {
      return;
    }

    try {
      // On a cold start the local notification plugin can deliver its launch
      // payload before AuthGate has mounted the authenticated router. Keep the
      // pending id until the route is actually visible instead of dropping a
      // valid tap during that short window.
      for (var attempt = 0; attempt < 20; attempt++) {
        if (!mounted ||
            notifications.state.pendingConversationId != conversationId) {
          return;
        }

        final authRouter = await _authenticatedRouter;
        if (authRouter == null) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          continue;
        }
        if (notifications.state.activeConversationId == conversationId ||
            _isConversationVisible(conversationId)) {
          notifications.navigationHandled(conversationId);
          return;
        }

        await _chatNavigator.openById(conversationId);
        if (_isConversationVisible(conversationId)) {
          notifications.navigationHandled(conversationId);
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    } finally {
      _openingNotificationChatIds.remove(conversationId);
    }
  }

  Future<void> _openNotificationProfile(String userId) async {
    final notifications = context.read<NotificationsCubit>();
    if (notifications.state.pendingProfileId != userId) return;
    if (!_openingNotificationProfileIds.add(userId)) return;

    try {
      // The tap can arrive while AuthGate is still building after a cold start.
      // Keep it pending until the authenticated stack is actually available.
      for (var attempt = 0; attempt < 20; attempt++) {
        if (!mounted || notifications.state.pendingProfileId != userId) return;

        final authRouter = await _authenticatedRouter;
        if (authRouter == null) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          continue;
        }
        if (_isProfileVisible(userId)) {
          notifications.profileNavigationHandled(userId);
          return;
        }

        await _profileNavigator.open(userId);
        if (_isProfileVisible(userId)) {
          notifications.profileNavigationHandled(userId);
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    } finally {
      _openingNotificationProfileIds.remove(userId);
    }
  }

  bool _isConversationVisible(String conversationId) {
    final authRouter = _authRouter;
    if (authRouter == null) return false;

    final stack = authRouter.stackData;
    if (stack.isEmpty) return false;

    final route = stack.last;
    if (route.name != ChatRoute.name) return false;

    return route.argsAs<ChatRouteArgs>().chat.id == conversationId;
  }

  bool _isPeerVisible(String peerId) {
    final normalizedPeerId = peerId.trim();
    if (normalizedPeerId.isEmpty) return false;

    final authRouter = _authRouter;
    if (authRouter == null || authRouter.stackData.isEmpty) return false;

    final route = authRouter.stackData.last;
    if (route.name != ChatRoute.name) return false;

    return route.argsAs<ChatRouteArgs>().chat.peerId == normalizedPeerId;
  }

  bool _isProfileVisible(String userId) {
    final normalizedUserId = userId.trim();
    if (normalizedUserId.isEmpty) return false;

    final authRouter = _authRouter;
    if (authRouter == null || authRouter.stackData.isEmpty) return false;

    final route = authRouter.stackData.last;
    return route.name == ViewedProfileRoute.name &&
        route.argsAs<ViewedProfileRouteArgs>().userId == normalizedUserId;
  }

  String? _visibleChatIdForPeer(String peerId) {
    final normalizedPeerId = peerId.trim();
    if (normalizedPeerId.isEmpty) return null;

    final authRouter = _authRouter;
    if (authRouter == null || authRouter.stackData.isEmpty) return null;

    final route = authRouter.stackData.last;
    if (route.name != ChatRoute.name) return null;
    final chat = route.argsAs<ChatRouteArgs>().chat;
    return chat.peerId == normalizedPeerId ? chat.id : null;
  }

  StackRouter? get _authRouter =>
      widget.router.innerRouterOf<StackRouter>(AuthGateRoute.name);

  Future<StackRouter?> get _authenticatedRouter async {
    for (var attempt = 0; attempt < 2; attempt++) {
      final router = _authRouter;
      if (router != null &&
          router.stackData.isNotEmpty &&
          router.stackData.first.name == MainRoute.name) {
        return router;
      }
      await WidgetsBinding.instance.endOfFrame;
    }
    return null;
  }

  Future<void> _initializeNotificationsAndReminder(String userId) async {
    try {
      await context.read<NotificationsCubit>().setAuthenticatedUser(userId);
    } catch (error, stackTrace) {
      if (mounted) context.read<AppConfig>().talker.handle(error, stackTrace);
    }
    if (!mounted || _permissionReminderScheduled) return;
    _permissionReminderScheduled = true;

    await WidgetsBinding.instance.endOfFrame;
    await Future<void>.delayed(const Duration(milliseconds: 700));
    if (!mounted || !_isForeground) return;
    final authState = context.read<AuthBloc>().state;
    if (authState.status != AuthStatus.authenticated ||
        authState.session?.userId != userId) {
      return;
    }

    final authRouter = await _authenticatedRouter;
    if (!mounted || authRouter == null) return;
    final reminderCoordinator = context.read<PermissionReminderCoordinator>();
    final reminder = await reminderCoordinator.reminderForLaunch(userId);
    if (!mounted ||
        !_isForeground ||
        reminder == null ||
        authRouter.stackData.length != 1) {
      return;
    }
    final dialogContext = authRouter.navigatorKey.currentContext;
    if (dialogContext == null || !dialogContext.mounted) return;

    switch (reminder) {
      case PermissionReminderKind.notificationsBlocked:
        await showPermissionDeniedDialog(
          dialogContext,
          title: dialogContext.l10n.notificationsPermissionReminderTitle,
          content: dialogContext.l10n.notificationsPermissionReminderContent,
          onOpenSettings: context
              .read<IPushNotificationsRepository>()
              .openAppSettings,
        );
        break;
      case PermissionReminderKind.locationServiceDisabled:
        await showPermissionDeniedDialog(
          dialogContext,
          title: dialogContext.l10n.locationDisabled,
          content: dialogContext.l10n.locationServiceReminderContent,
          onOpenSettings: context
              .read<ILocationRepository>()
              .openLocationSettings,
        );
        break;
      case PermissionReminderKind.locationPermissionPermanentlyDenied:
        await showPermissionDeniedDialog(
          dialogContext,
          title: dialogContext.l10n.locationPermissionReminderTitle,
          content: dialogContext.l10n.locationPermissionReminderContent,
          onOpenSettings: context.read<ILocationRepository>().openAppSettings,
        );
        break;
      case PermissionReminderKind.locationPermission:
        await context.read<ILocationRepository>().requestLocationAccess();
        break;
    }
    await reminderCoordinator.markPresented(userId, reminder);
  }

  @override
  Widget build(BuildContext context) {
    return MultiBlocListener(
      listeners: [
        BlocListener<AppLanguageCubit, AppLanguageState>(
          listenWhen: (previous, current) =>
              !current.isSaving &&
              !current.isLoading &&
              (previous.language != current.language ||
                  previous.isSaving ||
                  previous.isLoading),
          listener: (_, state) =>
              unawaited(_branding.applyLanguage(state.language.code)),
        ),
        BlocListener<AuthBloc, AuthState>(
          listenWhen: (previous, current) =>
              previous.status != current.status ||
              previous.session?.userId != current.session?.userId,
          listener: (context, state) {
            final userId =
                state.status == AuthStatus.banned ||
                    state.status == AuthStatus.deletionPending
                ? null
                : state.session?.userId;
            if (_activeUserId != userId) {
              _activeUserId = userId;
              _pendingChatRestored = false;
              context.read<AccountSessionController>().setAuthenticatedUser(
                userId,
              );
            }
            context.read<ProfileMutationCubit>().setAuthenticatedUser(userId);
            unawaited(
              context.read<AppLanguageCubit>().setAuthenticatedUser(userId),
            );
            if (state.status == AuthStatus.authenticated && userId != null) {
              context.read<AppConnectionStatus>().synchronizeSession();
              _startAuthenticatedServices(userId);
            } else if (state.status == AuthStatus.unauthenticated ||
                state.status == AuthStatus.profileIncomplete ||
                state.status == AuthStatus.banned ||
                state.status == AuthStatus.deletionPending ||
                state.status == AuthStatus.failure) {
              context.read<AppConnectionStatus>().synchronizeSession(
                active: false,
              );
              _blocklistHydratedUserId = null;
              _servicesStartedForUserId = null;
              unawaited(
                context.read<AppConnectionCoordinator>().setAuthenticatedUser(
                  null,
                ),
              );
              unawaited(
                context
                    .read<LocationTrackingCoordinator>()
                    .setAuthenticatedUser(null),
              );
              unawaited(
                context.read<NotificationsCubit>().setAuthenticatedUser(null),
              );
            }
            if (state.status != AuthStatus.authenticated) return;
            if (_pendingChatRestored) return;
            _pendingChatRestored = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _restorePendingChat();
            });
          },
        ),
        BlocListener<ProfileMutationCubit, ProfileMutationState>(
          listenWhen: (previous, current) =>
              previous.savedProfile != current.savedProfile &&
              current.status == ProfileMutationStatus.success,
          listener: (context, state) {
            final profile = state.savedProfile;
            if (profile != null) {
              context.read<AuthBloc>().add(AuthProfileUpdated(profile));
            }
          },
        ),
        BlocListener<NotificationsCubit, NotificationsState>(
          listenWhen: (previous, current) =>
              previous.pendingConversationId != current.pendingConversationId &&
              current.pendingConversationId != null,
          listener: (context, state) {
            final conversationId = state.pendingConversationId;
            if (conversationId != null) {
              unawaited(_openNotificationChat(conversationId));
            }
          },
        ),
        BlocListener<NotificationsCubit, NotificationsState>(
          listenWhen: (previous, current) =>
              previous.pendingProfileId != current.pendingProfileId &&
              current.pendingProfileId != null,
          listener: (context, state) {
            final userId = state.pendingProfileId;
            if (userId != null) {
              unawaited(_openNotificationProfile(userId));
            }
          },
        ),
      ],
      child: RepositoryProvider<ChatNavigationCoordinator>.value(
        value: _chatNavigator,
        child: BlocBuilder<AppLanguageCubit, AppLanguageState>(
          buildWhen: (previous, current) =>
              previous.language != current.language,
          builder: (context, languageState) => MaterialApp.router(
            builder: (context, child) => KeyboardResumeScope(
              child: FeedPublishingFeedback(
                openPost: (id) => unawaited(_openSharedPost(id)),
                child: child ?? const SizedBox.shrink(),
              ),
            ),
            title: 'Yap chat',
            theme: theme,
            locale: languageState.language.locale,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            routerConfig: widget.router.config(
              navigatorObservers: createAppNavigatorObservers,
              deepLinkBuilder: (deepLink) => resolveAppDeepLink(
                deepLink,
                authRedirectUrl: context.read<AppConfig>().authRedirectUrl,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
