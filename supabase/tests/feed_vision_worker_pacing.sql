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
       or has_table_privilege('service_role', 'recsys.vision_claim_limits', 'UPDATE') then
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
    for number in 1..2 loop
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

rollback;
