-- One shared budget for the HTTPS vision worker, including restarts.
create table recsys.vision_claim_limits (
    singleton boolean primary key default true check (singleton),
    interval_seconds integer not null default 5 check (interval_seconds between 5 and 60),
    next_claim_at timestamptz not null default '-infinity'
);
insert into recsys.vision_claim_limits default values;
alter table recsys.vision_claim_limits enable row level security;
revoke all on recsys.vision_claim_limits from public, anon, authenticated, service_role,
    yap_feed_media_worker, yap_feed_vision_worker, yap_recommendation_worker;

create function recsys.claim_vision_photo_for_gateway()
returns jsonb language plpgsql set search_path = '' as $$
declare
    claim_interval integer;
    job jsonb;
begin
    -- Do not serialize callers behind the budget row. The existing claim
    -- still enforces the single live lease and all photo eligibility rules.
    select interval_seconds into claim_interval
    from recsys.vision_claim_limits
    where singleton and next_claim_at <= clock_timestamp()
    for update skip locked;
    if not found then
        return null;
    end if;

    job := recsys.claim_vision_photo(gen_random_uuid());
    if job is not null then
        update recsys.vision_claim_limits
        set next_claim_at = clock_timestamp() + make_interval(secs => claim_interval)
        where singleton;
    end if;
    return job;
end;
$$;

revoke all on function recsys.claim_vision_photo_for_gateway() from public, anon, authenticated,
    service_role, yap_feed_media_worker, yap_feed_vision_worker, yap_recommendation_worker;

create or replace function public.feed_vision_worker_operation(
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
        return recsys.vision_contract() || jsonb_build_object(
            'claim_interval_seconds', (select interval_seconds from recsys.vision_claim_limits));
    when 'claim' then
        return recsys.claim_vision_photo_for_gateway();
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
