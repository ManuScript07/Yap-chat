begin;

insert into auth.users(id, is_sso_user, is_anonymous, raw_user_meta_data)
values ('79000000-0000-4000-8000-000000000001', false, false, '{"name":"Source author"}'),
       ('79000000-0000-4000-8000-000000000002', false, false, '{"name":"First reposter"}'),
       ('79000000-0000-4000-8000-000000000003', false, false, '{"name":"Second reposter"}'),
       ('79000000-0000-4000-8000-000000000004', false, false, '{"name":"Reader"}');

do $$
declare
  author constant uuid := '79000000-0000-4000-8000-000000000001';
  first_author constant uuid := '79000000-0000-4000-8000-000000000002';
  second_author constant uuid := '79000000-0000-4000-8000-000000000003';
  reader constant uuid := '79000000-0000-4000-8000-000000000004';
  original constant uuid := '79000000-0000-4000-8000-000000000005';
  first_repost constant uuid := '79000000-0000-4000-8000-000000000006';
  second_repost constant uuid := '79000000-0000-4000-8000-000000000007';
  duplicate constant uuid := '79000000-0000-4000-8000-000000000008';
  quotation constant uuid := '79000000-0000-4000-8000-000000000009';
  refresh_lease constant uuid := '79000000-0000-4000-8000-000000000010';
  seen uuid[] := '{}';
  saved_version integer;
  session_id uuid;
  cursor_position integer := -1;
  body jsonb;
  node jsonb;
begin
  insert into public.friendships(user_one_id, user_two_id)
  values (first_author, reader), (second_author, reader);

  set local role authenticated;
  perform set_config('request.jwt.claim.sub', author::text, true);
  perform public.publish_feed_post(original, 'Source', 'public', 'en', '{}', null);
  perform set_config('request.jwt.claim.sub', first_author::text, true);
  body := public.create_feed_repost(first_repost, original, '', 'public', 'en');
  if body->>'post_id' is distinct from first_repost::text
     or body->'is_quote' is distinct from 'false'::jsonb then
    raise exception 'A plain repost has no public publication ID';
  end if;
  saved_version := (body->>'version')::integer;
  if public.create_feed_repost(first_repost, original, '', 'public', 'en')
      is distinct from body then
    raise exception 'A retried repost changed the resulting publication';
  end if;

  perform set_config('request.jwt.claim.sub', second_author::text, true);
  body := public.create_feed_repost(second_repost, first_repost, '', 'public', 'en');
  if body->>'original_post_id' is distinct from original::text then
    raise exception 'Creating a repost of a plain repost added a redundant link';
  end if;
  begin
    perform public.create_feed_repost(duplicate, original, '', 'public', 'en');
    raise exception 'A second repost of the same effective target was accepted';
  exception when unique_violation then null;
  end;
  body := public.create_feed_repost(quotation, second_repost, 'My quote', 'public', 'en');
  if body->>'original_post_id' is distinct from original::text
     or body->'is_quote' is distinct from 'true'::jsonb then
    raise exception 'A quote of a plain repost did not reference its embedded post';
  end if;

  perform set_config('request.jwt.claim.sub', reader::text, true);
  loop
    body := public.get_friends_feed(session_id, cursor_position, 1);
    session_id := (body->>'session_id')::uuid;
    node := body#>'{items,0,post}';
    if node->>'id' in (first_repost::text, second_repost::text) then
      if node#>>'{original,id}' is distinct from original::text
         or node->>'text' is distinct from '' then
        raise exception 'A repost was projected without its embedded publication';
      end if;
      seen := array_append(seen, (node->>'id')::uuid);
    elsif node->>'id' = original::text then
      raise exception 'The friends feed issued the non-connected original as its own card';
    end if;
    exit when not (body->>'has_more')::boolean;
    cursor_position := (body#>>'{next_cursor,after_position}')::integer;
  end loop;
  if cardinality(seen) <> 2 or not seen @> array[first_repost, second_repost] then
    raise exception 'Reposts of the same publication were merged or repeated across pages: %', seen;
  end if;

  body := public.get_feed_post(first_repost);
  if body->>'author_id' is distinct from first_author::text
     or body#>>'{original,id}' is distinct from original::text then
    raise exception 'A direct repost link fell through to the original';
  end if;
  perform public.apply_feed_action(extensions.gen_random_uuid(),
    (body->>'delivery_id')::uuid, 'like', (body->>'action_version')::bigint);
  perform public.create_feed_comment(extensions.gen_random_uuid(), first_repost, 'Reply to repost', null);
  body := public.get_feed_post(first_repost);
  if body->'liked' is distinct from 'true'::jsonb
     or body->'comment_count' is distinct from '1'::jsonb
     or body#>'{original,liked}' is distinct from 'false'::jsonb
     or body#>'{original,comment_count}' is distinct from '0'::jsonb then
    raise exception 'The repost and the original shared engagement';
  end if;

  perform set_config('request.jwt.claim.sub', first_author::text, true);
  perform public.delete_feed_repost(extensions.gen_random_uuid(), first_repost, saved_version);
  perform set_config('request.jwt.claim.sub', reader::text, true);
  if public.get_feed_post(first_repost) is not null
     or public.get_feed_post(second_repost) is null then
    raise exception 'Cancellation removed the wrong repost';
  end if;

  reset role;
  insert into recsys.refresh_jobs(user_id, target_revision, lease, locked_until)
  select user_id, revision, refresh_lease, clock_timestamp() + interval '60 seconds'
  from recsys.user_states where user_id = reader
  on conflict (user_id) do update
    set lease = excluded.lease, locked_until = excluded.locked_until;
  body := recsys.load_refresh_candidates(
    reader, refresh_lease,
    (select epoch from recsys.user_states where user_id = reader),
    'test', '[]'::jsonb
  );
  if not exists (
    select 1 from jsonb_array_elements(body) candidate
    where candidate->>'id' = original::text and candidate->'sources' ? 'friends_repost'
  ) or exists (
    select 1 from jsonb_array_elements(body) candidate
    where candidate->>'id' in (first_repost::text, second_repost::text)
  ) then
    raise exception 'The ranking RPC lost the repost signal or treated a repost as a candidate';
  end if;
  if (select count(*) from recsys.feedback_facts
      where user_id = first_author and kind = 'repost' and target_id = first_repost
        and not active and request_id is not null) <> 1
     or (select count(*) from recsys.feedback_facts
      where user_id = first_author and kind = 'repost' and target_id = first_repost
        and not active) <> 1 then
    raise exception 'Cancelling a plain repost emitted duplicate or unlinked feedback';
  end if;
  if exists (
    select 1 from feed.posts p where id in (first_repost, second_repost)
      and private.recommendation_post_allowed(reader, p)
  ) or exists (
    select 1 from private.feed_archive_chunk(statement_timestamp() + interval '1 second', null)
    where id in (first_repost, second_repost)
  ) then
    raise exception 'A plain repost became an independent recommendation candidate';
  end if;

  set local role authenticated;
  perform set_config('request.jwt.claim.sub', first_author::text, true);
  for item in 1..11 loop
    perform public.publish_feed_post(
      extensions.gen_random_uuid(), 'Quota check', 'public', 'en', '{}', null
    );
  end loop;
  begin
    perform public.publish_feed_post(
      extensions.gen_random_uuid(), 'One too many', 'public', 'en', '{}', null
    );
    raise exception 'Deleting the repost restored the shared post-creation allowance';
  exception when sqlstate '42901' then
    if sqlerrm <> 'post_hourly_rate_limited' then raise; end if;
  end;
end $$;

rollback;
