begin;

-- The existing comment-delete trigger removes feedback by entity, without a
-- user or post key. Its per-comment lookup must stay indexed during cleanup.
create index recsys_social_feedback_comment_entity_idx
  on recsys.social_feedback (entity_id) where kind = 'comment';

-- A cascaded like deletion can run after its comment is already gone. Its
-- feedback key comes from the like itself and does not need the comment row.
create or replace function private.capture_feed_comment_like()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_post_id uuid;
begin
  if tg_op = 'DELETE' then
    update feed.comment_statistics set likes = greatest(0, likes - 1) where comment_id = old.comment_id;
    delete from recsys.social_feedback
      where user_id = old.user_id and kind = 'comment_like' and entity_id = old.comment_id;
    return null;
  end if;

  select post_id into v_post_id from feed.comments where id = new.comment_id;
  if not found then return null; end if;
  update feed.comment_statistics set likes = likes + 1 where comment_id = new.comment_id;
  insert into recsys.social_feedback (user_id, post_id, post_version, epoch, kind, entity_id)
    values (new.user_id, v_post_id, new.post_version, new.epoch, 'comment_like', new.comment_id)
    on conflict do nothing;
  return null;
end;
$$;

create table private.feed_post_comment_cleanup_jobs (
  post_id uuid primary key references feed.posts(id) on delete cascade,
  queued_at timestamptz not null default statement_timestamp(),
  available_at timestamptz not null default statement_timestamp(),
  failures integer not null default 0,
  last_error text
);

create index feed_post_comment_cleanup_ready_idx
  on private.feed_post_comment_cleanup_jobs (available_at, post_id);

-- One-time, resumable scan of posts that predate the enqueue trigger.
create table private.feed_post_comment_cleanup_backfill (
  singleton boolean primary key default true check (singleton),
  after_post_id uuid
);

insert into private.feed_post_comment_cleanup_backfill default values;

alter table private.feed_post_comment_cleanup_jobs enable row level security;
alter table private.feed_post_comment_cleanup_backfill enable row level security;
revoke all on private.feed_post_comment_cleanup_jobs, private.feed_post_comment_cleanup_backfill
  from public, anon, authenticated, service_role, yap_recommendation_worker,
    yap_feed_media_worker, yap_feed_vision_worker, yap_recommendation_exporter;

create function private.enqueue_feed_post_comment_cleanup()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if exists (select from feed.comments c where c.post_id = new.id) then
    insert into private.feed_post_comment_cleanup_jobs (post_id) values (new.id)
    on conflict (post_id) do nothing;
  end if;
  return null;
end;
$$;

create trigger feed_post_enqueue_comment_cleanup
  after update of deleted_at on feed.posts
  for each row when (old.deleted_at is null and new.deleted_at is not null)
  execute function private.enqueue_feed_post_comment_cleanup();

create function private.backfill_feed_post_comment_cleanup()
returns void language plpgsql set search_path = '' set lock_timeout = '100ms' as $$
declare
  v_after uuid;
  v_last uuid;
begin
  select after_post_id into v_after from private.feed_post_comment_cleanup_backfill
  where singleton for update skip locked;
  if not found then return; end if;

  with scanned as materialized (
    select p.id, p.deleted_at from feed.posts p
    where p.id >= coalesce(v_after, '00000000-0000-0000-0000-000000000000'::uuid)
      and p.id is distinct from v_after
    order by p.id limit 1024
  ), queued as (
    insert into private.feed_post_comment_cleanup_jobs (post_id)
    select p.id from scanned p where p.deleted_at is not null
      and exists (select from feed.comments c where c.post_id = p.id)
    on conflict (post_id) do nothing
  )
  select id into v_last from scanned order by id desc limit 1;

  if v_last is null then
    delete from private.feed_post_comment_cleanup_backfill where singleton;
  else
    update private.feed_post_comment_cleanup_backfill set after_post_id = v_last where singleton;
  end if;
end;
$$;

create function private.run_feed_post_comment_cleanup(p_max_jobs integer default 8, p_batch integer default 64)
returns integer language plpgsql set search_path = '' set lock_timeout = '100ms' as $$
declare
  v_started timestamptz := clock_timestamp();
  v_now timestamptz;
  v_job_id uuid;
  v_deleted_at timestamptz;
  v_count integer;
  v_total integer := 0;
begin
  if p_max_jobs is null or p_max_jobs not between 1 and 16
      or p_batch is null or p_batch not between 1 and 256 then
    raise exception using errcode = '22023', message = 'invalid_feed_comment_cleanup_limits';
  end if;

  for pass in 1..p_max_jobs loop
    v_now := clock_timestamp();
    exit when v_now >= v_started + interval '500 milliseconds';

    select q.post_id into v_job_id from private.feed_post_comment_cleanup_jobs q
    where q.available_at <= v_now order by q.available_at, q.post_id
    limit 1 for update skip locked;
    exit when not found;

    begin
      -- A direct deletion locks the post before cascading to this job. NOWAIT
      -- avoids waiting on that post while this worker owns the queue row.
      select p.deleted_at into v_deleted_at from feed.posts p where p.id = v_job_id
      for no key update nowait;
      if not found or v_deleted_at is null then
        delete from private.feed_post_comment_cleanup_jobs where post_id = v_job_id;
        continue;
      end if;

      -- Delete leaves first to respect reply_to_id. When there are too few
      -- leaves to fill the batch, walk up one single-child chain instead of
      -- scanning the same deep thread again for each leaf.
      -- The reply FK guarantees the same post and root. Keep the lookups on
      -- reply_to_id and the parent primary key, especially on skewed threads.
      with recursive leaves as materialized (
        select c.id, c.root_id, c.reply_to_id
        from feed.comments c
        left join lateral (
          select true as present from feed.comments child where child.reply_to_id = c.id
          limit 1
        ) child on true
        where c.post_id = v_job_id and child.present is null
        order by c.id limit p_batch
      ), chain (id, root_id, reply_to_id, depth) as (
        (select id, root_id, reply_to_id, 0 from leaves order by id limit 1)
        union all
        select parent.id, parent.root_id, parent.reply_to_id, child.depth + 1
        from chain child
        cross join lateral (
          select p.id, p.root_id, p.reply_to_id from feed.comments p
          where p.id = child.reply_to_id
          limit 1
        ) parent
        left join lateral (
          select true as present from feed.comments s where s.reply_to_id = parent.id
            and s.id <> child.id
          limit 1
        ) sibling on true
        where child.depth < p_batch - (select count(*) from leaves)
          and parent.id <> parent.root_id
          and sibling.present is null
      ), targets as (
        select id from leaves
        union all
        select id from chain where depth > 0
      )
      delete from feed.comments c using targets t where c.id = t.id;
      get diagnostics v_count = row_count;

      if exists (select from feed.comments c where c.post_id = v_job_id) then
        if v_count = 0 then
          raise exception using errcode = '23514', message = 'feed_comment_cleanup_no_progress';
        end if;
        update private.feed_post_comment_cleanup_jobs
          set available_at = clock_timestamp(), failures = 0, last_error = null
          where post_id = v_job_id;
      else
        delete from private.feed_post_comment_cleanup_jobs where post_id = v_job_id;
      end if;
      v_total := v_total + v_count;
    exception when others then
      -- Roll back just this post's batch. Leave it queued and let other posts
      -- proceed. Store only the SQLSTATE, since error details may contain data.
      update private.feed_post_comment_cleanup_jobs
        set available_at = clock_timestamp() + make_interval(mins => least(60, 1 << least(failures, 6))),
          failures = least(failures + 1, 10), last_error = sqlstate
        where post_id = v_job_id;
    end;
  end loop;

  -- Keep the live queue moving if an old post disappears during the scan.
  begin
    perform private.backfill_feed_post_comment_cleanup();
  exception when lock_not_available or deadlock_detected or foreign_key_violation then
    raise log 'feed post comment cleanup backfill will retry (%).', sqlstate;
  end;
  return v_total;
end;
$$;

revoke all on function private.enqueue_feed_post_comment_cleanup(),
  private.backfill_feed_post_comment_cleanup(), private.run_feed_post_comment_cleanup(integer, integer)
  from public, anon, authenticated, service_role, yap_recommendation_worker,
    yap_feed_media_worker, yap_feed_vision_worker, yap_recommendation_exporter;

do $$
begin
  if to_regclass('cron.job') is not null then
    perform cron.schedule('cleanup-deleted-feed-post-comments', '* * * * *',
      'select private.run_feed_post_comment_cleanup()');
  end if;
end;
$$;

commit;
