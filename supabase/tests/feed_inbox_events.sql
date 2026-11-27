begin;

insert into auth.users(id, is_sso_user, is_anonymous, raw_user_meta_data)
values ('7a000000-0000-4000-8000-000000000001', false, false, '{"name":"Inbox owner"}'),
       ('7a000000-0000-4000-8000-000000000002', false, false, '{"name":"Inbox viewer"}'),
       ('7a000000-0000-4000-8000-000000000003', false, false, '{"name":"Inbox peer"}');

do $$
declare
  owner_id constant uuid := '7a000000-0000-4000-8000-000000000001';
  viewer constant uuid := '7a000000-0000-4000-8000-000000000002';
  peer constant uuid := '7a000000-0000-4000-8000-000000000003';
  post constant uuid := '7a000000-0000-4000-8000-000000000004';
  friends_post constant uuid := '7a000000-0000-4000-8000-000000000005';
  owner_comment constant uuid := '7a000000-0000-4000-8000-000000000006';
  viewer_comment constant uuid := '7a000000-0000-4000-8000-000000000007';
  viewer_reply constant uuid := '7a000000-0000-4000-8000-000000000008';
  peer_reply constant uuid := '7a000000-0000-4000-8000-000000000009';
  repost constant uuid := '7a000000-0000-4000-8000-000000000010';
  quote constant uuid := '7a000000-0000-4000-8000-000000000011';
  like_request constant uuid := '7a000000-0000-4000-8000-000000000012';
  decision constant uuid := '7a000000-0000-4000-8000-000000000013';
  delivery uuid;
  role_name text;
  event_count integer;
begin
  if exists (
    select from pg_class where oid in ('feed.inbox_groups'::regclass, 'feed.inbox_events'::regclass)
      and not relrowsecurity
  ) then raise exception 'Inbox tables require RLS'; end if;
  foreach role_name in array array['anon', 'authenticated', 'service_role',
    'yap_recommendation_worker', 'yap_feed_media_worker', 'yap_feed_vision_worker',
    'yap_recommendation_exporter']
  loop
    if has_table_privilege(role_name, 'feed.inbox_groups', 'select,insert,update,delete')
       or has_table_privilege(role_name, 'feed.inbox_events', 'select,insert,update,delete')
       or has_sequence_privilege(role_name, 'feed.inbox_events_id_seq', 'usage,select,update')
       or has_function_privilege(role_name, 'private.moderate_feed_content(uuid,text,uuid)', 'execute')
       or has_function_privilege(role_name, 'private.record_feed_inbox_event(uuid,text,uuid,uuid,uuid,uuid,timestamptz)', 'execute')
       or has_function_privilege(role_name, 'private.capture_feed_inbox_event()', 'execute')
       or has_function_privilege(role_name, 'private.prune_feed_inbox()', 'execute')
       or has_function_privilege(role_name, 'private.purge_finalized_feed_inbox()', 'execute') then
      raise exception 'Unexpected inbox privilege for %', role_name;
    end if;
  end loop;

  set local role authenticated;
  perform set_config('request.jwt.claim.sub', owner_id::text, true);
  perform public.publish_feed_post(post, 'Original post', 'public', 'en', '{}', null);
  perform public.publish_feed_post(friends_post, 'Closed post', 'friends', 'en', '{}', null);
  perform public.create_feed_comment(owner_comment, post, 'Own root', null);

  perform set_config('request.jwt.claim.sub', viewer::text, true);
  perform public.create_feed_comment(viewer_comment, post, 'New root', null);
  perform public.create_feed_comment(viewer_comment, post, 'New root', null);
  perform public.create_feed_comment(viewer_reply, post, 'Reply to owner', owner_comment);
  perform public.create_feed_repost(repost, post, '', 'public', 'en');
  perform public.create_feed_repost(repost, post, '', 'public', 'en');
  perform public.create_feed_repost(quote, post, 'A quote', 'public', 'en');
  begin
    perform public.create_feed_comment(gen_random_uuid(), friends_post, 'Private attempt', null);
    raise exception 'Unauthorized comment was accepted';
  exception when sqlstate 'PT404' then null;
  end;
  begin
    perform private.moderate_feed_content(decision, 'comment', owner_comment);
    raise exception 'A client could issue a moderation decision';
  exception when insufficient_privilege then null;
  end;
  delivery := (public.get_feed_post(post)->>'delivery_id')::uuid;
  perform public.apply_feed_action(like_request, delivery, 'like', 0);
  perform public.apply_feed_action(like_request, delivery, 'like', 0);
  perform public.apply_feed_action(gen_random_uuid(), delivery, 'unlike', 1);
  reset role;
  if exists (select from feed.post_likes where post_id = post and user_id = viewer) then
    raise exception 'Unliking did not remove the live source';
  end if;
  -- Seed an older window, then prove only the live reaction timestamp matches.
  perform private.record_feed_inbox_event(owner_id, 'post_like', post, post, post, viewer,
    statement_timestamp() - interval '2 hours');

  set local role authenticated;
  perform public.apply_feed_action(gen_random_uuid(), delivery, 'like', 2);
  perform public.set_feed_comment_liked(gen_random_uuid(), owner_comment, true, 0, 1, 1);
  perform public.submit_feed_content_report(gen_random_uuid(), 'comment', owner_comment, 'spam');
  perform set_config('request.jwt.claim.sub', peer::text, true);
  perform public.create_feed_comment(peer_reply, post, 'Reply to another commenter', viewer_comment);
  reset role;

  if (select count(*) from feed.inbox_groups g join feed.inbox_events e on e.group_id = g.id
      where g.recipient_id = owner_id and e.actor_id = viewer and g.kind = 'post_like') <> 2
     or (select count(*) from feed.inbox_groups g
         join feed.inbox_events e on e.group_id = g.id
         join feed.post_likes l on (l.post_id, l.user_id, l.created_at) = (g.post_id, e.actor_id, e.source_at)
         where g.recipient_id = owner_id and g.kind = 'post_like') <> 1 then
    raise exception 'Replays, same-window re-like or old reaction window produced incorrect events';
  end if;
  if (select count(*) from feed.inbox_groups where kind = 'post_comment' and recipient_id = owner_id) <> 1 then
    raise exception 'Post comments did not use one stable group';
  end if;
  if (select count(*) from feed.inbox_groups g join feed.inbox_events e on e.group_id = g.id
      where g.recipient_id = owner_id and g.kind = 'post_comment'
        and e.source_id in (viewer_comment, peer_reply)) <> 2
     or (select count(*) from feed.inbox_groups g join feed.inbox_events e on e.group_id = g.id
         where g.kind = 'comment_reply' and
           ((g.recipient_id, g.subject_id, e.source_id) = (owner_id, owner_comment, viewer_reply)
            or (g.recipient_id, g.subject_id, e.source_id) = (viewer, viewer_comment, peer_reply))) <> 2
     or (select count(*) from feed.inbox_events where source_id = viewer_reply) <> 1
     or exists (select from feed.inbox_groups g join feed.inbox_events e on e.group_id = g.id
                where g.recipient_id = e.actor_id or g.post_id = friends_post) then
    raise exception 'Comment recipients, duplicate delivery or self action is incorrect';
  end if;
  if (select count(*) from feed.inbox_groups g join feed.inbox_events e on e.group_id = g.id
      where g.recipient_id = owner_id and
        ((g.kind, e.source_id) = ('post_repost', repost)
         or (g.kind, e.source_id) = ('post_quote', quote)
         or (g.kind, e.source_id) = ('comment_like', owner_comment))) <> 3 then
    raise exception 'Repost, quote or comment like not recorded as its own event';
  end if;

  set local role authenticated;
  perform public.delete_feed_comment(gen_random_uuid(), peer_reply, 1);
  reset role;
  update feed.posts set moderation_status = 'hidden' where id = friends_post;
  if exists (select from feed.inbox_groups where kind in ('post_moderated', 'comment_moderated')) then
    raise exception 'Report, author deletion or generic hide created a moderation notice';
  end if;
  if not private.moderate_feed_content(decision, 'comment', owner_comment)
     or not private.moderate_feed_content(decision, 'comment', owner_comment)
     or private.moderate_feed_content(gen_random_uuid(), 'comment', owner_comment)
     or not private.moderate_feed_content(gen_random_uuid(), 'post', post) then
    raise exception 'Moderator operation or idempotent replay failed';
  end if;
  begin
    perform private.moderate_feed_content(decision, 'post', post);
    raise exception 'A moderation decision ID was reused for another target';
  exception when invalid_parameter_value then
    if sqlerrm <> 'feed_moderation_decision_conflict' then raise; end if;
  end;
  if (select count(*) from feed.inbox_groups g join feed.inbox_events e on e.group_id = g.id
      where g.recipient_id = owner_id and g.kind in ('post_moderated', 'comment_moderated')
        and e.actor_id is null and e.source_id in (post, owner_comment)) <> 2
     or (select moderation_status from feed.posts where id = post) <> 'hidden'
     or (select moderation_status from feed.comments where id = owner_comment) <> 'hidden' then
    raise exception 'Confirmed moderation did not hide content and emit exactly one owner notice';
  end if;

  select count(*) into event_count from feed.inbox_events;
  perform private.record_feed_inbox_event(owner_id, 'post_like', post, post, post, peer,
    statement_timestamp() - interval '31 days');
  perform private.prune_feed_inbox();
  if (select count(*) from feed.inbox_events) <> event_count
     or exists (select from feed.inbox_groups where created_at <= statement_timestamp() - interval '30 days') then
    raise exception 'Inbox retention failed';
  end if;

  insert into private.account_deletion_requests(target_user_id, requested_at, scheduled_for, requested_by)
    values (viewer, statement_timestamp() - interval '31 days',
      statement_timestamp() - interval '1 day', 'admin');
  perform private.finalize_due_account_deletions(10);
  if not exists (select from private.account_deletion_requests
                 where target_user_id = viewer and finalized_at is not null)
     or not exists (select from public.profiles where id = viewer) then
    raise exception 'The real account finalizer did not leave its expected profile tombstone';
  end if;
  if exists (select from feed.inbox_groups where recipient_id = viewer)
     or exists (select from feed.inbox_events where actor_id = viewer) then
    raise exception 'Finalizing an account retained inbox data addressed to it or attributed to it';
  end if;
  perform private.record_feed_inbox_event(viewer, 'post_like', post, post, post, peer, statement_timestamp());
  if exists (select from feed.inbox_groups where recipient_id = viewer) then
    raise exception 'A finalized inbox can still receive events';
  end if;

  delete from auth.users where id = peer;
  if exists (select from feed.inbox_groups where recipient_id = peer)
     or exists (select from feed.inbox_events where actor_id = peer) then
    raise exception 'Physical account deletion retained inbox data';
  end if;
end;
$$;

rollback;
