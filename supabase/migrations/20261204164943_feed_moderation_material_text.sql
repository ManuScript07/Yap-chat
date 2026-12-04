begin;

alter table feed.inbox_moderation_details
  drop constraint inbox_moderation_details_check,
  drop constraint inbox_moderation_details_check1,
  add constraint inbox_moderation_details_excerpt_policy
    check (excerpt is null or (allow_excerpt and char_length(excerpt) <= 1000));

-- Keep the existing RPC response field for installed clients. New approved
-- decisions store the original body, including line breaks.
create or replace function private.moderate_feed_content(
  p_decision uuid, p_type text, p_target uuid, p_reason text, p_allow_excerpt boolean default true
) returns boolean language plpgsql volatile security invoker set search_path = '' as $$
declare
  v_kind text;
  v_recipient uuid;
  v_notify boolean;
  v_post uuid;
  v_group uuid;
  v_existing_kind text;
  v_existing_target uuid;
  v_existing_reason text;
  v_existing_excerpt boolean;
  v_material_kind text;
  v_published_at timestamptz;
  v_photo_count integer := 0;
  v_is_repost boolean;
  v_body text;
begin
  if p_decision is null or p_target is null or p_type is null or p_type not in ('post', 'comment')
      or p_reason is null or p_reason not in ('rules_violation', 'spam', 'harassment', 'privacy')
      or p_allow_excerpt is null then
    raise exception using errcode = '22023', message = 'invalid_feed_moderation_decision';
  end if;

  v_kind := p_type || '_moderated';
  perform pg_advisory_xact_lock(hashtextextended('feed-moderation:' || p_decision::text, 0));
  select g.kind, e.source_id, coalesce(d.reason_code, 'rules_violation'),
    coalesce(d.allow_excerpt, false)
    into v_existing_kind, v_existing_target, v_existing_reason, v_existing_excerpt
    from feed.inbox_groups g join feed.inbox_events e on e.group_id = g.id
    left join feed.inbox_moderation_details d on d.group_id = g.id
    where g.subject_id = p_decision and g.kind in ('post_moderated', 'comment_moderated');
  if found then
    if (v_kind, p_target, p_reason, p_allow_excerpt) is distinct from
        (v_existing_kind, v_existing_target, v_existing_reason, v_existing_excerpt) then
      raise exception using errcode = '22023', message = 'feed_moderation_decision_conflict';
    end if;
    return true;
  end if;

  if p_type = 'post' then
    select p.author_id into v_recipient from feed.posts p
    where p.id = p_target and p.moderation_status = 'allowed' and p.deleted_at is null;
  else
    select c.author_id into v_recipient from feed.comments c
    where c.id = p_target and c.moderation_status = 'allowed' and c.deleted_at is null;
  end if;
  if v_recipient is null then return false; end if;

  -- Acquire the profile before updating the content, in the same order as
  -- account deletion. On contention the operator can retry the same decision.
  select p.account_deletion_requested_at is null into v_notify
    from public.profiles p where p.id = v_recipient for share nowait;
  if not found then return false; end if;

  v_material_kind := p_type;
  if p_type = 'post' then
    update feed.posts set moderation_status = 'hidden'
      where id = p_target and author_id = v_recipient
        and moderation_status = 'allowed' and deleted_at is null
      returning id, created_at, photo_count, is_repost,
        case when p_allow_excerpt then text end
      into v_post, v_published_at, v_photo_count, v_is_repost, v_body;
    if not found then return false; end if;
    if v_is_repost then
      v_material_kind := case when exists (
        select from feed.reposts r where r.post_id = v_post and r.is_quote
      ) then 'quote' else 'repost' end;
    end if;
  else
    update feed.comments set moderation_status = 'hidden',
      version = version + 1, updated_at = statement_timestamp()
      where id = p_target and author_id = v_recipient
        and moderation_status = 'allowed' and deleted_at is null
      returning post_id, created_at, case when p_allow_excerpt then text end
      into v_post, v_published_at, v_body;
    if not found then return false; end if;
  end if;

  if v_notify then
    perform private.record_feed_inbox_event(v_recipient, v_kind, p_decision,
      v_post, p_target, null, clock_timestamp());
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

-- Existing decisions keep their original disclosure choice on replay.
create or replace function private.moderate_feed_content(p_decision uuid, p_type text, p_target uuid)
returns boolean language plpgsql volatile security invoker set search_path = '' as $$
declare
  allow_existing boolean;
begin
  if p_decision is not null then
    perform pg_advisory_xact_lock(hashtextextended('feed-moderation:' || p_decision::text, 0));
    select coalesce(d.allow_excerpt, false) into allow_existing
      from feed.inbox_groups g
      left join feed.inbox_moderation_details d on d.group_id = g.id
      where g.subject_id = p_decision and g.kind in ('post_moderated', 'comment_moderated');
  end if;
  return private.moderate_feed_content(
    p_decision, p_type, p_target, 'rules_violation', coalesce(allow_existing, true)
  );
end;
$$;

commit;
