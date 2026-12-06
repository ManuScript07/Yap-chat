set local lock_timeout = '2s';

-- Group credited views and skip author locks for retries and attention-only events.
create or replace function private.record_feed_events_impl(requested_events jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare s recsys.user_states%rowtype; d recsys.deliveries%rowtype; p feed.posts%rowtype;
  event jsonb; event_id uuid; receipt uuid; kind text; previous jsonb; visible integer; fraction double precision; active integer;
  accepted integer:=0; duplicates integer:=0; stale integer:=0; first_view boolean; elapsed_ms bigint;
  view_counts jsonb;
  credited_posts uuid[] := '{}';
  credited_authors uuid[] := '{}';
  today date:=(statement_timestamp() at time zone 'UTC')::date;
begin
  perform private.require_active_account();
  if requested_events is null or jsonb_typeof(requested_events)<>'array' or jsonb_array_length(requested_events) not between 1 and 100
    or octet_length(requested_events::text)>65536 then raise exception using errcode='22023',message='invalid_event_batch'; end if;
  perform profile.id from public.profiles profile where profile.id=auth.uid()or profile.id in(
    select source_post.author_id from jsonb_array_elements(requested_events)e join recsys.deliveries owned_delivery
      on owned_delivery.id=(e->>'delivery_id')::uuid and owned_delivery.user_id=auth.uid()join feed.posts source_post on source_post.id=owned_delivery.post_id
  )order by profile.id for key share;
  perform private.require_social_account();
  perform private.consume_feed_quota('feed_events');
  s:=private.lock_recommendation_user(auth.uid());

  -- The viewer lock keeps qualification stable for this account. Lock the
  -- authors of potentially new impressions in the same order as other batches.
  perform stats.author_id
  from recsys.author_statistics stats
  where stats.author_id in (
    select source_post.author_id
    from jsonb_array_elements(requested_events) as item(event)
    join recsys.deliveries owned_delivery on owned_delivery.id = (item.event->>'delivery_id')::uuid
      and owned_delivery.user_id = auth.uid()
    join feed.posts source_post on source_post.id = owned_delivery.post_id
    where item.event->>'kind' = 'impression'
      and owned_delivery.qualified_at is null and source_post.author_id <> auth.uid()
      and not exists (
        select from recsys.daily_exposures exposure
        where exposure.user_id = auth.uid() and exposure.post_id = source_post.id and exposure.day_utc = today
      )
  )
  order by stats.author_id
  for no key update;

  for event in select value from jsonb_array_elements(requested_events) loop
    if jsonb_typeof(event)<>'object' or exists(select 1 from jsonb_object_keys(event) k
      where k not in ('event_id','delivery_id','kind','visible_ms','visible_fraction','active_ms')) then
      raise exception using errcode='22023',message='invalid_feed_event';
    end if;
    event_id:=(event->>'event_id')::uuid; receipt:=(event->>'delivery_id')::uuid; kind:=event->>'kind';
    if event_id is null or receipt is null or kind is null or kind not in ('impression','dwell','open_post') then
      raise exception using errcode='22023',message='invalid_feed_event';
    end if;
    select payload into previous from recsys.telemetry_events where user_id=auth.uid() and id=event_id;
    if found then
      if previous<>event then raise exception using errcode='23505',message='event_id_conflict'; end if;
      duplicates:=duplicates+1; continue;
    end if;
    select * into d from recsys.deliveries where id=receipt and user_id=auth.uid() for update;
    if not found then raise exception using errcode='22023',message='invalid_delivery'; end if;
    select * into p from feed.posts where id=d.post_id;
    if not found or d.valid_until<=statement_timestamp() or d.epoch<>s.epoch or p.version<>d.post_version or p.deleted_at is not null or p.moderation_status<>'allowed'
      or not private.feed_post_accessible(auth.uid(),p) then stale:=stale+1; continue; end if;
    elapsed_ms:=greatest(0,floor(extract(epoch from (statement_timestamp()-d.delivered_at))*1000)::bigint);
    today:=(statement_timestamp()at time zone 'UTC')::date;
    if kind='impression' then
      visible:=(event->>'visible_ms')::integer; fraction:=(event->>'visible_fraction')::double precision;
      if visible is null or visible not between 1000 and 120000 or fraction is null or not(fraction between .5 and 1)
        or elapsed_ms<visible then raise exception using errcode='22023',message='unqualified_impression'; end if;
      if d.qualified_at is null then
        select not exists(select 1 from recsys.daily_exposures where user_id=auth.uid() and post_id=p.id and day_utc=today)into first_view;
        insert into recsys.daily_exposures as e(user_id,post_id,day_utc,post_version,epoch)
          values(auth.uid(),p.id,today,p.version,s.epoch)
        on conflict(user_id,post_id,day_utc) do update set last_seen_at=statement_timestamp(),post_version=excluded.post_version,epoch=excluded.epoch,
          active_ms=case when e.post_version=excluded.post_version and e.epoch=excluded.epoch then e.active_ms else 0 end,
          opened=case when e.post_version=excluded.post_version and e.epoch=excluded.epoch then e.opened else false end,
          engaged_at=case when e.post_version=excluded.post_version and e.epoch=excluded.epoch then e.engaged_at else null end;
        if first_view and p.author_id <> auth.uid() then
          credited_posts := array_append(credited_posts, p.id);
          credited_authors := array_append(credited_authors, p.author_id);
        end if;
        update recsys.deliveries set qualified_at=statement_timestamp()where id=d.id;
      end if;
    else
      if d.qualified_at is null then raise exception using errcode='22023',message='impression_required'; end if;
      today:=(d.qualified_at at time zone 'UTC')::date;
      if kind='dwell' then
        active:=(event->>'active_ms')::integer;
        if active is null or active not between 0 and 120000 or active>elapsed_ms then
          raise exception using errcode='22023',message='invalid_active_time'; end if;
        update recsys.deliveries set active_ms=greatest(active_ms,active)where id=d.id;
        update recsys.daily_exposures set engaged_at=case when active>active_ms then statement_timestamp()else engaged_at end,
          active_ms=greatest(active_ms,active),last_seen_at=statement_timestamp()
          where user_id=auth.uid() and post_id=p.id and day_utc=today and epoch=s.epoch and post_version=p.version;
      else
        update recsys.deliveries set opened=true where id=d.id;
        update recsys.daily_exposures set engaged_at=case when not opened then statement_timestamp()else engaged_at end,
          opened=true,last_seen_at=statement_timestamp()
          where user_id=auth.uid() and post_id=p.id and day_utc=today and epoch=s.epoch and post_version=p.version;
      end if;
    end if;
    insert into recsys.telemetry_events(user_id,id,delivery_id,payload)values(auth.uid(),event_id,d.id,event);
    accepted:=accepted+1;
  end loop;
  if accepted>0 then
    update recsys.user_states set revision=revision+1 where user_id=auth.uid() returning * into s;
    perform private.queue_recommendation_refresh(auth.uid(),s.revision);
  end if;
  if cardinality(credited_posts) > 0 then
    with reach as materialized (
      select author_id, count(*) as impressions
      from unnest(credited_authors) as authors(author_id)
      group by author_id
    ), new_viewers as (
      insert into recsys.author_viewers(author_id, viewer_id)
      select author_id, auth.uid() from reach order by author_id
      on conflict (author_id, viewer_id) do nothing
      returning author_id
    )
    update recsys.author_statistics as stats
    set impressions = stats.impressions + reach.impressions,
      viewers = stats.viewers + case when new_viewers.author_id is not null then 1 else 0 end
    from reach left join new_viewers using (author_id)
    where stats.author_id = reach.author_id;

    insert into recsys.post_statistics as stats(post_id, impressions)
    select post_id, count(*)
    from unnest(credited_posts) as posts(post_id)
    group by post_id
    order by post_id
    on conflict (post_id) do update set impressions = stats.impressions + excluded.impressions;
  end if;

  -- Return authoritative counts for accepted or replayed impressions using
  -- only this account's still-valid deliveries. No read request per card.
  select coalesce(jsonb_object_agg(current_counts.id, current_counts.views), '{}')
  into view_counts
  from (
    select distinct source_post.id, coalesce(st.impressions, 0) as views
    from jsonb_array_elements(requested_events) e
    join recsys.telemetry_events t on t.user_id=auth.uid() and t.id=(e->>'event_id')::uuid
    join recsys.deliveries receipt on receipt.id=t.delivery_id and receipt.user_id=auth.uid()
    join feed.posts source_post
      on source_post.id=receipt.post_id and source_post.version=receipt.post_version
    left join recsys.post_statistics st on st.post_id=source_post.id
    where e->>'kind'='impression'
      and receipt.qualified_at is not null and receipt.valid_until>statement_timestamp()
      and receipt.epoch=s.epoch and private.feed_post_accessible(auth.uid(),source_post)
  ) current_counts;
  return jsonb_build_object('accepted',accepted,'duplicates',duplicates,'stale',stale,
    'revision',s.revision,'view_counts',view_counts);
end $$;
