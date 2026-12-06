begin;

do $$
declare
  v_owner uuid := gen_random_uuid();
  v_actor uuid := gen_random_uuid();
  v_rank_viewer uuid := gen_random_uuid();
  v_refresh_lease uuid := gen_random_uuid();
  v_post uuid := gen_random_uuid();
  v_reposted_post uuid := gen_random_uuid();
  v_comment uuid := gen_random_uuid();
  v_reply uuid := gen_random_uuid();
  v_repost uuid := gen_random_uuid();
  v_quote uuid := gen_random_uuid();
  v_delete_request uuid := gen_random_uuid();
  v_decision uuid := gen_random_uuid();
  v_value jsonb;
  v_delivery uuid;
  v_role text;
begin
  if exists (
    select from pg_class where oid in ('feed.post_comment_totals'::regclass, 'feed.post_repost_totals'::regclass)
      and not relrowsecurity
  ) then raise exception 'Post totals require RLS'; end if;

  foreach v_role in array array['anon','authenticated','service_role','yap_recommendation_worker',
    'yap_feed_media_worker','yap_feed_vision_worker','yap_recommendation_exporter']
  loop
    if has_table_privilege(v_role, 'feed.post_comment_totals', 'select,insert,update,delete')
       or has_table_privilege(v_role, 'feed.post_repost_totals', 'select,insert,update,delete')
       or has_function_privilege(v_role, 'private.ensure_feed_post_rank_stats(uuid)', 'execute')
       or has_function_privilege(v_role, 'private.change_feed_post_comment_total(uuid,boolean)', 'execute')
       or has_function_privilege(v_role, 'private.change_feed_post_repost_total(uuid,boolean)', 'execute')
       or has_function_privilege(v_role, 'private.capture_feed_post_comment_total()', 'execute')
       or has_function_privilege(v_role, 'private.feed_post_comment_totals_json(uuid)', 'execute') then
      raise exception 'Internal post totals exposed to %', v_role;
    end if;
  end loop;

  insert into auth.users(id,is_sso_user,is_anonymous,raw_user_meta_data)
  values (v_owner,false,false,'{}'), (v_actor,false,false,'{}'), (v_rank_viewer,false,false,'{}');

  set local role authenticated;
  perform set_config('request.jwt.claim.sub',v_owner::text,true);
  perform public.publish_feed_post(v_post,'Comment totals fixture','public','en','{}',null);
  perform public.publish_feed_post(v_reposted_post,'Repost totals fixture','public','en','{}',null);
  v_value := public.get_feed_post(v_post);
  if v_value->'comment_count' is distinct from '0'::jsonb
      or v_value->'comment_count_revision' is distinct from '0'::jsonb
      or v_value->'repost_count' is distinct from '0'::jsonb then
    raise exception 'Empty post lost the zero totals';
  end if;
  reset role;

  if exists(select from recsys.post_statistics where post_id in (v_post,v_reposted_post)) then
    raise exception 'A post without engagement was added to ranking statistics';
  end if;

  set local role authenticated;
  perform set_config('request.jwt.claim.sub',v_actor::text,true);
  for i in 1..2 loop
    v_value := public.create_feed_comment(v_comment,v_post,'A comment');
    if v_value->'post_comment_count' is distinct from '1'::jsonb
       or v_value->'post_comment_count_revision' is distinct from '1'::jsonb then
      raise exception 'First comment or its retry produced incorrect totals: %', v_value;
    end if;
  end loop;
  v_value := public.create_feed_comment(v_reply,v_post,'A reply',v_comment);
  if v_value->'post_comment_count' is distinct from '2'::jsonb
     or v_value->'post_comment_count_revision' is distinct from '2'::jsonb then
    raise exception 'A reply did not increment the same publication total';
  end if;
  perform public.edit_feed_comment(gen_random_uuid(),v_comment,1,'Edited comment');
  if public.get_feed_post(v_post)->'comment_count_revision' is distinct from '2'::jsonb then
    raise exception 'Editing comment text changed its count revision';
  end if;
  reset role;

  if not exists (select from recsys.post_statistics
    where post_id=v_post and likes=0 and impressions=0 and quality=(1::float8/20)) then
    raise exception 'A comment-only publication lost its ranking statistics';
  end if;
  if not private.moderate_feed_content(v_decision,'comment',v_comment) then
    raise exception 'Comment moderation fixture failed';
  end if;

  set local role authenticated;
  for i in 1..2 loop
    v_value := public.delete_feed_comment(v_delete_request,v_reply,1);
    if v_value->'post_comment_count' is distinct from '0'::jsonb
       or v_value->'post_comment_count_revision' is distinct from '4'::jsonb then
      raise exception 'Moderation, deletion or deletion replay corrupted the count: %', v_value;
    end if;
  end loop;
  reset role;

  -- Restore the moderated root using the existing database transition.
  update feed.comments set moderation_status='allowed' where id=v_comment;
  set local role authenticated;
  v_value := public.get_feed_post(v_post);
  if v_value->'comment_count' is distinct from '1'::jsonb
      or v_value->'comment_count_revision' is distinct from '5'::jsonb then
    raise exception 'Restoring a comment lost the previous revision';
  end if;
  v_delivery := (v_value->>'delivery_id')::uuid;
  perform public.apply_feed_action(gen_random_uuid(),v_delivery,'like',0);
  v_value := public.get_feed_post(v_post);
  if v_value->'like_count' is distinct from '1'::jsonb
      or v_value->'comment_count' is distinct from '1'::jsonb
      or v_value->'comment_count_revision' is distinct from '5'::jsonb then
    raise exception 'A post like changed the comment total';
  end if;

  perform public.create_feed_repost(v_repost,v_reposted_post);
  perform public.create_feed_repost(v_repost,v_reposted_post);
  perform public.create_feed_repost(v_quote,v_reposted_post,'Quote fixture','public','en');
  v_value := public.get_feed_post(v_quote)->'original';
  if v_value->'repost_count' is distinct from '2'::jsonb
      or v_value->'like_count' is distinct from '0'::jsonb
      or v_value->'comment_count_revision' is distinct from '0'::jsonb then
    raise exception 'The embedded post lost the independent totals';
  end if;
  perform public.delete_feed_repost(gen_random_uuid(),v_repost,1);
  if public.get_feed_post(v_reposted_post)->'repost_count' is distinct from '1'::jsonb then
    raise exception 'Deleting a repost did not preserve the quote';
  end if;
  reset role;

  if not exists (select from recsys.post_statistics
    where post_id=v_reposted_post and likes=0 and impressions=0 and quality=(1::float8/20)) then
    raise exception 'A repost-only publication lost its ranking statistics';
  end if;

  set local role authenticated;
  perform set_config('request.jwt.claim.sub',v_rank_viewer::text,true);
  v_delivery := (public.get_feed_post(v_post)->>'delivery_id')::uuid;
  perform public.apply_feed_action(gen_random_uuid(),v_delivery,'like',0);
  reset role;

  -- The worker reads both recommendation projections under a current lease.
  -- Local vectors use the same normalized direction so the second image is a candidate.
  insert into feed.post_drafts(id,owner_id,published_at)
    values (v_post,v_owner,statement_timestamp()),(v_reposted_post,v_owner,statement_timestamp())
    on conflict do nothing;
  insert into feed.photo_uploads(id,draft_id,slot,position,declared_bytes,declared_mime,
    source_path,state,image_path,thumbnail_path,width,height,image_bytes,thumbnail_bytes,sha256)
  select gen_random_uuid(), post_id, 0, 0, 128, 'image/jpeg', post_id::text || '/source.jpg',
    'attached', post_id::text || '/image.jpg', post_id::text || '/thumbnail.jpg', 640, 480, 128, 128,
    repeat(sha_char, 64)
  from (values (v_post, 'a'),(v_reposted_post, 'b')) as photos(post_id,sha_char);
  update feed.posts set photo_count=1, text=case when id=v_reposted_post then '' else text end
    where id in (v_post,v_reposted_post);
  update recsys.vision_settings set enabled=true,rollout_mode='all';
  insert into recsys.vision_embeddings(photo_id,post_id,source_sha,space,embedding)
    select u.id,u.draft_id,u.sha256,s.space,('[1,' || repeat('0,',766) || '0]')::extensions.vector(768)
    from feed.photo_uploads u cross join recsys.vision_settings s where u.draft_id in (v_post,v_reposted_post);
  update recsys.refresh_jobs set lease=v_refresh_lease, locked_until=clock_timestamp()+interval '1 minute',
    vision_rollout_generation=(select rollout_generation from recsys.vision_settings)
    where user_id=v_rank_viewer;

  if not has_function_privilege('yap_recommendation_worker',
      'recsys.load_refresh_candidates(uuid,uuid,integer,text,jsonb)', 'execute')
     or not has_function_privilege('yap_recommendation_worker',
      'recsys.load_vision_candidates(uuid,uuid,integer)', 'execute')
     or not has_function_privilege('yap_recommendation_worker',
      'recsys.load_vision_candidates(uuid,uuid,integer,boolean)', 'execute') then
    raise exception 'The worker lost access to a recommendation projection';
  end if;
  v_value := (
    select item from jsonb_array_elements(recsys.load_refresh_candidates(v_rank_viewer,v_refresh_lease,1,'test','[]')) as c(item)
    where item->>'id'=v_reposted_post::text
  );
  if v_value->'reposts' is distinct from '1'::jsonb or v_value->'likes' is distinct from '0'::jsonb
      or v_value->'impressions' is distinct from '0'::jsonb or not (v_value->'sources' ? 'popular') then
    raise exception 'Text candidate lost the current repost signal or changed its ranking inputs: %', v_value;
  end if;
  for v_iteration in 1..2 loop
    v_value := (
      select item from jsonb_array_elements(case when v_iteration=1
        then recsys.load_vision_candidates(v_rank_viewer,v_refresh_lease,1)->'items'
        else recsys.load_vision_candidates(v_rank_viewer,v_refresh_lease,1,true)->'items' end) as c(item)
      where item->>'id'=v_reposted_post::text
    );
    if v_value->'reposts' is distinct from '1'::jsonb then
      raise exception 'Image candidate lost the current repost signal: %', v_value;
    end if;
  end loop;
  if not private.moderate_feed_content(gen_random_uuid(),'post',v_quote) then
    raise exception 'Quote moderation fixture failed';
  end if;
  set local role authenticated;
  if public.get_feed_post(v_reposted_post)->'repost_count' is distinct from '0'::jsonb then
    raise exception 'A hidden quote is still in the repost total';
  end if;
  reset role;

  if exists(select from recsys.post_statistics where post_id in (v_post,v_reposted_post)
      and (comment_count <> 0 or comment_count_revision <> 0 or reposts <> 0)) then
    raise exception 'Current writes still update the shared legacy counters';
  end if;
  delete from feed.posts where id in (v_post,v_reposted_post);
  if exists(select from feed.post_comment_totals where post_id=v_post)
      or exists(select from feed.post_repost_totals where post_id=v_reposted_post) then
    raise exception 'Post deletion left isolated counter rows behind';
  end if;
end;
$$;

rollback;
