begin;

create table feed.inbox_seen_events (
  event_id bigint primary key references feed.inbox_events(id) on delete cascade
);

create table feed.inbox_read_receipts (
  id uuid primary key default gen_random_uuid(),
  recipient_id uuid not null references public.profiles(id) on delete cascade,
  event_ids bigint[] not null check (cardinality(event_ids) between 1 and 1920),
  expires_at timestamptz not null default (statement_timestamp() + interval '10 minutes'),
  acknowledged boolean not null default false
);

create index feed_inbox_receipts_expiry_idx on feed.inbox_read_receipts(expires_at, id);
create index feed_inbox_receipts_recipient_idx on feed.inbox_read_receipts(recipient_id);
alter table feed.inbox_seen_events enable row level security;
alter table feed.inbox_read_receipts enable row level security;
revoke all on feed.inbox_seen_events, feed.inbox_read_receipts
  from public, anon, authenticated, service_role, yap_recommendation_worker,
    yap_feed_media_worker, yap_feed_vision_worker, yap_recommendation_exporter;

create or replace function private.consume_social_quota(op text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  per_min integer;
  per_day integer;
  accepted integer;
  today date := (statement_timestamp() at time zone 'UTC')::date;
begin
  case op
    when 'follow_write' then per_min:=120;per_day:=2000;
    when 'follow_create' then per_min:=30;per_day:=500;
    when 'follow_state_read' then per_min:=120;per_day:=86400;
    when 'following_read' then per_min:=60;per_day:=86400;
    when 'followers_read' then per_min:=60;per_day:=86400;
    when 'comment_create' then per_min:=30;per_day:=500;
    when 'comment_create_request' then per_min:=60;per_day:=86400;
    when 'comment_edit' then per_min:=30;per_day:=1000;
    when 'comment_delete' then per_min:=60;per_day:=1000;
    when 'comment_action' then per_min:=120;per_day:=20000;
    when 'comment_read' then per_min:=60;per_day:=86400;
    when 'report_post' then per_min:=5;per_day:=20;
    when 'report_comment' then per_min:=5;per_day:=30;
    when 'report_request' then per_min:=60;per_day:=86400;
    when 'nearby_read' then per_min:=60;per_day:=86400;
    when 'friends_read' then per_min:=60;per_day:=86400;
    when 'topics_read' then per_min:=60;per_day:=86400;
    when 'topics_write' then per_min:=12;per_day:=120;
    when 'inbox_read' then per_min:=30;per_day:=3000;
    when 'inbox_ack' then per_min:=60;per_day:=3000;
    else raise exception using errcode='22023',message='invalid_social_operation';
  end case;
  insert into private.feed_social_limits as q(user_id,operation,window_started_at,requests,day_utc,day_count)
  values(auth.uid(),op,statement_timestamp(),1,today,1)
  on conflict(user_id,operation)do update set
    window_started_at=case when q.window_started_at<=statement_timestamp()-interval '1 minute'then statement_timestamp()else q.window_started_at end,
    requests=case when q.window_started_at<=statement_timestamp()-interval '1 minute'then 1 else q.requests+1 end,
    day_utc=today,day_count=case when q.day_utc<today then 1 else q.day_count+1 end
  where(q.window_started_at<=statement_timestamp()-interval '1 minute'or q.requests<per_min)and(q.day_utc<today or q.day_count<per_day)
  returning requests into accepted;
  if accepted is null then raise exception using errcode='42901',message='social_rate_limited'; end if;
end;
$$;

-- Only an invoker already in the authorized inbox reader reaches this helper.
create function private.project_feed_inbox_group(p_viewer uuid, p_group feed.inbox_groups, p_cutoff timestamptz)
returns table(item jsonb, unseen_ids bigint[])
language plpgsql stable set search_path = '' as $$
declare
  v_post feed.posts;
  v_subject feed.comments;
  v_system boolean := p_group.kind in ('post_moderated', 'comment_moderated');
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

  return query
  with candidates as materialized (
    select e.* from feed.inbox_events e
    where e.group_id = p_group.id and e.created_at > p_cutoff
    order by e.created_at desc, e.id desc limit 64
  ), unblocked_actor_ids as materialized (
    select actor_id from (select distinct actor_id from candidates where actor_id is not null) ids
    where not private.is_user_pair_blocked_impl(p_viewer, ids.actor_id)
  ), visible_actors as materialized (
    select p.id, jsonb_build_object(
      'id', p.id, 'display_name', p.display_name, 'username', p.username,
      'avatar_url', p.avatar_url, 'avatar_storage_path', p.avatar_storage_path,
      'avatar_updated_at', p.avatar_updated_at
    ) as profile
    from unblocked_actor_ids ids
    join public.profiles p on p.id = ids.actor_id
    where not private.is_account_globally_banned(p.id)
      and not private.is_account_pending_deletion(p.id)
  ), visible as materialized (
    select e.id, e.created_at, e.actor_id, a.profile, seen.event_id is null as unread,
      coalesce(repost.post_id, v_post.id) as destination_id,
      coalesce(comment.id, v_subject.id) as comment_id,
      left(coalesce(comment.text, v_subject.text), 120) as excerpt
    from candidates e
    left join visible_actors a on a.id = e.actor_id
    left join feed.inbox_seen_events seen on seen.event_id = e.id
    left join feed.comments comment on p_group.kind in ('post_comment','comment_reply')
      and (comment.id, comment.post_id, comment.author_id) = (e.source_id, v_post.id, e.actor_id)
    left join feed.reposts repost on p_group.kind in ('post_repost','post_quote')
      and (repost.id, repost.original_post_id, repost.author_id) = (e.source_id, v_post.id, e.actor_id)
    left join feed.posts repost_post on repost_post.id = repost.post_id and repost_post.author_id = e.actor_id
    where (a.id is not null or (v_system and e.actor_id is null))
      and case p_group.kind
        when 'post_like' then exists (
          select from feed.post_likes l
          where (l.user_id, l.post_id, l.created_at) = (e.actor_id, v_post.id, e.source_at)
        )
        when 'comment_like' then exists (
          select from feed.comment_likes l
          where (l.user_id, l.comment_id, l.created_at) = (e.actor_id, v_subject.id, e.source_at)
        )
        when 'post_comment' then comment.id is not null
          and private.feed_comment_body_allowed(p_viewer, comment)
        when 'comment_reply' then comment.reply_to_id = v_subject.id
          and private.feed_comment_body_allowed(p_viewer, comment)
        when 'post_repost' then repost.is_quote = false
          and repost.deleted_at is null and repost.moderation_status = 'allowed'
          and private.feed_post_accessible(p_viewer, repost_post)
        when 'post_quote' then repost.is_quote = true
          and repost.deleted_at is null and repost.moderation_status = 'allowed'
          and private.feed_post_accessible(p_viewer, repost_post)
        else v_system
      end
  ), top_actors as (
    select distinct on (actor_id) actor_id, profile, created_at, id
    from visible where actor_id is not null
    order by actor_id, created_at desc, id desc
  ), actor_preview as (
    select coalesce(jsonb_agg(profile order by created_at desc, id desc), '[]') as profiles
    from (select * from top_actors order by created_at desc, id desc limit 3) a
  ), unread as (
    select coalesce(array_agg(id order by id) filter (where unread), '{}'::bigint[]) as ids
    from visible
  )
  select jsonb_strip_nulls(jsonb_build_object(
      'id', p_group.id, 'kind', p_group.kind, 'occurred_at', latest.created_at,
      'unread', cardinality(unread.ids) > 0, 'actors', actor_preview.profiles,
      'actor_count', (select count(*) from top_actors),
      'decision_id', case when v_system then p_group.subject_id end,
      'post_id', latest.destination_id, 'comment_id', latest.comment_id,
      'comment_preview', latest.excerpt,
      'thumbnail', case when v_post.photo_count > 0 then (
        select jsonb_build_object('id', f.id, 'path', f.thumbnail_path, 'post_id', v_post.id,
          'author_id', v_post.author_id, 'audience', v_post.audience, 'width', f.width, 'height', f.height)
        from feed.photo_uploads f where f.draft_id = v_post.id and f.state = 'attached'
        order by f.position, f.slot limit 1
      ) end
    )), unread.ids
  from (select * from visible order by created_at desc, id desc limit 1) latest
  cross join actor_preview cross join unread;
end;
$$;

create function private.get_feed_inbox_impl(requested_cursor uuid, requested_limit integer)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_viewer uuid := auth.uid();
  v_cutoff timestamptz := statement_timestamp() - interval '30 days';
  v_cursor feed.inbox_groups;
  v_group feed.inbox_groups;
  v_item jsonb;
  v_ids bigint[];
  v_seen_candidates bigint[] := '{}';
  v_items jsonb := '[]';
  v_last uuid;
  v_next uuid;
  v_receipt uuid;
  v_scanned integer := 0;
  v_unread_groups integer := 0;
begin
  perform private.require_social_account();
  if requested_limit is null or requested_limit not between 1 and 30 then
    raise exception using errcode = '22023', message = 'invalid_inbox_limit';
  end if;
  if requested_cursor is not null then
    select * into v_cursor from feed.inbox_groups
    where id = requested_cursor and recipient_id = v_viewer
      and created_at > v_cutoff - interval '1 hour';
    if not found then raise exception using errcode = 'PT410', message = 'inbox_cursor_expired'; end if;
  end if;
  perform private.consume_social_quota('inbox_read');

  for v_group in
    select g.* from feed.inbox_groups g where g.recipient_id = v_viewer
      and g.created_at > v_cutoff - interval '1 hour'
      and (g.created_at, g.id) < (
        coalesce(v_cursor.created_at, 'infinity'::timestamptz),
        coalesce(v_cursor.id, 'ffffffff-ffff-ffff-ffff-ffffffffffff'::uuid)
      )
    order by g.created_at desc, g.id desc limit 61
  loop
    if v_scanned = 60 or jsonb_array_length(v_items) = requested_limit then
      v_next := v_last;
      exit;
    end if;
    v_last := v_group.id;
    v_scanned := v_scanned + 1;
    select item, unseen_ids into v_item, v_ids
      from private.project_feed_inbox_group(v_viewer, v_group, v_cutoff);
    if not found then continue; end if;
    v_items := v_items || jsonb_build_array(v_item);
    if cardinality(v_ids) > 0 then
      v_unread_groups := v_unread_groups + 1;
      v_seen_candidates := v_seen_candidates || v_ids;
    end if;
  end loop;

  perform private.require_social_account();
  if cardinality(v_seen_candidates) > 0 then
    insert into feed.inbox_read_receipts(recipient_id, event_ids)
      values (v_viewer, v_seen_candidates) returning id into v_receipt;
  end if;
  return jsonb_build_object('items', v_items, 'next_cursor', v_next,
    'read_receipt', v_receipt, 'page_unread_count', v_unread_groups);
end;
$$;

create function private.mark_feed_inbox_read_impl(requested_receipt uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  v_viewer uuid := auth.uid();
  v_receipt feed.inbox_read_receipts;
begin
  perform private.require_social_account();
  if requested_receipt is null then
    raise exception using errcode = '22023', message = 'invalid_inbox_receipt';
  end if;
  perform private.consume_social_quota('inbox_ack');
  select * into v_receipt from feed.inbox_read_receipts
  where id = requested_receipt and recipient_id = v_viewer and expires_at > statement_timestamp()
  for update;
  if not found then raise exception using errcode = 'PT410', message = 'inbox_receipt_expired'; end if;
  if not v_receipt.acknowledged then
    with current_events as materialized (
      select e.id from unnest(v_receipt.event_ids) ids(id)
      join feed.inbox_events e on e.id = ids.id
      join feed.inbox_groups g on g.id = e.group_id and g.recipient_id = v_viewer
      order by e.id for key share of e skip locked
    )
    insert into feed.inbox_seen_events(event_id) select id from current_events
    on conflict do nothing;
    update feed.inbox_read_receipts set acknowledged = true where id = v_receipt.id;
  end if;
  return true;
end;
$$;

create function public.get_feed_inbox(requested_cursor uuid default null, requested_limit integer default 20)
returns jsonb language sql security invoker set search_path = '' as $$
  select private.get_feed_inbox_impl(requested_cursor, requested_limit);
$$;

create function public.mark_feed_inbox_read(requested_receipt uuid)
returns boolean language sql security invoker set search_path = '' as $$
  select private.mark_feed_inbox_read_impl(requested_receipt);
$$;

create or replace function private.purge_finalized_feed_inbox()
returns trigger language plpgsql set search_path = '' as $$
begin
  delete from feed.inbox_read_receipts where recipient_id = new.target_user_id;
  delete from feed.inbox_events where actor_id = new.target_user_id;
  delete from feed.inbox_groups where recipient_id = new.target_user_id;
  return null;
end;
$$;

revoke all on function private.project_feed_inbox_group(uuid, feed.inbox_groups, timestamptz),
  private.get_feed_inbox_impl(uuid, integer), private.mark_feed_inbox_read_impl(uuid),
  public.get_feed_inbox(uuid, integer), public.mark_feed_inbox_read(uuid)
from public, anon, authenticated, service_role, yap_recommendation_worker,
  yap_feed_media_worker, yap_feed_vision_worker, yap_recommendation_exporter;
grant execute on function private.get_feed_inbox_impl(uuid, integer), private.mark_feed_inbox_read_impl(uuid),
  public.get_feed_inbox(uuid, integer), public.mark_feed_inbox_read(uuid) to authenticated;

do $$
begin
  if to_regclass('cron.job') is not null then
    perform cron.schedule('cleanup-feed-inbox-receipts', '* * * * *', $job$
      delete from feed.inbox_read_receipts r using (
        select id from feed.inbox_read_receipts where expires_at <= statement_timestamp()
        order by expires_at, id limit 1000 for update skip locked
      ) expired where r.id = expired.id
    $job$);
  end if;
end;
$$;

commit;
