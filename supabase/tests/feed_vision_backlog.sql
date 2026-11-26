-- Run as the database owner on isolated Supabase. All fixtures roll back.
begin;
set local statement_timeout = '30s';
set local lock_timeout = '3s';

do $test$
declare
    author uuid := gen_random_uuid();
    publisher uuid := gen_random_uuid();
    published_post uuid := gen_random_uuid();
    published_photo uuid := gen_random_uuid();
    photo_path text := 'vision-backlog/' || published_photo;
    queued integer;
    deferred integer;
    recovered integer;
    started timestamptz;
    published jsonb;
begin
    if exists(select 1 from recsys.vision_jobs) or exists(select 1 from recsys.vision_settings where enabled) then
        raise exception 'Expected an empty disabled queue on isolated Supabase';
    end if;
    insert into auth.users(id,is_sso_user,is_anonymous) values (author,false,false), (publisher,false,false);
    perform recsys.set_vision_rollout('all');

    with posts as (
        insert into feed.posts(id,author_id,text,audience,language,creation_request,photo_count)
        select gen_random_uuid(),author,'Synthetic backlog photo','public','en','[]',1
        from generate_series(1,1100) returning id
    )
    insert into feed.post_drafts(id,owner_id,published_at)
    select id,author,statement_timestamp() from posts;

    insert into feed.photo_uploads(id,draft_id,slot,position,declared_bytes,declared_mime,source_path,
        state,image_path,thumbnail_path,width,height,image_bytes,thumbnail_bytes,sha256)
    select id,id,0,0,256,'image/jpeg','vision-backlog/'||id||'/source',
        'ready','vision-backlog/'||id||'/image.jpg','vision-backlog/'||id||'/thumbnail.jpg',100,100,256,128,repeat('a',64)
    from feed.post_drafts where owner_id=author;
    update feed.photo_uploads a set state='attached'
    from feed.post_drafts d where d.id=a.draft_id and d.owner_id=author;

    select count(*) into queued from recsys.vision_jobs;
    select count(*) into deferred from feed.photo_uploads a join feed.post_drafts d on d.id=a.draft_id
    where d.owner_id=author and a.vision_pending_at is not null;
    if queued <> 1024 or deferred <> 76 then
        raise exception 'Unexpected backlog before worker startup: queued %, deferred %',queued,deferred;
    end if;

    insert into feed.post_drafts(id,owner_id) values (published_post,publisher);
    insert into feed.photo_uploads(id,draft_id,slot,declared_bytes,declared_mime,source_path,
        state,image_path,thumbnail_path,width,height,image_bytes,thumbnail_bytes,sha256)
    values (published_photo,published_post,0,256,'image/jpeg',photo_path||'/source',
        'ready',photo_path||'/image.jpg',photo_path||'/thumbnail.jpg',100,100,256,128,repeat('b',64));
    -- Metadata fixtures represent derivatives already prepared by the media worker.
    insert into storage.objects(bucket_id,name)
    values ('feed-media',photo_path||'/image.jpg'), ('feed-media',photo_path||'/thumbnail.jpg');
    perform set_config('request.jwt.claim.sub',publisher::text,true);
    set local role authenticated;
    started:=clock_timestamp();
    published:=public.publish_feed_post(published_post,'Published during vision backlog','public','en',array[published_photo]);
    reset role;
    raise notice 'Publish with full vision queue took % ms',1000*extract(epoch from clock_timestamp()-started);
    if published->>'id' is distinct from published_post::text
       or not exists(select 1 from feed.photo_uploads where id=published_photo and state='attached' and vision_pending_at is not null)
       or exists(select 1 from recsys.vision_jobs where photo_id=published_photo)
       or recsys.reconcile_vision_jobs() <> 0 then
        raise exception 'Full vision queue blocked publication or admitted more than its capacity';
    end if;

    -- Mimic leases completed by the worker and give the reconciler more room
    -- than it is allowed to use in one call.
    delete from recsys.vision_jobs j where j.photo_id in (
        select photo_id from recsys.vision_jobs order by photo_id limit 64
    );
    if recsys.reconcile_vision_jobs() <> 32 then
        raise exception 'The reconciler exceeded its bounded batch or lost deferred jobs';
    end if;
    recovered:=recsys.reconcile_vision_jobs();
    if recovered <> 32 then
        raise exception 'The queue could not recover in bounded batches';
    end if;
    if recsys.reconcile_vision_jobs() <> 0 then
        raise exception 'A saturated queue admitted an additional batch';
    end if;
    select count(*) into queued from recsys.vision_jobs;
    select count(*) into deferred from feed.photo_uploads a join feed.post_drafts d on d.id=a.draft_id
    where d.owner_id in (author,publisher) and a.vision_pending_at is not null;
    if queued <> 1024 or deferred <> 13 then
        raise exception 'Unexpected backlog after recovery: queued %, deferred %',queued,deferred;
    end if;
end;
$test$;

rollback;
