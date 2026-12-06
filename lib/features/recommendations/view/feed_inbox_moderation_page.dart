import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:yap_chat/core/core.dart';
import 'package:yap_chat/features/recommendations/bloc/bloc.dart';
import 'package:yap_chat/repositories/feed/feed.dart';
import 'package:yap_chat/ui/ui.dart';

import 'feed_moderation_photos.dart';
import 'feed_pagination_retry.dart';
import 'feed_post_body.dart';
import 'feed_post_controls.dart';
import 'feed_screen_header.dart';

@RoutePage()
class FeedInboxModerationScreen extends StatelessWidget {
  const FeedInboxModerationScreen({super.key, this.notice, this.account});

  final FeedInboxItem? notice;
  final AccountSessionSnapshot? account;

  @override
  Widget build(BuildContext context) {
    final item = notice;
    final decisionId = item?.decisionId;
    final openingAccount = account;
    final accounts = context.read<AccountSessionController?>();
    if (item == null ||
        decisionId == null ||
        openingAccount == null ||
        accounts == null) {
      return const _ModerationPage();
    }
    return ValueListenableBuilder(
      valueListenable: accounts.generationChanges,
      builder: (context, _, _) {
        if (!accounts.isCurrent(openingAccount)) return const _ModerationPage();
        final scope = context.read<FeedAccountScope?>();
        final inbox = scope?.inboxFor(openingAccount);
        if (inbox == null || !inbox.active) return const _ModerationPage();
        return BlocProvider(
          create: (_) =>
              FeedInboxModerationCubit(inbox: inbox, decisionId: decisionId)
                ..load(),
          child: _ModerationPage(notice: item, inbox: inbox),
        );
      },
    );
  }
}

class _ModerationPage extends StatelessWidget {
  const _ModerationPage({this.notice, this.inbox});

  final FeedInboxItem? notice;
  final FeedInboxCubit? inbox;

  @override
  Widget build(BuildContext context) {
    final item = notice;
    final source = inbox;
    final safe = MediaQuery.paddingOf(context);
    const gutter = PrimaryHeaderGeometry.horizontalPadding;
    final insets = EdgeInsets.only(
      left: safe.left + gutter,
      right: safe.right + gutter,
    );
    if (item == null || source == null) {
      return _screen(context, null, _unavailable(context, insets));
    }
    return BlocBuilder<FeedInboxModerationCubit, FeedModerationDetailsState>(
      builder: (context, state) =>
          _screen(context, state.details, switch (state.status) {
            FeedModerationDetailsStatus.loading => const _OpeningProgress(),
            FeedModerationDetailsStatus.ready => _Details(
              details: state.details!,
              inbox: source,
              verified: state.verified,
              insets: insets,
            ),
            FeedModerationDetailsStatus.unavailable => _unavailable(
              context,
              insets,
            ),
            FeedModerationDetailsStatus.failed ||
            FeedModerationDetailsStatus.retrying => Padding(
              padding: insets,
              child: _RetryDetails(
                notice: item,
                retrying: state.status == FeedModerationDetailsStatus.retrying,
              ),
            ),
          }),
    );
  }

  Widget _screen(
    BuildContext context,
    FeedInboxModerationDetails? details,
    Widget content,
  ) {
    final safe = MediaQuery.paddingOf(context);
    final l10n = context.l10n;
    final material = details?.material;
    final comment = material == null
        ? notice?.kind == FeedInboxKind.commentModerated
        : material == FeedModerationMaterial.comment;
    final title = switch (details?.state) {
      FeedModerationState.hidden =>
        comment
            ? l10n.feedModerationHiddenCommentTitle
            : l10n.feedModerationHiddenPostTitle,
      FeedModerationState.removed =>
        comment
            ? l10n.feedModerationRemovedCommentTitle
            : l10n.feedModerationRemovedPostTitle,
      _ => switch (notice?.kind) {
        FeedInboxKind.commentModerated => l10n.feedModerationComment,
        FeedInboxKind.postModerated => l10n.feedModerationPost,
        _ => l10n.feedModerationTitle,
      },
    };
    return Scaffold(
      key: const ValueKey('feed-moderation-screen'),
      body: Stack(
        fit: StackFit.expand,
        children: [
          ListView(
            padding: EdgeInsets.fromLTRB(
              0,
              FeedScreenHeader.extentOf(context),
              0,
              safe.bottom + 16,
            ),
            children: [content],
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: FeedScreenHeader(
              title: title,
              fitTitleOnOneLine: comment,
              onBack: () => context.router.maybePop(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _unavailable(BuildContext context, EdgeInsets insets) => Padding(
    padding: insets,
    child: Text(
      context.l10n.feedModerationUnavailable,
      style: _bodyStyle(context),
    ),
  );
}

class _OpeningProgress extends StatefulWidget {
  const _OpeningProgress();

  @override
  State<_OpeningProgress> createState() => _OpeningProgressState();
}

class _OpeningProgressState extends State<_OpeningProgress> {
  late final Timer _delay;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    _delay = Timer(const Duration(milliseconds: 250), () {
      setState(() => _visible = true);
    });
  }

  @override
  void dispose() {
    _delay.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 20),
    child: Center(
      child: SizedBox.square(
        dimension: feedPaginationIndicatorSize,
        child: AnimatedOpacity(
          opacity: _visible ? 1 : 0,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 140),
          child: _visible ? feedPaginationIndicator() : null,
        ),
      ),
    ),
  );
}

class _RetryDetails extends StatelessWidget {
  const _RetryDetails({required this.notice, required this.retrying});

  final FeedInboxItem notice;
  final bool retrying;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        notice.kind == FeedInboxKind.postModerated
            ? context.l10n.feedInboxPostModerated
            : context.l10n.feedInboxCommentModerated,
        style: _bodyStyle(context),
      ),
      Text(_date(context, notice.occurredAt), style: _metadataStyle(context)),
      const SizedBox(height: 8),
      Text(context.l10n.feedModerationFailed, style: _bodyStyle(context)),
      const SizedBox(height: 8),
      Align(
        child: FeedPaginationRetry(
          label: context.l10n.feedRetry,
          retrying: retrying,
          onPressed: () => context.read<FeedInboxModerationCubit>().load(
            minimumFeedback: PullRefresh.minimumFeedbackDuration,
          ),
        ),
      ),
    ],
  );
}

class _Details extends StatelessWidget {
  const _Details({
    required this.details,
    required this.inbox,
    required this.verified,
    required this.insets,
  });

  final FeedInboxModerationDetails details;
  final FeedInboxCubit inbox;
  final bool verified;
  final EdgeInsets insets;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final material = switch (details.material) {
      FeedModerationMaterial.post => l10n.feedModerationPost,
      FeedModerationMaterial.comment => l10n.feedModerationComment,
      FeedModerationMaterial.repost => l10n.feedModerationRepost,
      FeedModerationMaterial.quote => l10n.feedModerationQuote,
    };
    final state = switch (details.state) {
      FeedModerationState.hidden => l10n.feedModerationHidden,
      FeedModerationState.removed => l10n.feedModerationRemoved,
      FeedModerationState.restored => l10n.feedModerationRestored,
    };
    final reason = switch (details.reason) {
      FeedModerationReason.rulesViolation => l10n.feedModerationRulesViolation,
      FeedModerationReason.spam => l10n.feedModerationSpam,
      FeedModerationReason.harassment => l10n.feedModerationHarassment,
      FeedModerationReason.privacy => l10n.feedModerationPrivacy,
    };
    final fields = [
      (l10n.feedModerationMaterialLabel, material),
      (l10n.feedModerationStateLabel, state),
      (l10n.feedModerationReasonLabel, reason),
      (l10n.feedModerationDecidedAt, _date(context, details.decidedAt)),
      if (details.photoCount case final count? when count > 0)
        (l10n.feedModerationPhotoCount, '$count'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _ModeratedMaterial(
          details: details,
          inbox: inbox,
          verified: verified,
          insets: insets,
        ),
        if (details.excerpt != null ||
            details.author != null ||
            details.publishedAt != null ||
            details.reviewPhotos.isNotEmpty)
          const SizedBox(height: 12),
        Padding(
          padding: insets,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (label, value) in fields)
                _DetailField(label: label, value: value),
              _DetailField(
                label: l10n.feedModerationMaterialId,
                value: details.materialId,
                onLongPress: () async {
                  if (!inbox.active) return;
                  await Clipboard.setData(
                    ClipboardData(text: details.materialId),
                  );
                  if (inbox.active) await HapticFeedback.selectionClick();
                },
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DetailField extends StatelessWidget {
  const _DetailField({
    required this.label,
    required this.value,
    this.onLongPress,
  });

  final String label;
  final String value;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final field = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: _metadataStyle(context)),
        Text(value, style: _bodyStyle(context)),
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: onLongPress == null
          ? field
          : GestureDetector(
              behavior: HitTestBehavior.opaque,
              onLongPress: onLongPress,
              child: field,
            ),
    );
  }
}

class _ModeratedMaterial extends StatelessWidget {
  const _ModeratedMaterial({
    required this.details,
    required this.inbox,
    required this.verified,
    required this.insets,
  });

  final FeedInboxModerationDetails details;
  final FeedInboxCubit inbox;
  final bool verified;
  final EdgeInsets insets;

  @override
  Widget build(BuildContext context) {
    final author = details.author?.id == inbox.account.userId
        ? details.author
        : null;
    final post = FeedPost(
      id: details.materialId,
      authorId: inbox.account.userId,
      authorName: author?.displayName ?? author?.username,
      text: details.excerpt ?? '',
      createdAt: details.publishedAt ?? details.decidedAt,
      formatting: details.formatting,
      links: details.links,
    );
    final repository = inbox.repository;
    final avatarPath = author?.avatarPath;
    const avatarSize = 40.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: insets,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (author != null)
                Row(
                  children: [
                    FeedAuthorAvatar.readOnly(
                      authorId: author.id,
                      avatarUrl: author.avatarUrl,
                      avatarPath: avatarPath,
                      avatarRevision: author.avatarRevision,
                      size: avatarSize,
                      avatarLoader:
                          avatarPath != null && repository is FeedRepository
                          ? () =>
                                repository.loadAvatar(avatarPath, inbox.account)
                          : null,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FeedPostAuthorLine(
                        post: post,
                        showTimestamp: false,
                        avatarSize: avatarSize,
                      ),
                    ),
                  ],
                ),
              if (post.text.isNotEmpty) ...[
                if (author != null) const SizedBox(height: 4),
                if (details.material == FeedModerationMaterial.comment)
                  Text(post.text, style: context.textTheme.bodyMedium)
                else
                  FeedPostBody.readOnly(post: post),
              ],
            ],
          ),
        ),
        if (details.reviewPhotos.isNotEmpty &&
            repository is IFeedModerationMediaRepository)
          FeedModerationPhotos(
            details: details,
            inbox: inbox,
            repository: repository as IFeedModerationMediaRepository,
            decisionId: context.read<FeedInboxModerationCubit>().decisionId,
            verified: verified,
            insets: insets,
          ),
        if (details.publishedAt != null)
          Padding(
            padding: insets,
            child: FeedPostTimestamp(post: post),
          ),
      ],
    );
  }
}

TextStyle _bodyStyle(BuildContext context) =>
    (context.textTheme.bodyMedium ?? const TextStyle())
        .merge(AppTextStyles.feedPostBody)
        .copyWith(fontWeight: FontWeight.w600, height: 1.2);

TextStyle _metadataStyle(BuildContext context) =>
    AppTextStyles.metadata.copyWith(
      color: context.colorScheme.onSurfaceVariant,
      fontSize: context.textTheme.labelMedium?.fontSize,
      fontWeight: FontWeight.w500,
    );

String _date(BuildContext context, DateTime value) {
  final format = MaterialLocalizations.of(context);
  final local = value.toLocal();
  final time = format.formatTimeOfDay(
    TimeOfDay.fromDateTime(local),
    alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
  );
  return '${format.formatCompactDate(local)} · $time';
}
