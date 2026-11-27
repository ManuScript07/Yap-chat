create table private.feed_submission_cancellations (
  owner_id uuid not null references auth.users(id) on delete cascade,
  submission_id uuid not null,
  expires_at timestamptz not null,
  primary key (owner_id, submission_id)
);

create index feed_submission_cancellations_expiry_idx
  on private.feed_submission_cancellations (expires_at);

alter table private.feed_submission_cancellations enable row level security;
revoke all on private.feed_submission_cancellations from
  public, anon, authenticated, service_role, yap_recommendation_worker,
  yap_feed_media_worker, yap_feed_vision_worker;

-- New posts and first photo reservations share the creation lock. Guard both
-- inserts so older publishing RPCs also respect a cancellation of this ID.
create function private.guard_cancelled_feed_submission()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  owner uuid;
begin
  if tg_table_name = 'posts' then
    owner := new.author_id;
  else
    owner := new.owner_id;
  end if;

  perform pg_advisory_xact_lock(hashtextextended('feed-create:' || new.id::text, 0));
  if exists (
    select 1 from private.feed_submission_cancellations c
    where c.owner_id = owner and c.submission_id = new.id
      and c.expires_at > statement_timestamp()
  ) then
    raise exception using errcode = 'PT409', message = 'feed_submission_cancelled';
  end if;
  return new;
end;
$$;

create trigger guard_cancelled_feed_post before insert on feed.posts
  for each row execute function private.guard_cancelled_feed_submission();
create trigger guard_cancelled_feed_draft before insert on feed.post_drafts
  for each row execute function private.guard_cancelled_feed_submission();

create function private.cancel_feed_submission_impl(requested_post uuid, allow_missing boolean)
returns text language plpgsql security definer set search_path = '' as $$
declare
  viewer uuid := auth.uid();
  draft feed.post_drafts%rowtype;
  now_at timestamptz := statement_timestamp();
begin
  if requested_post is null then
    raise exception using errcode = '22023', message = 'draft_unavailable';
  end if;

  -- Reuse the per-account cancellation quota and lock its row before taking
  -- the creation lock. The quota also serializes the limit on new markers.
  perform private.consume_feed_media_quota('cancel');
  perform pg_advisory_xact_lock(hashtextextended('feed-create:' || requested_post::text, 0));

  select * into draft from feed.post_drafts
    where id = requested_post and owner_id = viewer for update;
  if found then
    if draft.published_at is not null then return 'published'; end if;
    if draft.cancelled_at is null then
      -- The existing draft trigger releases reservations and queues cleanup.
      update feed.post_drafts set cancelled_at = now_at where id = draft.id;
    end if;
    return 'cancelled';
  end if;
  if not allow_missing then return 'unavailable'; end if;

  -- Return only the outcome for this account. Soft-deleted posts still
  -- consumed the ID. A marker for an unknown ID cannot affect another author.
  if exists (select 1 from feed.posts where id = requested_post and author_id = viewer)
    or exists (select 1 from feed.reposts where id = requested_post and author_id = viewer) then
    return 'published';
  end if;

  if exists (
    select 1 from private.feed_submission_cancellations c
    where c.owner_id = viewer and c.submission_id = requested_post and c.expires_at > now_at
  ) then
    return 'cancelled';
  end if;

  delete from private.feed_submission_cancellations where owner_id = viewer and expires_at <= now_at;
  if (select count(*) from private.feed_submission_cancellations where owner_id = viewer) >= 48 then
    raise exception using errcode = '42901', message = 'feed_cancellation_limit';
  end if;
  insert into private.feed_submission_cancellations (owner_id, submission_id, expires_at)
    values (viewer, requested_post, now_at + interval '1 day');
  return 'cancelled';
end;
$$;

-- Retain the original draft-only RPC for existing callers.
create or replace function private.cancel_feed_draft_impl(requested_post uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if private.cancel_feed_submission_impl(requested_post, false) <> 'cancelled' then
    raise exception using errcode = '22023', message = 'draft_unavailable';
  end if;
end;
$$;

create function public.cancel_feed_submission(requested_post uuid)
returns text language sql security invoker set search_path = '' as $$
  select private.cancel_feed_submission_impl(requested_post, true);
$$;

revoke all on function private.guard_cancelled_feed_submission(),
  private.cancel_feed_submission_impl(uuid, boolean), public.cancel_feed_submission(uuid)
from public, anon, authenticated, service_role, yap_recommendation_worker,
  yap_feed_media_worker, yap_feed_vision_worker;
grant execute on function private.cancel_feed_submission_impl(uuid, boolean),
  public.cancel_feed_submission(uuid) to authenticated;

-- Expire idle-account markers independently of the media worker.
do $$
begin
  if to_regclass('cron.job') is not null then
    perform cron.schedule('cleanup-feed-submission-cancellations', '* * * * *', $job$
      delete from private.feed_submission_cancellations c
      using (
        select owner_id, submission_id from private.feed_submission_cancellations
        where expires_at <= statement_timestamp() order by expires_at
        limit 1000 for update skip locked
      ) expired
      where (c.owner_id, c.submission_id) = (expired.owner_id, expired.submission_id);
    $job$);
  end if;
end;
$$;

notify pgrst, 'reload schema';
