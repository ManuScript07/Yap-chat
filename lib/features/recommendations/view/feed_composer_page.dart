import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:uuid/uuid.dart';
import 'package:yap_chat/core/core.dart';
import 'package:yap_chat/features/auth/bloc/bloc.dart';
import 'package:yap_chat/features/chat/widgets/widgets.dart' show SizeReporter;
import 'package:yap_chat/features/recommendations/bloc/bloc.dart';
import 'package:yap_chat/repositories/repositories.dart';
import 'package:yap_chat/router/feed_post_route_navigation.dart';
import 'package:yap_chat/ui/ui.dart';

import 'feed_composer_text.dart';
import 'feed_photo_preview_layout.dart';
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
  final _photoRatios = <String, double?>{};
  ({FeedDraftPhoto photo, int index})? _outgoingPhoto;
  Timer? _photoRemoval;
  final _submitHeight = ValueNotifier<double>(48);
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
  StreamSubscription<AccountSessionSnapshot>? _queueChanges;
  StreamSubscription<FeedPostDelivery>? _deliveries;
  FeedPublicationJob? _pending;
  FeedPublicationJob? _retry;
  String? _operationId;
  FeedCoordinates? _point;
  DateTime? _pointAt;
  Timer? _autosave;
  var _pointRequest = 0;
  var _restoreRequest = 0;
  var _ready = false;
  var _revision = 0;
  var _savedRevision = 0;
  var _locationEnabled = false;
  var _locating = false;
  var _friendsOnly = false;
  var _picking = false;
  var _submitting = false;
  var _requestingCancellation = false;
  var _published = false;
  var _closing = false;
  var _leaveWithoutSaving = false;
  String? _lastText;
  List<FeedTextRange>? _lastStyles;
  List<FeedLinkRange>? _lastLinks;

  bool _active() => mounted && _accounts.isCurrent(_account);
  bool get _isEdit => widget.edit != null;
  bool get _locked =>
      _published ||
      _submitting ||
      _operationId != null ||
      _pending != null ||
      _retry != null;
  bool get _canUsePhotos => !_isEdit && widget.repost == null;
  bool get _duplicate => switch (widget.repost) {
    final post? => _timeline.actions?.alreadyReposted(post) ?? post.reposted,
    null => false,
  };
  int get _length => _text.text.runes.length;
  bool get _canSubmit =>
      _ready &&
      !_locked &&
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
    _queueChanges = _publisher.queueChanges.listen((account) {
      if (_active() && account.generation == _account.generation) {
        unawaited(_restore());
      }
    });
    _deliveries = _publisher.deliveries.listen(_onDelivery);
    unawaited(_restore());
  }

  void _onDelivery(FeedPostDelivery delivery) {
    final id = delivery.operationId;
    if (!_active() ||
        !_accounts.isCurrent(delivery.account) ||
        _published ||
        (id != _operationId &&
            id != _pending?.operationId &&
            id != _retry?.operationId)) {
      return;
    }
    _operationId = null;
    if (delivery.post == null) {
      unawaited(_restore(submitted: true));
      return;
    }
    _autosave?.cancel();
    setState(() => _published = true);
  }

  Future<void> _restore({bool submitted = false}) async {
    if (_published || _closing) return;
    final request = ++_restoreRequest;
    bool current() =>
        _active() && !_closing && !_published && request == _restoreRequest;
    try {
      final directory = _directory ?? await _publisher.directoryFor(_account);
      final state = await _publisher.loadComposer(_account, _draftKey);
      if (!current()) return;
      final pending = state.pending;
      final retry = pending == null ? state.retry : null;
      final previousJob = _pending ?? _retry;
      final currentJob = pending ?? retry;
      if (_ready &&
          (!submitted || currentJob != null) &&
          previousJob?.operationId == currentJob?.operationId &&
          previousJob?.submission.id == currentJob?.submission.id) {
        if (previousJob?.phase != currentJob?.phase ||
            (_retry != null) != (retry != null)) {
          setState(() {
            _pending = pending;
            _retry = retry;
          });
        }
        if (currentJob != null && currentJob.operationId == _operationId) {
          _operationId = null;
        }
        return;
      }
      if (!_locked && (pending != null || retry != null)) {
        await _saveDraft();
        if (!current()) return;
      }
      final draft = pending?.submission ?? retry?.submission ?? state.draft;
      final photos = draft?.photos ?? const <FeedDraftPhoto>[];
      final missingRatios = photos.where(
        (photo) => !_photoRatios.containsKey(photo.id),
      );
      final ratios = <String, double?>{
        for (final photo in photos) photo.id: _photoRatios[photo.id],
      };
      if (missingRatios.isNotEmpty) {
        final loaded = await Future.wait([
          for (final photo in missingRatios)
            _readPhotoRatio(
              directory,
              photo,
            ).then((ratio) => MapEntry(photo.id, ratio)),
        ]);
        if (!current()) return;
        ratios.addEntries(loaded);
      }
      _autosave?.cancel();
      _focus.unfocus();
      _pointRequest++;
      _locating = false;
      _ready = false;
      _directory = directory;
      _pending = pending;
      _retry = retry;
      if (currentJob != null && currentJob.operationId == _operationId) {
        _operationId = null;
      }
      _photoRemoval?.cancel();
      _outgoingPhoto = null;
      _photos
        ..clear()
        ..addAll(photos);
      _photoRatios
        ..clear()
        ..addAll(ratios);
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
      _savedRevision = _revision;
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
    location: _locationEnabled ? _point : null,
    locationCapturedAt: _locationEnabled ? _pointAt : null,
    locationRequested: _locationEnabled,
    originalId: widget.repost?.id,
    editId: widget.edit?.id,
    expectedVersion: widget.edit?.version,
  );

  Future<void> _saveDraft() async {
    _autosave?.cancel();
    final revision = _revision;
    if (revision == _savedRevision || !_active() || !_ready || _locked) {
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
    if (_closing) return;
    try {
      await _saveDraft();
    } catch (_) {
      if (mounted && _active()) _notice(context.l10n.feedComposerFailed);
    }
  }

  Future<void> _close({bool save = true}) async {
    if (_closing ||
        !mounted ||
        (_submitting && save) ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    _closing = true;
    var popped = false;
    try {
      if (save) await _saveDraft();
      if (mounted && ModalRoute.of(context)?.isCurrent != false) {
        Navigator.of(context).pop();
        popped = true;
      }
    } catch (_) {
      if (mounted && _active()) _notice(context.l10n.feedComposerFailed);
      if (mounted) setState(() => _leaveWithoutSaving = true);
    } finally {
      if (!popped) _closing = false;
    }
  }

  Future<void> _pickPhotos() async {
    if (_picking ||
        _outgoingPhoto != null ||
        !_ready ||
        _locked ||
        _photos.length >= FeedPostPublisher.maxPhotos) {
      return;
    }
    setState(() => _picking = true);
    try {
      final paths = await MediaService.pickPhotosFromGallery(
        FeedPostPublisher.maxPhotos - _photos.length,
      );
      for (final path in paths) {
        if (!_active() ||
            _locked ||
            _photos.length >= FeedPostPublisher.maxPhotos) {
          return;
        }
        try {
          final photo = await _publisher.stagePhoto(_account, File(path));
          if (!_active() || _locked || _closing) return;
          final ratio = await _readPhotoRatio(_directory!, photo);
          if (!_active() || _locked || _closing) return;
          _photoRatios[photo.id] = ratio;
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

  void _removePhoto(FeedDraftPhoto photo) {
    if (_locked || _outgoingPhoto != null) return;
    final index = _photos.indexOf(photo);
    if (index < 0) return;
    _outgoingPhoto = (photo: _photos.removeAt(index), index: index);
    _changed();
    _photoRemoval = Timer(AnimatedPhotoStripTile.duration, () {
      if (!mounted) return;
      setState(() {
        _outgoingPhoto = null;
        _photoRatios.remove(photo.id);
      });
    });
  }

  static Future<double?> _readPhotoRatio(
    Directory directory,
    FeedDraftPhoto photo,
  ) async {
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    try {
      final file = FeedPostPublisher.photoFile(directory, photo);
      buffer = await ui.ImmutableBuffer.fromFilePath(file.path);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      return descriptor.width / descriptor.height;
    } catch (_) {
      return null;
    } finally {
      descriptor?.dispose();
      buffer?.dispose();
    }
  }

  void _toggleLocation(bool value) {
    if (_locked || _closing || _locationEnabled == value) return;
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
    bool current() =>
        _active() &&
        !_closing &&
        !_locked &&
        request == _pointRequest &&
        _locationEnabled;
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
      if (!await _captureLocation() || !_active() || _closing || _locked) {
        return;
      }
      snapshot = _snapshot();
    }
    await _queue(snapshot.id, () => _publisher.enqueue(_account, snapshot));
  }

  Future<void> _queue(
    String operationId,
    Future<void> Function() enqueue,
  ) async {
    _autosave?.cancel();
    setState(() {
      _submitting = true;
      _operationId = operationId;
    });
    try {
      await enqueue();
      if (_active()) await _restore(submitted: true);
    } on FeedSubmissionRejected catch (error) {
      _operationId = null;
      if (mounted && _active()) {
        if (error.code == 'queue_busy') {
          setState(() => _submitting = false);
          await _restore();
          return;
        }
        _notice(
          error.code == 'plain_repost_already_exists'
              ? context.l10n.feedComposerDuplicate
              : context.l10n.feedComposerFailed,
        );
      }
    } catch (_) {
      _operationId = null;
      if (mounted && _active()) _notice(context.l10n.feedComposerFailed);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _cancelPublication(FeedPublicationJob job) async {
    if (_requestingCancellation || !_active() || _published) return;
    setState(() => _requestingCancellation = true);
    try {
      final l10n = context.l10n;
      final confirmed = await showConfirmationDialog(
        context,
        title: l10n.feedComposerCancelTitle,
        content: l10n.feedComposerCancelPrompt,
        confirmLabel: l10n.feedComposerCancelConfirm,
        cancelLabel: l10n.feedComposerCancelDecline,
        scrollable: true,
      );
      if (confirmed != true || !_active() || _published) return;
      final current = _pending ?? _retry;
      if (current == null ||
          current.operationId != job.operationId ||
          current.cancelling) {
        return;
      }
      await _publisher.requestCancellation(_account, job.operationId);
      if (_active()) await _restore();
    } catch (_) {
      if (mounted && _active()) _notice(context.l10n.feedComposerCancelFailed);
    } finally {
      if (_active()) setState(() => _requestingCancellation = false);
    }
  }

  void _notice(String message) =>
      showAppSnackBar(context, message: message, type: SnackBarType.error);

  Widget _toolbar(BuildContext context, EditableTextState state) {
    final l10n = context.l10n;
    final formats = {
      FeedTextStyle.bold: (l10n.feedComposerBold, SelectionMenuLabelStyle.bold),
      FeedTextStyle.italic: (
        l10n.feedComposerItalic,
        SelectionMenuLabelStyle.italic,
      ),
      FeedTextStyle.underline: (
        l10n.feedComposerUnderline,
        SelectionMenuLabelStyle.underline,
      ),
      FeedTextStyle.strikethrough: (
        l10n.feedComposerStrike,
        SelectionMenuLabelStyle.strikethrough,
      ),
      FeedTextStyle.monospace: (
        l10n.feedComposerMono,
        SelectionMenuLabelStyle.monospace,
      ),
    };
    final selected = _text.selectedCodePoints;
    final savedLink = _text.explicitLinkAtSelection;
    final linkRange =
        selected ??
        (savedLink == null
            ? null
            : (start: savedLink.start, end: savedLink.end));
    final url = _text.linkAt(_text.selection.start);
    return buildAppTextSelectionToolbar(
      context,
      state,
      actions: [
        if (linkRange != null)
          ContextMenuButtonItem(
            label: l10n.feedComposerLink,
            onPressed: () {
              state.hideToolbar();
              unawaited(
                _showLinkDialog(linkRange, url, removable: savedLink != null),
              );
            },
          ),
        if (url != null)
          ContextMenuButtonItem(
            label: l10n.feedComposerOpenLink,
            onPressed: () {
              state.hideToolbar();
              unawaited(_openLink(url));
            },
          ),
        if (selected != null)
          for (final entry in formats.entries)
            StyledSelectionMenuItem(
              label: entry.value.$1,
              labelStyle: entry.value.$2,
              onPressed: () {
                state.hideToolbar();
                if (!_text.toggle(entry.key)) {
                  _notice(l10n.feedComposerTooManyStyles);
                }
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
    Uri? current, {
    required bool removable,
  }) async {
    final previous = _text.value;
    final result = await showDialog<({Uri? url})>(
      context: context,
      builder: (_) => _LinkDialog(current: current, removable: removable),
    );
    if (!mounted || !_active() || _locked || _text.text != previous.text) {
      return;
    }
    _text.selection = previous.selection;
    if (result != null && !_text.setLink(result.url, selected)) {
      _notice(context.l10n.feedComposerTooManyStyles);
    }
    _focus.requestFocus();
  }

  void _openOriginal(String id) {
    _focus.unfocus();
    unawaited(openFeedPostRoute(context.router, id));
  }

  static double _bottomInsetOf(BuildContext context) => math.max(
    MediaQuery.viewPaddingOf(context).bottom,
    MediaQuery.viewInsetsOf(context).bottom,
  );

  @override
  Widget build(BuildContext context) {
    if (_published && ModalRoute.isCurrentOf(context) != false) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_close(save: false));
      });
    }
    final l10n = context.l10n;
    final colors = context.colorScheme;
    final title = _isEdit ? l10n.feedComposerEdit : l10n.feedNewPost;
    final user = context.read<AuthBloc?>()?.state.profile;
    final queued = (_pending ?? _retry)?.submission;
    final source = queued == null || queued.originalId == widget.repost?.id
        ? widget.repost
        : null;
    final original = source?.repostTarget;
    final style =
        context.textTheme.bodyLarge?.merge(AppTextStyles.feedPostBody) ??
        AppTextStyles.feedPostBody;
    _text.linkColor = colors.primary;
    final safe = MediaQuery.paddingOf(context);
    final headerExtent = FeedScreenHeader.extentOf(context);
    const gutter = PrimaryHeaderGeometry.horizontalPadding;
    const insets = EdgeInsets.symmetric(horizontal: gutter);
    const bottomGap = 12.0;
    final overLimit = _length > feedPostTextLimit;
    return PopScope(
      canPop: _leaveWithoutSaving,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) unawaited(_close());
      },
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        body: Stack(
          fit: StackFit.expand,
          children: [
            SafeArea(
              top: false,
              bottom: false,
              child: ListView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.manual,
                padding: EdgeInsets.only(top: headerExtent + 10),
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
                    child: ValueListenableBuilder<double>(
                      valueListenable: _submitHeight,
                      builder: (context, submitHeight, _) => TextField(
                        controller: _text,
                        focusNode: _focus,
                        enabled: _ready && !_locked,
                        style: style,
                        minLines: 2,
                        maxLines: null,
                        keyboardType: TextInputType.multiline,
                        scrollPadding: EdgeInsets.only(
                          top: headerExtent + 12,
                          bottom:
                              _bottomInsetOf(context) +
                              submitHeight +
                              bottomGap * 2,
                        ),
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
                  ),
                  Padding(
                    padding: insets,
                    child: Row(
                      children: [
                        if (_canUsePhotos)
                          IconButton(
                            tooltip: l10n.feedComposerPhoto,
                            style: IconButton.styleFrom(
                              foregroundColor: colors.outline,
                              padding: EdgeInsets.zero,
                              minimumSize: const Size.square(48),
                              alignment: AlignmentDirectional.centerStart,
                            ),
                            onPressed:
                                _ready &&
                                    !_picking &&
                                    !_locked &&
                                    _outgoingPhoto == null &&
                                    _photos.length < FeedPostPublisher.maxPhotos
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
                            color: overLimit
                                ? AppColors.inputError
                                : colors.outline,
                            fontWeight: overLimit ? FontWeight.w700 : null,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if ((_photos.isNotEmpty || _outgoingPhoto != null) &&
                      _directory != null)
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
                  if (!_locked && _duplicate && _text.text.trim().isEmpty)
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
                      key: const ValueKey('feedLocation'),
                      icon: Icons.location_on_rounded,
                      horizontalPadding: gutter,
                      // Material glyphs have different side bearings at the
                      // same row inset. Align their ink with the photo icon.
                      leadingIconOffset: -2,
                      switchPadding: EdgeInsets.zero,
                      title: l10n.feedComposerAttachLocation,
                      value: _locationEnabled,
                      onChanged: _ready && !_locked ? _toggleLocation : null,
                    ),
                    Padding(
                      padding: insets,
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 180),
                        transitionBuilder: (child, animation) => SizeTransition(
                          sizeFactor: animation,
                          child: FadeTransition(
                            opacity: animation,
                            child: child,
                          ),
                        ),
                        child: _locating
                            ? const LinearProgressIndicator()
                            : const SizedBox.shrink(),
                      ),
                    ),
                    SettingsToggleRow(
                      key: const ValueKey('feedAudience'),
                      icon: Icons.people_rounded,
                      horizontalPadding: gutter,
                      leadingIconOffset: 2,
                      switchPadding: EdgeInsets.zero,
                      title: l10n.feedComposerFriendsOnly,
                      value: _friendsOnly,
                      onChanged: _ready && !_locked
                          ? (value) {
                              if (_locked ||
                                  _closing ||
                                  _friendsOnly == value) {
                                return;
                              }
                              _friendsOnly = value;
                              _changed();
                            }
                          : null,
                    ),
                  ],
                  ValueListenableBuilder<double>(
                    valueListenable: _submitHeight,
                    builder: (context, height, _) => SizedBox(
                      height: _bottomInsetOf(context) + height + bottomGap * 2,
                    ),
                  ),
                ],
              ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: FeedScreenHeader(
                title: title,
                onBack: () => unawaited(_close(save: !_leaveWithoutSaving)),
              ),
            ),
            Builder(
              builder: (context) => Positioned(
                left: safe.left + gutter,
                right: safe.right + gutter,
                bottom: _bottomInsetOf(context) + bottomGap,
                child: SizeReporter(
                  onSizeChanged: (size) {
                    if (mounted) _submitHeight.value = size.height;
                  },
                  child: _publicationControls(context),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _publicationControls(BuildContext context) {
    final job = _pending ?? _retry;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);
    final canCancel =
        job != null &&
        !_published &&
        !_submitting &&
        !job.cancelling &&
        !job.submission.isEditable;
    final buttons = [
      if (canCancel) _publicationCancelButton(context, job, duration),
      if (!canCancel || _retry != null) _submitButton(context, duration),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: buttons.length == 1
              ? buttons.single
              : Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: buttons,
                ),
        ),
        ComposerReplyTransition(
          fadeOutInPlace: true,
          child: job != null && !_published
              ? _publicationStatus(context, job, duration)
              : null,
        ),
      ],
    );
  }

  bool get _publicationInProgress => switch (_pending?.phase) {
    FeedPublicationPhase.queued ||
    FeedPublicationPhase.uploading ||
    FeedPublicationPhase.processing ||
    FeedPublicationPhase.sending ||
    FeedPublicationPhase.cancelling => true,
    _ => false,
  };

  Widget _publicationSpinner(BuildContext context) => SizedBox.square(
    dimension: 16,
    child: CircularProgressIndicator(
      strokeWidth: 2.5,
      color: context.colorScheme.onSurfaceVariant,
      semanticsLabel: context.l10n.feedComposerQueued,
    ),
  );

  Widget _publicationCancelButton(
    BuildContext context,
    FeedPublicationJob job,
    Duration duration,
  ) {
    final colors = context.colorScheme;
    return FilledButton(
      style: RetryPillButton.style(context).copyWith(
        backgroundColor: WidgetStatePropertyAll(
          colors.onSurface.withValues(alpha: .12),
        ),
        foregroundColor: WidgetStatePropertyAll(colors.onSurfaceVariant),
      ),
      onPressed: _requestingCancellation ? null : () => _cancelPublication(job),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedSize(
            duration: duration,
            child: _publicationInProgress
                ? Padding(
                    padding: const EdgeInsetsDirectional.only(end: 8),
                    child: _publicationSpinner(context),
                  )
                : const SizedBox.shrink(),
          ),
          Flexible(child: Text(context.l10n.feedComposerCancelAction)),
        ],
      ),
    );
  }

  Widget _submitButton(BuildContext context, Duration duration) {
    final l10n = context.l10n;
    final retry = _retry;
    final busy =
        _published ||
        _submitting ||
        _operationId != null ||
        _pending != null ||
        _requestingCancellation;
    final showProgress =
        !_published &&
        (_submitting || _operationId != null || _publicationInProgress);
    final label = retry == null
        ? (_isEdit ? l10n.feedComposerSave : l10n.feedComposerPublish)
        : (retry.cancelling
              ? l10n.feedComposerRetryCancellation
              : l10n.feedRetry);
    return FilledButton(
      style: RetryPillButton.style(context)
          .copyWith(animationDuration: Duration.zero),
      onPressed: busy
          ? null
          : retry != null
          ? () => _queue(
              retry.operationId,
              () => _publisher.retry(_account, retry.submission.id),
            )
          : _canSubmit
          ? _submit
          : null,
      child: Stack(
        alignment: Alignment.center,
        children: [
          AnimatedOpacity(
            opacity: showProgress ? 0 : 1,
            duration: duration,
            child: ExcludeSemantics(
              excluding: showProgress,
              child: Text(label),
            ),
          ),
          Positioned.fill(
            child: AnimatedSwitcher(
              duration: duration,
              child: showProgress
                  ? Center(child: _publicationSpinner(context))
                  : const SizedBox.shrink(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _publicationStatus(
    BuildContext context,
    FeedPublicationJob job,
    Duration duration,
  ) {
    final l10n = context.l10n;
    String label(FeedPublicationPhase phase) => switch (phase) {
      FeedPublicationPhase.queued => l10n.feedComposerQueued,
      FeedPublicationPhase.offline => l10n.feedComposerWaitingForNetwork,
      FeedPublicationPhase.uploading => l10n.feedComposerUploadingPhotos,
      FeedPublicationPhase.processing => l10n.feedComposerProcessingPhotos,
      FeedPublicationPhase.sending => l10n.feedComposerSending,
      FeedPublicationPhase.backingOff => l10n.feedComposerWaitingToRetry,
      FeedPublicationPhase.paused => l10n.feedComposerSendingPaused,
      FeedPublicationPhase.cancelling => l10n.feedComposerCancelling,
      FeedPublicationPhase.cancellationOffline =>
        l10n.feedComposerCancelWaitingForNetwork,
      FeedPublicationPhase.cancellationBackoff =>
        l10n.feedComposerCancelWaitingToRetry,
      FeedPublicationPhase.cancellationPaused => l10n.feedComposerCancelFailed,
    };
    final status = label(job.phase);
    final statusStyle = context.textTheme.bodyMedium;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Semantics(
        label: status,
        liveRegion: true,
        child: ExcludeSemantics(
          child: Stack(
            alignment: AlignmentDirectional.bottomEnd,
            children: [
              // Reserve enough space for wrapping at the current text scale.
              SizedBox(
                width: double.infinity,
                child: IndexedStack(
                  index: null,
                  sizing: StackFit.passthrough,
                  children: [
                    for (final phase in FeedPublicationPhase.values)
                      Text(label(phase), style: statusStyle),
                  ],
                ),
              ),
              Positioned.fill(
                child: AnimatedStatusSwitcher(
                  alignment: AlignmentDirectional.bottomEnd,
                  duration: duration,
                  scaleTransition: false,
                  child: Text(
                    status,
                    key: ValueKey(job.phase),
                    textAlign: TextAlign.end,
                    style: statusStyle,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _photoStrip(EdgeInsets padding) => LayoutBuilder(
    builder: (context, constraints) {
      final photos = List.of(_photos);
      final outgoing = _outgoingPhoto;
      if (outgoing != null) photos.insert(outgoing.index, outgoing.photo);
      final media = MediaQuery.of(context);
      final layout = FeedPhotoPreviewLayout(
        media: media,
        contentWidth: constraints.maxWidth - padding.horizontal,
        aspectRatios: photos.map((photo) => _photoRatios[photo.id]),
      );
      return TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: _photos.isEmpty ? 0 : layout.height),
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeInOut,
        builder: (_, height, child) => SizedBox(height: height, child: child),
        child: ReorderableListView.builder(
          scrollDirection: Axis.horizontal,
          padding: padding,
          buildDefaultDragHandles: false,
          autoScrollerVelocityScalar: 70,
          proxyDecorator: photoReorderProxy,
          itemCount: photos.length,
          onReorderStart: (_) => _photoFeedback.start(),
          onReorderEnd: (_) => _photoFeedback.finish(),
          onReorderItem: (oldIndex, newIndex) {
            if (_locked || _outgoingPhoto != null) return;
            _photos.insert(newIndex, _photos.removeAt(oldIndex));
            _changed();
          },
          itemBuilder: (context, index) {
            final photo = photos[index];
            final width = layout.widths[index];
            // Fit into a square decode budget without stretching portrait photos.
            final decodeSize = layout.decodeSizeAt(index);
            final gap = index == photos.length - 1 ? 0.0 : feedPhotoPreviewGap;
            return AnimatedPhotoStripTile(
              key: ValueKey(photo.id),
              extent: width + gap,
              removing: photo.id == outgoing?.photo.id,
              child: Padding(
                padding: EdgeInsetsDirectional.only(end: gap),
                child: PhotoReorderHandle(
                  index: index,
                  feedback: _photoFeedback,
                  enabled: !_locked && outgoing == null,
                  child: SizedBox(
                    width: width,
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(
                              feedPhotoPreviewRadius,
                            ),
                            child: Image(
                              image: ResizeImage(
                                FileImage(
                                  FeedPostPublisher.photoFile(
                                    _directory!,
                                    photo,
                                  ),
                                ),
                                width: decodeSize,
                                height: decodeSize,
                                policy: ResizeImagePolicy.fit,
                              ),
                              fit: BoxFit.cover,
                              gaplessPlayback: true,
                              errorBuilder: (context, _, _) => const Center(
                                child: Icon(Icons.image_not_supported_outlined),
                              ),
                            ),
                          ),
                        ),
                        PositionedDirectional(
                          top: 0,
                          end: 0,
                          child: PhotoRemoveButton(
                            tooltip: context.l10n.feedComposerRemovePhoto,
                            onPressed: _locked || outgoing != null
                                ? null
                                : () => _removePhoto(photo),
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
    },
  );

  @override
  void dispose() {
    _autosave?.cancel();
    _photoRemoval?.cancel();
    unawaited(_queueChanges?.cancel());
    unawaited(_deliveries?.cancel());
    WidgetsBinding.instance.removeObserver(this);
    _accounts.generationChanges.removeListener(_accountChanged);
    _text.dispose();
    _focus.dispose();
    _submitHeight.dispose();
    unawaited(_timeline.close());
    super.dispose();
  }
}

class _LinkDialog extends StatefulWidget {
  const _LinkDialog({this.current, required this.removable});
  final Uri? current;
  final bool removable;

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
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AppActionDialog(
      title: l10n.feedComposerLink,
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          OnboardingTextField(
            controller: _address,
            label: l10n.feedComposerLinkAddress,
            hint: 'https://',
            maxLength: feedLinkLengthLimit,
            maxLines: 1,
            tooLongText: l10n.feedComposerBadLink,
            errorText: _invalid ? l10n.feedComposerBadLink : null,
            autofocus: true,
            showCounter: false,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.done,
            autocorrect: false,
            onSubmitted: (_) => _save(),
            onChanged: (_) {
              if (_invalid) setState(() => _invalid = false);
            },
          ),
          if (widget.removable)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: () => Navigator.pop(context, (url: null as Uri?)),
                child: Text(l10n.feedComposerRemoveLink),
              ),
            ),
        ],
      ),
      confirmLabel: l10n.feedComposerSave,
      cancelLabel: l10n.cancel.toLowerCase(),
      onConfirm: _save,
      onCancel: () => Navigator.pop(context),
    );
  }

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }
}
