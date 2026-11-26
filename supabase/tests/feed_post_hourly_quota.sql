begin;

insert into auth.users(id, is_sso_user, is_anonymous, raw_user_meta_data, raw_app_meta_data)
values ('7a100000-0000-4000-8000-000000000001', false, false,
  '{"name":"Hourly quota author"}', '{"feed_lab_enforce_hourly_limit":true}');

do $$
declare
  author constant uuid := '7a100000-0000-4000-8000-000000000001';
  oldest constant uuid := '7a100000-0000-4000-8000-000000000002';
  pending constant uuid := '7a100000-0000-4000-8000-000000000003';
  claims constant jsonb := jsonb_build_object(
    'sub', author, 'role', 'authenticated',
    'app_metadata', jsonb_build_object('feed_lab_enforce_hourly_limit', true)
  );
  receipt jsonb;
begin
  perform set_config('request.jwt.claim.sub', author::text, true);
  perform set_config('request.jwt.claims', claims::text, true);
  set local role authenticated;

  perform public.publish_feed_post(oldest, 'Oldest post in the window', 'public', 'en', '{}', null, null);
  for i in 1..11 loop
    perform public.publish_feed_post(gen_random_uuid(), 'Quota post ' || i, 'public', 'en', '{}', null, null);
  end loop;

  begin
    perform public.publish_feed_post(pending, 'Saved draft', 'public', 'en', '{}', null, null);
    raise exception 'Publication accepted with the hourly quota exhausted';
  exception when sqlstate '42901' then
    if sqlerrm <> 'post_hourly_rate_limited' then raise; end if;
  end;

  reset role;
  if exists(select 1 from feed.posts where id = pending) then
    raise exception 'Quota rejection wrote a post';
  end if;

  -- Move one fixture past the rolling cutoff while keeping the limit enabled.
  update feed.posts set created_at = statement_timestamp() - interval '1 hour 1 second' where id = oldest;

  set local role authenticated;
  receipt := public.publish_feed_post(pending, 'Saved draft', 'public', 'en', '{}', null, null);
  if receipt->>'id' is distinct from pending::text then
    raise exception 'Retry after the quota reset changed the publication ID';
  end if;
  if public.publish_feed_post(pending, 'Saved draft', 'public', 'en', '{}', null, null) is distinct from receipt then
    raise exception 'Replaying the accepted publication changed the result';
  end if;
  reset role;

  if (select count(*) from feed.posts where author_id = author) <> 13 then
    raise exception 'Retry created an unexpected number of posts';
  end if;
end $$;

rollback;
