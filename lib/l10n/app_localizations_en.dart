// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String notificationMessageReaction(String message) {
    return 'Reacted to “$message”';
  }

  @override
  String get navChats => 'Chats';

  @override
  String get navFriends => 'Friends';

  @override
  String get navNearby => 'Nearby';

  @override
  String get navProfile => 'Profile';

  @override
  String get navRecommendations => 'Feed';

  @override
  String get recommendationsTitle => 'feed';

  @override
  String get recommendationsEmpty => 'recommendations will appear here';

  @override
  String get feedForYou => 'for you';

  @override
  String get feedNearby => 'nearby';

  @override
  String get feedFriends => 'friends';

  @override
  String get feedInbox => 'inbox';

  @override
  String feedInboxUnreadCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count unread notifications',
      one: '$count unread notification',
    );
    return '$_temp0';
  }

  @override
  String get feedInboxUnreadOverflow => 'more than 99 unread notifications';

  @override
  String get feedInboxEmpty => 'your notifications will appear here';

  @override
  String get feedInboxFailed => 'couldn’t load notifications';

  @override
  String get feedInboxOlder => 'older';

  @override
  String get feedInboxAnd => 'and';

  @override
  String get feedInboxPostLike => 'liked your post';

  @override
  String feedInboxPostComment(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'commented',
    );
    return '$_temp0';
  }

  @override
  String feedInboxPostRepost(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'reposted your post',
    );
    return '$_temp0';
  }

  @override
  String feedInboxPostQuote(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'quoted your post',
    );
    return '$_temp0';
  }

  @override
  String get feedInboxCommentLike => 'liked your comment';

  @override
  String feedInboxCommentReply(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'replied to your comment',
    );
    return '$_temp0';
  }

  @override
  String get feedInboxPostModerated =>
      'your post was hidden for breaking the rules';

  @override
  String get feedInboxCommentModerated =>
      'your comment was hidden for breaking the rules';

  @override
  String get feedModerationTitle => 'moderation decision';

  @override
  String get feedModerationHiddenPostTitle => 'hidden post';

  @override
  String get feedModerationRemovedPostTitle => 'deleted post';

  @override
  String get feedModerationHiddenCommentTitle => 'hidden comment';

  @override
  String get feedModerationRemovedCommentTitle => 'deleted comment';

  @override
  String get feedModerationUnavailable => 'decision details are unavailable';

  @override
  String get feedModerationFailed => 'couldn’t load the decision details';

  @override
  String get feedModerationPost => 'post';

  @override
  String get feedModerationComment => 'comment';

  @override
  String get feedModerationRepost => 'repost';

  @override
  String get feedModerationQuote => 'quote';

  @override
  String get feedModerationHidden => 'hidden';

  @override
  String get feedModerationRemoved => 'removed';

  @override
  String get feedModerationRestored => 'restored';

  @override
  String get feedModerationRulesViolation => 'violation of the rules';

  @override
  String get feedModerationSpam => 'spam';

  @override
  String get feedModerationHarassment => 'harassment';

  @override
  String get feedModerationPrivacy => 'privacy violation';

  @override
  String get feedModerationMaterialLabel => 'content';

  @override
  String get feedModerationStateLabel => 'status';

  @override
  String get feedModerationReasonLabel => 'reason';

  @override
  String get feedModerationPublishedAt => 'published';

  @override
  String get feedModerationDecidedAt => 'decision date';

  @override
  String get feedModerationPhotoCount => 'photos';

  @override
  String get feedModerationMaterialId => 'content id';

  @override
  String feedInboxOtherActors(int count) {
    return 'and $count more';
  }

  @override
  String feedInboxOtherActorsAtLeast(int count) {
    return 'and $count+ more';
  }

  @override
  String get feedNewPost => 'new post';

  @override
  String get feedNewPosts => 'new posts';

  @override
  String get feedComposerPrompt => 'what’s on your mind?';

  @override
  String get feedComposerEdit => 'edit post';

  @override
  String get feedComposerPublish => 'publish';

  @override
  String get feedComposerSave => 'save';

  @override
  String get feedComposerAttachLocation => 'attach location';

  @override
  String get feedComposerFriendsOnly => 'friends only';

  @override
  String get feedComposerPhoto => 'add photo';

  @override
  String get feedComposerRemovePhoto => 'remove photo';

  @override
  String get feedComposerBold => 'bold';

  @override
  String get feedComposerItalic => 'italic';

  @override
  String get feedComposerUnderline => 'underline';

  @override
  String get feedComposerStrike => 'strikethrough';

  @override
  String get feedComposerMono => 'monospace';

  @override
  String get feedComposerLink => 'link';

  @override
  String get feedComposerOpenLink => 'open link';

  @override
  String get feedComposerRemoveLink => 'remove link';

  @override
  String get feedComposerLinkAddress => 'link address';

  @override
  String get feedComposerBadLink => 'enter a valid web address';

  @override
  String get feedComposerPublished => 'post published';

  @override
  String get feedComposerSaved => 'post updated';

  @override
  String get feedComposerQueued => 'post queued';

  @override
  String get feedComposerWaitingForNetwork =>
      'we’ll send your post when you’re back online';

  @override
  String get feedComposerUploadingPhotos => 'uploading photos';

  @override
  String get feedComposerProcessingPhotos => 'photos are awaiting processing';

  @override
  String get feedComposerSending => 'sending post';

  @override
  String get feedComposerWaitingToRetry => 'waiting to retry sending your post';

  @override
  String get feedComposerSendingPaused => 'sending paused';

  @override
  String get feedComposerCancelConfirm => 'yes';

  @override
  String get feedComposerCancelAction => 'cancel';

  @override
  String get feedComposerCancelTitle => 'cancel sending?';

  @override
  String get feedComposerCancelPrompt =>
      'your post and photos will stay in the draft';

  @override
  String get feedComposerCancelDecline => 'no';

  @override
  String get feedComposerRetryCancellation => 'retry cancellation';

  @override
  String get feedComposerCancelling => 'cancelling your post';

  @override
  String get feedComposerCancelWaitingForNetwork =>
      'we’ll cancel sending when you’re back online';

  @override
  String get feedComposerCancelWaitingToRetry =>
      'waiting to retry cancellation';

  @override
  String get feedComposerCancelFailed => 'couldn’t confirm cancellation';

  @override
  String get feedComposerFailed => 'couldn’t send the post';

  @override
  String get feedComposerHourlyLimit =>
      'you’ve reached the hourly post limit. your draft is saved';

  @override
  String get feedComposerOriginalUnavailable =>
      'the original post is unavailable';

  @override
  String get feedComposerMediaBusy =>
      'photo processing is temporarily unavailable. try again later';

  @override
  String get feedComposerOpen => 'open';

  @override
  String get feedComposerDuplicate =>
      'you’ve already reposted this. add text to quote it';

  @override
  String get feedComposerLocationExpired =>
      'location expired. reopen the draft and update it';

  @override
  String get feedComposerLocationClockMismatch =>
      'device and server clocks differ. check the date and time, then update the location in your draft';

  @override
  String get feedComposerLocationFailed => 'couldn’t get a fresh location';

  @override
  String get feedComposerPhotoInvalid =>
      'choose a jpeg or png photo up to 5 mb';

  @override
  String get feedComposerPhotoRejected =>
      'couldn’t prepare a photo. reopen the draft and replace it';

  @override
  String get feedComposerConflict =>
      'the post has changed. open it and review your saved draft';

  @override
  String get feedComposerTooManyStyles => 'too many separate styles and links';

  @override
  String get feedComposerDelete => 'delete post';

  @override
  String get feedComposerConfirmDelete => 'the post will be deleted';

  @override
  String get feedComposerDeleted => 'post deleted';

  @override
  String get feedComingSoon => 'coming soon';

  @override
  String get feedEmpty => 'no posts yet';

  @override
  String get feedLoadFailed => 'couldn’t load posts';

  @override
  String get feedRetry => 'try again';

  @override
  String get feedContinuationExpired => 'refresh the feed to continue';

  @override
  String get feedLoadMore => 'load more';

  @override
  String get feedLocationRequired =>
      'update your location to see nearby posts.';

  @override
  String get feedLocationUnavailable =>
      'couldn’t get your location. try again.';

  @override
  String get feedUnknownAuthor => 'author';

  @override
  String get feedShowMore => 'show more';

  @override
  String get feedInlineMore => 'more…';

  @override
  String get feedOpenPhoto => 'open photo';

  @override
  String get feedShowLess => 'show less';

  @override
  String get feedEdited => 'edited';

  @override
  String get feedFollow => 'follow';

  @override
  String get feedUnfollow => 'unfollow';

  @override
  String get feedConfirmUnfollow => 'unfollow this author?';

  @override
  String get feedPostOptions => 'post options';

  @override
  String get feedCopyLink => 'copy link';

  @override
  String get feedReport => 'report';

  @override
  String get feedConfirmReport => 'send a report about this publication?';

  @override
  String get feedConfirmCommentReport => 'send a report about this comment?';

  @override
  String get feedLessSimilar => 'less like this';

  @override
  String get feedBlock => 'block author';

  @override
  String get feedConfirmBlock => 'confirm block';

  @override
  String get feedSpam => 'spam';

  @override
  String get feedScam => 'scam';

  @override
  String get feedPornography => 'pornography';

  @override
  String get feedOther => 'other';

  @override
  String get feedNearYou => 'near you';

  @override
  String get feedPostLocation => 'location';

  @override
  String get feedPostUnavailable => 'post unavailable';

  @override
  String get feedLike => 'like';

  @override
  String get feedComments => 'comments';

  @override
  String get feedRepost => 'repost';

  @override
  String get feedSharedPost => 'shared';

  @override
  String get feedConfirmRepost => 'share this publication in the feed?';

  @override
  String get feedViews => 'views';

  @override
  String get feedShare => 'share';

  @override
  String get feedPublication => 'post';

  @override
  String get feedSavePhoto => 'save photo';

  @override
  String get feedWriteComment => 'write a comment';

  @override
  String get feedSendComment => 'send comment';

  @override
  String get feedNoComments => 'no comments yet';

  @override
  String get feedCommentsLoadFailed => 'couldn’t load comments';

  @override
  String get feedCommentOpenFailed => 'couldn’t open comment';

  @override
  String get feedCommentsSort => 'comment order';

  @override
  String get feedCommentsPopular => 'popular';

  @override
  String get feedCommentsNew => 'newest';

  @override
  String get feedCommentsOld => 'oldest';

  @override
  String get feedShowReplies => 'show replies';

  @override
  String get feedHideReplies => 'hide replies';

  @override
  String get feedReplyComment => 'reply';

  @override
  String get feedCommentMenu => 'comment options';

  @override
  String get feedCommentDelete => 'delete';

  @override
  String get feedCommentDeleteTitle => 'delete comment?';

  @override
  String get feedCommentConfirmDelete => 'this comment will be deleted';

  @override
  String get feedCommentDeleted => 'comment deleted';

  @override
  String get feedUnlike => 'unlike';

  @override
  String feedReplyingTo(String name) {
    return 'replying to $name';
  }

  @override
  String get feedCommentUnavailable => 'comment unavailable';

  @override
  String get feedCommentTooLong => 'comments can contain up to 200 characters';

  @override
  String get feedCommentQueued => 'waiting to send';

  @override
  String get feedCommentSending => 'sending';

  @override
  String get feedCommentWaitingForNetwork => 'waiting for a connection';

  @override
  String get feedCommentRetryScheduled => 'will try again';

  @override
  String get feedCommentUnconfirmed => 'couldn’t confirm delivery';

  @override
  String get feedCommentPublished => 'comment published';

  @override
  String get feedCommentSendFailed => 'couldn’t send the comment';

  @override
  String get feedCommentQueueFull => 'comment queue is full';

  @override
  String get feedCommentCopyText => 'copy text';

  @override
  String get feedCommentDiscardLocal => 'cancel sending';

  @override
  String get feedCommentDiscardConfirmation =>
      'stop retrying and remove the saved text from this device?';

  @override
  String get feedCommentReplyUnavailable =>
      'couldn’t send: the reply target is unavailable';

  @override
  String get feedCommentPostUnavailable =>
      'couldn’t send: the post is unavailable';

  @override
  String get feedActionFailed => 'couldn’t complete the action';

  @override
  String feedMinutesAgo(int count) {
    return '${count}m';
  }

  @override
  String feedHoursAgo(int count) {
    return '${count}h';
  }

  @override
  String feedDaysAgo(int count) {
    return '${count}d';
  }

  @override
  String get searchHintChats => 'search chats';

  @override
  String get chatsMessagePrefixYou => 'You';

  @override
  String get timeJustNow => 'Just now';

  @override
  String get today => 'Today';

  @override
  String get timeYesterday => 'Yesterday';

  @override
  String timeMinutesAgo(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count mins ago',
      one: '$count min ago',
    );
    return '$_temp0';
  }

  @override
  String timeHoursAgo(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count hours ago',
      one: '$count hour ago',
    );
    return '$_temp0';
  }

  @override
  String timeDaysAgo(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count days ago',
      one: '$count day ago',
    );
    return '$_temp0';
  }

  @override
  String get failedToLoadChats => 'Failed to load chats';

  @override
  String get connectionConnecting => 'connecting…';

  @override
  String get noChats => 'You have no chats';

  @override
  String get chatsNoSearchResults => 'Nothing found';

  @override
  String get chatsNoSavedSearchResults => 'No matches in saved chats';

  @override
  String chatsDeleteTitle(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Delete chats?',
      one: 'Delete chat?',
    );
    return '$_temp0';
  }

  @override
  String chatsDeleteConfirmation(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'The selected histories will be deleted only for you.',
      one: 'The history will be deleted only for you.',
    );
    return '$_temp0';
  }

  @override
  String get chatsDeleteAccountChat => 'delete chat';

  @override
  String get chatInputHint => 'Type a message';

  @override
  String get chatUserBlocked => 'User is blocked';

  @override
  String get chatOnlineStatus => 'Online';

  @override
  String get chatOfflineStatus => 'Offline';

  @override
  String chatLastSeenToday(Object time) {
    return 'Last seen at $time';
  }

  @override
  String chatLastSeenYesterday(Object time) {
    return 'Last seen yesterday at $time';
  }

  @override
  String chatLastSeenDate(Object date, Object time) {
    return 'Last seen $date at $time';
  }

  @override
  String get chatAddPhoto => 'Add photo';

  @override
  String get chatActionCamera => 'Camera';

  @override
  String get chatActionGallery => 'Gallery';

  @override
  String get chatActionLocation => 'Location';

  @override
  String chatSendFiles(Object count) {
    return 'Send ($count)';
  }

  @override
  String get chatSelectFiles => 'Select files';

  @override
  String get noMessages => 'nothing here yet';

  @override
  String get permissionDenied => 'Permission denied';

  @override
  String get youMustAllowCameraPermission =>
      'To take a photo, you must allow access to the camera in the app settings.';

  @override
  String get cancel => 'Cancel';

  @override
  String get settings => 'Settings';

  @override
  String get settingsTitle => 'Settings';

  @override
  String get settingsPrivacy => 'Privacy';

  @override
  String get settingsVisibility => 'Visibility settings';

  @override
  String get settingsLanguage => 'Language';

  @override
  String get settingsHelp => 'Help';

  @override
  String get settingsAbout => 'About the app';

  @override
  String get settingsSocial => 'We are on social media';

  @override
  String get settingsLogout => 'Log out';

  @override
  String get settingsLogoutConfirmationTitle => 'Log out?';

  @override
  String get settingsLogoutConfirmationContent =>
      'Are you sure you want to log out of your account?';

  @override
  String get settingsLogoutConfirm => 'Log out';

  @override
  String get settingsDeleteAccount => 'Delete account';

  @override
  String get settingsDeleteAccountConfirmationTitle => 'Delete account?';

  @override
  String get settingsDeleteAccountConfirmationContent =>
      'Your account will immediately become unavailable and disappear from search. You can restore it within 30 days; after that, your profile and personal data will be permanently deleted.';

  @override
  String get settingsDeleteAccountConfirm => 'delete';

  @override
  String get settingsBlacklist => 'Blocked users';

  @override
  String get settingsSearchByUsername => 'Find by username';

  @override
  String get settingsSearchByPhone => 'Find by phone number';

  @override
  String get settingsSearchByName => 'Find by name';

  @override
  String get settingsLastSeenVisibility => 'last seen visibility';

  @override
  String get settingsLastSeenAll => 'Everyone';

  @override
  String get settingsLastSeenFriends => 'Friends only';

  @override
  String get settingsLastSeenNobody => 'Nobody';

  @override
  String get settingsPrivacyChangeTitle => 'Change search visibility?';

  @override
  String get settingsPrivacyChangeContent =>
      'This changes whether other users can find you using this method. Your current friends will still see you.';

  @override
  String get settingsPrivacyChangeConfirm => 'Change';

  @override
  String get settingsPrivacySaved => 'Privacy setting saved';

  @override
  String get settingsPrivacySaveFailed => 'Could not save privacy setting';

  @override
  String get settingsPrivacyLoadFailed => 'Could not load privacy settings';

  @override
  String get settingsShareLocation => 'Share my location';

  @override
  String get settingsShareDistance => 'Show distance';

  @override
  String get settingsFriendsSeeGeo => 'see your exact location';

  @override
  String get settingsLanguageRussian => 'русский';

  @override
  String get settingsLanguageEnglish => 'english';

  @override
  String get settingsLanguageSaved => 'Language saved';

  @override
  String get settingsLanguageSaveFailed => 'Could not save language';

  @override
  String get settingsSupportEmail => 'Email support';

  @override
  String get settingsCopyEmail => 'Copy email';

  @override
  String get settingsEmailCopied => 'Email copied';

  @override
  String get settingsPublicContentUnavailable =>
      'Information is not available yet';

  @override
  String get settingsSearchBlacklist => 'search';

  @override
  String get settingsNobodyHere => 'nobody here';

  @override
  String get settingsBlacklistLoadFailed => 'Could not load blocked users';

  @override
  String get settingsComingSoon => 'coming soon';

  @override
  String get accountDeletionPendingTitle => 'Account deletion in progress';

  @override
  String get accountDeletionPendingDescription =>
      'You requested account deletion. You can restore the account within 30 days.';

  @override
  String get accountDeletionExpiredTitle => 'Account deletion period ended';

  @override
  String get accountDeletionExpiredDescription =>
      'The recovery period has ended. Your account will be permanently deleted soon.';

  @override
  String get accountDeletionRestore => 'restore account';

  @override
  String get accountDeletionRestoreFailed =>
      'Could not restore the account. Try again.';

  @override
  String get accountDeletionRequestFailed =>
      'Could not start account deletion. Check your connection and try again.';

  @override
  String get accountDeletionSurveyTitle => 'Delete account';

  @override
  String get accountDeletionSurveyDescription =>
      'Help us understand what we can improve.';

  @override
  String get accountDeletionSurveyReasonsTitle =>
      'Why do you want to delete your account?';

  @override
  String get accountDeletionSurveyReasonsRequired =>
      'Choose at least one reason';

  @override
  String get accountDeletionReasonAds => 'Too many ads';

  @override
  String get accountDeletionReasonNewAccount =>
      'I want to create a new account';

  @override
  String get accountDeletionReasonSafety => 'Safety';

  @override
  String get accountDeletionReasonFewPeople => 'Too few people';

  @override
  String get accountDeletionReasonNoLongerChat => 'I no longer want to chat';

  @override
  String get accountDeletionReasonTechnicalProblems => 'Technical problems';

  @override
  String get accountDeletionReasonOther => 'Other';

  @override
  String get accountDeletionSurveyFeedbackLabel => 'Tell us why';

  @override
  String get accountDeletionSurveyFeedbackHint => 'Optional';

  @override
  String get accountDeletionSurveyCancel => 'cancel';

  @override
  String get accountDeletionSurveyContinue => 'continue';

  @override
  String get accountDeletionConfirmationTitle => 'Delete account?';

  @override
  String get accountDeletionConfirmationDescription =>
      'Your account will immediately become unavailable and disappear from search. You can restore it within 30 days; after that, your profile and personal data will be permanently deleted.';

  @override
  String get accountDeletionConfirmationDelete => 'delete';

  @override
  String get settingsTerms => 'Terms of service';

  @override
  String get settingsPrivacyPolicy => 'Privacy policy';

  @override
  String get photoHasBeenSavedToGallery => 'Photo has been saved to gallery';

  @override
  String get failedToSavePhoto => 'Failed to save photo';

  @override
  String get repeat => 'Repeat';

  @override
  String locationConfirmation(Object name) {
    return 'Are you sure you want to send your location to $name?';
  }

  @override
  String get locationConfirmationDescription => 'Share location?';

  @override
  String get locationShare => 'Send';

  @override
  String get locationDisabled => 'Location is disabled';

  @override
  String get locationEnableDescription =>
      'Enable location in device settings to share your position.';

  @override
  String get locationPermissionDenied => 'Location access denied';

  @override
  String get locationPermissionSettingsDescription =>
      'Allow location access in the app settings.';

  @override
  String get notificationsPermissionReminderTitle => 'Enable notifications';

  @override
  String get notificationsPermissionReminderContent =>
      'Allow notifications in Settings so you don\'t miss messages and friend requests.';

  @override
  String get locationPermissionReminderTitle => 'Allow location access';

  @override
  String get locationPermissionReminderContent =>
      'Allow location access so friends can see your latest location.';

  @override
  String get locationServiceReminderContent =>
      'Enable location services so friends can see your latest location.';

  @override
  String get locationMessageYou => 'You shared your location';

  @override
  String get locationMessageIncoming => 'You received a location';

  @override
  String get locationOpenError => 'Unable to open a map application';

  @override
  String get microphonePermissionDenied => 'Microphone access denied';

  @override
  String get microphonePermissionSettingsDescription =>
      'Allow microphone access in the app settings to record voice messages.';

  @override
  String get voiceRecordingExitTitle => 'Discard voice message?';

  @override
  String get voiceRecordingExitDescription =>
      'The recording will be deleted and cannot be restored.';

  @override
  String get chatActionCopy => 'Copy';

  @override
  String get chatActionDelete => 'Delete';

  @override
  String get chatActionReply => 'Reply';

  @override
  String chatReplyingTo(Object name) {
    return 'Replying to $name';
  }

  @override
  String get chatReplyYou => 'You';

  @override
  String get chatReplyPhoto => 'Photo';

  @override
  String get chatReplyAudio => 'Audio message';

  @override
  String get chatReplyLocation => 'Location';

  @override
  String readReceiptToday(Object time) {
    return 'Read today at $time';
  }

  @override
  String readReceiptYesterday(Object time) {
    return 'Read yesterday at $time';
  }

  @override
  String readReceiptDate(Object date, Object time) {
    return 'Read $date at $time';
  }

  @override
  String get voiceRecordingExitStay => 'Stay';

  @override
  String get voiceRecordingExitDiscard => 'Discard';

  @override
  String get authWelcomeTitle => 'Welcome';

  @override
  String get authSignInWith => 'Sign in with';

  @override
  String get authWelcomeDescription =>
      'Chat, share moments, and stay connected with the people who matter.';

  @override
  String get authContinueWithYandex => 'Continue with Yandex ID';

  @override
  String get authConsentHint =>
      'On your first sign-in, we will import available profile data from Yandex ID.';

  @override
  String get authConsentPrefix =>
      'By signing in or registering, you agree to the';

  @override
  String get authSignInFailed =>
      'Could not sign in with Yandex ID. Please try again.';

  @override
  String get authProfileSetupTitle => 'Complete registration';

  @override
  String get authProfileSetupDescription =>
      'Review the data from Yandex ID and fill in the missing fields.';

  @override
  String get authOnboardingNameTitle => 'what\'s your name?';

  @override
  String get authOnboardingBirthDateTitle => 'when is your birthday?';

  @override
  String get authOnboardingBirthDateHint => 'we\'ll only show your age';

  @override
  String get authOnboardingGenderTitle => 'who are you?';

  @override
  String get authOnboardingAvatarTitle => 'add an avatar?';

  @override
  String get authOnboardingUsernameTitle => 'choose a username.';

  @override
  String get authOnboardingUsernameHint => 'this is your unique username';

  @override
  String get authOnboardingBioTitle => 'tell us about yourself';

  @override
  String get authOnboardingBioLabel => 'about me';

  @override
  String get authOnboardingBioHint => 'tell us a little about yourself';

  @override
  String get authOnboardingSkip => 'Skip';

  @override
  String get authOnboardingReset => 'Reset';

  @override
  String get authAddImage => 'Add image';

  @override
  String get authOnboardingComplete => 'Finish';

  @override
  String get authBirthDateDay => 'dd';

  @override
  String get authBirthDateMonth => 'mm';

  @override
  String get authBirthDateYear => 'yyyy';

  @override
  String get authDisplayNameLabel => 'name';

  @override
  String get authDisplayNameHint => 'enter your name';

  @override
  String get authInputTooLong => 'too long';

  @override
  String get authUsernameLabel => 'Username';

  @override
  String get authUsernameHelper =>
      'Use 3–24 Latin letters, digits, or _. You may keep the generated username.';

  @override
  String get authBirthDateLabel => 'Date of birth';

  @override
  String get authBirthDatePlaceholder => 'Select a date';

  @override
  String get authAcceptDocuments => 'I accept the terms of use';

  @override
  String get authTermsOfService => 'Terms of Use';

  @override
  String get authDocumentsAnd => 'and';

  @override
  String get authPrivacyPolicy => 'Privacy Policy';

  @override
  String get authCompleteRegistration => 'Complete registration';

  @override
  String get authNameRequired => 'Enter your name';

  @override
  String get authNameInvalid => 'Name must contain 2–30 characters';

  @override
  String get authBirthDateRequired => 'Enter your date of birth';

  @override
  String get authBirthDateInvalid =>
      'Enter a valid date of birth. You must be at least 14 years old.';

  @override
  String get authDocumentsRequired =>
      'You must accept the Terms of Use and Privacy Policy';

  @override
  String get authUsernameTaken => 'This username is already taken';

  @override
  String get authUsernameInvalid =>
      'Username must contain 3–24 Latin letters, digits, or _';

  @override
  String get authUsernameCharactersOnly => 'only a-z, 0-9, and _';

  @override
  String get authUsernameTooShort => 'at least 3 characters';

  @override
  String get authProfileSaveFailed =>
      'Could not save your profile. Please try again.';

  @override
  String get authLoadFailedTitle => 'Could not load your profile';

  @override
  String get authLoadFailedDescription =>
      'Check your connection and try again.';

  @override
  String get authSignOut => 'Sign out';

  @override
  String get authBannedTitle => 'User is banned';

  @override
  String get authBannedDescription => 'Access to the app is restricted.';

  @override
  String authBannedSupport(String email) {
    return 'If you believe this is a mistake, contact support: $email';
  }

  @override
  String get authBack => 'Back';

  @override
  String get notificationsChannelName => 'Messages';

  @override
  String get notificationsChannelDescription => 'New chat messages';

  @override
  String get notificationYou => 'You';

  @override
  String get notificationAppTitle => 'Yap chat';

  @override
  String get notificationNewMessage => 'New message';

  @override
  String get notificationNewFriendRequest => 'New friend request';

  @override
  String get notificationPhoto => 'Photo';

  @override
  String get notificationAudio => 'Voice message';

  @override
  String get notificationLocation => 'Location';

  @override
  String get chatsNotificationsEnabled => 'Notifications enabled';

  @override
  String get chatsNotificationsDisabled => 'Notifications disabled';

  @override
  String get chatsActionCompleted => 'Action completed';

  @override
  String get chatsLimitTitle => 'Can\'t start a chat';

  @override
  String chatsLimitContent(int limit) {
    return 'You already have $limit or more chats in your list. Remove chats you no longer need, then try again. You can keep messaging in existing chats.';
  }

  @override
  String get chatsLimitDismiss => 'OK';

  @override
  String get chatImagesPartiallySent =>
      'Some photos couldn\'t be added. They remain selected — please try again.';

  @override
  String chatsSelectionLimit(int limit) {
    return 'You can select up to $limit chats';
  }

  @override
  String get chatsActionFailed =>
      'Could not complete the action. Check your internet connection';

  @override
  String get newChatTitle => 'write';

  @override
  String get newChatFindUser => 'find a user';

  @override
  String get friendsTabFriends => 'friends';

  @override
  String get friendsTabRequests => 'requests';

  @override
  String get friendsAll => 'all friends';

  @override
  String get friendsOutgoing => 'outgoing';

  @override
  String get friendsIncoming => 'incoming';

  @override
  String get friendsSearchHint => 'search';

  @override
  String get friendsEmpty =>
      'you don\'t have any friends yet use the button above';

  @override
  String get friendsRequestsEmpty => 'no requests yet';

  @override
  String get friendsNoSearchResults => 'nothing found';

  @override
  String get friendsLoadFailed => 'Unable to load friends';

  @override
  String get friendsActionFailed => 'Unable to complete the action';

  @override
  String get friendsCancelRequest => 'cancel';

  @override
  String friendsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count friends',
      one: '$count friend',
    );
    return '$_temp0';
  }

  @override
  String get friendsAddTitle => 'add friends';

  @override
  String get friendsAddContacts => 'from contacts';

  @override
  String get friendsAddByUsername => 'search by username';

  @override
  String get friendsAddByUsernameTitle => 'add by username';

  @override
  String get friendsUsernameLabel => 'username';

  @override
  String get friendsUsernameHint => 'enter a username';

  @override
  String get friendsUsernameSearch => 'search';

  @override
  String get friendsUsernameNotFound => 'couldn\'t find a user';

  @override
  String get friendsUsernameTooLong => 'username is too long';

  @override
  String get friendsUsernameCharactersOnly => 'only a-z, 0-9, and _';

  @override
  String get friendsAddByPhone => 'by phone number';

  @override
  String get friendsAddByPhoneTitle => 'add by phone number';

  @override
  String get friendsPhoneLabel => 'phone number';

  @override
  String get friendsPhoneHint => 'enter a phone number';

  @override
  String get friendsPhoneTooLong => 'phone number is too long';

  @override
  String get friendsPhoneInvalid => 'enter a valid phone number';

  @override
  String get friendsAddInviteMore => 'invite even more friends';

  @override
  String get friendsAddSocialNetworks => 'from social networks';

  @override
  String get friendsAddComingSoon => 'coming soon';

  @override
  String get friendsContactsTitle => 'contacts';

  @override
  String get friendsContactsEmpty => 'there are no contacts with phone numbers';

  @override
  String get friendsContactsLoadFailed => 'Unable to load contacts';

  @override
  String get friendsContactsNotRegistered => 'not yet in Yapchat';

  @override
  String get friendsContactsChecking => 'checking…';

  @override
  String get friendsContactsUnableToCheck => 'unable to check';

  @override
  String get friendsContactsFriendCountHidden => 'friend count is hidden';

  @override
  String get friendsContactsInvite => 'invite';

  @override
  String get friendsContactsPermissionTitle => 'Contacts access denied';

  @override
  String get friendsContactsPermissionDescription =>
      'Allow contacts access in the app settings.';

  @override
  String friendsContactsInviteText(String username) {
    return 'I\'m on Yapchat as @$username. Join me!';
  }

  @override
  String get friendsContactsInviteTextWithoutUsername => 'Join me on Yapchat!';

  @override
  String get friendsSocialTelegram => 'Telegram';

  @override
  String get friendsSocialVk => 'VK';

  @override
  String get friendsSocialWhatsapp => 'WhatsApp';

  @override
  String get friendsUserSearchHint => 'search by username';

  @override
  String get friendsSearchPrompt => 'find a friend by username or name';

  @override
  String get friendsUserSearchFailed => 'Unable to search';

  @override
  String get friendsAlreadyAdded => 'already a friend';

  @override
  String get friendsRequestSent => 'request sent';

  @override
  String get friendsRequestIncoming => 'respond in requests';

  @override
  String get friendsGlobalSearch => 'global search';

  @override
  String get friendsAddTemporarilyUnavailable =>
      'Search on this page is temporarily unavailable';

  @override
  String get friendsLocationUnavailable =>
      'This friend hasn\'t shared a location yet';

  @override
  String get friendsChatOpenFailed => 'Unable to open chat';

  @override
  String get notificationFriendRequest => 'sent you a friend request';

  @override
  String get profileEditTitle => 'Edit profile';

  @override
  String get profileSave => 'Save';

  @override
  String get profileUsernameLabel => 'username';

  @override
  String get profileUsernameHint => 'enter a username';

  @override
  String get profileNameLabel => 'name';

  @override
  String get profileNameHint => 'what should we call you?';

  @override
  String get profileBioLabel => 'bio';

  @override
  String get profileBioHint => 'tell us a little about yourself';

  @override
  String get profileGenderLabel => 'Gender';

  @override
  String get profileBirthDateLabel => 'Date of birth';

  @override
  String get profileGenderTitle => 'Who are you?';

  @override
  String get profileGenderMale => 'male';

  @override
  String get profileGenderFemale => 'female';

  @override
  String get profileGenderUnspecified => 'not specified';

  @override
  String get profileBirthDateTitle => 'You were born…';

  @override
  String get profileMainPhoto => 'main';

  @override
  String get profileCropTitle => 'Crop photo';

  @override
  String get profileCropApply => 'confirm';

  @override
  String get profileUnsavedTitle => 'Save changes?';

  @override
  String get profileUnsavedDescription => 'Your profile has unsaved changes.';

  @override
  String get profileStay => 'Stay';

  @override
  String get profileDiscard => 'Exit';

  @override
  String profilePhotoCounter(int current, int total) {
    return '$current of $total';
  }

  @override
  String profileDaysWithUs(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count days with us',
      one: '$count day with us',
    );
    return '$_temp0';
  }

  @override
  String get viewedProfileLoadFailed => 'Unable to load profile';

  @override
  String get viewedProfileOpenChat => 'open chat';

  @override
  String get viewedProfileWrite => 'message';

  @override
  String get viewedProfileAddFriend => 'add friend';

  @override
  String get viewedProfileRequestSent => 'sent';

  @override
  String get viewedProfileCancelRequestTitle => 'Cancel request?';

  @override
  String get viewedProfileCancelRequestContent =>
      'This user will no longer see your friend request.';

  @override
  String get viewedProfileRemoveFriend => 'Remove friend';

  @override
  String get viewedProfileRemoveFriendTitle => 'Remove friend?';

  @override
  String viewedProfileRemoveFriendContent(String name) {
    return 'Remove $name from your friends?';
  }

  @override
  String get viewedProfileMute => 'Mute';

  @override
  String get viewedProfileUnmute => 'Unmute';

  @override
  String get viewedProfileBlock => 'Block';

  @override
  String get viewedProfileBlockTitle => 'Block user?';

  @override
  String viewedProfileBlockContent(Object name) {
    return '$name will no longer be able to view your profile, see your status or location, or message you.';
  }

  @override
  String get unblockUser => 'Unblock';

  @override
  String get unblockUserTitle => 'Unblock user?';

  @override
  String unblockUserContent(Object name) {
    return '$name will be able to find your profile and send new messages again.';
  }

  @override
  String get viewedProfileReport => 'Report';

  @override
  String get viewedProfileReportSpam => 'Spam';

  @override
  String get viewedProfileReportScam => 'Scam';

  @override
  String get viewedProfileReportPornography => 'Pornography';

  @override
  String get viewedProfileReportOther => 'Other';

  @override
  String get viewedProfileReportAccepted => 'Report received';

  @override
  String get viewedProfileReportRateLimited =>
      'You cannot send another report about this user yet';

  @override
  String get viewedProfileReportSending => 'Your report is already being sent';

  @override
  String get viewedProfileReportBlockTitle => 'Block user?';

  @override
  String viewedProfileReportBlockContent(Object name) {
    return '$name will no longer be able to view your profile, see your status or location, or message you.';
  }

  @override
  String viewedProfileDistanceMeters(int value) {
    return '$value m';
  }

  @override
  String viewedProfileDistanceKilometers(int value) {
    return '$value km';
  }

  @override
  String get viewedProfileUsernameCopied => 'Username copied';

  @override
  String viewedProfileUserFriends(String name) {
    return '$name\'s friends';
  }

  @override
  String get viewedProfileFriendsTitle => 'friends';

  @override
  String viewedProfileMutualFriends(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count mutual friends',
      one: '$count mutual friend',
      zero: 'no mutual friends',
    );
    return '$_temp0';
  }

  @override
  String get viewedProfileNoFriends => 'no friends';

  @override
  String get viewedProfileFriendIsYou => 'that\'s you';

  @override
  String get nearbyTitle => 'people nearby';

  @override
  String get nearbyFilters => 'filters';

  @override
  String get nearbyAge => 'age';

  @override
  String get nearbyAgeFrom => 'from';

  @override
  String get nearbyAgeTo => 'to';

  @override
  String get nearbyAgeInvalid =>
      'Enter an age from 18 to 99. The minimum cannot exceed the maximum.';

  @override
  String get nearbyAgeInvalidShort => 'from 18 to 99';

  @override
  String get nearbyApply => 'apply';

  @override
  String get nearbyEmpty => 'no one nearby yet';

  @override
  String get nearbyLoadFailed => 'couldn\'t load people nearby';

  @override
  String get nearbyLocationRequiredTitle => 'Location is needed';

  @override
  String get nearbyLocationRequiredContent =>
      'Share your current location to see people nearby.';

  @override
  String get nearbyLocationUpdate => 'update location';

  @override
  String get nearbyLocationUpdateShort => 'update';

  @override
  String get nearbyLocationUnavailable =>
      'Couldn\'t get your location. Try again.';

  @override
  String get nearbyRateLimited => 'Too many updates. Try again in a minute.';

  @override
  String get messageNotAvailable => 'This message is no longer available.';

  @override
  String get messageJumpFailed => 'Couldn\'t open this message. Try again.';

  @override
  String get settingsNearbyVisibility => 'people nearby';

  @override
  String get nearbyHiddenTitle => 'You are hidden from people nearby';

  @override
  String get nearbyHiddenContent => 'Enable visibility to see people nearby.';

  @override
  String get nearbyEnableVisibility => 'enable';

  @override
  String get nearbyVisibilitySaveFailed =>
      'Couldn\'t change visibility. Try again.';
}
