begin;

-- Keep the operator record and replay key after the inbox snapshot expires.
-- The report ID is a historical reference. Report retention is independent.
create table private.feed_moderation_removals (
  decision_id uuid primary key,
  target_type text not null check (target_type in ('post', 'comment')),
  target_id uuid not null,
  reason_code text not null check (reason_code in ('rules_violation', 'spam', 'harassment', 'privacy')),
  allow_excerpt boolean not null,
  operator_name text not null check (char_length(btrim(operator_name)) between 1 and 128),
  report_id uuid,
  decided_at timestamptz not null,
  unique (target_type, target_id)
);

alter table private.feed_moderation_removals enable row level security;
revoke all on private.feed_moderation_removals
  from public, anon, authenticated, service_role, yap_recommendation_worker,
    yap_feed_media_worker, yap_feed_vision_worker, yap_recommendation_exporter;

create function private.apply_feed_moderation(
  p_decision uuid, p_type text, p_target uuid, p_reason text, p_allow_excerpt boolean,
  p_remove boolean, p_operator text, p_report uuid
) returns boolean language plpgsql volatile security invoker set search_path = '' as $$
declare
  v_kind text;
  v_recipient uuid;
  v_notify boolean;
  v_post feed.posts%rowtype;
  v_comment feed.comments%rowtype;
  v_group uuid;
  v_existing_kind text;
  v_existing_target uuid;
  v_existing_reason text;
  v_existing_excerpt boolean;
  v_removal private.feed_moderation_removals%rowtype;
  v_operator text := btrim(p_operator);
  v_material_kind text := p_type;
  v_post_id uuid;
  v_published_at timestamptz;
  v_photo_count integer := 0;
  v_body text;
  v_decided_at timestamptz;
begin
  if p_decision is null or p_target is null or p_type is null or p_type not in ('post', 'comment')
      or p_reason is null or p_reason not in ('rules_violation', 'spam', 'harassment', 'privacy')
      or p_allow_excerpt is null or p_remove is null
      or (p_remove and (v_operator is null or char_length(v_operator) not between 1 and 128))
      or (not p_remove and (p_operator is not null or p_report is not null)) then
    raise exception using errcode = '22023', message = 'invalid_feed_moderation_decision';
  end if;

  v_kind := p_type || '_moderated';
  perform pg_advisory_xact_lock(hashtextextended('feed-moderation:' || p_decision::text, 0));
  select * into v_removal from private.feed_moderation_removals where decision_id = p_decision;
  if found then
    if not p_remove or (p_type, p_target, p_reason, p_allow_excerpt, v_operator, p_report) is distinct from
        (v_removal.target_type, v_removal.target_id, v_removal.reason_code, v_removal.allow_excerpt,
         v_removal.operator_name, v_removal.report_id) then
      raise exception using errcode = '22023', message = 'feed_moderation_decision_conflict';
    end if;
    return true;
  end if;

  select g.kind, e.source_id, coalesce(d.reason_code, 'rules_violation'),
    coalesce(d.allow_excerpt, false)
    into v_existing_kind, v_existing_target, v_existing_reason, v_existing_excerpt
    from feed.inbox_groups g join feed.inbox_events e on e.group_id = g.id
    left join feed.inbox_moderation_details d on d.group_id = g.id
    where g.subject_id = p_decision and g.kind in ('post_moderated', 'comment_moderated');
  if found then
    if p_remove or (v_kind, p_target, p_reason, p_allow_excerpt) is distinct from
        (v_existing_kind, v_existing_target, v_existing_reason, v_existing_excerpt) then
      raise exception using errcode = '22023', message = 'feed_moderation_decision_conflict';
    end if;
    return true;
  end if;

  if p_type = 'post' then
    select p.author_id into v_recipient from feed.posts p
    where p.id = p_target and p.deleted_at is null and (p_remove or p.moderation_status = 'allowed');
  else
    select c.author_id into v_recipient from feed.comments c
    where c.id = p_target and c.deleted_at is null and (p_remove or c.moderation_status = 'allowed');
  end if;
  if v_recipient is null then return false; end if;

  -- Follow account deletion's lock order. A busy profile fails before any write.
  select p.account_deletion_requested_at is null into v_notify
    from public.profiles p where p.id = v_recipient for share nowait;
  if not found then return false; end if;

  if p_report is not null and not exists (
    select from private.user_reports r where r.id = p_report and r.target_type = p_type
      and r.content_id = p_target and r.target_user_id = v_recipient
  ) then
    raise exception using errcode = '22023', message = 'feed_moderation_report_mismatch';
  end if;

  if p_type = 'post' then
    select * into v_post from feed.posts p
    where p.id = p_target and p.author_id = v_recipient and p.deleted_at is null
      and (p_remove or p.moderation_status = 'allowed') for no key update;
    if not found then return false; end if;

    v_post_id := v_post.id;
    v_published_at := v_post.created_at;
    v_photo_count := v_post.photo_count;
    if v_post.is_repost then
      v_material_kind := case when exists (
        select from feed.reposts r where r.post_id = v_post.id and r.is_quote
      ) then 'quote' else 'repost' end;
    end if;
    if p_allow_excerpt then v_body := v_post.text; end if;

    v_decided_at := clock_timestamp();
    if p_remove then
      update feed.posts set moderation_status = 'hidden', deleted_at = v_decided_at
      where id = v_post.id;
    else
      update feed.posts set moderation_status = 'hidden' where id = v_post.id;
    end if;
  else
    select * into v_comment from feed.comments c
    where c.id = p_target and c.author_id = v_recipient and c.deleted_at is null
      and (p_remove or c.moderation_status = 'allowed') for no key update;
    if not found then return false; end if;

    v_post_id := v_comment.post_id;
    v_published_at := v_comment.created_at;
    if p_allow_excerpt then v_body := v_comment.text; end if;

    v_decided_at := clock_timestamp();
    if p_remove then
      -- Keep the node so existing reply references remain valid. Hidden status
      -- also prevents new replies targeting this deleted node.
      update feed.comments set moderation_status = 'hidden', deleted_at = v_decided_at,
        text = '', creation_request = '[]'::jsonb, version = version + 1, updated_at = v_decided_at
      where id = v_comment.id;
    else
      update feed.comments set moderation_status = 'hidden',
        version = version + 1, updated_at = statement_timestamp()
      where id = v_comment.id;
    end if;
  end if;

  if p_remove then
    insert into private.feed_moderation_removals (
      decision_id, target_type, target_id, reason_code, allow_excerpt, operator_name, report_id, decided_at
    ) values (p_decision, p_type, p_target, p_reason, p_allow_excerpt, v_operator, p_report, v_decided_at);

    -- A stricter removal decision also applies to snapshots from past hides.
    -- Keep their original options for replay validation.
    if not p_allow_excerpt then
      update feed.inbox_moderation_details d set excerpt = null
      from feed.inbox_groups g join feed.inbox_events e on e.group_id = g.id
      where d.group_id = g.id and g.recipient_id = v_recipient and g.kind = v_kind
        and g.post_id = v_post_id and e.source_id = p_target and e.actor_id is null
        and d.excerpt is not null;
    end if;
  end if;

  if v_notify then
    perform private.record_feed_inbox_event(v_recipient, v_kind, p_decision,
      v_post_id, p_target, null, v_decided_at);
    select g.id into strict v_group
      from feed.inbox_groups g join feed.inbox_events e on e.group_id = g.id
      where g.subject_id = p_decision and g.recipient_id = v_recipient
        and g.kind = v_kind and e.actor_id is null and e.source_id = p_target;
    insert into feed.inbox_moderation_details (
      group_id, material_kind, reason_code, published_at, photo_count, allow_excerpt, excerpt
    ) values (v_group, v_material_kind, p_reason, v_published_at, v_photo_count, p_allow_excerpt, nullif(v_body, ''));
  end if;
  return true;
end;
$$;

create or replace function private.moderate_feed_content(
  p_decision uuid, p_type text, p_target uuid, p_reason text, p_allow_excerpt boolean default true
) returns boolean language sql volatile security invoker set search_path = '' as $$
  select private.apply_feed_moderation(p_decision, p_type, p_target, p_reason, p_allow_excerpt, false, null, null);
$$;

create function private.remove_feed_content(
  p_decision uuid, p_type text, p_target uuid, p_reason text, p_operator text,
  p_allow_excerpt boolean default true, p_report uuid default null
) returns boolean language sql volatile security invoker set search_path = '' as $$
  select private.apply_feed_moderation(p_decision, p_type, p_target, p_reason, p_allow_excerpt, true, p_operator, p_report);
$$;

revoke all on function private.apply_feed_moderation(uuid, text, uuid, text, boolean, boolean, text, uuid),
  private.remove_feed_content(uuid, text, uuid, text, text, boolean, uuid)
  from public, anon, authenticated, service_role, yap_recommendation_worker,
    yap_feed_media_worker, yap_feed_vision_worker, yap_recommendation_exporter;

-- Only removal by moderation retains a non-root placeholder. Ordinary deleted
-- replies still collapse. The child lookup uses the existing reply-target index.
create function private.feed_reply_has_placeholder(
  p_id uuid, p_root uuid, p_post uuid, p_deleted_at timestamptz, p_status text
)
returns boolean language sql stable security invoker set search_path = '' as $$
  select case when p_id <> p_root and p_deleted_at is not null and p_status = 'hidden' then exists (
    select from feed.comments child where child.reply_to_id = p_id
      and child.root_id = p_root and child.post_id = p_post
  ) else false end;
$$;

revoke all on function private.feed_reply_has_placeholder(uuid, uuid, uuid, timestamptz, text)
  from public, anon, authenticated, service_role, yap_recommendation_worker,
    yap_feed_media_worker, yap_feed_vision_worker, yap_recommendation_exporter;

create or replace function private.feed_comment_rows(viewer uuid, ids uuid[])
returns table(id uuid, body jsonb) language sql stable security definer set search_path = '' as $$
  with chosen as materialized (
    select * from feed.comments where id = any(ids)
  ), previews as materialized (
    select root.id as root_id, probe.visible_ids[1] as reply_id,
      case when cardinality(probe.visible_ids) > 1 then true
           when cardinality(probe.visible_ids) = 1 and probe.has_placeholder then true
           when probe.scanned < 9 then false
           else null end as has_more_replies
    from chosen root
    join feed.comment_statistics stats on stats.comment_id = root.id and stats.replies > 0
    cross join lateral (
      with candidates as materialized (
        select c as comment, c.id, c.created_at
        from feed.comments c
        where c.root_id = root.id and c.id <> c.root_id
        order by c.created_at, c.id limit 9
      )
      select array(
        select candidate.id
        from candidates candidate
        where private.feed_comment_body_allowed(viewer, candidate.comment)
        order by candidate.created_at, candidate.id limit 2
      ) as visible_ids, (select count(*) from candidates) as scanned,
        exists (select from candidates candidate where private.feed_reply_has_placeholder(
          (candidate.comment).id, (candidate.comment).root_id, (candidate.comment).post_id,
          (candidate.comment).deleted_at, (candidate.comment).moderation_status)) as has_placeholder
    ) probe
    where root.id = root.root_id
  ), projected as materialized (
    select * from chosen
    union all
    select c.* from previews pr join feed.comments c on c.id = pr.reply_id
    where not (c.id = any(ids))
  ), identities as materialized (
    select author_id as id from projected
    union
    select target.author_id from projected c join feed.comments target on target.id = c.reply_to_id
  ), visible_users as materialized (
    select p.id, p.username, p.display_name, p.avatar_url, p.avatar_storage_path, p.avatar_updated_at
    from identities i join public.profiles p on p.id = i.id
    where not private.is_account_globally_banned(p.id)
      and not private.is_account_pending_deletion(p.id)
      and not private.is_user_pair_blocked_impl(viewer, p.id)
  ), rows as materialized (
    select c.*, p.version as current_post_version, u.id as visible_author,
      u.username, u.display_name, u.avatar_url, u.avatar_storage_path, u.avatar_updated_at,
      not (c.deleted_at is null and c.moderation_status = 'allowed'
        and u.id is not null and hidden.target_id is null) as unavailable,
      target.deleted_at as target_deleted, target.moderation_status as target_moderation,
      hidden_target.target_id is not null as target_reported,
      tu.id as target_user, tu.username as target_username,
      coalesce(st.likes, 0) as likes, coalesce(st.replies, 0) as replies,
      coalesce(v.version, 0) as action_version, l.comment_id is not null as liked
    from projected c
    join feed.posts p on p.id = c.post_id
    left join visible_users u on u.id = c.author_id
    left join feed.comments target on target.id = c.reply_to_id
    left join visible_users tu on tu.id = target.author_id
    left join feed.reported_content_hides hidden on hidden.user_id = viewer
      and hidden.target_type = 'comment' and hidden.target_id = c.id
    left join feed.reported_content_hides hidden_target on hidden_target.user_id = viewer
      and hidden_target.target_type = 'comment' and hidden_target.target_id = target.id
    left join feed.comment_statistics st on st.comment_id = c.id
    left join feed.comment_action_versions v on v.user_id = viewer and v.comment_id = c.id
    left join feed.comment_likes l on l.user_id = viewer and l.comment_id = c.id
  ), bodies as materialized (
    select c.id, jsonb_build_object(
      'id', c.id, 'post_id', c.post_id, 'root_id', c.root_id, 'version', c.version,
      'post_version', c.current_post_version, 'action_version', c.action_version,
      'text', case when c.unavailable then null else c.text end,
      'author', case when c.unavailable then null else jsonb_build_object(
        'id', c.visible_author, 'username', c.username, 'display_name', c.display_name,
        'avatar_url', c.avatar_url, 'avatar_storage_path', c.avatar_storage_path,
        'avatar_updated_at', c.avatar_updated_at) end,
      'state', case when c.deleted_at is not null then 'deleted'
                    when c.unavailable then 'unavailable' else 'active' end,
      'reply_to', case when c.unavailable or c.target_user is null or c.target_deleted is not null
        or c.target_moderation <> 'allowed' or c.target_reported then null else jsonb_build_object(
          'comment_id', c.reply_to_id, 'user_id', c.target_user, 'username', c.target_username) end,
      'created_at', c.created_at, 'updated_at', c.updated_at,
      'like_count', case when c.unavailable then 0 else c.likes end,
      'reply_count', c.replies, 'liked', case when c.unavailable then false else c.liked end
    ) as body from rows c
  )
  select c.id, case when c.id = c.root_id then b.body || jsonb_build_object(
    'reply_preview', reply.body,
    'has_more_replies', case when pr.root_id is null then false else pr.has_more_replies end
  )
    when private.feed_reply_has_placeholder(c.id, c.root_id, c.post_id, c.deleted_at, c.moderation_status)
      then b.body || '{"keep_placeholder": true}'::jsonb
    else b.body end
  from chosen c join bodies b on b.id = c.id
  left join previews pr on pr.root_id = c.id
  left join bodies reply on reply.id = pr.reply_id;
$$;

commit;
