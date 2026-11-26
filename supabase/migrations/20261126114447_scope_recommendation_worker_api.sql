-- A valid service call can only invoke these existing preparation operations.
-- Rollout changes and operator backfill controls use the administration path.
create function public.feed_recommendation_worker_operation(
    requested_action text,
    requested_cursor integer default 0,
    requested_limit integer default 4,
    requested_viewer uuid default null,
    requested_lease uuid default null,
    requested_epoch integer default null,
    requested_job bigint default null,
    requested_payload jsonb default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    selected integer;
    next_cursor integer;
    result jsonb;
    visual boolean;
    index_contract jsonb := recsys.pipeline_contract();
    model_name text := index_contract->>'embedding_model';
begin
    case requested_action
    when 'contract' then
        return jsonb_build_object('index', index_contract,
            'personalization', recsys.personalization_contract());
    when 'claim' then
        if requested_cursor is null or requested_cursor not between 0 and 4
          or requested_limit is null or requested_limit not between 1 and 8 then
            raise exception using errcode = '22023', message = 'invalid_recommendation_poll';
        end if;

        -- Preserve the Go worker's weighted poll order. Probe without taking
        -- locks, then invoke the existing claim function for exactly one lane.
        with ready as materialized (
            select lane.priority from (values (0), (1)) lane(priority)
            where exists (
                select 1 from recsys.refresh_jobs j join recsys.user_states s on s.user_id = j.user_id
                where j.priority = lane.priority and j.available_at <= statement_timestamp() and j.attempts < 8
                  and (j.locked_until is null or j.locked_until <= statement_timestamp())
                  and s.active_until > statement_timestamp()
            )
        ), available(kind) as (
            select case priority when 0 then 'interactive' else 'scheduled' end from ready
            union all
            select kinds.kind from (values ('live'), ('backfill')) kinds(kind)
            where exists (
                select 1 from recsys.index_jobs j
                where j.model = model_name and j.job_kind = kinds.kind and j.done_at is null
                  and j.attempts < 8 and j.available_at <= statement_timestamp()
                  and (j.locked_until is null or j.locked_until <= statement_timestamp())
            )
        )
        select lane.position into selected
        from (values (0, 'interactive'), (1, 'live'), (2, 'interactive'),
                     (3, 'scheduled'), (4, 'backfill')) lane(position, kind)
        where exists (select 1 from available a where a.kind = lane.kind)
        order by (lane.position + 5 - requested_cursor) % 5
        limit 1;

        next_cursor := (coalesce(selected, requested_cursor) + 1) % 5;
        if selected in (0, 2, 3) then
            select to_jsonb(job) into result from recsys.claim_refresh_job(gen_random_uuid(),
                case when selected = 3 then 1 else 0 end) job;
            return jsonb_build_object('cursor', next_cursor, 'refresh', result);
        elsif selected in (1, 4) then
            select jsonb_agg(to_jsonb(j) order by j.post_id, j.id) into result
            from recsys.claim_index_batch(gen_random_uuid(), model_name,
                case when selected = 1 then 'live' else 'backfill' end, requested_limit) j;
            return jsonb_build_object('cursor', next_cursor, 'index', result);
        end if;
        return jsonb_build_object('cursor', next_cursor);
    when 'profile' then
        return recsys.load_refresh_profile(requested_viewer, requested_lease, model_name);
    when 'candidates' then
        return recsys.load_refresh_candidates(requested_viewer, requested_lease,
            requested_epoch, model_name, requested_payload);
    when 'vision' then
        return recsys.load_vision_candidates(requested_viewer, requested_lease, requested_epoch);
    when 'publish' then
        if jsonb_typeof(requested_payload) is distinct from 'object'
          or octet_length(requested_payload::text) > 262144
          or jsonb_typeof(requested_payload->'items') is distinct from 'array' then
            raise exception using errcode = '22023', message = 'invalid_recommendation_publish';
        end if;
        -- Infer the visual publisher from the result itself so a caller cannot
        -- send vision candidates through the ordinary publisher.
        select exists (
            select 1 from jsonb_array_elements(requested_payload->'items') item
            where item->'sources' ? 'vision'
        ) into visual;
        if requested_payload ? 'topic_context' then
            return to_jsonb(recsys.publish_topic_recommendations(requested_viewer, requested_lease,
                requested_payload, visual));
        elsif visual then
            return to_jsonb(recsys.publish_vision_recommendations(requested_viewer, requested_lease,
                requested_payload));
        end if;
        return to_jsonb(recsys.publish_recommendations(requested_viewer, requested_lease,
            requested_payload));
    when 'complete-index' then
        return to_jsonb(recsys.complete_index_batch(requested_payload));
    when 'retry-index' then
        perform recsys.retry_index_job(requested_job, requested_lease);
        return 'null'::jsonb;
    when 'retry-refresh' then
        perform recsys.retry_refresh_job(requested_viewer, requested_lease);
        return 'null'::jsonb;
    when 'cleanup-index' then
        perform recsys.cleanup_index_jobs();
        return 'null'::jsonb;
    when 'cleanup-recommendations' then
        return to_jsonb(recsys.cleanup_recommendations());
    when 'diagnostics' then
        return recsys.preparation_queue_snapshot();
    else
        raise exception using errcode = '22023', message = 'invalid_recommendation_worker_operation';
    end case;
end;
$$;

revoke all on function public.feed_recommendation_worker_operation(text, integer, integer, uuid, uuid, integer, bigint, jsonb)
from public, anon, authenticated, yap_feed_media_worker, yap_feed_vision_worker, yap_recommendation_worker;
grant execute on function public.feed_recommendation_worker_operation(text, integer, integer, uuid, uuid, integer, bigint, jsonb)
to service_role;
