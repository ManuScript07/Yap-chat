set local lock_timeout = '2s';

create or replace function private.feed_inbox_visible_events(
  p_viewer uuid, p_group feed.inbox_groups, p_post feed.posts, p_subject feed.comments,
  p_cutoff timestamptz, p_only_unseen boolean, p_limit integer
) returns table(event_id bigint, occurred_at timestamptz, actor_id uuid, unseen boolean,
  destination_id uuid, comment_id uuid, excerpt text)
language sql stable set search_path = '' as $$
  -- The function's settings prevent inlining. Give the generic plan a branch
  -- with an explicit unread predicate so it can still use the pending index.
  with eligible as not materialized (
    select e.id, e.created_at, e.actor_id, e.seen, visible.*
    from feed.inbox_events e
    -- PK lookups return at most one visible row for each event. This lets
    -- each branch stop its ordered scan after enough visible results.
    cross join lateral (
      select coalesce(repost.post_id, p_post.id) as destination_id,
        coalesce(comment.id, p_subject.id) as comment_id,
        left(coalesce(comment.text, p_subject.text), 120) as excerpt
      from (values (e.actor_id)) actor(id)
      left join public.profiles a on a.id = actor.id
      left join feed.comments comment on p_group.kind in ('post_comment', 'comment_reply')
        and (comment.id, comment.post_id, comment.author_id) = (e.source_id, p_post.id, e.actor_id)
      left join feed.reposts repost on p_group.kind in ('post_repost', 'post_quote')
        and (repost.id, repost.original_post_id, repost.author_id) = (e.source_id, p_post.id, e.actor_id)
      left join feed.posts repost_post on repost_post.id = repost.post_id and repost_post.author_id = e.actor_id
      where (case when e.actor_id is null then p_group.kind in ('post_moderated', 'comment_moderated')
        else a.id is not null and not private.is_user_pair_blocked_impl(p_viewer, a.id)
          and not private.is_account_globally_banned(a.id)
          and not private.is_account_pending_deletion(a.id) end)
      and case p_group.kind
        when 'post_like' then coalesce((
          select l.created_at = e.source_at from feed.post_likes l
          where (l.user_id, l.post_id) = (e.actor_id, p_post.id)
        ), false)
        when 'comment_like' then coalesce((
          select l.created_at = e.source_at from feed.comment_likes l
          where (l.user_id, l.comment_id) = (e.actor_id, p_subject.id)
        ), false)
        when 'post_comment' then comment.id is not null and private.feed_comment_body_allowed(p_viewer, comment)
        when 'comment_reply' then comment.reply_to_id = p_subject.id and private.feed_comment_body_allowed(p_viewer, comment)
        when 'post_repost' then not repost.is_quote and repost.deleted_at is null
          and repost.moderation_status = 'allowed' and private.feed_post_accessible(p_viewer, repost_post)
        when 'post_quote' then repost.is_quote and repost.deleted_at is null
          and repost.moderation_status = 'allowed' and private.feed_post_accessible(p_viewer, repost_post)
        else p_group.kind in ('post_moderated', 'comment_moderated')
      end
      limit 1
    ) visible
    where e.recipient_id = p_viewer and e.group_id = p_group.id and e.created_at > p_cutoff
      and e.active is distinct from false
  ), events as (
    (select * from eligible where p_only_unseen is not false and not seen
      order by created_at desc, id desc limit p_limit)
    union all
    (select * from eligible where p_only_unseen is false
      order by created_at desc, id desc limit p_limit)
  )
  select id, created_at, actor_id, not seen, destination_id, comment_id, excerpt
  from events
  order by created_at desc, id desc;
$$;
