-- Keep cancellation, confirmation, and worker completion ordered around
-- the same draft and photo rows without holding locks during Storage I/O.

create or replace function private.cancel_feed_submission_impl(requested_post uuid, allow_missing boolean)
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
      -- Match publication's draft → photos order. A worker already holding a
      -- photo can finish first; a worker arriving later sees the cancelled draft.
      perform 1 from feed.photo_uploads where draft_id = draft.id order by id for update;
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

create or replace function private.confirm_feed_photo_impl(requested_photo uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  p feed.photo_uploads%rowtype;
  d feed.post_drafts%rowtype;
begin
  perform private.consume_feed_media_quota('confirm');

  -- Lock the owned draft before its photo. The owner/state check then uses
  -- the row committed by any concurrent publication or cancellation.
  select draft.* into d
    from feed.photo_uploads photo
    join feed.post_drafts draft on draft.id = photo.draft_id
    where photo.id = requested_photo and draft.owner_id = auth.uid()
    for update of draft;
  if not found or d.published_at is not null or d.cancelled_at is not null then
    raise exception using errcode = '22023', message = 'photo_unavailable';
  end if;
  if d.expires_at <= statement_timestamp() then
    raise exception using errcode = 'PT410', message = 'photo_reservation_expired';
  end if;

  select * into p from feed.photo_uploads where id = requested_photo and draft_id = d.id for update;
  if not found then
    raise exception using errcode = '22023', message = 'photo_unavailable';
  end if;
  if p.state = 'waiting' then
    if not exists (
      select 1 from storage.objects o
      where o.bucket_id = 'feed-uploads' and o.name = p.source_path
        and o.owner_id = auth.uid()::text
        and (o.metadata->>'size')::bigint = p.declared_bytes
        and o.metadata->>'mimetype' = p.declared_mime
    ) then
      raise exception using errcode = '22023', message = 'photo_upload_missing_or_mismatched';
    end if;
    update feed.photo_uploads set state = 'queued', available_at = statement_timestamp()
      where id = p.id returning * into p;
  end if;
  return private.feed_photo_status(p);
end;
$$;

create or replace function media.claim_photo(requested_lease uuid,requested_worker uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare p feed.photo_uploads%rowtype; d feed.post_drafts%rowtype; prefix text; slot integer; limits media.capacity%rowtype;
begin
  if requested_lease is null then raise exception using errcode='22023',message='lease_required';end if;
  if requested_worker is not null and not exists(select 1 from media.workers where id=requested_worker and expires_at>statement_timestamp())then
    return null;end if;
  select s.id into slot from media.processing_slots s where s.id<=(select max_parallel from media.capacity where singleton)
    and(s.expires_at is null or s.expires_at<=statement_timestamp()or not exists(select 1 from feed.photo_uploads live
      where live.id=s.photo_id and live.lease=s.lease and live.state='processing'and live.locked_until>statement_timestamp()))
    order by s.id for update skip locked limit 1;
  if not found then return null;end if;
  select u.* into p from feed.photo_uploads u join feed.post_drafts draft on draft.id=u.draft_id
    where u.state in('queued','processing')and u.attempts<8 and u.available_at<=statement_timestamp()
      and(u.locked_until is null or u.locked_until<=statement_timestamp())
      and draft.expires_at>statement_timestamp()and draft.cancelled_at is null and draft.published_at is null
      and not private.is_account_globally_banned(draft.owner_id)and not private.is_account_pending_deletion(draft.owner_id)
    order by u.available_at,u.id for update of u skip locked limit 1;
  if not found then return null;end if;
  -- The draft may have changed while the candidate snapshot was being read.
  -- Recheck it after the photo lock, before taking capacity or issuing a lease.
  select * into d from feed.post_drafts where id=p.draft_id
    and cancelled_at is null and published_at is null and expires_at>statement_timestamp();
  if not found then return null;end if;
  -- All paths that need both counters/metrics acquire capacity first.
  select * into limits from media.capacity where singleton for update;
  if limits.temporary_bytes+6291456>limits.max_temporary_bytes then return null;end if;
  prefix:=d.owner_id::text||'/'||p.draft_id::text||'/'||p.id::text||'/'||requested_lease::text;
  update feed.photo_uploads set state='processing',lease=requested_lease,locked_until=statement_timestamp()+interval '2 minutes',
    attempts=attempts+1,worker_id=requested_worker where id=p.id;
  update media.processing_slots set photo_id=p.id,lease=requested_lease,expires_at=statement_timestamp()+interval '2 minutes'where id=slot;
  -- Register every attempted output before sending bytes. Failed/stale attempts
  -- therefore remain discoverable even if the process crashes before completion.
  perform private.queue_feed_media_delete('feed-media',prefix||'/image.jpg',statement_timestamp()+interval '17 minutes');
  perform private.queue_feed_media_delete('feed-media',prefix||'/thumbnail.jpg',statement_timestamp()+interval '17 minutes');
  return jsonb_build_object('id',p.id,'lease',requested_lease,'source_path',p.source_path,'declared_bytes',p.declared_bytes,
    'declared_mime',p.declared_mime,'image_path',prefix||'/image.jpg','thumbnail_path',prefix||'/thumbnail.jpg');
end $$;
