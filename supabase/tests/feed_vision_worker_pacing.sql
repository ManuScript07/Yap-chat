-- Run as the database owner on an isolated Supabase instance.
begin;
set local statement_timeout = '20s';
set local lock_timeout = '3s';

do $test$
begin
    if exists (select from recsys.vision_jobs) or exists (select from recsys.vision_settings where enabled) then
        raise exception 'Expected an empty, disabled vision pilot on the local test instance';
    end if;
    if has_function_privilege('authenticated', 'public.feed_vision_worker_operation(text,uuid,uuid,text,text,text,boolean,boolean)', 'EXECUTE')
       or has_function_privilege('service_role', 'recsys.claim_vision_photo_for_gateway()', 'EXECUTE')
       or has_table_privilege('service_role', 'recsys.vision_claim_limits', 'UPDATE')
       or has_function_privilege('service_role', 'private.reject_vision_photo_job(uuid,text)', 'EXECUTE')
       or has_function_privilege('authenticated', 'private.vision_prepared_image_exists(text)', 'EXECUTE') then
        raise exception 'Vision claims or their budget can be changed outside the gateway';
    end if;
    update recsys.vision_claim_limits set next_claim_at = '-infinity' where singleton;
    perform recsys.set_vision_rollout('shadow');
end;
$test$;

set local role service_role;
do $test$
begin
    if (public.feed_vision_worker_operation('contract')->>'claim_interval_seconds')::integer is distinct from 5 then
        raise exception 'Vision claim interval is absent or incorrect';
    end if;
    if public.feed_vision_worker_operation('claim') is not null then
        raise exception 'Empty vision queue returned work';
    end if;
end;
$test$;
reset role;

do $test$
declare
    author uuid := gen_random_uuid();
    publication uuid;
    photo uuid;
begin
    if (select next_claim_at from recsys.vision_claim_limits) is distinct from '-infinity'::timestamptz then
        raise exception 'Empty poll consumed a claim';
    end if;
    insert into auth.users(id,is_sso_user,is_anonymous,raw_user_meta_data)
    values (author,false,false,'{"name":"Local vision pacing test"}');
    for number in 1..3 loop
        publication := gen_random_uuid();
        photo := gen_random_uuid();
        insert into feed.posts(id,author_id,text,audience,language,creation_request,photo_count)
        values (publication,author,'','public','en','[]',1);
        insert into feed.post_drafts(id,owner_id,published_at)
        values (publication,author,statement_timestamp());
        insert into feed.photo_uploads(id,draft_id,slot,position,declared_bytes,declared_mime,source_path,
            state,image_path,thumbnail_path,width,height,image_bytes,thumbnail_bytes,sha256)
        values (photo,publication,0,0,256,'image/jpeg',photo::text||'/source',
            'ready',photo::text||'/image.jpg',photo::text||'/thumbnail.jpg',100,100,256,128,repeat('a',64));
        update feed.photo_uploads set state = 'attached' where id = photo;
        update recsys.vision_jobs set available_at = statement_timestamp() - (4 - number) * interval '1 second'
        where photo_id = photo;
        if number > 1 then
            insert into storage.objects(bucket_id,name) values ('feed-media',photo||'/image.jpg');
        else
            insert into recsys.vision_embeddings(photo_id,post_id,source_sha,space,embedding)
            select photo,publication,repeat('a',64),space,
                array_prepend(1,array_fill(0,array[767]))::extensions.vector
            from recsys.vision_settings;
        end if;
    end loop;
end;
$test$;

set local role service_role;
do $test$
declare
    job jsonb;
begin
    job := public.feed_vision_worker_operation('claim');
    if job is null then
        raise exception 'First photo was delayed on an available queue';
    end if;
    perform public.feed_vision_worker_operation('retry',
        requested_photo => (job->>'id')::uuid, requested_lease => (job->>'lease')::uuid,
        requested_terminal => true);
    if public.feed_vision_worker_operation('claim') is not null then
        raise exception 'A new claim bypassed the shared budget after the first lease was released';
    end if;
end;
$test$;

select pg_sleep(5.1);

do $test$
begin
    if public.feed_vision_worker_operation('claim') is null then
        raise exception 'Pending photo was unavailable after the claim interval';
    end if;
    if public.feed_vision_worker_operation('claim') is not null then
        raise exception 'More than one job was leased';
    end if;
end;
$test$;
reset role;

do $test$
declare
    active_job recsys.vision_jobs%rowtype;
    item feed.photo_uploads%rowtype;
    author uuid;
    active_ban uuid;
    recovered_lease uuid := gen_random_uuid();
    delete_lease uuid := gen_random_uuid();
    vector extensions.vector := array_prepend(1,array_fill(0,array[767]))::extensions.vector;
begin
    if not exists (
        select 1 from recsys.vision_jobs j join feed.photo_uploads u on u.id = j.photo_id
        where j.failed_at is not null and j.attempts = 0 and j.lease is null
          and not exists (select 1 from storage.objects o where o.bucket_id = 'feed-media' and o.name = u.image_path)
    ) or exists (select 1 from recsys.vision_embeddings) then
        raise exception 'The missing derivative consumed a lease or retained a visual vector';
    end if;

    select * into strict active_job from recsys.vision_jobs where lease is not null;
    select * into strict item from feed.photo_uploads where id = active_job.photo_id;
    select author_id into strict author from feed.posts where id = item.draft_id;
    update recsys.vision_jobs set locked_until = clock_timestamp() - interval '1 second'
    where photo_id = item.id;
    if recsys.claim_vision_photo(recovered_lease)->>'id' is distinct from item.id::text
       or recsys.complete_vision_photo(item.id,active_job.lease,item.sha256,active_job.space,vector) then
        raise exception 'An expired lease could not be recovered safely';
    end if;

    insert into private.global_account_bans(target_user_id) values (author) returning id into active_ban;
    insert into private.global_ban_account_links(ban_id,user_id) values (active_ban,author) on conflict do nothing;
    if private.vision_storage_readable(item.image_path)
       or recsys.complete_vision_photo(item.id,recovered_lease,item.sha256,active_job.space,vector) then
        raise exception 'A banned author retained Storage or completion access';
    end if;

    update private.global_account_bans set revoked_at = statement_timestamp() where id = active_ban;
    insert into recsys.vision_jobs(photo_id,source_sha,space) values (item.id,item.sha256,active_job.space);
    if recsys.claim_vision_photo(delete_lease)->>'id' is distinct from item.id::text then
        raise exception 'An eligible photo could not be claimed after unban and requeue';
    end if;
    update feed.posts set deleted_at = statement_timestamp() where id = item.draft_id;
    if private.vision_storage_readable(item.image_path)
       or recsys.complete_vision_photo(item.id,delete_lease,item.sha256,active_job.space,vector) then
        raise exception 'A deleted post retained Storage or completion access';
    end if;
end;
$test$;

rollback;
