begin;

insert into auth.users(id, is_sso_user, is_anonymous, raw_user_meta_data)
values ('7a000000-0000-4000-8000-000000000001', false, false, '{"name":"Composer author"}'),
       ('7a000000-0000-4000-8000-000000000002', false, false, '{"name":"Composer viewer"}');

do $$
declare
  author constant uuid := '7a000000-0000-4000-8000-000000000001';
  viewer constant uuid := '7a000000-0000-4000-8000-000000000002';
  post constant uuid := '7a000000-0000-4000-8000-000000000003';
  quoted constant uuid := '7a000000-0000-4000-8000-000000000004';
  private_post constant uuid := '7a000000-0000-4000-8000-000000000005';
  repost constant uuid := '7a000000-0000-4000-8000-000000000006';
  body constant text := U&'a\+01F680b';
  styles constant jsonb := '{"version":1,"spans":[
    {"start":0,"end":1,"style":"bold"},
    {"start":1,"end":2,"style":"monospace"},
    {"start":2,"end":3,"style":"link","url":"https://example.com/path?q=a"}
  ]}';
  fresh jsonb := jsonb_build_object('latitude', 40.25, 'longitude', 71.5,
    'captured_at', to_char((statement_timestamp() - interval '29 minutes') at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'));
  stale jsonb := jsonb_set(fresh, '{captured_at}', to_jsonb(
    to_char((statement_timestamp() - interval '31 minutes') at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')));
  future_point jsonb := jsonb_set(fresh, '{captured_at}', to_jsonb(
    to_char((statement_timestamp() + interval '2 minutes 38 seconds') at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')));
  value jsonb;
begin
  if has_function_privilege('anon', 'public.create_feed_repost(uuid,uuid,text,text,text,jsonb,jsonb)', 'execute') then
    raise exception 'Anonymous user can create a quote';
  end if;
  perform set_config('request.jwt.claim.sub', author::text, true);
  set local role authenticated;
  begin
    perform public.publish_feed_post(post, body, 'public', 'en', '{}', stale, styles);
    raise exception 'Stale location accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'post_location_expired' then raise; end if;
  end;
  begin
    perform public.publish_feed_post(post, body, 'public', 'en', '{}', future_point, styles);
    raise exception 'Future location accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'post_location_clock_mismatch' then raise; end if;
  end;
  begin
    perform public.publish_feed_post(post, body, 'public', 'en', '{}', null,
      jsonb_set(styles, '{spans,2,url}', '"javascript:alert(1)"'));
    raise exception 'Non-web link accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_post_formatting' then raise; end if;
  end;
  value := public.publish_feed_post(post, body, 'public', 'en', '{}', fresh, styles);
  if value->'rich_formatting' is distinct from styles
      or jsonb_array_length(value#>'{formatting,spans}') is distinct from 1
      or (value#>>'{location,latitude}')::numeric is distinct from 40.25 then
    raise exception 'The post projection lost its rich formatting or location';
  end if;
  if (public.publish_feed_post(post, body, 'public', 'en', '{}', fresh, styles)->>'id') is distinct from post::text then
    raise exception 'A replay changed the publication ID';
  end if;
  perform public.publish_feed_post(private_post, body, 'friends', 'en', '{}', fresh, styles);

  perform set_config('request.jwt.claim.sub', viewer::text, true);
  if public.get_feed_post(private_post) is not null then
    raise exception 'A non-friend obtained the protected publication';
  end if;
  begin
    perform public.create_feed_repost(quoted, post, body, 'public', 'en', styles, stale);
    raise exception 'Stale quote location accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'post_location_expired' then raise; end if;
  end;
  begin
    perform public.create_feed_repost(quoted, post, body, 'public', 'en', styles, future_point);
    raise exception 'Future quote location accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'post_location_clock_mismatch' then raise; end if;
  end;
  perform public.create_feed_repost(quoted, post, body, 'friends', 'en', styles, fresh);
  value := public.get_feed_post(quoted);
  if value->'rich_formatting' is distinct from styles
      or (value#>>'{location,longitude}')::numeric is distinct from 71.5
      or value->>'audience' is distinct from 'friends' then
    raise exception 'The quote did not preserve formatting, location and audience';
  end if;
  if value#>>'{original,id}' is distinct from post::text
      or (value#>>'{original,repost_count}')::bigint is distinct from 1 then
    raise exception 'The quote projection did not include the updated counter of its original';
  end if;
  if public.create_feed_repost(repost, post)->>'post_id' is distinct from repost::text then
    raise exception 'The plain repost must have its own publication';
  end if;
  perform public.create_feed_repost(repost, post);
  if (public.get_feed_post(repost)#>>'{original,repost_count}')::bigint is distinct from 2
      or (public.get_feed_post(post)->>'repost_count')::bigint is distinct from 2 then
    raise exception 'The original counter did not include both publications exactly once';
  end if;
  reset role;
end $$;

rollback;
