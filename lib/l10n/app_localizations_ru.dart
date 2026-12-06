// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Russian (`ru`).
class AppLocalizationsRu extends AppLocalizations {
  AppLocalizationsRu([String locale = 'ru']) : super(locale);

  @override
  String notificationMessageReaction(String message) {
    return 'Поставил реакцию на «$message»';
  }

  @override
  String get navChats => 'чатикс';

  @override
  String get navFriends => 'друны';

  @override
  String get navNearby => 'рядом';

  @override
  String get navProfile => 'акк';

  @override
  String get navRecommendations => 'реки';

  @override
  String get recommendationsTitle => 'реки';

  @override
  String get recommendationsEmpty => 'здесь будут рекомендации';

  @override
  String get feedForYou => 'для вас';

  @override
  String get feedNearby => 'рядом';

  @override
  String get feedFriends => 'друзья';

  @override
  String get feedInbox => 'входящие';

  @override
  String feedInboxUnreadCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count непрочитанных уведомлений',
      many: '$count непрочитанных уведомлений',
      few: '$count непрочитанных уведомления',
      one: '$count непрочитанное уведомление',
    );
    return '$_temp0';
  }

  @override
  String get feedInboxUnreadOverflow => 'больше 99 непрочитанных уведомлений';

  @override
  String get feedInboxEmpty => 'здесь появятся уведомления';

  @override
  String get feedInboxFailed => 'не удалось загрузить уведомления';

  @override
  String get feedInboxOlder => 'старые';

  @override
  String get feedInboxAnd => 'и';

  @override
  String get feedInboxPostLike => 'понравился ваш пост';

  @override
  String feedInboxPostComment(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'комментируют',
      one: 'комментирует',
    );
    return '$_temp0';
  }

  @override
  String feedInboxPostRepost(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'репостнули ваш пост',
      one: 'репостнул(а) ваш пост',
    );
    return '$_temp0';
  }

  @override
  String feedInboxPostQuote(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'процитировали ваш пост',
      one: 'процитировал(а) ваш пост',
    );
    return '$_temp0';
  }

  @override
  String get feedInboxCommentLike => 'понравился ваш комментарий';

  @override
  String feedInboxCommentReply(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'ответили на ваш комментарий',
      one: 'ответил(а) на ваш комментарий',
    );
    return '$_temp0';
  }

  @override
  String get feedInboxPostModerated => 'ваш пост скрыт за нарушение правил';

  @override
  String get feedInboxCommentModerated =>
      'ваш комментарий скрыт за нарушение правил';

  @override
  String get feedModerationTitle => 'решение модерации';

  @override
  String get feedModerationHiddenPostTitle => 'скрытый пост';

  @override
  String get feedModerationRemovedPostTitle => 'удалённый пост';

  @override
  String get feedModerationHiddenCommentTitle => 'скрытый комментарий';

  @override
  String get feedModerationRemovedCommentTitle => 'удалённый комментарий';

  @override
  String get feedModerationUnavailable => 'сведения о решении недоступны';

  @override
  String get feedModerationFailed => 'не удалось загрузить сведения о решении';

  @override
  String get feedModerationPost => 'пост';

  @override
  String get feedModerationComment => 'комментарий';

  @override
  String get feedModerationRepost => 'репост';

  @override
  String get feedModerationQuote => 'цитата';

  @override
  String get feedModerationHidden => 'скрыт';

  @override
  String get feedModerationRemoved => 'удалён';

  @override
  String get feedModerationRestored => 'восстановлен';

  @override
  String get feedModerationRulesViolation => 'нарушение правил';

  @override
  String get feedModerationSpam => 'спам';

  @override
  String get feedModerationHarassment => 'травля';

  @override
  String get feedModerationPrivacy => 'нарушение конфиденциальности';

  @override
  String get feedModerationMaterialLabel => 'материал';

  @override
  String get feedModerationStateLabel => 'статус';

  @override
  String get feedModerationReasonLabel => 'причина';

  @override
  String get feedModerationPublishedAt => 'опубликовано';

  @override
  String get feedModerationDecidedAt => 'дата решения';

  @override
  String get feedModerationPhotoCount => 'фото';

  @override
  String get feedModerationMaterialId => 'идентификатор материала';

  @override
  String feedInboxOtherActors(int count) {
    return 'и ещё $count';
  }

  @override
  String feedInboxOtherActorsAtLeast(int count) {
    return 'и ещё $count+';
  }

  @override
  String get feedNewPost => 'новый пост';

  @override
  String get feedNewPosts => 'новые посты';

  @override
  String get feedComposerPrompt => 'что у вас на уме?';

  @override
  String get feedComposerEdit => 'редактировать пост';

  @override
  String get feedComposerPublish => 'опубликовать';

  @override
  String get feedComposerSave => 'сохранить';

  @override
  String get feedComposerAttachLocation => 'прикрепить геолокацию';

  @override
  String get feedComposerFriendsOnly => 'показывать только друзьям';

  @override
  String get feedComposerPhoto => 'добавить фото';

  @override
  String get feedComposerRemovePhoto => 'удалить фото';

  @override
  String get feedComposerBold => 'жирный';

  @override
  String get feedComposerItalic => 'курсив';

  @override
  String get feedComposerUnderline => 'подчёркнутый';

  @override
  String get feedComposerStrike => 'зачёркнутый';

  @override
  String get feedComposerMono => 'моноширный';

  @override
  String get feedComposerLink => 'ссылка';

  @override
  String get feedComposerOpenLink => 'открыть ссылку';

  @override
  String get feedComposerRemoveLink => 'удалить ссылку';

  @override
  String get feedComposerLinkAddress => 'адрес ссылки';

  @override
  String get feedComposerBadLink => 'введите корректный адрес сайта';

  @override
  String get feedComposerPublished => 'пост опубликован';

  @override
  String get feedComposerSaved => 'пост обновлён';

  @override
  String get feedComposerQueued => 'пост в очереди на отправку';

  @override
  String get feedComposerWaitingForNetwork =>
      'отправим пост, когда появится связь';

  @override
  String get feedComposerUploadingPhotos => 'загружаем фото';

  @override
  String get feedComposerProcessingPhotos => 'фото на обработке';

  @override
  String get feedComposerSending => 'отправляем пост';

  @override
  String get feedComposerWaitingToRetry =>
      'пост в очереди на повторную отправку';

  @override
  String get feedComposerSendingPaused => 'отправка приостановлена';

  @override
  String get feedComposerCancelConfirm => 'да';

  @override
  String get feedComposerCancelAction => 'отмена';

  @override
  String get feedComposerCancelTitle => 'отменить отправку?';

  @override
  String get feedComposerCancelPrompt =>
      'публикация останется в черновике вместе с фото';

  @override
  String get feedComposerCancelDecline => 'нет';

  @override
  String get feedComposerRetryCancellation => 'повторить отмену';

  @override
  String get feedComposerCancelling => 'отменяем отправку';

  @override
  String get feedComposerCancelWaitingForNetwork =>
      'отменим отправку, когда появится связь';

  @override
  String get feedComposerCancelWaitingToRetry =>
      'отмена ожидает повторной попытки';

  @override
  String get feedComposerCancelFailed =>
      'не удалось подтвердить отмену отправки';

  @override
  String get feedComposerFailed => 'не удалось отправить пост';

  @override
  String get feedComposerHourlyLimit =>
      'достигнут часовой лимит публикаций. черновик сохранён';

  @override
  String get feedComposerOriginalUnavailable =>
      'оригинальная публикация недоступна';

  @override
  String get feedComposerMediaBusy =>
      'обработка фото временно недоступна. попробуйте снова позже';

  @override
  String get feedComposerOpen => 'открыть';

  @override
  String get feedComposerDuplicate =>
      'обычный репост уже есть. добавьте текст, чтобы создать цитату';

  @override
  String get feedComposerLocationExpired =>
      'геометка устарела. откройте черновик и обновите точку';

  @override
  String get feedComposerLocationClockMismatch =>
      'время на устройстве и сервере различается. проверьте дату и время, затем обновите геометку в черновике';

  @override
  String get feedComposerLocationFailed =>
      'не удалось получить актуальную геопозицию';

  @override
  String get feedComposerPhotoInvalid => 'нужно фото jpeg или png до 5 мб';

  @override
  String get feedComposerPhotoRejected =>
      'не удалось подготовить фото. откройте черновик и замените его';

  @override
  String get feedComposerConflict =>
      'пост уже изменился. откройте его и проверьте сохранённый черновик';

  @override
  String get feedComposerTooManyStyles =>
      'слишком много отдельных стилей и ссылок';

  @override
  String get feedComposerDelete => 'удалить пост';

  @override
  String get feedComposerConfirmDelete => 'пост будет удалён';

  @override
  String get feedComposerDeleted => 'пост удалён';

  @override
  String get feedComingSoon => 'скоро появится';

  @override
  String get feedEmpty => 'пока нет публикаций';

  @override
  String get feedLoadFailed => 'не удалось загрузить публикации';

  @override
  String get feedRetry => 'повторить';

  @override
  String get feedContinuationExpired => 'обновите ленту, чтобы продолжить';

  @override
  String get feedLoadMore => 'загрузить ещё';

  @override
  String get feedLocationRequired =>
      'обновите геопозицию, чтобы увидеть публикации поблизости.';

  @override
  String get feedLocationUnavailable =>
      'не удалось получить геопозицию. попробуйте ещё раз.';

  @override
  String get feedUnknownAuthor => 'автор';

  @override
  String get feedShowMore => 'показать ещё';

  @override
  String get feedInlineMore => 'ещё…';

  @override
  String get feedOpenPhoto => 'открыть фото';

  @override
  String get feedShowLess => 'свернуть';

  @override
  String get feedEdited => 'ред.';

  @override
  String get feedFollow => 'подписаться';

  @override
  String get feedUnfollow => 'отписаться';

  @override
  String get feedConfirmUnfollow => 'убрать подписку на этого автора?';

  @override
  String get feedPostOptions => 'действия с публикацией';

  @override
  String get feedCopyLink => 'скопировать ссылку';

  @override
  String get feedReport => 'пожаловаться';

  @override
  String get feedConfirmReport => 'отправить жалобу на эту публикацию?';

  @override
  String get feedConfirmCommentReport =>
      'отправить жалобу на этот комментарий?';

  @override
  String get feedLessSimilar => 'меньше похожего';

  @override
  String get feedBlock => 'заблокировать автора';

  @override
  String get feedConfirmBlock => 'подтвердить блокировку';

  @override
  String get feedSpam => 'спам';

  @override
  String get feedScam => 'мошенничество';

  @override
  String get feedPornography => 'порнография';

  @override
  String get feedOther => 'другое';

  @override
  String get feedNearYou => 'рядом с вами';

  @override
  String get feedPostLocation => 'местоположение';

  @override
  String get feedPostUnavailable => 'публикация недоступна';

  @override
  String get feedLike => 'нравится';

  @override
  String get feedComments => 'комментарии';

  @override
  String get feedRepost => 'репост';

  @override
  String get feedSharedPost => 'поделился';

  @override
  String get feedConfirmRepost => 'поделиться этой публикацией в ленте?';

  @override
  String get feedViews => 'просмотры';

  @override
  String get feedShare => 'поделиться';

  @override
  String get feedPublication => 'публикация';

  @override
  String get feedSavePhoto => 'сохранить фото';

  @override
  String get feedWriteComment => 'написать комментарий';

  @override
  String get feedSendComment => 'отправить комментарий';

  @override
  String get feedNoComments => 'пока нет комментариев';

  @override
  String get feedCommentsLoadFailed => 'не удалось загрузить комментарии';

  @override
  String get feedCommentOpenFailed => 'не удалось открыть комментарий';

  @override
  String get feedCommentsSort => 'сортировка комментариев';

  @override
  String get feedCommentsPopular => 'популярные';

  @override
  String get feedCommentsNew => 'новые';

  @override
  String get feedCommentsOld => 'старые';

  @override
  String get feedShowReplies => 'показать ответы';

  @override
  String get feedHideReplies => 'скрыть ответы';

  @override
  String get feedReplyComment => 'ответить';

  @override
  String get feedCommentMenu => 'действия с комментарием';

  @override
  String get feedCommentDelete => 'удалить';

  @override
  String get feedCommentDeleteTitle => 'удалить комментарий?';

  @override
  String get feedCommentConfirmDelete => 'комментарий будет удалён';

  @override
  String get feedCommentDeleted => 'комментарий удалён';

  @override
  String get feedUnlike => 'убрать лайк';

  @override
  String feedReplyingTo(String name) {
    return 'ответ для $name';
  }

  @override
  String get feedCommentUnavailable => 'комментарий недоступен';

  @override
  String get feedCommentTooLong =>
      'в комментарии может быть не больше 200 символов';

  @override
  String get feedCommentQueued => 'ожидает отправки';

  @override
  String get feedCommentSending => 'отправляем';

  @override
  String get feedCommentWaitingForNetwork => 'ожидает подключения';

  @override
  String get feedCommentRetryScheduled => 'повторим отправку';

  @override
  String get feedCommentUnconfirmed => 'не удалось подтвердить отправку';

  @override
  String get feedCommentPublished => 'комментарий опубликован';

  @override
  String get feedCommentSendFailed => 'не удалось отправить комментарий';

  @override
  String get feedCommentQueueFull => 'очередь комментариев заполнена';

  @override
  String get feedCommentCopyText => 'скопировать текст';

  @override
  String get feedCommentDiscardLocal => 'отменить отправку';

  @override
  String get feedCommentDiscardConfirmation =>
      'прекратить повторы и убрать сохранённый текст с этого устройства?';

  @override
  String get feedCommentReplyUnavailable =>
      'не удалось отправить: комментарий для ответа недоступен';

  @override
  String get feedCommentPostUnavailable =>
      'не удалось отправить: публикация недоступна';

  @override
  String get feedActionFailed => 'не удалось выполнить действие';

  @override
  String feedMinutesAgo(int count) {
    return '$count м';
  }

  @override
  String feedHoursAgo(int count) {
    return '$count ч';
  }

  @override
  String feedDaysAgo(int count) {
    return '$count д';
  }

  @override
  String get searchHintChats => 'поиск по чатам';

  @override
  String get chatsMessagePrefixYou => 'Ты';

  @override
  String get timeJustNow => 'только что';

  @override
  String get today => 'сегодня';

  @override
  String get timeYesterday => 'вчера';

  @override
  String timeMinutesAgo(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count мин. назад',
      many: '$count мин. назад',
      few: '$count мин. назад',
      one: '$count мин. назад',
    );
    return '$_temp0';
  }

  @override
  String timeHoursAgo(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count ч. назад',
      many: '$count ч. назад',
      few: '$count ч. назад',
      one: '$count ч. назад',
    );
    return '$_temp0';
  }

  @override
  String timeDaysAgo(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count дней назад',
      many: '$count дней назад',
      few: '$count дня назад',
      one: '$count дн. назад',
    );
    return '$_temp0';
  }

  @override
  String get failedToLoadChats => 'не удалось загрузить чаты';

  @override
  String get connectionConnecting => 'соединение…';

  @override
  String get noChats => 'у вас нет чатов';

  @override
  String get chatsNoSearchResults => 'ничего не нашли';

  @override
  String get chatsNoSavedSearchResults =>
      'В сохранённых чатах ничего не найдено';

  @override
  String chatsDeleteTitle(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Удалить чаты?',
      one: 'Удалить чат?',
    );
    return '$_temp0';
  }

  @override
  String chatsDeleteConfirmation(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'История выбранных чатов удалится только у вас.',
      one: 'История удалится только у вас.',
    );
    return '$_temp0';
  }

  @override
  String get chatsDeleteAccountChat => 'удалить чат';

  @override
  String get chatInputHint => 'введите сообщение';

  @override
  String get chatUserBlocked => 'пользователь заблокирован';

  @override
  String get chatOnlineStatus => 'в сети';

  @override
  String get chatOfflineStatus => 'не в сети';

  @override
  String chatLastSeenToday(Object time) {
    return 'был(а) в $time';
  }

  @override
  String chatLastSeenYesterday(Object time) {
    return 'был(а) вчера в $time';
  }

  @override
  String chatLastSeenDate(Object date, Object time) {
    return 'был(а) $date в $time';
  }

  @override
  String get chatAddPhoto => 'добавить фото';

  @override
  String get chatActionCamera => 'камера';

  @override
  String get chatActionGallery => 'галерея';

  @override
  String get chatActionLocation => 'локация';

  @override
  String chatSendFiles(Object count) {
    return 'отправить ($count)';
  }

  @override
  String get chatSelectFiles => 'выберите файлы';

  @override
  String get noMessages => 'тут пока ничего нет';

  @override
  String get permissionDenied => 'разрешение отклонено';

  @override
  String get youMustAllowCameraPermission =>
      'чтобы сделать фото, необходимо разрешить доступ к камере в настройках приложения.';

  @override
  String get cancel => 'отмена';

  @override
  String get settings => 'настроки';

  @override
  String get settingsTitle => 'настройки';

  @override
  String get settingsPrivacy => 'приватность';

  @override
  String get settingsVisibility => 'настройки видимости';

  @override
  String get settingsLanguage => 'язык';

  @override
  String get settingsHelp => 'помощь';

  @override
  String get settingsAbout => 'о приложении';

  @override
  String get settingsSocial => 'мы в соцсетях';

  @override
  String get settingsLogout => 'выход';

  @override
  String get settingsLogoutConfirmationTitle => 'выйти из аккаунта?';

  @override
  String get settingsLogoutConfirmationContent =>
      'вы уверены, что хотите выйти из аккаунта?';

  @override
  String get settingsLogoutConfirm => 'выйти';

  @override
  String get settingsDeleteAccount => 'удалить аккаунт';

  @override
  String get settingsDeleteAccountConfirmationTitle => 'Удалить аккаунт?';

  @override
  String get settingsDeleteAccountConfirmationContent =>
      'Аккаунт сразу станет недоступен и исчезнет из поиска. В течение 30 дней его можно восстановить, после этого профиль и личные данные будут окончательно удалены.';

  @override
  String get settingsDeleteAccountConfirm => 'удалить';

  @override
  String get settingsBlacklist => 'чёрный список';

  @override
  String get settingsSearchByUsername => 'искать по никнейму';

  @override
  String get settingsSearchByPhone => 'искать по номеру';

  @override
  String get settingsSearchByName => 'искать по имени';

  @override
  String get settingsLastSeenVisibility => 'отображение времени захода';

  @override
  String get settingsLastSeenAll => 'все';

  @override
  String get settingsLastSeenFriends => 'только друзья';

  @override
  String get settingsLastSeenNobody => 'никто';

  @override
  String get settingsPrivacyChangeTitle => 'изменить видимость поиска?';

  @override
  String get settingsPrivacyChangeContent =>
      'Это изменит, смогут ли другие пользователи найти вас этим способом. Текущие друзья по-прежнему будут вас видеть.';

  @override
  String get settingsPrivacyChangeConfirm => 'изменить';

  @override
  String get settingsPrivacySaved => 'настройка приватности сохранена';

  @override
  String get settingsPrivacySaveFailed =>
      'не удалось сохранить настройку приватности';

  @override
  String get settingsPrivacyLoadFailed =>
      'не удалось загрузить настройки приватности';

  @override
  String get settingsShareLocation => 'делиться гео';

  @override
  String get settingsShareDistance => 'показывать расстояние';

  @override
  String get settingsFriendsSeeGeo => 'видят твоё точное гео';

  @override
  String get settingsLanguageRussian => 'русский';

  @override
  String get settingsLanguageEnglish => 'english';

  @override
  String get settingsLanguageSaved => 'язык сохранён';

  @override
  String get settingsLanguageSaveFailed => 'не удалось сохранить язык';

  @override
  String get settingsSupportEmail => 'написать на почту';

  @override
  String get settingsCopyEmail => 'скопировать почту';

  @override
  String get settingsEmailCopied => 'почта скопирована';

  @override
  String get settingsPublicContentUnavailable => 'информация пока недоступна';

  @override
  String get settingsSearchBlacklist => 'поиск';

  @override
  String get settingsNobodyHere => 'тут никого нет';

  @override
  String get settingsBlacklistLoadFailed =>
      'не удалось загрузить черный список';

  @override
  String get settingsComingSoon => 'скоро';

  @override
  String get accountDeletionPendingTitle => 'Аккаунт удаляется';

  @override
  String get accountDeletionPendingDescription =>
      'Вы запросили удаление аккаунта. Его можно восстановить в течение 30 дней.';

  @override
  String get accountDeletionExpiredTitle => 'Срок восстановления истёк';

  @override
  String get accountDeletionExpiredDescription =>
      'Период восстановления завершён. Аккаунт скоро будет удалён без возможности восстановления.';

  @override
  String get accountDeletionRestore => 'восстановить аккаунт';

  @override
  String get accountDeletionRestoreFailed =>
      'Не удалось восстановить аккаунт. Попробуйте ещё раз.';

  @override
  String get accountDeletionRequestFailed =>
      'Не удалось начать удаление аккаунта. Проверьте интернет и попробуйте ещё раз.';

  @override
  String get accountDeletionSurveyTitle => 'Удаление аккаунта';

  @override
  String get accountDeletionSurveyDescription =>
      'Помогите нам понять, что можно улучшить.';

  @override
  String get accountDeletionSurveyReasonsTitle =>
      'Почему вы хотите удалить аккаунт?';

  @override
  String get accountDeletionSurveyReasonsRequired =>
      'Выберите хотя бы одну причину';

  @override
  String get accountDeletionReasonAds => 'Много рекламы';

  @override
  String get accountDeletionReasonNewAccount => 'Хочу создать новый аккаунт';

  @override
  String get accountDeletionReasonSafety => 'Безопасность';

  @override
  String get accountDeletionReasonFewPeople => 'Мало людей';

  @override
  String get accountDeletionReasonNoLongerChat => 'Больше не хочу общаться';

  @override
  String get accountDeletionReasonTechnicalProblems => 'Технические проблемы';

  @override
  String get accountDeletionReasonOther => 'Другое';

  @override
  String get accountDeletionSurveyFeedbackLabel => 'Расскажите почему';

  @override
  String get accountDeletionSurveyFeedbackHint => 'Необязательно';

  @override
  String get accountDeletionSurveyCancel => 'отменить';

  @override
  String get accountDeletionSurveyContinue => 'продолжить';

  @override
  String get accountDeletionConfirmationTitle => 'Удалить аккаунт?';

  @override
  String get accountDeletionConfirmationDescription =>
      'Аккаунт сразу станет недоступен и исчезнет из поиска. В течение 30 дней его можно восстановить, после этого профиль и личные данные будут окончательно удалены.';

  @override
  String get accountDeletionConfirmationDelete => 'удалить';

  @override
  String get settingsTerms => 'пользовательское соглашение';

  @override
  String get settingsPrivacyPolicy => 'политика конфиденциальности';

  @override
  String get photoHasBeenSavedToGallery => 'фото сохранено в галерею';

  @override
  String get failedToSavePhoto => 'Не удалось сохранить фото';

  @override
  String get repeat => 'повторить';

  @override
  String locationConfirmation(Object name) {
    return 'Вы точно хотите отправить своё местоположение пользователю $name?';
  }

  @override
  String get locationConfirmationDescription => 'Поделиться местоположением?';

  @override
  String get locationShare => 'Отправить';

  @override
  String get locationDisabled => 'Геолокация выключена';

  @override
  String get locationEnableDescription =>
      'Включите геолокацию в настройках устройства, чтобы отправить местоположение.';

  @override
  String get locationPermissionDenied => 'Нет доступа к геолокации';

  @override
  String get locationPermissionSettingsDescription =>
      'Разрешите доступ к геолокации в настройках приложения.';

  @override
  String get notificationsPermissionReminderTitle => 'Включите уведомления';

  @override
  String get notificationsPermissionReminderContent =>
      'Разрешите уведомления в настройках, чтобы не пропускать сообщения и заявки в друны.';

  @override
  String get locationPermissionReminderTitle => 'Разрешите геолокацию';

  @override
  String get locationPermissionReminderContent =>
      'Разрешите доступ к геолокации, чтобы друны могли видеть ваше последнее местоположение.';

  @override
  String get locationServiceReminderContent =>
      'Включите геолокацию на устройстве, чтобы друны могли видеть ваше последнее местоположение.';

  @override
  String get locationMessageYou => 'Вы поделились местоположением';

  @override
  String get locationMessageIncoming => 'Вам отправили местоположение';

  @override
  String get locationOpenError => 'Не удалось открыть приложение с картой';

  @override
  String get microphonePermissionDenied => 'Нет доступа к микрофону';

  @override
  String get microphonePermissionSettingsDescription =>
      'Разрешите доступ к микрофону в настройках приложения, чтобы записывать голосовые сообщения.';

  @override
  String get voiceRecordingExitTitle => 'Сбросить голосовое сообщение?';

  @override
  String get voiceRecordingExitDescription =>
      'Запись будет удалена без возможности восстановления.';

  @override
  String get chatActionCopy => 'Копировать';

  @override
  String get chatActionDelete => 'Удалить';

  @override
  String get chatActionReply => 'Ответить';

  @override
  String chatReplyingTo(Object name) {
    return 'В ответ $name';
  }

  @override
  String get chatReplyYou => 'Вы';

  @override
  String get chatReplyPhoto => 'Фотография';

  @override
  String get chatReplyAudio => 'Аудиосообщение';

  @override
  String get chatReplyLocation => 'Местоположение';

  @override
  String readReceiptToday(Object time) {
    return 'Прочитано сегодня в $time';
  }

  @override
  String readReceiptYesterday(Object time) {
    return 'Прочитано вчера в $time';
  }

  @override
  String readReceiptDate(Object date, Object time) {
    return 'Прочитано $date в $time';
  }

  @override
  String get voiceRecordingExitStay => 'Остаться';

  @override
  String get voiceRecordingExitDiscard => 'Сбросить';

  @override
  String get authWelcomeTitle => 'Добро пожаловать';

  @override
  String get authSignInWith => 'Войти с помощью';

  @override
  String get authWelcomeDescription =>
      'Общайтесь, делитесь моментами и оставайтесь на связи с близкими.';

  @override
  String get authContinueWithYandex => 'Продолжить с Яндекс ID';

  @override
  String get authConsentHint =>
      'При первом входе мы перенесём доступные данные профиля из Яндекс ID.';

  @override
  String get authConsentPrefix => 'При входе или регистрации вы принимаете';

  @override
  String get authSignInFailed =>
      'Не удалось войти через Яндекс ID. Попробуйте ещё раз.';

  @override
  String get authProfileSetupTitle => 'Завершение регистрации';

  @override
  String get authProfileSetupDescription =>
      'Проверьте данные из Яндекс ID и заполните недостающие поля.';

  @override
  String get authOnboardingNameTitle => 'как тебя зовут?';

  @override
  String get authOnboardingBirthDateTitle => 'а когда др?';

  @override
  String get authOnboardingBirthDateHint => 'покажем только возраст';

  @override
  String get authOnboardingGenderTitle => 'кто ты?';

  @override
  String get authOnboardingAvatarTitle => 'добавим аву?';

  @override
  String get authOnboardingUsernameTitle => 'придумай тег.';

  @override
  String get authOnboardingUsernameHint => 'это уникальное имя пользователя';

  @override
  String get authOnboardingBioTitle => 'напиши о себе';

  @override
  String get authOnboardingBioLabel => 'о себе';

  @override
  String get authOnboardingBioHint => 'напишите немного о себе';

  @override
  String get authOnboardingSkip => 'скип';

  @override
  String get authOnboardingReset => 'Сбросить';

  @override
  String get authAddImage => 'Добавить изображение';

  @override
  String get authOnboardingComplete => 'Завершить';

  @override
  String get authBirthDateDay => 'ДД';

  @override
  String get authBirthDateMonth => 'ММ';

  @override
  String get authBirthDateYear => 'ГГГГ';

  @override
  String get authDisplayNameLabel => 'имя';

  @override
  String get authDisplayNameHint => 'как тебя звать?';

  @override
  String get authInputTooLong => 'слишком длинный';

  @override
  String get authUsernameLabel => 'Username';

  @override
  String get authUsernameHelper =>
      'От 3 до 24 латинских букв, цифр или _. Можно оставить автоматически созданный.';

  @override
  String get authBirthDateLabel => 'Дата рождения';

  @override
  String get authBirthDatePlaceholder => 'Выберите дату';

  @override
  String get authAcceptDocuments => 'Я принимаю условия использования сервиса';

  @override
  String get authTermsOfService => 'Пользовательское соглашение';

  @override
  String get authDocumentsAnd => 'и';

  @override
  String get authPrivacyPolicy => 'Политику конфиденциальности';

  @override
  String get authCompleteRegistration => 'Завершить регистрацию';

  @override
  String get authNameRequired => 'Укажите имя';

  @override
  String get authNameInvalid => 'Имя должно содержать от 2 до 30 символов';

  @override
  String get authBirthDateRequired => 'Укажите дату рождения';

  @override
  String get authBirthDateInvalid =>
      'Введите корректную дату рождения. Вам должно быть не менее 14 лет.';

  @override
  String get authDocumentsRequired =>
      'Необходимо принять соглашение и политику конфиденциальности';

  @override
  String get authUsernameTaken => 'Этот username уже занят';

  @override
  String get authUsernameInvalid =>
      'Username должен содержать от 3 до 24 латинских букв, цифр или _';

  @override
  String get authUsernameCharactersOnly => 'только a-z, 0-9 и _';

  @override
  String get authUsernameTooShort => 'минимум 3 символа';

  @override
  String get authProfileSaveFailed =>
      'Не удалось сохранить профиль. Попробуйте ещё раз.';

  @override
  String get authLoadFailedTitle => 'Не удалось загрузить профиль';

  @override
  String get authLoadFailedDescription =>
      'Проверьте подключение и повторите попытку.';

  @override
  String get authSignOut => 'Выйти';

  @override
  String get authBannedTitle => 'Пользователь забанен';

  @override
  String get authBannedDescription => 'Доступ к приложению ограничен.';

  @override
  String authBannedSupport(String email) {
    return 'Если вы считаете это ошибкой, напишите в поддержку: $email';
  }

  @override
  String get authBack => 'Назад';

  @override
  String get notificationsChannelName => 'Сообщения';

  @override
  String get notificationsChannelDescription => 'Новые сообщения в чатах';

  @override
  String get notificationYou => 'Ты';

  @override
  String get notificationAppTitle => 'Yap chat';

  @override
  String get notificationNewMessage => 'Новое сообщение';

  @override
  String get notificationNewFriendRequest => 'Новая заявка в друны';

  @override
  String get notificationPhoto => 'Фотография';

  @override
  String get notificationAudio => 'Голосовое сообщение';

  @override
  String get notificationLocation => 'Местоположение';

  @override
  String get chatsNotificationsEnabled => 'Уведомления включены';

  @override
  String get chatsNotificationsDisabled => 'Уведомления отключены';

  @override
  String get chatsActionCompleted => 'Действие выполнено';

  @override
  String get chatsLimitTitle => 'Не удалось начать чат';

  @override
  String chatsLimitContent(int limit) {
    return 'В списке уже $limit или больше чатов. Удалите ненужные чаты, затем попробуйте снова. В существующих чатах можно продолжать общаться.';
  }

  @override
  String get chatsLimitDismiss => 'Понятно';

  @override
  String get chatImagesPartiallySent =>
      'Некоторые фотографии не удалось добавить. Они остались выбранными — попробуйте ещё раз.';

  @override
  String chatsSelectionLimit(int limit) {
    return 'Можно выбрать не больше $limit чатов';
  }

  @override
  String get chatsActionFailed =>
      'Не удалось выполнить действие. Проверьте подключение к интернету';

  @override
  String get newChatTitle => 'написать';

  @override
  String get newChatFindUser => 'найти пользователя';

  @override
  String get friendsTabFriends => 'друны';

  @override
  String get friendsTabRequests => 'заявки';

  @override
  String get friendsAll => 'все друны';

  @override
  String get friendsOutgoing => 'исходящие';

  @override
  String get friendsIncoming => 'входящие';

  @override
  String get friendsSearchHint => 'поиск';

  @override
  String get friendsEmpty => 'друзей пока нет воспользуйтесь кнопкой сверху';

  @override
  String get friendsRequestsEmpty => 'заявок пока нет';

  @override
  String get friendsNoSearchResults => 'ничего не нашли';

  @override
  String get friendsLoadFailed => 'Не удалось загрузить друнов';

  @override
  String get friendsActionFailed => 'Не удалось выполнить действие';

  @override
  String get friendsCancelRequest => 'отменить';

  @override
  String friendsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count друзей',
      many: '$count друзей',
      few: '$count друга',
      one: '$count друг',
    );
    return '$_temp0';
  }

  @override
  String get friendsAddTitle => 'добавить';

  @override
  String get friendsAddContacts => 'из контактов';

  @override
  String get friendsAddByUsername => 'поиск по никнейму';

  @override
  String get friendsAddByUsernameTitle => 'добавить по никнейму';

  @override
  String get friendsUsernameLabel => 'никнейм';

  @override
  String get friendsUsernameHint => 'введи никнейм';

  @override
  String get friendsUsernameSearch => 'искать';

  @override
  String get friendsUsernameNotFound => 'не удалось найти';

  @override
  String get friendsUsernameTooLong => 'никнейм слишком длинный';

  @override
  String get friendsUsernameCharactersOnly => 'только a-z, 0-9 и _';

  @override
  String get friendsAddByPhone => 'по номеру телефона';

  @override
  String get friendsAddByPhoneTitle => 'добавить по номеру телефона';

  @override
  String get friendsPhoneLabel => 'номер телефона';

  @override
  String get friendsPhoneHint => 'введи номер телефона';

  @override
  String get friendsPhoneTooLong => 'номер слишком длинный';

  @override
  String get friendsPhoneInvalid => 'введите корректный номер';

  @override
  String get friendsAddInviteMore => 'позови ещё больше друзей';

  @override
  String get friendsAddSocialNetworks => 'из соцсетей';

  @override
  String get friendsAddComingSoon => 'скоро';

  @override
  String get friendsContactsTitle => 'контакты';

  @override
  String get friendsContactsEmpty =>
      'в адресной книге нет контактов с номерами';

  @override
  String get friendsContactsLoadFailed => 'Не удалось загрузить контакты';

  @override
  String get friendsContactsNotRegistered => 'ещё не в Пуньк';

  @override
  String get friendsContactsChecking => 'проверяем…';

  @override
  String get friendsContactsUnableToCheck => 'не удалось проверить';

  @override
  String get friendsContactsFriendCountHidden => 'количество друзей скрыто';

  @override
  String get friendsContactsInvite => 'пригласить';

  @override
  String get friendsContactsPermissionTitle => 'Нет доступа к контактам';

  @override
  String get friendsContactsPermissionDescription =>
      'Разрешите доступ к контактам в настройках приложения.';

  @override
  String friendsContactsInviteText(String username) {
    return 'Я тебя пунькну! Пуньк-пунькну в Пуньк! Никнейм @$username Жми!';
  }

  @override
  String get friendsContactsInviteTextWithoutUsername =>
      'Присоединяйся ко мне в Пуньк!';

  @override
  String get friendsSocialTelegram => 'Telegram';

  @override
  String get friendsSocialVk => 'VK';

  @override
  String get friendsSocialWhatsapp => 'WhatsApp';

  @override
  String get friendsUserSearchHint => 'поиск по username';

  @override
  String get friendsSearchPrompt => 'найдите друна по username или имени';

  @override
  String get friendsUserSearchFailed => 'Не удалось выполнить поиск';

  @override
  String get friendsAlreadyAdded => 'уже в друнах';

  @override
  String get friendsRequestSent => 'заявка отправлена';

  @override
  String get friendsRequestIncoming => 'ответьте в заявках';

  @override
  String get friendsGlobalSearch => 'глобальный поиск';

  @override
  String get friendsAddTemporarilyUnavailable =>
      'Поиск на этой странице временно недоступен';

  @override
  String get friendsLocationUnavailable => 'Друг ещё не делился геопозицией';

  @override
  String get friendsChatOpenFailed => 'Не удалось открыть чат';

  @override
  String get notificationFriendRequest => 'отправил(а) вам заявку в друны';

  @override
  String get profileEditTitle => 'Редактирование';

  @override
  String get profileSave => 'Сохранить';

  @override
  String get profileUsernameLabel => 'никнейм';

  @override
  String get profileUsernameHint => 'введите никнейм';

  @override
  String get profileNameLabel => 'имя';

  @override
  String get profileNameHint => 'как тебя звать?';

  @override
  String get profileBioLabel => 'био';

  @override
  String get profileBioHint => 'напишите немного о себе';

  @override
  String get profileGenderLabel => 'Пол';

  @override
  String get profileBirthDateLabel => 'Дата рождения';

  @override
  String get profileGenderTitle => 'Кто ты?';

  @override
  String get profileGenderMale => 'мужской';

  @override
  String get profileGenderFemale => 'женский';

  @override
  String get profileGenderUnspecified => 'не указан';

  @override
  String get profileBirthDateTitle => 'Ты родился…';

  @override
  String get profileMainPhoto => 'главное';

  @override
  String get profileCropTitle => 'Обрезать фото';

  @override
  String get profileCropApply => 'подтвердить';

  @override
  String get profileUnsavedTitle => 'Сохранить изменения?';

  @override
  String get profileUnsavedDescription =>
      'В профиле есть несохранённые изменения.';

  @override
  String get profileStay => 'Остаться';

  @override
  String get profileDiscard => 'Выйти';

  @override
  String profilePhotoCounter(int current, int total) {
    return '$current из $total';
  }

  @override
  String profileDaysWithUs(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count дня с нами',
      many: '$count дней с нами',
      few: '$count дня с нами',
      one: '$count день с нами',
    );
    return '$_temp0';
  }

  @override
  String get viewedProfileLoadFailed => 'Не удалось загрузить профиль';

  @override
  String get viewedProfileOpenChat => 'открыть чат';

  @override
  String get viewedProfileWrite => 'написать';

  @override
  String get viewedProfileAddFriend => 'добавить';

  @override
  String get viewedProfileRequestSent => 'отправлено';

  @override
  String get viewedProfileCancelRequestTitle => 'Отменить заявку?';

  @override
  String get viewedProfileCancelRequestContent =>
      'Пользователь больше не увидит эту заявку в друны.';

  @override
  String get viewedProfileRemoveFriend => 'Удалить из друнов';

  @override
  String get viewedProfileRemoveFriendTitle => 'Удалить из друнов?';

  @override
  String viewedProfileRemoveFriendContent(String name) {
    return 'Удалить $name из друнов?';
  }

  @override
  String get viewedProfileMute => 'Убрать звук';

  @override
  String get viewedProfileUnmute => 'Включить звук';

  @override
  String get viewedProfileBlock => 'Заблокировать';

  @override
  String get viewedProfileBlockTitle => 'Заблокировать пользователя?';

  @override
  String viewedProfileBlockContent(Object name) {
    return '$name не сможет просматривать ваш профиль, видеть статус и местоположение или писать вам.';
  }

  @override
  String get unblockUser => 'Разблокировать';

  @override
  String get unblockUserTitle => 'Разблокировать пользователя?';

  @override
  String unblockUserContent(Object name) {
    return '$name снова сможет найти ваш профиль и отправлять новые сообщения.';
  }

  @override
  String get viewedProfileReport => 'Пожаловаться';

  @override
  String get viewedProfileReportSpam => 'Спам';

  @override
  String get viewedProfileReportScam => 'Мошенничество';

  @override
  String get viewedProfileReportPornography => 'Порнография';

  @override
  String get viewedProfileReportOther => 'Другое';

  @override
  String get viewedProfileReportAccepted => 'Жалоба принята';

  @override
  String get viewedProfileReportRateLimited =>
      'Сейчас нельзя отправить ещё одну жалобу на этого пользователя';

  @override
  String get viewedProfileReportSending => 'Жалоба уже отправляется';

  @override
  String get viewedProfileReportBlockTitle => 'Заблокировать пользователя?';

  @override
  String viewedProfileReportBlockContent(Object name) {
    return '$name не сможет просматривать ваш профиль, видеть статус и местоположение или писать вам.';
  }

  @override
  String viewedProfileDistanceMeters(int value) {
    return '$value м';
  }

  @override
  String viewedProfileDistanceKilometers(int value) {
    return '$value км';
  }

  @override
  String get viewedProfileUsernameCopied => 'Никнейм скопирован';

  @override
  String viewedProfileUserFriends(String name) {
    return 'Друны $name';
  }

  @override
  String get viewedProfileFriendsTitle => 'друны';

  @override
  String viewedProfileMutualFriends(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count общих друзей',
      many: '$count общих друзей',
      few: '$count общих друга',
      one: '$count общий друг',
      zero: 'нет общих друзей',
    );
    return '$_temp0';
  }

  @override
  String get viewedProfileNoFriends => 'нет друзей';

  @override
  String get viewedProfileFriendIsYou => 'друг это я';

  @override
  String get nearbyTitle => 'люди рядом';

  @override
  String get nearbyFilters => 'фильтры';

  @override
  String get nearbyAge => 'возраст';

  @override
  String get nearbyAgeFrom => 'от';

  @override
  String get nearbyAgeTo => 'до';

  @override
  String get nearbyAgeInvalid =>
      'Введите возраст от 18 до 99 лет: значение «от» не должно быть больше «до».';

  @override
  String get nearbyAgeInvalidShort => 'от 18 до 99';

  @override
  String get nearbyApply => 'применить';

  @override
  String get nearbyEmpty => 'рядом пока никого нет';

  @override
  String get nearbyLoadFailed => 'не удалось загрузить людей рядом';

  @override
  String get nearbyLocationRequiredTitle => 'Нужна геолокация';

  @override
  String get nearbyLocationRequiredContent =>
      'Поделитесь актуальной геопозицией, чтобы увидеть людей рядом.';

  @override
  String get nearbyLocationUpdate => 'обновить геолокацию';

  @override
  String get nearbyLocationUpdateShort => 'обновить';

  @override
  String get nearbyLocationUnavailable =>
      'Не удалось получить геолокацию. Попробуйте ещё раз.';

  @override
  String get nearbyRateLimited =>
      'Слишком много обновлений. Попробуйте через минуту.';

  @override
  String get messageNotAvailable => 'Это сообщение больше недоступно.';

  @override
  String get messageJumpFailed =>
      'Не удалось открыть сообщение. Попробуйте ещё раз.';

  @override
  String get settingsNearbyVisibility => 'люди рядом';

  @override
  String get nearbyHiddenTitle => 'вы скрыты из людей рядом';

  @override
  String get nearbyHiddenContent =>
      'Включите видимость, чтобы видеть людей рядом.';

  @override
  String get nearbyEnableVisibility => 'включить';

  @override
  String get nearbyVisibilitySaveFailed =>
      'Не удалось изменить видимость. Попробуйте ещё раз.';
}
