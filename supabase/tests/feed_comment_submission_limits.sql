begin;

do $$
declare
  v_owner uuid := gen_random_uuid();
  v_reader uuid := gen_random_uuid();
  v_other uuid := gen_random_uuid();
  v_posts uuid[] := array[gen_random_uuid(),gen_random_uuid()];
  v_root uuid := gen_random_uuid();
  v_id uuid;
  v_result jsonb;
begin
  if has_function_privilege('anon','public.create_feed_comment(uuid,uuid,text,uuid)','execute')
    or has_function_privilege('anon','public.get_feed_comment_context(uuid,uuid)','execute')
    or not has_function_privilege('authenticated','public.create_feed_comment(uuid,uuid,text,uuid)','execute')
    or not has_function_privilege('authenticated','public.get_feed_comment_context(uuid,uuid)','execute')
    or has_table_privilege('authenticated','feed.comments','insert,update,delete') then
    raise exception 'Unexpected comment submission privileges';
  end if;

  insert into auth.users(id,is_sso_user,is_anonymous,raw_user_meta_data)
    select id,false,false,'{}' from unnest(array[v_owner,v_reader,v_other]) as users(id);
  insert into feed.posts(id,author_id,text,audience,language,creation_request)
    select id,v_owner,'Comment quota fixture','public','en','[]' from unnest(v_posts) as posts(id);

  set local role authenticated;
  perform set_config('request.jwt.claim.sub',v_reader::text,true);
  for i in 1..30 loop
    v_id := case when i=1 then v_root else gen_random_uuid() end;
    v_result := public.create_feed_comment(
      v_id,v_posts[2-i%2],format('queued %s',i),case when i=3 then v_root end
    );
    if v_result->>'id' is distinct from v_id::text then
      raise exception 'A valid queued comment was not accepted';
    end if;
  end loop;

  begin
    perform public.create_feed_comment(gen_random_uuid(),v_posts[2],'over minute limit');
    raise exception 'A second post bypassed the account comment quota';
  exception when sqlstate '42901' then null;
  end;
  v_result := public.create_feed_comment(v_root,v_posts[1],'queued 1');
  if v_result->>'id' is distinct from v_root::text then
    raise exception 'Replaying a committed comment consumed the creation quota';
  end if;

  perform set_config('request.jwt.claim.sub',v_other::text,true);
  begin
    perform public.create_feed_comment(v_root,v_posts[1],'queued 1');
    raise exception 'Another account replayed a foreign comment';
  exception when unique_violation then
    if sqlerrm <> 'comment_id_conflict' then raise; end if;
  end;
  perform public.create_feed_comment(gen_random_uuid(),v_posts[2],'independent account');
  reset role;

  if (select count(*) from feed.comments where author_id=v_reader and post_id=any(v_posts))<>30
    or (select comment_count from feed.post_comment_totals where post_id=v_posts[1]) is distinct from 15
    or (select comment_count from feed.post_comment_totals where post_id=v_posts[2]) is distinct from 16
    or not exists (select from feed.comments where author_id=v_reader and reply_to_id=v_root) then
    raise exception 'Comment replay or reply changed the expected counts';
  end if;

  update private.feed_social_limits set window_started_at=statement_timestamp()-interval '2 minutes',
    requests=0, day_count=500
  where user_id=v_reader and operation='comment_create';
  set local role authenticated;
  perform set_config('request.jwt.claim.sub',v_reader::text,true);
  begin
    perform public.create_feed_comment(gen_random_uuid(),v_posts[1],'over daily limit');
    raise exception 'A new minute bypassed the daily comment quota';
  exception when sqlstate '42901' then null;
  end;
  for i in 1..60 loop
    v_result := public.get_feed_comment_context(v_posts[1],v_root);
    if v_result#>>'{root,id}' is distinct from v_root::text then
      raise exception 'Visible comment lost its context';
    end if;
  end loop;
  begin
    perform public.get_feed_comment_context(v_posts[1],v_root);
    raise exception 'Unbounded comment context reads';
  exception when sqlstate '42901' then null;
  end;
  reset role;

  update private.feed_social_limits
  set window_started_at=statement_timestamp(), requests=60
  where user_id=v_reader and operation='comment_create_request';
  set local role authenticated;
  begin
    perform public.create_feed_comment(v_root,v_posts[1],'queued 1');
    raise exception 'Replaying a comment bypassed the request quota';
  exception when sqlstate '42901' then null;
  end;
  reset role;
end $$;

rollback;
