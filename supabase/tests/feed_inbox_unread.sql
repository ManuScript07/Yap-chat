begin;

insert into auth.users(id, is_sso_user, is_anonymous, raw_user_meta_data)
values ('7e000000-0000-4000-8000-000000000001', false, false, '{"name":"Inbox owner"}'),
       ('7e000000-0000-4000-8000-000000000002', false, false, '{"name":"First actor"}'),
       ('7e000000-0000-4000-8000-000000000003', false, false, '{"name":"Second actor"}');

do $$
declare
  v_owner constant uuid := '7e000000-0000-4000-8000-000000000001';
  v_actor constant uuid := '7e000000-0000-4000-8000-000000000002';
  v_peer constant uuid := '7e000000-0000-4000-8000-000000000003';
  v_post constant uuid := '7e000000-0000-4000-8000-000000000004';
  v_block_post constant uuid := '7e000000-0000-4000-8000-000000000005';
  v_old_receipt uuid;
  v_new_receipt uuid;
  v_delivery uuid;
  v_summary jsonb;
  v_cursor uuid;
  v_subject uuid;
  v_group uuid;
  v_total integer;
  role_name text;
begin
  foreach role_name in array array['anon','service_role','yap_recommendation_worker',
    'yap_feed_media_worker','yap_feed_vision_worker','yap_recommendation_exporter']
  loop
    if has_function_privilege(role_name, 'public.get_feed_inbox_unread(uuid)', 'execute')
       or has_function_privilege(role_name, 'private.get_feed_inbox_unread_impl(uuid)', 'execute') then
      raise exception 'Unexpected privilege for %', role_name;
    end if;
  end loop;
  if has_function_privilege('authenticated',
       'private.project_feed_inbox_group(uuid,feed.inbox_groups,timestamptz,boolean)', 'execute') then
    raise exception 'Unchecked group projection is executable by clients';
  end if;

  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  perform public.publish_feed_post(v_post, 'Unread count fixture', 'public', 'en', '{}', null);
  perform set_config('request.jwt.claim.sub', v_actor::text, true);
  v_delivery := (public.get_feed_post(v_post)->>'delivery_id')::uuid;
  perform public.apply_feed_action(gen_random_uuid(), v_delivery, 'like', 0);
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  v_old_receipt := (public.get_feed_inbox()->>'read_receipt')::uuid;

  perform set_config('request.jwt.claim.sub', v_peer::text, true);
  v_delivery := (public.get_feed_post(v_post)->>'delivery_id')::uuid;
  perform public.apply_feed_action(gen_random_uuid(), v_delivery, 'like', 0);
  perform set_config('request.jwt.claim.sub', v_owner::text, true);

  v_summary := public.get_feed_inbox_unread();
  if v_summary->'unread_count' is distinct from '1'::jsonb then
    raise exception 'Two events on one group must count once: %', v_summary;
  end if;
  if public.mark_feed_inbox_read(v_old_receipt) is distinct from true
     or public.mark_feed_inbox_read(v_old_receipt) is distinct from true then
    raise exception 'Read receipt cannot be replayed';
  end if;
  if public.get_feed_inbox_unread()->'unread_count' is distinct from '1'::jsonb then
    raise exception 'Older acknowledgement cleared an event received later';
  end if;
  v_new_receipt := (public.get_feed_inbox()->>'read_receipt')::uuid;
  perform public.mark_feed_inbox_read(v_new_receipt);
  if public.get_feed_inbox_unread()->'unread_count' is distinct from '0'::jsonb then
    raise exception 'Unread count was not updated after the latest receipt';
  end if;
  perform public.publish_feed_post(v_block_post, 'Block fixture', 'public', 'en', '{}', null);
  perform set_config('request.jwt.claim.sub', v_actor::text, true);
  v_delivery := (public.get_feed_post(v_block_post)->>'delivery_id')::uuid;
  perform public.apply_feed_action(gen_random_uuid(), v_delivery, 'like', 0);
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  if public.get_feed_inbox_unread()->'unread_count' is distinct from '1'::jsonb then
    raise exception 'New publication reaction should be unread';
  end if;
  reset role;
  insert into public.user_blocks(blocker_user_id, blocked_user_id) values (v_actor, v_owner);
  set local role authenticated;
  if public.get_feed_inbox_unread()->'unread_count' is distinct from '0'::jsonb then
    raise exception 'Unread count discloses activity from a blocked actor';
  end if;
  reset role;

  -- Fill more than one bounded scan and exercise ACL filtering independently
  -- of chronological feed pagination.
  for i in 1..62 loop
    v_subject := gen_random_uuid();
    perform private.record_feed_inbox_event(v_owner,'comment_moderated',v_subject,
      v_post,v_subject,null,statement_timestamp());
  end loop;
  for i in 1..10 loop
    v_subject := gen_random_uuid();
    perform private.record_feed_inbox_event(v_owner,'post_like',v_subject,
      v_subject,v_subject,v_actor,statement_timestamp());
  end loop;
  perform private.record_feed_inbox_event(v_owner,'post_moderated',gen_random_uuid(),
    v_post,gen_random_uuid(),null,statement_timestamp() - interval '31 days');

  set local role authenticated;
  v_summary := public.get_feed_inbox_unread();
  v_total := (v_summary->>'unread_count')::integer;
  v_cursor := (v_summary->>'next_cursor')::uuid;
  if v_cursor is null or v_total > 60 then
    raise exception 'Unbounded summary or missing continuation: %', v_summary;
  end if;
  v_summary := public.get_feed_inbox_unread(v_cursor);
  v_total := v_total + (v_summary->>'unread_count')::integer;
  if v_summary->>'next_cursor' is not null or v_total <> 62 then
    raise exception 'Continuation counted invisible or expired groups: %', v_total;
  end if;
  perform set_config('request.jwt.claim.sub', v_actor::text, true);
  begin
    perform public.get_feed_inbox_unread(v_cursor);
    raise exception 'A foreign unread cursor was accepted';
  exception when sqlstate 'PT410' then null;
  end;
  reset role;

  select id into v_group from feed.inbox_groups
  where recipient_id = v_owner and kind = 'post_like' and post_id = v_post;
  begin
    insert into feed.inbox_events(group_id, recipient_id, actor_id, source_id, created_at, source_at)
    values (v_group, v_peer, v_actor, gen_random_uuid(), statement_timestamp(), statement_timestamp());
    raise exception 'The unread index can attribute an event to the wrong recipient';
  exception when foreign_key_violation then null;
  end;
end;
$$;

rollback;
