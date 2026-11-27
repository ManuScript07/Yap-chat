begin;

-- The write path stores only identifiers and timestamps. The reader must
-- resolve current content, reactions and access before projecting a group.
create table feed.inbox_groups (
  id uuid primary key default gen_random_uuid(),
  recipient_id uuid not null references public.profiles(id) on delete cascade,
  kind text not null check (kind in (
    'post_like', 'post_comment', 'post_repost', 'post_quote',
    'comment_like', 'comment_reply', 'post_moderated', 'comment_moderated'
  )),
  subject_id uuid not null,
  post_id uuid not null,
  bucket_at timestamptz not null,
  created_at timestamptz not null,
  unique (recipient_id, kind, subject_id, bucket_at)
);

create index feed_inbox_groups_page_idx
  on feed.inbox_groups(recipient_id, created_at desc, id desc);
create index feed_inbox_groups_expiry_idx on feed.inbox_groups(created_at, id);
create unique index feed_inbox_decision_once_idx on feed.inbox_groups(subject_id)
  where kind in ('post_moderated', 'comment_moderated');

create table feed.inbox_events (
  id bigint generated always as identity primary key,
  group_id uuid not null references feed.inbox_groups(id) on delete cascade,
  actor_id uuid references public.profiles(id) on delete cascade,
  source_id uuid not null,
  created_at timestamptz not null,
  source_at timestamptz not null,
  unique nulls not distinct (group_id, source_id, actor_id),
  check (source_at >= created_at)
);

create index feed_inbox_events_group_idx
  on feed.inbox_events(group_id, created_at desc, id desc);
create index feed_inbox_events_expiry_idx on feed.inbox_events(created_at, id);
create index feed_inbox_events_actor_idx on feed.inbox_events(actor_id)
  where actor_id is not null;

alter table feed.inbox_groups enable row level security;
alter table feed.inbox_events enable row level security;
revoke all on table feed.inbox_groups, feed.inbox_events
  from public, anon, authenticated, service_role, yap_recommendation_worker,
    yap_feed_media_worker, yap_feed_vision_worker, yap_recommendation_exporter;
revoke all on sequence feed.inbox_events_id_seq
  from public, anon, authenticated, service_role, yap_recommendation_worker,
    yap_feed_media_worker, yap_feed_vision_worker, yap_recommendation_exporter;

create function private.record_feed_inbox_event(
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
  insert into feed.inbox_events as e(group_id, actor_id, source_id, created_at, source_at)
    values (v_group, p_actor, p_source, p_at, p_at)
    on conflict (group_id, source_id, actor_id) do update
      set source_at = excluded.source_at
      where p_kind in ('post_like', 'comment_like') and e.source_at < excluded.source_at;
end;
$$;

create function private.capture_feed_inbox_event()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_post_owner uuid;
  v_comment_owner uuid;
  v_post uuid;
begin
  case tg_table_name
    when 'post_likes' then
      select author_id into v_post_owner from feed.posts where id = new.post_id;
      perform private.record_feed_inbox_event(v_post_owner, 'post_like', new.post_id,
        new.post_id, new.post_id, new.user_id, new.created_at);
    when 'comment_likes' then
      select author_id, post_id into v_comment_owner, v_post
        from feed.comments where id = new.comment_id;
      perform private.record_feed_inbox_event(v_comment_owner, 'comment_like', new.comment_id,
        v_post, new.comment_id, new.user_id, new.created_at);
    when 'comments' then
      if new.author_id is null or new.deleted_at is not null or new.moderation_status <> 'allowed' then
        return null;
      end if;
      select author_id into v_post_owner from feed.posts where id = new.post_id;
      if new.reply_to_id is not null then
        select author_id into v_comment_owner from feed.comments
          where id = new.reply_to_id and post_id = new.post_id;
      end if;
      if v_post_owner is distinct from v_comment_owner then
        perform private.record_feed_inbox_event(v_post_owner, 'post_comment', new.post_id,
          new.post_id, new.id, new.author_id, new.created_at);
      end if;
      perform private.record_feed_inbox_event(v_comment_owner, 'comment_reply', new.reply_to_id,
        new.post_id, new.id, new.author_id, new.created_at);
    when 'reposts' then
      if new.post_id is null or new.deleted_at is not null or new.moderation_status <> 'allowed' then
        return null;
      end if;
      select author_id into v_post_owner from feed.posts where id = new.original_post_id;
      perform private.record_feed_inbox_event(v_post_owner,
        case when new.is_quote then 'post_quote' else 'post_repost' end, new.original_post_id,
        new.original_post_id, new.id, new.author_id, new.created_at);
  end case;
  return null;
end;
$$;

create trigger feed_inbox_post_like after insert on feed.post_likes
  for each row execute function private.capture_feed_inbox_event();
create trigger feed_inbox_comment_like after insert on feed.comment_likes
  for each row execute function private.capture_feed_inbox_event();
create trigger feed_inbox_comment after insert on feed.comments
  for each row execute function private.capture_feed_inbox_event();
create trigger feed_inbox_repost after insert on feed.reposts
  for each row execute function private.capture_feed_inbox_event();

-- Database-operator entry point for confirmed rule enforcement. Generic hides,
-- author deletions and reports deliberately do not call this operation.
create function private.moderate_feed_content(p_decision uuid, p_type text, p_target uuid)
returns boolean language plpgsql set search_path = '' as $$
declare
  v_kind text;
  v_recipient uuid;
  v_post uuid;
  v_existing_kind text;
  v_existing_target uuid;
begin
  if p_decision is null or p_target is null or p_type is null or p_type not in ('post', 'comment') then
    raise exception using errcode = '22023', message = 'invalid_feed_moderation_decision';
  end if;
  v_kind := p_type || '_moderated';
  perform pg_advisory_xact_lock(hashtextextended('feed-moderation:' || p_decision::text, 0));
  select g.kind, e.source_id into v_existing_kind, v_existing_target
    from feed.inbox_groups g join feed.inbox_events e on e.group_id = g.id
    where g.subject_id = p_decision and g.kind in ('post_moderated', 'comment_moderated');
  if found then
    if (v_kind, p_target) is distinct from (v_existing_kind, v_existing_target) then
      raise exception using errcode = '22023', message = 'feed_moderation_decision_conflict';
    end if;
    return true;
  end if;

  if p_type = 'post' then
    update feed.posts set moderation_status = 'hidden'
      where id = p_target and moderation_status = 'allowed' and deleted_at is null
      returning author_id, id into v_recipient, v_post;
  else
    update feed.comments set moderation_status = 'hidden',
      version = version + 1, updated_at = statement_timestamp()
      where id = p_target and moderation_status = 'allowed' and deleted_at is null and author_id is not null
      returning author_id, post_id into v_recipient, v_post;
  end if;
  if not found then return false; end if;

  perform private.record_feed_inbox_event(v_recipient, v_kind, p_decision,
    v_post, p_target, null, clock_timestamp());
  return true;
end;
$$;

create function private.prune_feed_inbox()
returns void language plpgsql set search_path = '' as $$
declare
  v_cutoff timestamptz := statement_timestamp() - interval '30 days';
begin
  delete from feed.inbox_events e using (
    select id from feed.inbox_events where created_at <= v_cutoff
    order by created_at, id limit 2000 for update skip locked
  ) expired where e.id = expired.id;

  delete from feed.inbox_groups g using (
    select candidate.id from feed.inbox_groups candidate
    where candidate.created_at <= v_cutoff
      and not exists (select from feed.inbox_events e where e.group_id = candidate.id)
    order by candidate.created_at, candidate.id limit 500 for update of candidate skip locked
  ) empty where g.id = empty.id;
end;
$$;

-- The normal account finalizer anonymizes the profile in place, so the
-- physical foreign-key cascades do not run in that path.
create function private.purge_finalized_feed_inbox()
returns trigger language plpgsql set search_path = '' as $$
begin
  delete from feed.inbox_events where actor_id = new.target_user_id;
  delete from feed.inbox_groups where recipient_id = new.target_user_id;
  return null;
end;
$$;

create trigger feed_inbox_account_finalized
  after update of finalized_at on private.account_deletion_requests
  for each row when (old.finalized_at is null and new.finalized_at is not null)
  execute function private.purge_finalized_feed_inbox();

revoke all on function private.record_feed_inbox_event(uuid, text, uuid, uuid, uuid, uuid, timestamptz),
  private.capture_feed_inbox_event(), private.moderate_feed_content(uuid, text, uuid),
  private.prune_feed_inbox(), private.purge_finalized_feed_inbox()
  from public, anon, authenticated, service_role, yap_recommendation_worker,
    yap_feed_media_worker, yap_feed_vision_worker, yap_recommendation_exporter;

do $$
begin
  if to_regclass('cron.job') is not null then
    perform cron.schedule('cleanup-feed-inbox-events', '* * * * *', 'select private.prune_feed_inbox()');
  end if;
end;
$$;

commit;
