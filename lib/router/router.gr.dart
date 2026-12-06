// dart format width=80
// GENERATED CODE - DO NOT MODIFY BY HAND

// **************************************************************************
// AutoRouterGenerator
// **************************************************************************

// ignore_for_file: type=lint
// coverage:ignore-file

// ignore_for_file: no_leading_underscores_for_library_prefixes

import 'dart:async' as _i31;

import 'package:auto_route/auto_route.dart' as _i24;
import 'package:flutter/foundation.dart' as _i25;
import 'package:flutter/material.dart' as _i27;
import 'package:yap_chat/core/core.dart' as _i30;
import 'package:yap_chat/features/auth/view/auth_failure_page.dart' as _i4;
import 'package:yap_chat/features/auth/view/auth_gate_page.dart' as _i5;
import 'package:yap_chat/features/auth/view/banned_account_page.dart' as _i6;
import 'package:yap_chat/features/auth/view/profile_setup_page.dart' as _i18;
import 'package:yap_chat/features/auth/view/splash_page.dart' as _i20;
import 'package:yap_chat/features/auth/view/welcome_page.dart' as _i23;
import 'package:yap_chat/features/chat/view/chat_page.dart' as _i7;
import 'package:yap_chat/features/chats/data/data.dart' as _i26;
import 'package:yap_chat/features/chats/view/chats_page.dart' as _i8;
import 'package:yap_chat/features/friends/view/add_friend_by_phone_page.dart'
    as _i1;
import 'package:yap_chat/features/friends/view/add_friend_by_username_page.dart'
    as _i2;
import 'package:yap_chat/features/friends/view/add_friend_page.dart' as _i3;
import 'package:yap_chat/features/friends/view/friends_page.dart' as _i13;
import 'package:yap_chat/features/main/view/main_page.dart' as _i14;
import 'package:yap_chat/features/nearby/view/nearby_people_page.dart' as _i15;
import 'package:yap_chat/features/new_chat/view/new_chat_page.dart' as _i16;
import 'package:yap_chat/features/profile/view/profile_page.dart' as _i17;
import 'package:yap_chat/features/profile/view/user_friends_page.dart' as _i21;
import 'package:yap_chat/features/profile/view/viewed_profile_page.dart'
    as _i22;
import 'package:yap_chat/features/recommendations/view/feed_composer_page.dart'
    as _i9;
import 'package:yap_chat/features/recommendations/view/feed_inbox_moderation_page.dart'
    as _i10;
import 'package:yap_chat/features/recommendations/view/feed_inbox_page.dart'
    as _i11;
import 'package:yap_chat/features/recommendations/view/feed_post_details.dart'
    as _i12;
import 'package:yap_chat/features/recommendations/view/recommendations_page.dart'
    as _i19;
import 'package:yap_chat/repositories/feed/feed.dart' as _i29;
import 'package:yap_chat/repositories/repositories.dart' as _i28;

/// generated route for
/// [_i1.AddFriendByPhonePage]
class AddFriendByPhoneRoute extends _i24.PageRouteInfo<void> {
  const AddFriendByPhoneRoute({List<_i24.PageRouteInfo>? children})
    : super(AddFriendByPhoneRoute.name, initialChildren: children);

  static const String name = 'AddFriendByPhoneRoute';

  static _i24.PageInfo page = _i24.PageInfo(
    name,
    builder: (data) {
      return const _i1.AddFriendByPhonePage();
    },
  );
}

/// generated route for
/// [_i2.AddFriendByUsernamePage]
class AddFriendByUsernameRoute extends _i24.PageRouteInfo<void> {
  const AddFriendByUsernameRoute({List<_i24.PageRouteInfo>? children})
    : super(AddFriendByUsernameRoute.name, initialChildren: children);

  static const String name = 'AddFriendByUsernameRoute';

  static _i24.PageInfo page = _i24.PageInfo(
    name,
    builder: (data) {
      return const _i2.AddFriendByUsernamePage();
    },
  );
}

/// generated route for
/// [_i3.AddFriendPage]
class AddFriendRoute extends _i24.PageRouteInfo<void> {
  const AddFriendRoute({List<_i24.PageRouteInfo>? children})
    : super(AddFriendRoute.name, initialChildren: children);

  static const String name = 'AddFriendRoute';

  static _i24.PageInfo page = _i24.PageInfo(
    name,
    builder: (data) {
      return const _i3.AddFriendPage();
    },
  );
}

/// generated route for
/// [_i4.AuthFailurePage]
class AuthFailureRoute extends _i24.PageRouteInfo<void> {
  const AuthFailureRoute({List<_i24.PageRouteInfo>? children})
    : super(AuthFailureRoute.name, initialChildren: children);

  static const String name = 'AuthFailureRoute';

  static _i24.PageInfo page = _i24.PageInfo(
    name,
    builder: (data) {
      return const _i4.AuthFailurePage();
    },
  );
}

/// generated route for
/// [_i5.AuthGatePage]
class AuthGateRoute extends _i24.PageRouteInfo<void> {
  const AuthGateRoute({List<_i24.PageRouteInfo>? children})
    : super(AuthGateRoute.name, initialChildren: children);

  static const String name = 'AuthGateRoute';

  static _i24.PageInfo page = _i24.PageInfo(
    name,
    builder: (data) {
      return const _i5.AuthGatePage();
    },
  );
}

/// generated route for
/// [_i6.BannedAccountPage]
class BannedAccountRoute extends _i24.PageRouteInfo<void> {
  const BannedAccountRoute({List<_i24.PageRouteInfo>? children})
    : super(BannedAccountRoute.name, initialChildren: children);

  static const String name = 'BannedAccountRoute';

  static _i24.PageInfo page = _i24.PageInfo(
    name,
    builder: (data) {
      return const _i6.BannedAccountPage();
    },
  );
}

/// generated route for
/// [_i7.ChatPage]
class ChatRoute extends _i24.PageRouteInfo<ChatRouteArgs> {
  ChatRoute({
    _i25.Key? key,
    required _i26.Chat chat,
    List<_i24.PageRouteInfo>? children,
  }) : super(
         ChatRoute.name,
         args: ChatRouteArgs(key: key, chat: chat),
         initialChildren: children,
       );

  static const String name = 'ChatRoute';

  static _i24.PageInfo page = _i24.PageInfo(
    name,
    builder: (data) {
      final args = data.argsAs<ChatRouteArgs>();
      return _i7.ChatPage(key: args.key, chat: args.chat);
    },
  );
}

class ChatRouteArgs {
  const ChatRouteArgs({this.key, required this.chat});

  final _i25.Key? key;

  final _i26.Chat chat;

  @override
  String toString() {
    return 'ChatRouteArgs{key: $key, chat: $chat}';
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! ChatRouteArgs) return false;
    return key == other.key && chat == other.chat;
  }

  @override
  int get hashCode => key.hashCode ^ chat.hashCode;
}

/// generated route for
/// [_i8.ChatsPage]
class ChatsRoute extends _i24.PageRouteInfo<void> {
  const ChatsRoute({List<_i24.PageRouteInfo>? children})
    : super(ChatsRoute.name, initialChildren: children);

  static const String name = 'ChatsRoute';

  static _i24.PageInfo page = _i24.PageInfo(
    name,
    builder: (data) {
      return const _i8.ChatsPage();
    },
  );
}

/// generated route for
/// [_i9.FeedComposerPage]
class FeedComposerRoute extends _i24.PageRouteInfo<FeedComposerRouteArgs> {
  FeedComposerRoute({
    _i27.Key? key,
    _i28.FeedPost? repost,
    _i28.FeedPost? edit,
    List<_i24.PageRouteInfo>? children,
  }) : super(
         FeedComposerRoute.name,
         args: FeedComposerRouteArgs(key: key, repost: repost, edit: edit),
         initialChildren: children,
       );

  static const String name = 'FeedComposerRoute';

  static _i24.PageInfo page = _i24.PageInfo(
    name,
    builder: (data) {
      final args = data.argsAs<FeedComposerRouteArgs>(
        orElse: () => const FeedComposerRouteArgs(),
      );
      return _i9.FeedComposerPage(
        key: args.key,
        repost: args.repost,
        edit: args.edit,
      );
    },
  );
}

class FeedComposerRouteArgs {
  const FeedComposerRouteArgs({this.key, this.repost, this.edit});

  final _i27.Key? key;

  final _i28.FeedPost? repost;

  final _i28.FeedPost? edit;

  @override
  String toString() {
    return 'FeedComposerRouteArgs{key: $key, repost: $repost, edit: $edit}';
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! FeedComposerRouteArgs) return false;
    return key == other.key && repost == other.repost && edit == other.edit;
  }

  @override
  int get hashCode => key.hashCode ^ repost.hashCode ^ edit.hashCode;
}

/// generated route for
/// [_i10.FeedInboxModerationScreen]
class FeedInboxModerationRoute
    extends _i24.PageRouteInfo<FeedInboxModerationRouteArgs> {
  FeedInboxModerationRoute({
    _i27.Key? key,
    _i29.FeedInboxItem? notice,
    _i30.AccountSessionSnapshot? account,
    List<_i24.PageRouteInfo>? children,
  }) : super(
         FeedInboxModerationRoute.name,
         args: FeedInboxModerationRouteArgs(
           key: key,
           notice: notice,
           account: account,
         ),
         initialChildren: children,
       );

  static const String name = 'FeedInboxModerationRoute';

  static _i24.PageInfo page = _i24.PageInfo(
    name,
    builder: (data) {
      final args = data.argsAs<FeedInboxModerationRouteArgs>(
        orElse: () => const FeedInboxModerationRouteArgs(),
      );
      return _i10.FeedInboxModerationScreen(
        key: args.key,
        notice: args.notice,
        account: args.account,
      );
    },
  );
}

class FeedInboxModerationRouteArgs {
  const FeedInboxModerationRouteArgs({this.key, this.notice, this.account});

  final _i27.Key? key;

  final _i29.FeedInboxItem? notice;

  final _i30.AccountSessionSnapshot? account;

  @override
  String toString() {
    return 'FeedInboxModerationRouteArgs{key: $key, notice: $notice, account: $account}';
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! FeedInboxModerationRouteArgs) return false;
    return key == other.key &&
        notice == other.notice &&
        account == other.account;
  }

  @override
  int get hashCode => key.hashCode ^ notice.hashCode ^ account.hashCode;
}

/// generated route for
/// [_i11.FeedInboxScreen]
class FeedInboxRoute extends _i24.PageRouteInfo<void> {
  const FeedInboxRoute({List<_i24.PageRouteInfo>? children})
    : super(FeedInboxRoute.name, initialChildren: children);

  static const String name = 'FeedInboxRoute';

  static _i24.PageInfo page = _i24.PageInfo(
    name,
    builder: (data) {
      return const _i11.FeedInboxScreen();
    },
  );
}

/// generated route for
/// [_i12.FeedPostDetailsPage]
class FeedPostDetailsRoute
    extends _i24.PageRouteInfo<FeedPostDetailsRouteArgs> {
  FeedPostDetailsRoute({
    _i27.Key? key,
    required String id,
    _i12.FeedPostDetailsPreview? preview,
    String? commentId,
    List<_i24.PageRouteInfo>? children,
  }) : super(
         FeedPostDetailsRoute.name,
         args: FeedPostDetailsRouteArgs(
           key: key,
           id: id,
           preview: preview,
           commentId: commentId,
         ),
         rawPathParams: {'id': id},
         initialChildren: children,
       );

  static const String name = 'FeedPostDetailsRoute';

  static _i24.PageInfo page = _i24.PageInfo(
    name,
    builder: (data) {
      final pathParams = data.inheritedPathParams;
      final args = data.argsAs<FeedPostDetailsRouteArgs>(
        orElse: () => FeedPostDetailsRouteArgs(id: pathParams.getString('id')),
      );
      return _i12.FeedPostDetailsPage(
        key: args.key,
        id: args.id,
        preview: args.preview,
        commentId: args.commentId,
      );
    },
  );
}

class FeedPostDetailsRouteArgs {
  const FeedPostDetailsRouteArgs({
    this.key,
    required this.id,
    this.preview,
    this.commentId,
  });

  final _i27.Key? key;

  final String id;

  final _i12.FeedPostDetailsPreview? preview;

  final String? commentId;

  @override
  String toString() {
    return 'FeedPostDetailsRouteArgs{key: $key, id: $id, preview: $preview, commentId: $commentId}';
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! FeedPostDetailsRouteArgs) return false;
    return key == other.key &&
        id == other.id &&
        preview == other.preview &&
        commentId == other.commentId;
  }

  @override
  int get hashCode =>
      key.hashCode ^ id.hashCode ^ preview.hashCode ^ commentId.hashCode;
}

/// generated route for
/// [_i13.FriendsPage]
class FriendsRoute extends _i24.PageRouteInfo<void> {
  const FriendsRoute({List<_i24.PageRouteInfo>? children})
    : super(FriendsRoute.name, initialChildren: children);

  static const String name = 'FriendsRoute';

  static _i24.PageInfo page = _i24.PageInfo(
    name,
    builder: (data) {
      return const _i13.FriendsPage();
    },
  );
}

/// generated route for
/// [_i14.MainPage]
class MainRoute extends _i24.PageRouteInfo<void> {
  const MainRoute({List<_i24.PageRouteInfo>? children})
    : super(MainRoute.name, initialChildren: children);

  static const String name = 'MainRoute';

  static _i24.PageInfo page = _i24.PageInfo(
    name,
    builder: (data) {
      return const _i14.MainPage();
    },
  );
}

/// generated route for
/// [_i15.NearbyPeoplePage]
class NearbyPeopleRoute extends _i24.PageRouteInfo<NearbyPeopleRouteArgs> {
  NearbyPeopleRoute({
    _i27.Key? key,
    _i31.Future<void> Function(_i27.BuildContext, String)? openProfile,
    List<_i24.PageRouteInfo>? children,
  }) : super(
         NearbyPeopleRoute.name,
         args: NearbyPeopleRouteArgs(key: key, openProfile: openProfile),
         initialChildren: children,
       );

  static const String name = 'NearbyPeopleRoute';

  static _i24.PageInfo page = _i24.PageInfo(
    name,
    builder: (data) {
      final args = data.argsAs<NearbyPeopleRouteArgs>(
        orElse: () => const NearbyPeopleRouteArgs(),
      );
      return _i15.NearbyPeoplePage(
        key: args.key,
        openProfile: args.openProfile,
      );
    },
  );
}

class NearbyPeopleRouteArgs {
  const NearbyPeopleRouteArgs({this.key, this.openProfile});

  final _i27.Key? key;

  final _i31.Future<void> Function(_i27.BuildContext, String)? openProfile;

  @override
  String toString() {
    return 'NearbyPeopleRouteArgs{key: $key, openProfile: $openProfile}';
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! NearbyPeopleRouteArgs) return false;
    return key == other.key;
  }

  @override
  int get hashCode => key.hashCode;
}

/// generated route for
/// [_i16.NewChatPage]
class NewChatRoute extends _i24.PageRouteInfo<void> {
  const NewChatRoute({List<_i24.PageRouteInfo>? children})
    : super(NewChatRoute.name, initialChildren: children);

  static const String name = 'NewChatRoute';

  static _i24.PageInfo page = _i24.PageInfo(
    name,
    builder: (data) {
      return const _i16.NewChatPage();
    },
  );
}

/// generated route for
/// [_i17.ProfilePage]
class ProfileRoute extends _i24.PageRouteInfo<void> {
  const ProfileRoute({List<_i24.PageRouteInfo>? children})
    : super(ProfileRoute.name, initialChildren: children);

  static const String name = 'ProfileRoute';

  static _i24.PageInfo page = _i24.PageInfo(
    name,
    builder: (data) {
      return const _i17.ProfilePage();
    },
  );
}

/// generated route for
/// [_i18.ProfileSetupPage]
class ProfileSetupRoute extends _i24.PageRouteInfo<void> {
  const ProfileSetupRoute({List<_i24.PageRouteInfo>? children})
    : super(ProfileSetupRoute.name, initialChildren: children);

  static const String name = 'ProfileSetupRoute';

  static _i24.PageInfo page = _i24.PageInfo(
    name,
    builder: (data) {
      return const _i18.ProfileSetupPage();
    },
  );
}

/// generated route for
/// [_i19.RecommendationsPage]
class RecommendationsRoute extends _i24.PageRouteInfo<void> {
  const RecommendationsRoute({List<_i24.PageRouteInfo>? children})
    : super(RecommendationsRoute.name, initialChildren: children);

  static const String name = 'RecommendationsRoute';

  static _i24.PageInfo page = _i24.PageInfo(
    name,
    builder: (data) {
      return const _i19.RecommendationsPage();
    },
  );
}

/// generated route for
/// [_i20.SplashPage]
class SplashRoute extends _i24.PageRouteInfo<void> {
  const SplashRoute({List<_i24.PageRouteInfo>? children})
    : super(SplashRoute.name, initialChildren: children);

  static const String name = 'SplashRoute';

  static _i24.PageInfo page = _i24.PageInfo(
    name,
    builder: (data) {
      return const _i20.SplashPage();
    },
  );
}

/// generated route for
/// [_i21.UserFriendsPage]
class UserFriendsRoute extends _i24.PageRouteInfo<UserFriendsRouteArgs> {
  UserFriendsRoute({
    _i27.Key? key,
    required String userId,
    required String userName,
    List<_i24.PageRouteInfo>? children,
  }) : super(
         UserFriendsRoute.name,
         args: UserFriendsRouteArgs(
           key: key,
           userId: userId,
           userName: userName,
         ),
         initialChildren: children,
       );

  static const String name = 'UserFriendsRoute';

  static _i24.PageInfo page = _i24.PageInfo(
    name,
    builder: (data) {
      final args = data.argsAs<UserFriendsRouteArgs>();
      return _i21.UserFriendsPage(
        key: args.key,
        userId: args.userId,
        userName: args.userName,
      );
    },
  );
}

class UserFriendsRouteArgs {
  const UserFriendsRouteArgs({
    this.key,
    required this.userId,
    required this.userName,
  });

  final _i27.Key? key;

  final String userId;

  final String userName;

  @override
  String toString() {
    return 'UserFriendsRouteArgs{key: $key, userId: $userId, userName: $userName}';
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! UserFriendsRouteArgs) return false;
    return key == other.key &&
        userId == other.userId &&
        userName == other.userName;
  }

  @override
  int get hashCode => key.hashCode ^ userId.hashCode ^ userName.hashCode;
}

/// generated route for
/// [_i22.ViewedProfilePage]
class ViewedProfileRoute extends _i24.PageRouteInfo<ViewedProfileRouteArgs> {
  ViewedProfileRoute({
    _i27.Key? key,
    required String userId,
    String? originChatId,
    List<_i24.PageRouteInfo>? children,
  }) : super(
         ViewedProfileRoute.name,
         args: ViewedProfileRouteArgs(
           key: key,
           userId: userId,
           originChatId: originChatId,
         ),
         initialChildren: children,
       );

  static const String name = 'ViewedProfileRoute';

  static _i24.PageInfo page = _i24.PageInfo(
    name,
    builder: (data) {
      final args = data.argsAs<ViewedProfileRouteArgs>();
      return _i22.ViewedProfilePage(
        key: args.key,
        userId: args.userId,
        originChatId: args.originChatId,
      );
    },
  );
}

class ViewedProfileRouteArgs {
  const ViewedProfileRouteArgs({
    this.key,
    required this.userId,
    this.originChatId,
  });

  final _i27.Key? key;

  final String userId;

  final String? originChatId;

  @override
  String toString() {
    return 'ViewedProfileRouteArgs{key: $key, userId: $userId, originChatId: $originChatId}';
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! ViewedProfileRouteArgs) return false;
    return key == other.key &&
        userId == other.userId &&
        originChatId == other.originChatId;
  }

  @override
  int get hashCode => key.hashCode ^ userId.hashCode ^ originChatId.hashCode;
}

/// generated route for
/// [_i23.WelcomePage]
class WelcomeRoute extends _i24.PageRouteInfo<void> {
  const WelcomeRoute({List<_i24.PageRouteInfo>? children})
    : super(WelcomeRoute.name, initialChildren: children);

  static const String name = 'WelcomeRoute';

  static _i24.PageInfo page = _i24.PageInfo(
    name,
    builder: (data) {
      return const _i23.WelcomePage();
    },
  );
}
