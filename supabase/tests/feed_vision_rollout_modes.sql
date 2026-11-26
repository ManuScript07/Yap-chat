-- Run on isolated Supabase. Fixtures and rollout changes are rolled back.
begin;
set local statement_timeout = '20s';
set local lock_timeout = '3s';

do $test$
declare
    author uuid := gen_random_uuid();
    viewer uuid := gen_random_uuid();
    pilot_viewer uuid := gen_random_uuid();
    fixture_post uuid := gen_random_uuid();
    fixture_photo uuid := gen_random_uuid();
    unfenced_post uuid := gen_random_uuid();
    fixture_snapshot uuid := gen_random_uuid();
    session_id uuid := gen_random_uuid();
    new_session uuid := gen_random_uuid();
    old_refresh uuid := gen_random_uuid();
    new_refresh uuid := gen_random_uuid();
    photo_lease uuid := gen_random_uuid();
    new_photo_lease uuid := gen_random_uuid();
    claimed_viewer uuid;
    model_space text := (select space from recsys.vision_settings);
    text_model text := recsys.pipeline_contract()->>'embedding_model';
    contract jsonb := recsys.personalization_contract();
    settings jsonb;
    generation bigint;
    page jsonb;
    mixed_result jsonb;
begin
    if exists (
        select 1 from pg_roles where rolname in ('anon', 'authenticated', 'service_role',
            'yap_recommendation_worker', 'yap_feed_vision_worker', 'yap_feed_media_worker')
        and (has_function_privilege(rolname, 'recsys.set_vision_rollout(text,uuid[])', 'EXECUTE')
          or has_table_privilege(rolname, 'recsys.vision_settings', 'UPDATE'))
    ) then raise exception 'Rollout operator authority is exposed'; end if;

    insert into auth.users(id,is_sso_user,is_anonymous) values
        (author,false,false), (viewer,false,false), (pilot_viewer,false,false);
    insert into recsys.user_states(user_id) values (viewer), (pilot_viewer) on conflict do nothing;
    perform recsys.set_vision_rollout('pilot', array[pilot_viewer]);
    if not private.vision_serves_viewer(pilot_viewer, 'pilot') or private.vision_serves_viewer(viewer, 'pilot') then
        raise exception 'Pilot membership did not constrain serving';
    end if;
    begin
        perform recsys.set_vision_rollout('all', array[pilot_viewer]);
        raise exception 'An all-users mode unexpectedly accepted a viewer list';
    exception when invalid_parameter_value then null;
    end;

    settings := recsys.set_vision_rollout('all');
    generation := (settings->>'generation')::bigint;
    if (recsys.set_vision_rollout('all')->>'generation')::bigint <> generation
       or exists(select 1 from recsys.vision_viewers)
       or exists(select 1 from recsys.refresh_jobs j where j.user_id = viewer) then
        raise exception 'Global activation changed on retry or queued a non-pilot user';
    end if;
    insert into recsys.refresh_jobs(user_id,target_revision,priority,available_at)
    values (viewer,1,0,'-infinity');
    select job.user_id into claimed_viewer from recsys.claim_refresh_job(old_refresh,0) job;
    if claimed_viewer is distinct from viewer
       or recsys.load_refresh_profile(viewer,old_refresh,text_model)->>'vision_allowed' is distinct from 'true'
       or recsys.load_vision_candidates(viewer,old_refresh,1) is null then
        raise exception 'A valid claim for a viewer outside the pilot could not use the global mode';
    end if;

    insert into feed.posts(id,author_id,text,audience,language,creation_request,photo_count,created_at)
    values (fixture_post,author,'','public','en','[]',1,statement_timestamp() - interval '1 second');
    insert into feed.post_drafts(id,owner_id,published_at) values (fixture_post,author,statement_timestamp());
    insert into feed.photo_uploads(id,draft_id,slot,position,declared_bytes,declared_mime,source_path,
        state,image_path,thumbnail_path,width,height,image_bytes,thumbnail_bytes,sha256)
    values (fixture_photo,fixture_post,0,0,256,'image/jpeg',fixture_photo||'/source',
        'ready',fixture_photo||'/image.jpg',fixture_photo||'/thumbnail.jpg',100,100,256,128,repeat('a',64));
    insert into storage.objects(bucket_id,name) values ('feed-media',fixture_photo||'/image.jpg');
    update feed.photo_uploads set state = 'attached' where id = fixture_photo;
    if recsys.claim_vision_photo(photo_lease)->>'id' is distinct from fixture_photo::text then
        raise exception 'Enabled processing did not claim the fixture photo';
    end if;

    insert into recsys.feed_snapshots(id,user_id,epoch,revision,model,embedding_model,vision_space,vision_rollout_generation)
    values (fixture_snapshot,viewer,1,1,'visual-test',text_model,model_space,generation);
    insert into recsys.feed_snapshot_items(snapshot_id, position, post_id, post_version, reasons, sources)
    values (fixture_snapshot,0,fixture_post,1,array['similar_photos'],array['vision']);
    update recsys.user_states s set current_snapshot = fixture_snapshot, prepared_at = statement_timestamp(), processed_revision = 1
    where s.user_id = viewer;
    perform set_config('request.jwt.claim.sub', viewer::text, true);
    set local role authenticated;
    page := public.get_for_you_feed_v2(session_id,null,1);
    reset role;
    if page#>>'{items,0,model}' is distinct from 'visual-test' then
        raise exception 'A new session could not use the valid visual snapshot';
    end if;

    perform recsys.set_vision_rollout('off');
    if recsys.claim_vision_photo(gen_random_uuid()) is not null
       or exists(select 1 from recsys.vision_jobs j where j.photo_id = fixture_photo and j.attempts <> 0)
       or private.vision_storage_readable(fixture_photo||'/image.jpg')
       or recsys.load_vision_candidates(viewer,old_refresh,1) is not null then
        raise exception 'Off did not pause work and release the live photo attempt';
    end if;
    set local role authenticated;
    page := public.get_for_you_feed_v2(session_id,null,1);
    if page#>>'{items,0,model}' is distinct from 'visual-test' then
        raise exception 'Off invalidated an existing cursor';
    end if;
    page := public.get_for_you_feed_v2(new_session,null,1);
    if page#>>'{items,0,model}' is distinct from 'archive-v2' then
        raise exception 'Off returned an old visual snapshot to a fresh session';
    end if;
    reset role;

    perform recsys.set_vision_rollout('all');
    if recsys.load_vision_candidates(viewer,old_refresh,1) is not null
       or recsys.complete_vision_photo(fixture_photo,photo_lease,repeat('a',64),model_space,
           array_prepend(1,array_fill(0,array[767]))::extensions.vector) then
        raise exception 'A previous activation recovered authority after a quick toggle';
    end if;
    begin
        perform recsys.publish_vision_recommendations(viewer,old_refresh,'{"vision_fence":[{}]}');
        raise exception 'A previous refresh lease could publish visual results';
    exception when serialization_failure then null;
    end;
    update recsys.refresh_jobs j set lease = null, locked_until = null, available_at = '-infinity' where j.user_id = viewer;
    select job.user_id into claimed_viewer from recsys.claim_refresh_job(new_refresh,0) job;
    if claimed_viewer is distinct from viewer
       or recsys.load_vision_candidates(viewer,new_refresh,1) is null
       or recsys.claim_vision_photo(new_photo_lease)->>'id' is distinct from fixture_photo::text then
        raise exception 'New work could not resume after re-enabling the model';
    end if;
    if not recsys.complete_vision_photo(fixture_photo,new_photo_lease,repeat('a',64),model_space,
        array_prepend(1,array_fill(0,array[767]))::extensions.vector) then
        raise exception 'The resumed photo job could not complete';
    end if;
    update feed.posts set text = 'Caption with a photo', version = 2 where id = fixture_post;
    insert into feed.posts(id,author_id,text,audience,language,creation_request,version)
    values (unfenced_post,author,'Unfenced caption','public','en','[]',2);
    mixed_result := jsonb_build_object(
        'epoch',1,'revision',1,'at',statement_timestamp(),'needs_embeddings',false,
        'feature_version',contract->>'feature_version','policy_version',contract->>'policy_version',
        'embedding_space',contract->>'embedding_space','profile','[]'::jsonb,'evidence','[]'::jsonb,
        'vision_mixed',true,
        'vision_fence',jsonb_build_array(jsonb_build_object('photo_id',fixture_photo,'sha',repeat('a',64))),
        'items',jsonb_build_array(jsonb_build_object('post_id',fixture_post,'post_version',2,'score',0.5,
            'features','[]'::jsonb,'reasons',array['similar_photos'],'sources',array['vision']))
    );
    begin
        perform recsys.publish_vision_recommendations(viewer,new_refresh,mixed_result - 'vision_mixed');
        raise exception 'Legacy visual publication accepted a post with text';
    exception when serialization_failure then
        if sqlerrm <> 'vision_candidate_changed' then raise; end if;
    end;
    begin
        perform recsys.publish_vision_recommendations(viewer,new_refresh,
            jsonb_set(mixed_result, '{items,0,post_id}', to_jsonb(unfenced_post)));
        raise exception 'A mixed candidate could use another post to prove its photo source';
    exception when serialization_failure then
        if sqlerrm <> 'vision_candidate_changed' then raise; end if;
    end;
    begin
        perform recsys.publish_vision_recommendations(viewer,new_refresh,
            jsonb_set(mixed_result, '{items,0,post_version}', '1'::jsonb));
        raise exception 'Publication accepted a stale caption version';
    exception when serialization_failure then
        if sqlerrm <> 'vision_candidate_changed' then raise; end if;
    end;
    update feed.posts set audience = 'friends' where id = fixture_post;
    begin
        perform recsys.publish_vision_recommendations(viewer,new_refresh,mixed_result);
        raise exception 'Publication accepted a source that became friends-only';
    exception when serialization_failure then
        if sqlerrm <> 'vision_source_changed' then raise; end if;
    end;
    update feed.posts set audience = 'public' where id = fixture_post;
    if not recsys.publish_vision_recommendations(viewer,new_refresh,mixed_result) then
        raise exception 'Global mode could not publish a visual result for a non-pilot viewer';
    end if;
    set local role authenticated;
    page := public.get_for_you_feed_v2(gen_random_uuid(),null,1);
    reset role;
    if page#>>'{items,0,post,id}' is distinct from fixture_post::text
       or page#>>'{items,0,reasons,0}' is distinct from 'similar_photos' then
        raise exception 'The global visual result was missing from the current client API';
    end if;
end;
$test$;

rollback;
