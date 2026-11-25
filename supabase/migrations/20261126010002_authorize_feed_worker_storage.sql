create index feed_cleanup_job_storage_lease on media.cleanup_jobs (lease)
where lease is not null;

-- Only the server may resolve an active lease into a private Storage path.
create function public.resolve_feed_worker_storage(
    requested_operation text, requested_lease uuid, requested_photo uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
    target jsonb;
begin
    if requested_operation = 'cleanup' and requested_photo is null then
        select jsonb_build_object('bucket', j.bucket, 'path', j.path)
        into target
        from media.cleanup_jobs j
        where j.lease = requested_lease and j.locked_until > statement_timestamp()
          and not exists (
              select 1 from media.cleanup_jobs other
              where other.lease = j.lease and other.locked_until > statement_timestamp()
                and (other.bucket, other.path) <> (j.bucket, j.path)
          )
          and not private.feed_media_is_retained(j.bucket, j.path)
          and not exists (
              select 1 from feed.photo_uploads u join feed.post_drafts d on d.id = u.draft_id
              where j.bucket = 'feed-media' and j.path in (u.image_path, u.thumbnail_path)
                and u.state = 'ready' and d.expires_at > statement_timestamp()
                and d.cancelled_at is null and d.published_at is null
          );
    elsif requested_operation = 'vision' then
        select jsonb_build_object('bucket', 'feed-media', 'path', u.image_path)
        into target
        from recsys.vision_jobs j join feed.photo_uploads u on u.id = j.photo_id
        where j.photo_id = requested_photo and j.lease = requested_lease
          and private.vision_storage_readable(u.image_path);
    elsif requested_operation in ('source', 'image', 'thumbnail') then
        select jsonb_build_object('bucket', object.bucket, 'path', object.path)
        into target
        from feed.photo_uploads u join feed.post_drafts d on d.id = u.draft_id
        cross join lateral (
            select
                case when requested_operation = 'source' then 'feed-uploads'
                  else 'feed-media' end as bucket,
                case when requested_operation = 'source' then u.source_path
                  else concat(d.owner_id, '/', u.draft_id, '/', u.id, '/', u.lease,
                      '/', requested_operation, '.jpg') end as path
        ) object
        where u.id = requested_photo and u.lease = requested_lease
          and (u.worker_id is null or exists (
              select 1 from media.workers w
              where w.id = u.worker_id and w.expires_at > statement_timestamp()
          ))
          and private.feed_media_worker_allowed(object.bucket, object.path,
              case when requested_operation = 'source' then 'read' else 'write' end);
    end if;
    return target;
end;
$$;

revoke all on function public.resolve_feed_worker_storage(text, uuid, uuid)
from public, anon, authenticated,
    yap_feed_media_worker, yap_feed_vision_worker, yap_recommendation_worker;
grant execute on function public.resolve_feed_worker_storage(text, uuid, uuid)
to service_role;
