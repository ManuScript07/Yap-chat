import 'package:auto_route/auto_route.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:yap_chat/repositories/feed/feed.dart';
import 'package:yap_chat/router/router.gr.dart';

Future<void> openFeedComposer(
  BuildContext context, {
  FeedPost? repost,
  FeedPost? edit,
}) async {
  if (context.read<FeedPostPublisher?>() == null) return;
  final router = StackRouterScope.of(
    context,
  )?.controller.root.innerRouterOf<StackRouter>(AuthGateRoute.name);
  if (router == null || router.current.name == FeedComposerRoute.name) return;
  await router.push<void>(FeedComposerRoute(repost: repost, edit: edit));
}
