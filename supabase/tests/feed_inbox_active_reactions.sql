begin;

do $$
declare
  v_owner uuid := gen_random_uuid();
  v_post uuid := gen_random_uuid();
  v_large_post uuid := gen_random_uuid();
  v_comment uuid := gen_random_uuid();
  v_actors uuid[] := array(select gen_random_uuid() from generate_series(1, 133));
  v_bucket timestamptz := date_trunc('hour', statement_timestamp() - interval '1 hour');
  v_group uuid;
  v_large_group uuid;
  v_event bigint;
  v_receipt uuid;
  v_next_receipt uuid;
  v_page jsonb;
  v_item jsonb;
  v_role text;
begin
  if not exists (
    select from pg_proc
    where oid = 'private.feed_inbox_visible_events(uuid,feed.inbox_groups,feed.posts,feed.comments,timestamptz,boolean,integer)'::regprocedure
      and not prosecdef and 'search_path=""' = any(proconfig)
  ) then
    raise exception 'Visible inbox events must use a fixed search path and invoker rights';
  end if;

  foreach v_role in array array['anon','authenticated','service_role','yap_recommendation_worker',
    'yap_feed_media_worker','yap_feed_vision_worker','yap_recommendation_exporter']
  loop
    if has_function_privilege(v_role, 'private.deactivate_feed_inbox_reaction()', 'execute')
      or has_function_privilege(v_role, 'private.backfill_feed_inbox_active_events()', 'execute')
      or has_function_privilege(v_role, 'private.maintain_feed_inbox()', 'execute')
      or has_function_privilege(v_role,
        'private.feed_inbox_visible_events(uuid,feed.inbox_groups,feed.posts,feed.comments,timestamptz,boolean,integer)', 'execute')
      or has_column_privilege(v_role, 'feed.inbox_events', 'active', 'select,update') then
      raise exception 'Internal event access granted to %', v_role;
    end if;
  end loop;

  if exists (select from cron.job where jobname='backfill-feed-inbox-active-events' and database=current_database())
      or not exists (select from cron.job where jobname='cleanup-feed-inbox-events' and database=current_database()
        and active and command='select private.maintain_feed_inbox()') then
    raise exception 'The backfill must reuse the scheduled inbox cleanup';
  end if;

  insert into auth.users(id,is_sso_user,is_anonymous,raw_user_meta_data)
    select id,false,false,'{}' from unnest(array[v_owner] || v_actors) as u(id);

  set local role authenticated;
  perform set_config('request.jwt.claim.sub',v_owner::text,true);
  perform public.publish_feed_post(v_post,'Reaction withdrawal fixture','public','en','{}',null);
  perform public.publish_feed_post(v_large_post,'Large inbox group fixture','public','en','{}',null);
  perform public.create_feed_comment(v_comment,v_post,'Like fixture',null);
  reset role;

  insert into feed.post_likes(user_id,post_id,post_version,epoch,created_at)
    select actor,v_post,1,1,v_bucket + pos * interval '1 second'
    from unnest(v_actors[1:80]) with ordinality as a(actor,pos);
  select id into strict v_group from feed.inbox_groups where subject_id=v_post and kind='post_like';
  select id into strict v_event from feed.inbox_events where group_id=v_group and actor_id=v_actors[80];

  set local role authenticated;
  v_page := public.get_feed_inbox();
  v_item := v_page->'items'->0;
  v_receipt := (v_page->>'read_receipt')::uuid;
  if v_item->'actor_count' is distinct from '80'::jsonb or v_item ? 'actor_count_is_lower_bound'
      or jsonb_array_length(v_item->'actors') <> 3 or v_receipt is null then
    raise exception 'Wrong exact count for 80 eligible actors: %', v_item;
  end if;
  reset role;

  if (select cardinality(event_ids) from feed.inbox_read_receipts where id=v_receipt) <> 80 then
    raise exception 'A single exact group receipt must include all 80 events';
  end if;
  delete from feed.post_likes where post_id=v_post and user_id=any(v_actors[17:80]);
  if (select count(*) from feed.inbox_events where group_id=v_group and active=false) <> 64 then
    raise exception 'Unliking did not deactivate matching events';
  end if;

  -- Restore the unknown state of existing rows to exercise reads before and after the migration job.
  update feed.inbox_events set active=null where group_id=v_group;
  for v_iteration in 1..2 loop
    set local role authenticated;
    v_item := public.get_feed_inbox()->'items'->0;
    if v_item->'actor_count' is distinct from '16'::jsonb or v_item ? 'actor_count_is_lower_bound'
        or v_item->'unread' is distinct from 'true'::jsonb
        or public.get_feed_inbox_unread()->'unread_count' is distinct from '1'::jsonb then
      raise exception 'Revoked reactions hid the 16 remaining actors: %', v_item;
    end if;
    reset role;
    if v_iteration=1 then perform private.maintain_feed_inbox(); end if;
  end loop;
  if exists (select from feed.inbox_events where group_id=v_group and active is null)
      or (select count(*) from feed.inbox_events where group_id=v_group and active=false) <> 64 then
    raise exception 'Backfill did not reconcile old activity';
  end if;

  set local role authenticated;
  if public.mark_feed_inbox_read(v_receipt) is distinct from true then
    raise exception 'Existing receipt could not mark represented events';
  end if;
  reset role;
  insert into feed.post_likes(user_id,post_id,post_version,epoch,created_at)
    values (v_actors[80],v_post,1,1,v_bucket + interval '80 seconds');
  if not exists (select from feed.inbox_events where id=v_event and seen and active) then
    raise exception 'Same-window re-like lost the event id or its seen state';
  end if;

  insert into feed.comment_likes(user_id,comment_id,comment_version,post_version,epoch,created_at)
    values (v_actors[80],v_comment,1,1,1,v_bucket + interval '80 seconds');
  delete from feed.comment_likes where comment_id=v_comment and user_id=v_actors[80];
  if not exists (select from feed.inbox_events e join feed.inbox_groups g on e.group_id=g.id
      where g.subject_id=v_comment and g.kind='comment_like' and e.active=false) then
    raise exception 'Comment unlike did not deactivate its own event';
  end if;

  insert into feed.post_likes(user_id,post_id,post_version,epoch,created_at)
    select actor,v_large_post,1,1,v_bucket + (pos+200) * interval '1 second'
    from unnest(v_actors) with ordinality as a(actor,pos);
  select id into strict v_large_group from feed.inbox_groups where subject_id=v_large_post and kind='post_like';

  set local role authenticated;
  v_page := public.get_feed_inbox(null,1);
  v_item := v_page->'items'->0;
  v_receipt := (v_page->>'read_receipt')::uuid;
  if v_item->>'id' is distinct from v_large_group::text or v_item->'actor_count' is distinct from '128'::jsonb
      or v_item->'actor_count_is_lower_bound' is distinct from 'true'::jsonb or v_receipt is null
      or v_page->>'next_cursor' is null then
    raise exception 'Large group must return a lower bound and preserve page continuation: %', v_page;
  end if;
  v_item := public.get_feed_inbox((v_page->>'next_cursor')::uuid,1)->'items'->0;
  if v_item->>'id' is distinct from v_group::text then
    raise exception 'Following page omitted the older group: %', v_item;
  end if;
  if public.mark_feed_inbox_read(v_receipt) is distinct from true
      or public.get_feed_inbox_unread()->'unread_count' is distinct from '1'::jsonb then
    raise exception 'Reading the first slice lost older unread events';
  end if;
  v_page := public.get_feed_inbox(null,1);
  v_next_receipt := (v_page->>'read_receipt')::uuid;
  if v_next_receipt is null or public.mark_feed_inbox_read(v_next_receipt) is distinct from true
      or public.get_feed_inbox_unread()->'unread_count' is distinct from '0'::jsonb then
    raise exception 'Remaining older events cannot be acknowledged';
  end if;
  reset role;

  insert into public.user_blocks(blocker_user_id,blocked_user_id)
    select actor,v_owner from unnest(v_actors[65:133]) as a(actor);
  set local role authenticated;
  v_item := public.get_feed_inbox(null,1)->'items'->0;
  if v_item->>'id' is distinct from v_large_group::text or v_item->'actor_count' is distinct from '64'::jsonb
      or v_item ? 'actor_count_is_lower_bound' then
    raise exception 'The visibility of older actors was lost after account blocks: %', v_item;
  end if;
  reset role;
end;
$$;

rollback;
