-- Workers reach these fixed operations through the authenticated Edge Function.
create function public.feed_media_worker_operation(
    requested_action text,
    requested_worker uuid default null,
    requested_concurrency integer default null,
    requested_cleanup_first boolean default false,
    requested_photo uuid default null,
    requested_lease uuid default null,
    requested_result jsonb default null,
    requested_flag boolean default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    job jsonb;
    cleanup media.cleanup_jobs%rowtype;
begin
    case requested_action
    when 'contract' then
        return media.contract();
    when 'register' then
        if requested_worker is null or requested_concurrency is null
          or requested_concurrency not between 1 and 2 then
            raise exception using errcode = '22023', message = 'invalid_media_registration';
        end if;
        -- Retain the existing registration budget for both transport modes.
        return to_jsonb(media.register_worker(requested_worker, requested_concurrency,
            requested_concurrency + 1));
    when 'heartbeat' then
        return to_jsonb(media.heartbeat_worker(requested_worker));
    when 'unregister' then
        perform media.unregister_worker(requested_worker);
        return 'null'::jsonb;
    when 'claim' then
        if not exists (
            select 1 from media.workers w
            where w.id = requested_worker and w.expires_at > statement_timestamp()
        ) then
            raise exception using errcode = '22023', message = 'media_registration_unavailable';
        end if;
        -- Choose using read-only probes. Taking locks in both claim functions
        -- in one transaction would invert the lock order between pollers.
        if (requested_cleanup_first and exists (
            select 1 from media.cleanup_jobs j
            where j.attempts < 8 and j.available_at <= statement_timestamp()
              and (j.locked_until is null or j.locked_until <= statement_timestamp())
        )) or not exists (
            select 1 from feed.photo_uploads u
            where u.state in ('queued', 'processing') and u.attempts < 8
              and u.available_at <= statement_timestamp()
              and (u.locked_until is null or u.locked_until <= statement_timestamp())
        ) then
            job := media.claim_cleanup(gen_random_uuid());
            if job is not null then return jsonb_build_object('cleanup', job); end if;
        else
            job := media.claim_photo(gen_random_uuid(), requested_worker);
            if job is not null then return jsonb_build_object('photo', job); end if;
        end if;
        return 'null'::jsonb;
    when 'complete' then
        if requested_photo is null or requested_lease is null
          or jsonb_typeof(requested_result) is distinct from 'object'
          or octet_length(requested_result::text) > 512 then
            raise exception using errcode = '22023', message = 'invalid_media_result';
        end if;
        return to_jsonb(media.complete_photo(requested_photo, requested_lease, requested_result));
    when 'fail' then
        if requested_photo is null or requested_lease is null or requested_flag is null then
            raise exception using errcode = '22023', message = 'invalid_media_failure';
        end if;
        perform media.fail_photo(requested_photo, requested_lease, requested_flag);
        return 'null'::jsonb;
    when 'cleanup' then
        if requested_lease is null or requested_flag is null then
            raise exception using errcode = '22023', message = 'invalid_media_cleanup';
        end if;
        select j.* into cleanup
        from media.cleanup_jobs j
        where j.lease = requested_lease and j.locked_until > statement_timestamp()
          and not exists (
              select 1 from media.cleanup_jobs other
              where other.lease = j.lease and other.locked_until > statement_timestamp()
                and (other.bucket, other.path) <> (j.bucket, j.path)
          );
        if not found then return 'false'::jsonb; end if;
        return to_jsonb(media.complete_cleanup(cleanup.bucket, cleanup.path,
            requested_lease, requested_flag));
    when 'maintenance' then
        return to_jsonb(media.maintenance(coalesce(requested_flag, false)));
    when 'snapshot' then
        return media.queue_snapshot();
    else
        raise exception using errcode = '22023', message = 'invalid_media_operation';
    end case;
end;
$$;

revoke all on function public.feed_media_worker_operation(text, uuid, integer, boolean, uuid, uuid, jsonb, boolean)
from public, anon, authenticated,
    yap_feed_media_worker, yap_feed_vision_worker, yap_recommendation_worker;
grant execute on function public.feed_media_worker_operation(text, uuid, integer, boolean, uuid, uuid, jsonb, boolean)
to service_role;
