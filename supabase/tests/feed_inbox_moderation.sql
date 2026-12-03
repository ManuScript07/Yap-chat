begin;

do $$
declare
  v_owner uuid := gen_random_uuid();
  v_peer uuid := gen_random_uuid();
  v_post uuid := gen_random_uuid();
  v_parent uuid := gen_random_uuid();
  v_comment uuid := gen_random_uuid();
  v_post_decision uuid := gen_random_uuid();
  v_comment_decision uuid := gen_random_uuid();
  v_group uuid;
  v_comment_group uuid;
  v_details jsonb;
  role_name text;
begin
  foreach role_name in array array['anon', 'service_role', 'yap_recommendation_worker',
      'yap_feed_media_worker', 'yap_feed_vision_worker', 'yap_recommendation_exporter', 'authenticated'] loop
    if has_table_privilege(role_name, 'feed.inbox_moderation_details', 'SELECT')
        or has_function_privilege(role_name, 'private.moderate_feed_content(uuid,text,uuid,text,boolean)', 'EXECUTE')
        or (role_name <> 'authenticated' and (
          has_function_privilege(role_name, 'public.get_feed_inbox_moderation(uuid)', 'EXECUTE')
          or has_function_privilege(role_name, 'private.get_feed_inbox_moderation_impl(uuid)', 'EXECUTE')
        )) then
      raise exception 'Unexpected moderation privilege for %', role_name;
    end if;
  end loop;

  insert into auth.users(id, is_sso_user, is_anonymous, raw_user_meta_data)
    values (v_owner, false, false, '{"name":"Moderation test author"}'),
           (v_peer, false, false, '{"name":"Moderation test peer"}');

  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  perform public.publish_feed_post(v_post, 'Moderated post ' || repeat('x', 170), 'friends', 'en', '{}', null);
  perform set_config('request.jwt.claim.sub', v_peer::text, true);
  perform public.publish_feed_post(v_parent, 'Independent parent fixture', 'public', 'en', '{}', null);
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  perform public.create_feed_comment(v_comment, v_parent, 'Private comment text', null);
  reset role;

  begin
    perform private.moderate_feed_content(v_comment_decision, 'comment', v_comment, 'privacy', true);
    raise exception 'A privacy decision allowed a text preview';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_feed_moderation_decision' then raise; end if;
  end;
  if not private.moderate_feed_content(v_post_decision, 'post', v_post, 'spam', true)
      or not private.moderate_feed_content(v_post_decision, 'post', v_post, 'spam', true)
      or not private.moderate_feed_content(v_comment_decision, 'comment', v_comment, 'privacy', false) then
    raise exception 'Moderation or replay failed';
  end if;
  begin
    perform private.moderate_feed_content(v_post_decision, 'post', v_post, 'spam', false);
    raise exception 'A replay changed the excerpt policy';
  exception when invalid_parameter_value then
    if sqlerrm <> 'feed_moderation_decision_conflict' then raise; end if;
  end;

  select id into strict v_group from feed.inbox_groups where subject_id = v_post_decision;
  select id into strict v_comment_group from feed.inbox_groups where subject_id = v_comment_decision;
  if (select count(*) from feed.inbox_events where group_id = v_group) <> 1
      or not exists (select from feed.inbox_moderation_details where group_id = v_group) then
    raise exception 'A replay duplicated the notification or lost the snapshot';
  end if;

  set local role authenticated;
  v_details := public.get_feed_inbox_moderation(v_post_decision);
  if v_details->>'state' is distinct from 'hidden' or v_details->>'material_id' is distinct from v_post::text
      or v_details->>'reason_code' is distinct from 'spam' or char_length(v_details->>'excerpt') is distinct from 160
      or v_details->>'published_at' is null or v_details->>'decided_at' is null then
    raise exception 'Confirmed post details are incomplete';
  end if;
  v_details := public.get_feed_inbox_moderation(v_comment_decision);
  if v_details->>'material_kind' is distinct from 'comment' or v_details->>'material_id' is distinct from v_comment::text
      or v_details ?| array['excerpt', 'post_id', 'actors', 'thumbnail'] then
    raise exception 'Comment details leaked protected content';
  end if;
  if exists (
    select from jsonb_array_elements(public.get_feed_inbox()->'items') i
    where i->>'decision_id' = v_post_decision::text and i ?| array['excerpt', 'material_id', 'reason_code']
  ) then raise exception 'The main inbox loaded protected details'; end if;

  perform set_config('request.jwt.claim.sub', v_peer::text, true);
  if public.get_feed_inbox_moderation(v_post_decision) is not null
      or public.get_feed_inbox_moderation(v_comment_decision) is not null
      or public.get_feed_inbox_moderation(gen_random_uuid()) is not null then
    raise exception 'A foreign or missing decision was disclosed';
  end if;
  reset role;

  -- Older decisions have the original identifiers but no approved excerpt.
  delete from feed.inbox_moderation_details where group_id = v_comment_group;
  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  v_details := public.get_feed_inbox_moderation(v_comment_decision);
  if v_details->>'material_id' is distinct from v_comment::text
      or v_details->>'published_at' is null or v_details ? 'excerpt' then
    raise exception 'A legacy decision has the wrong fallback';
  end if;
  reset role;

  delete from feed.posts where id in (v_post, v_parent);
  set local role authenticated;
  v_details := public.get_feed_inbox_moderation(v_post_decision);
  if v_details->>'state' is distinct from 'removed' or v_details->>'published_at' is null
      or char_length(v_details->>'excerpt') is distinct from 160 then
    raise exception 'A hard delete made the approved snapshot unavailable';
  end if;
  reset role;

  update feed.inbox_groups set created_at = statement_timestamp() - interval '31 days' where id = v_group;
  update feed.inbox_events set created_at = statement_timestamp() - interval '31 days'
    where group_id = v_group;
  set local role authenticated;
  if public.get_feed_inbox_moderation(v_post_decision) is not null then
    raise exception 'An expired moderation decision was served';
  end if;
  reset role;
  perform private.prune_feed_inbox();
  if exists (select from feed.inbox_moderation_details where group_id = v_group) then
    raise exception 'Inbox cleanup left a protected snapshot behind';
  end if;
end;
$$;

rollback;
