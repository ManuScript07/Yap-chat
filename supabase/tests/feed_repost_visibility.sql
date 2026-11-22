begin;

insert into auth.users(id, is_sso_user, is_anonymous, raw_user_meta_data)
values ('77000000-0000-4000-8000-000000000001', false, false, '{"name":"Original author"}'),
       ('77000000-0000-4000-8000-000000000002', false, false, '{"name":"Repost author"}'),
       ('77000000-0000-4000-8000-000000000003', false, false, '{"name":"Repost viewer"}');

do $$
declare
  author constant uuid := '77000000-0000-4000-8000-000000000001';
  reposter constant uuid := '77000000-0000-4000-8000-000000000002';
  viewer constant uuid := '77000000-0000-4000-8000-000000000003';
  original constant uuid := '77000000-0000-4000-8000-000000000004';
  repost constant uuid := '77000000-0000-4000-8000-000000000005';
  quote constant uuid := '77000000-0000-4000-8000-000000000006';
  nested_quote constant uuid := '77000000-0000-4000-8000-000000000007';
  public_post constant uuid := '77000000-0000-4000-8000-000000000008';
  public_repost constant uuid := '77000000-0000-4000-8000-000000000009';
  third_quote constant uuid := '77000000-0000-4000-8000-000000000010';
  fourth_quote constant uuid := '77000000-0000-4000-8000-000000000011';
  fifth_quote constant uuid := '77000000-0000-4000-8000-000000000012';
  viewer_post constant uuid := '77000000-0000-4000-8000-000000000013';
  protected_posts constant text[] := array[original::text, repost::text, quote::text, nested_quote::text];
  post_id uuid;
  page jsonb;
  authorized_session uuid;
  original_details jsonb;
  nested_details jsonb;
begin
  insert into public.friendships(user_one_id, user_two_id)
  values (author, reposter), (reposter, viewer);

  perform set_config('request.jwt.claim.sub', author::text, true);
  set local role authenticated;
  perform public.publish_feed_post(original, 'Friends only', 'friends', 'en', '{}', null);
  perform public.publish_feed_post(public_post, 'Public control', 'public', 'en', '{}', null);

  perform set_config('request.jwt.claim.sub', reposter::text, true);
  perform public.create_feed_repost(repost, original, '', 'public', 'en');
  perform public.create_feed_repost(quote, original, 'Public quote', 'public', 'en');
  perform public.create_feed_repost(nested_quote, quote, 'Nested public quote', 'public', 'en');
  perform public.create_feed_repost(public_repost, public_post, '', 'public', 'en');

  reset role;
  -- The archive seeks strictly before the start of the current statement.
  update feed.posts set created_at = statement_timestamp() - interval '1 millisecond'
  where id in (original, quote, nested_quote, public_post);
  set local role authenticated;
  perform set_config('request.jwt.claim.sub', viewer::text, true);
  page := public.get_friends_feed(null, -1, 20);
  if not exists (select 1 from jsonb_array_elements(page->'items') as item
      where item#>>'{post,id}' = public_repost::text
        and item#>>'{post,original,id}' = public_post::text) then
    raise exception 'The friends feed did not include the public repost under its own ID';
  end if;
  if exists (select 1 from jsonb_array_elements(page->'items') as item
      where item#>>'{post,id}' = original::text
        or item#>>'{post,original,id}' = original::text
        or item#>>'{post,original,original,id}' = original::text) then
    raise exception 'The friends feed exposed the inaccessible original';
  end if;
  if not exists (select 1 from jsonb_array_elements(page->'items') as item
      where item#>>'{post,id}' = repost::text and item#>'{post,original}' = 'null'::jsonb) then
    raise exception 'The friends feed dropped an accessible repost';
  end if;

  perform public.set_feed_author_followed(extensions.gen_random_uuid(), author, true, 0);
  if public.get_feed_post(original) is not null then
    raise exception 'Following the author granted access to a friends-only post';
  end if;
  foreach post_id in array array[repost, quote] loop
    if public.get_feed_post(post_id)->'original' is distinct from 'null'::jsonb then
      raise exception 'Post % was dropped or exposed its inaccessible attachment', post_id;
    end if;
  end loop;
  if public.get_feed_post(nested_quote)#>'{original,original}' is distinct from 'null'::jsonb then
    raise exception 'The accessible intermediate quote was dropped or exposed its attachment';
  end if;

  page := public.get_for_you_feed_v2(extensions.gen_random_uuid(), null, 20);
  if not exists (select 1 from jsonb_array_elements(page->'items') as item
      where item#>>'{post,id}' = public_post::text) then
    raise exception 'The recommendation archive did not include the public control';
  end if;
  if exists (select 1 from jsonb_array_elements(page->'items') as item
      where item#>>'{post,id}' = original::text
         or item#>>'{post,original,id}' = original::text
         or item#>>'{post,original,original,id}' = original::text) then
    raise exception 'The recommendation archive exposed a protected post to an unauthorized viewer';
  end if;
  if not exists(select 1 from jsonb_array_elements(page->'items') as item
      where item#>>'{post,id}' = quote::text and item#>'{post,original}' = 'null'::jsonb) then
    raise exception 'The recommendation archive dropped an accessible quote';
  end if;

  reset role;
  insert into public.friendships(user_one_id, user_two_id) values (author, viewer);
  set local role authenticated;
  if public.get_feed_post(original)->>'id' is distinct from original::text
     or public.get_feed_post(repost)#>>'{original,id}' is distinct from original::text
     or public.get_feed_post(quote)->>'id' is distinct from quote::text
     or public.get_feed_post(nested_quote)->>'id' is distinct from nested_quote::text then
    raise exception 'A viewer with access to the original could not read the quote chain';
  end if;
  original_details := public.get_feed_post(original);
  perform public.apply_feed_action(
    extensions.gen_random_uuid(), (original_details->>'delivery_id')::uuid,
    'like', (original_details->>'action_version')::bigint
  );
  nested_details := public.get_feed_post(nested_quote);
  if nested_details#>'{original,original,liked}' is distinct from 'true'::jsonb
     or nested_details#>'{original,original,action_version}' is distinct from '1'::jsonb
     or nested_details#>'{original,liked}' is distinct from 'false'::jsonb
     or nested_details#>'{original,original,delivery_id}' is not null
     or nested_details#>'{original,delivery_id}' is not null then
    raise exception 'Nested reaction state did not distinguish posts or exposed a delivery';
  end if;
  page := public.get_friends_feed(null, -1, 20);
  authorized_session := (page->>'session_id')::uuid;
  if (select count(*) from jsonb_array_elements(page->'items') as item
      where item#>>'{post,id}' = any(protected_posts)) <> cardinality(protected_posts) then
    raise exception 'The friends feed omitted accessible posts from the fixture';
  end if;
  if not exists (
    select 1 from jsonb_array_elements(page->'items') as item
    where item#>>'{post,id}' = quote::text
      and item#>'{post,original,liked}' = 'true'::jsonb
      and item#>'{post,original,action_version}' = '1'::jsonb
      and item#>'{post,original,delivery_id}' is null
  ) then
    raise exception 'The friends feed did not project the original reaction with the quote';
  end if;

  reset role;
  delete from public.friendships where user_one_id = author and user_two_id = viewer;
  set local role authenticated;
  if public.get_feed_post(repost)->'original' is distinct from 'null'::jsonb
     or public.get_feed_post(quote)->'original' is distinct from 'null'::jsonb
     or public.get_feed_post(nested_quote)#>'{original,original}' is distinct from 'null'::jsonb then
    raise exception 'Revoking friendship did not redact the attachment independently';
  end if;
  begin
    page := public.get_friends_feed(authorized_session, -1, 20);
    if exists (select 1 from jsonb_array_elements(page->'items') as item
        where item#>>'{post,id}' = original::text
          or item#>>'{post,original,id}' = original::text
          or item#>>'{post,original,original,id}' = original::text) then
      raise exception 'A previously issued page exposed posts after access was revoked';
    end if;
  exception when sqlstate 'PT409' then
    if sqlerrm <> 'friends_session_invalidated' then raise; end if;
  end;

  perform set_config('request.jwt.claim.sub', reposter::text, true);
  perform public.create_feed_repost(third_quote, nested_quote, 'Third', 'public', 'en');
  perform public.create_feed_repost(fourth_quote, third_quote, 'Fourth', 'public', 'en');
  if public.get_feed_post(fourth_quote)#>>'{original,original,original,original,id}'
      is distinct from original::text then
    raise exception 'An authorized viewer could not read the fourth link in the chain';
  end if;
  begin
    perform public.create_feed_repost(fifth_quote, fourth_quote, 'Fifth', 'public', 'en');
    raise exception 'The server allowed a fifth nested quote';
  exception when sqlstate '22023' then
    if sqlerrm <> 'repost_depth_exceeded' then raise; end if;
  end;

  perform set_config('request.jwt.claim.sub', viewer::text, true);
  perform public.publish_feed_post(viewer_post, 'Viewer control', 'public', 'en', '{}', null);
  perform public.block_user(author);
  if public.get_feed_post(public_post) is not null
     or public.get_feed_post(public_repost)->'original' is distinct from 'null'::jsonb then
    raise exception 'An outgoing block leaked the authors post or removed the repost';
  end if;
  perform set_config('request.jwt.claim.sub', author::text, true);
  if public.get_feed_post(viewer_post) is not null then
    raise exception 'The blocked author can still access the blockers post';
  end if;
  perform set_config('request.jwt.claim.sub', viewer::text, true);
  perform public.unblock_user(author);
  perform set_config('request.jwt.claim.sub', author::text, true);
  perform public.block_user(viewer);
  perform set_config('request.jwt.claim.sub', viewer::text, true);
  if public.get_feed_post(public_post) is not null
     or public.get_feed_post(public_repost)->'original' is distinct from 'null'::jsonb then
    raise exception 'An incoming block leaked the authors post or removed the repost';
  end if;
  perform set_config('request.jwt.claim.sub', author::text, true);
  perform public.unblock_user(viewer);
  perform set_config('request.jwt.claim.sub', viewer::text, true);
  if public.get_feed_post(public_repost)#>>'{original,id}' is distinct from public_post::text then
    raise exception 'A fresh read did not restore the attachment after unblocking';
  end if;
  perform set_config('request.jwt.claim.sub', author::text, true);
  perform public.delete_feed_post(public_post);
  perform set_config('request.jwt.claim.sub', viewer::text, true);
  if public.get_feed_post(public_post) is not null
     or public.get_feed_post(public_repost)->'original' is distinct from 'null'::jsonb then
    raise exception 'Deleting the original did not preserve the repost with a null attachment';
  end if;
end $$;

rollback;
