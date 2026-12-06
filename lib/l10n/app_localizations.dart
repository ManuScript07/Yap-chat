import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_ru.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('ru'),
  ];

  /// No description provided for @notificationMessageReaction.
  ///
  /// In ru, this message translates to:
  /// **'Поставил реакцию на «{message}»'**
  String notificationMessageReaction(String message);

  /// No description provided for @navChats.
  ///
  /// In ru, this message translates to:
  /// **'чатикс'**
  String get navChats;

  /// No description provided for @navFriends.
  ///
  /// In ru, this message translates to:
  /// **'друны'**
  String get navFriends;

  /// No description provided for @navNearby.
  ///
  /// In ru, this message translates to:
  /// **'рядом'**
  String get navNearby;

  /// No description provided for @navProfile.
  ///
  /// In ru, this message translates to:
  /// **'акк'**
  String get navProfile;

  /// No description provided for @navRecommendations.
  ///
  /// In ru, this message translates to:
  /// **'реки'**
  String get navRecommendations;

  /// No description provided for @recommendationsTitle.
  ///
  /// In ru, this message translates to:
  /// **'реки'**
  String get recommendationsTitle;

  /// No description provided for @recommendationsEmpty.
  ///
  /// In ru, this message translates to:
  /// **'здесь будут рекомендации'**
  String get recommendationsEmpty;

  /// No description provided for @feedForYou.
  ///
  /// In ru, this message translates to:
  /// **'для вас'**
  String get feedForYou;

  /// No description provided for @feedNearby.
  ///
  /// In ru, this message translates to:
  /// **'рядом'**
  String get feedNearby;

  /// No description provided for @feedFriends.
  ///
  /// In ru, this message translates to:
  /// **'друзья'**
  String get feedFriends;

  /// No description provided for @feedInbox.
  ///
  /// In ru, this message translates to:
  /// **'входящие'**
  String get feedInbox;

  /// No description provided for @feedInboxUnreadCount.
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, one{{count} непрочитанное уведомление} few{{count} непрочитанных уведомления} many{{count} непрочитанных уведомлений} other{{count} непрочитанных уведомлений}}'**
  String feedInboxUnreadCount(int count);

  /// No description provided for @feedInboxUnreadOverflow.
  ///
  /// In ru, this message translates to:
  /// **'больше 99 непрочитанных уведомлений'**
  String get feedInboxUnreadOverflow;

  /// No description provided for @feedInboxEmpty.
  ///
  /// In ru, this message translates to:
  /// **'здесь появятся уведомления'**
  String get feedInboxEmpty;

  /// No description provided for @feedInboxFailed.
  ///
  /// In ru, this message translates to:
  /// **'не удалось загрузить уведомления'**
  String get feedInboxFailed;

  /// No description provided for @feedInboxOlder.
  ///
  /// In ru, this message translates to:
  /// **'старые'**
  String get feedInboxOlder;

  /// No description provided for @feedInboxAnd.
  ///
  /// In ru, this message translates to:
  /// **'и'**
  String get feedInboxAnd;

  /// No description provided for @feedInboxPostLike.
  ///
  /// In ru, this message translates to:
  /// **'понравился ваш пост'**
  String get feedInboxPostLike;

  /// No description provided for @feedInboxPostComment.
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, =1{комментирует} other{комментируют}}'**
  String feedInboxPostComment(int count);

  /// No description provided for @feedInboxPostRepost.
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, =1{репостнул(а) ваш пост} other{репостнули ваш пост}}'**
  String feedInboxPostRepost(int count);

  /// No description provided for @feedInboxPostQuote.
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, =1{процитировал(а) ваш пост} other{процитировали ваш пост}}'**
  String feedInboxPostQuote(int count);

  /// No description provided for @feedInboxCommentLike.
  ///
  /// In ru, this message translates to:
  /// **'понравился ваш комментарий'**
  String get feedInboxCommentLike;

  /// No description provided for @feedInboxCommentReply.
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, =1{ответил(а) на ваш комментарий} other{ответили на ваш комментарий}}'**
  String feedInboxCommentReply(int count);

  /// No description provided for @feedInboxPostModerated.
  ///
  /// In ru, this message translates to:
  /// **'ваш пост скрыт за нарушение правил'**
  String get feedInboxPostModerated;

  /// No description provided for @feedInboxCommentModerated.
  ///
  /// In ru, this message translates to:
  /// **'ваш комментарий скрыт за нарушение правил'**
  String get feedInboxCommentModerated;

  /// No description provided for @feedModerationTitle.
  ///
  /// In ru, this message translates to:
  /// **'решение модерации'**
  String get feedModerationTitle;

  /// No description provided for @feedModerationHiddenPostTitle.
  ///
  /// In ru, this message translates to:
  /// **'скрытый пост'**
  String get feedModerationHiddenPostTitle;

  /// No description provided for @feedModerationRemovedPostTitle.
  ///
  /// In ru, this message translates to:
  /// **'удалённый пост'**
  String get feedModerationRemovedPostTitle;

  /// No description provided for @feedModerationHiddenCommentTitle.
  ///
  /// In ru, this message translates to:
  /// **'скрытый комментарий'**
  String get feedModerationHiddenCommentTitle;

  /// No description provided for @feedModerationRemovedCommentTitle.
  ///
  /// In ru, this message translates to:
  /// **'удалённый комментарий'**
  String get feedModerationRemovedCommentTitle;

  /// No description provided for @feedModerationUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'сведения о решении недоступны'**
  String get feedModerationUnavailable;

  /// No description provided for @feedModerationFailed.
  ///
  /// In ru, this message translates to:
  /// **'не удалось загрузить сведения о решении'**
  String get feedModerationFailed;

  /// No description provided for @feedModerationPost.
  ///
  /// In ru, this message translates to:
  /// **'пост'**
  String get feedModerationPost;

  /// No description provided for @feedModerationComment.
  ///
  /// In ru, this message translates to:
  /// **'комментарий'**
  String get feedModerationComment;

  /// No description provided for @feedModerationRepost.
  ///
  /// In ru, this message translates to:
  /// **'репост'**
  String get feedModerationRepost;

  /// No description provided for @feedModerationQuote.
  ///
  /// In ru, this message translates to:
  /// **'цитата'**
  String get feedModerationQuote;

  /// No description provided for @feedModerationHidden.
  ///
  /// In ru, this message translates to:
  /// **'скрыт'**
  String get feedModerationHidden;

  /// No description provided for @feedModerationRemoved.
  ///
  /// In ru, this message translates to:
  /// **'удалён'**
  String get feedModerationRemoved;

  /// No description provided for @feedModerationRestored.
  ///
  /// In ru, this message translates to:
  /// **'восстановлен'**
  String get feedModerationRestored;

  /// No description provided for @feedModerationRulesViolation.
  ///
  /// In ru, this message translates to:
  /// **'нарушение правил'**
  String get feedModerationRulesViolation;

  /// No description provided for @feedModerationSpam.
  ///
  /// In ru, this message translates to:
  /// **'спам'**
  String get feedModerationSpam;

  /// No description provided for @feedModerationHarassment.
  ///
  /// In ru, this message translates to:
  /// **'травля'**
  String get feedModerationHarassment;

  /// No description provided for @feedModerationPrivacy.
  ///
  /// In ru, this message translates to:
  /// **'нарушение конфиденциальности'**
  String get feedModerationPrivacy;

  /// No description provided for @feedModerationMaterialLabel.
  ///
  /// In ru, this message translates to:
  /// **'материал'**
  String get feedModerationMaterialLabel;

  /// No description provided for @feedModerationStateLabel.
  ///
  /// In ru, this message translates to:
  /// **'статус'**
  String get feedModerationStateLabel;

  /// No description provided for @feedModerationReasonLabel.
  ///
  /// In ru, this message translates to:
  /// **'причина'**
  String get feedModerationReasonLabel;

  /// No description provided for @feedModerationPublishedAt.
  ///
  /// In ru, this message translates to:
  /// **'опубликовано'**
  String get feedModerationPublishedAt;

  /// No description provided for @feedModerationDecidedAt.
  ///
  /// In ru, this message translates to:
  /// **'дата решения'**
  String get feedModerationDecidedAt;

  /// No description provided for @feedModerationPhotoCount.
  ///
  /// In ru, this message translates to:
  /// **'фото'**
  String get feedModerationPhotoCount;

  /// No description provided for @feedModerationMaterialId.
  ///
  /// In ru, this message translates to:
  /// **'идентификатор материала'**
  String get feedModerationMaterialId;

  /// No description provided for @feedInboxOtherActors.
  ///
  /// In ru, this message translates to:
  /// **'и ещё {count}'**
  String feedInboxOtherActors(int count);

  /// No description provided for @feedInboxOtherActorsAtLeast.
  ///
  /// In ru, this message translates to:
  /// **'и ещё {count}+'**
  String feedInboxOtherActorsAtLeast(int count);

  /// No description provided for @feedNewPost.
  ///
  /// In ru, this message translates to:
  /// **'новый пост'**
  String get feedNewPost;

  /// No description provided for @feedNewPosts.
  ///
  /// In ru, this message translates to:
  /// **'новые посты'**
  String get feedNewPosts;

  /// No description provided for @feedComposerPrompt.
  ///
  /// In ru, this message translates to:
  /// **'что у вас на уме?'**
  String get feedComposerPrompt;

  /// No description provided for @feedComposerEdit.
  ///
  /// In ru, this message translates to:
  /// **'редактировать пост'**
  String get feedComposerEdit;

  /// No description provided for @feedComposerPublish.
  ///
  /// In ru, this message translates to:
  /// **'опубликовать'**
  String get feedComposerPublish;

  /// No description provided for @feedComposerSave.
  ///
  /// In ru, this message translates to:
  /// **'сохранить'**
  String get feedComposerSave;

  /// No description provided for @feedComposerAttachLocation.
  ///
  /// In ru, this message translates to:
  /// **'прикрепить геолокацию'**
  String get feedComposerAttachLocation;

  /// No description provided for @feedComposerFriendsOnly.
  ///
  /// In ru, this message translates to:
  /// **'показывать только друзьям'**
  String get feedComposerFriendsOnly;

  /// No description provided for @feedComposerPhoto.
  ///
  /// In ru, this message translates to:
  /// **'добавить фото'**
  String get feedComposerPhoto;

  /// No description provided for @feedComposerRemovePhoto.
  ///
  /// In ru, this message translates to:
  /// **'удалить фото'**
  String get feedComposerRemovePhoto;

  /// No description provided for @feedComposerBold.
  ///
  /// In ru, this message translates to:
  /// **'жирный'**
  String get feedComposerBold;

  /// No description provided for @feedComposerItalic.
  ///
  /// In ru, this message translates to:
  /// **'курсив'**
  String get feedComposerItalic;

  /// No description provided for @feedComposerUnderline.
  ///
  /// In ru, this message translates to:
  /// **'подчёркнутый'**
  String get feedComposerUnderline;

  /// No description provided for @feedComposerStrike.
  ///
  /// In ru, this message translates to:
  /// **'зачёркнутый'**
  String get feedComposerStrike;

  /// No description provided for @feedComposerMono.
  ///
  /// In ru, this message translates to:
  /// **'моноширный'**
  String get feedComposerMono;

  /// No description provided for @feedComposerLink.
  ///
  /// In ru, this message translates to:
  /// **'ссылка'**
  String get feedComposerLink;

  /// No description provided for @feedComposerOpenLink.
  ///
  /// In ru, this message translates to:
  /// **'открыть ссылку'**
  String get feedComposerOpenLink;

  /// No description provided for @feedComposerRemoveLink.
  ///
  /// In ru, this message translates to:
  /// **'удалить ссылку'**
  String get feedComposerRemoveLink;

  /// No description provided for @feedComposerLinkAddress.
  ///
  /// In ru, this message translates to:
  /// **'адрес ссылки'**
  String get feedComposerLinkAddress;

  /// No description provided for @feedComposerBadLink.
  ///
  /// In ru, this message translates to:
  /// **'введите корректный адрес сайта'**
  String get feedComposerBadLink;

  /// No description provided for @feedComposerPublished.
  ///
  /// In ru, this message translates to:
  /// **'пост опубликован'**
  String get feedComposerPublished;

  /// No description provided for @feedComposerSaved.
  ///
  /// In ru, this message translates to:
  /// **'пост обновлён'**
  String get feedComposerSaved;

  /// No description provided for @feedComposerQueued.
  ///
  /// In ru, this message translates to:
  /// **'пост в очереди на отправку'**
  String get feedComposerQueued;

  /// No description provided for @feedComposerWaitingForNetwork.
  ///
  /// In ru, this message translates to:
  /// **'отправим пост, когда появится связь'**
  String get feedComposerWaitingForNetwork;

  /// No description provided for @feedComposerUploadingPhotos.
  ///
  /// In ru, this message translates to:
  /// **'загружаем фото'**
  String get feedComposerUploadingPhotos;

  /// No description provided for @feedComposerProcessingPhotos.
  ///
  /// In ru, this message translates to:
  /// **'фото на обработке'**
  String get feedComposerProcessingPhotos;

  /// No description provided for @feedComposerSending.
  ///
  /// In ru, this message translates to:
  /// **'отправляем пост'**
  String get feedComposerSending;

  /// No description provided for @feedComposerWaitingToRetry.
  ///
  /// In ru, this message translates to:
  /// **'пост в очереди на повторную отправку'**
  String get feedComposerWaitingToRetry;

  /// No description provided for @feedComposerSendingPaused.
  ///
  /// In ru, this message translates to:
  /// **'отправка приостановлена'**
  String get feedComposerSendingPaused;

  /// No description provided for @feedComposerCancelConfirm.
  ///
  /// In ru, this message translates to:
  /// **'да'**
  String get feedComposerCancelConfirm;

  /// No description provided for @feedComposerCancelAction.
  ///
  /// In ru, this message translates to:
  /// **'отмена'**
  String get feedComposerCancelAction;

  /// No description provided for @feedComposerCancelTitle.
  ///
  /// In ru, this message translates to:
  /// **'отменить отправку?'**
  String get feedComposerCancelTitle;

  /// No description provided for @feedComposerCancelPrompt.
  ///
  /// In ru, this message translates to:
  /// **'публикация останется в черновике вместе с фото'**
  String get feedComposerCancelPrompt;

  /// No description provided for @feedComposerCancelDecline.
  ///
  /// In ru, this message translates to:
  /// **'нет'**
  String get feedComposerCancelDecline;

  /// No description provided for @feedComposerRetryCancellation.
  ///
  /// In ru, this message translates to:
  /// **'повторить отмену'**
  String get feedComposerRetryCancellation;

  /// No description provided for @feedComposerCancelling.
  ///
  /// In ru, this message translates to:
  /// **'отменяем отправку'**
  String get feedComposerCancelling;

  /// No description provided for @feedComposerCancelWaitingForNetwork.
  ///
  /// In ru, this message translates to:
  /// **'отменим отправку, когда появится связь'**
  String get feedComposerCancelWaitingForNetwork;

  /// No description provided for @feedComposerCancelWaitingToRetry.
  ///
  /// In ru, this message translates to:
  /// **'отмена ожидает повторной попытки'**
  String get feedComposerCancelWaitingToRetry;

  /// No description provided for @feedComposerCancelFailed.
  ///
  /// In ru, this message translates to:
  /// **'не удалось подтвердить отмену отправки'**
  String get feedComposerCancelFailed;

  /// No description provided for @feedComposerFailed.
  ///
  /// In ru, this message translates to:
  /// **'не удалось отправить пост'**
  String get feedComposerFailed;

  /// No description provided for @feedComposerHourlyLimit.
  ///
  /// In ru, this message translates to:
  /// **'достигнут часовой лимит публикаций. черновик сохранён'**
  String get feedComposerHourlyLimit;

  /// No description provided for @feedComposerOriginalUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'оригинальная публикация недоступна'**
  String get feedComposerOriginalUnavailable;

  /// No description provided for @feedComposerMediaBusy.
  ///
  /// In ru, this message translates to:
  /// **'обработка фото временно недоступна. попробуйте снова позже'**
  String get feedComposerMediaBusy;

  /// No description provided for @feedComposerOpen.
  ///
  /// In ru, this message translates to:
  /// **'открыть'**
  String get feedComposerOpen;

  /// No description provided for @feedComposerDuplicate.
  ///
  /// In ru, this message translates to:
  /// **'обычный репост уже есть. добавьте текст, чтобы создать цитату'**
  String get feedComposerDuplicate;

  /// No description provided for @feedComposerLocationExpired.
  ///
  /// In ru, this message translates to:
  /// **'геометка устарела. откройте черновик и обновите точку'**
  String get feedComposerLocationExpired;

  /// No description provided for @feedComposerLocationClockMismatch.
  ///
  /// In ru, this message translates to:
  /// **'время на устройстве и сервере различается. проверьте дату и время, затем обновите геометку в черновике'**
  String get feedComposerLocationClockMismatch;

  /// No description provided for @feedComposerLocationFailed.
  ///
  /// In ru, this message translates to:
  /// **'не удалось получить актуальную геопозицию'**
  String get feedComposerLocationFailed;

  /// No description provided for @feedComposerPhotoInvalid.
  ///
  /// In ru, this message translates to:
  /// **'нужно фото jpeg или png до 5 мб'**
  String get feedComposerPhotoInvalid;

  /// No description provided for @feedComposerPhotoRejected.
  ///
  /// In ru, this message translates to:
  /// **'не удалось подготовить фото. откройте черновик и замените его'**
  String get feedComposerPhotoRejected;

  /// No description provided for @feedComposerConflict.
  ///
  /// In ru, this message translates to:
  /// **'пост уже изменился. откройте его и проверьте сохранённый черновик'**
  String get feedComposerConflict;

  /// No description provided for @feedComposerTooManyStyles.
  ///
  /// In ru, this message translates to:
  /// **'слишком много отдельных стилей и ссылок'**
  String get feedComposerTooManyStyles;

  /// No description provided for @feedComposerDelete.
  ///
  /// In ru, this message translates to:
  /// **'удалить пост'**
  String get feedComposerDelete;

  /// No description provided for @feedComposerConfirmDelete.
  ///
  /// In ru, this message translates to:
  /// **'пост будет удалён'**
  String get feedComposerConfirmDelete;

  /// No description provided for @feedComposerDeleted.
  ///
  /// In ru, this message translates to:
  /// **'пост удалён'**
  String get feedComposerDeleted;

  /// No description provided for @feedComingSoon.
  ///
  /// In ru, this message translates to:
  /// **'скоро появится'**
  String get feedComingSoon;

  /// No description provided for @feedEmpty.
  ///
  /// In ru, this message translates to:
  /// **'пока нет публикаций'**
  String get feedEmpty;

  /// No description provided for @feedLoadFailed.
  ///
  /// In ru, this message translates to:
  /// **'не удалось загрузить публикации'**
  String get feedLoadFailed;

  /// No description provided for @feedRetry.
  ///
  /// In ru, this message translates to:
  /// **'повторить'**
  String get feedRetry;

  /// No description provided for @feedContinuationExpired.
  ///
  /// In ru, this message translates to:
  /// **'обновите ленту, чтобы продолжить'**
  String get feedContinuationExpired;

  /// No description provided for @feedLoadMore.
  ///
  /// In ru, this message translates to:
  /// **'загрузить ещё'**
  String get feedLoadMore;

  /// No description provided for @feedLocationRequired.
  ///
  /// In ru, this message translates to:
  /// **'обновите геопозицию, чтобы увидеть публикации поблизости.'**
  String get feedLocationRequired;

  /// No description provided for @feedLocationUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'не удалось получить геопозицию. попробуйте ещё раз.'**
  String get feedLocationUnavailable;

  /// No description provided for @feedUnknownAuthor.
  ///
  /// In ru, this message translates to:
  /// **'автор'**
  String get feedUnknownAuthor;

  /// No description provided for @feedShowMore.
  ///
  /// In ru, this message translates to:
  /// **'показать ещё'**
  String get feedShowMore;

  /// No description provided for @feedInlineMore.
  ///
  /// In ru, this message translates to:
  /// **'ещё…'**
  String get feedInlineMore;

  /// No description provided for @feedOpenPhoto.
  ///
  /// In ru, this message translates to:
  /// **'открыть фото'**
  String get feedOpenPhoto;

  /// No description provided for @feedShowLess.
  ///
  /// In ru, this message translates to:
  /// **'свернуть'**
  String get feedShowLess;

  /// No description provided for @feedEdited.
  ///
  /// In ru, this message translates to:
  /// **'ред.'**
  String get feedEdited;

  /// No description provided for @feedFollow.
  ///
  /// In ru, this message translates to:
  /// **'подписаться'**
  String get feedFollow;

  /// No description provided for @feedUnfollow.
  ///
  /// In ru, this message translates to:
  /// **'отписаться'**
  String get feedUnfollow;

  /// No description provided for @feedConfirmUnfollow.
  ///
  /// In ru, this message translates to:
  /// **'убрать подписку на этого автора?'**
  String get feedConfirmUnfollow;

  /// No description provided for @feedPostOptions.
  ///
  /// In ru, this message translates to:
  /// **'действия с публикацией'**
  String get feedPostOptions;

  /// No description provided for @feedCopyLink.
  ///
  /// In ru, this message translates to:
  /// **'скопировать ссылку'**
  String get feedCopyLink;

  /// No description provided for @feedReport.
  ///
  /// In ru, this message translates to:
  /// **'пожаловаться'**
  String get feedReport;

  /// No description provided for @feedConfirmReport.
  ///
  /// In ru, this message translates to:
  /// **'отправить жалобу на эту публикацию?'**
  String get feedConfirmReport;

  /// No description provided for @feedConfirmCommentReport.
  ///
  /// In ru, this message translates to:
  /// **'отправить жалобу на этот комментарий?'**
  String get feedConfirmCommentReport;

  /// No description provided for @feedLessSimilar.
  ///
  /// In ru, this message translates to:
  /// **'меньше похожего'**
  String get feedLessSimilar;

  /// No description provided for @feedBlock.
  ///
  /// In ru, this message translates to:
  /// **'заблокировать автора'**
  String get feedBlock;

  /// No description provided for @feedConfirmBlock.
  ///
  /// In ru, this message translates to:
  /// **'подтвердить блокировку'**
  String get feedConfirmBlock;

  /// No description provided for @feedSpam.
  ///
  /// In ru, this message translates to:
  /// **'спам'**
  String get feedSpam;

  /// No description provided for @feedScam.
  ///
  /// In ru, this message translates to:
  /// **'мошенничество'**
  String get feedScam;

  /// No description provided for @feedPornography.
  ///
  /// In ru, this message translates to:
  /// **'порнография'**
  String get feedPornography;

  /// No description provided for @feedOther.
  ///
  /// In ru, this message translates to:
  /// **'другое'**
  String get feedOther;

  /// No description provided for @feedNearYou.
  ///
  /// In ru, this message translates to:
  /// **'рядом с вами'**
  String get feedNearYou;

  /// No description provided for @feedPostLocation.
  ///
  /// In ru, this message translates to:
  /// **'местоположение'**
  String get feedPostLocation;

  /// No description provided for @feedPostUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'публикация недоступна'**
  String get feedPostUnavailable;

  /// No description provided for @feedLike.
  ///
  /// In ru, this message translates to:
  /// **'нравится'**
  String get feedLike;

  /// No description provided for @feedComments.
  ///
  /// In ru, this message translates to:
  /// **'комментарии'**
  String get feedComments;

  /// No description provided for @feedRepost.
  ///
  /// In ru, this message translates to:
  /// **'репост'**
  String get feedRepost;

  /// No description provided for @feedSharedPost.
  ///
  /// In ru, this message translates to:
  /// **'поделился'**
  String get feedSharedPost;

  /// No description provided for @feedConfirmRepost.
  ///
  /// In ru, this message translates to:
  /// **'поделиться этой публикацией в ленте?'**
  String get feedConfirmRepost;

  /// No description provided for @feedViews.
  ///
  /// In ru, this message translates to:
  /// **'просмотры'**
  String get feedViews;

  /// No description provided for @feedShare.
  ///
  /// In ru, this message translates to:
  /// **'поделиться'**
  String get feedShare;

  /// No description provided for @feedPublication.
  ///
  /// In ru, this message translates to:
  /// **'публикация'**
  String get feedPublication;

  /// No description provided for @feedSavePhoto.
  ///
  /// In ru, this message translates to:
  /// **'сохранить фото'**
  String get feedSavePhoto;

  /// No description provided for @feedWriteComment.
  ///
  /// In ru, this message translates to:
  /// **'написать комментарий'**
  String get feedWriteComment;

  /// No description provided for @feedSendComment.
  ///
  /// In ru, this message translates to:
  /// **'отправить комментарий'**
  String get feedSendComment;

  /// No description provided for @feedNoComments.
  ///
  /// In ru, this message translates to:
  /// **'пока нет комментариев'**
  String get feedNoComments;

  /// No description provided for @feedCommentsLoadFailed.
  ///
  /// In ru, this message translates to:
  /// **'не удалось загрузить комментарии'**
  String get feedCommentsLoadFailed;

  /// No description provided for @feedCommentOpenFailed.
  ///
  /// In ru, this message translates to:
  /// **'не удалось открыть комментарий'**
  String get feedCommentOpenFailed;

  /// No description provided for @feedCommentsSort.
  ///
  /// In ru, this message translates to:
  /// **'сортировка комментариев'**
  String get feedCommentsSort;

  /// No description provided for @feedCommentsPopular.
  ///
  /// In ru, this message translates to:
  /// **'популярные'**
  String get feedCommentsPopular;

  /// No description provided for @feedCommentsNew.
  ///
  /// In ru, this message translates to:
  /// **'новые'**
  String get feedCommentsNew;

  /// No description provided for @feedCommentsOld.
  ///
  /// In ru, this message translates to:
  /// **'старые'**
  String get feedCommentsOld;

  /// No description provided for @feedShowReplies.
  ///
  /// In ru, this message translates to:
  /// **'показать ответы'**
  String get feedShowReplies;

  /// No description provided for @feedHideReplies.
  ///
  /// In ru, this message translates to:
  /// **'скрыть ответы'**
  String get feedHideReplies;

  /// No description provided for @feedReplyComment.
  ///
  /// In ru, this message translates to:
  /// **'ответить'**
  String get feedReplyComment;

  /// No description provided for @feedCommentMenu.
  ///
  /// In ru, this message translates to:
  /// **'действия с комментарием'**
  String get feedCommentMenu;

  /// No description provided for @feedCommentDelete.
  ///
  /// In ru, this message translates to:
  /// **'удалить'**
  String get feedCommentDelete;

  /// No description provided for @feedCommentDeleteTitle.
  ///
  /// In ru, this message translates to:
  /// **'удалить комментарий?'**
  String get feedCommentDeleteTitle;

  /// No description provided for @feedCommentConfirmDelete.
  ///
  /// In ru, this message translates to:
  /// **'комментарий будет удалён'**
  String get feedCommentConfirmDelete;

  /// No description provided for @feedCommentDeleted.
  ///
  /// In ru, this message translates to:
  /// **'комментарий удалён'**
  String get feedCommentDeleted;

  /// No description provided for @feedUnlike.
  ///
  /// In ru, this message translates to:
  /// **'убрать лайк'**
  String get feedUnlike;

  /// No description provided for @feedReplyingTo.
  ///
  /// In ru, this message translates to:
  /// **'ответ для {name}'**
  String feedReplyingTo(String name);

  /// No description provided for @feedCommentUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'комментарий недоступен'**
  String get feedCommentUnavailable;

  /// No description provided for @feedCommentTooLong.
  ///
  /// In ru, this message translates to:
  /// **'в комментарии может быть не больше 200 символов'**
  String get feedCommentTooLong;

  /// No description provided for @feedCommentQueued.
  ///
  /// In ru, this message translates to:
  /// **'ожидает отправки'**
  String get feedCommentQueued;

  /// No description provided for @feedCommentSending.
  ///
  /// In ru, this message translates to:
  /// **'отправляем'**
  String get feedCommentSending;

  /// No description provided for @feedCommentWaitingForNetwork.
  ///
  /// In ru, this message translates to:
  /// **'ожидает подключения'**
  String get feedCommentWaitingForNetwork;

  /// No description provided for @feedCommentRetryScheduled.
  ///
  /// In ru, this message translates to:
  /// **'повторим отправку'**
  String get feedCommentRetryScheduled;

  /// No description provided for @feedCommentUnconfirmed.
  ///
  /// In ru, this message translates to:
  /// **'не удалось подтвердить отправку'**
  String get feedCommentUnconfirmed;

  /// No description provided for @feedCommentPublished.
  ///
  /// In ru, this message translates to:
  /// **'комментарий опубликован'**
  String get feedCommentPublished;

  /// No description provided for @feedCommentSendFailed.
  ///
  /// In ru, this message translates to:
  /// **'не удалось отправить комментарий'**
  String get feedCommentSendFailed;

  /// No description provided for @feedCommentQueueFull.
  ///
  /// In ru, this message translates to:
  /// **'очередь комментариев заполнена'**
  String get feedCommentQueueFull;

  /// No description provided for @feedCommentCopyText.
  ///
  /// In ru, this message translates to:
  /// **'скопировать текст'**
  String get feedCommentCopyText;

  /// No description provided for @feedCommentDiscardLocal.
  ///
  /// In ru, this message translates to:
  /// **'отменить отправку'**
  String get feedCommentDiscardLocal;

  /// No description provided for @feedCommentDiscardConfirmation.
  ///
  /// In ru, this message translates to:
  /// **'прекратить повторы и убрать сохранённый текст с этого устройства?'**
  String get feedCommentDiscardConfirmation;

  /// No description provided for @feedCommentReplyUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'не удалось отправить: комментарий для ответа недоступен'**
  String get feedCommentReplyUnavailable;

  /// No description provided for @feedCommentPostUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'не удалось отправить: публикация недоступна'**
  String get feedCommentPostUnavailable;

  /// No description provided for @feedActionFailed.
  ///
  /// In ru, this message translates to:
  /// **'не удалось выполнить действие'**
  String get feedActionFailed;

  /// No description provided for @feedMinutesAgo.
  ///
  /// In ru, this message translates to:
  /// **'{count} м'**
  String feedMinutesAgo(int count);

  /// No description provided for @feedHoursAgo.
  ///
  /// In ru, this message translates to:
  /// **'{count} ч'**
  String feedHoursAgo(int count);

  /// No description provided for @feedDaysAgo.
  ///
  /// In ru, this message translates to:
  /// **'{count} д'**
  String feedDaysAgo(int count);

  /// No description provided for @searchHintChats.
  ///
  /// In ru, this message translates to:
  /// **'поиск по чатам'**
  String get searchHintChats;

  /// No description provided for @chatsMessagePrefixYou.
  ///
  /// In ru, this message translates to:
  /// **'Ты'**
  String get chatsMessagePrefixYou;

  /// No description provided for @timeJustNow.
  ///
  /// In ru, this message translates to:
  /// **'только что'**
  String get timeJustNow;

  /// No description provided for @today.
  ///
  /// In ru, this message translates to:
  /// **'сегодня'**
  String get today;

  /// No description provided for @timeYesterday.
  ///
  /// In ru, this message translates to:
  /// **'вчера'**
  String get timeYesterday;

  /// No description provided for @timeMinutesAgo.
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, one{{count} мин. назад} few{{count} мин. назад} many{{count} мин. назад} other{{count} мин. назад}}'**
  String timeMinutesAgo(num count);

  /// No description provided for @timeHoursAgo.
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, one{{count} ч. назад} few{{count} ч. назад} many{{count} ч. назад} other{{count} ч. назад}}'**
  String timeHoursAgo(num count);

  /// No description provided for @timeDaysAgo.
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, one{{count} дн. назад} few{{count} дня назад} many{{count} дней назад} other{{count} дней назад}}'**
  String timeDaysAgo(num count);

  /// No description provided for @failedToLoadChats.
  ///
  /// In ru, this message translates to:
  /// **'не удалось загрузить чаты'**
  String get failedToLoadChats;

  /// No description provided for @connectionConnecting.
  ///
  /// In ru, this message translates to:
  /// **'соединение…'**
  String get connectionConnecting;

  /// No description provided for @noChats.
  ///
  /// In ru, this message translates to:
  /// **'у вас нет чатов'**
  String get noChats;

  /// No description provided for @chatsNoSearchResults.
  ///
  /// In ru, this message translates to:
  /// **'ничего не нашли'**
  String get chatsNoSearchResults;

  /// No description provided for @chatsNoSavedSearchResults.
  ///
  /// In ru, this message translates to:
  /// **'В сохранённых чатах ничего не найдено'**
  String get chatsNoSavedSearchResults;

  /// No description provided for @chatsDeleteTitle.
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, =1{Удалить чат?} other{Удалить чаты?}}'**
  String chatsDeleteTitle(int count);

  /// No description provided for @chatsDeleteConfirmation.
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, =1{История удалится только у вас.} other{История выбранных чатов удалится только у вас.}}'**
  String chatsDeleteConfirmation(int count);

  /// No description provided for @chatsDeleteAccountChat.
  ///
  /// In ru, this message translates to:
  /// **'удалить чат'**
  String get chatsDeleteAccountChat;

  /// No description provided for @chatInputHint.
  ///
  /// In ru, this message translates to:
  /// **'введите сообщение'**
  String get chatInputHint;

  /// No description provided for @chatUserBlocked.
  ///
  /// In ru, this message translates to:
  /// **'пользователь заблокирован'**
  String get chatUserBlocked;

  /// No description provided for @chatOnlineStatus.
  ///
  /// In ru, this message translates to:
  /// **'в сети'**
  String get chatOnlineStatus;

  /// No description provided for @chatOfflineStatus.
  ///
  /// In ru, this message translates to:
  /// **'не в сети'**
  String get chatOfflineStatus;

  /// No description provided for @chatLastSeenToday.
  ///
  /// In ru, this message translates to:
  /// **'был(а) в {time}'**
  String chatLastSeenToday(Object time);

  /// No description provided for @chatLastSeenYesterday.
  ///
  /// In ru, this message translates to:
  /// **'был(а) вчера в {time}'**
  String chatLastSeenYesterday(Object time);

  /// No description provided for @chatLastSeenDate.
  ///
  /// In ru, this message translates to:
  /// **'был(а) {date} в {time}'**
  String chatLastSeenDate(Object date, Object time);

  /// No description provided for @chatAddPhoto.
  ///
  /// In ru, this message translates to:
  /// **'добавить фото'**
  String get chatAddPhoto;

  /// No description provided for @chatActionCamera.
  ///
  /// In ru, this message translates to:
  /// **'камера'**
  String get chatActionCamera;

  /// No description provided for @chatActionGallery.
  ///
  /// In ru, this message translates to:
  /// **'галерея'**
  String get chatActionGallery;

  /// No description provided for @chatActionLocation.
  ///
  /// In ru, this message translates to:
  /// **'локация'**
  String get chatActionLocation;

  /// No description provided for @chatSendFiles.
  ///
  /// In ru, this message translates to:
  /// **'отправить ({count})'**
  String chatSendFiles(Object count);

  /// No description provided for @chatSelectFiles.
  ///
  /// In ru, this message translates to:
  /// **'выберите файлы'**
  String get chatSelectFiles;

  /// No description provided for @noMessages.
  ///
  /// In ru, this message translates to:
  /// **'тут пока ничего нет'**
  String get noMessages;

  /// No description provided for @permissionDenied.
  ///
  /// In ru, this message translates to:
  /// **'разрешение отклонено'**
  String get permissionDenied;

  /// No description provided for @youMustAllowCameraPermission.
  ///
  /// In ru, this message translates to:
  /// **'чтобы сделать фото, необходимо разрешить доступ к камере в настройках приложения.'**
  String get youMustAllowCameraPermission;

  /// No description provided for @cancel.
  ///
  /// In ru, this message translates to:
  /// **'отмена'**
  String get cancel;

  /// No description provided for @settings.
  ///
  /// In ru, this message translates to:
  /// **'настроки'**
  String get settings;

  /// No description provided for @settingsTitle.
  ///
  /// In ru, this message translates to:
  /// **'настройки'**
  String get settingsTitle;

  /// No description provided for @settingsPrivacy.
  ///
  /// In ru, this message translates to:
  /// **'приватность'**
  String get settingsPrivacy;

  /// No description provided for @settingsVisibility.
  ///
  /// In ru, this message translates to:
  /// **'настройки видимости'**
  String get settingsVisibility;

  /// No description provided for @settingsLanguage.
  ///
  /// In ru, this message translates to:
  /// **'язык'**
  String get settingsLanguage;

  /// No description provided for @settingsHelp.
  ///
  /// In ru, this message translates to:
  /// **'помощь'**
  String get settingsHelp;

  /// No description provided for @settingsAbout.
  ///
  /// In ru, this message translates to:
  /// **'о приложении'**
  String get settingsAbout;

  /// No description provided for @settingsSocial.
  ///
  /// In ru, this message translates to:
  /// **'мы в соцсетях'**
  String get settingsSocial;

  /// No description provided for @settingsLogout.
  ///
  /// In ru, this message translates to:
  /// **'выход'**
  String get settingsLogout;

  /// No description provided for @settingsLogoutConfirmationTitle.
  ///
  /// In ru, this message translates to:
  /// **'выйти из аккаунта?'**
  String get settingsLogoutConfirmationTitle;

  /// No description provided for @settingsLogoutConfirmationContent.
  ///
  /// In ru, this message translates to:
  /// **'вы уверены, что хотите выйти из аккаунта?'**
  String get settingsLogoutConfirmationContent;

  /// No description provided for @settingsLogoutConfirm.
  ///
  /// In ru, this message translates to:
  /// **'выйти'**
  String get settingsLogoutConfirm;

  /// No description provided for @settingsDeleteAccount.
  ///
  /// In ru, this message translates to:
  /// **'удалить аккаунт'**
  String get settingsDeleteAccount;

  /// No description provided for @settingsDeleteAccountConfirmationTitle.
  ///
  /// In ru, this message translates to:
  /// **'Удалить аккаунт?'**
  String get settingsDeleteAccountConfirmationTitle;

  /// No description provided for @settingsDeleteAccountConfirmationContent.
  ///
  /// In ru, this message translates to:
  /// **'Аккаунт сразу станет недоступен и исчезнет из поиска. В течение 30 дней его можно восстановить, после этого профиль и личные данные будут окончательно удалены.'**
  String get settingsDeleteAccountConfirmationContent;

  /// No description provided for @settingsDeleteAccountConfirm.
  ///
  /// In ru, this message translates to:
  /// **'удалить'**
  String get settingsDeleteAccountConfirm;

  /// No description provided for @settingsBlacklist.
  ///
  /// In ru, this message translates to:
  /// **'чёрный список'**
  String get settingsBlacklist;

  /// No description provided for @settingsSearchByUsername.
  ///
  /// In ru, this message translates to:
  /// **'искать по никнейму'**
  String get settingsSearchByUsername;

  /// No description provided for @settingsSearchByPhone.
  ///
  /// In ru, this message translates to:
  /// **'искать по номеру'**
  String get settingsSearchByPhone;

  /// No description provided for @settingsSearchByName.
  ///
  /// In ru, this message translates to:
  /// **'искать по имени'**
  String get settingsSearchByName;

  /// No description provided for @settingsLastSeenVisibility.
  ///
  /// In ru, this message translates to:
  /// **'отображение времени захода'**
  String get settingsLastSeenVisibility;

  /// No description provided for @settingsLastSeenAll.
  ///
  /// In ru, this message translates to:
  /// **'все'**
  String get settingsLastSeenAll;

  /// No description provided for @settingsLastSeenFriends.
  ///
  /// In ru, this message translates to:
  /// **'только друзья'**
  String get settingsLastSeenFriends;

  /// No description provided for @settingsLastSeenNobody.
  ///
  /// In ru, this message translates to:
  /// **'никто'**
  String get settingsLastSeenNobody;

  /// No description provided for @settingsPrivacyChangeTitle.
  ///
  /// In ru, this message translates to:
  /// **'изменить видимость поиска?'**
  String get settingsPrivacyChangeTitle;

  /// No description provided for @settingsPrivacyChangeContent.
  ///
  /// In ru, this message translates to:
  /// **'Это изменит, смогут ли другие пользователи найти вас этим способом. Текущие друзья по-прежнему будут вас видеть.'**
  String get settingsPrivacyChangeContent;

  /// No description provided for @settingsPrivacyChangeConfirm.
  ///
  /// In ru, this message translates to:
  /// **'изменить'**
  String get settingsPrivacyChangeConfirm;

  /// No description provided for @settingsPrivacySaved.
  ///
  /// In ru, this message translates to:
  /// **'настройка приватности сохранена'**
  String get settingsPrivacySaved;

  /// No description provided for @settingsPrivacySaveFailed.
  ///
  /// In ru, this message translates to:
  /// **'не удалось сохранить настройку приватности'**
  String get settingsPrivacySaveFailed;

  /// No description provided for @settingsPrivacyLoadFailed.
  ///
  /// In ru, this message translates to:
  /// **'не удалось загрузить настройки приватности'**
  String get settingsPrivacyLoadFailed;

  /// No description provided for @settingsShareLocation.
  ///
  /// In ru, this message translates to:
  /// **'делиться гео'**
  String get settingsShareLocation;

  /// No description provided for @settingsShareDistance.
  ///
  /// In ru, this message translates to:
  /// **'показывать расстояние'**
  String get settingsShareDistance;

  /// No description provided for @settingsFriendsSeeGeo.
  ///
  /// In ru, this message translates to:
  /// **'видят твоё точное гео'**
  String get settingsFriendsSeeGeo;

  /// No description provided for @settingsLanguageRussian.
  ///
  /// In ru, this message translates to:
  /// **'русский'**
  String get settingsLanguageRussian;

  /// No description provided for @settingsLanguageEnglish.
  ///
  /// In ru, this message translates to:
  /// **'english'**
  String get settingsLanguageEnglish;

  /// No description provided for @settingsLanguageSaved.
  ///
  /// In ru, this message translates to:
  /// **'язык сохранён'**
  String get settingsLanguageSaved;

  /// No description provided for @settingsLanguageSaveFailed.
  ///
  /// In ru, this message translates to:
  /// **'не удалось сохранить язык'**
  String get settingsLanguageSaveFailed;

  /// No description provided for @settingsSupportEmail.
  ///
  /// In ru, this message translates to:
  /// **'написать на почту'**
  String get settingsSupportEmail;

  /// No description provided for @settingsCopyEmail.
  ///
  /// In ru, this message translates to:
  /// **'скопировать почту'**
  String get settingsCopyEmail;

  /// No description provided for @settingsEmailCopied.
  ///
  /// In ru, this message translates to:
  /// **'почта скопирована'**
  String get settingsEmailCopied;

  /// No description provided for @settingsPublicContentUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'информация пока недоступна'**
  String get settingsPublicContentUnavailable;

  /// No description provided for @settingsSearchBlacklist.
  ///
  /// In ru, this message translates to:
  /// **'поиск'**
  String get settingsSearchBlacklist;

  /// No description provided for @settingsNobodyHere.
  ///
  /// In ru, this message translates to:
  /// **'тут никого нет'**
  String get settingsNobodyHere;

  /// No description provided for @settingsBlacklistLoadFailed.
  ///
  /// In ru, this message translates to:
  /// **'не удалось загрузить черный список'**
  String get settingsBlacklistLoadFailed;

  /// No description provided for @settingsComingSoon.
  ///
  /// In ru, this message translates to:
  /// **'скоро'**
  String get settingsComingSoon;

  /// No description provided for @accountDeletionPendingTitle.
  ///
  /// In ru, this message translates to:
  /// **'Аккаунт удаляется'**
  String get accountDeletionPendingTitle;

  /// No description provided for @accountDeletionPendingDescription.
  ///
  /// In ru, this message translates to:
  /// **'Вы запросили удаление аккаунта. Его можно восстановить в течение 30 дней.'**
  String get accountDeletionPendingDescription;

  /// No description provided for @accountDeletionExpiredTitle.
  ///
  /// In ru, this message translates to:
  /// **'Срок восстановления истёк'**
  String get accountDeletionExpiredTitle;

  /// No description provided for @accountDeletionExpiredDescription.
  ///
  /// In ru, this message translates to:
  /// **'Период восстановления завершён. Аккаунт скоро будет удалён без возможности восстановления.'**
  String get accountDeletionExpiredDescription;

  /// No description provided for @accountDeletionRestore.
  ///
  /// In ru, this message translates to:
  /// **'восстановить аккаунт'**
  String get accountDeletionRestore;

  /// No description provided for @accountDeletionRestoreFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось восстановить аккаунт. Попробуйте ещё раз.'**
  String get accountDeletionRestoreFailed;

  /// No description provided for @accountDeletionRequestFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось начать удаление аккаунта. Проверьте интернет и попробуйте ещё раз.'**
  String get accountDeletionRequestFailed;

  /// No description provided for @accountDeletionSurveyTitle.
  ///
  /// In ru, this message translates to:
  /// **'Удаление аккаунта'**
  String get accountDeletionSurveyTitle;

  /// No description provided for @accountDeletionSurveyDescription.
  ///
  /// In ru, this message translates to:
  /// **'Помогите нам понять, что можно улучшить.'**
  String get accountDeletionSurveyDescription;

  /// No description provided for @accountDeletionSurveyReasonsTitle.
  ///
  /// In ru, this message translates to:
  /// **'Почему вы хотите удалить аккаунт?'**
  String get accountDeletionSurveyReasonsTitle;

  /// No description provided for @accountDeletionSurveyReasonsRequired.
  ///
  /// In ru, this message translates to:
  /// **'Выберите хотя бы одну причину'**
  String get accountDeletionSurveyReasonsRequired;

  /// No description provided for @accountDeletionReasonAds.
  ///
  /// In ru, this message translates to:
  /// **'Много рекламы'**
  String get accountDeletionReasonAds;

  /// No description provided for @accountDeletionReasonNewAccount.
  ///
  /// In ru, this message translates to:
  /// **'Хочу создать новый аккаунт'**
  String get accountDeletionReasonNewAccount;

  /// No description provided for @accountDeletionReasonSafety.
  ///
  /// In ru, this message translates to:
  /// **'Безопасность'**
  String get accountDeletionReasonSafety;

  /// No description provided for @accountDeletionReasonFewPeople.
  ///
  /// In ru, this message translates to:
  /// **'Мало людей'**
  String get accountDeletionReasonFewPeople;

  /// No description provided for @accountDeletionReasonNoLongerChat.
  ///
  /// In ru, this message translates to:
  /// **'Больше не хочу общаться'**
  String get accountDeletionReasonNoLongerChat;

  /// No description provided for @accountDeletionReasonTechnicalProblems.
  ///
  /// In ru, this message translates to:
  /// **'Технические проблемы'**
  String get accountDeletionReasonTechnicalProblems;

  /// No description provided for @accountDeletionReasonOther.
  ///
  /// In ru, this message translates to:
  /// **'Другое'**
  String get accountDeletionReasonOther;

  /// No description provided for @accountDeletionSurveyFeedbackLabel.
  ///
  /// In ru, this message translates to:
  /// **'Расскажите почему'**
  String get accountDeletionSurveyFeedbackLabel;

  /// No description provided for @accountDeletionSurveyFeedbackHint.
  ///
  /// In ru, this message translates to:
  /// **'Необязательно'**
  String get accountDeletionSurveyFeedbackHint;

  /// No description provided for @accountDeletionSurveyCancel.
  ///
  /// In ru, this message translates to:
  /// **'отменить'**
  String get accountDeletionSurveyCancel;

  /// No description provided for @accountDeletionSurveyContinue.
  ///
  /// In ru, this message translates to:
  /// **'продолжить'**
  String get accountDeletionSurveyContinue;

  /// No description provided for @accountDeletionConfirmationTitle.
  ///
  /// In ru, this message translates to:
  /// **'Удалить аккаунт?'**
  String get accountDeletionConfirmationTitle;

  /// No description provided for @accountDeletionConfirmationDescription.
  ///
  /// In ru, this message translates to:
  /// **'Аккаунт сразу станет недоступен и исчезнет из поиска. В течение 30 дней его можно восстановить, после этого профиль и личные данные будут окончательно удалены.'**
  String get accountDeletionConfirmationDescription;

  /// No description provided for @accountDeletionConfirmationDelete.
  ///
  /// In ru, this message translates to:
  /// **'удалить'**
  String get accountDeletionConfirmationDelete;

  /// No description provided for @settingsTerms.
  ///
  /// In ru, this message translates to:
  /// **'пользовательское соглашение'**
  String get settingsTerms;

  /// No description provided for @settingsPrivacyPolicy.
  ///
  /// In ru, this message translates to:
  /// **'политика конфиденциальности'**
  String get settingsPrivacyPolicy;

  /// No description provided for @photoHasBeenSavedToGallery.
  ///
  /// In ru, this message translates to:
  /// **'фото сохранено в галерею'**
  String get photoHasBeenSavedToGallery;

  /// No description provided for @failedToSavePhoto.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось сохранить фото'**
  String get failedToSavePhoto;

  /// No description provided for @repeat.
  ///
  /// In ru, this message translates to:
  /// **'повторить'**
  String get repeat;

  /// No description provided for @locationConfirmation.
  ///
  /// In ru, this message translates to:
  /// **'Вы точно хотите отправить своё местоположение пользователю {name}?'**
  String locationConfirmation(Object name);

  /// No description provided for @locationConfirmationDescription.
  ///
  /// In ru, this message translates to:
  /// **'Поделиться местоположением?'**
  String get locationConfirmationDescription;

  /// No description provided for @locationShare.
  ///
  /// In ru, this message translates to:
  /// **'Отправить'**
  String get locationShare;

  /// No description provided for @locationDisabled.
  ///
  /// In ru, this message translates to:
  /// **'Геолокация выключена'**
  String get locationDisabled;

  /// No description provided for @locationEnableDescription.
  ///
  /// In ru, this message translates to:
  /// **'Включите геолокацию в настройках устройства, чтобы отправить местоположение.'**
  String get locationEnableDescription;

  /// No description provided for @locationPermissionDenied.
  ///
  /// In ru, this message translates to:
  /// **'Нет доступа к геолокации'**
  String get locationPermissionDenied;

  /// No description provided for @locationPermissionSettingsDescription.
  ///
  /// In ru, this message translates to:
  /// **'Разрешите доступ к геолокации в настройках приложения.'**
  String get locationPermissionSettingsDescription;

  /// No description provided for @notificationsPermissionReminderTitle.
  ///
  /// In ru, this message translates to:
  /// **'Включите уведомления'**
  String get notificationsPermissionReminderTitle;

  /// No description provided for @notificationsPermissionReminderContent.
  ///
  /// In ru, this message translates to:
  /// **'Разрешите уведомления в настройках, чтобы не пропускать сообщения и заявки в друны.'**
  String get notificationsPermissionReminderContent;

  /// No description provided for @locationPermissionReminderTitle.
  ///
  /// In ru, this message translates to:
  /// **'Разрешите геолокацию'**
  String get locationPermissionReminderTitle;

  /// No description provided for @locationPermissionReminderContent.
  ///
  /// In ru, this message translates to:
  /// **'Разрешите доступ к геолокации, чтобы друны могли видеть ваше последнее местоположение.'**
  String get locationPermissionReminderContent;

  /// No description provided for @locationServiceReminderContent.
  ///
  /// In ru, this message translates to:
  /// **'Включите геолокацию на устройстве, чтобы друны могли видеть ваше последнее местоположение.'**
  String get locationServiceReminderContent;

  /// No description provided for @locationMessageYou.
  ///
  /// In ru, this message translates to:
  /// **'Вы поделились местоположением'**
  String get locationMessageYou;

  /// No description provided for @locationMessageIncoming.
  ///
  /// In ru, this message translates to:
  /// **'Вам отправили местоположение'**
  String get locationMessageIncoming;

  /// No description provided for @locationOpenError.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось открыть приложение с картой'**
  String get locationOpenError;

  /// No description provided for @microphonePermissionDenied.
  ///
  /// In ru, this message translates to:
  /// **'Нет доступа к микрофону'**
  String get microphonePermissionDenied;

  /// No description provided for @microphonePermissionSettingsDescription.
  ///
  /// In ru, this message translates to:
  /// **'Разрешите доступ к микрофону в настройках приложения, чтобы записывать голосовые сообщения.'**
  String get microphonePermissionSettingsDescription;

  /// No description provided for @voiceRecordingExitTitle.
  ///
  /// In ru, this message translates to:
  /// **'Сбросить голосовое сообщение?'**
  String get voiceRecordingExitTitle;

  /// No description provided for @voiceRecordingExitDescription.
  ///
  /// In ru, this message translates to:
  /// **'Запись будет удалена без возможности восстановления.'**
  String get voiceRecordingExitDescription;

  /// No description provided for @chatActionCopy.
  ///
  /// In ru, this message translates to:
  /// **'Копировать'**
  String get chatActionCopy;

  /// No description provided for @chatActionDelete.
  ///
  /// In ru, this message translates to:
  /// **'Удалить'**
  String get chatActionDelete;

  /// No description provided for @chatActionReply.
  ///
  /// In ru, this message translates to:
  /// **'Ответить'**
  String get chatActionReply;

  /// No description provided for @chatReplyingTo.
  ///
  /// In ru, this message translates to:
  /// **'В ответ {name}'**
  String chatReplyingTo(Object name);

  /// No description provided for @chatReplyYou.
  ///
  /// In ru, this message translates to:
  /// **'Вы'**
  String get chatReplyYou;

  /// No description provided for @chatReplyPhoto.
  ///
  /// In ru, this message translates to:
  /// **'Фотография'**
  String get chatReplyPhoto;

  /// No description provided for @chatReplyAudio.
  ///
  /// In ru, this message translates to:
  /// **'Аудиосообщение'**
  String get chatReplyAudio;

  /// No description provided for @chatReplyLocation.
  ///
  /// In ru, this message translates to:
  /// **'Местоположение'**
  String get chatReplyLocation;

  /// No description provided for @readReceiptToday.
  ///
  /// In ru, this message translates to:
  /// **'Прочитано сегодня в {time}'**
  String readReceiptToday(Object time);

  /// No description provided for @readReceiptYesterday.
  ///
  /// In ru, this message translates to:
  /// **'Прочитано вчера в {time}'**
  String readReceiptYesterday(Object time);

  /// No description provided for @readReceiptDate.
  ///
  /// In ru, this message translates to:
  /// **'Прочитано {date} в {time}'**
  String readReceiptDate(Object date, Object time);

  /// No description provided for @voiceRecordingExitStay.
  ///
  /// In ru, this message translates to:
  /// **'Остаться'**
  String get voiceRecordingExitStay;

  /// No description provided for @voiceRecordingExitDiscard.
  ///
  /// In ru, this message translates to:
  /// **'Сбросить'**
  String get voiceRecordingExitDiscard;

  /// No description provided for @authWelcomeTitle.
  ///
  /// In ru, this message translates to:
  /// **'Добро пожаловать'**
  String get authWelcomeTitle;

  /// No description provided for @authSignInWith.
  ///
  /// In ru, this message translates to:
  /// **'Войти с помощью'**
  String get authSignInWith;

  /// No description provided for @authWelcomeDescription.
  ///
  /// In ru, this message translates to:
  /// **'Общайтесь, делитесь моментами и оставайтесь на связи с близкими.'**
  String get authWelcomeDescription;

  /// No description provided for @authContinueWithYandex.
  ///
  /// In ru, this message translates to:
  /// **'Продолжить с Яндекс ID'**
  String get authContinueWithYandex;

  /// No description provided for @authConsentHint.
  ///
  /// In ru, this message translates to:
  /// **'При первом входе мы перенесём доступные данные профиля из Яндекс ID.'**
  String get authConsentHint;

  /// No description provided for @authConsentPrefix.
  ///
  /// In ru, this message translates to:
  /// **'При входе или регистрации вы принимаете'**
  String get authConsentPrefix;

  /// No description provided for @authSignInFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось войти через Яндекс ID. Попробуйте ещё раз.'**
  String get authSignInFailed;

  /// No description provided for @authProfileSetupTitle.
  ///
  /// In ru, this message translates to:
  /// **'Завершение регистрации'**
  String get authProfileSetupTitle;

  /// No description provided for @authProfileSetupDescription.
  ///
  /// In ru, this message translates to:
  /// **'Проверьте данные из Яндекс ID и заполните недостающие поля.'**
  String get authProfileSetupDescription;

  /// No description provided for @authOnboardingNameTitle.
  ///
  /// In ru, this message translates to:
  /// **'как тебя зовут?'**
  String get authOnboardingNameTitle;

  /// No description provided for @authOnboardingBirthDateTitle.
  ///
  /// In ru, this message translates to:
  /// **'а когда др?'**
  String get authOnboardingBirthDateTitle;

  /// No description provided for @authOnboardingBirthDateHint.
  ///
  /// In ru, this message translates to:
  /// **'покажем только возраст'**
  String get authOnboardingBirthDateHint;

  /// No description provided for @authOnboardingGenderTitle.
  ///
  /// In ru, this message translates to:
  /// **'кто ты?'**
  String get authOnboardingGenderTitle;

  /// No description provided for @authOnboardingAvatarTitle.
  ///
  /// In ru, this message translates to:
  /// **'добавим аву?'**
  String get authOnboardingAvatarTitle;

  /// No description provided for @authOnboardingUsernameTitle.
  ///
  /// In ru, this message translates to:
  /// **'придумай тег.'**
  String get authOnboardingUsernameTitle;

  /// No description provided for @authOnboardingUsernameHint.
  ///
  /// In ru, this message translates to:
  /// **'это уникальное имя пользователя'**
  String get authOnboardingUsernameHint;

  /// No description provided for @authOnboardingBioTitle.
  ///
  /// In ru, this message translates to:
  /// **'напиши о себе'**
  String get authOnboardingBioTitle;

  /// No description provided for @authOnboardingBioLabel.
  ///
  /// In ru, this message translates to:
  /// **'о себе'**
  String get authOnboardingBioLabel;

  /// No description provided for @authOnboardingBioHint.
  ///
  /// In ru, this message translates to:
  /// **'напишите немного о себе'**
  String get authOnboardingBioHint;

  /// No description provided for @authOnboardingSkip.
  ///
  /// In ru, this message translates to:
  /// **'скип'**
  String get authOnboardingSkip;

  /// No description provided for @authOnboardingReset.
  ///
  /// In ru, this message translates to:
  /// **'Сбросить'**
  String get authOnboardingReset;

  /// No description provided for @authAddImage.
  ///
  /// In ru, this message translates to:
  /// **'Добавить изображение'**
  String get authAddImage;

  /// No description provided for @authOnboardingComplete.
  ///
  /// In ru, this message translates to:
  /// **'Завершить'**
  String get authOnboardingComplete;

  /// No description provided for @authBirthDateDay.
  ///
  /// In ru, this message translates to:
  /// **'ДД'**
  String get authBirthDateDay;

  /// No description provided for @authBirthDateMonth.
  ///
  /// In ru, this message translates to:
  /// **'ММ'**
  String get authBirthDateMonth;

  /// No description provided for @authBirthDateYear.
  ///
  /// In ru, this message translates to:
  /// **'ГГГГ'**
  String get authBirthDateYear;

  /// No description provided for @authDisplayNameLabel.
  ///
  /// In ru, this message translates to:
  /// **'имя'**
  String get authDisplayNameLabel;

  /// No description provided for @authDisplayNameHint.
  ///
  /// In ru, this message translates to:
  /// **'как тебя звать?'**
  String get authDisplayNameHint;

  /// No description provided for @authInputTooLong.
  ///
  /// In ru, this message translates to:
  /// **'слишком длинный'**
  String get authInputTooLong;

  /// No description provided for @authUsernameLabel.
  ///
  /// In ru, this message translates to:
  /// **'Username'**
  String get authUsernameLabel;

  /// No description provided for @authUsernameHelper.
  ///
  /// In ru, this message translates to:
  /// **'От 3 до 24 латинских букв, цифр или _. Можно оставить автоматически созданный.'**
  String get authUsernameHelper;

  /// No description provided for @authBirthDateLabel.
  ///
  /// In ru, this message translates to:
  /// **'Дата рождения'**
  String get authBirthDateLabel;

  /// No description provided for @authBirthDatePlaceholder.
  ///
  /// In ru, this message translates to:
  /// **'Выберите дату'**
  String get authBirthDatePlaceholder;

  /// No description provided for @authAcceptDocuments.
  ///
  /// In ru, this message translates to:
  /// **'Я принимаю условия использования сервиса'**
  String get authAcceptDocuments;

  /// No description provided for @authTermsOfService.
  ///
  /// In ru, this message translates to:
  /// **'Пользовательское соглашение'**
  String get authTermsOfService;

  /// No description provided for @authDocumentsAnd.
  ///
  /// In ru, this message translates to:
  /// **'и'**
  String get authDocumentsAnd;

  /// No description provided for @authPrivacyPolicy.
  ///
  /// In ru, this message translates to:
  /// **'Политику конфиденциальности'**
  String get authPrivacyPolicy;

  /// No description provided for @authCompleteRegistration.
  ///
  /// In ru, this message translates to:
  /// **'Завершить регистрацию'**
  String get authCompleteRegistration;

  /// No description provided for @authNameRequired.
  ///
  /// In ru, this message translates to:
  /// **'Укажите имя'**
  String get authNameRequired;

  /// No description provided for @authNameInvalid.
  ///
  /// In ru, this message translates to:
  /// **'Имя должно содержать от 2 до 30 символов'**
  String get authNameInvalid;

  /// No description provided for @authBirthDateRequired.
  ///
  /// In ru, this message translates to:
  /// **'Укажите дату рождения'**
  String get authBirthDateRequired;

  /// No description provided for @authBirthDateInvalid.
  ///
  /// In ru, this message translates to:
  /// **'Введите корректную дату рождения. Вам должно быть не менее 14 лет.'**
  String get authBirthDateInvalid;

  /// No description provided for @authDocumentsRequired.
  ///
  /// In ru, this message translates to:
  /// **'Необходимо принять соглашение и политику конфиденциальности'**
  String get authDocumentsRequired;

  /// No description provided for @authUsernameTaken.
  ///
  /// In ru, this message translates to:
  /// **'Этот username уже занят'**
  String get authUsernameTaken;

  /// No description provided for @authUsernameInvalid.
  ///
  /// In ru, this message translates to:
  /// **'Username должен содержать от 3 до 24 латинских букв, цифр или _'**
  String get authUsernameInvalid;

  /// No description provided for @authUsernameCharactersOnly.
  ///
  /// In ru, this message translates to:
  /// **'только a-z, 0-9 и _'**
  String get authUsernameCharactersOnly;

  /// No description provided for @authUsernameTooShort.
  ///
  /// In ru, this message translates to:
  /// **'минимум 3 символа'**
  String get authUsernameTooShort;

  /// No description provided for @authProfileSaveFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось сохранить профиль. Попробуйте ещё раз.'**
  String get authProfileSaveFailed;

  /// No description provided for @authLoadFailedTitle.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось загрузить профиль'**
  String get authLoadFailedTitle;

  /// No description provided for @authLoadFailedDescription.
  ///
  /// In ru, this message translates to:
  /// **'Проверьте подключение и повторите попытку.'**
  String get authLoadFailedDescription;

  /// No description provided for @authSignOut.
  ///
  /// In ru, this message translates to:
  /// **'Выйти'**
  String get authSignOut;

  /// No description provided for @authBannedTitle.
  ///
  /// In ru, this message translates to:
  /// **'Пользователь забанен'**
  String get authBannedTitle;

  /// No description provided for @authBannedDescription.
  ///
  /// In ru, this message translates to:
  /// **'Доступ к приложению ограничен.'**
  String get authBannedDescription;

  /// No description provided for @authBannedSupport.
  ///
  /// In ru, this message translates to:
  /// **'Если вы считаете это ошибкой, напишите в поддержку: {email}'**
  String authBannedSupport(String email);

  /// No description provided for @authBack.
  ///
  /// In ru, this message translates to:
  /// **'Назад'**
  String get authBack;

  /// No description provided for @notificationsChannelName.
  ///
  /// In ru, this message translates to:
  /// **'Сообщения'**
  String get notificationsChannelName;

  /// No description provided for @notificationsChannelDescription.
  ///
  /// In ru, this message translates to:
  /// **'Новые сообщения в чатах'**
  String get notificationsChannelDescription;

  /// No description provided for @notificationYou.
  ///
  /// In ru, this message translates to:
  /// **'Ты'**
  String get notificationYou;

  /// No description provided for @notificationAppTitle.
  ///
  /// In ru, this message translates to:
  /// **'Yap chat'**
  String get notificationAppTitle;

  /// No description provided for @notificationNewMessage.
  ///
  /// In ru, this message translates to:
  /// **'Новое сообщение'**
  String get notificationNewMessage;

  /// No description provided for @notificationNewFriendRequest.
  ///
  /// In ru, this message translates to:
  /// **'Новая заявка в друны'**
  String get notificationNewFriendRequest;

  /// No description provided for @notificationPhoto.
  ///
  /// In ru, this message translates to:
  /// **'Фотография'**
  String get notificationPhoto;

  /// No description provided for @notificationAudio.
  ///
  /// In ru, this message translates to:
  /// **'Голосовое сообщение'**
  String get notificationAudio;

  /// No description provided for @notificationLocation.
  ///
  /// In ru, this message translates to:
  /// **'Местоположение'**
  String get notificationLocation;

  /// No description provided for @chatsNotificationsEnabled.
  ///
  /// In ru, this message translates to:
  /// **'Уведомления включены'**
  String get chatsNotificationsEnabled;

  /// No description provided for @chatsNotificationsDisabled.
  ///
  /// In ru, this message translates to:
  /// **'Уведомления отключены'**
  String get chatsNotificationsDisabled;

  /// No description provided for @chatsActionCompleted.
  ///
  /// In ru, this message translates to:
  /// **'Действие выполнено'**
  String get chatsActionCompleted;

  /// No description provided for @chatsLimitTitle.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось начать чат'**
  String get chatsLimitTitle;

  /// No description provided for @chatsLimitContent.
  ///
  /// In ru, this message translates to:
  /// **'В списке уже {limit} или больше чатов. Удалите ненужные чаты, затем попробуйте снова. В существующих чатах можно продолжать общаться.'**
  String chatsLimitContent(int limit);

  /// No description provided for @chatsLimitDismiss.
  ///
  /// In ru, this message translates to:
  /// **'Понятно'**
  String get chatsLimitDismiss;

  /// No description provided for @chatImagesPartiallySent.
  ///
  /// In ru, this message translates to:
  /// **'Некоторые фотографии не удалось добавить. Они остались выбранными — попробуйте ещё раз.'**
  String get chatImagesPartiallySent;

  /// No description provided for @chatsSelectionLimit.
  ///
  /// In ru, this message translates to:
  /// **'Можно выбрать не больше {limit} чатов'**
  String chatsSelectionLimit(int limit);

  /// No description provided for @chatsActionFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось выполнить действие. Проверьте подключение к интернету'**
  String get chatsActionFailed;

  /// No description provided for @newChatTitle.
  ///
  /// In ru, this message translates to:
  /// **'написать'**
  String get newChatTitle;

  /// No description provided for @newChatFindUser.
  ///
  /// In ru, this message translates to:
  /// **'найти пользователя'**
  String get newChatFindUser;

  /// No description provided for @friendsTabFriends.
  ///
  /// In ru, this message translates to:
  /// **'друны'**
  String get friendsTabFriends;

  /// No description provided for @friendsTabRequests.
  ///
  /// In ru, this message translates to:
  /// **'заявки'**
  String get friendsTabRequests;

  /// No description provided for @friendsAll.
  ///
  /// In ru, this message translates to:
  /// **'все друны'**
  String get friendsAll;

  /// No description provided for @friendsOutgoing.
  ///
  /// In ru, this message translates to:
  /// **'исходящие'**
  String get friendsOutgoing;

  /// No description provided for @friendsIncoming.
  ///
  /// In ru, this message translates to:
  /// **'входящие'**
  String get friendsIncoming;

  /// No description provided for @friendsSearchHint.
  ///
  /// In ru, this message translates to:
  /// **'поиск'**
  String get friendsSearchHint;

  /// No description provided for @friendsEmpty.
  ///
  /// In ru, this message translates to:
  /// **'друзей пока нет воспользуйтесь кнопкой сверху'**
  String get friendsEmpty;

  /// No description provided for @friendsRequestsEmpty.
  ///
  /// In ru, this message translates to:
  /// **'заявок пока нет'**
  String get friendsRequestsEmpty;

  /// No description provided for @friendsNoSearchResults.
  ///
  /// In ru, this message translates to:
  /// **'ничего не нашли'**
  String get friendsNoSearchResults;

  /// No description provided for @friendsLoadFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось загрузить друнов'**
  String get friendsLoadFailed;

  /// No description provided for @friendsActionFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось выполнить действие'**
  String get friendsActionFailed;

  /// No description provided for @friendsCancelRequest.
  ///
  /// In ru, this message translates to:
  /// **'отменить'**
  String get friendsCancelRequest;

  /// No description provided for @friendsCount.
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, one{{count} друг} few{{count} друга} many{{count} друзей} other{{count} друзей}}'**
  String friendsCount(int count);

  /// No description provided for @friendsAddTitle.
  ///
  /// In ru, this message translates to:
  /// **'добавить'**
  String get friendsAddTitle;

  /// No description provided for @friendsAddContacts.
  ///
  /// In ru, this message translates to:
  /// **'из контактов'**
  String get friendsAddContacts;

  /// No description provided for @friendsAddByUsername.
  ///
  /// In ru, this message translates to:
  /// **'поиск по никнейму'**
  String get friendsAddByUsername;

  /// No description provided for @friendsAddByUsernameTitle.
  ///
  /// In ru, this message translates to:
  /// **'добавить по никнейму'**
  String get friendsAddByUsernameTitle;

  /// No description provided for @friendsUsernameLabel.
  ///
  /// In ru, this message translates to:
  /// **'никнейм'**
  String get friendsUsernameLabel;

  /// No description provided for @friendsUsernameHint.
  ///
  /// In ru, this message translates to:
  /// **'введи никнейм'**
  String get friendsUsernameHint;

  /// No description provided for @friendsUsernameSearch.
  ///
  /// In ru, this message translates to:
  /// **'искать'**
  String get friendsUsernameSearch;

  /// No description provided for @friendsUsernameNotFound.
  ///
  /// In ru, this message translates to:
  /// **'не удалось найти'**
  String get friendsUsernameNotFound;

  /// No description provided for @friendsUsernameTooLong.
  ///
  /// In ru, this message translates to:
  /// **'никнейм слишком длинный'**
  String get friendsUsernameTooLong;

  /// No description provided for @friendsUsernameCharactersOnly.
  ///
  /// In ru, this message translates to:
  /// **'только a-z, 0-9 и _'**
  String get friendsUsernameCharactersOnly;

  /// No description provided for @friendsAddByPhone.
  ///
  /// In ru, this message translates to:
  /// **'по номеру телефона'**
  String get friendsAddByPhone;

  /// No description provided for @friendsAddByPhoneTitle.
  ///
  /// In ru, this message translates to:
  /// **'добавить по номеру телефона'**
  String get friendsAddByPhoneTitle;

  /// No description provided for @friendsPhoneLabel.
  ///
  /// In ru, this message translates to:
  /// **'номер телефона'**
  String get friendsPhoneLabel;

  /// No description provided for @friendsPhoneHint.
  ///
  /// In ru, this message translates to:
  /// **'введи номер телефона'**
  String get friendsPhoneHint;

  /// No description provided for @friendsPhoneTooLong.
  ///
  /// In ru, this message translates to:
  /// **'номер слишком длинный'**
  String get friendsPhoneTooLong;

  /// No description provided for @friendsPhoneInvalid.
  ///
  /// In ru, this message translates to:
  /// **'введите корректный номер'**
  String get friendsPhoneInvalid;

  /// No description provided for @friendsAddInviteMore.
  ///
  /// In ru, this message translates to:
  /// **'позови ещё больше друзей'**
  String get friendsAddInviteMore;

  /// No description provided for @friendsAddSocialNetworks.
  ///
  /// In ru, this message translates to:
  /// **'из соцсетей'**
  String get friendsAddSocialNetworks;

  /// No description provided for @friendsAddComingSoon.
  ///
  /// In ru, this message translates to:
  /// **'скоро'**
  String get friendsAddComingSoon;

  /// No description provided for @friendsContactsTitle.
  ///
  /// In ru, this message translates to:
  /// **'контакты'**
  String get friendsContactsTitle;

  /// No description provided for @friendsContactsEmpty.
  ///
  /// In ru, this message translates to:
  /// **'в адресной книге нет контактов с номерами'**
  String get friendsContactsEmpty;

  /// No description provided for @friendsContactsLoadFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось загрузить контакты'**
  String get friendsContactsLoadFailed;

  /// No description provided for @friendsContactsNotRegistered.
  ///
  /// In ru, this message translates to:
  /// **'ещё не в Пуньк'**
  String get friendsContactsNotRegistered;

  /// No description provided for @friendsContactsChecking.
  ///
  /// In ru, this message translates to:
  /// **'проверяем…'**
  String get friendsContactsChecking;

  /// No description provided for @friendsContactsUnableToCheck.
  ///
  /// In ru, this message translates to:
  /// **'не удалось проверить'**
  String get friendsContactsUnableToCheck;

  /// No description provided for @friendsContactsFriendCountHidden.
  ///
  /// In ru, this message translates to:
  /// **'количество друзей скрыто'**
  String get friendsContactsFriendCountHidden;

  /// No description provided for @friendsContactsInvite.
  ///
  /// In ru, this message translates to:
  /// **'пригласить'**
  String get friendsContactsInvite;

  /// No description provided for @friendsContactsPermissionTitle.
  ///
  /// In ru, this message translates to:
  /// **'Нет доступа к контактам'**
  String get friendsContactsPermissionTitle;

  /// No description provided for @friendsContactsPermissionDescription.
  ///
  /// In ru, this message translates to:
  /// **'Разрешите доступ к контактам в настройках приложения.'**
  String get friendsContactsPermissionDescription;

  /// No description provided for @friendsContactsInviteText.
  ///
  /// In ru, this message translates to:
  /// **'Я тебя пунькну! Пуньк-пунькну в Пуньк! Никнейм @{username} Жми!'**
  String friendsContactsInviteText(String username);

  /// No description provided for @friendsContactsInviteTextWithoutUsername.
  ///
  /// In ru, this message translates to:
  /// **'Присоединяйся ко мне в Пуньк!'**
  String get friendsContactsInviteTextWithoutUsername;

  /// No description provided for @friendsSocialTelegram.
  ///
  /// In ru, this message translates to:
  /// **'Telegram'**
  String get friendsSocialTelegram;

  /// No description provided for @friendsSocialVk.
  ///
  /// In ru, this message translates to:
  /// **'VK'**
  String get friendsSocialVk;

  /// No description provided for @friendsSocialWhatsapp.
  ///
  /// In ru, this message translates to:
  /// **'WhatsApp'**
  String get friendsSocialWhatsapp;

  /// No description provided for @friendsUserSearchHint.
  ///
  /// In ru, this message translates to:
  /// **'поиск по username'**
  String get friendsUserSearchHint;

  /// No description provided for @friendsSearchPrompt.
  ///
  /// In ru, this message translates to:
  /// **'найдите друна по username или имени'**
  String get friendsSearchPrompt;

  /// No description provided for @friendsUserSearchFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось выполнить поиск'**
  String get friendsUserSearchFailed;

  /// No description provided for @friendsAlreadyAdded.
  ///
  /// In ru, this message translates to:
  /// **'уже в друнах'**
  String get friendsAlreadyAdded;

  /// No description provided for @friendsRequestSent.
  ///
  /// In ru, this message translates to:
  /// **'заявка отправлена'**
  String get friendsRequestSent;

  /// No description provided for @friendsRequestIncoming.
  ///
  /// In ru, this message translates to:
  /// **'ответьте в заявках'**
  String get friendsRequestIncoming;

  /// No description provided for @friendsGlobalSearch.
  ///
  /// In ru, this message translates to:
  /// **'глобальный поиск'**
  String get friendsGlobalSearch;

  /// No description provided for @friendsAddTemporarilyUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'Поиск на этой странице временно недоступен'**
  String get friendsAddTemporarilyUnavailable;

  /// No description provided for @friendsLocationUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'Друг ещё не делился геопозицией'**
  String get friendsLocationUnavailable;

  /// No description provided for @friendsChatOpenFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось открыть чат'**
  String get friendsChatOpenFailed;

  /// No description provided for @notificationFriendRequest.
  ///
  /// In ru, this message translates to:
  /// **'отправил(а) вам заявку в друны'**
  String get notificationFriendRequest;

  /// No description provided for @profileEditTitle.
  ///
  /// In ru, this message translates to:
  /// **'Редактирование'**
  String get profileEditTitle;

  /// No description provided for @profileSave.
  ///
  /// In ru, this message translates to:
  /// **'Сохранить'**
  String get profileSave;

  /// No description provided for @profileUsernameLabel.
  ///
  /// In ru, this message translates to:
  /// **'никнейм'**
  String get profileUsernameLabel;

  /// No description provided for @profileUsernameHint.
  ///
  /// In ru, this message translates to:
  /// **'введите никнейм'**
  String get profileUsernameHint;

  /// No description provided for @profileNameLabel.
  ///
  /// In ru, this message translates to:
  /// **'имя'**
  String get profileNameLabel;

  /// No description provided for @profileNameHint.
  ///
  /// In ru, this message translates to:
  /// **'как тебя звать?'**
  String get profileNameHint;

  /// No description provided for @profileBioLabel.
  ///
  /// In ru, this message translates to:
  /// **'био'**
  String get profileBioLabel;

  /// No description provided for @profileBioHint.
  ///
  /// In ru, this message translates to:
  /// **'напишите немного о себе'**
  String get profileBioHint;

  /// No description provided for @profileGenderLabel.
  ///
  /// In ru, this message translates to:
  /// **'Пол'**
  String get profileGenderLabel;

  /// No description provided for @profileBirthDateLabel.
  ///
  /// In ru, this message translates to:
  /// **'Дата рождения'**
  String get profileBirthDateLabel;

  /// No description provided for @profileGenderTitle.
  ///
  /// In ru, this message translates to:
  /// **'Кто ты?'**
  String get profileGenderTitle;

  /// No description provided for @profileGenderMale.
  ///
  /// In ru, this message translates to:
  /// **'мужской'**
  String get profileGenderMale;

  /// No description provided for @profileGenderFemale.
  ///
  /// In ru, this message translates to:
  /// **'женский'**
  String get profileGenderFemale;

  /// No description provided for @profileGenderUnspecified.
  ///
  /// In ru, this message translates to:
  /// **'не указан'**
  String get profileGenderUnspecified;

  /// No description provided for @profileBirthDateTitle.
  ///
  /// In ru, this message translates to:
  /// **'Ты родился…'**
  String get profileBirthDateTitle;

  /// No description provided for @profileMainPhoto.
  ///
  /// In ru, this message translates to:
  /// **'главное'**
  String get profileMainPhoto;

  /// No description provided for @profileCropTitle.
  ///
  /// In ru, this message translates to:
  /// **'Обрезать фото'**
  String get profileCropTitle;

  /// No description provided for @profileCropApply.
  ///
  /// In ru, this message translates to:
  /// **'подтвердить'**
  String get profileCropApply;

  /// No description provided for @profileUnsavedTitle.
  ///
  /// In ru, this message translates to:
  /// **'Сохранить изменения?'**
  String get profileUnsavedTitle;

  /// No description provided for @profileUnsavedDescription.
  ///
  /// In ru, this message translates to:
  /// **'В профиле есть несохранённые изменения.'**
  String get profileUnsavedDescription;

  /// No description provided for @profileStay.
  ///
  /// In ru, this message translates to:
  /// **'Остаться'**
  String get profileStay;

  /// No description provided for @profileDiscard.
  ///
  /// In ru, this message translates to:
  /// **'Выйти'**
  String get profileDiscard;

  /// No description provided for @profilePhotoCounter.
  ///
  /// In ru, this message translates to:
  /// **'{current} из {total}'**
  String profilePhotoCounter(int current, int total);

  /// No description provided for @profileDaysWithUs.
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, one{{count} день с нами} few{{count} дня с нами} many{{count} дней с нами} other{{count} дня с нами}}'**
  String profileDaysWithUs(int count);

  /// No description provided for @viewedProfileLoadFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось загрузить профиль'**
  String get viewedProfileLoadFailed;

  /// No description provided for @viewedProfileOpenChat.
  ///
  /// In ru, this message translates to:
  /// **'открыть чат'**
  String get viewedProfileOpenChat;

  /// No description provided for @viewedProfileWrite.
  ///
  /// In ru, this message translates to:
  /// **'написать'**
  String get viewedProfileWrite;

  /// No description provided for @viewedProfileAddFriend.
  ///
  /// In ru, this message translates to:
  /// **'добавить'**
  String get viewedProfileAddFriend;

  /// No description provided for @viewedProfileRequestSent.
  ///
  /// In ru, this message translates to:
  /// **'отправлено'**
  String get viewedProfileRequestSent;

  /// No description provided for @viewedProfileCancelRequestTitle.
  ///
  /// In ru, this message translates to:
  /// **'Отменить заявку?'**
  String get viewedProfileCancelRequestTitle;

  /// No description provided for @viewedProfileCancelRequestContent.
  ///
  /// In ru, this message translates to:
  /// **'Пользователь больше не увидит эту заявку в друны.'**
  String get viewedProfileCancelRequestContent;

  /// No description provided for @viewedProfileRemoveFriend.
  ///
  /// In ru, this message translates to:
  /// **'Удалить из друнов'**
  String get viewedProfileRemoveFriend;

  /// No description provided for @viewedProfileRemoveFriendTitle.
  ///
  /// In ru, this message translates to:
  /// **'Удалить из друнов?'**
  String get viewedProfileRemoveFriendTitle;

  /// No description provided for @viewedProfileRemoveFriendContent.
  ///
  /// In ru, this message translates to:
  /// **'Удалить {name} из друнов?'**
  String viewedProfileRemoveFriendContent(String name);

  /// No description provided for @viewedProfileMute.
  ///
  /// In ru, this message translates to:
  /// **'Убрать звук'**
  String get viewedProfileMute;

  /// No description provided for @viewedProfileUnmute.
  ///
  /// In ru, this message translates to:
  /// **'Включить звук'**
  String get viewedProfileUnmute;

  /// No description provided for @viewedProfileBlock.
  ///
  /// In ru, this message translates to:
  /// **'Заблокировать'**
  String get viewedProfileBlock;

  /// No description provided for @viewedProfileBlockTitle.
  ///
  /// In ru, this message translates to:
  /// **'Заблокировать пользователя?'**
  String get viewedProfileBlockTitle;

  /// No description provided for @viewedProfileBlockContent.
  ///
  /// In ru, this message translates to:
  /// **'{name} не сможет просматривать ваш профиль, видеть статус и местоположение или писать вам.'**
  String viewedProfileBlockContent(Object name);

  /// No description provided for @unblockUser.
  ///
  /// In ru, this message translates to:
  /// **'Разблокировать'**
  String get unblockUser;

  /// No description provided for @unblockUserTitle.
  ///
  /// In ru, this message translates to:
  /// **'Разблокировать пользователя?'**
  String get unblockUserTitle;

  /// No description provided for @unblockUserContent.
  ///
  /// In ru, this message translates to:
  /// **'{name} снова сможет найти ваш профиль и отправлять новые сообщения.'**
  String unblockUserContent(Object name);

  /// No description provided for @viewedProfileReport.
  ///
  /// In ru, this message translates to:
  /// **'Пожаловаться'**
  String get viewedProfileReport;

  /// No description provided for @viewedProfileReportSpam.
  ///
  /// In ru, this message translates to:
  /// **'Спам'**
  String get viewedProfileReportSpam;

  /// No description provided for @viewedProfileReportScam.
  ///
  /// In ru, this message translates to:
  /// **'Мошенничество'**
  String get viewedProfileReportScam;

  /// No description provided for @viewedProfileReportPornography.
  ///
  /// In ru, this message translates to:
  /// **'Порнография'**
  String get viewedProfileReportPornography;

  /// No description provided for @viewedProfileReportOther.
  ///
  /// In ru, this message translates to:
  /// **'Другое'**
  String get viewedProfileReportOther;

  /// No description provided for @viewedProfileReportAccepted.
  ///
  /// In ru, this message translates to:
  /// **'Жалоба принята'**
  String get viewedProfileReportAccepted;

  /// No description provided for @viewedProfileReportRateLimited.
  ///
  /// In ru, this message translates to:
  /// **'Сейчас нельзя отправить ещё одну жалобу на этого пользователя'**
  String get viewedProfileReportRateLimited;

  /// No description provided for @viewedProfileReportSending.
  ///
  /// In ru, this message translates to:
  /// **'Жалоба уже отправляется'**
  String get viewedProfileReportSending;

  /// No description provided for @viewedProfileReportBlockTitle.
  ///
  /// In ru, this message translates to:
  /// **'Заблокировать пользователя?'**
  String get viewedProfileReportBlockTitle;

  /// No description provided for @viewedProfileReportBlockContent.
  ///
  /// In ru, this message translates to:
  /// **'{name} не сможет просматривать ваш профиль, видеть статус и местоположение или писать вам.'**
  String viewedProfileReportBlockContent(Object name);

  /// No description provided for @viewedProfileDistanceMeters.
  ///
  /// In ru, this message translates to:
  /// **'{value} м'**
  String viewedProfileDistanceMeters(int value);

  /// No description provided for @viewedProfileDistanceKilometers.
  ///
  /// In ru, this message translates to:
  /// **'{value} км'**
  String viewedProfileDistanceKilometers(int value);

  /// No description provided for @viewedProfileUsernameCopied.
  ///
  /// In ru, this message translates to:
  /// **'Никнейм скопирован'**
  String get viewedProfileUsernameCopied;

  /// No description provided for @viewedProfileUserFriends.
  ///
  /// In ru, this message translates to:
  /// **'Друны {name}'**
  String viewedProfileUserFriends(String name);

  /// No description provided for @viewedProfileFriendsTitle.
  ///
  /// In ru, this message translates to:
  /// **'друны'**
  String get viewedProfileFriendsTitle;

  /// No description provided for @viewedProfileMutualFriends.
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, =0{нет общих друзей} one{{count} общий друг} few{{count} общих друга} many{{count} общих друзей} other{{count} общих друзей}}'**
  String viewedProfileMutualFriends(int count);

  /// No description provided for @viewedProfileNoFriends.
  ///
  /// In ru, this message translates to:
  /// **'нет друзей'**
  String get viewedProfileNoFriends;

  /// No description provided for @viewedProfileFriendIsYou.
  ///
  /// In ru, this message translates to:
  /// **'друг это я'**
  String get viewedProfileFriendIsYou;

  /// No description provided for @nearbyTitle.
  ///
  /// In ru, this message translates to:
  /// **'люди рядом'**
  String get nearbyTitle;

  /// No description provided for @nearbyFilters.
  ///
  /// In ru, this message translates to:
  /// **'фильтры'**
  String get nearbyFilters;

  /// No description provided for @nearbyAge.
  ///
  /// In ru, this message translates to:
  /// **'возраст'**
  String get nearbyAge;

  /// No description provided for @nearbyAgeFrom.
  ///
  /// In ru, this message translates to:
  /// **'от'**
  String get nearbyAgeFrom;

  /// No description provided for @nearbyAgeTo.
  ///
  /// In ru, this message translates to:
  /// **'до'**
  String get nearbyAgeTo;

  /// No description provided for @nearbyAgeInvalid.
  ///
  /// In ru, this message translates to:
  /// **'Введите возраст от 18 до 99 лет: значение «от» не должно быть больше «до».'**
  String get nearbyAgeInvalid;

  /// No description provided for @nearbyAgeInvalidShort.
  ///
  /// In ru, this message translates to:
  /// **'от 18 до 99'**
  String get nearbyAgeInvalidShort;

  /// No description provided for @nearbyApply.
  ///
  /// In ru, this message translates to:
  /// **'применить'**
  String get nearbyApply;

  /// No description provided for @nearbyEmpty.
  ///
  /// In ru, this message translates to:
  /// **'рядом пока никого нет'**
  String get nearbyEmpty;

  /// No description provided for @nearbyLoadFailed.
  ///
  /// In ru, this message translates to:
  /// **'не удалось загрузить людей рядом'**
  String get nearbyLoadFailed;

  /// No description provided for @nearbyLocationRequiredTitle.
  ///
  /// In ru, this message translates to:
  /// **'Нужна геолокация'**
  String get nearbyLocationRequiredTitle;

  /// No description provided for @nearbyLocationRequiredContent.
  ///
  /// In ru, this message translates to:
  /// **'Поделитесь актуальной геопозицией, чтобы увидеть людей рядом.'**
  String get nearbyLocationRequiredContent;

  /// No description provided for @nearbyLocationUpdate.
  ///
  /// In ru, this message translates to:
  /// **'обновить геолокацию'**
  String get nearbyLocationUpdate;

  /// No description provided for @nearbyLocationUpdateShort.
  ///
  /// In ru, this message translates to:
  /// **'обновить'**
  String get nearbyLocationUpdateShort;

  /// No description provided for @nearbyLocationUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось получить геолокацию. Попробуйте ещё раз.'**
  String get nearbyLocationUnavailable;

  /// No description provided for @nearbyRateLimited.
  ///
  /// In ru, this message translates to:
  /// **'Слишком много обновлений. Попробуйте через минуту.'**
  String get nearbyRateLimited;

  /// No description provided for @messageNotAvailable.
  ///
  /// In ru, this message translates to:
  /// **'Это сообщение больше недоступно.'**
  String get messageNotAvailable;

  /// No description provided for @messageJumpFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось открыть сообщение. Попробуйте ещё раз.'**
  String get messageJumpFailed;

  /// No description provided for @settingsNearbyVisibility.
  ///
  /// In ru, this message translates to:
  /// **'люди рядом'**
  String get settingsNearbyVisibility;

  /// No description provided for @nearbyHiddenTitle.
  ///
  /// In ru, this message translates to:
  /// **'вы скрыты из людей рядом'**
  String get nearbyHiddenTitle;

  /// No description provided for @nearbyHiddenContent.
  ///
  /// In ru, this message translates to:
  /// **'Включите видимость, чтобы видеть людей рядом.'**
  String get nearbyHiddenContent;

  /// No description provided for @nearbyEnableVisibility.
  ///
  /// In ru, this message translates to:
  /// **'включить'**
  String get nearbyEnableVisibility;

  /// No description provided for @nearbyVisibilitySaveFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось изменить видимость. Попробуйте ещё раз.'**
  String get nearbyVisibilitySaveFailed;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'ru'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'ru':
      return AppLocalizationsRu();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
