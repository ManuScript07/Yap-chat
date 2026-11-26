begin;

do $test$
declare
    actor uuid := gen_random_uuid();
    viewer uuid := gen_random_uuid();
    fixture_post uuid := gen_random_uuid();
    refresh_lease uuid;
    index_job jsonb;
    claimed jsonb;
    allowed boolean;
    signature constant text :=
        'public.feed_recommendation_worker_operation(text,integer,integer,uuid,uuid,integer,bigint,jsonb)';
begin
    if not has_function_privilege('service_role', signature, 'execute') or exists (
        select 1 from pg_roles where rolname in ('anon', 'authenticated',
            'yap_feed_media_worker', 'yap_feed_vision_worker', 'yap_recommendation_worker')
          and has_function_privilege(rolname, signature, 'execute')
    ) then
        raise exception 'invalid recommendation API grants';
    end if;

    insert into auth.users (id, is_sso_user, is_anonymous)
    values (actor, false, false), (viewer, false, false);
    insert into feed.posts (id, author_id, text, audience, language, creation_request)
    values (fixture_post, actor, 'synthetic recommendation worker fixture', 'public', 'en', '[]');
    update recsys.index_jobs j set available_at = '-infinity'
    where j.post_id = fixture_post and j.job_kind = 'live';
    insert into recsys.user_states (user_id) values (viewer) on conflict do nothing;
    insert into recsys.refresh_jobs (user_id, target_revision, priority, available_at)
    values (viewer, 1, 0, '-infinity')
    on conflict (user_id) do update set priority = excluded.priority, available_at = excluded.available_at;

    perform recsys.set_vision_rollout('shadow');
    set local role service_role;

    if public.feed_recommendation_worker_operation('contract')->'personalization'->>'policy_version'
        is distinct from 'hybrid-v2' then
        raise exception 'wrong personalization contract';
    end if;

    begin
        perform public.feed_recommendation_worker_operation('claim', requested_cursor => 5);
        raise exception 'accepted an out-of-bound cursor';
    exception when invalid_parameter_value then null;
    end;
    begin
        perform public.feed_recommendation_worker_operation('set-rollout');
        raise exception 'accepted an operator action through the worker contract';
    exception when invalid_parameter_value then null;
    end;

    claimed := public.feed_recommendation_worker_operation('claim', requested_cursor => 0);
    if claimed->'refresh'->>'user_id' is distinct from viewer::text or claimed->>'cursor' <> '1' then
        raise exception 'interactive lane was not selected';
    end if;
    refresh_lease := (claimed->'refresh'->>'lease')::uuid;

    if public.feed_recommendation_worker_operation('profile',
        requested_viewer => viewer, requested_lease => refresh_lease)->>'epoch' is distinct from '1' then
        raise exception 'active lease could not read its profile';
    end if;
    begin
        perform public.feed_recommendation_worker_operation('profile',
            requested_viewer => viewer, requested_lease => gen_random_uuid());
        raise exception 'unrelated lease read a profile';
    exception when sqlstate '55000' then null;
    end;

    if public.feed_recommendation_worker_operation('vision',
        requested_viewer => viewer, requested_lease => refresh_lease, requested_epoch => 1) is not null then
        raise exception 'shadow returned visual candidates to an unselected viewer';
    end if;
    begin
        perform public.feed_recommendation_worker_operation('publish',
            requested_viewer => viewer, requested_lease => refresh_lease,
            requested_payload => '{"items":[{"sources":["vision"]}],"vision_fence":[{}]}');
        raise exception 'visual candidate avoided the cohort fence';
    exception when serialization_failure then null;
    end;

    claimed := public.feed_recommendation_worker_operation('claim', requested_cursor => 1, requested_limit => 1);
    index_job := claimed->'index'->0;
    if index_job->>'post_id' is distinct from fixture_post::text or claimed->>'cursor' <> '2'
      or claimed ? 'refresh' or jsonb_array_length(claimed->'index') <> 1 then
        raise exception 'live lane did not return a single bounded job';
    end if;

    allowed := public.feed_recommendation_worker_operation('complete-index', requested_payload =>
        jsonb_build_array(jsonb_build_object('id', (index_job->>'id')::bigint,
            'lease', index_job->>'lease', 'vector',
            (array_prepend(1::real, array_fill(0::real, array[383]))
                ::extensions.vector)::text))) = '1'::jsonb;
    if not coalesce(allowed, false) then
        raise exception 'live index completion was rejected';
    end if;
    reset role;
end;
$test$;

rollback;
