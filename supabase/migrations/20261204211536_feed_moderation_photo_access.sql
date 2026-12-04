begin;

create index feed_inbox_post_moderation_latest_idx
  on feed.inbox_groups (recipient_id, post_id, created_at desc, id desc)
  where kind = 'post_moderated';

-- The current decision governs the live hidden post. An older notice cannot
-- authorize a later hide, and a removed post has no review media.
create function private.feed_moderation_photo_post_id(p_decision uuid)
returns uuid language sql stable security definer set search_path = '' as $$
  select p.id
  from feed.inbox_groups g
  join feed.inbox_moderation_details d on d.group_id = g.id
  join feed.posts p on p.id = g.post_id and p.author_id = g.recipient_id
  where g.subject_id = p_decision and g.kind = 'post_moderated'
    and g.recipient_id = auth.uid() and d.allow_excerpt
    and not private.is_account_globally_banned(g.recipient_id)
    and not private.is_account_pending_deletion(g.recipient_id)
    and p.moderation_status = 'hidden' and p.deleted_at is null
    and g.created_at >= p.updated_at
    and g.created_at > statement_timestamp() - interval '30 days'
    and not exists (
      select from feed.inbox_groups newer
      where newer.recipient_id = g.recipient_id and newer.post_id = g.post_id
        and newer.kind = 'post_moderated' and (newer.created_at, newer.id) > (g.created_at, g.id)
    );
$$;

create function private.feed_moderation_thumbnail_read_allowed(p_path text)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare
  v_header text := nullif(current_setting('request.headers', true), '')::jsonb ->> 'x-yap-moderation-decision';
  v_post uuid;
begin
  if auth.uid() is null or v_header is null or char_length(v_header) <> 36
      or not pg_input_is_valid(v_header, 'uuid') then
    return false;
  end if;
  v_post := private.feed_moderation_photo_post_id(v_header::uuid);
  if v_post is null then return false; end if;

  return exists (
    select from feed.photo_uploads u where u.thumbnail_path = p_path and u.draft_id = v_post
      and u.state = 'attached'
  );
end;
$$;

revoke all on function private.feed_moderation_photo_post_id(uuid),
  private.feed_moderation_thumbnail_read_allowed(text)
  from public, anon, authenticated, service_role, yap_recommendation_worker,
    yap_feed_media_worker, yap_feed_vision_worker, yap_recommendation_exporter;
grant execute on function private.feed_moderation_thumbnail_read_allowed(text) to authenticated;

-- The regular feed policy stays intact. The review route has no list, signing,
-- original-file, upload, or delete access.
create policy feed_moderation_thumbnail_read on storage.objects
  for select to authenticated using (
    bucket_id = 'feed-media'
    and storage.allow_only_operation('object.get_authenticated')
    and private.feed_moderation_thumbnail_read_allowed(name)
  );

create or replace function private.get_feed_inbox_moderation_impl(requested_decision uuid)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_viewer uuid := auth.uid();
  v_result jsonb;
begin
  perform private.require_social_account();
  if requested_decision is null then
    raise exception using errcode = '22023', message = 'invalid_feed_moderation_decision';
  end if;
  perform private.consume_social_quota('inbox_read');

  select jsonb_strip_nulls(jsonb_build_object(
      'material_id', e.source_id,
      'material_kind', coalesce(d.material_kind, case when g.kind = 'post_moderated' then 'post' else 'comment' end),
      'reason_code', coalesce(d.reason_code, 'rules_violation'),
      'decided_at', e.created_at,
      'published_at', coalesce(d.published_at, p.created_at, c.created_at),
      'photo_count', coalesce(d.photo_count, p.photo_count),
      'excerpt', d.excerpt,
      'formatting', case when d.excerpt is not null and d.format_spans <> '[]'::jsonb
        then jsonb_build_object('version', 1, 'spans', d.format_spans) end,
      'author', jsonb_build_object('id', a.id, 'display_name', a.display_name,
        'username', a.username, 'avatar_url', a.avatar_url,
        'avatar_storage_path', a.avatar_storage_path, 'avatar_updated_at', a.avatar_updated_at),
      'review_photos', case when p.photo_count > 0 and p.id = private.feed_moderation_photo_post_id(requested_decision) then (
        select jsonb_agg(jsonb_build_object('id', photo.id, 'thumbnail_path', photo.thumbnail_path,
          'width', photo.width, 'height', photo.height) order by photo.position)
        from (
          select u.id, u.thumbnail_path, u.width, u.height, u.position
          from feed.photo_uploads u where u.draft_id = p.id and u.state = 'attached'
          order by u.position limit 3
        ) photo
      ) end,
      'state', case
        when (p.id is null and c.id is null) or p.deleted_at is not null or c.deleted_at is not null then 'removed'
        when coalesce(p.moderation_status, c.moderation_status) = 'allowed' then 'restored'
        else 'hidden'
      end
    )) into v_result
    from feed.inbox_groups g
    join public.profiles a on a.id = g.recipient_id
    join feed.inbox_events e on e.group_id = g.id and e.actor_id is null
    left join feed.inbox_moderation_details d on d.group_id = g.id
    left join feed.posts p on g.kind = 'post_moderated' and p.id = e.source_id and p.author_id = v_viewer
    left join feed.comments c on g.kind = 'comment_moderated' and c.id = e.source_id and c.author_id = v_viewer
    where g.subject_id = requested_decision and g.recipient_id = v_viewer
      and g.kind in ('post_moderated', 'comment_moderated')
      and g.created_at > statement_timestamp() - interval '30 days'
    order by e.id limit 1;

  perform private.require_social_account();
  return v_result;
end;
$$;

commit;
