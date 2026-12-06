begin;
set local lock_timeout = '2s';

create or replace function private.backfill_feed_inbox_active_events()
returns void language plpgsql set search_path = '' set lock_timeout = '100ms' as $$
begin
  with pending as materialized (
    select e.id, e.actor_id, e.source_at, g.kind, g.subject_id
    from feed.inbox_events e join feed.inbox_groups g on g.id = e.group_id
    where e.active is null order by e.id limit 512 for no key update of e skip locked
  )
  update feed.inbox_events e set active = case pending.kind
    when 'post_like' then exists (
      select from feed.post_likes l
      where (l.user_id, l.post_id, l.created_at) = (pending.actor_id, pending.subject_id, pending.source_at)
    )
    when 'comment_like' then exists (
      select from feed.comment_likes l
      where (l.user_id, l.comment_id, l.created_at) = (pending.actor_id, pending.subject_id, pending.source_at)
    )
    else true end
  from pending where e.id = pending.id;
end;
$$;

create function private.maintain_feed_inbox()
returns void language plpgsql set search_path = '' as $$
begin
  perform private.prune_feed_inbox();
  if exists (select from feed.inbox_events e where e.active is null) then
    begin
      perform private.backfill_feed_inbox_active_events();
    exception when lock_not_available then
      -- Keep the cleanup committed and retry this bounded batch next minute.
      null;
    end;
  end if;
end;
$$;

revoke all on function private.maintain_feed_inbox()
from public, anon, authenticated, service_role, yap_recommendation_worker,
  yap_feed_media_worker, yap_feed_vision_worker, yap_recommendation_exporter;

do $$
declare
  v_cleanup_job bigint;
  v_command text;
  v_maintenance constant text := 'select private.maintain_feed_inbox()';
begin
  if to_regclass('cron.job') is null then return; end if;

  -- Removing a cron job from its own transaction makes pg_cron log a cancellation.
  perform cron.unschedule(jobid) from cron.job where jobname = 'backfill-feed-inbox-active-events'
    and database = current_database() and command = 'select private.backfill_feed_inbox_active_events()';

  select jobid, command into v_cleanup_job, v_command from cron.job
    where jobname = 'cleanup-feed-inbox-events' and database = current_database();
  if not found then
    perform cron.schedule('cleanup-feed-inbox-events', '* * * * *', v_maintenance);
  elsif v_command = 'select private.prune_feed_inbox()' then
    perform cron.alter_job(v_cleanup_job, command := v_maintenance);
  elsif v_command <> v_maintenance then
    raise exception 'Unexpected command for cleanup-feed-inbox-events';
  end if;
end;
$$;

commit;
