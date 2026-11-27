begin;

-- One row owns the read bit. The recipient is mirrored for the pending-only
-- index, with a composite FK preventing drift from the parent group.
alter table feed.inbox_events add column recipient_id uuid,
  add column seen boolean not null default false;
update feed.inbox_events e
set recipient_id = g.recipient_id,
    seen = exists (select from feed.inbox_seen_events s where s.event_id = e.id)
from feed.inbox_groups g where g.id = e.group_id;

alter table feed.inbox_groups add unique (id, recipient_id);
alter table feed.inbox_events alter column recipient_id set not null,
  drop constraint inbox_events_group_id_fkey,
  add foreign key (group_id, recipient_id) references feed.inbox_groups(id, recipient_id) on delete cascade;

create index feed_inbox_events_pending_idx
  on feed.inbox_events(recipient_id, group_id) where not seen;

create or replace function private.record_feed_inbox_event(
  p_recipient uuid, p_kind text, p_subject uuid, p_post uuid,
  p_source uuid, p_actor uuid, p_at timestamptz
) returns void language plpgsql set search_path = '' as $$
declare
  v_group uuid;
  v_bucket timestamptz := date_bin(interval '1 hour', p_at, '2000-01-01 00:00:00+00'::timestamptz);
begin
  if p_recipient is null or p_recipient = p_actor then return; end if;

  -- A physical deletion can lock the profile before cascading into the
  -- source post. Skip it instead of waiting while the source is locked.
  perform 1 from public.profiles
    where id = p_recipient and account_deletion_requested_at is null
    for key share skip locked;
  if not found then return; end if;

  -- Resolve an existing group without updating or taking an exclusive lock on it.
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

  -- An unliked reaction is absent from the live likes table. Match source_at
  -- to that table at read time so re-liking cannot revive older windows.
  insert into feed.inbox_events as e(group_id, recipient_id, actor_id, source_id, created_at, source_at)
    values (v_group, p_recipient, p_actor, p_source, p_at, p_at)
    on conflict (group_id, source_id, actor_id) do update
      set source_at = excluded.source_at
      where p_kind in ('post_like', 'comment_like') and e.source_at < excluded.source_at;
end;
$$;

create function private.project_feed_inbox_group(p_viewer uuid, p_group feed.inbox_groups, p_cutoff timestamptz, p_unread_only boolean)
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
  with probe as materialized (
    select e.* from feed.inbox_events e
    where e.group_id = p_group.id and e.created_at > p_cutoff
    order by e.created_at desc, e.id desc limit 64
  ), candidates as materialized (
    select * from probe where not p_unread_only or not seen
  ), unblocked_actor_ids as materialized (
    select actor_id from (select distinct actor_id from candidates where actor_id is not null) ids
    where not private.is_user_pair_blocked_impl(p_viewer, ids.actor_id)
  ), visible_actors as materialized (
    select p.id, case when not p_unread_only then jsonb_build_object(
      'id', p.id, 'display_name', p.display_name, 'username', p.username,
      'avatar_url', p.avatar_url, 'avatar_storage_path', p.avatar_storage_path,
      'avatar_updated_at', p.avatar_updated_at
    ) end as profile
    from unblocked_actor_ids ids
    join public.profiles p on p.id = ids.actor_id
    where not private.is_account_globally_banned(p.id)
      and not private.is_account_pending_deletion(p.id)
  ), visible as materialized (
    select e.id, e.created_at, e.actor_id, a.profile, not e.seen as unread,
      coalesce(repost.post_id, v_post.id) as destination_id,
      coalesce(comment.id, v_subject.id) as comment_id,
      left(coalesce(comment.text, v_subject.text), 120) as excerpt
    from candidates e
    left join visible_actors a on a.id = e.actor_id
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
  select case when not p_unread_only then jsonb_strip_nulls(jsonb_build_object(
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
    )) end, unread.ids
  from (select * from visible order by created_at desc, id desc limit 1) latest
  cross join actor_preview cross join unread;
end;
$$;

create or replace function private.project_feed_inbox_group(
  p_viewer uuid, p_group feed.inbox_groups, p_cutoff timestamptz
) returns table(item jsonb, unseen_ids bigint[])
language sql stable set search_path = '' as $$
  select * from private.project_feed_inbox_group(p_viewer, p_group, p_cutoff, false);
$$;

create or replace function private.mark_feed_inbox_read_impl(requested_receipt uuid)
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
  if v_receipt.acknowledged then return true; end if;

  -- Skip a competing deletion or source update, but keep the receipt open
  -- for retry if a represented event could not be marked in this transaction.
  with current_events as materialized (
    select e.id from unnest(v_receipt.event_ids) ids(id)
    join feed.inbox_events e on e.id = ids.id and e.recipient_id = v_viewer and not e.seen
    order by e.id for no key update of e skip locked
  )
  update feed.inbox_events e set seen = true from current_events c where e.id = c.id;
  if exists (
    select from feed.inbox_events e
    where e.id = any(v_receipt.event_ids) and e.recipient_id = v_viewer and not e.seen
  ) then return false; end if;

  update feed.inbox_read_receipts set acknowledged = true where id = v_receipt.id;
  return true;
end;
$$;

drop table feed.inbox_seen_events;

create function private.get_feed_inbox_unread_impl(requested_cursor uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_viewer uuid := auth.uid();
  v_cutoff timestamptz := statement_timestamp() - interval '30 days';
  v_after uuid := coalesce(requested_cursor, '00000000-0000-0000-0000-000000000000'::uuid);
  v_candidate uuid;
  v_next uuid;
  v_group feed.inbox_groups;
  v_unseen bigint[];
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

  -- Repeated index seeks skip every remaining event in a group at once.
  -- One hot group should cost the same as one small group for enumeration.
  for i in 1..61 loop
    select e.group_id into v_candidate from feed.inbox_events e
    where e.recipient_id = v_viewer and not e.seen and e.group_id > v_after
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
    select unseen_ids into v_unseen from private.project_feed_inbox_group(v_viewer, v_group, v_cutoff, true);
    if cardinality(v_unseen) > 0 then v_count := v_count + 1; end if;
  end loop;

  perform private.require_social_account();
  return jsonb_build_object('unread_count', v_count, 'next_cursor', v_next);
end;
$$;

create function public.get_feed_inbox_unread(requested_cursor uuid default null)
returns jsonb language sql security invoker set search_path = '' as $$
  select private.get_feed_inbox_unread_impl(requested_cursor);
$$;

revoke all on function private.project_feed_inbox_group(uuid, feed.inbox_groups, timestamptz, boolean),
  private.get_feed_inbox_unread_impl(uuid), public.get_feed_inbox_unread(uuid)
from public, anon, authenticated, service_role, yap_recommendation_worker,
  yap_feed_media_worker, yap_feed_vision_worker, yap_recommendation_exporter;
grant execute on function private.get_feed_inbox_unread_impl(uuid), public.get_feed_inbox_unread(uuid) to authenticated;

commit;
