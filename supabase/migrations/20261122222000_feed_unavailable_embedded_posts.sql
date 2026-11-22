-- Each publication owns its visibility and interactions. Follow references
-- only when projecting an attachment or checking whether it can be shared.
create or replace function private.feed_post_accessible(
  viewer uuid, p feed.posts, recommended boolean default false
)
returns boolean language sql stable security definer set search_path = ''
as $$
  select p.id is not null and p.deleted_at is null and p.moderation_status = 'allowed'
    and viewer is not null and exists(select 1 from public.profiles where id = viewer)
    and not private.is_account_globally_banned(viewer)
    and not private.is_account_pending_deletion(viewer)
    and private.feed_post_visible(viewer, p.author_id, p.audience)
    and not exists(
      select 1 from feed.reported_content_hides
      where user_id = viewer and target_type = 'post' and target_id = p.id
    )
    and (not recommended or (
      not exists(
        select 1 from recsys.hidden_authors where user_id = viewer and author_id = p.author_id
      )
      and not exists(
        select 1 from recsys.semantic_suppressions where user_id = viewer and post_id = p.id
      )
    ));
$$;

-- Creation still requires access to every reference in the candidate chain.
create function private.feed_post_chain_accessible(viewer uuid, p feed.posts)
returns boolean language plpgsql stable security definer set search_path = ''
as $$
declare
  current_post feed.posts%rowtype := p;
  visited uuid[] := '{}';
begin
  for depth in 0..4 loop
    if not private.feed_post_accessible(viewer, current_post)
        or current_post.id = any(visited) then
      return false;
    end if;
    if not current_post.is_repost then return true; end if;
    visited := array_append(visited, current_post.id);
    select * into current_post from feed.posts where id = current_post.original_post_id;
  end loop;
  return false;
end;
$$;
revoke all on function private.feed_post_chain_accessible(uuid, feed.posts)
  from public, anon, authenticated, yap_recommendation_worker, yap_feed_media_worker;

create or replace function private.create_feed_repost_impl(requested_id uuid,requested_original uuid,requested_text text,requested_audience text,requested_language text, requested_formatting jsonb)
returns jsonb language plpgsql security definer set search_path=''as $$
declare p feed.posts%rowtype;original feed.posts%rowtype;r feed.reposts%rowtype;depth integer:=0; spans jsonb;
 fingerprint jsonb:=jsonb_build_array(requested_original,requested_text,requested_audience,requested_language);
begin
 perform private.require_social_account();perform private.consume_feed_quota('post_create_request');
 if requested_id is null or requested_original is null or requested_id=requested_original or requested_text is null or char_length(requested_text)>1000
 or(requested_text<>''and requested_text!~'[^[:space:]]')or requested_audience is null or requested_audience not in('public','friends')
 or requested_language is null or requested_language not in('ru','en')then raise exception using errcode='22023',message='invalid_repost';end if;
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
  perform private.consume_feed_quota('post_create');
  insert into feed.posts(id,author_id,text,audience,language,creation_request,is_repost,original_post_id,format_spans)
  values(requested_id,auth.uid(),requested_text,requested_audience,requested_language,fingerprint,true,original.id,spans);
  insert into feed.reposts(id,author_id,original_post_id,original_version,post_id,audience,creation_request,is_quote)
  values(requested_id,auth.uid(),original.id,original.version,requested_id,requested_audience,fingerprint,requested_text<>'')returning * into r;
 end if;
 select * into original from feed.posts where id=r.original_post_id;
 if not private.feed_post_chain_accessible(auth.uid(),original)then raise exception using errcode='PT404',message='post_not_found';end if;
 return jsonb_build_object('id',r.id,'post_id',r.post_id,'original_post_id',r.original_post_id,'version',r.version,'created_at',r.created_at,'is_quote',r.is_quote);
end $$;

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
    ),
    'comment_count', coalesce((
      select comment_count from recsys.post_statistics where post_id = p.id
    ), 0),
    'repost_count', coalesce((
      select reposts from recsys.post_statistics where post_id = p.id
    ), 0)
  );
end;
$$;
