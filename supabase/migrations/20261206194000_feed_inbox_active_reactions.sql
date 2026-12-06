begin;
set local lock_timeout = '2s';

-- Historical rows start unknown and retain the live-source check during backfill.
alter table feed.inbox_events add column active boolean;
alter table feed.inbox_events alter column active set default true;

drop index feed.feed_inbox_events_group_idx;
create index feed_inbox_events_group_idx on feed.inbox_events(group_id, created_at desc, id desc)
  where active is distinct from false;
drop index feed.feed_inbox_events_pending_idx;
create index feed_inbox_events_pending_idx
  on feed.inbox_events(recipient_id, group_id, created_at desc, id desc)
  include (actor_id, source_id, source_at)
  where not seen and active is distinct from false;
create index feed_inbox_events_active_backfill_idx on feed.inbox_events(id) where active is null;

alter table feed.inbox_read_receipts drop constraint inbox_read_receipts_event_ids_check,
  add constraint inbox_read_receipts_event_ids_check check (cardinality(event_ids) between 1 and 3840);

create or replace function private.record_feed_inbox_event(
  p_recipient uuid, p_kind text, p_subject uuid, p_post uuid,
  p_source uuid, p_actor uuid, p_at timestamptz
) returns void language plpgsql set search_path = '' as $$
declare
  v_group uuid;
  v_bucket timestamptz := date_bin(interval '1 hour', p_at, '2000-01-01 00:00:00+00'::timestamptz);
begin
  if p_recipient is null or p_recipient = p_actor then return; end if;

  -- The account finalizer can hold the profile while waiting on the source.
  perform 1 from public.profiles
    where id = p_recipient and account_deletion_requested_at is null
    for key share skip locked;
  if not found then return; end if;

  select id into v_group from feed.inbox_groups
    where (recipient_id, kind, subject_id, bucket_at) = (p_recipient, p_kind, p_subject, v_bucket);
  if not found then
    insert into feed.inbox_groups(recipient_id, kind, subject_id, post_id, bucket_at, created_at)
      values (p_recipient, p_kind, p_subject, p_post, v_bucket, p_at)
      on conflict (recipient_id, kind, subject_id, bucket_at) do nothing
      returning id into v_group;
    if not found then
      select id into strict v_group from feed.inbox_groups
        where (recipient_id, kind, subject_id, bucket_at) = (p_recipient, p_kind, p_subject, v_bucket);
    end if;
  end if;

  -- Re-liking within the same hour preserves the event id and its read state.
  insert into feed.inbox_events as e(group_id, recipient_id, actor_id, source_id, created_at, source_at)
    values (v_group, p_recipient, p_actor, p_source, p_at, p_at)
    on conflict (group_id, source_id, actor_id) do update
      set active = true, source_at = excluded.source_at, created_at = least(e.created_at, excluded.created_at)
      where p_kind in ('post_like', 'comment_like')
        and (e.active is distinct from true or e.source_at <> excluded.source_at);
end;
$$;

create function private.deactivate_feed_inbox_reaction()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_kind text;
  v_subject uuid;
  v_recipient uuid;
begin
  if tg_table_name = 'post_likes' then
    v_kind := 'post_like';
    v_subject := old.post_id;
    select p.author_id into v_recipient from feed.posts p where p.id = v_subject;
  else
    v_kind := 'comment_like';
    v_subject := old.comment_id;
    select c.author_id into v_recipient from feed.comments c where c.id = v_subject;
  end if;
  if v_recipient is null or v_recipient = old.user_id then return null; end if;

  update feed.inbox_events e set active = false
  where e.group_id = (
    select g.id from feed.inbox_groups g
    where (g.recipient_id, g.kind, g.subject_id, g.bucket_at) = (v_recipient, v_kind, v_subject,
      date_bin(interval '1 hour', old.created_at, '2000-01-01 00:00:00+00'::timestamptz))
  ) and (e.source_id, e.actor_id, e.source_at) = (v_subject, old.user_id, old.created_at)
    and e.active is distinct from false;
  return null;
end;
$$;

create trigger feed_inbox_post_unlike after delete on feed.post_likes
  for each row execute function private.deactivate_feed_inbox_reaction();
create trigger feed_inbox_comment_unlike after delete on feed.comment_likes
  for each row execute function private.deactivate_feed_inbox_reaction();

create function private.backfill_feed_inbox_active_events()
returns void language plpgsql set search_path = '' set lock_timeout = '100ms' as $$
begin
  with pending as materialized (
    select e.id, e.actor_id, e.source_at, g.kind, g.subject_id
    from feed.inbox_events e join feed.inbox_groups g on g.id = e.group_id
    where e.active is null order by e.id limit 512 for no key update of e skip locked
  )
  update feed.inbox_events e set active = case pending.kind
    when 'post_like' then exists (
      select from feed.post_likes l
      where (l.user_id, l.post_id, l.created_at) = (pending.actor_id, pending.subject_id, pending.source_at)
    )
    when 'comment_like' then exists (
      select from feed.comment_likes l
      where (l.user_id, l.comment_id, l.created_at) = (pending.actor_id, pending.subject_id, pending.source_at)
    )
    else true end
  from pending where e.id = pending.id;

  if not exists (select from feed.inbox_events e where e.active is null) then
    perform cron.unschedule(jobid) from cron.job where jobname = 'backfill-feed-inbox-active-events';
  end if;
end;
$$;

-- Limit after actor and source checks so an expired, deleted, or inaccessible
-- event cannot push a visible event out of the group.
create function private.feed_inbox_visible_events(
  p_viewer uuid, p_group feed.inbox_groups, p_post feed.posts, p_subject feed.comments,
  p_cutoff timestamptz, p_only_unseen boolean, p_limit integer
) returns table(event_id bigint, occurred_at timestamptz, actor_id uuid, unseen boolean,
  destination_id uuid, comment_id uuid, excerpt text)
-- Keep this private invoker inlinable so the caller's literal unread flag
-- selects the partial pending index even with a generic statement plan.
language sql stable as $$
  select e.id, e.created_at, e.actor_id, not e.seen,
    coalesce(repost.post_id, p_post.id), coalesce(comment.id, p_subject.id),
    left(coalesce(comment.text, p_subject.text), 120)
  from feed.inbox_events e
  left join public.profiles a on a.id = e.actor_id
  left join feed.comments comment on p_group.kind in ('post_comment', 'comment_reply')
    and (comment.id, comment.post_id, comment.author_id) = (e.source_id, p_post.id, e.actor_id)
  left join feed.reposts repost on p_group.kind in ('post_repost', 'post_quote')
    and (repost.id, repost.original_post_id, repost.author_id) = (e.source_id, p_post.id, e.actor_id)
  left join feed.posts repost_post on repost_post.id = repost.post_id and repost_post.author_id = e.actor_id
  where e.recipient_id = p_viewer and e.group_id = p_group.id and e.created_at > p_cutoff
    and e.active is distinct from false and (not p_only_unseen or not e.seen)
    and (case when e.actor_id is null then p_group.kind in ('post_moderated', 'comment_moderated')
      else a.id is not null and not private.is_user_pair_blocked_impl(p_viewer, a.id)
        and not private.is_account_globally_banned(a.id)
        and not private.is_account_pending_deletion(a.id) end)
    and case p_group.kind
      -- A scalar PK lookup prevents a hashed subplan over all likes on the source.
      when 'post_like' then coalesce((
        select l.created_at = e.source_at from feed.post_likes l
        where (l.user_id, l.post_id) = (e.actor_id, p_post.id)
      ), false)
      when 'comment_like' then coalesce((
        select l.created_at = e.source_at from feed.comment_likes l
        where (l.user_id, l.comment_id) = (e.actor_id, p_subject.id)
      ), false)
      when 'post_comment' then comment.id is not null and private.feed_comment_body_allowed(p_viewer, comment)
      when 'comment_reply' then comment.reply_to_id = p_subject.id and private.feed_comment_body_allowed(p_viewer, comment)
      when 'post_repost' then not repost.is_quote and repost.deleted_at is null
        and repost.moderation_status = 'allowed' and private.feed_post_accessible(p_viewer, repost_post)
      when 'post_quote' then repost.is_quote and repost.deleted_at is null
        and repost.moderation_status = 'allowed' and private.feed_post_accessible(p_viewer, repost_post)
      else p_group.kind in ('post_moderated', 'comment_moderated')
    end
  order by e.created_at desc, e.id desc limit p_limit;
$$;

create or replace function private.project_feed_inbox_group(
  p_viewer uuid, p_group feed.inbox_groups, p_cutoff timestamptz, p_unread_only boolean
) returns table(item jsonb, unseen_ids bigint[])
language plpgsql stable set search_path = '' as $$
declare
  v_post feed.posts;
  v_subject feed.comments;
  v_system boolean := p_group.kind in ('post_moderated', 'comment_moderated');
  v_truncated boolean;
  v_event_limit constant integer := 128;
begin
  if p_group.recipient_id is distinct from p_viewer then return; end if;
  if not v_system then
    select * into v_post from feed.posts where id = p_group.post_id;
    if not private.feed_post_accessible(p_viewer, v_post) then return; end if;
    if p_group.kind in ('comment_like', 'comment_reply') then
      select * into v_subject from feed.comments where id = p_group.subject_id and post_id = v_post.id;
      if not found or not private.feed_comment_body_allowed(p_viewer, v_subject) then return; end if;
    end if;
  end if;

  if p_unread_only then
    return query select null::jsonb, array[e.event_id]
    from private.feed_inbox_visible_events(p_viewer, p_group, v_post, v_subject, p_cutoff, true, 1) e;
    return;
  end if;

  with probe as materialized (
    select * from private.feed_inbox_visible_events(p_viewer, p_group, v_post, v_subject, p_cutoff, false, v_event_limit + 1)
  ), visible as materialized (
    select * from probe order by occurred_at desc, event_id desc limit v_event_limit
  ), distinct_actors as materialized (
    select distinct on (actor_id) actor_id, occurred_at, event_id
    from visible where actor_id is not null order by actor_id, occurred_at desc, event_id desc
  ), preview as (
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', a.id, 'display_name', a.display_name, 'username', a.username,
      'avatar_url', a.avatar_url, 'avatar_storage_path', a.avatar_storage_path, 'avatar_updated_at', a.avatar_updated_at
    ) order by top.occurred_at desc, top.event_id desc), '[]'::jsonb) as actors
    from (select * from distinct_actors order by occurred_at desc, event_id desc limit 3) top
    join public.profiles a on a.id = top.actor_id
  )
  select jsonb_strip_nulls(jsonb_build_object(
      'id', p_group.id, 'kind', p_group.kind, 'occurred_at', latest.occurred_at,
      'actors', preview.actors, 'actor_count', (select count(*) from distinct_actors),
      'decision_id', case when v_system then p_group.subject_id end,
      'post_id', latest.destination_id, 'comment_id', latest.comment_id, 'comment_preview', latest.excerpt,
      'thumbnail', case when v_post.photo_count > 0 then (
        select jsonb_build_object('id', f.id, 'path', f.thumbnail_path, 'post_id', v_post.id,
          'author_id', v_post.author_id, 'audience', v_post.audience, 'width', f.width, 'height', f.height)
        from feed.photo_uploads f where f.draft_id = v_post.id and f.state = 'attached'
        order by f.position, f.slot limit 1
      ) end
    )), coalesce((select array_agg(v.event_id order by v.event_id) from visible v where v.unseen), '{}'),
    (select count(*) > v_event_limit from probe)
    into item, unseen_ids, v_truncated
  from (select * from visible order by occurred_at desc, event_id desc limit 1) latest cross join preview;

  if not found then return; end if;
  -- The display sample can contain only already-read events. In a large group
  -- use the pending-only index so older unread events remain acknowledgeable.
  if v_truncated and cardinality(unseen_ids) < v_event_limit then
    select coalesce(array_agg(e.event_id order by e.event_id), '{}') into unseen_ids
    from private.feed_inbox_visible_events(p_viewer, p_group, v_post, v_subject, p_cutoff, true, v_event_limit) e;
  end if;
  item := item || jsonb_build_object('unread', cardinality(unseen_ids) > 0);
  if v_truncated then item := item || '{"actor_count_is_lower_bound":true}'::jsonb; end if;
  return next;
end;
$$;

create or replace function private.get_feed_inbox_unread_impl(requested_cursor uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_viewer uuid := auth.uid();
  v_cutoff timestamptz := statement_timestamp() - interval '30 days';
  v_after uuid := coalesce(requested_cursor, '00000000-0000-0000-0000-000000000000'::uuid);
  v_candidate uuid;
  v_next uuid;
  v_group feed.inbox_groups;
  v_count integer := 0;
begin
  perform private.require_social_account();
  if requested_cursor is not null and not exists (
    select from feed.inbox_groups g where g.id = requested_cursor and g.recipient_id = v_viewer
      and g.created_at > v_cutoff - interval '1 hour'
  ) then
    raise exception using errcode = 'PT410', message = 'inbox_cursor_expired';
  end if;
  perform private.consume_social_quota('inbox_read');

  for i in 1..61 loop
    select e.group_id into v_candidate from feed.inbox_events e
    where e.recipient_id = v_viewer and not e.seen and e.active is distinct from false and e.group_id > v_after
    order by e.group_id limit 1;
    exit when not found;
    if i = 61 then
      v_next := v_after;
      exit;
    end if;
    v_after := v_candidate;
    select * into v_group from feed.inbox_groups
    where id = v_candidate and recipient_id = v_viewer and created_at > v_cutoff - interval '1 hour';
    if not found then continue; end if;
    if exists (select from private.project_feed_inbox_group(v_viewer, v_group, v_cutoff, true)) then
      v_count := v_count + 1;
    end if;
  end loop;

  perform private.require_social_account();
  return jsonb_build_object('unread_count', v_count, 'next_cursor', v_next);
end;
$$;

revoke all on function private.deactivate_feed_inbox_reaction(), private.backfill_feed_inbox_active_events(),
  private.feed_inbox_visible_events(uuid, feed.inbox_groups, feed.posts, feed.comments, timestamptz, boolean, integer)
from public, anon, authenticated, service_role, yap_recommendation_worker,
  yap_feed_media_worker, yap_feed_vision_worker, yap_recommendation_exporter;

do $$
begin
  if to_regclass('cron.job') is not null then
    perform cron.schedule('backfill-feed-inbox-active-events', '* * * * *',
      'select private.backfill_feed_inbox_active_events()');
  end if;
end;
$$;

commit;
