import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:yap_chat/core/services/services.dart';
import 'package:yap_chat/repositories/feed/feed.dart';
import 'package:yap_chat/router/router.gr.dart';

Future<void> openFeedPostRoute(
  StackRouter router,
  String id, {
  String? commentId,
}) async {
  final current = router.current;
  if (current.name == FeedPostDetailsRoute.name) {
    final args = current.argsAs<FeedPostDetailsRouteArgs>();
    if (args.id == id && (commentId == null || args.commentId == commentId)) {
      return;
    }
  }
  unawaited(
    router.push<void>(FeedPostDetailsRoute(id: id, commentId: commentId)),
  );
  await WidgetsBinding.instance.endOfFrame;
}

Future<bool> openFeedAwareLink(BuildContext context, Uri uri) async {
  final id = FeedPostLink.tryParse(uri);
  if (id == null || context.read<IFeedRepository?>() == null) {
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }
  final router = StackRouterScope.of(context)?.controller.root
      .innerRouterOf<StackRouter>(AuthGateRoute.name);
  if (router == null || ModalRoute.isCurrentOf(context) == false) return false;
  await openFeedPostRoute(router, id);
  return true;
}
