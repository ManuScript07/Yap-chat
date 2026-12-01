create function private.get_feed_comment_context_impl(requested_post uuid, requested_comment uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  viewer uuid := auth.uid();
  result jsonb;
begin
  perform private.require_social_account();
  if requested_post is null or requested_comment is null then
    raise exception using errcode = '22023', message = 'invalid_comment_context';
  end if;
  perform private.consume_social_quota('comment_read');

  with allowed_post as materialized (
    select p.id
    from feed.posts p
    where p.id = requested_post and private.feed_post_accessible(viewer, p)
  ), target as materialized (
    select c.id, c.root_id
    from feed.comments c
    join allowed_post p on p.id = c.post_id
    join feed.comments r on r.id = c.root_id
      and r.root_id = r.id and r.post_id = p.id
    where c.id = requested_comment and private.feed_comment_body_allowed(viewer, c)
  ), projected as materialized (
    select rows.id, rows.body
    from target
    cross join lateral private.feed_comment_rows(viewer, array[target.root_id, target.id]) rows
  )
  select case
    when not exists (select from allowed_post) then jsonb_build_object('post_unavailable', true)
    else (
      select jsonb_build_object(
        'root', root.body - 'reply_preview',
        'reply', case when target.id <> target.root_id then comment.body end
      )
      from target
      join projected root on root.id = target.root_id
      join projected comment on comment.id = target.id
      where comment.body ->> 'state' = 'active'
    )
  end into result;

  return result;
end;
$$;

create function public.get_feed_comment_context(requested_post uuid, requested_comment uuid)
returns jsonb
language sql
volatile
security invoker
set search_path = ''
as $$
  select private.get_feed_comment_context_impl(requested_post, requested_comment);
$$;

revoke all on function private.get_feed_comment_context_impl(uuid, uuid),
  public.get_feed_comment_context(uuid, uuid) from public, anon, authenticated,
  service_role, yap_recommendation_worker, yap_feed_media_worker, yap_feed_vision_worker,
  yap_recommendation_exporter;

grant execute on function private.get_feed_comment_context_impl(uuid, uuid),
  public.get_feed_comment_context(uuid, uuid) to authenticated;
