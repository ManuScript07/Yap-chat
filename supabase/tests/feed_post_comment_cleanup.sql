begin;

create function pg_temp.block_test_cleanup() returns trigger language plpgsql as $$
begin
  if old.id::text = current_setting('test.feed_cleanup_blocked_comment', true) then
    raise exception using errcode = '55P03', message = 'simulated concurrent write';
  end if;
  return old;
end;
$$;

create trigger feed_test_cleanup_contention before delete on feed.comments
for each row execute function pg_temp.block_test_cleanup();

do $$
declare
  v_owner uuid := gen_random_uuid();
  v_peer uuid := gen_random_uuid();
  v_post uuid := gen_random_uuid();
  v_moderated uuid := gen_random_uuid();
  v_hidden uuid := gen_random_uuid();
  v_old uuid := gen_random_uuid();
  v_empty uuid := gen_random_uuid();
  v_removed_root uuid := gen_random_uuid();
  v_root uuid := gen_random_uuid();
  v_hidden_root uuid := gen_random_uuid();
  v_old_root uuid := gen_random_uuid();
  v_child uuid;
  v_parent uuid;
  v_attempts integer;
  v_removed integer;
  v_role text;
begin
  if to_regclass('cron.job') is not null then
    if not exists (
      select from cron.job where jobname = 'cleanup-deleted-feed-post-comments' and active
        and command = 'select private.run_feed_post_comment_cleanup()'
    ) then
      raise exception 'Deleted post comment cleanup is not scheduled';
    end if;
  end if;

  foreach v_role in array array['anon', 'authenticated', 'service_role', 'yap_recommendation_worker',
    'yap_feed_media_worker', 'yap_feed_vision_worker', 'yap_recommendation_exporter'] loop
    if has_function_privilege(v_role, 'private.run_feed_post_comment_cleanup(integer,integer)', 'EXECUTE')
        or has_function_privilege(v_role, 'private.backfill_feed_post_comment_cleanup()', 'EXECUTE')
        or has_table_privilege(v_role, 'private.feed_post_comment_cleanup_jobs', 'SELECT,INSERT,UPDATE,DELETE') then
      raise exception 'Unexpected comment cleanup privilege for %', v_role;
    end if;
  end loop;

  insert into auth.users(id, is_sso_user, is_anonymous, raw_user_meta_data)
    values (v_owner, false, false, '{"name":"Cleanup owner"}'),
           (v_peer, false, false, '{"name":"Cleanup reader"}');

  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  perform public.publish_feed_post(v_post, 'User deletes this', 'public', 'en', '{}', null);
  perform public.publish_feed_post(v_moderated, 'Moderator deletes this', 'public', 'en', '{}', null);
  perform public.publish_feed_post(v_hidden, 'Moderator hides this', 'public', 'en', '{}', null);
  perform public.publish_feed_post(v_old, 'Deleted before the migration', 'public', 'en', '{}', null);
  perform public.publish_feed_post(v_empty, 'No comments on this', 'public', 'en', '{}', null);
  perform public.create_feed_comment(v_root, v_post, 'deep root', null);
  perform public.create_feed_comment(v_removed_root, v_moderated, 'moderated post comment', null);
  perform public.create_feed_comment(v_hidden_root, v_hidden, 'hidden post comment', null);
  perform public.create_feed_comment(v_old_root, v_old, 'legacy comment', null);
  reset role;

  -- Preserve normal feedback triggers while constructing a deep thread.
  v_parent := v_root;
  for depth in 1..11 loop
    v_child := gen_random_uuid();
    insert into feed.comments(id, post_id, root_id, reply_to_id, author_id, text, post_version, creation_request)
      values (v_child, v_post, v_root, v_parent, v_peer, 'deep reply', 1, '[]');
    v_parent := v_child;
  end loop;
  insert into feed.comment_likes(user_id, comment_id, comment_version, post_version, epoch)
    values (v_peer, v_root, 1, 1, 1);

  set local role authenticated;
  perform public.delete_feed_post(v_post);
  perform public.delete_feed_post(v_post);
  perform public.delete_feed_post(v_empty);
  begin
    perform public.get_feed_comments(v_post);
    raise exception 'Deleted post comments were still readable';
  exception when sqlstate 'PT404' then null;
  end;
  begin
    perform public.create_feed_comment(gen_random_uuid(), v_post, 'Too late', null);
    raise exception 'Reply to a deleted post was accepted';
  exception when sqlstate 'PT404' then null;
  end;
  reset role;

  if not private.remove_feed_content(gen_random_uuid(), 'post', v_moderated, 'spam', 'operator')
      or not private.moderate_feed_content(gen_random_uuid(), 'post', v_hidden) then
    raise exception 'Moderation fixtures were not applied';
  end if;
  update feed.posts set deleted_at = statement_timestamp() where id = v_old;
  delete from private.feed_post_comment_cleanup_jobs where post_id = v_old;
  insert into private.feed_post_comment_cleanup_backfill (singleton, after_post_id) values (true, (
    select id from feed.posts where id < v_old order by id desc limit 1
  )) on conflict (singleton) do update set after_post_id = excluded.after_post_id;
  perform private.backfill_feed_post_comment_cleanup();

  if (select count(*) from private.feed_post_comment_cleanup_jobs where post_id in (v_post, v_moderated, v_old)) <> 3
      or exists (select from private.feed_post_comment_cleanup_jobs where post_id in (v_hidden, v_empty))
      or (select count(*) from feed.comments where post_id = v_post) <> 12 then
    raise exception 'Queue insertion, deduplication, or legacy scan failed';
  end if;

  update private.feed_post_comment_cleanup_jobs set available_at = statement_timestamp() - interval '2 seconds'
    where post_id = v_post;
  v_removed := private.run_feed_post_comment_cleanup(1, 3);
  if v_removed <> 3 or (select count(*) from feed.comments where post_id = v_post) <> 9 then
    raise exception 'A bounded batch removed % comments, expected three. SQLSTATE: %', v_removed,
      (select last_error from private.feed_post_comment_cleanup_jobs where post_id = v_post);
  end if;

  -- The worker must recheck the deletion marker before acting on queued work.
  insert into private.feed_post_comment_cleanup_jobs(post_id) values (v_hidden);

  perform set_config('test.feed_cleanup_blocked_comment', v_removed_root::text, true);
  update private.feed_post_comment_cleanup_jobs set available_at = statement_timestamp() - interval '3 seconds'
    where post_id = v_moderated;
  perform private.run_feed_post_comment_cleanup(8, 3);
  select failures into strict v_attempts from private.feed_post_comment_cleanup_jobs
    where post_id = v_moderated and last_error = '55P03' and available_at > clock_timestamp();
  if v_attempts <> 1 or not exists (select from feed.comments where id = v_removed_root)
      or exists (select from feed.comments where id = v_old_root) then
    raise exception 'A failed job was lost or blocked another post';
  end if;

  perform set_config('test.feed_cleanup_blocked_comment', '', true);
  update private.feed_post_comment_cleanup_jobs set available_at = clock_timestamp()
    where post_id = v_moderated;
  for pass in 1..6 loop
    perform private.run_feed_post_comment_cleanup(8, 3);
  end loop;
  set constraints all immediate;

  if exists (select from feed.comments where post_id in (v_post, v_moderated, v_old))
      or exists (select from private.feed_post_comment_cleanup_jobs where post_id in (v_post, v_moderated, v_old))
      or exists (select from private.feed_post_comment_cleanup_jobs where post_id = v_hidden)
      or exists (select from feed.comment_likes where comment_id = v_root)
      or exists (select from recsys.social_feedback where post_id = v_post
        and kind in ('comment', 'comment_like'))
      or (select comment_count from feed.post_comment_totals where post_id = v_post) is distinct from 0
      or not exists (select from feed.comments where id = v_hidden_root)
      or not exists (select from feed.posts where id = v_post and deleted_at is not null) then
    raise exception 'Cleanup left data, removed a hidden post thread, or lost the post tombstone';
  end if;
end;
$$;

rollback;
