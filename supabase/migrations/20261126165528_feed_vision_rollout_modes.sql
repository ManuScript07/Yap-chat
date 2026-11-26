-- Keep existing deployments in their current mode until an operator switches it.
alter table recsys.vision_settings
    add column rollout_mode text not null default 'off',
    add column rollout_generation bigint not null default 1;
update recsys.vision_settings
set rollout_mode = case
    when not enabled then 'off'
    when exists (select 1 from recsys.vision_viewers) then 'pilot'
    else 'shadow'
end;
alter table recsys.vision_settings add constraint vision_rollout_mode_valid
    check (rollout_mode in ('off', 'shadow', 'pilot', 'all') and enabled = (rollout_mode <> 'off'));

alter table recsys.refresh_jobs add column vision_rollout_generation bigint;
alter table recsys.feed_snapshots add column vision_rollout_generation bigint;

create function private.vision_serves_viewer(viewer uuid, rollout_mode text)
returns boolean language sql stable set search_path = '' as $$
    select case rollout_mode
        when 'all' then true
        when 'pilot' then exists (select 1 from recsys.vision_viewers where user_id = viewer)
        else false
    end;
$$;

create function private.vision_snapshot_allowed(viewer uuid, snapshot_space text, snapshot_generation bigint)
returns boolean language sql stable set search_path = '' as $$
    select case when snapshot_space is null then true else exists (
        select 1 from recsys.vision_settings s
        where s.space = snapshot_space and s.rollout_generation = coalesce(snapshot_generation, 1)
          and private.vision_serves_viewer(viewer, s.rollout_mode)
    ) end;
$$;

revoke all on function private.vision_serves_viewer(uuid,text), private.vision_snapshot_allowed(uuid,text,bigint)
    from public, anon, authenticated, service_role, yap_feed_media_worker, yap_feed_vision_worker, yap_recommendation_worker;

create or replace function recsys.set_vision_rollout(requested_mode text, requested_viewers uuid[] default '{}'::uuid[])
returns jsonb language plpgsql security invoker set search_path = '' as $$
declare
    mode text := case when requested_mode = 'serve' then 'pilot' else requested_mode end;
    previous recsys.vision_settings%rowtype;
    old_viewers uuid[];
    new_viewers uuid[];
    changed uuid[];
    viewer record;
    new_revision bigint;
    generation bigint;
begin
    if mode is null or mode not in ('off', 'shadow', 'pilot', 'all')
       or requested_viewers is null or cardinality(requested_viewers) > 32
       or coalesce(array_ndims(requested_viewers), 1) <> 1 then
        raise exception using errcode = '22023', message = 'invalid_vision_rollout';
    end if;
    if array_position(requested_viewers, null::uuid) is not null
       or (mode = 'pilot') <> (cardinality(requested_viewers) > 0) then
        raise exception using errcode = '22023', message = 'invalid_vision_rollout';
    end if;
    select coalesce(array_agg(distinct id order by id), '{}'::uuid[]) into new_viewers
        from unnest(requested_viewers) as input(id);
    if cardinality(new_viewers) <> cardinality(requested_viewers) then
        raise exception using errcode = '22023', message = 'duplicate_vision_viewer';
    end if;

    select * into strict previous from recsys.vision_settings for update;
    generation := previous.rollout_generation;
    select coalesce(array_agg(user_id order by user_id), '{}'::uuid[]) into old_viewers
        from recsys.vision_viewers;
    select coalesce(array_agg(id order by id), '{}'::uuid[]) into changed from (
        select id from unnest(old_viewers) as old(id) where not (id = any(new_viewers))
        union
        select id from unnest(new_viewers) as added(id) where not (id = any(old_viewers))
    ) affected;

    if mode is distinct from previous.rollout_mode or old_viewers <> new_viewers then
        update recsys.vision_settings s set enabled = mode <> 'off', rollout_mode = mode,
            rollout_generation = s.rollout_generation + 1 returning s.rollout_generation into generation;
        if mode = 'off' then
            -- Claims and completions take a shared settings lock. Revoke the
            -- single live lease on pause and give its attempt back to the job.
            update recsys.vision_jobs set lease = null, locked_until = null, attempts = greatest(0, attempts - 1)
            where locked_until > clock_timestamp();
        end if;

        delete from recsys.vision_viewers where not (user_id = any(new_viewers));
        with free_slots as (
            select slots.slot, row_number() over (order by slots.slot) as position
            from generate_series(1, 32) as slots(slot)
            where not exists(select 1 from recsys.vision_viewers v where v.slot = slots.slot)
        ), additions as (
            select id, row_number() over (order by id) as position from unnest(new_viewers) as added(id)
            where not exists(select 1 from recsys.vision_viewers v where v.user_id = added.id)
        )
        insert into recsys.vision_viewers(slot, user_id)
            select slot, id from free_slots join additions using (position);

        -- Only explicitly named pilot members get an immediate rebuild. All
        -- other users pick up the new mode through ordinary preparation.
        for viewer in select user_id from recsys.user_states where user_id = any(changed) order by user_id for update loop
            update recsys.user_states
                set revision = revision + 1, current_snapshot = null, prepared_at = null, profile_complete = false
                where user_id = viewer.user_id returning revision into strict new_revision;
            perform private.queue_recommendation_refresh(viewer.user_id, new_revision, true);
            update recsys.refresh_jobs set lease = null, locked_until = null, claimed_at = null
                where user_id = viewer.user_id and lease is not null;
        end loop;
    end if;

    return jsonb_build_object('mode', requested_mode, 'viewers', cardinality(new_viewers),
        'changed_viewers', cardinality(changed), 'generation', generation);
end;
$$;

create or replace function recsys.claim_refresh_job(requested_lease uuid,requested_priority integer)
returns table(user_id uuid,lease uuid)language plpgsql security definer set search_path='' as $$
begin
    if requested_lease is null or(requested_priority is not null and requested_priority not in(0,1))then
        raise exception using errcode='22023',message='invalid_refresh_claim';end if;
    return query with candidate as(
        select j.user_id from recsys.refresh_jobs j join recsys.user_states s on s.user_id=j.user_id
        where j.available_at<=statement_timestamp()and j.attempts<8
          and(j.locked_until is null or j.locked_until<=statement_timestamp())
          and(requested_priority is null or j.priority=requested_priority)
          and s.active_until>statement_timestamp()
        order by j.priority,j.available_at,j.user_id for update of j skip locked limit 1
    )update recsys.refresh_jobs j set lease=requested_lease,claimed_at=statement_timestamp(),
        locked_until=statement_timestamp()+interval '60 seconds',attempts=j.attempts+1,
        vision_rollout_generation=(select rollout_generation from recsys.vision_settings)
        from candidate c where j.user_id=c.user_id returning j.user_id,j.lease;
end $$;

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
    base:=base || jsonb_build_object('vision_allowed',exists(
        select 1 from recsys.vision_settings s
        join recsys.refresh_jobs j on j.user_id=viewer and j.lease=requested_lease
            and j.vision_rollout_generation=s.rollout_generation
        where private.vision_serves_viewer(viewer,s.rollout_mode)
    ));
    if prior is null then return base; end if;
    return base || jsonb_build_object('topic_prior',prior);
end $$;

create or replace function recsys.load_vision_candidates(viewer uuid, requested_lease uuid, requested_epoch integer)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb;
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
    ), items as (
        select p.id,p.author_id,p.version,p.created_at,s.similarity,
          coalesce(st.impressions,0) impressions,coalesce(st.likes,0) likes,coalesce(st.reposts,0) reposts,
          coalesce(reach.impressions,0) author_impressions,coalesce(reach.viewers,0) author_viewers,
          exists(select 1 from recsys.daily_exposures x where x.user_id=viewer and x.post_id=p.id
            and x.last_seen_at>statement_timestamp()-interval '24 hours') seen
        from scored s join feed.posts p on p.id=s.post_id
        left join recsys.post_statistics st on st.post_id=p.id
        left join recsys.author_statistics reach on reach.author_id=p.author_id
        where s.similarity>0 and p.text='' and p.author_id<>viewer
          and private.vision_post_eligible(p) and private.feed_post_accessible(viewer,p)
          and not exists(select 1 from evidence e where e.post_id=p.id)
          and not exists(select 1 from recsys.hidden_authors h where h.user_id=viewer and h.author_id=p.author_id)
          and not exists(select 1 from recsys.semantic_suppressions h where h.user_id=viewer and h.post_id=p.id)
        order by s.similarity desc,p.id limit 32
    )
    select jsonb_build_object('items',coalesce((select jsonb_agg(to_jsonb(i) order by i.similarity desc,i.id) from items i),'[]'),
        'evidence',coalesce((select jsonb_agg(jsonb_build_object('post_id',e.post_id,'post_version',e.post_version) order by e.post_id) from evidence e),'[]'),
        'fence',coalesce((select jsonb_agg(jsonb_build_object('photo_id',v.photo_id,'sha',v.source_sha) order by v.photo_id)
            from recsys.vision_embeddings v
            where v.post_id in(select e.post_id from evidence e union select i.id from items i)),'[]'))
    into result;
    return result;
end $$;

create or replace function recsys.publish_vision_recommendations(viewer uuid, requested_lease uuid, result jsonb)
returns boolean language plpgsql security definer set search_path='' as $$
declare accepted boolean; settings recsys.vision_settings%rowtype;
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
        if exists(select 1 from jsonb_array_elements(result->'vision_fence') f
            left join feed.photo_uploads u on u.id=(f->>'photo_id')::uuid
            left join feed.posts p on p.id=u.draft_id
            left join recsys.vision_embeddings e on e.photo_id=u.id and e.source_sha=u.sha256
            where u.state is distinct from 'attached' or u.sha256 is distinct from f->>'sha'
              or e.photo_id is null or not coalesce(private.vision_post_eligible(p),false)
              or not coalesce(private.feed_post_accessible(viewer,p),false)) then
            raise exception using errcode='40001',message='vision_source_changed';
        end if;
        if exists(select 1 from jsonb_array_elements(result->'items') i
            left join feed.posts p on p.id=(i->>'post_id')::uuid
            where i->'sources' ? 'vision'
              and (p.id is null or p.text<>'' or p.version<>(i->>'post_version')::integer)) then
            raise exception using errcode='40001',message='vision_candidate_changed';
        end if;
        update recsys.feed_snapshots s set policy_version='hybrid-v2-vision-siglip2-v1',vision_space=settings.space,
            vision_rollout_generation=settings.rollout_generation
        from recsys.user_states u where u.user_id=viewer and s.id=u.current_snapshot;
    end if;
    return accepted;
end $$;

create or replace function recsys.claim_vision_photo(requested_lease uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare job recsys.vision_jobs%rowtype; result jsonb;
begin
    if requested_lease is null then raise exception using errcode='22023',message='invalid_vision_lease'; end if;
    perform 1 from recsys.vision_settings where enabled for share;
    if not found then return null; end if;
    -- Reap expired/exhausted jobs in a bounded batch, including idle/outage recovery.
    with stale as materialized(
        select j.photo_id from recsys.vision_jobs j
        where j.failed_at is null and j.attempts=6 and j.locked_until<=statement_timestamp()
        order by j.available_at,j.photo_id limit 32 for update skip locked
    )
    update recsys.vision_jobs j set failed_at=statement_timestamp(),lease=null,locked_until=null
    from stale where j.photo_id=stale.photo_id;
    if not pg_try_advisory_xact_lock(78563402065)
       or exists(select 1 from recsys.vision_jobs where locked_until>statement_timestamp())
    then return null; end if;
    select * into job from recsys.vision_jobs j
    where j.failed_at is null and j.attempts<6 and j.available_at<=statement_timestamp()
      and (j.lease is null or j.locked_until<=statement_timestamp())
    order by j.backfill,j.available_at,j.photo_id limit 1 for update skip locked;
    if not found then return null; end if;
    select jsonb_build_object('id',u.id,'sha256',u.sha256,'path',u.image_path,'bytes',u.image_bytes,
        'space',job.space,'lease',requested_lease,'queued_at',job.queued_at)
    into result from feed.photo_uploads u join feed.posts p on p.id=u.draft_id
    where u.id=job.photo_id and u.state='attached' and u.sha256=job.source_sha and private.vision_post_eligible(p);
    if result is null then
        delete from recsys.vision_jobs where photo_id=job.photo_id;
        return null;
    end if;
    update recsys.vision_jobs set lease=requested_lease,locked_until=statement_timestamp()+interval '45 seconds',
        attempts=attempts+1 where photo_id=job.photo_id;
    return result;
end $$;

create or replace function recsys.complete_vision_photo(photo uuid, requested_lease uuid, expected_sha text,
                                             expected_space text, value extensions.vector)
returns boolean language plpgsql security definer set search_path='' as $$
declare item feed.photo_uploads%rowtype; post feed.posts%rowtype; job recsys.vision_jobs%rowtype;
begin
    if expected_sha is null or expected_space is null or value is null or extensions.vector_dims(value)<>768
       or extensions.vector_norm(value) not between .999 and 1.001 then
        raise exception using errcode='22023',message='invalid_vision_result';
    end if;
    perform 1 from recsys.vision_settings where enabled and space=expected_space for share;
    if not found then return false; end if;
    select p.* into post from feed.posts p join feed.photo_uploads u on u.draft_id=p.id
      where u.id=photo for share of p;
    select * into item from feed.photo_uploads where id=photo for share;
    select * into job from recsys.vision_jobs where photo_id=photo and lease=requested_lease
      and locked_until>clock_timestamp() for update;
    if not found then return false; end if;
    if job.source_sha is distinct from expected_sha or job.space is distinct from expected_space then return false; end if;
    if item.state is distinct from 'attached' or item.sha256 is distinct from job.source_sha
        or not coalesce(private.vision_post_eligible(post),false) then
        delete from recsys.vision_jobs where photo_id=photo;
        return false;
    end if;
    insert into recsys.vision_embeddings(photo_id,post_id,source_sha,space,embedding)
    values(photo,post.id,job.source_sha,job.space,value)
    on conflict(photo_id) do update set source_sha=excluded.source_sha,space=excluded.space,
      embedding=excluded.embedding,indexed_at=statement_timestamp();
    delete from recsys.vision_jobs where photo_id=photo;
    return true;
end $$;

create or replace function private.get_for_you_feed_impl(requested_session uuid, after_position integer, requested_limit integer)
returns jsonb language plpgsql security definer set search_path='' as $$
declare s recsys.user_states%rowtype; snapshot recsys.feed_snapshots%rowtype; item record; delivery uuid; delivery_until timestamptz;
  items jsonb:='[]'::jsonb; has_more boolean:=false; next_position integer:=after_position; count_items integer:=0; refresh_status text; refresh_seed boolean:=false;
begin
  perform private.require_active_account();
  perform private.consume_feed_quota('recommendation_read');
  if requested_limit is null or requested_limit not between 1 and 30 or after_position is null
    or after_position not between -1 and 199 or (requested_session is null and after_position<>-1)then
    raise exception using errcode='22023',message='invalid_feed_cursor';
  end if;
  s:=private.lock_recommendation_user(auth.uid());
  if requested_session is not null then
    select * into snapshot from recsys.feed_snapshots where id=requested_session and user_id=auth.uid();
    if not found then raise exception using errcode='PT404',message='feed_session_not_found'; end if;
    if snapshot.epoch<>s.epoch then raise exception using errcode='PT409',message='feed_session_invalidated'; end if;
    if snapshot.expires_at<=statement_timestamp()then raise exception using errcode='PT410',message='feed_session_expired'; end if;
  else
    select * into snapshot from recsys.feed_snapshots where id=s.current_snapshot and user_id=auth.uid()
      and epoch=s.epoch and expires_at>statement_timestamp()
      and private.vision_snapshot_allowed(s.user_id,vision_space,vision_rollout_generation);
    if not found then
      refresh_seed:=s.current_snapshot is not null;
      s.current_snapshot:=private.create_recommendation_fallback(s);
      select * into snapshot from recsys.feed_snapshots where id=s.current_snapshot;
    end if;
  end if;
  if refresh_seed or s.prepared_at is null or s.prepared_at<statement_timestamp()-interval '30 seconds' or s.processed_revision<s.revision then
    perform private.queue_recommendation_refresh(auth.uid(),s.revision,true);
  end if;
  -- Filter first, then take limit+1: invisible/deleted/edited positions neither
  -- leak through an old session nor cause premature end-of-pagination.
  for item in select i.*,p as post from recsys.feed_snapshot_items i join feed.posts p on p.id=i.post_id
    where i.snapshot_id=snapshot.id and i.position>after_position and i.post_version=p.version
      and private.recommendation_post_allowed(auth.uid(),p)
    order by i.position limit requested_limit+1 loop
    if count_items=requested_limit then has_more:=true;exit;end if;
    select id,valid_until into delivery,delivery_until from recsys.deliveries where user_id=auth.uid() and snapshot_id=snapshot.id and position=item.position;
    if not found then
      insert into recsys.deliveries(user_id,post_id,post_version,epoch,surface,snapshot_id,position,model,embedding_model,features,features_at)
        values(auth.uid(),item.post_id,item.post_version,s.epoch,'for_you',snapshot.id,item.position,snapshot.model,snapshot.embedding_model,item.features,snapshot.features_at)
        returning id,valid_until into delivery,delivery_until;
    end if;
    items:=items||jsonb_build_array(jsonb_build_object('position',item.position,'delivery_id',delivery,'delivery_expires_at',delivery_until,
      'post',private.feed_post_json(item.post)||jsonb_build_object('action_version',
        coalesce((select version from recsys.post_action_versions where user_id=auth.uid()and post_id=item.post_id),0),
        'liked',exists(select 1 from feed.post_likes l
        where l.user_id=auth.uid() and l.post_id=item.post_id)), 'reasons',item.reasons));
    count_items:=count_items+1;next_position:=item.position;
  end loop;
  select case when attempts>=8 then 'failed' when attempts>0 and last_error is not null then 'retrying' else 'queued' end
    into refresh_status from recsys.refresh_jobs where user_id=auth.uid();
  return jsonb_build_object('session_id',snapshot.id,'items',items,'expires_at',snapshot.expires_at,'model',snapshot.model,'versions',jsonb_build_object('features',snapshot.feature_version,'policy',snapshot.policy_version,'embedding_space',snapshot.embedding_space),
    'contract_version',1,'has_more',has_more,
    'next_cursor',case when has_more then jsonb_build_object('session_id',snapshot.id,'after_position',next_position)else null end,
    'refresh',jsonb_build_object('status',coalesce(refresh_status,'fresh'),'revision',s.revision,'processed_revision',s.processed_revision,
      'prepared_at',s.prepared_at));
end $$;

create or replace function private.get_for_you_feed_v2_impl(requested_session uuid, requested_cursor uuid, requested_limit integer)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
    viewer uuid:=auth.uid(); now_at timestamptz:=statement_timestamp();
    state recsys.user_states; sc recsys.feed_scrolls; page recsys.feed_scroll_pages;
    request_token uuid:=coalesce(requested_cursor,requested_session);
    seed recsys.feed_snapshots; seed_item recsys.feed_snapshot_items;
    post feed.posts; receipt recsys.deliveries; receipt_id uuid;
    receipts uuid[]:='{}'; items jsonb:='[]'; visited integer:=0;
    seed_done boolean:=false; repeat_pending boolean:=false; reasons text[];
begin
    perform private.require_social_account();
    perform private.consume_feed_quota('recommendation_read');
    if requested_session is null or requested_limit is null or requested_limit not between 1 and 30 then
        raise exception using errcode='22023',message='invalid_feed_cursor';
    end if;
    state:=private.lock_recommendation_user(viewer);
    select * into sc from recsys.feed_scrolls where request_id=requested_session and user_id=viewer for update;
    if not found then
        if requested_cursor is not null then raise exception using errcode='PT404',message='feed_session_not_found'; end if;
        select s.id into seed.id from recsys.feed_snapshots s
          where s.id=state.current_snapshot and s.user_id=viewer and s.epoch=state.epoch and s.expires_at>now_at
            and private.vision_snapshot_allowed(viewer,s.vision_space,s.vision_rollout_generation);
        insert into recsys.feed_scrolls(request_id,user_id,epoch,seed_id,archive_at,next_token,expires_at)
          values(requested_session,viewer,state.epoch,seed.id,now_at,request_token,now_at+interval '20 minutes')
          returning * into sc;
        update recsys.feed_scrolls set expires_at=now_at where id in (
            select id from recsys.feed_scrolls where user_id=viewer and id<>sc.id and expires_at>now_at
            order by expires_at desc,id offset 3);
    elsif sc.epoch<>state.epoch then
        raise exception using errcode='PT409',message='feed_session_invalidated';
    elsif sc.expires_at<=now_at then
        raise exception using errcode='PT410',message='feed_session_expired';
    end if;

    if (requested_cursor is null or sc.seed_id is null)
       and (state.prepared_at is null or state.prepared_at<now_at-interval '30 seconds'
            or state.processed_revision<state.revision
            or (requested_cursor is null and sc.seed_id is null and state.current_snapshot is not null)) then
        perform private.queue_recommendation_refresh(viewer,state.revision,true);
    end if;

    select * into page from recsys.feed_scroll_pages q where q.scroll_id=sc.id and q.token=request_token;
    if found then
        if page.page_size<>requested_limit then raise exception using errcode='22023',message='feed_page_size_changed'; end if;
    else
        if sc.next_token is distinct from request_token then raise exception using errcode='22023',message='invalid_feed_cursor'; end if;
        if sc.seed_id is not null and sc.seed_after<199 then
            select * into seed from recsys.feed_snapshots where id=sc.seed_id;
            for seed_item in select i.* from recsys.feed_snapshot_items i
                where i.snapshot_id=sc.seed_id and i.position>sc.seed_after order by i.position
            loop
                if cardinality(receipts)>=requested_limit then exit; end if;
                sc.seed_after:=seed_item.position;
                select * into post from feed.posts where id=seed_item.post_id and version=seed_item.post_version;
                if not found or not private.recommendation_post_allowed(viewer,post) then continue; end if;
                receipt_id:=private.feed_scroll_issue(sc,post,seed_item,seed);
                receipts:=array_append(receipts,receipt_id);
                insert into recsys.feed_scroll_seen values(sc.id,post.id,sc.next_position);
                sc.next_position:=sc.next_position+1;
                sc.unique_count:=sc.unique_count+1;
            end loop;
            if cardinality(receipts)<requested_limit then sc.seed_after:=199; end if;
        end if;

        if cardinality(receipts)<requested_limit and not sc.archive_done then
            for post in select p.* from private.feed_archive_chunk(sc.archive_at,sc.archive_id) p
                order by p.created_at desc,p.id
            loop
                visited:=visited+1;
                if visited>128 or cardinality(receipts)>=requested_limit then exit; end if;
                sc.archive_at:=post.created_at;
                sc.archive_id:=post.id;
                if post.author_id=viewer or exists(select 1 from recsys.feed_scroll_seen
                        where scroll_id=sc.id and post_id=post.id)
                   or not private.recommendation_post_allowed(viewer,post) then continue; end if;
                receipt_id:=private.feed_scroll_issue(sc,post,null,null);
                receipts:=array_append(receipts,receipt_id);
                insert into recsys.feed_scroll_seen values(sc.id,post.id,sc.next_position);
                sc.next_position:=sc.next_position+1;
                sc.unique_count:=sc.unique_count+1;
            end loop;
            sc.archive_done:=visited<=128 and cardinality(receipts)<requested_limit;
        end if;

        if sc.archive_done and sc.unique_count between 2 and 9 then
            -- Keep the repeat portion separate and only allow it once. Recheck
            -- the actual small inventory, including posts revoked mid-scroll.
            if (select count(*) from recsys.feed_scroll_seen seen join feed.posts p on p.id=seen.post_id
                where seen.scroll_id=sc.id and private.recommendation_post_allowed(viewer,p))>=2 then
                if cardinality(receipts)>0 then
                    repeat_pending:=true;
                else
                    for post in select p.* from recsys.feed_scroll_seen seen join feed.posts p on p.id=seen.post_id
                      where seen.scroll_id=sc.id and seen.first_position<sc.next_position-1
                        and private.recommendation_post_allowed(viewer,p)
                      order by seen.first_position limit least(2,requested_limit)
                    loop
                        receipt_id:=private.feed_scroll_issue(sc,post,null,null);
                        receipts:=array_append(receipts,receipt_id);
                        sc.next_position:=sc.next_position+1;
                    end loop;
                end if;
            end if;
        end if;

        seed_done:=sc.seed_id is null or sc.seed_after=199;
        sc.next_token:=case when not seed_done or not sc.archive_done or repeat_pending
                            then extensions.gen_random_uuid() end;
        insert into recsys.feed_scroll_pages values(sc.id,request_token,requested_limit,receipts,sc.next_token)
          returning * into page;
    end if;

    sc.expires_at:=greatest(sc.expires_at,now_at+interval '20 minutes');
    update recsys.feed_scrolls set seed_after=sc.seed_after,archive_at=sc.archive_at,archive_id=sc.archive_id,
        archive_done=sc.archive_done,next_token=sc.next_token,next_position=sc.next_position,
        unique_count=sc.unique_count,expires_at=sc.expires_at
      where id=sc.id;
    for receipt in select d.* from unnest(page.receipts) with ordinality ids(id,ord)
        join recsys.deliveries d on d.id=ids.id and d.user_id=viewer order by ids.ord
    loop
        select * into post from feed.posts where id=receipt.post_id and version=receipt.post_version;
        if not found or not private.recommendation_post_allowed(viewer,post) then continue; end if;
        if receipt.valid_until<=now_at then
            update recsys.deliveries set valid_until=now_at+interval '20 minutes'
              where id=receipt.id returning valid_until into receipt.valid_until;
        end if;
        reasons:=array['archive'];
        if receipt.source_snapshot_id is not null then
            select i.reasons into reasons from recsys.feed_snapshot_items i
              where i.snapshot_id=receipt.source_snapshot_id and i.post_id=receipt.post_id;
        end if;
        items:=items||jsonb_build_array(jsonb_build_object(
            'position',receipt.position,'delivery_id',receipt.id,'delivery_expires_at',receipt.valid_until,
            'post',private.feed_post_json(post)||jsonb_build_object('action_version',
                coalesce((select version from recsys.post_action_versions where user_id=viewer and post_id=post.id),0),
                'liked',exists(select 1 from feed.post_likes where user_id=viewer and post_id=post.id)),
            'reasons',coalesce(reasons,'{}'::text[]),'model',receipt.model));
    end loop;
    return jsonb_build_object('contract_version',2,'session_id',sc.request_id,'expires_at',sc.expires_at,'items',items,
        'has_more',page.next_token is not null,'next_cursor',page.next_token,
        'status',case when page.next_token is null then 'exhausted'
                      when jsonb_array_length(items)=0 then 'continue' else 'page' end);
end $$;
