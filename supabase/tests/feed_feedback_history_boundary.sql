begin;

do $$declare table_name text;role_name text;begin
    foreach table_name in array array['recsys.feedback_facts','recsys.feedback_history_contract']loop
        if not(select relrowsecurity from pg_class where oid=table_name::regclass)then
            raise exception 'Feedback history missing RLS: %',table_name;end if;
        foreach role_name in array array['anon','authenticated','yap_recommendation_worker','yap_feed_media_worker']loop
            if has_table_privilege(role_name,table_name,'SELECT,INSERT,UPDATE,DELETE')then
                raise exception 'Feedback history exposed: % %',role_name,table_name;end if;
        end loop;
    end loop;
    if not exists(select 1 from recsys.feedback_history_contract where version=1 and retention_days=30
        and isfinite(started_at)and started_at<=statement_timestamp())then raise exception 'Missing feedback coverage boundary';end if;
end $$;

insert into auth.users(id,is_sso_user,is_anonymous,raw_user_meta_data)values
 ('68000000-0000-4000-8000-000000000001',false,false,'{"name":"Feedback boundary fixture"}'),
 ('68000000-0000-4000-8000-000000000002',false,false,'{"name":"Feedback boundary fixture"}');
insert into feed.posts(id,author_id,text,audience,language,creation_request)values
 ('68000000-0000-4000-8000-000000000003','68000000-0000-4000-8000-000000000001','Test content','public','en','[]');
insert into recsys.deliveries(id,user_id,post_id,post_version,epoch,surface,model,embedding_model,delivered_at)values
 ('68000000-0000-4000-8000-000000000004','68000000-0000-4000-8000-000000000002','68000000-0000-4000-8000-000000000003',1,1,'direct','synthetic-test','synthetic-test',statement_timestamp()-interval '10 seconds'),
 ('68000000-0000-4000-8000-000000000008','68000000-0000-4000-8000-000000000002','68000000-0000-4000-8000-000000000003',1,1,'direct','synthetic-test','synthetic-test',statement_timestamp()-interval '10 seconds'),
 ('68000000-0000-4000-8000-000000000009','68000000-0000-4000-8000-000000000001','68000000-0000-4000-8000-000000000003',1,1,'direct','synthetic-test','synthetic-test',statement_timestamp()-interval '10 seconds');

select set_config('request.jwt.claim.sub','68000000-0000-4000-8000-000000000002',true);
set local role authenticated;
select public.apply_feed_action('68000000-0000-4000-8000-000000000005','68000000-0000-4000-8000-000000000004','like',0);
select public.apply_feed_action('68000000-0000-4000-8000-000000000005','68000000-0000-4000-8000-000000000004','like',0);
select public.apply_feed_action('68000000-0000-4000-8000-000000000006','68000000-0000-4000-8000-000000000004','unlike',1);
reset role;
do $$begin
    if(select count(*)from recsys.feedback_facts where user_id='68000000-0000-4000-8000-000000000002')<>2 then
        raise exception 'Action retry duplicated a fact or invented attention';end if;
    if(select active from recsys.feedback_facts where request_id='68000000-0000-4000-8000-000000000006')is distinct from false then
        raise exception 'Unlike transition lost';end if;
    if exists(select 1 from recsys.feedback_facts where user_id='68000000-0000-4000-8000-000000000002'
        and(delivery_id is null or surface<>'direct'or state_version is null))then
        raise exception 'Authoritative action context missing';end if;
end $$;

set local role authenticated;
do $$
declare
  post constant text := '68000000-0000-4000-8000-000000000003';
  batch constant jsonb := '[
    {"event_id":"68000000-0000-4000-8000-000000000007","delivery_id":"68000000-0000-4000-8000-000000000004","kind":"impression","visible_ms":1000,"visible_fraction":0.75},
    {"event_id":"68000000-0000-4000-8000-000000000010","delivery_id":"68000000-0000-4000-8000-000000000004","kind":"open_post"},
    {"event_id":"68000000-0000-4000-8000-000000000011","delivery_id":"68000000-0000-4000-8000-000000000004","kind":"dwell","active_ms":1000}
  ]';
  result jsonb;
begin
  result := public.record_feed_events(batch);
  if result->'accepted' is distinct from '3'::jsonb
     or result->'view_counts'->post is distinct from '1'::jsonb then
    raise exception 'The qualified batch did not count the view or accept attention';
  end if;
  result := public.record_feed_events(batch);
  if result->'duplicates' is distinct from '3'::jsonb
     or result->'view_counts'->post is distinct from '1'::jsonb then
    raise exception 'An idempotent retry did not acknowledge the same view';
  end if;
  result := public.record_feed_events('[
    {"event_id":"68000000-0000-4000-8000-000000000012","delivery_id":"68000000-0000-4000-8000-000000000008","kind":"impression","visible_ms":1000,"visible_fraction":0.75}
  ]');
  if result->'view_counts'->post is distinct from '1'::jsonb then
    raise exception 'A new delivery counted the same account twice on the same UTC day';
  end if;
  perform set_config('request.jwt.claim.sub','68000000-0000-4000-8000-000000000001',true);
  result := public.record_feed_events('[
    {"event_id":"68000000-0000-4000-8000-000000000013","delivery_id":"68000000-0000-4000-8000-000000000009","kind":"impression","visible_ms":1000,"visible_fraction":0.75}
  ]');
  if result->'view_counts'->post is distinct from '1'::jsonb
     or public.get_feed_post(post::uuid)->'view_count' is distinct from '1'::jsonb then
    raise exception 'Viewing an owned post inflated the public counter';
  end if;
end $$;
reset role;
do $$begin
    if(select count(*)from recsys.feedback_facts where user_id='68000000-0000-4000-8000-000000000002'and kind='impression')<>2 then
        raise exception 'Confirmed impression missing or repeated';end if;
    if exists(select 1 from recsys.feedback_facts where post_id='68000000-0000-4000-8000-000000000003'
        and context::text like '%Test content%')then raise exception 'Raw content retained in feedback journal';end if;
end $$;

-- The existing BEFORE trigger changes version on a text-only UPDATE. A column
-- list containing only version/deleted_at would silently miss this transition.
select set_config('request.jwt.claim.sub','68000000-0000-4000-8000-000000000001',true);
set local role authenticated;
select public.edit_feed_post('68000000-0000-4000-8000-000000000003',1,'Changed text');
reset role;
do $$begin
    if not exists(select 1 from recsys.feedback_facts where post_id='68000000-0000-4000-8000-000000000003'
        and kind='content'and post_version=2 and active)then raise exception 'BEFORE-trigger content version not captured';end if;
end $$;

do $$
declare
  v_reader uuid := gen_random_uuid();
  v_author_one uuid := gen_random_uuid();
  v_author_two uuid := gen_random_uuid();
  v_posts uuid[] := array(select gen_random_uuid() from generate_series(1,6));
  v_deliveries uuid[] := array(select gen_random_uuid() from generate_series(1,8));
  v_batch jsonb;
  v_result jsonb;
  v_foreign jsonb;
begin
  insert into auth.users(id,is_sso_user,is_anonymous,raw_user_meta_data)
    select id,false,false,'{}' from unnest(array[v_reader,v_author_one,v_author_two]) as u(id);

  insert into feed.posts(id,author_id,text,audience,language,creation_request)
    select post,author,'Batched view fixture','public','en','[]'
    from unnest(v_posts,array[v_author_one,v_author_one,v_author_two,
      v_author_two,v_reader,v_author_one]) as p(post,author);

  insert into recsys.deliveries(id,user_id,post_id,post_version,epoch,surface,model,embedding_model,delivered_at)
    select id,case when i=7 then v_author_one else v_reader end,post,1,1,'direct',
      'synthetic-test','synthetic-test',statement_timestamp()-interval '10 seconds'
    from unnest(v_deliveries,v_posts[1:5] || array[v_posts[1],v_posts[2],v_posts[6]])
      with ordinality as d(id,post,i);

  if not private.moderate_feed_content(gen_random_uuid(),'post',v_posts[4],'spam',true) then
    raise exception 'Could not hide the test post after its delivery';
  end if;

  select jsonb_agg(jsonb_build_object('event_id',gen_random_uuid(),'delivery_id',v_deliveries[i],
    'kind','impression','visible_ms',1000,'visible_fraction',1) order by position)
  into v_batch
  from unnest(array[3,1,2,6,5,4]) with ordinality as events(i,position);
  v_foreign := jsonb_build_object('event_id',gen_random_uuid(),'delivery_id',v_deliveries[7],
    'kind','impression','visible_ms',1000,'visible_fraction',1);

  set local role authenticated;
  perform set_config('request.jwt.claim.sub',v_reader::text,true);
  begin
    perform public.record_feed_events(v_batch || v_foreign);
    raise exception 'Accepted a delivery owned by another reader';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_delivery' then raise; end if;
  end;
  reset role;

  if exists (select from recsys.daily_exposures where user_id=v_reader)
    or exists (select from recsys.telemetry_events where user_id=v_reader)
    or exists (select from recsys.post_statistics where post_id=any(v_posts) and impressions>0)
    or exists (select from recsys.author_viewers where viewer_id=v_reader) then
    raise exception 'An invalid batch partially committed its views';
  end if;

  set local role authenticated;
  v_result := public.record_feed_events(v_batch);
  if v_result->'accepted' is distinct from '5'::jsonb
    or v_result->'stale' is distinct from '1'::jsonb
    or v_result->'view_counts' is distinct from jsonb_build_object(
      v_posts[1],1,v_posts[2],1,v_posts[3],1,v_posts[5],0) then
    raise exception 'Unexpected totals for a mixed batch: %',v_result;
  end if;

  v_result := public.record_feed_events(v_batch);
  if v_result->'duplicates' is distinct from '5'::jsonb
    or v_result->'stale' is distinct from '1'::jsonb
    or v_result->'view_counts' is distinct from jsonb_build_object(
      v_posts[1],1,v_posts[2],1,v_posts[3],1,v_posts[5],0) then
    raise exception 'A mixed-batch retry changed its totals: %',v_result;
  end if;

  v_result := public.record_feed_events(jsonb_build_array(jsonb_build_object(
    'event_id',gen_random_uuid(),'delivery_id',v_deliveries[8],
    'kind','impression','visible_ms',1000,'visible_fraction',1)));
  if v_result->'view_counts'->v_posts[6]::text is distinct from '1'::jsonb then
    raise exception 'A later view of another post from the same author was lost: %',v_result;
  end if;
  reset role;

  if (select array[impressions,viewers] from recsys.author_statistics where author_id=v_author_one)
      is distinct from array[3,1]::bigint[]
    or (select array[impressions,viewers] from recsys.author_statistics where author_id=v_author_two)
      is distinct from array[1,1]::bigint[]
    or (select array[impressions,viewers] from recsys.author_statistics where author_id=v_reader)
      is distinct from array[0,0]::bigint[] then
    raise exception 'Author reach must count unique viewers and one view per post and day';
  end if;
end $$;

rollback;
