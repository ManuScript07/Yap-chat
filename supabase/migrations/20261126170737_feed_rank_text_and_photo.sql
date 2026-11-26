-- Preserve the legacy photo-only path during a rolling worker upgrade.

create or replace function recsys.load_refresh_profile(viewer uuid, requested_lease uuid, requested_model text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare base jsonb; prior jsonb;
begin
    base:=recsys.load_refresh_profile_base(viewer,requested_lease,requested_model);
    select jsonb_build_object('version',c.version,'catalog_version',c.catalog_version,
        'vectors',jsonb_agg(t.embedding::text order by t.id))
    into prior from recsys.user_topic_choices c
    join recsys.interest_catalogs catalog on catalog.version=c.catalog_version and catalog.active
    join recsys.interest_topics t on t.catalog_version=c.catalog_version and t.id=any(c.topics) and t.space=requested_model
    where c.user_id=viewer and c.epoch=(base->>'epoch')::integer
    group by c.version,c.catalog_version;
    base:=base || jsonb_build_object('vision_mixed',true,'vision_allowed',exists(
        select 1 from recsys.vision_settings s
        join recsys.refresh_jobs j on j.user_id=viewer and j.lease=requested_lease
            and j.vision_rollout_generation=s.rollout_generation
        where private.vision_serves_viewer(viewer,s.rollout_mode)
    ));
    if prior is null then return base; end if;
    return base || jsonb_build_object('topic_prior',prior);
end $$;

create or replace function recsys.load_vision_candidates(viewer uuid, requested_lease uuid, requested_epoch integer, use_text boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb; text_model text;
begin
    perform private.require_refresh_lease(viewer,requested_lease);
    if not exists(
        select 1 from recsys.vision_settings s
        join recsys.refresh_jobs j on j.user_id=viewer and j.lease=requested_lease
            and j.vision_rollout_generation=s.rollout_generation
        where private.vision_serves_viewer(viewer,s.rollout_mode)
    )
       or not exists(select 1 from recsys.user_states where user_id=viewer and epoch=requested_epoch)
    then return null; end if;
    if use_text then
        text_model:=recsys.pipeline_contract()->>'embedding_model';
    end if;

    with signals as (
        (select l.post_id,l.post_version,l.created_at at,2.0::float8 weight from feed.post_likes l
         where l.user_id=viewer and l.epoch=requested_epoch and l.created_at>statement_timestamp()-interval '7 days'
         order by l.created_at desc,l.post_id limit 24)
        union all
        (select e.post_id,e.post_version,e.engaged_at,1.0 from recsys.daily_exposures e
         where e.user_id=viewer and e.epoch=requested_epoch and (e.opened or e.active_ms>=5000)
           and e.engaged_at>statement_timestamp()-interval '7 days' order by e.last_seen_at desc,e.post_id limit 24)
        union all
        (select f.post_id,f.post_version,f.created_at,1.5 from recsys.social_feedback f
         where f.user_id=viewer and f.epoch=requested_epoch and f.created_at>statement_timestamp()-interval '7 days'
           and private.social_feedback_allowed(viewer,f) order by f.created_at desc,f.post_id limit 24)
        union all
        (select h.post_id,h.post_version,h.created_at,-3.0 from recsys.semantic_suppressions h
         where h.user_id=viewer and h.epoch=requested_epoch order by h.created_at desc,h.post_id limit 24)
    ), recent as materialized (
        select post_id,post_version,max(at) at,case when min(weight)<0 then -3.0 else max(weight) end weight
        from signals group by post_id,post_version order by max(at) desc,post_id limit 24
    ), evidence as materialized (
        select g.post_id,g.post_version,g.at,g.weight,extensions.l2_normalize(images.embedding) embedding
        from recent g join feed.posts p on p.id=g.post_id and p.version=g.post_version
        cross join lateral(
            select extensions.avg(u.embedding) embedding from (
                select distinct on(e.source_sha) e.embedding from recsys.vision_embeddings e
                join feed.photo_uploads a on a.id=e.photo_id and a.state='attached' and a.sha256=e.source_sha
                where e.post_id=p.id order by e.source_sha,e.photo_id limit 3
            )u
        )images
        where p.author_id<>viewer and private.vision_post_eligible(p) and private.feed_post_accessible(viewer,p)
          and not exists(select 1 from recsys.hidden_authors h where h.user_id=viewer and h.author_id=p.author_id)
          and extensions.vector_norm(images.embedding)>0
    ), profile as materialized (
        select extensions.l2_normalize(extensions.avg(embedding)) filter_embedding, weight<0 negative
        from evidence group by weight<0
    ), nearest as materialized (
        select match.* from profile t cross join lateral(
            select e.photo_id,e.post_id,e.source_sha,e.embedding,
                e.embedding operator(extensions.<=>) t.filter_embedding distance
            from recsys.vision_embeddings e
            order by e.embedding operator(extensions.<=>) t.filter_embedding limit 96
        )match where not t.negative and extensions.vector_norm(t.filter_embedding)>0
    ), scored as materialized (
        -- Similarity 0.62 is near the corpus background p95; 0.79 is
        -- near the within-topic p75. Keep the resulting visual score bounded.
        select n.post_id,max(greatest(0,least(1,(.38-n.distance)/.17))
             * (1-coalesce((select greatest(0,least(1,(.38-(n.embedding operator(extensions.<=>) t.filter_embedding))/.17))
                from profile t where t.negative and extensions.vector_norm(t.filter_embedding)>0),0))) similarity
        from nearest n join feed.photo_uploads u on u.id=n.photo_id and u.state='attached' and u.sha256=n.source_sha
        group by n.post_id
    ), items as materialized (
        select p.id,p.author_id,p.version,p.created_at,s.similarity,
          coalesce(st.impressions,0) impressions,coalesce(st.likes,0) likes,coalesce(st.reposts,0) reposts,
          coalesce(reach.impressions,0) author_impressions,coalesce(reach.viewers,0) author_viewers,
          exists(select 1 from recsys.daily_exposures x where x.user_id=viewer and x.post_id=p.id
            and x.last_seen_at>statement_timestamp()-interval '24 hours') seen
        from scored s join feed.posts p on p.id=s.post_id
        left join recsys.post_statistics st on st.post_id=p.id
        left join recsys.author_statistics reach on reach.author_id=p.author_id
        where s.similarity>0 and (use_text or p.text='') and p.author_id<>viewer
          and private.vision_post_eligible(p) and private.feed_post_accessible(viewer,p)
          and not exists(select 1 from evidence e where e.post_id=p.id)
          and not exists(select 1 from recsys.hidden_authors h where h.user_id=viewer and h.author_id=p.author_id)
          and not exists(select 1 from recsys.semantic_suppressions h where h.user_id=viewer and h.post_id=p.id)
        order by s.similarity desc,p.id limit 32
    )
    -- Read the E5 vector of at most 32 selected candidates via the existing
    -- post/version/model key. Older callers only receive photo-only candidates.
    select jsonb_build_object('items',coalesce((
        select jsonb_agg(to_jsonb(i)||jsonb_build_object('vector',em.embedding::text) order by i.similarity desc,i.id)
        from items i left join recsys.post_embeddings em
          on em.post_id=i.id and em.post_version=i.version and em.model=text_model
    ),'[]'),
        'evidence',coalesce((select jsonb_agg(jsonb_build_object('post_id',e.post_id,'post_version',e.post_version) order by e.post_id) from evidence e),'[]'),
        'fence',coalesce((select jsonb_agg(jsonb_build_object('photo_id',v.photo_id,'sha',v.source_sha) order by v.photo_id)
            from recsys.vision_embeddings v
            join feed.photo_uploads u on u.id=v.photo_id and u.draft_id=v.post_id
              and u.state='attached' and u.sha256=v.source_sha
            where v.post_id in(select e.post_id from evidence e union select i.id from items i)),'[]'))
    into result;
    return result;
end $$;

revoke all on function recsys.load_vision_candidates(uuid,uuid,integer,boolean)
    from public, anon, authenticated, service_role, yap_feed_media_worker, yap_feed_vision_worker, yap_recommendation_worker;
grant execute on function recsys.load_vision_candidates(uuid,uuid,integer,boolean) to yap_recommendation_worker;

create or replace function recsys.load_vision_candidates(viewer uuid, requested_lease uuid, requested_epoch integer)
returns jsonb language sql security definer set search_path='' as $$
    select recsys.load_vision_candidates(viewer,requested_lease,requested_epoch,false);
$$;

create or replace function public.feed_recommendation_worker_operation(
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
        return recsys.load_vision_candidates(requested_viewer, requested_lease, requested_epoch,
            coalesce(requested_payload->'mixed' = 'true'::jsonb,false));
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

create or replace function recsys.publish_vision_recommendations(viewer uuid, requested_lease uuid, result jsonb)
returns boolean language plpgsql security definer set search_path='' as $$
declare
    accepted boolean;
    settings recsys.vision_settings%rowtype;
    mixed boolean:=coalesce(result->'vision_mixed' = 'true'::jsonb,false);
    fenced_posts uuid[];
begin
    if result is null or jsonb_typeof(result->'vision_fence') is distinct from 'array'
       or jsonb_array_length(result->'vision_fence') not between 1 and 168 then
        raise exception using errcode='22023',message='invalid_vision_fence';
    end if;
    select * into strict settings from recsys.vision_settings for share;
    if not private.vision_serves_viewer(viewer,settings.rollout_mode)
       or not exists (
           select 1 from recsys.refresh_jobs j where j.user_id=viewer and j.lease=requested_lease
               and j.vision_rollout_generation=settings.rollout_generation
       ) then
        raise exception using errcode='40001',message='vision_rollout_changed';
    end if;
    accepted:=recsys.publish_recommendations(viewer,requested_lease,result);
    if accepted then
        -- The surrounding transaction rolls back the base publisher when a
        -- derivative used by the profile or candidate pool has been replaced.
        perform u.id from jsonb_array_elements(result->'vision_fence') f
          join feed.photo_uploads u on u.id=(f->>'photo_id')::uuid order by u.id for share of u;
        select array_agg(distinct p.id) into fenced_posts
        from jsonb_array_elements(result->'vision_fence') f
        join feed.photo_uploads u on u.id=(f->>'photo_id')::uuid and u.state='attached' and u.sha256=f->>'sha'
        join feed.posts p on p.id=u.draft_id
        join recsys.vision_embeddings e on e.photo_id=u.id and e.post_id=p.id
            and e.source_sha=u.sha256 and e.space=settings.space
        where private.vision_post_eligible(p) and private.feed_post_accessible(viewer,p)
        having count(*)=jsonb_array_length(result->'vision_fence');
        if not found then
            raise exception using errcode='40001',message='vision_source_changed';
        end if;
        if exists(select 1 from jsonb_array_elements(result->'items') i
            left join feed.posts p on p.id=(i->>'post_id')::uuid
            where i->'sources' ? 'vision'
              and (p.id is null or not (p.id=any(fenced_posts))
                or (not mixed and p.text<>'')
                or p.version is distinct from (i->>'post_version')::integer
                or not private.recommendation_post_allowed(viewer,p))) then
            raise exception using errcode='40001',message='vision_candidate_changed';
        end if;
        update recsys.feed_snapshots s set policy_version=case when mixed then 'hybrid-v2-vision-siglip2-v2'
            else 'hybrid-v2-vision-siglip2-v1' end,vision_space=settings.space,
            vision_rollout_generation=settings.rollout_generation
        from recsys.user_states u where u.user_id=viewer and s.id=u.current_snapshot;
    end if;
    return accepted;
end $$;

create or replace function recsys.publish_topic_recommendations(viewer uuid, requested_lease uuid, result jsonb, visual boolean)
returns boolean language plpgsql security definer set search_path='' as $$
declare accepted boolean; choice recsys.user_topic_choices%rowtype; observed jsonb:=result->'topic_context';
begin
    if jsonb_typeof(observed) is distinct from 'object' or visual is null then
        raise exception using errcode='22023',message='missing_topic_context';
    end if;
    if visual then
        accepted:=recsys.publish_vision_recommendations(viewer,requested_lease,result);
    else
        accepted:=recsys.publish_recommendations(viewer,requested_lease,result);
    end if;
    if not accepted then return false; end if;
    -- The base publisher holds this user's state lock. Topic changes and reset
    -- take the same lock. Failure here rolls back its entire publication.
    select c.* into choice from recsys.user_topic_choices c
    join recsys.interest_catalogs catalog on catalog.version=c.catalog_version and catalog.active
    where c.user_id=viewer;
    if not found or choice.epoch is distinct from (result->>'epoch')::integer
       or choice.version is distinct from (observed->>'version')::bigint
       or choice.catalog_version is distinct from (observed->>'catalog_version')::integer
       or cardinality(choice.topics)=0 then
        raise exception using errcode='40001',message='topic_prior_changed';
    end if;
    update recsys.feed_snapshots s
    set policy_version=case
            when visual and result->'vision_mixed' = 'true'::jsonb then 'hybrid-v2-vision-topics-v2'
            when visual then 'hybrid-v2-vision-topics-v1'
            else 'hybrid-v2-topics-v1'
        end,
        topics_catalog_version=choice.catalog_version,topics_choice_version=choice.version
    from recsys.user_states u where u.user_id=viewer and s.id=u.current_snapshot;
    return true;
end $$;
