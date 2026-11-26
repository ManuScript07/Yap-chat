-- Storage is read-only here. A missing derivative must not hold the single vision lease.
create function private.vision_prepared_image_exists(object_path text)
returns boolean language sql stable set search_path = '' as $$
    select exists (
        select 1 from storage.objects o
        where o.bucket_id = 'feed-media' and o.name collate pg_catalog."C" = object_path
    )
$$;

-- Callers already hold the matching job row lock.
create function private.reject_vision_photo_job(photo uuid, expected_sha text)
returns void language plpgsql set search_path = '' as $$
begin
    update recsys.vision_jobs j
    set failed_at = statement_timestamp(), lease = null, locked_until = null
    where j.photo_id = photo and j.source_sha = expected_sha and j.failed_at is null;

    if found then
        delete from recsys.vision_embeddings e
        where e.photo_id = photo and e.source_sha = expected_sha;
    end if;
end
$$;

revoke all on function private.vision_prepared_image_exists(text),
    private.reject_vision_photo_job(uuid,text)
from public, anon, authenticated, service_role,
    yap_feed_media_worker, yap_feed_vision_worker, yap_recommendation_worker;

create or replace function recsys.claim_vision_photo(requested_lease uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
    job recsys.vision_jobs%rowtype;
    result jsonb;
begin
    if requested_lease is null then
        raise exception using errcode = '22023', message = 'invalid_vision_lease';
    end if;
    perform 1 from recsys.vision_settings where enabled for share;
    if not found then return null; end if;

    with stale as materialized (
        select j.photo_id from recsys.vision_jobs j
        where j.failed_at is null and j.attempts = 6 and j.locked_until <= statement_timestamp()
        order by j.available_at, j.photo_id limit 32 for update skip locked
    )
    update recsys.vision_jobs j set failed_at = statement_timestamp(), lease = null, locked_until = null
    from stale where j.photo_id = stale.photo_id;

    if not pg_try_advisory_xact_lock(78563402065)
       or exists (select 1 from recsys.vision_jobs where locked_until > statement_timestamp())
    then return null; end if;

    -- Bound the amount of stale work skipped by each poll.
    for job in
        select j.* from recsys.vision_jobs j
        where j.failed_at is null and j.attempts < 6 and j.available_at <= statement_timestamp()
          and (j.lease is null or j.locked_until <= statement_timestamp())
        order by j.backfill, j.available_at, j.photo_id limit 8 for update skip locked
    loop
        select jsonb_build_object('id',u.id,'sha256',u.sha256,'path',u.image_path,'bytes',u.image_bytes,
            'space',job.space,'lease',requested_lease,'queued_at',job.queued_at)
        into result from feed.photo_uploads u join feed.posts p on p.id = u.draft_id
        where u.id = job.photo_id and u.state = 'attached' and u.sha256 = job.source_sha
          and private.vision_post_eligible(p);

        if result is null then
            delete from recsys.vision_jobs where photo_id = job.photo_id;
            continue;
        end if;
        if not private.vision_prepared_image_exists(result->>'path') then
            perform private.reject_vision_photo_job(job.photo_id, job.source_sha);
            continue;
        end if;

        update recsys.vision_jobs set lease = requested_lease,
            locked_until = clock_timestamp() + interval '45 seconds', attempts = attempts + 1
        where photo_id = job.photo_id;
        return result;
    end loop;
    return null;
end
$$;

create or replace function recsys.retry_vision_photo(photo uuid, requested_lease uuid, terminal boolean)
returns void language plpgsql security definer set search_path = '' as $$
declare
    job recsys.vision_jobs%rowtype;
begin
    select * into job from recsys.vision_jobs j
    where j.photo_id = photo and j.lease = requested_lease and j.locked_until > clock_timestamp()
    for update;
    if not found then return; end if;

    if terminal then
        perform private.reject_vision_photo_job(photo, job.source_sha);
    else
        update recsys.vision_jobs
        set lease = null, locked_until = null,
            available_at = statement_timestamp() + make_interval(secs => power(2, job.attempts)::int),
            failed_at = case when job.attempts = 6 then statement_timestamp() end
        where photo_id = photo;
    end if;
end
$$;

create or replace function recsys.complete_vision_photo(photo uuid, requested_lease uuid, expected_sha text,
                                                       expected_space text, value extensions.vector)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
    item feed.photo_uploads%rowtype;
    post feed.posts%rowtype;
    job recsys.vision_jobs%rowtype;
begin
    if expected_sha is null or expected_space is null or value is null or extensions.vector_dims(value) <> 768
       or extensions.vector_norm(value) not between .999 and 1.001 then
        raise exception using errcode = '22023', message = 'invalid_vision_result';
    end if;
    perform 1 from recsys.vision_settings where enabled and space = expected_space for share;
    if not found then return false; end if;

    select p.* into post from feed.posts p join feed.photo_uploads u on u.draft_id = p.id
    where u.id = photo for share of p;
    select * into item from feed.photo_uploads where id = photo for share;
    select * into job from recsys.vision_jobs where photo_id = photo and lease = requested_lease
      and locked_until > clock_timestamp() for update;
    if not found then return false; end if;
    if job.source_sha is distinct from expected_sha or job.space is distinct from expected_space then
        return false;
    end if;
    if item.state is distinct from 'attached' or item.sha256 is distinct from job.source_sha
       or not coalesce(private.vision_post_eligible(post),false) then
        delete from recsys.vision_jobs where photo_id = photo;
        return false;
    end if;
    if not private.vision_prepared_image_exists(item.image_path) then
        perform private.reject_vision_photo_job(photo, job.source_sha);
        return false;
    end if;

    insert into recsys.vision_embeddings(photo_id,post_id,source_sha,space,embedding)
    values (photo,post.id,job.source_sha,job.space,value)
    on conflict (photo_id) do update set source_sha = excluded.source_sha, space = excluded.space,
        embedding = excluded.embedding, indexed_at = statement_timestamp();
    delete from recsys.vision_jobs where photo_id = photo;
    return true;
end
$$;
