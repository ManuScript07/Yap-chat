begin;

do $$
declare
  v_owner uuid := gen_random_uuid();
  v_peer uuid := gen_random_uuid();
  v_post uuid := gen_random_uuid();
  v_restricted_post uuid := gen_random_uuid();
  v_parent uuid := gen_random_uuid();
  v_comment uuid := gen_random_uuid();
  v_visible_comment uuid := gen_random_uuid();
  v_post_decision uuid := gen_random_uuid();
  v_photo uuid := gen_random_uuid();
  v_image_path text := v_owner::text || '/' || v_post::text || '/' || v_photo::text || '/image.jpg';
  v_thumbnail_path text := v_owner::text || '/' || v_post::text || '/' || v_photo::text || '/thumbnail.jpg';
  v_restricted_hide uuid := gen_random_uuid();
  v_restricted_removal uuid := gen_random_uuid();
  v_comment_decision uuid := gen_random_uuid();
  v_visible_decision uuid := gen_random_uuid();
  v_post_body text := E'first line\n' || repeat('x', 989);
  v_comment_body text := E'comment\n' || repeat('z', 192);
  v_format jsonb := '{"version":1,"spans":[{"start":0,"end":5,"style":"bold"}]}';
  v_group uuid;
  v_comment_group uuid;
  v_details jsonb;
  role_name text;
begin
  foreach role_name in array array['anon', 'service_role', 'yap_recommendation_worker',
      'yap_feed_media_worker', 'yap_feed_vision_worker', 'yap_recommendation_exporter', 'authenticated'] loop
    if has_table_privilege(role_name, 'feed.inbox_moderation_details', 'SELECT')
        or has_function_privilege(role_name, 'private.moderate_feed_content(uuid,text,uuid,text,boolean)', 'EXECUTE')
        or has_function_privilege(role_name, 'private.capture_moderation_preview_format()', 'EXECUTE')
        or (role_name <> 'authenticated' and (
          has_function_privilege(role_name, 'public.get_feed_inbox_moderation(uuid)', 'EXECUTE')
          or has_function_privilege(role_name, 'private.get_feed_inbox_moderation_impl(uuid)', 'EXECUTE')
          or has_function_privilege(role_name, 'public.claim_feed_moderation_thumbnail(uuid,uuid)', 'EXECUTE')
          or has_function_privilege(role_name, 'private.claim_feed_moderation_thumbnail_impl(uuid,uuid)', 'EXECUTE')
        )) then
      raise exception 'Unexpected moderation privilege for %', role_name;
    end if;
  end loop;

  insert into auth.users(id, is_sso_user, is_anonymous, raw_user_meta_data)
    values (v_owner, false, false, '{"name":"Moderation test author"}'),
           (v_peer, false, false, '{"name":"Moderation test peer"}');

  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  perform public.publish_feed_post(v_post, v_post_body, 'friends', 'en', '{}', null, v_format);
  perform public.publish_feed_post(v_restricted_post, 'Second formatted post', 'public', 'en', '{}', null, v_format);
  perform set_config('request.jwt.claim.sub', v_peer::text, true);
  perform public.publish_feed_post(v_parent, 'Independent parent fixture', 'public', 'en', '{}', null);
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  perform public.create_feed_comment(v_comment, v_parent, 'Private comment text', null);
  perform public.create_feed_comment(v_visible_comment, v_parent, v_comment_body, null);
  reset role;

  insert into feed.post_drafts(id, owner_id, published_at)
    values (v_post, v_owner, statement_timestamp()) on conflict do nothing;
  insert into feed.photo_uploads(id, draft_id, slot, position, declared_bytes, declared_mime,
    source_path, state, image_path, thumbnail_path, width, height, image_bytes, thumbnail_bytes, sha256)
    values (v_photo, v_post, 0, 0, 128, 'image/jpeg', v_image_path || '.source',
      'attached', v_image_path, v_thumbnail_path, 640, 480, 128, 128, repeat('a', 64));
  update feed.posts set photo_count = 1 where id = v_post;

  if not private.moderate_feed_content(v_post_decision, 'post', v_post)
      or not private.moderate_feed_content(v_post_decision, 'post', v_post)
      or not private.moderate_feed_content(v_comment_decision, 'comment', v_comment, 'rules_violation', false)
      or not private.moderate_feed_content(v_comment_decision, 'comment', v_comment)
      or not private.moderate_feed_content(v_visible_decision, 'comment', v_visible_comment, 'privacy')
      or not private.moderate_feed_content(v_restricted_hide, 'post', v_restricted_post, 'spam', true)
      or not private.remove_feed_content(v_restricted_removal, 'post', v_restricted_post, 'privacy', 'operator', false) then
    raise exception 'Moderation or replay failed';
  end if;
  begin
    perform private.moderate_feed_content(v_post_decision, 'post', v_post, 'rules_violation', false);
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
      or v_details->>'reason_code' is distinct from 'rules_violation' or v_details->>'excerpt' is distinct from v_post_body
      or v_details#>>'{author,id}' is distinct from v_owner::text or v_details->'formatting' is distinct from v_format
      or v_details->>'published_at' is null or v_details->>'decided_at' is null then
    raise exception 'Confirmed post details are incomplete';
  end if;
  if v_details->'review_photos' is distinct from jsonb_build_array(jsonb_build_object(
      'id', v_photo, 'thumbnail_path', v_thumbnail_path, 'width', 640, 'height', 480)) then
    raise exception 'Approved review must contain only the attached thumbnail metadata';
  end if;
  if public.claim_feed_moderation_thumbnail(v_post_decision, v_photo) is distinct from v_thumbnail_path
      or public.claim_feed_moderation_thumbnail(v_post_decision, gen_random_uuid()) is not null
      or public.claim_feed_moderation_thumbnail(v_restricted_hide, v_photo) is not null then
    raise exception 'Review access escaped the approved thumbnail path';
  end if;
  v_details := public.get_feed_inbox_moderation(v_comment_decision);
  if v_details->>'material_kind' is distinct from 'comment' or v_details->>'material_id' is distinct from v_comment::text
      or v_details ?| array['excerpt', 'formatting', 'post_id', 'actors', 'thumbnail'] then
    raise exception 'Comment details leaked protected content';
  end if;
  if public.get_feed_inbox_moderation(v_restricted_hide) ?| array['excerpt', 'formatting']
      or public.get_feed_inbox_moderation(v_restricted_removal) ?| array['excerpt', 'formatting'] then
    raise exception 'Restricted removal disclosed previously approved text or formatting';
  end if;
  v_details := public.get_feed_inbox_moderation(v_visible_decision);
  if v_details->>'material_id' is distinct from v_visible_comment::text
      or v_details->>'reason_code' is distinct from 'privacy'
      or v_details->>'excerpt' is distinct from v_comment_body then
    raise exception 'Author did not get the full approved comment';
  end if;
  if exists (
    select from jsonb_array_elements(public.get_feed_inbox()->'items') i
    where i->>'decision_id' = v_post_decision::text and i ?| array['excerpt', 'material_id', 'reason_code']
  ) then raise exception 'The main inbox loaded protected details'; end if;

  perform set_config('request.jwt.claim.sub', v_peer::text, true);
  if public.claim_feed_moderation_thumbnail(v_post_decision, v_photo) is not null
      or public.get_feed_inbox_moderation(v_post_decision) is not null
      or public.get_feed_inbox_moderation(v_comment_decision) is not null
      or public.get_feed_inbox_moderation(v_visible_decision) is not null
      or public.get_feed_inbox_moderation(gen_random_uuid()) is not null then
    raise exception 'A foreign or missing decision was disclosed';
  end if;
  reset role;

  update private.feed_social_limits set requests = 59
    where user_id = v_owner and operation = 'inbox_moderation_thumbnail';
  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  if public.claim_feed_moderation_thumbnail(v_post_decision, v_photo) is distinct from v_thumbnail_path then
    raise exception 'The final thumbnail request within the minute limit was rejected';
  end if;
  begin
    perform public.claim_feed_moderation_thumbnail(v_post_decision, v_photo);
    raise exception 'Minute thumbnail quota was bypassed';
  exception when sqlstate '42901' then null;
  end;
  if public.get_feed_inbox_moderation(v_post_decision) is null then
    raise exception 'Thumbnail quota improperly blocked text';
  end if;
  reset role;

  update private.feed_social_limits set requests = 0, day_count = 1000
    where user_id = v_owner and operation = 'inbox_moderation_thumbnail';
  set local role authenticated;
  begin
    perform public.claim_feed_moderation_thumbnail(v_post_decision, v_photo);
    raise exception 'Daily thumbnail quota was bypassed';
  exception when sqlstate '42901' then null;
  end;
  reset role;

  update private.feed_social_limits set requests = 30
    where user_id = v_owner and operation = 'inbox_read';
  set local role authenticated;
  begin
    perform public.get_feed_inbox_moderation(v_post_decision);
    raise exception 'Text quota was bypassed';
  exception when sqlstate '42901' then null;
  end;
  reset role;
  update private.feed_social_limits set requests = 0
    where user_id = v_owner and operation = 'inbox_read';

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
      or v_details->>'excerpt' is distinct from v_post_body
      or v_details->'formatting' is distinct from v_format then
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
