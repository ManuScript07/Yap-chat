begin;

create or replace function private.consume_social_quota(op text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  per_min integer;
  per_day integer;
  accepted integer;
  today date := (statement_timestamp() at time zone 'UTC')::date;
begin
  case op
    when 'follow_write' then per_min:=120;per_day:=2000;
    when 'follow_create' then per_min:=30;per_day:=500;
    when 'follow_state_read' then per_min:=120;per_day:=86400;
    when 'following_read' then per_min:=60;per_day:=86400;
    when 'followers_read' then per_min:=60;per_day:=86400;
    when 'comment_create' then per_min:=30;per_day:=500;
    when 'comment_create_request' then per_min:=60;per_day:=86400;
    when 'comment_edit' then per_min:=30;per_day:=1000;
    when 'comment_delete' then per_min:=60;per_day:=1000;
    when 'comment_action' then per_min:=120;per_day:=20000;
    when 'comment_read' then per_min:=60;per_day:=86400;
    when 'report_post' then per_min:=5;per_day:=20;
    when 'report_comment' then per_min:=5;per_day:=30;
    when 'report_request' then per_min:=60;per_day:=86400;
    when 'nearby_read' then per_min:=60;per_day:=86400;
    when 'friends_read' then per_min:=60;per_day:=86400;
    when 'topics_read' then per_min:=60;per_day:=86400;
    when 'topics_write' then per_min:=12;per_day:=120;
    when 'inbox_read' then per_min:=30;per_day:=3000;
    when 'inbox_moderation_thumbnail' then per_min:=60;per_day:=1000;
    when 'inbox_ack' then per_min:=60;per_day:=3000;
    else raise exception using errcode='22023',message='invalid_social_operation';
  end case;
  insert into private.feed_social_limits as q(user_id,operation,window_started_at,requests,day_utc,day_count)
  values(auth.uid(),op,statement_timestamp(),1,today,1)
  on conflict(user_id,operation)do update set
    window_started_at=case when q.window_started_at<=statement_timestamp()-interval '1 minute'then statement_timestamp()else q.window_started_at end,
    requests=case when q.window_started_at<=statement_timestamp()-interval '1 minute'then 1 else q.requests+1 end,
    day_utc=today,day_count=case when q.day_utc<today then 1 else q.day_count+1 end
  where(q.window_started_at<=statement_timestamp()-interval '1 minute'or q.requests<per_min)and(q.day_utc<today or q.day_count<per_day)
  returning requests into accepted;
  if accepted is null then raise exception using errcode='42901',message='social_rate_limited'; end if;
end;
$$;

-- A dedicated response can enforce revocation and quota before any cached
-- Storage object is returned. Normal access to visible posts is unchanged.
drop policy feed_moderation_thumbnail_read on storage.objects;
drop function private.feed_moderation_thumbnail_read_allowed(text);

create function private.claim_feed_moderation_thumbnail_impl(requested_decision uuid, requested_photo uuid)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare
  v_path text;
begin
  perform private.require_social_account();
  if requested_decision is null or requested_photo is null then
    raise exception using errcode = '22023', message = 'invalid_feed_moderation_thumbnail';
  end if;
  perform private.consume_social_quota('inbox_moderation_thumbnail');
  select u.thumbnail_path into v_path
  from feed.photo_uploads u
  where u.id = requested_photo
    and u.draft_id = private.feed_moderation_photo_post_id(requested_decision)
    and u.state = 'attached';
  return v_path;
end;
$$;

create function public.claim_feed_moderation_thumbnail(requested_decision uuid, requested_photo uuid)
returns text language sql volatile security invoker set search_path = '' as $$
  select private.claim_feed_moderation_thumbnail_impl(requested_decision, requested_photo);
$$;

revoke all on function private.claim_feed_moderation_thumbnail_impl(uuid, uuid),
  public.claim_feed_moderation_thumbnail(uuid, uuid)
  from public, anon, authenticated, service_role, yap_recommendation_worker,
    yap_feed_media_worker, yap_feed_vision_worker, yap_recommendation_exporter;
grant execute on function private.claim_feed_moderation_thumbnail_impl(uuid, uuid),
  public.claim_feed_moderation_thumbnail(uuid, uuid) to authenticated;

commit;
