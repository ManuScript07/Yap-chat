-- Keep the legacy projection readable by clients that only know the four original styles.
create or replace function private.normalize_feed_formatting(body text, formatting jsonb)
returns jsonb language plpgsql immutable set search_path = '' as $$
declare
  span jsonb;
  spans jsonb;
  start_at integer;
  end_at integer;
  style text;
  body_length integer := char_length(body);
begin
  if formatting is null then return '[]'::jsonb; end if;
  if jsonb_typeof(formatting) <> 'object' then
    raise exception using errcode = '22023', message = 'invalid_post_formatting';
  end if;
  if formatting - array['version','spans'] <> '{}'::jsonb
    or formatting->'version' is distinct from '1'::jsonb
    or jsonb_typeof(formatting->'spans') is distinct from 'array' then
    raise exception using errcode = '22023', message = 'invalid_post_formatting';
  end if;
  spans := formatting->'spans';
  if jsonb_array_length(spans) > 128 then
    raise exception using errcode = '22023', message = 'invalid_post_formatting';
  end if;
  for span in select value from jsonb_array_elements(spans) loop
    if jsonb_typeof(span) <> 'object' then
      raise exception using errcode = '22023', message = 'invalid_post_formatting';
    end if;
    if span - array['start','end','style','url'] <> '{}'::jsonb
      or jsonb_typeof(span->'start') is distinct from 'number'
      or jsonb_typeof(span->'end') is distinct from 'number'
      or coalesce(span->>'start','') !~ '^(0|[1-9][0-9]{0,3})$'
      or coalesce(span->>'end','') !~ '^[1-9][0-9]{0,3}$'
      or coalesce(span->>'style','') not in ('bold','italic','underline','strikethrough','monospace','link')
      or jsonb_typeof(span->'style') is distinct from 'string'
      or ((span->>'style' = 'link') is distinct from (span ? 'url'))
      or (span ? 'url' and (
        jsonb_typeof(span->'url') is distinct from 'string'
        or char_length(span->>'url') > 2048
        or (span->>'url') !~* '^https?://([a-z0-9.-]+|\[[0-9a-f:.]+\])(:[0-9]{1,5})?([/?#][^[:space:][:cntrl:]\\]*)?$'
      )) then
      raise exception using errcode = '22023', message = 'invalid_post_formatting';
    end if;
    start_at := (span->>'start')::integer;
    end_at := (span->>'end')::integer;
    if end_at <= start_at or end_at > body_length then
      raise exception using errcode = '22023', message = 'invalid_post_formatting';
    end if;
  end loop;
  if exists (
    select 1 from (
      select (value->>'start')::integer as start_at,
        lag((value->>'end')::integer) over (
          partition by value->>'style' order by (value->>'start')::integer, (value->>'end')::integer
        ) as previous_end
      from jsonb_array_elements(spans)
    ) ordered_spans where ordered_spans.start_at < ordered_spans.previous_end
  ) then
    raise exception using errcode = '22023', message = 'invalid_post_formatting';
  end if;
  select coalesce(jsonb_agg(value order by (value->>'start')::integer, (value->>'end')::integer, (value->>'style') collate "C"), '[]'::jsonb)
    into spans from jsonb_array_elements(spans);
  return spans;
end $$;

create or replace function private.base_feed_post_json(p feed.posts)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', p.id, 'author_id', p.author_id, 'text', p.text,
    'formatting', jsonb_build_object('version', 1, 'spans', coalesce((
      select jsonb_agg(span.value order by span.position)
      from jsonb_array_elements(p.format_spans) with ordinality span(value,position)
      where span.value->>'style' not in ('monospace','link')
    ), '[]'::jsonb)),
    'rich_formatting', jsonb_build_object('version', 1, 'spans', p.format_spans),
    'audience', p.audience, 'language', p.language, 'version', p.version,
    'created_at', p.created_at, 'updated_at', p.updated_at, 'edited', p.version > 1,
    'location', private.feed_post_location(p),
    'author', jsonb_build_object('id', a.id, 'username', a.username,
      'display_name', a.display_name, 'avatar_url', a.avatar_url,
      'avatar_storage_path', a.avatar_storage_path, 'avatar_updated_at', a.avatar_updated_at),
    'comment_count_revision', coalesce(st.comment_count_revision, 0),
    'like_count', coalesce(st.likes, 0),
    'view_count', coalesce(st.impressions, 0),
    'photos', coalesce((select jsonb_agg(jsonb_build_object(
      'id', u.id, 'bucket', 'feed-media', 'path', u.image_path,
      'thumbnail_path', u.thumbnail_path, 'width', u.width, 'height', u.height,
      'bytes', u.image_bytes, 'sha256', u.sha256, 'mime', 'image/jpeg') order by u.position)
      from feed.photo_uploads u where u.draft_id = p.id and u.state = 'attached'), '[]'::jsonb)
  )
  from public.profiles a
  left join recsys.post_statistics st on st.post_id = p.id
  where a.id = p.author_id;
$$;

create function private.assert_feed_location_fresh(location jsonb)
returns void language plpgsql stable set search_path = '' as $$
declare captured timestamptz;
begin
  if not coalesce(location ? 'captured_at', false) then return; end if;
  if jsonb_typeof(location->'captured_at') is distinct from 'string'
    or (location->>'captured_at') !~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,6})?Z$' then
    raise exception using errcode='22023',message='invalid_post_location';
  end if;
  captured := (location->>'captured_at')::timestamptz;
  if captured < statement_timestamp()-interval '30 minutes'
     or captured > statement_timestamp()+interval '1 minute' then
    raise exception using errcode='22023',message='post_location_expired';
  end if;
end $$;

revoke all on function private.assert_feed_location_fresh(jsonb) from public, anon, authenticated;

create or replace function private.publish_feed_post_impl(requested_id uuid,requested_text text,requested_audience text,requested_language text,
  requested_photos uuid[],requested_location jsonb, requested_formatting jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare p feed.posts%rowtype; d feed.post_drafts%rowtype; total integer; attached integer; lat float8; lon float8; fingerprint jsonb; spans jsonb;
begin
  perform private.require_active_account();
  total:=coalesce(cardinality(requested_photos),0);
  if requested_id is null or requested_text is null or char_length(requested_text)>1000
    or(requested_text<>''and requested_text!~'[^[:space:]]')or(requested_text=''and total=0)
    or requested_audience is null or requested_audience not in('public','friends')
    or requested_language is null or requested_language not in('ru','en')or total>3 or requested_photos is null
    or(select count(distinct id)from unnest(requested_photos)id)<>total then
    raise exception using errcode='22023',message='invalid_post';end if;
  if requested_location is not null then
    if jsonb_typeof(requested_location)<>'object'or not(requested_location?'latitude'and requested_location?'longitude')
      or exists(select 1 from jsonb_object_keys(requested_location)k where k not in('latitude','longitude','captured_at'))then
      raise exception using errcode='22023',message='invalid_post_location';end if;
    lat:=(requested_location->>'latitude')::float8;lon:=(requested_location->>'longitude')::float8;
    if lat is null or lon is null or not(lat between -90 and 90 and lon between -180 and 180)then
      raise exception using errcode='22023',message='invalid_post_location';end if;
  end if;
  spans:=private.normalize_feed_formatting(requested_text,requested_formatting);
  fingerprint:=jsonb_build_array(requested_text,requested_audience,requested_language);
  if total>0 or requested_location is not null then fingerprint:=fingerprint||jsonb_build_array(requested_photos,requested_location);end if;
  if spans <> '[]'::jsonb then fingerprint:=fingerprint||jsonb_build_array(spans);end if;
  perform private.consume_feed_quota('post_create_request');
  perform pg_advisory_xact_lock(hashtextextended('feed-create:'||requested_id::text,0));
  if exists(select 1 from feed.reposts where id=requested_id)then raise exception using errcode='23505',message='post_id_conflict';end if;
  select * into p from feed.posts where id=requested_id;
  if found then
    if p.author_id<>auth.uid()or p.creation_request<>fingerprint or p.deleted_at is not null then
      raise exception using errcode='23505',message='post_id_conflict';end if;
    return private.feed_post_json(p);
  end if;
  select * into d from feed.post_drafts where id=requested_id for update;
  if found and d.owner_id=auth.uid()and d.cancelled_at is null and d.published_at is null and d.expires_at<=statement_timestamp()then raise exception using errcode='PT410',message='photo_reservation_expired';end if;
  if found and(d.owner_id<>auth.uid()or d.cancelled_at is not null or d.published_at is not null or d.expires_at<=statement_timestamp())then
    raise exception using errcode='22023',message='draft_unavailable';end if;
  perform 1 from feed.photo_uploads where draft_id=requested_id order by id for update;
  if total>0 then
    select count(*)into attached from feed.photo_uploads u where u.draft_id=requested_id and u.id=any(requested_photos)and u.state='ready'
      and exists(select 1 from storage.objects where bucket_id='feed-media'and name=u.image_path)
      and exists(select 1 from storage.objects where bucket_id='feed-media'and name=u.thumbnail_path);
    if attached<>total or d.id is null then raise exception using errcode='22023',message='photos_not_ready';end if;
  end if;
  perform private.assert_feed_location_fresh(requested_location);
  perform private.consume_feed_quota('post_create');
  insert into feed.posts(id,author_id,text,audience,language,creation_request,photo_count,latitude,longitude,format_spans)
    values(requested_id,auth.uid(),requested_text,requested_audience,requested_language,fingerprint,total,lat,lon,spans)returning * into p;
  update feed.photo_uploads u set state='attached',position=(selected.ordinality-1)::integer
    from unnest(requested_photos)with ordinality selected(id,ordinality)where u.draft_id=requested_id and u.id=selected.id;
  update feed.post_drafts set published_at=statement_timestamp()where id=requested_id;
  delete from media.cleanup_jobs where bucket='feed-media'and path in(
    select image_path from feed.photo_uploads where draft_id=requested_id and state='attached'
    union all select thumbnail_path from feed.photo_uploads where draft_id=requested_id and state='attached');
  return private.feed_post_json(p);
end $$;

create or replace function private.create_feed_repost_impl(requested_id uuid,requested_original uuid,requested_text text,requested_audience text,requested_language text, requested_formatting jsonb,requested_location jsonb)
returns jsonb language plpgsql security definer set search_path=''as $$
declare p feed.posts%rowtype;original feed.posts%rowtype;r feed.reposts%rowtype;depth integer:=0; spans jsonb; lat float8; lon float8;
 fingerprint jsonb:=jsonb_build_array(requested_original,requested_text,requested_audience,requested_language);
begin
 perform private.require_social_account();perform private.consume_feed_quota('post_create_request');
 if requested_id is null or requested_original is null or requested_id=requested_original or requested_text is null or char_length(requested_text)>1000
 or(requested_text<>''and requested_text!~'[^[:space:]]')or requested_audience is null or requested_audience not in('public','friends')
 or requested_language is null or requested_language not in('ru','en')then raise exception using errcode='22023',message='invalid_repost';end if;
  if requested_location is not null then
    if jsonb_typeof(requested_location)<>'object'or not(requested_location?'latitude'and requested_location?'longitude')
      or exists(select 1 from jsonb_object_keys(requested_location)k where k not in('latitude','longitude','captured_at'))then
      raise exception using errcode='22023',message='invalid_post_location';end if;
    lat:=(requested_location->>'latitude')::float8;lon:=(requested_location->>'longitude')::float8;
    if lat is null or lon is null or not(lat between -90 and 90 and lon between -180 and 180)then
      raise exception using errcode='22023',message='invalid_post_location';end if;
  end if;
 if requested_location is not null then
  if requested_text='' then raise exception using errcode='22023',message='plain_repost_has_location';end if;
  fingerprint:=fingerprint||jsonb_build_array(requested_location);
 end if;
 spans:=private.normalize_feed_formatting(requested_text,requested_formatting);
 if spans <> '[]'::jsonb then fingerprint:=fingerprint||jsonb_build_array(spans);end if;
 perform private.lock_recommendation_user(auth.uid());
 perform pg_advisory_xact_lock(hashtextextended('feed-create:'||requested_id::text,0));
 select * into r from feed.reposts where id=requested_id;
 if found then
  if r.author_id<>auth.uid()or r.creation_request<>fingerprint or r.deleted_at is not null then raise exception using errcode='23505',message='repost_id_conflict';end if;
 else
  if exists(select 1 from feed.posts where id=requested_id)or exists(select 1 from feed.post_drafts where id=requested_id)then
   raise exception using errcode='23505',message='post_id_conflict';end if;
  select * into original from feed.posts where id=requested_original for share;
  if not found or not private.feed_post_chain_accessible(auth.uid(),original)then raise exception using errcode='PT404',message='post_not_found';end if;
  -- Reposting or quoting a plain repost targets the publication it embeds.
  -- Check the requested wrapper first so its ID grants no extra access.
  if original.is_repost and original.text='' then
   select * into original from feed.posts where id=original.original_post_id for share;
  end if;
  if original.id=requested_id then raise exception using errcode='22023',message='invalid_repost';end if;
  p:=original;
  while p.is_repost loop
   depth:=depth+1;if depth>=4 then raise exception using errcode='22023',message='repost_depth_exceeded';end if;
   select * into p from feed.posts where id=p.original_post_id for share;
  end loop;
  perform private.assert_feed_location_fresh(requested_location);
  perform private.consume_feed_quota('post_create');
  insert into feed.posts(id,author_id,text,audience,language,creation_request,is_repost,original_post_id,format_spans,latitude,longitude)
  values(requested_id,auth.uid(),requested_text,requested_audience,requested_language,fingerprint,true,original.id,spans,lat,lon);
  insert into feed.reposts(id,author_id,original_post_id,original_version,post_id,audience,creation_request,is_quote)
  values(requested_id,auth.uid(),original.id,original.version,requested_id,requested_audience,fingerprint,requested_text<>'')returning * into r;
 end if;
 select * into original from feed.posts where id=r.original_post_id;
 if not private.feed_post_chain_accessible(auth.uid(),original)then raise exception using errcode='PT404',message='post_not_found';end if;
 return jsonb_build_object('id',r.id,'post_id',r.post_id,'original_post_id',r.original_post_id,'version',r.version,'created_at',r.created_at,'is_quote',r.is_quote);
end $$;

create or replace function private.create_feed_repost_impl(
  requested_id uuid, requested_original uuid, requested_text text,
  requested_audience text, requested_language text, requested_formatting jsonb
)
returns jsonb language sql security definer set search_path = '' as $$
  select private.create_feed_repost_impl(requested_id, requested_original, requested_text,
    requested_audience, requested_language, requested_formatting, null);
$$;

create function public.create_feed_repost(
  requested_id uuid, requested_original uuid, requested_text text,
  requested_audience text, requested_language text, requested_formatting jsonb,
  requested_location jsonb
)
returns jsonb language sql security invoker set search_path = '' as $$
  select private.create_feed_repost_impl(requested_id, requested_original, requested_text,
    requested_audience, requested_language, requested_formatting, requested_location);
$$;

revoke all on function private.create_feed_repost_impl(uuid,uuid,text,text,text,jsonb,jsonb),
  public.create_feed_repost(uuid,uuid,text,text,text,jsonb,jsonb)
from public, anon, authenticated, yap_recommendation_worker, yap_feed_media_worker;

grant execute on function private.create_feed_repost_impl(uuid,uuid,text,text,text,jsonb,jsonb),
  public.create_feed_repost(uuid,uuid,text,text,text,jsonb,jsonb)
to authenticated;
