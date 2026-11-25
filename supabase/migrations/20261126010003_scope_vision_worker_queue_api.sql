-- The Edge Function authenticates the vision worker before invoking this RPC.
-- Keep the database API role limited to a fixed set of existing queue operations.
create function public.feed_vision_worker_operation(
    requested_action text,
    requested_photo uuid default null,
    requested_lease uuid default null,
    requested_sha text default null,
    requested_space text default null,
    requested_vector text default null,
    requested_terminal boolean default null,
    requested_cleanup boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin
    case requested_action
    when 'contract' then
        return recsys.vision_contract();
    when 'claim' then
        return recsys.claim_vision_photo(gen_random_uuid());
    when 'complete' then
        if requested_photo is null or requested_lease is null
          or requested_sha is null or requested_sha !~ '^[0-9a-f]{64}$'
          or requested_space is null or requested_space !~ '^[0-9a-f]{64}$'
          or requested_vector is null or octet_length(requested_vector) > 24576 then
            raise exception using errcode = '22023', message = 'invalid_vision_result';
        end if;
        return to_jsonb(recsys.complete_vision_photo(requested_photo, requested_lease,
            requested_sha, requested_space, requested_vector::extensions.vector));
    when 'retry' then
        if requested_photo is null or requested_lease is null or requested_terminal is null then
            raise exception using errcode = '22023', message = 'invalid_vision_retry';
        end if;
        perform recsys.retry_vision_photo(requested_photo, requested_lease, requested_terminal);
        return 'null'::jsonb;
    when 'maintenance' then
        perform recsys.reconcile_vision_jobs();
        if requested_cleanup then
            perform recsys.cleanup_vision_pilot();
        end if;
        return to_jsonb(recsys.refresh_vision_pilot());
    else
        raise exception using errcode = '22023', message = 'invalid_vision_operation';
    end case;
end;
$$;

revoke all on function public.feed_vision_worker_operation(text, uuid, uuid, text, text, text, boolean, boolean)
from public, anon, authenticated,
    yap_feed_media_worker, yap_feed_vision_worker, yap_recommendation_worker;
grant execute on function public.feed_vision_worker_operation(text, uuid, uuid, text, text, text, boolean, boolean)
to service_role;
