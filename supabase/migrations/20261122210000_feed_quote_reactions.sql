create or replace function private.feed_post_json_depth(p feed.posts, depth integer)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  viewer uuid := auth.uid();
  result jsonb;
  original feed.posts%rowtype;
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
    result := result || jsonb_build_object(
      'original', private.feed_post_json_depth(original, depth + 1)
    );
  end if;

  select coalesce(jsonb_agg(to_jsonb(chosen)), '[]') into context
  from (
    select r.id repost_id, r.author_id, u.username, r.created_at
    from feed.reposts r join public.profiles u on u.id = r.author_id
    where r.original_post_id = p.id and r.post_id is null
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
      where r.author_id = viewer and r.original_post_id = p.id and r.post_id is null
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
