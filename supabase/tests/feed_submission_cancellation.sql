begin;

do $$
declare
  owner_id constant uuid := gen_random_uuid();
  other_id constant uuid := gen_random_uuid();
  early_id constant uuid := gen_random_uuid();
  shared_id constant uuid := gen_random_uuid();
  quote_id constant uuid := gen_random_uuid();
  reserved_id constant uuid := gen_random_uuid();
  photo_id constant uuid := gen_random_uuid();
  published_id constant uuid := gen_random_uuid();
  role_name text;
  published jsonb;
begin
  foreach role_name in array array['anon', 'service_role', 'yap_recommendation_worker',
    'yap_feed_media_worker', 'yap_feed_vision_worker'] loop
    if has_function_privilege(role_name, 'public.cancel_feed_submission(uuid)', 'execute')
      or has_function_privilege(role_name, 'private.cancel_feed_submission_impl(uuid,boolean)', 'execute') then
      raise exception 'Unexpected cancellation RPC grant for %', role_name;
    end if;
  end loop;
  if has_table_privilege('authenticated', 'private.feed_submission_cancellations', 'select,insert,update,delete')
    or has_function_privilege('authenticated', 'private.guard_cancelled_feed_submission()', 'execute') then
    raise exception 'Cancellation internals exposed';
  end if;

  insert into auth.users (id, is_sso_user, is_anonymous, raw_user_meta_data)
    values (owner_id, false, false, '{"name":"Cancellation owner"}'),
           (other_id, false, false, '{"name":"Other author"}');

  perform set_config('request.jwt.claim.sub', owner_id::text, true);
  set local role authenticated;

  if public.cancel_feed_submission(early_id) is distinct from 'cancelled'
    or public.cancel_feed_submission(early_id) is distinct from 'cancelled' then
    raise exception 'Early cancellation must replay its result';
  end if;
  begin
    perform public.reserve_feed_photo(early_id, photo_id, 1200, 'image/jpeg');
    raise exception 'Delayed reservation accepted a cancelled ID';
  exception when sqlstate 'PT409' then
    if sqlerrm <> 'feed_submission_cancelled' then raise; end if;
  end;
  begin
    perform public.create_feed_post(early_id, 'Late text');
    raise exception 'Legacy publication accepted a cancelled ID';
  exception when sqlstate 'PT409' then
    if sqlerrm <> 'feed_submission_cancelled' then raise; end if;
  end;

  if public.cancel_feed_submission(shared_id) is distinct from 'cancelled' then
    raise exception 'Unknown ID was not cancelled';
  end if;
  perform set_config('request.jwt.claim.sub', other_id::text, true);
  perform public.publish_feed_post(shared_id, 'Another author', 'public', 'en', '{}', null, null);
  perform set_config('request.jwt.claim.sub', owner_id::text, true);
  if public.cancel_feed_submission(shared_id) is distinct from 'cancelled' then
    raise exception 'Another author''s post changed the cancellation outcome';
  end if;

  if public.cancel_feed_submission(quote_id) is distinct from 'cancelled' then
    raise exception 'Quote cancellation failed';
  end if;
  begin
    perform public.create_feed_repost(quote_id, shared_id, 'Late quote', 'public', 'en', null, null);
    raise exception 'Delayed quote accepted a cancelled ID';
  exception when sqlstate 'PT409' then
    if sqlerrm <> 'feed_submission_cancelled' then raise; end if;
  end;

  perform public.reserve_feed_photo(reserved_id, photo_id, 1200, 'image/jpeg');
  reset role;
  insert into storage.objects (bucket_id, name, owner_id, metadata)
    select 'feed-uploads', source_path, owner_id::text,
      '{"size":1200,"mimetype":"image/jpeg"}'::jsonb
    from feed.photo_uploads where id = photo_id;
  set local role authenticated;
  if public.confirm_feed_photo(photo_id)->>'state' is distinct from 'queued' then
    raise exception 'The owner could not confirm their upload';
  end if;
  perform set_config('request.jwt.claim.sub', other_id::text, true);
  begin
    perform public.confirm_feed_photo(photo_id);
    raise exception 'Another account confirmed a photo';
  exception when sqlstate '22023' then
    if sqlerrm <> 'photo_unavailable' then raise; end if;
  end;
  if public.cancel_feed_submission(reserved_id) is distinct from 'cancelled' then
    raise exception 'A foreign draft disclosed its existence';
  end if;
  perform set_config('request.jwt.claim.sub', owner_id::text, true);
  if public.get_feed_photo_status(reserved_id)->>'state' is distinct from 'active' then
    raise exception 'Another account changed a draft';
  end if;
  perform public.cancel_feed_draft(reserved_id);
  if public.cancel_feed_submission(reserved_id) is distinct from 'cancelled'
    or public.get_feed_photo_status(reserved_id)->>'state' is distinct from 'cancelled' then
    raise exception 'Legacy draft cancellation did not persist';
  end if;
  begin
    perform public.confirm_feed_photo(photo_id);
    raise exception 'Confirmation accepted a cancelled photo';
  exception when sqlstate '22023' then
    if sqlerrm <> 'photo_unavailable' then raise; end if;
  end;

  published := public.publish_feed_post(published_id, 'Already published', 'public', 'en', '{}', null, null);
  if public.cancel_feed_submission(published_id) is distinct from 'published'
   or public.publish_feed_post(published_id, 'Already published', 'public', 'en', '{}', null, null) is distinct from published then
    raise exception 'Cancellation changed a completed publication or its receipt';
  end if;
  begin
    perform public.cancel_feed_draft(published_id);
    raise exception 'Legacy RPC accepted a completed publication';
  exception when sqlstate '22023' then
    if sqlerrm <> 'draft_unavailable' then raise; end if;
  end;

  reset role;
  if exists (select 1 from media.reservations r where r.draft_id = reserved_id)
    or not exists (select 1 from media.cleanup_jobs j join feed.photo_uploads p on p.source_path = j.path
      where j.bucket = 'feed-uploads' and p.id = photo_id) then
    raise exception 'Cancelling a draft must release capacity and schedule cleanup';
  end if;

  -- Fill the marker budget without consuming the request quota on fixtures.
  insert into private.feed_submission_cancellations (owner_id, submission_id, expires_at)
    select other_id, gen_random_uuid(), statement_timestamp() + interval '1 hour'
    from generate_series(1, 47);
  perform set_config('request.jwt.claim.sub', other_id::text, true);
  set local role authenticated;
  if public.cancel_feed_submission(reserved_id) is distinct from 'cancelled' then
    raise exception 'Replay must work at the marker limit';
  end if;
  begin
    perform public.cancel_feed_submission(gen_random_uuid());
    raise exception 'Marker limit was bypassed';
  exception when sqlstate '42901' then
    if sqlerrm <> 'feed_cancellation_limit' then raise; end if;
  end;

  reset role;
  update private.feed_submission_cancellations c set expires_at = statement_timestamp() - interval '1 second'
    where c.owner_id = other_id and c.submission_id = reserved_id;
  set local role authenticated;
  if public.cancel_feed_submission(gen_random_uuid()) is distinct from 'cancelled' then
    raise exception 'Expired marker did not release capacity';
  end if;
  reset role;
end;
$$;

rollback;
