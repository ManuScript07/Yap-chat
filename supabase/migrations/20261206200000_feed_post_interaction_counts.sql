begin;
set local lock_timeout = '2s';

create table feed.post_comment_totals (
  post_id uuid primary key references feed.posts(id) on delete cascade,
  comment_count bigint not null check (comment_count >= 0),
  comment_count_revision bigint not null check (comment_count_revision >= 0)
);

create table feed.post_repost_totals (
  post_id uuid primary key references feed.posts(id) on delete cascade,
  repost_count bigint not null check (repost_count >= 0)
);

alter table feed.post_comment_totals enable row level security;
alter table feed.post_repost_totals enable row level security;
revoke all on feed.post_comment_totals, feed.post_repost_totals
from public, anon, authenticated, service_role, yap_recommendation_worker,
  yap_feed_media_worker, yap_feed_vision_worker, yap_recommendation_exporter;

-- Preserve the first appearance of a post in the ranking statistics. An
-- already published statistics row is read without waiting on its writer.
create function private.ensure_feed_post_rank_stats(p_post_id uuid)
returns void language sql set search_path = '' as $$
  insert into recsys.post_statistics(post_id)
  select p_post_id where not exists (
    select from recsys.post_statistics s where s.post_id = p_post_id
  )
  on conflict (post_id) do nothing;
$$;

create function private.change_feed_post_comment_total(p_post_id uuid, p_increment boolean)
returns void language plpgsql set search_path = '' as $$
begin
  if p_increment then
    perform private.ensure_feed_post_rank_stats(p_post_id);
    insert into feed.post_comment_totals as t(post_id, comment_count, comment_count_revision)
    values (p_post_id, 1, 1)
    on conflict (post_id) do update
      set comment_count = t.comment_count + 1, comment_count_revision = t.comment_count_revision + 1;
  else
    update feed.post_comment_totals
    set comment_count = comment_count - 1, comment_count_revision = comment_count_revision + 1
    where post_id = p_post_id and comment_count > 0;
  end if;
end;
$$;

create function private.change_feed_post_repost_total(p_post_id uuid, p_increment boolean)
returns void language plpgsql set search_path = '' as $$
begin
  if p_increment then
    perform private.ensure_feed_post_rank_stats(p_post_id);
    insert into feed.post_repost_totals as t(post_id, repost_count)
    values (p_post_id, 1)
    on conflict (post_id) do update set repost_count = t.repost_count + 1;
  else
    update feed.post_repost_totals set repost_count = repost_count - 1
    where post_id = p_post_id and repost_count > 0;
  end if;
end;
$$;

create function private.feed_post_comment_totals_json(p_post_id uuid)
returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object('post_comment_count', coalesce(t.comment_count, 0),
    'post_comment_count_revision', coalesce(t.comment_count_revision, 0))
  from (values (p_post_id)) p(id)
  left join feed.post_comment_totals t on t.post_id = p.id;
$$;

revoke all on function private.ensure_feed_post_rank_stats(uuid),
  private.change_feed_post_comment_total(uuid, boolean), private.change_feed_post_repost_total(uuid, boolean),
  private.feed_post_comment_totals_json(uuid)
from public, anon, authenticated, service_role, yap_recommendation_worker,
  yap_feed_media_worker, yap_feed_vision_worker, yap_recommendation_exporter;

create or replace function private.capture_feed_comment()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  s recsys.user_states%rowtype;
begin
  if tg_op = 'INSERT' then
    insert into feed.comment_statistics(comment_id, post_id, is_root, created_at)
      values (new.id, new.post_id, new.root_id = new.id, new.created_at);
    if new.root_id <> new.id then
      update feed.comment_statistics set replies = replies + 1 where comment_id = new.root_id;
    end if;
    if exists (select from public.profiles where id = new.author_id) then
      s := private.lock_recommendation_user(new.author_id);
      insert into recsys.social_feedback(user_id, post_id, post_version, epoch, kind, entity_id)
        values (new.author_id, new.post_id, new.post_version, s.epoch, 'comment', new.id);
    end if;
  elsif tg_op = 'DELETE' then
    if old.root_id <> old.id then
      update feed.comment_statistics set replies = greatest(0, replies - 1) where comment_id = old.root_id;
    end if;
    delete from recsys.social_feedback where kind = 'comment' and entity_id = old.id;
  elsif new.deleted_at is not null or new.moderation_status <> 'allowed' or new.author_id is null then
    delete from recsys.social_feedback where kind = 'comment' and entity_id = new.id;
  end if;
  return null;
end;
$$;

create function private.capture_feed_post_comment_total()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_post_id uuid;
  v_was_active boolean := false;
  v_is_active boolean := false;
begin
  if tg_op <> 'INSERT' then
    v_post_id := old.post_id;
    v_was_active := old.deleted_at is null and old.moderation_status = 'allowed' and old.author_id is not null;
  end if;
  if tg_op <> 'DELETE' then
    v_post_id := new.post_id;
    v_is_active := tg_op = 'INSERT' or
      (new.deleted_at is null and new.moderation_status = 'allowed' and new.author_id is not null);
  end if;
  if v_was_active <> v_is_active then
    perform private.change_feed_post_comment_total(v_post_id, v_is_active);
  end if;
  return null;
end;
$$;

revoke all on function private.capture_feed_post_comment_total()
from public, anon, authenticated, service_role, yap_recommendation_worker,
  yap_feed_media_worker, yap_feed_vision_worker, yap_recommendation_exporter;

create or replace function private.capture_feed_repost()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  r feed.reposts%rowtype;
  v_was_active boolean := false;
  v_is_active boolean := false;
  s recsys.user_states%rowtype;
begin
  if tg_op <> 'INSERT' then
    v_was_active := old.deleted_at is null and old.moderation_status = 'allowed';
  end if;
  if tg_op <> 'DELETE' then
    v_is_active := new.deleted_at is null and new.moderation_status = 'allowed';
    r := new;
  else
    r := old;
  end if;
  if v_was_active = v_is_active then return null; end if;
  perform private.change_feed_post_repost_total(r.original_post_id, v_is_active);
  if v_is_active and exists (select from public.profiles where id = r.author_id) then
    s := private.lock_recommendation_user(r.author_id);
    insert into recsys.social_feedback(user_id, post_id, post_version, epoch, kind, entity_id)
      values (r.author_id, r.original_post_id, r.original_version, s.epoch, 'repost', r.id)
      on conflict do nothing;
  else
    delete from recsys.social_feedback where user_id = r.author_id and kind = 'repost' and entity_id = r.id;
  end if;
  return null;
end;
$$;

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
    'comment_count', coalesce(comments.comment_count, 0),
    'comment_count_revision', coalesce(comments.comment_count_revision, 0),
    'repost_count', coalesce(reposts.repost_count, 0),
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
  left join feed.post_comment_totals comments on comments.post_id = p.id
  left join feed.post_repost_totals reposts on reposts.post_id = p.id
  where a.id = p.author_id;
$$;

create or replace function private.feed_post_json_depth(p feed.posts, depth integer)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  viewer uuid := auth.uid();
  result jsonb;
  original feed.posts%rowtype;
  visible_original jsonb;
  context jsonb;
begin
  if depth > 4 or not private.feed_post_accessible(viewer, p) then
    return null;
  end if;

  result := private.base_feed_post_json(p);
  -- The outer feed and detail RPCs already project their own reaction state.
  -- Nested rows carry only display state. An action still needs its own receipt.
  if depth > 0 then
    result := result || jsonb_build_object(
      'action_version', coalesce((
        select version from recsys.post_action_versions
        where user_id = viewer and post_id = p.id
      ), 0),
      'liked', exists(
        select 1 from feed.post_likes where user_id = viewer and post_id = p.id
      )
    );
  end if;

  if p.is_repost then
    select * into original from feed.posts where id = p.original_post_id;
    visible_original := private.feed_post_json_depth(original, depth + 1);
    result := result || jsonb_build_object('original', visible_original);
  end if;

  select coalesce(jsonb_agg(to_jsonb(chosen)), '[]') into context
  from (
    select r.id repost_id, r.author_id, u.username, r.created_at
    from feed.reposts r join public.profiles u on u.id = r.author_id
    where r.original_post_id = p.id and not r.is_quote
      and r.deleted_at is null and r.moderation_status = 'allowed'
      and r.author_id <> viewer
      and (
        exists(
          select 1 from public.friendships f
          where f.user_one_id = least(viewer, r.author_id)
            and f.user_two_id = greatest(viewer, r.author_id)
        ) or exists(
          select 1 from feed.author_follows f
          where f.follower_id = viewer and f.author_id = r.author_id and f.following
        )
      )
      and private.feed_post_visible(viewer, r.author_id, r.audience)
    order by r.created_at desc, r.id
    limit 3
  ) chosen;

  return result || jsonb_build_object(
    'author_relationship', private.feed_follow_state_json(viewer, p.author_id),
    'is_repost', p.is_repost,
    'reposted_by', context,
    'my_repost', (
      select jsonb_build_object('id', r.id, 'version', r.version)
      from feed.reposts r
      where r.author_id = viewer
        and r.original_post_id = case
          when p.is_repost and p.text = '' then
            case when visible_original is not null then p.original_post_id end
          else p.id
        end
        and not r.is_quote
        and r.deleted_at is null and r.moderation_status = 'allowed'
    )
  );
end;
$$;

create or replace function private.create_feed_comment_impl(requested_id uuid,requested_post uuid,requested_text text,requested_reply_to uuid)
returns jsonb language plpgsql security definer set search_path=''as $$
declare p feed.posts%rowtype;c feed.comments%rowtype;target feed.comments%rowtype;root uuid;result jsonb;
 fingerprint jsonb:=jsonb_build_array(requested_post,requested_text,requested_reply_to);
begin
 perform private.require_social_account();perform private.consume_social_quota('comment_create_request');
 if requested_id is null or requested_post is null or requested_text is null or char_length(requested_text)not between 1 and 200
 or requested_text!~'[^[:space:]]'then raise exception using errcode='22023',message='invalid_comment';end if;
 perform private.lock_recommendation_user(auth.uid());
 perform pg_advisory_xact_lock(hashtextextended('comment-create:'||requested_id::text,0));
 select * into p from feed.posts where id=requested_post for share;
 if not found or not private.feed_post_accessible(auth.uid(),p)then raise exception using errcode='PT404',message='post_not_found';end if;
 select * into c from feed.comments where id=requested_id;
 if found then
  if c.author_id is distinct from auth.uid()or c.creation_request<>fingerprint then raise exception using errcode='23505',message='comment_id_conflict';end if;
 else
  root:=requested_id;
  if requested_reply_to is not null then
   select * into target from feed.comments where id=requested_reply_to and post_id=p.id for share;
   if not found then raise exception using errcode='22023',message='invalid_comment_thread';end if;
   if target.moderation_status<>'allowed'or exists(select 1 from feed.reported_content_hides where user_id=auth.uid()and target_type='comment'and target_id=target.id)
   or(target.author_id is not null and(private.is_account_globally_banned(target.author_id)or private.is_account_pending_deletion(target.author_id)
   or private.is_user_pair_blocked_impl(auth.uid(),target.author_id)))then raise exception using errcode='PT404',message='comment_not_found';end if;
   root:=target.root_id;
  end if;
  perform private.consume_social_quota('comment_create');
  insert into feed.comments(id,post_id,root_id,reply_to_id,author_id,text,post_version,creation_request)
  values(requested_id,p.id,root,requested_reply_to,auth.uid(),requested_text,p.version,fingerprint)returning * into c;
 end if;
 select body into result from private.feed_comment_rows(auth.uid(),array[c.id]);
 return result || private.feed_post_comment_totals_json(p.id);
end $$;

create or replace function private.mutate_feed_comment_impl(
  requested_id uuid, requested_comment uuid, expected_version integer,
  requested_text text, deleting boolean
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c feed.comments%rowtype;
  p feed.posts%rowtype;
  result jsonb;
  fingerprint jsonb := jsonb_build_array(
    'comment_mutation', requested_comment, expected_version, requested_text, deleting
  );
begin
  perform private.require_social_account();
  perform private.consume_social_quota(case when deleting then 'comment_delete' else 'comment_edit' end);
  if deleting is null or expected_version is null or expected_version < 1 or
     (not deleting and (requested_text is null or char_length(requested_text) not between 1 and 200
       or requested_text !~ '[^[:space:]]')) then
    raise exception using errcode = '22023', message = 'invalid_comment';
  end if;

  perform private.lock_recommendation_user(auth.uid());
  result := private.replay_recommendation_action(auth.uid(), requested_id, fingerprint);
  if result is not null then return result; end if;

  select post.* into p from feed.comments subject
    join feed.posts post on post.id = subject.post_id
    where subject.id = requested_comment for share of post;
  if not found or not private.feed_post_accessible(auth.uid(), p) then
    raise exception using errcode = 'PT404', message = 'comment_not_found';
  end if;
  select * into c from feed.comments where id = requested_comment and author_id = auth.uid() for update;
  if not found then raise exception using errcode = 'PT404', message = 'comment_not_found'; end if;
  if c.version <> expected_version then
    raise exception using errcode = 'PT409', message = 'comment_version_conflict';
  end if;
  if not deleting and (c.deleted_at is not null or c.moderation_status <> 'allowed') then
    raise exception using errcode = '22023', message = 'comment_unavailable';
  end if;

  if deleting and c.deleted_at is null then
    update feed.comments set text = '', deleted_at = statement_timestamp(),
      updated_at = statement_timestamp(), version = version + 1 where id = c.id returning * into c;
  elsif not deleting and c.text <> requested_text then
    update feed.comments set text = requested_text, version = version + 1,
      updated_at = statement_timestamp() where id = c.id returning * into c;
  end if;
  result := jsonb_build_object('id', c.id, 'version', c.version, 'deleted', c.deleted_at is not null,
    'request_id', requested_id, 'replayed', false);

  if deleting then
    result := result || private.feed_post_comment_totals_json(c.post_id);
  end if;
  insert into recsys.action_requests(user_id, id, payload, response)
    values (auth.uid(), requested_id, fingerprint, result);
  return result;
end $$;

-- Keep the recommendation worker's repost signal on the authoritative rows.

create or replace function recsys.load_refresh_candidates(viewer uuid, requested_lease uuid, requested_epoch integer,
  requested_model text, requested_profile jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb;
begin
  perform private.require_refresh_lease(viewer,requested_lease);
  if not exists(select 1 from recsys.user_states where user_id=viewer and epoch=requested_epoch) then return '[]'::jsonb; end if;
  if jsonb_typeof(requested_profile)<>'array' or jsonb_array_length(requested_profile)>8 then
    raise exception using errcode='22023',message='invalid_profile'; end if;
  with social as materialized(
    select case when f.user_one_id=viewer then f.user_two_id else f.user_one_id end author_id
      from public.friendships f where f.user_one_id=viewer or f.user_two_id=viewer
  ), followed as materialized(
    select author_id from feed.author_follows where follower_id=viewer and following
      and private.feed_follow_user_visible(viewer,author_id)
  ), affinity as materialized(
    select distinct author_id from(
      (select p.author_id from feed.post_likes l join feed.posts p on p.id=l.post_id and p.version=l.post_version
        where l.user_id=viewer and l.epoch=requested_epoch and l.created_at>statement_timestamp()-interval '30 days'
          and p.deleted_at is null and p.moderation_status='allowed'and private.feed_post_visible(viewer,p.author_id,p.audience)
        order by l.created_at desc,l.post_id limit 100)
      union all
      (select p.author_id from recsys.daily_exposures e join feed.posts p on p.id=e.post_id and p.version=e.post_version
        where e.user_id=viewer and e.epoch=requested_epoch and e.engaged_at>statement_timestamp()-interval '7 days'
          and(e.active_ms>=5000 or e.opened)and p.deleted_at is null and p.moderation_status='allowed'and private.feed_post_visible(viewer,p.author_id,p.audience)
        order by e.engaged_at desc,e.post_id limit 100)
      union all
      (select p.author_id from recsys.social_feedback f join feed.posts p on p.id=f.post_id and p.version=f.post_version
       where f.user_id=viewer and f.epoch=requested_epoch and f.created_at>statement_timestamp()-interval '30 days'
       and private.social_feedback_allowed(viewer,f)and private.feed_post_accessible(viewer,p)
       order by f.created_at desc,f.post_id limit 100)
    )evidence where private.feed_post_visible(viewer,author_id,'friends')or private.feed_post_visible(viewer,author_id,'public')
    order by author_id limit 20
  ), seen as materialized(select post_id,max(last_seen_at)at from recsys.daily_exposures
    where user_id=viewer and last_seen_at>statement_timestamp()-interval '24 hours' group by post_id),
  topics as materialized(
    select (c->>'vector')::extensions.vector(384) embedding from jsonb_array_elements(requested_profile)c
      where not(c->>'negative')::boolean
  ), pool as (
    (select id,'fresh'::text source from feed.posts where created_at>statement_timestamp()-interval '7 days' and author_id<>viewer
      and deleted_at is null and moderation_status='allowed' and not (is_repost and text='') and not exists(select 1 from seen where seen.post_id=feed.posts.id)
      order by created_at desc,id limit 300)
    union all
    (select p.id,'social' from social s join feed.posts p on p.author_id=s.author_id
      where p.created_at>statement_timestamp()-interval '7 days' and p.deleted_at is null and p.moderation_status='allowed'
      and not (p.is_repost and p.text='')
      order by p.created_at desc,p.id limit 200)
    union all
    (select p.id,'following' from followed f cross join lateral(
      select post.id,post.created_at from feed.posts post where post.author_id=f.author_id
        and post.created_at>statement_timestamp()-interval '7 days'
        and post.deleted_at is null and post.moderation_status='allowed' and not (post.is_repost and post.text='')
      order by post.created_at desc,post.id limit 10)p
      order by p.created_at desc,p.id limit 200)
    union all
    (select p.id,'author_affinity' from affinity a cross join lateral(
      select id,created_at from feed.posts where author_id=a.author_id and deleted_at is null and moderation_status='allowed'
        and not (is_repost and text='')
        and created_at>statement_timestamp()-interval '7 days'order by created_at desc,id limit 10
    )p order by p.created_at desc,p.id limit 150)
    union all
    (select p.id,'popular' from (select st.post_id,st.quality from recsys.post_statistics st
      where not exists(select 1 from feed.reposts repost where repost.id=st.post_id and not repost.is_quote)
      order by st.quality desc,st.post_id limit 500)st join feed.posts p on p.id=st.post_id
      where p.created_at>statement_timestamp()-interval '7 days' and p.deleted_at is null and p.moderation_status='allowed'
      and not (p.is_repost and p.text='')
      order by st.quality desc,p.id limit 150)
    union all
    (select p.id,'discovery' from (select * from feed.posts where author_id<>viewer and deleted_at is null and moderation_status='allowed'
      and not (is_repost and text='')
      and created_at>statement_timestamp()-interval '7 days'order by created_at desc,id limit 1000)p left join recsys.author_statistics coverage on coverage.author_id=p.author_id
      where p.created_at>statement_timestamp()-interval '7 days' and p.deleted_at is null and p.moderation_status='allowed'
      and not (p.is_repost and p.text='')
      and coalesce(coverage.viewers,0)<20 and coalesce(coverage.impressions,0)<200 and not exists(select 1 from seen where seen.post_id=p.id)
      order by p.created_at desc,p.id limit 150)
    union all
    (select p.id,'read_fallback' from seen join feed.posts p on p.id=seen.post_id
      where p.created_at>statement_timestamp()-interval '7 days' and p.deleted_at is null and p.moderation_status='allowed'
      and not (p.is_repost and p.text='')
      order by seen.at,p.id limit 200)
    union all
    select found.post_id,'semantic' from topics t cross join lateral(
      select em.post_id from recsys.post_embeddings em where em.model=requested_model
        order by em.embedding operator(extensions.<=>) t.embedding limit 100
    )found
    union all
    (select r.original_post_id,'friends_repost'from social f join feed.reposts r on r.author_id=f.author_id
     where not r.is_quote and r.deleted_at is null and r.moderation_status='allowed'
     and r.created_at>statement_timestamp()-interval '7 days'and private.feed_post_visible(viewer,r.author_id,r.audience)
     order by r.created_at desc,r.id limit 200)
    union all
    (select p.id,'nearby' from (
      select post.id,post.latitude,post.longitude,l.latitude origin_lat,l.longitude origin_lon
      from public.user_locations l join feed.posts post on post.latitude is not null
      where l.user_id=viewer and l.updated_at>statement_timestamp()-interval '12 hours'
        and post.created_at>statement_timestamp()-interval '7 days'and post.author_id<>viewer
        and post.deleted_at is null and post.moderation_status='allowed'
        and post.latitude between l.latitude-degrees(50000.0/6371000)and l.latitude+degrees(50000.0/6371000)
        and(abs(post.longitude-l.longitude)<=private.feed_geo_longitude_delta(l.latitude,50000)
          or abs(post.longitude-l.longitude)>=360-private.feed_geo_longitude_delta(l.latitude,50000))
      order by post.created_at desc,post.id limit 500
    )p where private.feed_geo_distance(p.latitude,p.longitude,p.origin_lat,p.origin_lon)<=50000 limit 50)
  ), ids as materialized(select id,array_agg(distinct source order by source) sources from pool group by id),
  -- Fence the bounded retrieval result before applying expensive per-post
  -- permissions. Otherwise the planner may scan/check every post first, then
  -- repeatedly join that result to each candidate under a poor row estimate.
  candidate_posts as materialized(select p.* from ids join feed.posts p on p.id=ids.id),
  authors as materialized(
    select distinct p.author_id,p.audience from candidate_posts p
  ), allowed as materialized(select a.* from authors a where private.feed_post_visible(viewer,a.author_id,a.audience)),
  candidates as (
    select p.id,p.author_id,p.version,p.created_at,coalesce(em.embedding::text,'') vector,ids.sources,
      (exists(select 1 from social where author_id=p.author_id)or exists(select 1 from affinity where author_id=p.author_id)or exists(select 1 from followed where author_id=p.author_id)or 'friends_repost'=any(ids.sources)) social,'nearby'=any(ids.sources)nearby,coalesce(st.impressions,0)impressions,
      coalesce(st.likes,0)likes,
      coalesce((select t.repost_count from feed.post_repost_totals t where t.post_id=p.id),0)reposts,
      coalesce(coverage.impressions,0)author_impressions,coalesce(coverage.viewers,0)author_viewers,seen.at is not null seen
    from ids join candidate_posts p on p.id=ids.id join allowed a on a.author_id=p.author_id and a.audience=p.audience
    left join recsys.post_embeddings em on em.post_id=p.id and em.post_version=p.version and em.model=requested_model
    left join recsys.post_statistics st on st.post_id=p.id left join recsys.author_statistics coverage on coverage.author_id=p.author_id left join seen on seen.post_id=p.id
    where p.author_id<>viewer and not (p.is_repost and p.text='') and private.feed_post_accessible(viewer,p)
      and p.created_at>statement_timestamp()-interval '7 days'
      and not exists(select 1 from recsys.hidden_authors h where h.user_id=viewer and h.author_id=p.author_id)
      and not exists(select 1 from recsys.semantic_suppressions h where h.user_id=viewer and h.post_id=p.id)
    order by p.id limit 1200
  )select coalesce(jsonb_agg(to_jsonb(c)order by c.id),'[]'::jsonb)into result from candidates c;
  return result;
end $$;

create or replace function recsys.load_vision_candidates(viewer uuid, requested_lease uuid, requested_epoch integer, use_text boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb; text_model text;
begin
    perform private.require_refresh_lease(viewer,requested_lease);
    if not exists(
        select 1 from recsys.vision_settings s
        join recsys.refresh_jobs j on j.user_id=viewer and j.lease=requested_lease
            and j.vision_rollout_generation=s.rollout_generation
        where private.vision_serves_viewer(viewer,s.rollout_mode)
    )
       or not exists(select 1 from recsys.user_states where user_id=viewer and epoch=requested_epoch)
    then return null; end if;
    if use_text then
        text_model:=recsys.pipeline_contract()->>'embedding_model';
    end if;

    with signals as (
        (select l.post_id,l.post_version,l.created_at at,2.0::float8 weight from feed.post_likes l
         where l.user_id=viewer and l.epoch=requested_epoch and l.created_at>statement_timestamp()-interval '7 days'
         order by l.created_at desc,l.post_id limit 24)
        union all
        (select e.post_id,e.post_version,e.engaged_at,1.0 from recsys.daily_exposures e
         where e.user_id=viewer and e.epoch=requested_epoch and (e.opened or e.active_ms>=5000)
           and e.engaged_at>statement_timestamp()-interval '7 days' order by e.last_seen_at desc,e.post_id limit 24)
        union all
        (select f.post_id,f.post_version,f.created_at,1.5 from recsys.social_feedback f
         where f.user_id=viewer and f.epoch=requested_epoch and f.created_at>statement_timestamp()-interval '7 days'
           and private.social_feedback_allowed(viewer,f) order by f.created_at desc,f.post_id limit 24)
        union all
        (select h.post_id,h.post_version,h.created_at,-3.0 from recsys.semantic_suppressions h
         where h.user_id=viewer and h.epoch=requested_epoch order by h.created_at desc,h.post_id limit 24)
    ), recent as materialized (
        select post_id,post_version,max(at) at,case when min(weight)<0 then -3.0 else max(weight) end weight
        from signals group by post_id,post_version order by max(at) desc,post_id limit 24
    ), evidence as materialized (
        select g.post_id,g.post_version,g.at,g.weight,extensions.l2_normalize(images.embedding) embedding
        from recent g join feed.posts p on p.id=g.post_id and p.version=g.post_version
        cross join lateral(
            select extensions.avg(u.embedding) embedding from (
                select distinct on(e.source_sha) e.embedding from recsys.vision_embeddings e
                join feed.photo_uploads a on a.id=e.photo_id and a.state='attached' and a.sha256=e.source_sha
                where e.post_id=p.id order by e.source_sha,e.photo_id limit 3
            )u
        )images
        where p.author_id<>viewer and private.vision_post_eligible(p) and private.feed_post_accessible(viewer,p)
          and not exists(select 1 from recsys.hidden_authors h where h.user_id=viewer and h.author_id=p.author_id)
          and extensions.vector_norm(images.embedding)>0
    ), profile as materialized (
        select extensions.l2_normalize(extensions.avg(embedding)) filter_embedding, weight<0 negative
        from evidence group by weight<0
    ), nearest as materialized (
        select match.* from profile t cross join lateral(
            select e.photo_id,e.post_id,e.source_sha,e.embedding,
                e.embedding operator(extensions.<=>) t.filter_embedding distance
            from recsys.vision_embeddings e
            order by e.embedding operator(extensions.<=>) t.filter_embedding limit 96
        )match where not t.negative and extensions.vector_norm(t.filter_embedding)>0
    ), scored as materialized (
        -- Similarity 0.62 is near the corpus background p95; 0.79 is
        -- near the within-topic p75. Keep the resulting visual score bounded.
        select n.post_id,max(greatest(0,least(1,(.38-n.distance)/.17))
             * (1-coalesce((select greatest(0,least(1,(.38-(n.embedding operator(extensions.<=>) t.filter_embedding))/.17))
                from profile t where t.negative and extensions.vector_norm(t.filter_embedding)>0),0))) similarity
        from nearest n join feed.photo_uploads u on u.id=n.photo_id and u.state='attached' and u.sha256=n.source_sha
        group by n.post_id
    ), items as materialized (
        select p.id,p.author_id,p.version,p.created_at,s.similarity,
          coalesce(st.impressions,0) impressions,coalesce(st.likes,0) likes,
          coalesce((select t.repost_count from feed.post_repost_totals t where t.post_id=p.id),0) reposts,
          coalesce(reach.impressions,0) author_impressions,coalesce(reach.viewers,0) author_viewers,
          exists(select 1 from recsys.daily_exposures x where x.user_id=viewer and x.post_id=p.id
            and x.last_seen_at>statement_timestamp()-interval '24 hours') seen
        from scored s join feed.posts p on p.id=s.post_id
        left join recsys.post_statistics st on st.post_id=p.id
        left join recsys.author_statistics reach on reach.author_id=p.author_id
        where s.similarity>0 and (use_text or p.text='') and p.author_id<>viewer
          and private.vision_post_eligible(p) and private.feed_post_accessible(viewer,p)
          and not exists(select 1 from evidence e where e.post_id=p.id)
          and not exists(select 1 from recsys.hidden_authors h where h.user_id=viewer and h.author_id=p.author_id)
          and not exists(select 1 from recsys.semantic_suppressions h where h.user_id=viewer and h.post_id=p.id)
        order by s.similarity desc,p.id limit 32
    )
    -- Read the E5 vector of at most 32 selected candidates via the existing
    -- post/version/model key. Older callers only receive photo-only candidates.
    select jsonb_build_object('items',coalesce((
        select jsonb_agg(to_jsonb(i)||jsonb_build_object('vector',em.embedding::text) order by i.similarity desc,i.id)
        from items i left join recsys.post_embeddings em
          on em.post_id=i.id and em.post_version=i.version and em.model=text_model
    ),'[]'),
        'evidence',coalesce((select jsonb_agg(jsonb_build_object('post_id',e.post_id,'post_version',e.post_version) order by e.post_id) from evidence e),'[]'),
        'fence',coalesce((select jsonb_agg(jsonb_build_object('photo_id',v.photo_id,'sha',v.source_sha) order by v.photo_id)
            from recsys.vision_embeddings v
            join feed.photo_uploads u on u.id=v.photo_id and u.draft_id=v.post_id
              and u.state='attached' and u.sha256=v.source_sha
            where v.post_id in(select e.post_id from evidence e union select i.id from items i)),'[]'))
    into result;
    return result;
end $$;

-- Drain legacy writers before copying their last committed totals. Lock
-- parents first to keep cascades from waiting on the child tables during copy.
lock table feed.posts in share mode;
lock table feed.comments in share row exclusive mode;
lock table feed.reposts in share mode;

-- PostgreSQL runs equivalent row triggers by name. Take the shared counter
-- lock after the feedback and inbox triggers have finished.
create trigger post_comment_total
after insert or delete or update of deleted_at, moderation_status, author_id on feed.comments
for each row execute function private.capture_feed_post_comment_total();

-- Keep the old columns as a cutover snapshot. Current totals come from the
-- dedicated rows, and the ranking table still holds likes, views and quality.
insert into feed.post_comment_totals(post_id, comment_count, comment_count_revision)
select post_id, comment_count, comment_count_revision
from recsys.post_statistics where comment_count <> 0 or comment_count_revision <> 0;

insert into feed.post_repost_totals(post_id, repost_count)
select post_id, reposts from recsys.post_statistics where reposts <> 0;

commit;
