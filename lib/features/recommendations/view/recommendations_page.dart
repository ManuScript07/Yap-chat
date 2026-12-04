import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:yap_chat/app/location_tracking_coordinator.dart';
import 'package:yap_chat/core/core.dart';
import 'package:yap_chat/features/recommendations/bloc/bloc.dart';
import 'package:yap_chat/repositories/repositories.dart';
import 'package:yap_chat/router/router.gr.dart';
import 'package:yap_chat/ui/ui.dart';

import 'feed_tab_view.dart';
import 'feed_composer_navigation.dart';

@RoutePage()
class RecommendationsPage extends StatefulWidget {
  const RecommendationsPage({super.key}) : _now = DateTime.now;

  @visibleForTesting
  const RecommendationsPage.withClock(this._now, {super.key});

  final DateTime Function() _now;

  @override
  State<RecommendationsPage> createState() => _RecommendationsPageState();
}

class _RecommendationsPageState extends State<RecommendationsPage>
    with WidgetsBindingObserver {
  static const _nearbyCacheReadTimeout = Duration(milliseconds: 500);
  static const _nearbyPublicationGrace = Duration(seconds: 1);
  static const _newPostsAge = Duration(minutes: 5);

  var _storage = PageStorageBucket();
  final _pages = SwipeTabController();
  final _headerHiddenFraction = ValueNotifier<double>(0);
  late final _controllers = {
    for (final tab in FeedTab.values)
      tab: ScrollController(
        onAttach: (position) {
          final offset = _hiddenHeaderOffset;
          if (position.pixels < offset) position.correctPixels(offset);
        },
      ),
  };
  double _headerExtent = PrimaryHeaderGeometry.compactTabsContentTop;
  double get _hiddenHeaderOffset => _headerExtent * _headerHiddenFraction.value;
  AccountSessionController? _accounts;
  IFeedRepository? _repository;
  ILocationRepository? _location;
  LocationTrackingCoordinator? _tracking;
  AccountSessionSnapshot? _account;
  Map<FeedTab, FeedCubit> _timelines = {};
  FeedActionsCubit? _actions;
  FeedInboxReadCubit? _inboxReads;
  StreamSubscription<FeedActionsState>? _actionChanges;
  StreamSubscription<FeedPostDelivery>? _publicationChanges;
  FeedAccountScope? _localFeedScope;
  FeedTab _selected = FeedTab.forYou;
  bool _activeRoute = false;
  bool _foreground = true;
  bool _wasBackgrounded = false;
  DateTime? _resumedAt;
  final _newPostsDismissedAt = <FeedTab, DateTime>{};
  bool _visibilityCheckScheduled = false;
  Future<void>? _nearbyCheck;
  Future<TrackedLocationRefreshResult>? _overdueNearbyPublication;
  StreamSubscription<TrackedLocationRefreshResult>?
  _nearbyPublicationSubscription;
  bool _nearbyLocationPending = true;
  bool _updatingLocation = false;
  bool _refreshAfterLocationUpdate = false;
  DateTime? _nearbyPublicationAt;
  Timer? _nearbyExpiry;

  @override
  void initState() {
    super.initState();
    _pages.addListener(_prepareIncomingTab);
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final headerExtent =
        MediaQuery.orientationOf(context) == Orientation.landscape
        ? PrimaryHeaderGeometry.compactHeight
        : PrimaryHeaderGeometry.compactTabsContentTop;
    if (headerExtent != _headerExtent) {
      _headerExtent = headerExtent;
      // The new viewport layout will consume the new header extent.
      final controller = _controllers[_selected]!;
      final offset = _hiddenHeaderOffset;
      if (controller.hasClients && controller.offset < offset) {
        controller.position.correctPixels(offset);
      }
    }
    final tabs = TabsRouterScope.of(context, watch: true)?.controller;
    _activeRoute =
        (tabs?.current.name ?? 'RecommendationsRoute') ==
            'RecommendationsRoute' &&
        (ModalRoute.isCurrentOf(context) ?? true);
    if (!_activeRoute) {
      _inboxReads?.setBadgeVisible(false);
      _timelines[_selected]?.deactivate();
    }
    if (_accounts == null) {
      _repository = context.read<IFeedRepository?>();
      _accounts = context.read<AccountSessionController?>();
      _location = context.read<ILocationRepository?>();
      _tracking = context.read<LocationTrackingCoordinator?>();
      _accounts?.generationChanges.addListener(_accountChanged);
      _replaceTimelines();
    }
    _scheduleVisibilityCheck();
  }

  void _accountChanged() {
    if (!mounted) return;
    // The app may notify its listeners while rebuilding the auth gate.
    _scheduleVisibilityCheck();
  }

  void _replaceTimelines() {
    _inboxReads?.setBadgeVisible(false);
    _inboxReads = null;
    unawaited(_actionChanges?.cancel());
    unawaited(_publicationChanges?.cancel());
    _actions = null;
    for (final timeline in _timelines.values) {
      unawaited(timeline.close());
    }
    _timelines = {};
    _account = null;
    _storage = PageStorageBucket();
    _selected = FeedTab.forYou;
    _resumedAt = null;
    _newPostsDismissedAt.clear();
    _headerHiddenFraction.value = 0;
    _nearbyCheck = null;
    _overdueNearbyPublication = null;
    unawaited(_nearbyPublicationSubscription?.cancel());
    _nearbyPublicationSubscription = null;
    _nearbyLocationPending = true;
    _updatingLocation = false;
    _refreshAfterLocationUpdate = false;
    _nearbyPublicationAt = null;
    _cancelNearbyExpiry();
    final accounts = _accounts;
    final repository = _repository;
    if (accounts == null || accounts.userId == null || repository == null) {
      return;
    }

    final account = accounts.capture();
    _account = account;
    _publicationChanges = context.read<FeedPostPublisher?>()?.deliveries.listen(
      (event) {
        final post = event.post;
        if (!mounted ||
            !accounts.isCurrent(account) ||
            !event.submission.isEditable ||
            post == null) {
          return;
        }
        for (final timeline in _timelines.values) {
          timeline.applyEditedPost(post);
        }
      },
    );
    final friends = context.read<IFriendsRepository?>();
    final connection = context.read<AppConnectionStatus?>();
    final scope =
        context.read<FeedAccountScope?>() ??
        (_localFeedScope ??= FeedAccountScope(
          accounts,
          repository,
          blocks: context.read<IBlocklistRepository?>(),
          networkAvailable: () => connection?.networkAvailability.value,
          networkChanges: connection?.networkAvailability,
          friends: friends is IFriendAccessRepository
              ? friends as IFriendAccessRepository
              : null,
        ));
    _actions = scope.actionsFor(account);
    _inboxReads = scope.inboxFor(account)?.reads;
    final store = scope.timelines;
    final cached = store?.takeRecommendations(account);
    _timelines = {
      for (final tab in FeedTab.values)
        tab: FeedCubit(
          tab: tab,
          repository: repository,
          account: account,
          actions: _actions,
          store: store,
          cached: _cachedTab(cached, tab),
          now: widget._now,
          minimumLoadFeedback: PullRefresh.minimumFeedbackDuration,
          isCurrentAccount: () => accounts.isCurrent(account),
        ),
    };
    if (_location != null) {
      unawaited(_activateNearby(_timelines[FeedTab.nearby]!, prepare: true));
    }
    if (_actions case final actions?) {
      FeedActionsState? previous;
      void apply(FeedActionsState state) {
        if (!mounted || !accounts.isCurrent(account)) return;
        final blocksChanged = !identical(previous?.blocked, state.blocked);
        final accessChanged = previous?.accessVersion != state.accessVersion;
        final hiddenChanged =
            previous == null || previous!.hidden.length != state.hidden.length;
        previous = state;
        for (final timeline in _timelines.values) {
          if (hiddenChanged) timeline.hidePosts(state.hidden);
          if (blocksChanged) timeline.updateBlockedAuthors(state.blocked);
          if (accessChanged) timeline.removeInaccessiblePosts();
        }
      }

      _actionChanges = actions.stream.listen(apply);
      apply(actions.state);
    }
  }

  FutureOr<FeedTimelineSnapshot?> _cachedTab(
    FutureOr<Map<String, FeedTimelineSnapshot>>? cached,
    FeedTab tab,
  ) {
    final key = FeedTimelineStore.recommendationKey(tab);
    return switch (cached) {
      final Map<String, FeedTimelineSnapshot> ready => ready[key],
      final Future<Map<String, FeedTimelineSnapshot>> pending => pending.then(
        (ready) => ready[key],
      ),
      null => null,
    };
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _wasBackgrounded = true;
    }
    final foreground = state == AppLifecycleState.resumed;
    if (_foreground == foreground) return;
    setState(() {
      _foreground = foreground;
      if (foreground && _wasBackgrounded) {
        _wasBackgrounded = false;
        _resumedAt = widget._now();
      }
      if (foreground &&
          _timelines[FeedTab.nearby]?.state.failure !=
              FeedFailure.locationRequired &&
          _nearbyTimeLeft(_nearbyPublicationAt) <= Duration.zero) {
        _nearbyLocationPending = true;
      }
    });
    if (!_foreground) {
      _inboxReads?.setBadgeVisible(false);
      _cancelNearbyExpiry();
      for (final timeline in _timelines.values) {
        timeline.deactivate();
      }
    }
    _scheduleVisibilityCheck();
  }

  void _scheduleVisibilityCheck() {
    if (_visibilityCheckScheduled) return;
    _visibilityCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _visibilityCheckScheduled = false;
      if (!mounted) return;
      final account = _account;
      if (account == null
          ? _accounts?.userId != null
          : !_accounts!.isCurrent(account)) {
        setState(_replaceTimelines);
      }
      _activateSelected();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _activateSelected() {
    final active = _activeRoute && _foreground;
    _inboxReads?.setBadgeVisible(active);
    for (final MapEntry(:key, :value) in _timelines.entries) {
      if (!active || key != _selected) value.deactivate();
    }
    final timeline = _timelines[_selected];
    if (!active || timeline == null) return;
    if (_selected == FeedTab.nearby && _location != null) {
      unawaited(
        _refreshAfterLocationUpdate
            ? _finishLocationUpdate(timeline)
            : _activateNearby(timeline),
      );
    } else {
      unawaited(timeline.activate());
    }
  }

  Future<void> _activateNearby(
    FeedCubit timeline, {
    bool prepare = false,
  }) async {
    if (_nearbyCheck != null ||
        _updatingLocation ||
        !(prepare ? _isCurrentNearby(timeline) : _isActiveNearby(timeline))) {
      return;
    }
    final check = _checkNearbyLocation(timeline, prepare: prepare);
    _nearbyCheck = check;
    try {
      await check;
    } finally {
      if (identical(_nearbyCheck, check)) _nearbyCheck = null;
    }
  }

  Future<void> _checkNearbyLocation(
    FeedCubit timeline, {
    required bool prepare,
  }) async {
    final userId = timeline.account.userId;
    final pendingBeforeRead = _tracking?.pendingPublicationFor(userId);
    var location = await _readNearbyLocation();
    if (!_isCurrentNearby(timeline) || _updatingLocation) return;
    if (!_isActiveNearby(timeline)) {
      if (prepare && _nearbyTimeLeft(location?.updatedAt) > Duration.zero) {
        _applyNearbyLocation(timeline, location);
      }
      return;
    }
    if ((pendingBeforeRead ?? _tracking?.pendingPublicationFor(userId))
        case final pending?
        when _nearbyTimeLeft(location?.updatedAt) <= Duration.zero &&
            !identical(_overdueNearbyPublication, pending)) {
      if (timeline.state.failure != FeedFailure.locationRequired) {
        _setNearbyLocationPending(true);
      }
      await pending.timeout(
        _nearbyPublicationGrace,
        onTimeout: () {
          _recheckAfterPublication(timeline, pending);
          return TrackedLocationRefreshResult.unavailable;
        },
      );
      if (!_isActiveNearby(timeline) || _updatingLocation) return;
      location = await _readNearbyLocation();
    }
    if (!_isActiveNearby(timeline) || _updatingLocation) return;
    _applyNearbyLocation(timeline, location);
    unawaited(timeline.activate());
  }

  void _recheckAfterPublication(
    FeedCubit timeline,
    Future<TrackedLocationRefreshResult> publication,
  ) {
    if (!_isCurrentNearby(timeline)) return;
    _overdueNearbyPublication = publication;
    unawaited(_nearbyPublicationSubscription?.cancel());
    _nearbyPublicationSubscription = Stream.fromFuture(publication).listen((
      result,
    ) async {
      // Finish applying the fallback before reading the newly saved point.
      await _nearbyCheck;
      if (!identical(_overdueNearbyPublication, publication)) return;
      _overdueNearbyPublication = null;
      _nearbyPublicationSubscription = null;
      if (result != TrackedLocationRefreshResult.unavailable &&
          _isActiveNearby(timeline) &&
          !_updatingLocation) {
        _scheduleVisibilityCheck();
      }
    });
  }

  bool _isActiveNearby(FeedCubit timeline) =>
      _isCurrentNearby(timeline) &&
      _selected == FeedTab.nearby &&
      _activeRoute &&
      _foreground;

  bool _isCurrentNearby(FeedCubit timeline) =>
      mounted &&
      identical(_timelines[FeedTab.nearby], timeline) &&
      timeline.isCurrentAccount();

  Future<CachedTrackedLocation?> _readNearbyLocation() async {
    try {
      return await _location
          ?.getCachedCurrentLocation(maxAge: nearbyLocationMaxAge)
          .timeout(_nearbyCacheReadTimeout);
    } catch (_) {
      return null;
    }
  }

  void _applyNearbyLocation(
    FeedCubit timeline,
    CachedTrackedLocation? location,
  ) {
    _cancelNearbyExpiry();
    final publishedAt = location?.updatedAt;
    final timeLeft = _nearbyTimeLeft(publishedAt);
    if (publishedAt == null || timeLeft <= Duration.zero) {
      timeline.setLocationAllowed(false);
      _setNearbyLocationPending(false);
      return;
    }
    final previous = _nearbyPublicationAt;
    _nearbyPublicationAt = publishedAt;
    timeline.setLocationAllowed(
      true,
      newerPublication: previous != null && publishedAt.isAfter(previous),
    );
    _setNearbyLocationPending(false);
    _nearbyExpiry = Timer(timeLeft, () {
      if (!mounted || !timeline.isCurrentAccount()) return;
      if (timeline.state.failure != FeedFailure.locationRequired) {
        _setNearbyLocationPending(true);
      }
      unawaited(_activateNearby(timeline));
    });
  }

  Duration _nearbyTimeLeft(DateTime? publishedAt) {
    final now = DateTime.now();
    if (publishedAt == null || now.isBefore(publishedAt)) return Duration.zero;
    return publishedAt.add(nearbyLocationMaxAge).difference(now);
  }

  void _setNearbyLocationPending(bool pending) {
    if (_nearbyLocationPending != pending) {
      setState(() => _nearbyLocationPending = pending);
    }
  }

  void _cancelNearbyExpiry() {
    _nearbyExpiry?.cancel();
    _nearbyExpiry = null;
  }

  void _prepareIncomingTab() {
    final progress = _pages.progress;
    if (progress == _selected.index) return;
    final offset = _hiddenHeaderOffset;
    if (offset == 0) return;
    final incoming = progress > _selected.index
        ? progress.ceil()
        : progress.floor();
    final controller =
        _controllers[FeedTab.values[incoming.clamp(
          0,
          FeedTab.values.length - 1,
        )]]!;
    if (!controller.hasClients) return;
    final position = controller.position;
    if (position.hasContentDimensions && position.pixels < offset) {
      position.jumpTo(offset);
    }
  }

  void _updateHeader(FeedTab tab, double pixels, double delta) {
    final swipe = _pages.positions.singleOrNull;
    if (tab != _selected || (swipe?.isScrollingNotifier.value ?? false)) {
      return;
    }
    final limit = pixels.clamp(0.0, _headerExtent);
    _headerHiddenFraction.value =
        (_hiddenHeaderOffset + delta).clamp(0.0, limit) / _headerExtent;
  }

  void _select(int index) {
    final selected = FeedTab.values[index];
    if (selected == _selected) return;
    _timelines[_selected]?.deactivate();
    setState(() => _selected = selected);
    _scheduleVisibilityCheck();
  }

  void _onTabPressed(int index) {
    if (index == _selected.index && _pages.progress == index) {
      _scrollToTop();
    } else {
      _pages.select(index);
    }
  }

  void _scrollToTop() {
    unawaited(
      context.read<NavigationScrollToTopController?>()?.scrollToTop(
        NavigationScrollTarget.recommendations,
      ),
    );
  }

  Widget _newPostsShortcut(bool visible) {
    final tab = _selected;
    final resumedAt = _resumedAt;
    final dismissedAt = _newPostsDismissedAt[tab];
    final waitingForLocation =
        tab == FeedTab.nearby &&
        (_updatingLocation || _location != null && _nearbyLocationPending);
    return BlocSelector<FeedCubit, FeedState, bool>(
      bloc: _timelines[tab]!,
      selector: (state) {
        final updatedAt = state.headLoadedAt;
        return visible &&
            resumedAt != null &&
            !waitingForLocation &&
            (dismissedAt == null ||
                resumedAt.difference(dismissedAt) >= _newPostsAge) &&
            updatedAt != null &&
            resumedAt.difference(updatedAt) >= _newPostsAge &&
            !state.refreshing &&
            state.failure != FeedFailure.locationRequired;
      },
      builder: (context, show) => ValueListenableBuilder<double>(
        valueListenable: _headerHiddenFraction,
        child: Center(
          heightFactor: 1,
          child: IgnorePointer(
            ignoring: !show,
            child: ExcludeSemantics(
              excluding: !show,
              child: AnimatedStatusSwitcher(
                scaleTransition: false,
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 180),
                child: show
                    ? FilledButton(
                        key: const ValueKey('feed_new_posts_shortcut'),
                        style: RetryPillButton.style(context),
                        onPressed: () {
                          setState(
                            () => _newPostsDismissedAt[tab] = widget._now(),
                          );
                          _scrollToTop();
                        },
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.arrow_upward_rounded, size: 18),
                            const SizedBox(width: 8),
                            Flexible(child: Text(context.l10n.feedNewPosts)),
                          ],
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          ),
        ),
        builder: (context, hidden, child) => Positioned(
          left: 0,
          right: 0,
          top:
              (_headerExtent * (1 - hidden))
                  .clamp(MediaQuery.paddingOf(context).top, double.infinity)
                  .toDouble() +
              8,
          child: SafeArea(top: false, bottom: false, child: child!),
        ),
      ),
    );
  }

  Future<void> _updateLocation() async {
    final tracking = _tracking;
    final timeline = _timelines[FeedTab.nearby];
    if (tracking == null ||
        timeline == null ||
        _updatingLocation ||
        !_isActiveNearby(timeline)) {
      return;
    }
    setState(() => _updatingLocation = true);
    final feedback = Future<void>.delayed(PullRefresh.minimumFeedbackDuration);
    var result = TrackedLocationRefreshResult.unavailable;
    LocationAccessStatus? issue;
    try {
      result = await tracking.refreshWithPermission();
    } catch (error) {
      issue = switch (error) {
        LocationServiceDisabledFailure() =>
          LocationAccessStatus.serviceDisabled,
        LocationPermissionDeniedFailure() ||
        LocationPermissionPermanentlyDeniedFailure() =>
          LocationAccessStatus.denied,
        _ => null,
      };
    }
    if (!mounted || !timeline.isCurrentAccount()) return;
    final location = await _readNearbyLocation();
    await feedback;
    if (!_isCurrentNearby(timeline)) return;
    _applyNearbyLocation(timeline, location);
    if (result != TrackedLocationRefreshResult.unavailable &&
        _nearbyTimeLeft(location?.updatedAt) > Duration.zero &&
        (result == TrackedLocationRefreshResult.updated ||
            timeline.state.failure != FeedFailure.locationRequired)) {
      _refreshAfterLocationUpdate = true;
      await _finishLocationUpdate(timeline);
      return;
    }
    setState(() => _updatingLocation = false);
    if (!mounted || !_isActiveNearby(timeline)) return;
    final locations = _location;
    if (issue != null && locations != null) {
      final disabled = issue == LocationAccessStatus.serviceDisabled;
      final l10n = context.l10n;
      await showPermissionDeniedDialog(
        context,
        title: disabled ? l10n.locationDisabled : l10n.locationPermissionDenied,
        content: disabled
            ? l10n.locationEnableDescription
            : l10n.locationPermissionSettingsDescription,
        onOpenSettings: disabled
            ? locations.openLocationSettings
            : locations.openAppSettings,
      );
    }
  }

  Future<void> _finishLocationUpdate(FeedCubit timeline) async {
    if (!_refreshAfterLocationUpdate || !_isActiveNearby(timeline)) return;
    _refreshAfterLocationUpdate = false;
    try {
      if (_nearbyTimeLeft(_nearbyPublicationAt) > Duration.zero) {
        await timeline.locationUpdated();
      } else {
        _applyNearbyLocation(timeline, null);
      }
    } finally {
      if (_isCurrentNearby(timeline)) setState(() => _updatingLocation = false);
    }
  }

  void _openInbox() {
    final router = StackRouterScope.of(context)?.controller.root
        .innerRouterOf<StackRouter>(AuthGateRoute.name);
    if (router == null ||
        router.current.name == FeedInboxRoute.name ||
        !_activeRoute) {
      return;
    }
    _inboxReads?.setBadgeVisible(false);
    unawaited(
      router.push<void>(const FeedInboxRoute()).whenComplete(() {
        if (mounted) _scheduleVisibilityCheck();
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final l10n = context.l10n;
    final navigationHeight = FloatingNavigationGeometry.occupiedHeight(media);
    final account = _account;
    final hasAccount = account != null && _accounts!.isCurrent(account);
    final visible = _activeRoute && _foreground;
    final landscape = media.orientation == Orientation.landscape;
    final title = ConnectionStatusTitle(
      compact: true,
      title: l10n.recommendationsTitle,
    );
    Widget tabs({required double horizontalPadding}) => PrimarySegmentedControl(
      compact: true,
      horizontalPadding: horizontalPadding,
      applySafeArea: !landscape,
      selectedIndex: _selected.index,
      pages: hasAccount ? _pages : null,
      onChanged: _onTabPressed,
      items: [
        PrimarySegmentItem(label: l10n.feedForYou),
        PrimarySegmentItem(label: l10n.feedNearby),
        PrimarySegmentItem(label: l10n.feedFriends),
      ],
    );
    final appBar = PrimaryAppBar(
      compact: true,
      showGradient: _repository == null,
      title: l10n.recommendationsTitle,
      titleWidget: landscape && _repository != null
          ? Row(
              children: [
                Expanded(child: title),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: Padding(
                    padding: const EdgeInsetsDirectional.only(end: 12),
                    child: tabs(horizontalPadding: 0),
                  ),
                ),
              ],
            )
          : title,
      actionIcon: _repository is IFeedInboxRepository
          ? Icons.inbox_outlined
          : null,
      actionTooltip: l10n.feedInbox,
      actionBadge: hasAccount && _inboxReads != null
          ? BlocBuilder<FeedInboxReadCubit, int>(
              bloc: _inboxReads,
              builder: (context, count) {
                final colors = context.colorScheme;
                return Semantics(
                  label: switch (count) {
                    0 => null,
                    > 99 => l10n.feedInboxUnreadOverflow,
                    _ => l10n.feedInboxUnreadCount(count),
                  },
                  excludeSemantics: true,
                  child: MediaQuery.withNoTextScaling(
                    child: AnimatedUnreadBadge(
                      key: const ValueKey('feed_inbox_unread'),
                      count: count,
                      color: colors.primary,
                      textColor: colors.onPrimary,
                      size: 21,
                      maintainSize: false,
                      textStyle: AppTextStyles.navigationBadgeNumber.copyWith(
                        fontSize: 11,
                      ),
                    ),
                  ),
                );
              },
            )
          : null,
      onActionPressed: _openInbox,
    );
    final header = DecoratedBox(
      decoration: BoxDecoration(
        gradient: GradientOverlay.topGradient(context.scaffoldBackgroundColor),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          appBar,
          if (!landscape) ...[
            tabs(horizontalPadding: PrimaryHeaderGeometry.horizontalPadding),
            const SizedBox(height: PrimaryHeaderGeometry.tabsBottomSpacing),
          ],
        ],
      ),
    );
    return Scaffold(
      backgroundColor: context.scaffoldBackgroundColor,
      extendBodyBehindAppBar: true,
      appBar: _repository == null ? appBar : null,
      body: _repository == null
          ? EmptyChatState(message: l10n.recommendationsEmpty, showImage: false)
          : !hasAccount
          ? Column(
              children: [
                header,
                Expanded(
                  child: EmptyChatState(
                    message: l10n.feedEmpty,
                    showImage: false,
                  ),
                ),
              ],
            )
          : PageStorage(
              bucket: _storage,
              child: NavigationScrollToTopTarget(
                target: NavigationScrollTarget.recommendations,
                controller: _controllers[_selected]!,
                enabled: visible,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    SwipeTabView(
                      key: ValueKey(account.generation),
                      controller: _pages,
                      onSettled: _select,
                      children: [
                        for (final tab in FeedTab.values)
                          TickerMode(
                            enabled: tab == _selected && visible,
                            child: FeedTabView(
                              timeline: _timelines[tab]!,
                              controller: _controllers[tab]!,
                              headerExtent: _headerExtent,
                              onHeaderScroll: (pixels, delta) =>
                                  _updateHeader(tab, pixels, delta),
                              bottomPadding: navigationHeight + 84,
                              navigationHeight: navigationHeight,
                              visibleHeaderHeight: () =>
                                  _headerExtent *
                                  (1 - _headerHiddenFraction.value),
                              visible: tab == _selected && visible,
                              locationPending:
                                  tab == FeedTab.nearby &&
                                  _location != null &&
                                  _nearbyLocationPending,
                              updatingLocation:
                                  tab == FeedTab.nearby && _updatingLocation,
                              onUpdateLocation: _tracking == null
                                  ? null
                                  : _updateLocation,
                            ),
                          ),
                      ],
                    ),
                    _newPostsShortcut(visible),
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: ValueListenableBuilder<double>(
                        valueListenable: _headerHiddenFraction,
                        child: header,
                        builder: (context, hidden, child) => Offstage(
                          offstage: hidden == 1,
                          child: ClipRect(
                            child: Transform.translate(
                              offset: Offset(0, -hidden * _headerExtent),
                              child: child,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
      floatingActionButton: _repository == null
          ? null
          : Padding(
              padding: EdgeInsets.only(
                bottom: navigationHeight - media.padding.bottom,
                right: media.padding.right,
              ),
              child: FloatingActionButton(
                heroTag: null,
                tooltip: l10n.feedNewPost,
                shape: const CircleBorder(),
                backgroundColor: context.colorScheme.primary,
                foregroundColor: context.colorScheme.onSurface,
                onPressed: () => openFeedComposer(context),
                child: const Icon(Icons.add, size: 36),
              ),
            ),
    );
  }

  @override
  void dispose() {
    unawaited(_publicationChanges?.cancel());
    WidgetsBinding.instance.removeObserver(this);
    _accounts?.generationChanges.removeListener(_accountChanged);
    _inboxReads?.setBadgeVisible(false);
    _localFeedScope?.dispose();
    _cancelNearbyExpiry();
    _headerHiddenFraction.dispose();
    _pages.dispose();
    unawaited(_actionChanges?.cancel());
    _overdueNearbyPublication = null;
    unawaited(_nearbyPublicationSubscription?.cancel());
    for (final timeline in _timelines.values) {
      unawaited(timeline.close());
    }
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }
}
