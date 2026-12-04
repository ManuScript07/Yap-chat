begin;

alter table feed.inbox_moderation_details
  add column format_spans jsonb not null default '[]'::jsonb,
  add constraint inbox_moderation_details_format_policy check (
    jsonb_typeof(format_spans) = 'array' and (excerpt is not null or format_spans = '[]'::jsonb)
  );

create function private.capture_moderation_preview_format()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.excerpt is null then
    new.format_spans := '[]'::jsonb;
  elsif tg_op = 'INSERT' and new.material_kind <> 'comment' then
    -- Store the style of the approved snapshot, independently of later edits
    -- or deletion of the source. Never copy formatting from a different body.
    select p.format_spans into new.format_spans
    from feed.inbox_groups g join feed.inbox_events e on e.group_id = g.id
    join feed.posts p on p.id = e.source_id and p.author_id = g.recipient_id
    where g.id = new.group_id and g.kind = 'post_moderated' and e.actor_id is null
      and p.text = new.excerpt;
    new.format_spans := coalesce(new.format_spans, '[]'::jsonb);
  end if;
  return new;
end;
$$;

create trigger feed_inbox_moderation_preview_format
  before insert or update of excerpt on feed.inbox_moderation_details
  for each row execute function private.capture_moderation_preview_format();

revoke all on function private.capture_moderation_preview_format()
  from public, anon, authenticated, service_role, yap_recommendation_worker,
    yap_feed_media_worker, yap_feed_vision_worker, yap_recommendation_exporter;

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
