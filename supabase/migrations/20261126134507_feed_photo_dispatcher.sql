create table media.photo_dispatch (
    singleton boolean primary key default true check (singleton),
    project_origin text check (project_origin ~ '^https://[a-z0-9]{20}\.supabase\.co$'),
    enabled boolean not null default false,
    worker_id uuid not null default gen_random_uuid(),
    next_dispatch_at timestamptz not null default '-infinity',
    next_cleanup_at timestamptz not null default '-infinity',
    request_id bigint,
    deadline timestamptz,
    ticket uuid,
    photo_id uuid,
    photo_lease uuid,
    cleanup_lease uuid,
    check ((request_id is null) = (deadline is null)),
    check ((photo_id is null) = (photo_lease is null)),
    check (request_id is not null or (ticket is null and photo_id is null and cleanup_lease is null)),
    check (photo_id is null or cleanup_lease is null)
);
alter table media.photo_dispatch enable row level security;
revoke all on media.photo_dispatch from public, anon, authenticated, service_role,
    yap_feed_media_worker, yap_feed_vision_worker, yap_recommendation_worker;
insert into media.photo_dispatch default values;

-- The exact Docker service name is available only to the local test scheduler.
-- Only the database owner can call this function or change the hosted target.
create function media.tick_feed_photo(local_origin text default null)
returns bigint language plpgsql set search_path = '' as $$
declare
    run media.photo_dispatch%rowtype;
    at timestamptz := statement_timestamp();
    target text;
    signing_key text;
    nonce uuid;
    expires bigint;
    message text;
    request bigint;
begin
    select * into run from media.photo_dispatch where singleton for update skip locked;
    if not found then return null; end if;

    if run.request_id is not null then
        -- Only the durable queue can prove that a redeemed job finished.
        -- pg_net responses can be lost and its request IDs are transport details.
        if run.deadline > at and (
            run.ticket is not null
            or exists (
                select 1 from feed.photo_uploads photo
                where photo.id = run.photo_id and photo.lease = run.photo_lease
                and photo.state = 'processing' and photo.locked_until > at
            )
            or exists (
                select 1 from media.cleanup_jobs job
                where job.lease = run.cleanup_lease and job.locked_until > at
            )
        ) then return null; end if;

        -- A late or lost response may follow an already committed result.
        -- The existing failure APIs affect only the matching live lease.
        if run.photo_id is not null then
            perform media.fail_photo(run.photo_id, run.photo_lease, false);
        elsif run.cleanup_lease is not null then
            perform public.feed_media_worker_operation(
                requested_action => 'cleanup', requested_lease => run.cleanup_lease, requested_flag => false);
        end if;
        perform media.unregister_worker(run.worker_id);
        update media.photo_dispatch
        set request_id = null, deadline = null, ticket = null,
            photo_id = null, photo_lease = null, cleanup_lease = null
        where singleton;
    end if;

    if not run.enabled or run.next_dispatch_at > at then return null; end if;
    target := run.project_origin;
    if local_origin is not null then
        if local_origin <> 'http://yap-feed-photo-edge:9000' then
            raise exception 'invalid local photo dispatcher origin';
        end if;
        target := local_origin;
    end if;
    if target is null then return null; end if;

    -- Use the existing partial queue indexes. Do not send HTTP on an idle tick.
    if not exists (
        select 1 from feed.photo_uploads photo
        join feed.post_drafts draft on draft.id = photo.draft_id
        where photo.state in ('queued', 'processing') and photo.attempts < 8
        and photo.available_at <= at and (photo.locked_until is null or photo.locked_until <= at)
        and draft.cancelled_at is null and draft.published_at is null and draft.expires_at > at
        and not private.is_account_globally_banned(draft.owner_id)
        and not private.is_account_pending_deletion(draft.owner_id)
    ) and not exists (
        select 1 from media.cleanup_jobs job where job.attempts < 8 and job.available_at <= at
        and (job.locked_until is null or job.locked_until <= at)
    ) then return null; end if;

    select secret.decrypted_secret into signing_key
    from vault.decrypted_secrets secret where secret.name = 'feed_photo_dispatch_signing_key';
    if signing_key is null or signing_key !~ '^[0-9a-f]{64}$' then return null; end if;
    nonce := gen_random_uuid();
    expires := floor(extract(epoch from at))::bigint + 15;
    message := nonce::text || '.' || expires::text;
    request := net.http_post(
        url := target || '/functions/v1/feed-photo-preparer',
        body := jsonb_build_object('ticket', message || '.' || encode(
            extensions.hmac(convert_to(message, 'UTF8'), decode(signing_key, 'hex'), 'sha256'), 'hex')),
        headers := '{"Content-Type":"application/json"}'::jsonb,
        timeout_milliseconds := 22000
    );
    update media.photo_dispatch
    set request_id = request, deadline = to_timestamp(expires), ticket = nonce,
        next_dispatch_at = at + interval '5 seconds'
    where singleton;
    return request;
end;
$$;

create function public.redeem_feed_photo_dispatch(requested_ticket uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
    run media.photo_dispatch%rowtype;
    at timestamptz := statement_timestamp();
    job jsonb;
begin
    update media.photo_dispatch
    set ticket = null, deadline = at + interval '18 seconds'
    where singleton and enabled and ticket = requested_ticket and deadline > at
    returning * into run;
    if not found then return null; end if;
    if not media.register_worker(run.worker_id, 1, 2) then return '{}'::jsonb; end if;

    job := public.feed_media_worker_operation(
        requested_action => 'claim', requested_worker => run.worker_id,
        requested_cleanup_first => run.next_cleanup_at <= at);
    if job ? 'photo' then
        update media.photo_dispatch set photo_id = (job #>> '{photo,id}')::uuid,
            photo_lease = (job #>> '{photo,lease}')::uuid where singleton;
        -- The codec only needs the lease and declared format. Storage resolves paths.
        return jsonb_build_object('photo', (job -> 'photo') - array['source_path','image_path','thumbnail_path']);
    elsif job ? 'cleanup' then
        update media.photo_dispatch set cleanup_lease = (job #>> '{cleanup,lease}')::uuid,
            next_cleanup_at = at + interval '60 seconds' where singleton;
        return jsonb_build_object('cleanup', job #>> '{cleanup,lease}');
    end if;
    return '{}'::jsonb;
end;
$$;

revoke all on function media.tick_feed_photo(text) from public, anon, authenticated, service_role,
    yap_feed_media_worker, yap_feed_vision_worker, yap_recommendation_worker;
revoke all on function public.redeem_feed_photo_dispatch(uuid) from public, anon, authenticated,
    yap_feed_media_worker, yap_feed_vision_worker, yap_recommendation_worker;
grant execute on function public.redeem_feed_photo_dispatch(uuid) to service_role;

-- Install the schedule only when the environment is ready. An installed
-- migration leaves both the current Go worker and dispatch configuration intact.
