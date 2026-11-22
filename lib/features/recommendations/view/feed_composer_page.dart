import 'dart:async';
import 'dart:io';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:uuid/uuid.dart';
import 'package:yap_chat/core/core.dart';
import 'package:yap_chat/features/auth/bloc/bloc.dart';
import 'package:yap_chat/features/recommendations/bloc/bloc.dart';
import 'package:yap_chat/repositories/repositories.dart';
import 'package:yap_chat/router/feed_post_route_navigation.dart';
import 'package:yap_chat/ui/ui.dart';

import 'feed_composer_text.dart';
import 'feed_post_card.dart';
import 'feed_post_controls.dart';
import 'feed_screen_header.dart';

@RoutePage()
class FeedComposerPage extends StatefulWidget {
  const FeedComposerPage({super.key, this.repost, this.edit});

  final FeedPost? repost, edit;

  @override
  State<FeedComposerPage> createState() => _FeedComposerPageState();
}

class _FeedComposerPageState extends State<FeedComposerPage>
    with WidgetsBindingObserver {
  final _text = FeedComposerTextController();
  final _focus = FocusNode();
  final _photoFeedback = PhotoReorderFeedback();
  final _photos = <FeedDraftPhoto>[];
  late final _accounts = context.read<AccountSessionController>();
  late final _account = _accounts.capture();
  late final _publisher = context.read<FeedPostPublisher>();
  late final _timeline = FeedCubit(
    tab: FeedTab.forYou,
    repository: context.read<IFeedRepository>(),
    account: _account,
    isCurrentAccount: _active,
    actions: context.read<FeedAccountScope?>()?.actionsFor(_account),
  );
  late final String _draftKey = FeedSubmission.draftKeyFor(
    editId: widget.edit?.id,
    originalId: widget.repost?.id,
  );
  Directory? _directory;
  FeedCoordinates? _point;
  DateTime? _pointAt;
  Timer? _autosave;
  var _pointRequest = 0;
  var _ready = false;
  var _revision = 0;
  var _savedRevision = 0;
  var _locationEnabled = false;
  var _locating = false;
  var _friendsOnly = false;
  var _picking = false;
  var _submitting = false;
  var _submitted = false;
  var _closing = false;
  var _leaveWithoutSaving = false;
  String? _lastText;
  List<FeedTextRange>? _lastStyles;
  List<FeedLinkRange>? _lastLinks;

  bool _active() => mounted && _accounts.isCurrent(_account);
  bool get _isEdit => widget.edit != null;
  bool get _canUsePhotos => !_isEdit && widget.repost == null;
  bool get _duplicate => switch (widget.repost) {
    final post? => _timeline.actions?.alreadyReposted(post) ?? post.reposted,
    null => false,
  };
  int get _length => _text.text.runes.length;
  bool get _canSubmit =>
      _ready &&
      !_submitting &&
      !_picking &&
      !_locating &&
      _length <= feedPostTextLimit &&
      (_text.text.trim().isNotEmpty ||
          _photos.isNotEmpty ||
          (widget.edit?.photos.isNotEmpty ?? false) ||
          (widget.repost != null && !_duplicate && !_locationEnabled));

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _accounts.generationChanges.addListener(_accountChanged);
    _text.addListener(_textChanged);
    unawaited(_restore());
  }

  Future<void> _restore() async {
    try {
      final draft = await _publisher.loadDraft(_account, _draftKey);
      final directory = await _publisher.directoryFor(_account);
      if (!mounted || !mounted || !_active()) return;
      _directory = directory;
      _photos.addAll(draft?.photos ?? const []);
      _friendsOnly = draft?.friendsOnly ?? false;
      _point = draft?.location;
      _pointAt = draft?.locationCapturedAt;
      _locationEnabled = draft?.locationRequested ?? false;
      final edit = widget.edit;
      _text.restore(
        draft?.text ?? edit?.text ?? '',
        draft?.formatting ?? edit?.formatting ?? const [],
        draft?.links ?? edit?.links ?? const [],
      );
      setState(() => _ready = true);
    } catch (_) {
      if (mounted && _active()) _notice(context.l10n.feedComposerFailed);
    }
  }

  void _accountChanged() {
    if (!mounted || !_active()) unawaited(_close(save: false));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      unawaited(_saveQuietly());
    }
  }

  void _textChanged() {
    if (_lastText == _text.text &&
        identical(_lastStyles, _text.styles) &&
        identical(_lastLinks, _text.links)) {
      return;
    }
    _lastText = _text.text;
    _lastStyles = _text.styles;
    _lastLinks = _text.links;
    if (_ready) _changed();
  }

  void _changed() {
    if (!mounted) return;
    setState(() => _revision++);
    _autosave?.cancel();
    _autosave = Timer(
      const Duration(milliseconds: 250),
      () => unawaited(_saveQuietly()),
    );
  }

  FeedSubmission _snapshot() => FeedSubmission(
    id: const Uuid().v4(),
    text: _text.text,
    language: Localizations.localeOf(context).languageCode == 'ru'
        ? 'ru'
        : 'en',
    formatting: List.unmodifiable(_text.styles),
    links: List.unmodifiable(_text.links),
    photos: List.unmodifiable(_photos),
    friendsOnly: _friendsOnly,
    location: _point,
    locationCapturedAt: _pointAt,
    locationRequested: _locationEnabled,
    originalId: widget.repost?.id,
    editId: widget.edit?.id,
    expectedVersion: widget.edit?.version,
  );

  Future<void> _saveDraft() async {
    _autosave?.cancel();
    final revision = _revision;
    if (revision == _savedRevision ||
        !_active() ||
        !_ready ||
        _submitting ||
        _submitted) {
      return;
    }
    final draft = _snapshot();
    if (draft.text.isEmpty &&
        draft.photos.isEmpty &&
        !draft.friendsOnly &&
        !draft.locationRequested &&
        !_isEdit) {
      await _publisher.discardDraft(_account, _draftKey);
    } else {
      await _publisher.saveDraft(_account, draft);
    }
    _savedRevision = revision;
  }

  Future<void> _saveQuietly() async {
    try {
      await _saveDraft();
    } catch (_) {
      if (mounted && _active()) _notice(context.l10n.feedComposerFailed);
    }
  }

  Future<void> _close({bool save = true}) async {
    if (_closing || !mounted || _submitting && save) return;
    _closing = true;
    try {
      if (save) await _saveDraft();
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted && _active()) _notice(context.l10n.feedComposerFailed);
      if (mounted) setState(() => _leaveWithoutSaving = true);
    } finally {
      _closing = false;
    }
  }

  Future<void> _pickPhotos() async {
    if (_picking || !_ready || _photos.length >= FeedPostPublisher.maxPhotos) {
      return;
    }
    setState(() => _picking = true);
    try {
      final paths = await MediaService.pickPhotosFromGallery(
        FeedPostPublisher.maxPhotos - _photos.length,
      );
      for (final path in paths) {
        if (!_active() || _photos.length >= FeedPostPublisher.maxPhotos) return;
        try {
          final photo = await _publisher.stagePhoto(_account, File(path));
          if (!mounted || !_active()) return;
          _photos.add(photo);
          _changed();
        } on FeedSubmissionRejected {
          if (mounted && _active()) {
            _notice(context.l10n.feedComposerPhotoInvalid);
          }
        }
      }
    } catch (_) {
      if (mounted && _active()) _notice(context.l10n.feedComposerPhotoInvalid);
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _toggleLocation(bool value) {
    _locationEnabled = value;
    if (!value) {
      _pointRequest++;
      _point = null;
      _pointAt = null;
      _locating = false;
      _changed();
    } else {
      _changed();
      unawaited(_captureLocation());
    }
  }

  Future<bool> _captureLocation() async {
    if (_locating) return false;
    final repository = context.read<ILocationRepository>();
    final request = ++_pointRequest;
    bool current() => _active() && request == _pointRequest && _locationEnabled;
    setState(() => _locating = true);
    try {
      final position = await repository.getCurrentPosition().timeout(
        const Duration(seconds: 20),
      );
      if (!mounted || !current()) return false;
      final timestamp = position.timestamp;
      final now = DateTime.now();
      if (timestamp.isAfter(now) ||
          now.difference(timestamp) > FeedSubmission.maximumLocationAge) {
        _notice(context.l10n.feedComposerLocationFailed);
        return false;
      }
      _point = (latitude: position.latitude, longitude: position.longitude);
      _pointAt = timestamp;
      _changed();
      return true;
    } on LocationServiceDisabledFailure {
      if (mounted && current()) {
        await showPermissionDeniedDialog(
          context,
          title: context.l10n.locationDisabled,
          content: context.l10n.locationEnableDescription,
          onOpenSettings: repository.openLocationSettings,
        );
      }
    } on LocationPermissionPermanentlyDeniedFailure {
      if (mounted && current()) {
        await showPermissionDeniedDialog(
          context,
          title: context.l10n.locationPermissionDenied,
          content: context.l10n.locationPermissionSettingsDescription,
          onOpenSettings: repository.openAppSettings,
        );
      }
    } on LocationPermissionDeniedFailure {
      if (mounted && current()) _notice(context.l10n.locationPermissionDenied);
    } catch (_) {
      if (mounted && current()) {
        _notice(context.l10n.feedComposerLocationFailed);
      }
    } finally {
      if (mounted && current()) setState(() => _locating = false);
    }
    return false;
  }

  Future<void> _submit() async {
    if (!_canSubmit) return;
    var snapshot = _snapshot();
    if (_locationEnabled && !snapshot.hasFreshLocation(DateTime.now())) {
      if (!await _captureLocation() || !mounted || !_active() || _closing) {
        return;
      }
      snapshot = _snapshot();
    }
    setState(() => _submitting = true);
    try {
      await _publisher.enqueue(_account, snapshot);
      _submitted = true;
      _autosave?.cancel();
      if (!mounted || !_active()) return;
      if (context.read<AppConnectionStatus?>()?.networkAvailability.value ==
          false) {
        showAppSnackBar(context, message: context.l10n.feedComposerQueued);
      }
      await _close(save: false);
    } on FeedSubmissionRejected catch (error) {
      if (mounted && _active()) {
        _notice(
          error.code == 'plain_repost_already_exists'
              ? context.l10n.feedComposerDuplicate
              : context.l10n.feedComposerFailed,
        );
      }
    } catch (_) {
      if (mounted && _active()) _notice(context.l10n.feedComposerFailed);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _notice(String message) =>
      showAppSnackBar(context, message: message, type: SnackBarType.error);

  Widget _toolbar(BuildContext context, EditableTextState state) {
    final l10n = context.l10n;
    final labels = {
      FeedTextStyle.bold: l10n.feedComposerBold,
      FeedTextStyle.italic: l10n.feedComposerItalic,
      FeedTextStyle.underline: l10n.feedComposerUnderline,
      FeedTextStyle.strikethrough: l10n.feedComposerStrike,
      FeedTextStyle.monospace: l10n.feedComposerMono,
    };
    final selected = _text.selectedCodePoints;
    final url = _text.linkAt(_text.selection.start);
    return buildAppTextSelectionToolbar(
      context,
      state,
      buttonItems: [
        ...state.contextMenuButtonItems,
        if (selected != null) ...[
          for (final entry in labels.entries)
            ContextMenuButtonItem(
              label: entry.value,
              onPressed: () {
                state.hideToolbar();
                if (!_text.toggle(entry.key)) {
                  _notice(l10n.feedComposerTooManyStyles);
                }
              },
            ),
          ContextMenuButtonItem(
            label: l10n.feedComposerLink,
            onPressed: () {
              state.hideToolbar();
              unawaited(_showLinkDialog(selected, url));
            },
          ),
        ],
        if (url != null)
          ContextMenuButtonItem(
            label: l10n.feedComposerOpenLink,
            onPressed: () {
              state.hideToolbar();
              unawaited(_openLink(url));
            },
          ),
      ],
    );
  }

  Future<void> _openLink(Uri link) async {
    _focus.unfocus();
    final opened = await openFeedAwareLink(
      context,
      link,
    ).catchError((Object _) => false);
    if (!opened && mounted && _active()) {
      _notice(context.l10n.feedActionFailed);
    }
  }

  Future<void> _showLinkDialog(
    ({int start, int end}) selected,
    Uri? current,
  ) async {
    final previous = _text.value;
    final result = await showDialog<({Uri? url})>(
      context: context,
      builder: (_) => _LinkDialog(current: current),
    );
    if (!mounted ||
        !_active() ||
        result == null ||
        _text.text != previous.text) {
      return;
    }
    _text.selection = previous.selection;
    if (!_text.setLink(result.url, selected)) {
      _notice(context.l10n.feedComposerTooManyStyles);
    }
    _focus.requestFocus();
  }

  void _openOriginal(String id) {
    _focus.unfocus();
    unawaited(openFeedPostRoute(context.router, id));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = context.colorScheme;
    final title = _isEdit ? l10n.feedComposerEdit : l10n.feedNewPost;
    final user = context.read<AuthBloc?>()?.state.profile;
    final original = widget.repost?.repostTarget;
    final source = widget.repost;
    final style =
        context.textTheme.bodyLarge?.merge(AppTextStyles.feedPostBody) ??
        AppTextStyles.feedPostBody;
    _text.linkColor = colors.primary;
    final insets = EdgeInsets.symmetric(
      horizontal: PrimaryHeaderGeometry.horizontalPadding,
    );
    return PopScope(
      canPop: _leaveWithoutSaving,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) unawaited(_close());
      },
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: insets,
                child: FeedScreenHeader(
                  title: title,
                  onBack: () => unawaited(_close(save: !_leaveWithoutSaving)),
                ),
              ),
              Expanded(
                child: ListView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.manual,
                  padding: const EdgeInsets.only(top: 10, bottom: 12),
                  children: [
                    Padding(
                      padding: insets,
                      child: Row(
                        children: [
                          FeedAuthorAvatar(
                            authorId: _account.userId,
                            timeline: _timeline,
                            size: 40,
                            heroEnabled: false,
                            avatarUrl: user?.avatarUrl,
                            avatarPath: user?.avatarStoragePath,
                            avatarImage: user?.avatarBytes == null
                                ? null
                                : MemoryImage(user!.avatarBytes!),
                            avatarRevision: user?.avatarUpdatedAt
                                ?.toIso8601String(),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: FeedPostAuthorName(
                              name: user?.displayName ?? user?.username,
                              onOpenProfile: null,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: insets,
                      child: TextField(
                        controller: _text,
                        focusNode: _focus,
                        enabled: _ready && !_submitting,
                        style: style,
                        minLines: 2,
                        maxLines: null,
                        keyboardType: TextInputType.multiline,
                        textCapitalization: TextCapitalization.none,
                        contextMenuBuilder: _toolbar,
                        onTap: () {
                          if (_text.selection.isCollapsed) {
                            final link = _text.linkAt(
                              _text.selection.baseOffset,
                            );
                            if (link != null) unawaited(_openLink(link));
                          }
                        },
                        decoration: InputDecoration(
                          border: InputBorder.none,
                          filled: false,
                          isDense: true,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          disabledBorder: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 12,
                          ),
                          hintText: l10n.feedComposerPrompt,
                          hintStyle: style.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: insets,
                      child: Row(
                        children: [
                          if (_canUsePhotos)
                            IconButton(
                              tooltip: l10n.feedComposerPhoto,
                              color: colors.outline,
                              onPressed:
                                  _ready &&
                                      !_picking &&
                                      !_submitting &&
                                      _photos.length <
                                          FeedPostPublisher.maxPhotos
                                  ? _pickPhotos
                                  : null,
                              icon: const Icon(
                                Icons.add_photo_alternate_rounded,
                                size: 27,
                              ),
                            ),
                          const Spacer(),
                          Text(
                            '$_length/$feedPostTextLimit',
                            style: context.textTheme.bodySmall?.copyWith(
                              color: _length > feedPostTextLimit
                                  ? colors.error
                                  : colors.outline,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_photos.isNotEmpty && _directory != null)
                      _photoStrip(insets),
                    if (source != null)
                      Padding(
                        padding: insets,
                        child: FeedQuotePreview(
                          post: original,
                          timeline: _timeline,
                          containingPost: source,
                          onOpenPost: _openOriginal,
                          enableActions: false,
                        ),
                      ),
                    if (_duplicate && _text.text.trim().isEmpty)
                      Padding(
                        padding: insets.add(const EdgeInsets.only(top: 12)),
                        child: Text(
                          l10n.feedComposerDuplicate,
                          style: context.textTheme.bodySmall?.copyWith(
                            color: colors.outline,
                          ),
                        ),
                      ),
                    if (!_isEdit) ...[
                      SettingsToggleRow(
                        icon: Icons.location_on_rounded,
                        title: l10n.feedComposerAttachLocation,
                        value: _locationEnabled,
                        onChanged: _ready && !_submitting
                            ? _toggleLocation
                            : null,
                      ),
                      if (_locating)
                        Padding(
                          padding: insets,
                          child: const LinearProgressIndicator(),
                        ),
                      SettingsToggleRow(
                        icon: Icons.people_rounded,
                        title: l10n.feedComposerFriendsOnly,
                        value: _friendsOnly,
                        onChanged: _ready && !_submitting
                            ? (value) {
                                _friendsOnly = value;
                                _changed();
                              }
                            : null,
                      ),
                    ],
                    Padding(
                      padding: insets.add(const EdgeInsets.only(top: 12)),
                      child: Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: FilledButton(
                          style: RetryPillButton.style(context),
                          onPressed: _canSubmit ? _submit : null,
                          child: Text(
                            _isEdit
                                ? l10n.feedComposerSave
                                : l10n.feedComposerPublish,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _photoStrip(EdgeInsets padding) => SizedBox(
    height: 128,
    child: ReorderableListView.builder(
      scrollDirection: Axis.horizontal,
      padding: padding,
      buildDefaultDragHandles: false,
      itemCount: _photos.length,
      onReorderStart: (_) => _photoFeedback.start(),
      onReorderEnd: (_) => _photoFeedback.finish(),
      onReorderItem: (oldIndex, newIndex) {
        if (_submitting) return;
        _photos.insert(newIndex, _photos.removeAt(oldIndex));
        _changed();
      },
      itemBuilder: (context, index) {
        final photo = _photos[index];
        return Padding(
          key: ValueKey(photo.id),
          padding: const EdgeInsetsDirectional.only(end: 10),
          child: Listener(
            onPointerMove: _photoFeedback.move,
            onPointerUp: (_) => _photoFeedback.finish(),
            onPointerCancel: (_) => _photoFeedback.finish(),
            child: ReorderableDelayedDragStartListener(
              index: index,
              enabled: !_submitting,
              child: SizedBox(
                width: 112,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: Image.file(
                          FeedPostPublisher.photoFile(_directory!, photo),
                          fit: BoxFit.cover,
                          cacheWidth: 360,
                          errorBuilder: (context, _, _) => const Center(
                            child: Icon(Icons.image_not_supported_outlined),
                          ),
                        ),
                      ),
                    ),
                    PositionedDirectional(
                      top: 3,
                      end: 3,
                      child: IconButton.filled(
                        tooltip: context.l10n.feedComposerRemovePhoto,
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: _submitting
                            ? null
                            : () {
                                _photos.remove(photo);
                                _changed();
                              },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    ),
  );

  @override
  void dispose() {
    _autosave?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _accounts.generationChanges.removeListener(_accountChanged);
    _text.dispose();
    _focus.dispose();
    unawaited(_timeline.close());
    super.dispose();
  }
}

class _LinkDialog extends StatefulWidget {
  const _LinkDialog({this.current});
  final Uri? current;

  @override
  State<_LinkDialog> createState() => _LinkDialogState();
}

class _LinkDialogState extends State<_LinkDialog> {
  late final _address = TextEditingController(text: widget.current?.toString());
  bool _invalid = false;

  void _save() {
    final address = parseFeedLink(_address.text);
    if (address == null) {
      setState(() => _invalid = true);
      return;
    }
    Navigator.pop(context, (url: address));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.l10n.feedComposerLink),
    backgroundColor: context.scaffoldBackgroundColor,
    content: TextField(
      controller: _address,
      autofocus: true,
      keyboardType: TextInputType.url,
      autocorrect: false,
      onSubmitted: (_) => _save(),
      contextMenuBuilder: buildAppTextSelectionToolbar,
      decoration: InputDecoration(
        filled: false,
        hintText: context.l10n.feedComposerLinkAddress,
        errorText: _invalid ? context.l10n.feedComposerBadLink : null,
      ),
    ),
    actions: [
      if (widget.current != null)
        TextButton(
          onPressed: () => Navigator.pop(context, (url: null as Uri?)),
          child: Text(context.l10n.feedComposerRemoveLink),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.l10n.cancel.toLowerCase()),
      ),
      TextButton(onPressed: _save, child: Text(context.l10n.feedComposerSave)),
    ],
  );

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }
}
