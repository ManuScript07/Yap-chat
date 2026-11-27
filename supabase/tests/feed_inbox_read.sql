begin;

insert into auth.users(id, is_sso_user, is_anonymous, raw_user_meta_data)
values ('7c000000-0000-4000-8000-000000000001', false, false, '{"name":"Inbox reader"}'),
       ('7c000000-0000-4000-8000-000000000002', false, false, '{"name":"First actor"}'),
       ('7c000000-0000-4000-8000-000000000003', false, false, '{"name":"Second actor"}');

do $$
declare
  v_owner constant uuid := '7c000000-0000-4000-8000-000000000001';
  v_actor constant uuid := '7c000000-0000-4000-8000-000000000002';
  v_peer constant uuid := '7c000000-0000-4000-8000-000000000003';
  v_post constant uuid := '7c000000-0000-4000-8000-000000000004';
  v_comment constant uuid := '7c000000-0000-4000-8000-000000000005';
  v_actor_comment constant uuid := '7c000000-0000-4000-8000-000000000006';
  v_repost constant uuid := '7c000000-0000-4000-8000-000000000007';
  v_quote constant uuid := '7c000000-0000-4000-8000-000000000008';
  v_decision constant uuid := '7c000000-0000-4000-8000-000000000009';
  v_peer_comment constant uuid := '7c000000-0000-4000-8000-000000000010';
  v_delivery uuid;
  v_peer_delivery uuid;
  v_old_receipt uuid;
  v_first_receipt uuid;
  v_cursor uuid;
  v_first uuid;
  v_page jsonb;
  v_group jsonb;
  v_missing uuid;
  role_name text;
begin
  foreach role_name in array array['anon','service_role','yap_recommendation_worker',
    'yap_feed_media_worker','yap_feed_vision_worker','yap_recommendation_exporter']
  loop
    if has_function_privilege(role_name, 'public.get_feed_inbox(uuid,integer)', 'execute')
       or has_function_privilege(role_name, 'public.mark_feed_inbox_read(uuid)', 'execute')
       or has_function_privilege(role_name, 'private.get_feed_inbox_impl(uuid,integer)', 'execute')
       or has_function_privilege(role_name, 'private.mark_feed_inbox_read_impl(uuid)', 'execute') then
      raise exception 'Unexpected RPC grant for %', role_name;
    end if;
  end loop;
  if has_function_privilege('authenticated', 'private.project_feed_inbox_group(uuid,feed.inbox_groups,timestamptz)', 'execute')
     or has_table_privilege('authenticated','feed.inbox_read_receipts','select,insert,update,delete')
     or has_table_privilege('authenticated','feed.inbox_seen_events','select,insert,update,delete') then
    raise exception 'Raw receipt or unchecked reader is accessible to a client';
  end if;
  if exists (select from pg_class where oid in ('feed.inbox_read_receipts'::regclass,
    'feed.inbox_seen_events'::regclass) and not relrowsecurity) then
    raise exception 'Inbox read state tables require RLS';
  end if;

  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  perform public.publish_feed_post(v_post, 'Public publication', 'public', 'en', '{}', null);
  perform public.create_feed_comment(v_comment, v_post, 'Owner comment', null);
  perform set_config('request.jwt.claim.sub', v_actor::text, true);
  v_delivery := (public.get_feed_post(v_post)->>'delivery_id')::uuid;
  perform public.apply_feed_action(gen_random_uuid(), v_delivery, 'like', 0);
  perform public.create_feed_comment(v_actor_comment, v_post, 'Actor comment', null);
  perform public.create_feed_repost(v_repost, v_post, '', 'public', 'en');
  perform public.create_feed_repost(v_quote, v_post, 'Private quote', 'friends', 'en');

  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  v_page := public.get_feed_inbox(null, 1);
  v_cursor := (v_page->>'next_cursor')::uuid;
  v_first := (v_page#>>'{items,0,id}')::uuid;
  v_first_receipt := (v_page->>'read_receipt')::uuid;
  if v_cursor is null or jsonb_array_length(v_page->'items') <> 1 then
    raise exception 'First page failed to paginate: %', v_page;
  end if;
  begin
    perform public.get_feed_inbox(null, 31);
    raise exception 'Unbounded page size accepted';
  exception when invalid_parameter_value then null;
  end;
  v_page := public.get_feed_inbox(v_cursor, 20);
  if jsonb_array_length(v_page->'items') <> 2 or exists (
    select from jsonb_array_elements(v_page->'items') i where i->>'id' = v_first::text
  ) then raise exception 'Cursor skipped or repeated rows: %', v_page; end if;

  v_page := public.get_feed_inbox();
  v_old_receipt := (v_page->>'read_receipt')::uuid;
  if v_page->>'page_unread_count' is distinct from '3' or v_old_receipt is null
     or exists (select from jsonb_array_elements(v_page->'items') i where i->>'kind' = 'post_quote')
     or not exists (select from jsonb_array_elements(v_page->'items') i
       where i->>'kind' = 'post_repost' and i->>'post_id' = v_repost::text)
     or not exists (select from jsonb_array_elements(v_page->'items') i
       where i->>'comment_id' = v_actor_comment::text and i->>'comment_preview' = 'Actor comment') then
    raise exception 'Wrong target, unread state or private quote disclosed: %', v_page;
  end if;

  perform set_config('request.jwt.claim.sub', v_peer::text, true);
  begin
    perform public.get_feed_inbox(v_cursor, 20);
    raise exception 'Foreign cursor accepted';
  exception when sqlstate 'PT410' then null;
  end;
  begin
    perform public.mark_feed_inbox_read(v_old_receipt);
    raise exception 'Foreign receipt accepted';
  exception when sqlstate 'PT410' then null;
  end;
  v_peer_delivery := (public.get_feed_post(v_post)->>'delivery_id')::uuid;
  perform public.apply_feed_action(gen_random_uuid(), v_peer_delivery, 'like', 0);

  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  perform public.mark_feed_inbox_read(v_old_receipt);
  perform public.mark_feed_inbox_read(v_old_receipt);
  v_page := public.get_feed_inbox();
  select i into v_group from jsonb_array_elements(v_page->'items') i where i->>'kind' = 'post_like';
  if v_group->>'actor_count' is distinct from '2' or v_group->>'unread' is distinct from 'true'
     or v_page->>'page_unread_count' is distinct from '1' then
    raise exception 'An older acknowledgment swallowed a new actor: %', v_page;
  end if;
  perform public.mark_feed_inbox_read((v_page->>'read_receipt')::uuid);
  v_page := public.get_feed_inbox();
  if v_page->>'page_unread_count' is distinct from '0' or v_page->>'read_receipt' is not null then
    raise exception 'Read receipt did not clear only the represented unread events: %', v_page;
  end if;
  perform public.submit_feed_content_report(gen_random_uuid(), 'comment', v_actor_comment, 'spam');
  if exists (select from jsonb_array_elements(public.get_feed_inbox()->'items') i
    where i->>'comment_id' = v_actor_comment::text) then
    raise exception 'A personally hidden comment still appears in inbox';
  end if;
  perform set_config('request.jwt.claim.sub', v_peer::text, true);
  perform public.create_feed_comment(v_peer_comment, v_post, 'A disappearing comment', null);
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  v_page := public.get_feed_inbox();
  if not exists (select from jsonb_array_elements(v_page->'items') i
    where i->>'comment_id' = v_peer_comment::text) then
    raise exception 'The current comment is missing';
  end if;
  perform set_config('request.jwt.claim.sub', v_peer::text, true);
  perform public.delete_feed_comment(gen_random_uuid(), v_peer_comment, 1);
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  perform public.mark_feed_inbox_read((v_page->>'read_receipt')::uuid);
  if exists (select from jsonb_array_elements(public.get_feed_inbox()->'items') i
    where i->>'comment_id' = v_peer_comment::text) then
    raise exception 'Deleted comment is still visible after refreshing';
  end if;
  reset role;
  insert into public.user_blocks(blocker_user_id, blocked_user_id) values (v_actor, v_owner);
  set local role authenticated;
  v_page := public.get_feed_inbox();
  select i into v_group from jsonb_array_elements(v_page->'items') i where i->>'kind' = 'post_like';
  if v_group->>'actor_count' is distinct from '1'
     or v_group#>>'{actors,0,id}' is distinct from v_peer::text
     or position(v_actor::text in v_page::text) > 0 then
    raise exception 'Blocking leaks actor identity or counts: %', v_page;
  end if;
  perform set_config('request.jwt.claim.sub', v_peer::text, true);
  perform public.apply_feed_action(gen_random_uuid(), v_peer_delivery, 'unlike', 1);
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  if jsonb_array_length(public.get_feed_inbox()->'items') <> 0 then
    raise exception 'Unlike or block left an inaccessible event visible';
  end if;
  reset role;

  perform private.moderate_feed_content(v_decision, 'comment', v_comment);
  set local role authenticated;
  v_group := public.get_feed_inbox()#>'{items,0}';
  if v_group->>'kind' is distinct from 'comment_moderated'
     or v_group->>'decision_id' is distinct from v_decision::text
     or v_group ?| array['post_id','comment_id','comment_preview','thumbnail']
     or v_group->'actors' is distinct from '[]'::jsonb then
    raise exception 'Moderation notice leaked original content or author: %', v_group;
  end if;
  reset role;

  -- Ghost groups still advance the seek cursor without filling the visible page.
  for i in 1..65 loop
    v_missing := gen_random_uuid();
    perform private.record_feed_inbox_event(v_owner, 'post_like', v_missing, v_missing,
      v_missing, v_actor, statement_timestamp() + interval '1 minute');
  end loop;
  set local role authenticated;
  v_page := public.get_feed_inbox();
  if jsonb_array_length(v_page->'items') <> 0 or v_page->>'next_cursor' is null then
    raise exception 'Bounded invisible page cannot continue: %', v_page;
  end if;
  v_page := public.get_feed_inbox((v_page->>'next_cursor')::uuid, 20);
  if v_page#>>'{items,0,decision_id}' is distinct from v_decision::text then
    raise exception 'Continuing past empty candidates did not recover the visible row: %', v_page;
  end if;
  reset role;
  update feed.inbox_read_receipts set expires_at = statement_timestamp() - interval '1 second'
  where id = v_first_receipt;
  set local role authenticated;
  begin
    perform public.mark_feed_inbox_read(v_first_receipt);
    raise exception 'Expired receipt accepted';
  exception when sqlstate 'PT410' then null;
  end;
  reset role;
end;
$$;

rollback;
