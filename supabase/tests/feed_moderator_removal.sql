begin;

do $$
declare
  v_owner uuid := gen_random_uuid();
  v_peer uuid := gen_random_uuid();
  v_post uuid := gen_random_uuid();
  v_other_post uuid := gen_random_uuid();
  v_root uuid := gen_random_uuid();
  v_reply uuid := gen_random_uuid();
  v_leaf uuid := gen_random_uuid();
  v_hide uuid := gen_random_uuid();
  v_root_removal uuid := gen_random_uuid();
  v_reply_removal uuid := gen_random_uuid();
  v_post_removal uuid := gen_random_uuid();
  v_report uuid;
  v_result jsonb;
  v_role text;
begin
  foreach v_role in array array['anon', 'authenticated', 'service_role', 'yap_recommendation_worker',
      'yap_feed_media_worker', 'yap_feed_vision_worker', 'yap_recommendation_exporter'] loop
    if has_function_privilege(v_role, 'private.remove_feed_content(uuid,text,uuid,text,text,boolean,uuid)', 'EXECUTE')
        or has_function_privilege(v_role, 'private.apply_feed_moderation(uuid,text,uuid,text,boolean,boolean,text,uuid)', 'EXECUTE')
        or has_function_privilege(v_role, 'private.feed_reply_has_placeholder(uuid,uuid,uuid,timestamptz,text)', 'EXECUTE')
        or has_table_privilege(v_role, 'private.feed_moderation_removals', 'SELECT,INSERT,UPDATE,DELETE') then
      raise exception 'Unexpected moderation privilege for %', v_role;
    end if;
  end loop;

  insert into auth.users(id, is_sso_user, is_anonymous, raw_user_meta_data)
    values (v_owner, false, false, '{"name":"Removal author"}'),
           (v_peer, false, false, '{"name":"Removal reader"}');

  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  perform public.publish_feed_post(v_post, 'A post to remove', 'public', 'en', '{}', null);
  perform public.publish_feed_post(v_other_post, 'A post to keep', 'public', 'en', '{}', null);
  perform public.create_feed_comment(v_root, v_other_post, 'Root material', null);
  perform set_config('request.jwt.claim.sub', v_peer::text, true);
  perform public.create_feed_comment(v_reply, v_other_post, 'Intermediate material', v_root);
  perform public.create_feed_comment(v_leaf, v_other_post, 'Keep this reply', v_reply);
  perform public.submit_feed_content_report(gen_random_uuid(), 'post', v_post, 'other');
  begin
    perform private.remove_feed_content(v_post_removal, 'post', v_post, 'spam', 'operator');
    raise exception 'Authenticated user removed someone else''s post';
  exception when insufficient_privilege then null;
  end;
  reset role;

  select id into strict v_report from private.user_reports
    where reporter_user_id = v_peer and target_type = 'post' and content_id = v_post;

  begin
    perform private.remove_feed_content(v_root_removal, 'comment', v_root, 'spam', 'operator', true, v_report);
    raise exception 'Accepted a report about another material';
  exception when invalid_parameter_value then
    if sqlerrm <> 'feed_moderation_report_mismatch' then raise; end if;
  end;

  if not private.moderate_feed_content(v_hide, 'comment', v_reply, 'spam', true)
      or not private.remove_feed_content(v_root_removal, 'comment', v_root, 'harassment', 'operator')
      or not private.remove_feed_content(v_reply_removal, 'comment', v_reply, 'privacy', 'operator', false)
      or not private.remove_feed_content(v_post_removal, 'post', v_post, 'rules_violation', 'operator', true, v_report)
      or not private.remove_feed_content(v_post_removal, 'post', v_post, 'rules_violation', 'operator', true, v_report)
      or private.remove_feed_content(gen_random_uuid(), 'post', v_post, 'spam', 'operator') then
    raise exception 'Removal, escalation from hidden, or replay failed';
  end if;

  begin
    perform private.remove_feed_content(v_post_removal, 'post', v_post, 'spam', 'operator', true, v_report);
    raise exception 'A repeated decision changed the reason';
  exception when invalid_parameter_value then
    if sqlerrm <> 'feed_moderation_decision_conflict' then raise; end if;
  end;
  begin
    perform private.moderate_feed_content(v_post_removal, 'post', v_post, 'rules_violation', true);
    raise exception 'Reused a delete decision to hide content';
  exception when invalid_parameter_value then
    if sqlerrm <> 'feed_moderation_decision_conflict' then raise; end if;
  end;

  if (select count(*) from private.feed_moderation_removals
      where decision_id in (v_root_removal, v_reply_removal, v_post_removal)) <> 3
      or not exists (select from private.feed_moderation_removals
        where decision_id = v_post_removal and operator_name = 'operator' and report_id = v_report)
      or (select count(*) from feed.inbox_groups where subject_id = v_post_removal) <> 1
      or not exists (select from feed.posts where id = v_post and deleted_at is not null)
      or (select count(*) from feed.comments where id in (v_root, v_reply)
        and deleted_at is not null and text = '' and creation_request = '[]'::jsonb) <> 2
      or not exists (select from feed.comments where id = v_leaf and reply_to_id = v_reply and text = 'Keep this reply')
      or (select comment_count from feed.post_comment_totals where post_id = v_other_post) is distinct from 1 then
    raise exception 'Unexpected audit, thread, notice, or comment counters';
  end if;

  set local role authenticated;
  v_result := public.get_feed_comments(v_other_post);
  if v_result #>> '{items,0,has_more_replies}' is distinct from 'true'
      or v_result #>> '{items,0,reply_preview,id}' is distinct from v_leaf::text then
    raise exception 'A branch with a removed parent and one visible reply cannot expand';
  end if;
  v_result := public.get_feed_comment_replies(v_other_post, v_root);
  if not exists (select from jsonb_array_elements(v_result->'items') i
      where i->>'id' = v_reply::text and i->>'state' = 'deleted'
        and i->'keep_placeholder' = 'true'::jsonb and i->>'text' is null and i->>'author' is null)
      or not exists (select from jsonb_array_elements(v_result->'items') i where i->>'id' = v_leaf::text) then
    raise exception 'Reply list lost the removal placeholder or the surviving reply';
  end if;
  v_result := public.get_feed_comment_context(v_other_post, v_leaf);
  if v_result #>> '{root,state}' is distinct from 'deleted'
      or v_result #>> '{reply,id}' is distinct from v_leaf::text
      or v_result::text like '%Intermediate material%' then
    raise exception 'Reply to a removed node is unavailable or disclosed removed content';
  end if;
  begin
    perform public.create_feed_comment(gen_random_uuid(), v_other_post, 'New reply', v_reply);
    raise exception 'Added a new reply directly to a removed node';
  exception when sqlstate 'PT404' then null;
  end;
  if public.get_feed_inbox_moderation(v_post_removal) is not null then
    raise exception 'An unrelated account could read the decision';
  end if;
  v_result := public.get_feed_inbox_moderation(v_reply_removal);
  if v_result->>'state' is distinct from 'removed' or v_result ? 'excerpt'
      or public.get_feed_inbox_moderation(v_hide) ? 'excerpt' then
    raise exception 'A restricted removal disclosed its own or an earlier snapshot';
  end if;
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  v_result := public.get_feed_inbox_moderation(v_post_removal);
  if v_result->>'state' is distinct from 'removed' or v_result->>'excerpt' is distinct from 'A post to remove'
      or public.get_feed_post(v_post) is not null
      or public.get_feed_inbox_moderation(v_root_removal)->>'excerpt' is distinct from 'Root material' then
    raise exception 'Owner cannot see the approved snapshots or can open the removed post';
  end if;
  reset role;

  update feed.inbox_groups set created_at = statement_timestamp() - interval '30 days'
    where subject_id = v_post_removal;
  set local role authenticated;
  if public.get_feed_inbox_moderation(v_post_removal) is not null then
    raise exception 'An expired moderation snapshot was readable';
  end if;
  reset role;

  delete from feed.inbox_groups where subject_id = v_post_removal;
  if not private.remove_feed_content(v_post_removal, 'post', v_post, 'rules_violation', 'operator', true, v_report)
      or exists (select from feed.inbox_groups where subject_id = v_post_removal) then
    raise exception 'Replay after inbox retention recreated the notification';
  end if;
end;
$$;

rollback;
