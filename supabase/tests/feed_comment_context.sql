begin;

insert into auth.users(id, is_sso_user, is_anonymous, raw_user_meta_data)
values ('7f000000-0000-4000-8000-000000000001', false, false, '{"name":"Thread reader"}'),
       ('7f000000-0000-4000-8000-000000000002', false, false, '{"name":"Root author"}'),
       ('7f000000-0000-4000-8000-000000000003', false, false, '{"name":"Reply author"}');

do $$
declare
  reader constant uuid := '7f000000-0000-4000-8000-000000000001';
  author constant uuid := '7f000000-0000-4000-8000-000000000002';
  peer constant uuid := '7f000000-0000-4000-8000-000000000003';
  post constant uuid := '7f000000-0000-4000-8000-000000000004';
  other_post constant uuid := '7f000000-0000-4000-8000-000000000005';
  restricted_post constant uuid := '7f000000-0000-4000-8000-000000000006';
  root constant uuid := '7f000000-0000-4000-8000-000000000007';
  reply constant uuid := '7f000000-0000-4000-8000-000000000008';
  earlier_reply constant uuid := '7f000000-0000-4000-8000-000000000009';
  restricted_comment constant uuid := '7f000000-0000-4000-8000-000000000010';
  data jsonb;
  role_name text;
  quota_reached boolean := false;
begin
  foreach role_name in array array['anon', 'service_role', 'yap_recommendation_worker',
    'yap_feed_media_worker', 'yap_feed_vision_worker', 'yap_recommendation_exporter']
  loop
    if has_function_privilege(role_name, 'public.get_feed_comment_context(uuid,uuid)', 'execute')
       or has_function_privilege(role_name, 'private.get_feed_comment_context_impl(uuid,uuid)', 'execute') then
      raise exception 'Unexpected comment context privilege for %', role_name;
    end if;
  end loop;

  set local role authenticated;
  perform set_config('request.jwt.claim.sub', author::text, true);
  perform public.publish_feed_post(post, 'Public discussion', 'public', 'en', '{}', null);
  perform public.publish_feed_post(other_post, 'Other discussion', 'public', 'en', '{}', null);
  perform public.publish_feed_post(restricted_post, 'Friends discussion', 'friends', 'en', '{}', null);
  perform public.create_feed_comment(root, post, 'Root body', null);
  perform public.create_feed_comment(earlier_reply, post, 'Unrelated reply body', root);
  perform public.create_feed_comment(restricted_comment, restricted_post, 'Private reply', null);
  perform set_config('request.jwt.claim.sub', peer::text, true);
  perform public.create_feed_comment(reply, post, 'Addressed reply', earlier_reply);

  perform set_config('request.jwt.claim.sub', reader::text, true);
  data := public.get_feed_comment_context(post, root);
  if data #>> '{root,id}' is distinct from root::text
     or data -> 'reply' is distinct from 'null'::jsonb
     or data -> 'root' ? 'reply_preview' then
    raise exception 'Unexpected root projection';
  end if;
  data := public.get_feed_comment_context(post, reply);
  if data #>> '{root,id}' is distinct from root::text
     or data #>> '{reply,id}' is distinct from reply::text
     or data #>> '{reply,root_id}' is distinct from root::text
     or data::text like '%Unrelated reply body%' then
    raise exception 'Unexpected context for a nested reply';
  end if;
  if public.get_feed_comment_context(other_post, reply) is not null
     or public.get_feed_comment_context(post, gen_random_uuid()) is not null then
    raise exception 'Missing and mismatched comments must have the same result';
  end if;
  if public.get_feed_comment_context(restricted_post, restricted_comment)
       is distinct from '{"post_unavailable":true}'::jsonb
     or public.get_feed_comment_context(gen_random_uuid(), reply)
       is distinct from '{"post_unavailable":true}'::jsonb then
    raise exception 'Restricted publication must not disclose its context';
  end if;

  reset role;
  if exists (select from feed.page_sessions where user_id = reader) then
    raise exception 'A point lookup must not create pagination sessions';
  end if;
  update feed.comments set deleted_at = statement_timestamp() where id = root;
  set local role authenticated;
  data := public.get_feed_comment_context(post, reply);
  if data #>> '{root,state}' is distinct from 'deleted'
     or data #>> '{root,text}' is not null or data #>> '{root,author}' is not null
     or data #>> '{reply,id}' is distinct from reply::text
     or public.get_feed_comment_context(post, root) is not null then
    raise exception 'Deleted root body must not be readable';
  end if;

  reset role;
  insert into public.user_blocks(blocker_user_id, blocked_user_id) values (peer, reader);
  set local role authenticated;
  if public.get_feed_comment_context(post, reply) is not null then
    raise exception 'Blocked reply was returned';
  end if;
  reset role;
  delete from public.user_blocks where blocker_user_id = peer and blocked_user_id = reader;
  insert into feed.reported_content_hides(user_id, target_type, target_id)
    values (reader, 'comment', reply);
  set local role authenticated;
  if public.get_feed_comment_context(post, reply) is not null then
    raise exception 'Personally hidden reply was returned';
  end if;

  for attempt in 1..61 loop
    begin
      perform public.get_feed_comment_context(post, gen_random_uuid());
    exception when sqlstate '42901' then
      quota_reached := true;
      exit;
    end;
  end loop;
  if not quota_reached then
    raise exception 'Missing comment lookups must consume the comment read quota';
  end if;
  reset role;
end;
$$;

rollback;
