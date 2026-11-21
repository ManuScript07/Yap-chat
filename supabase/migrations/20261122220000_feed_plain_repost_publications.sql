-- Keep the existing repost entity, ID and social feedback. Give every one
-- its own publication row so links, deliveries, comments and reports use
-- the same authorization and interaction path as any other publication.
alter table feed.reposts add column is_quote boolean not null default true;
update feed.reposts set is_quote = false where post_id is null;

create or replace function private.capture_feed_feedback_fact()
returns trigger language plpgsql security definer set search_path='' as $$
declare
    r jsonb; previous jsonb; actor uuid; target uuid; target_kind text; event_kind text;
    post uuid; post_ver integer; target_ver integer; state_ver bigint; original uuid; root uuid; reply uuid;
    enabled boolean; owner uuid; generation integer; request uuid; own_target boolean:=false;
    d recsys.deliveries%rowtype; c feed.comments%rowtype;
    context jsonb:='{}'; active_time integer; is_opened boolean; receipt uuid; tab text:='unattributed';
    prior_active integer;prior_opened boolean;has_attention boolean;
begin
    r:=case when tg_op='DELETE' then to_jsonb(old) else to_jsonb(new) end;
    if tg_op='UPDATE' then previous:=to_jsonb(old); end if;
    case tg_table_name
    when 'post_likes','semantic_suppressions' then
        actor:=(r->>'user_id')::uuid; post:=(r->>'post_id')::uuid; post_ver:=(r->>'post_version')::integer;
        generation:=(r->>'epoch')::integer;target:=post;target_kind:='post';target_ver:=post_ver;
        event_kind:=case when tg_table_name='post_likes' then 'like' else 'less_similar' end;
        enabled:=tg_op<>'DELETE';
        select version into state_ver from recsys.post_action_versions where user_id=actor and post_id=post;
    when 'author_follows' then
        if tg_op='UPDATE' and r->'following'=previous->'following' and r->'version'=previous->'version' then return null;end if;
        actor:=(r->>'follower_id')::uuid;target:=(r->>'author_id')::uuid;target_kind:='author';event_kind:='follow';
        enabled:=tg_op<>'DELETE' and (r->>'following')::boolean;state_ver:=(r->>'version')::bigint;
    when 'hidden_authors' then
        actor:=(r->>'user_id')::uuid;target:=(r->>'author_id')::uuid;target_kind:='author';event_kind:='hide_author';enabled:=tg_op<>'DELETE';
    when 'comments' then
        if tg_op='UPDATE' and r->'version'=previous->'version' and r->'moderation_status'=previous->'moderation_status'
            and r->'deleted_at'=previous->'deleted_at' and r->'author_id'=previous->'author_id' then return null;end if;
        actor:=coalesce((r->>'author_id')::uuid,(previous->>'author_id')::uuid);
        target:=(r->>'id')::uuid;target_kind:='comment';event_kind:='comment';target_ver:=(r->>'version')::integer;
        post:=(r->>'post_id')::uuid;post_ver:=(r->>'post_version')::integer;
        root:=(r->>'root_id')::uuid;reply:=(r->>'reply_to_id')::uuid;
        enabled:=tg_op<>'DELETE' and r->>'deleted_at' is null and r->>'moderation_status'='allowed' and r->>'author_id' is not null;
        if tg_op='INSERT' then request:=target;end if;
    when 'comment_likes' then
        actor:=(r->>'user_id')::uuid;target:=(r->>'comment_id')::uuid;target_kind:='comment';event_kind:='comment_like';
        select * into c from feed.comments where id=target;
        -- A cascading hard deletion has a separate content/comment lifecycle fact.
        if not found then return null;end if;
        target_ver:=(r->>'comment_version')::integer;post:=c.post_id;post_ver:=(r->>'post_version')::integer;
        generation:=(r->>'epoch')::integer;root:=c.root_id;reply:=c.reply_to_id;enabled:=tg_op<>'DELETE';
        own_target:=c.author_id=actor;
        select version into state_ver from feed.comment_action_versions where user_id=actor and comment_id=target;
    when 'reposts' then
        if tg_op='UPDATE' and r->'version'=previous->'version' and r->'deleted_at'=previous->'deleted_at'
            and r->'moderation_status'=previous->'moderation_status' then return null;end if;
        actor:=(r->>'author_id')::uuid;target:=(r->>'id')::uuid;target_kind:='post';target_ver:=(r->>'version')::integer;
        post:=(r->>'original_post_id')::uuid;post_ver:=(r->>'original_version')::integer;original:=post;
        event_kind:=case when not (r->>'is_quote')::boolean then 'repost' else 'quote' end;
        target_kind:=case when not (r->>'is_quote')::boolean then 'repost' else 'post' end;
        enabled:=tg_op<>'DELETE' and r->>'deleted_at' is null and r->>'moderation_status'='allowed';
        if tg_op='INSERT' then request:=target;end if;
    when 'user_reports' then
        actor:=(r->>'reporter_user_id')::uuid;target_kind:=r->>'target_type';event_kind:='report';enabled:=true;
        target:=case when target_kind='user' then (r->>'target_user_id')::uuid else (r->>'content_id')::uuid end;
        if target_kind='post' then post:=target;post_ver:=(r->'content_snapshot'->>'version')::integer;target_ver:=post_ver;
        elsif target_kind='comment' then
            post:=(r->'content_snapshot'->>'post_id')::uuid;target_ver:=(r->'content_snapshot'->>'version')::integer;
            root:=(r->'content_snapshot'->>'root_id')::uuid;
            select version into post_ver from feed.posts where id=post;
        end if;
    when 'user_states' then
        if new.epoch=old.epoch then return null;end if;
        actor:=new.user_id;generation:=new.epoch;target:=actor;target_kind:='user';event_kind:='reset';enabled:=true;state_ver:=new.revision;
    when 'posts' then
        -- A plain repost already has its own typed feedback fact.
        if (r->>'is_repost')::boolean and r->>'text'='' then return null; end if;
        if tg_op='UPDATE' and r->'version'=previous->'version' and r->'deleted_at'=previous->'deleted_at'
            and r->'moderation_status'=previous->'moderation_status' then return null;end if;
        actor:=(r->>'author_id')::uuid;target:=(r->>'id')::uuid;post:=target;target_kind:='post';event_kind:='content';
        post_ver:=(r->>'version')::integer;target_ver:=post_ver;original:=(r->>'original_post_id')::uuid;
        enabled:=tg_op<>'DELETE' and r->>'deleted_at' is null and r->>'moderation_status'='allowed';
    when 'telemetry_events' then
        actor:=(r->>'user_id')::uuid;receipt:=(r->>'delivery_id')::uuid;request:=(r->>'id')::uuid;
        select * into d from recsys.deliveries where id=receipt and user_id=actor;
        if not found then raise exception 'feedback delivery missing';end if;
        post:=d.post_id;post_ver:=d.post_version;generation:=d.epoch;target:=post;target_ver:=post_ver;target_kind:='post';
        event_kind:=r->'payload'->>'kind';enabled:=true;active_time:=d.active_ms;is_opened:=d.opened;tab:=d.surface;
        select active_ms,opened into prior_active,prior_opened from recsys.feedback_facts
            where delivery_id=receipt and kind in('impression','dwell','open_post')order by sequence desc limit 1;
        has_attention:=found;
        -- Distinct telemetry UUIDs need not mean new attention. Keep only the
        -- first qualification and actual cumulative progress in this journal.
        -- Raw idempotency receipts remain in telemetry_events as before.
        if(event_kind='impression'and has_attention)
            or(event_kind='dwell'and active_time<=coalesce(prior_active,0))
            or(event_kind='open_post'and coalesce(prior_opened,false))then return null;end if;
        context:=private.feed_feedback_delivery_context(d);
    else raise exception 'unsupported feedback source';
    end case;
    -- Never recreate histories during account cascades. Account removal deletes facts.
    if actor is null or not exists(select 1 from public.profiles where id=actor) then return null;end if;
    if generation is null then select epoch into generation from recsys.user_states where user_id=actor;end if;
    if post is not null then select author_id,coalesce(original,original_post_id) into owner,original from feed.posts where id=post;end if;
    insert into recsys.feedback_facts(user_id,epoch,source,request_id,kind,target_type,target_id,target_version,state_version,
        post_id,post_version,author_id,original_post_id,root_id,reply_to_id,active,own_content,delivery_id,surface,active_ms,opened,context)
    values(actor,coalesce(generation,1),tg_table_schema||'.'||tg_table_name,request,event_kind,target_kind,target,target_ver,state_ver,
        post,post_ver,owner,original,root,reply,enabled,coalesce(owner=actor,false)or coalesce(own_target,false),receipt,tab,active_time,is_opened,context);
    return null;
end $$;

create or replace function private.attribute_feed_feedback_request()
returns trigger language plpgsql security definer set search_path='' as $$
declare
    operation text:=new.payload->>0;event_kind text;target uuid;target_kind text;enabled boolean;ver bigint;
    generation integer;chosen bigint;post uuid;post_ver integer;target_ver integer;owner uuid;
    receipt uuid;d recsys.deliveries%rowtype;c feed.comments%rowtype;
begin
    select epoch into generation from recsys.user_states where user_id=new.user_id;
    case operation
    when 'post' then
        receipt:=(new.payload->>1)::uuid;select * into d from recsys.deliveries where id=receipt and user_id=new.user_id;
        if not found then raise exception 'feedback action delivery missing';end if;
        event_kind:=case when new.payload->>2 in ('like','unlike')then 'like'else 'less_similar'end;
        enabled:=(new.response->>case when event_kind='like'then 'liked'else 'less_similar'end)::boolean;
        target:=d.post_id;post:=target;post_ver:=d.post_version;target_ver:=post_ver;target_kind:='post';
        generation:=d.epoch;ver:=(new.response->>'action_version')::bigint;
    when 'author_follow' then
        event_kind:='follow';target:=(new.payload->>1)::uuid;target_kind:='author';
        enabled:=(new.response->>'following')::boolean;ver:=(new.response->>'version')::bigint;
    when 'hide_author' then
        event_kind:='hide_author';target:=(new.payload->>1)::uuid;target_kind:='author';enabled:=(new.response->>'hidden')::boolean;
    when 'reset' then event_kind:='reset';target:=new.user_id;target_kind:='user';enabled:=true;
    when 'comment_like' then
        event_kind:='comment_like';target:=(new.payload->>1)::uuid;target_kind:='comment';enabled:=(new.response->>'liked')::boolean;
        ver:=(new.response->>'action_version')::bigint;select * into c from feed.comments where id=target;
        post:=c.post_id;post_ver:=(new.payload->>5)::integer;target_ver:=(new.payload->>4)::integer;
    when 'comment_mutation' then
        event_kind:='comment';target:=(new.payload->>1)::uuid;target_kind:='comment';enabled:=not(new.response->>'deleted')::boolean;
    when 'delete_repost' then
        target:=(new.payload->>1)::uuid;target_kind:='post';enabled:=false;
        select case when not is_quote then 'repost'else 'quote'end into event_kind from feed.reposts where id=target;
    when 'content_report' then
        event_kind:='report';target_kind:=new.payload->>1;target:=(new.payload->>2)::uuid;enabled:=true;
    else return null;
    end case;
    select sequence into chosen from recsys.feedback_facts where user_id=new.user_id and transaction_id=pg_current_xact_id()
        and kind=event_kind and target_id=target and request_id is null order by sequence desc limit 1;
    if chosen is not null then
        update recsys.feedback_facts set request_id=new.id,state_version=coalesce(ver,state_version),epoch=coalesce(generation,epoch),
            post_id=coalesce(post,post_id),post_version=coalesce(post_ver,post_version),target_version=coalesce(target_ver,target_version),
            delivery_id=receipt,surface=case when receipt is null then surface else d.surface end,
            context=case when receipt is null then context else private.feed_feedback_delivery_context(d)end
        where sequence=chosen;
    elsif operation in('post','author_follow','hide_author','comment_like') then
        -- No-op comment edits/deletes already have lifecycle history; no fake
        -- interaction is added. Versioned state intents do establish a checkpoint.
        if post is not null then select author_id into owner from feed.posts where id=post;end if;
        insert into recsys.feedback_facts(user_id,epoch,source,request_id,kind,target_type,target_id,target_version,state_version,
            post_id,post_version,author_id,active,own_content,delivery_id,surface,context,root_id,reply_to_id)
        values(new.user_id,coalesce(generation,1),'recsys.action_requests',new.id,event_kind,target_kind,target,target_ver,ver,
            post,post_ver,owner,enabled,coalesce(owner=new.user_id,false)or coalesce(operation='comment_like'and c.author_id=new.user_id,false),receipt,coalesce(d.surface,'unattributed'),
            case when receipt is null then '{}'::jsonb else private.feed_feedback_delivery_context(d)end,c.root_id,c.reply_to_id);
    end if;
    return null;
end $$;

insert into feed.posts (
  id, author_id, text, audience, language, creation_request,
  is_repost, original_post_id, moderation_status, created_at, updated_at, deleted_at
)
select r.id, r.author_id, '', r.audience, r.creation_request->>3, r.creation_request,
  true, r.original_post_id, r.moderation_status, r.created_at,
  coalesce(r.deleted_at, r.created_at), r.deleted_at
from feed.reposts r
where not r.is_quote;

update feed.reposts set post_id = id where not is_quote;
alter table feed.reposts
  alter column post_id set not null,
  alter column is_quote drop default,
  add constraint feed_repost_publication_id_check check (post_id = id);

drop index feed.feed_plain_repost_once_idx;
create unique index feed_plain_repost_once_idx on feed.reposts(author_id, original_post_id)
  where not is_quote and deleted_at is null;

create or replace function private.create_feed_repost_impl(requested_id uuid,requested_original uuid,requested_text text,requested_audience text,requested_language text, requested_formatting jsonb)
returns jsonb language plpgsql security definer set search_path=''as $$
declare p feed.posts%rowtype;original feed.posts%rowtype;r feed.reposts%rowtype;depth integer:=0; spans jsonb;
 fingerprint jsonb:=jsonb_build_array(requested_original,requested_text,requested_audience,requested_language);
begin
 perform private.require_social_account();perform private.consume_feed_quota('post_create_request');
 if requested_id is null or requested_original is null or requested_id=requested_original or requested_text is null or char_length(requested_text)>1000
 or(requested_text<>''and requested_text!~'[^[:space:]]')or requested_audience is null or requested_audience not in('public','friends')
 or requested_language is null or requested_language not in('ru','en')then raise exception using errcode='22023',message='invalid_repost';end if;
 spans:=private.normalize_feed_formatting(requested_text,requested_formatting);
 if spans <> '[]'::jsonb then fingerprint:=fingerprint||jsonb_build_array(spans);end if;
 perform private.lock_recommendation_user(auth.uid());
 perform pg_advisory_xact_lock(hashtextextended('feed-create:'||requested_id::text,0));
 select * into r from feed.reposts where id=requested_id;
 if found then
  if r.author_id<>auth.uid()or r.creation_request<>fingerprint or r.deleted_at is not null then raise exception using errcode='23505',message='repost_id_conflict';end if;
 else
  if exists(select 1 from feed.posts where id=requested_id)or exists(select 1 from feed.post_drafts where id=requested_id)then
   raise exception using errcode='23505',message='post_id_conflict';end if;
  select * into original from feed.posts where id=requested_original for share;
  if not found or not private.feed_post_accessible(auth.uid(),original)then raise exception using errcode='PT404',message='post_not_found';end if;
  -- Reposting or quoting a plain repost targets the publication it embeds.
  -- Check the requested wrapper first so its ID grants no extra access.
  if original.is_repost and original.text='' then
   select * into original from feed.posts where id=original.original_post_id for share;
  end if;
  if original.id=requested_id then raise exception using errcode='22023',message='invalid_repost';end if;
  p:=original;
  while p.is_repost loop
   depth:=depth+1;if depth>=4 then raise exception using errcode='22023',message='repost_depth_exceeded';end if;
   select * into p from feed.posts where id=p.original_post_id for share;
  end loop;
  perform private.consume_feed_quota('post_create');
  insert into feed.posts(id,author_id,text,audience,language,creation_request,is_repost,original_post_id,format_spans)
  values(requested_id,auth.uid(),requested_text,requested_audience,requested_language,fingerprint,true,original.id,spans);
  insert into feed.reposts(id,author_id,original_post_id,original_version,post_id,audience,creation_request,is_quote)
  values(requested_id,auth.uid(),original.id,original.version,requested_id,requested_audience,fingerprint,requested_text<>'')returning * into r;
 end if;
 select * into original from feed.posts where id=r.original_post_id;
 if not private.feed_post_accessible(auth.uid(),original)then raise exception using errcode='PT404',message='post_not_found';end if;
 return jsonb_build_object('id',r.id,'post_id',r.post_id,'original_post_id',r.original_post_id,'version',r.version,'created_at',r.created_at,'is_quote',r.is_quote);
end $$;

create or replace function private.sync_quote_repost()
returns trigger language plpgsql security definer set search_path=''as $$
begin
 update feed.reposts set deleted_at=new.deleted_at,moderation_status=new.moderation_status where post_id=new.id
   and (deleted_at is distinct from new.deleted_at or moderation_status is distinct from new.moderation_status);
 return null;
end $$;

create or replace function private.delete_feed_repost_impl(requested_id uuid,requested_repost uuid,expected_version integer)
returns jsonb language plpgsql security definer set search_path=''as $$
declare r feed.reposts%rowtype;result jsonb;fingerprint jsonb:=jsonb_build_array('delete_repost',requested_repost,expected_version);
begin
 perform private.require_social_account();perform private.consume_feed_quota('post_delete_request');
 if expected_version is null or expected_version<1 then raise exception using errcode='22023',message='invalid_repost_version';end if;
 perform private.lock_recommendation_user(auth.uid());
 result:=private.replay_recommendation_action(auth.uid(),requested_id,fingerprint);if result is not null then return result;end if;
 -- Lock the publication before its repost, matching the post-state trigger.
 perform p.id from feed.posts p join feed.reposts rep on rep.post_id=p.id where rep.id=requested_repost and rep.author_id=auth.uid()for update of p;
 select * into r from feed.reposts where id=requested_repost and author_id=auth.uid()for update;
 if not found then raise exception using errcode='PT404',message='repost_not_found';end if;
 if r.version<>expected_version then raise exception using errcode='PT409',message='repost_version_conflict';end if;
 if r.deleted_at is null then
  perform private.consume_feed_quota('post_delete');
  update feed.reposts set deleted_at=statement_timestamp(),version=version+1 where id=r.id returning * into r;
  update feed.posts set deleted_at=r.deleted_at where id=r.post_id;
 end if;
 result:=jsonb_build_object('id',r.id,'version',r.version,'deleted',true,'replayed',false,'request_id',requested_id);
 insert into recsys.action_requests(user_id,id,payload,response)values(auth.uid(),requested_id,fingerprint,result);return result;
end $$;

create or replace function private.edit_feed_post_impl(requested_id uuid, expected_version integer, requested_text text, requested_formatting jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare p feed.posts%rowtype; spans jsonb;
begin
  perform private.require_active_account();
  if requested_text is null or char_length(requested_text)>1000 or (requested_text<>''and requested_text !~ '[^[:space:]]')
    or expected_version is null or expected_version < 1 then
    raise exception using errcode = '22023', message = 'invalid_post';
  end if;
  perform private.consume_feed_quota('post_edit_request');
  select * into p from feed.posts where id = requested_id and author_id = auth.uid()
    and deleted_at is null and moderation_status = 'allowed' for update;
  if not found then raise exception using errcode = 'P0002', message = 'post_not_found'; end if;
  if p.is_repost and p.text=''then raise exception using errcode='22023',message='plain_repost_not_editable';end if;
  if requested_text=''and p.photo_count=0 then raise exception using errcode='22023',message='empty_post';end if;
  if p.version <> expected_version then
    raise exception using errcode = '40001', message = 'post_version_conflict';
  end if;
  spans := case when requested_formatting is null and p.text = requested_text
    then p.format_spans else private.normalize_feed_formatting(requested_text, requested_formatting) end;
  if p.text = requested_text and p.format_spans = spans then return private.feed_post_json(p); end if;
  perform private.consume_feed_quota('post_edit');
  update feed.posts set text = requested_text, format_spans = spans where id = p.id returning * into p;
  return private.feed_post_json(p);
end $$;

create or replace function private.consume_feed_quota(requested_operation text)
returns void language plpgsql security definer set search_path = '' as $$
declare viewer uuid := auth.uid(); minute_limit integer; daily_limit integer;
  accepted integer; recent_count integer; today date := (statement_timestamp() at time zone 'UTC')::date;
begin
  if viewer is null then raise exception using errcode='42501',message='authentication_required'; end if;
  if requested_operation='post_create' then
    -- The create RPC has already acquired the per-user post_create_request
    -- quota row lock. Count soft-deleted posts too: deletion cannot evade this.
    select count(*) into recent_count from (select 1 from feed.posts where author_id=viewer
      and created_at>statement_timestamp()-interval '1 hour' limit 12) recent;
    if recent_count>=12 then raise exception using errcode='42901',message='post_hourly_rate_limited'; end if;
    insert into private.feed_operation_limits as l(user_id,operation,window_started_at,request_count,day_utc,day_count)
      values(viewer,requested_operation,statement_timestamp(),recent_count+1,today,1)
    on conflict(user_id,operation) do update set request_count=recent_count+1,window_started_at=statement_timestamp(),
      day_utc=today,day_count=case when l.day_utc<today then 1 else l.day_count+1 end;
    return;
  end if;
  case requested_operation
    when 'post_edit' then minute_limit:=6; daily_limit:=100;
    when 'post_delete' then minute_limit:=12; daily_limit:=100;
    when 'post_read' then minute_limit:=60; daily_limit:=86400;
    when 'post_create_request' then minute_limit:=60; daily_limit:=86400;
    when 'post_edit_request' then minute_limit:=60; daily_limit:=86400;
    when 'post_delete_request' then minute_limit:=60; daily_limit:=86400;
    when 'recommendation_read' then minute_limit:=60; daily_limit:=86400;
    when 'feed_events' then minute_limit:=30; daily_limit:=10000;
    when 'feed_action' then minute_limit:=120; daily_limit:=20000;
    when 'feed_preferences' then minute_limit:=30; daily_limit:=1000;
    else raise exception using errcode='22023',message='invalid_feed_operation';
  end case;
  insert into private.feed_operation_limits as l(user_id,operation,window_started_at,request_count,day_utc,day_count)
    values(viewer,requested_operation,statement_timestamp(),1,today,1)
  on conflict(user_id,operation) do update set
    window_started_at=case when l.window_started_at<=statement_timestamp()-interval '1 minute' then statement_timestamp() else l.window_started_at end,
    request_count=case when l.window_started_at<=statement_timestamp()-interval '1 minute' then 1 else l.request_count+1 end,
    day_utc=today,day_count=case when l.day_utc<today then 1 else l.day_count+1 end
  where (l.window_started_at<=statement_timestamp()-interval '1 minute' or l.request_count<minute_limit)
    and (l.day_utc<today or l.day_count<daily_limit)
  returning request_count into accepted;
  if accepted is null then raise exception using errcode='42901',message='feed_rate_limited'; end if;
end $$;

create or replace function private.get_friends_feed_impl(requested_session uuid,after_position integer,requested_limit integer)
returns jsonb language plpgsql security definer set search_path=''as $$
declare s feed.page_sessions%rowtype;page feed.page_metadata%rowtype;state recsys.user_states%rowtype;
 chosen uuid[];connections uuid[];items jsonb;more boolean;cursor integer;target uuid;current_post feed.posts%rowtype;delivery uuid;
begin
 perform private.require_social_account();perform private.consume_social_quota('friends_read');
 if requested_limit is null or requested_limit not between 1 and 30 or after_position is null or after_position< -1 then
 raise exception using errcode='22023',message='invalid_friends_cursor';end if;
 state:=private.lock_recommendation_user(auth.uid());
 if requested_session is null then
  if after_position<> -1 then raise exception using errcode='22023',message='invalid_friends_cursor';end if;
  if(select count(*)from feed.page_sessions where user_id=auth.uid()and expires_at>statement_timestamp())>=128 then
   raise exception using errcode='42901',message='feed_sessions_rate_limited';end if;
  insert into feed.page_sessions(id,user_id,sort,page_size,epoch)values(extensions.gen_random_uuid(),auth.uid(),'friends',requested_limit,state.epoch)returning * into s;
 else
  select * into s from feed.page_sessions where id=requested_session and user_id=auth.uid()for update;
  if not found then raise exception using errcode='PT404',message='friends_session_not_found';end if;
  if s.epoch<>state.epoch then raise exception using errcode='PT409',message='friends_session_invalidated';end if;
  if s.sort<>'friends'or s.page_size<>requested_limit then raise exception using errcode='22023',message='friends_cursor_context_mismatch';end if;
  if s.expires_at<=statement_timestamp()then raise exception using errcode='PT410',message='friends_session_expired';end if;
 end if;
 select array_agg(author_id)into connections from private.feed_timeline_authors(auth.uid());
 select * into page from feed.page_metadata where session_id=s.id and page_metadata.after_position=get_friends_feed_impl.after_position;
 if not found then
  if after_position<>s.next_position-1 then raise exception using errcode='22023',message='invalid_friends_cursor';end if;
  with friends as materialized(select unnest(connections)id),
  issued as materialized(
   select post_id from feed.page_items where session_id=s.id and post_id is not null),
  events as(
   select found.id,found.at from friends f cross join lateral(
    with unseen as materialized(
     select p.id,p.created_at from feed.posts p where p.author_id=f.id and p.created_at<=s.created_at
     and p.deleted_at is null and p.moderation_status='allowed'
     -- Connection identities were checked once above. Inline cheap row filters
     -- before the per-author limit; resolve full chains only for reposts and quotes.
     and(p.audience='public'or exists(select 1 from public.friendships rel
       where rel.user_one_id=least(auth.uid(),p.author_id)and rel.user_two_id=greatest(auth.uid(),p.author_id)))
     and not exists(select 1 from feed.reported_content_hides h where h.user_id=auth.uid()and h.target_type='post'and h.target_id=p.id)
     and(not p.is_repost or exists(select 1 from feed.posts quoted where quoted.id=p.id
       and private.feed_post_accessible(auth.uid(),quoted)))
     and p.id not in(select post_id from issued)
     order by p.created_at desc,p.id limit requested_limit+1
     )
    select id,created_at at from unseen
    order by created_at desc,id limit requested_limit+1)found
  ),eligible as(
   select id,at from events order by at desc,id limit requested_limit+1)
  select array_agg(id order by at desc,id)into chosen from eligible;
  chosen:=coalesce(chosen,'{}');more:=cardinality(chosen)>requested_limit;chosen:=chosen[1:requested_limit];cursor:=s.next_position;
  foreach target in array chosen loop
   select * into current_post from feed.posts where id=target;
   insert into recsys.deliveries(user_id,post_id,post_version,epoch,surface,model,embedding_model)
   values(auth.uid(),current_post.id,current_post.version,state.epoch,'friends','friends-v1',
    'intfloat/multilingual-e5-small@614241f622f53c4eeff9890bdc4f31cfecc418b3:onnx-int8:query')returning id into delivery;
   insert into feed.page_items(session_id,position,post_id,post_version,delivery_id)values(s.id,cursor,current_post.id,current_post.version,delivery);cursor:=cursor+1;
  end loop;
  update feed.page_sessions set next_position=cursor where id=s.id;
  insert into feed.page_metadata(session_id,after_position,last_position,has_more)values(s.id,after_position,cursor-1,more)returning * into page;
 end if;
 with friends as materialized(select unnest(connections)id),issued_page as materialized(
  select i.position,i.post_id,i.post_version,i.delivery_id from feed.page_items i
  where i.session_id=s.id and i.position>page.after_position and i.position<=page.last_position
 ),current_page as materialized(
  select i.position,selected.post,d.id delivery_id,d.valid_until delivery_expires_at,
   coalesce(v.version,0)action_version,l.post_id is not null liked
  -- The lateral LIMIT preserves the page-first lookup even when a cached plan
  -- still estimates empty tables after a burst of posts and issued pages.
  from issued_page i cross join lateral(
   select p as post from feed.posts p where p.id=i.post_id and p.version=i.post_version limit 1
  )selected
  join recsys.deliveries d on d.id=i.delivery_id and d.epoch=state.epoch and d.valid_until>statement_timestamp()
  left join recsys.post_action_versions v on v.user_id=auth.uid()and v.post_id=(selected.post).id
  left join feed.post_likes l on l.user_id=auth.uid()and l.post_id=(selected.post).id
 )select coalesce(jsonb_agg(jsonb_build_object('position',c.position,'delivery_id',c.delivery_id,
  'delivery_expires_at',c.delivery_expires_at,'post',private.feed_post_json(c.post)
    ||jsonb_build_object('action_version',c.action_version,'liked',c.liked))order by c.position),'[]')into items
 from current_page c where private.feed_post_accessible(auth.uid(),c.post)
 and exists(select 1 from friends f where f.id=(c.post).author_id);
 return jsonb_build_object('session_id',s.id,'expires_at',s.expires_at,'items',items,'has_more',page.has_more,
 'next_cursor',case when page.has_more then jsonb_build_object('session_id',s.id,'after_position',page.last_position)else null end);
end $$;

create or replace function private.feed_post_json_depth(p feed.posts, depth integer)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  viewer uuid := auth.uid();
  result jsonb;
  original feed.posts%rowtype;
  context jsonb;
begin
  if depth > 4 or not private.feed_post_accessible(viewer, p) then
    return null;
  end if;

  result := private.base_feed_post_json(p);
  -- The outer feed and detail RPCs already project their own reaction state.
  -- Nested rows carry only display state. An action still needs its own receipt.
  if depth > 0 then
    result := result || jsonb_build_object(
      'action_version', coalesce((
        select version from recsys.post_action_versions
        where user_id = viewer and post_id = p.id
      ), 0),
      'liked', exists(
        select 1 from feed.post_likes where user_id = viewer and post_id = p.id
      )
    );
  end if;

  if p.is_repost then
    select * into original from feed.posts where id = p.original_post_id;
    result := result || jsonb_build_object(
      'original', private.feed_post_json_depth(original, depth + 1)
    );
  end if;

  select coalesce(jsonb_agg(to_jsonb(chosen)), '[]') into context
  from (
    select r.id repost_id, r.author_id, u.username, r.created_at
    from feed.reposts r join public.profiles u on u.id = r.author_id
    where r.original_post_id = p.id and not r.is_quote
      and r.deleted_at is null and r.moderation_status = 'allowed'
      and r.author_id <> viewer
      and (
        exists(
          select 1 from public.friendships f
          where f.user_one_id = least(viewer, r.author_id)
            and f.user_two_id = greatest(viewer, r.author_id)
        ) or exists(
          select 1 from feed.author_follows f
          where f.follower_id = viewer and f.author_id = r.author_id and f.following
        )
      )
      and private.feed_post_visible(viewer, r.author_id, r.audience)
    order by r.created_at desc, r.id
    limit 3
  ) chosen;

  return result || jsonb_build_object(
    'author_relationship', private.feed_follow_state_json(viewer, p.author_id),
    'is_repost', p.is_repost,
    'reposted_by', context,
    'my_repost', (
      select jsonb_build_object('id', r.id, 'version', r.version)
      from feed.reposts r
      where r.author_id = viewer
        and r.original_post_id = case when p.is_repost and p.text='' then p.original_post_id else p.id end
        and not r.is_quote
        and r.deleted_at is null and r.moderation_status = 'allowed'
    ),
    'comment_count', coalesce((
      select comment_count from recsys.post_statistics where post_id = p.id
    ), 0),
    'repost_count', coalesce((
      select reposts from recsys.post_statistics where post_id = p.id
    ), 0)
  );
end;
$$;

-- Plain reposts boost their embedded post through the existing social source.
-- Keep their own publication rows out of the ranked and archive feeds.

create or replace function private.recommendation_post_allowed(viewer uuid,p feed.posts)
returns boolean language sql stable security definer set search_path=''as $$select not (p.is_repost and p.text='') and private.feed_post_accessible(viewer,p,true);$$;

create or replace function private.feed_archive_chunk(checkpoint_at timestamptz, checkpoint_id uuid)
returns setof feed.posts language sql stable set search_path='' as $$
    select candidates.* from (
        (select p.* from feed.posts p where checkpoint_id is not null
           and p.created_at=checkpoint_at and p.id>checkpoint_id
           and p.deleted_at is null and p.moderation_status='allowed' and not (p.is_repost and p.text='')
         order by p.created_at desc,p.id limit 129)
        union all
        (select p.* from feed.posts p where p.created_at<checkpoint_at
           and p.deleted_at is null and p.moderation_status='allowed' and not (p.is_repost and p.text='')
         order by p.created_at desc,p.id limit 129)
    ) candidates order by created_at desc,id limit 129;
$$;

create or replace function recsys.load_refresh_candidates(viewer uuid, requested_lease uuid, requested_epoch integer,
  requested_model text, requested_profile jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb;
begin
  perform private.require_refresh_lease(viewer,requested_lease);
  if not exists(select 1 from recsys.user_states where user_id=viewer and epoch=requested_epoch) then return '[]'::jsonb; end if;
  if jsonb_typeof(requested_profile)<>'array' or jsonb_array_length(requested_profile)>8 then
    raise exception using errcode='22023',message='invalid_profile'; end if;
  with social as materialized(
    select case when f.user_one_id=viewer then f.user_two_id else f.user_one_id end author_id
      from public.friendships f where f.user_one_id=viewer or f.user_two_id=viewer
  ), followed as materialized(
    select author_id from feed.author_follows where follower_id=viewer and following
      and private.feed_follow_user_visible(viewer,author_id)
  ), affinity as materialized(
    select distinct author_id from(
      (select p.author_id from feed.post_likes l join feed.posts p on p.id=l.post_id and p.version=l.post_version
        where l.user_id=viewer and l.epoch=requested_epoch and l.created_at>statement_timestamp()-interval '30 days'
          and p.deleted_at is null and p.moderation_status='allowed'and private.feed_post_visible(viewer,p.author_id,p.audience)
        order by l.created_at desc,l.post_id limit 100)
      union all
      (select p.author_id from recsys.daily_exposures e join feed.posts p on p.id=e.post_id and p.version=e.post_version
        where e.user_id=viewer and e.epoch=requested_epoch and e.engaged_at>statement_timestamp()-interval '7 days'
          and(e.active_ms>=5000 or e.opened)and p.deleted_at is null and p.moderation_status='allowed'and private.feed_post_visible(viewer,p.author_id,p.audience)
        order by e.engaged_at desc,e.post_id limit 100)
      union all
      (select p.author_id from recsys.social_feedback f join feed.posts p on p.id=f.post_id and p.version=f.post_version
       where f.user_id=viewer and f.epoch=requested_epoch and f.created_at>statement_timestamp()-interval '30 days'
       and private.social_feedback_allowed(viewer,f)and private.feed_post_accessible(viewer,p)
       order by f.created_at desc,f.post_id limit 100)
    )evidence where private.feed_post_visible(viewer,author_id,'friends')or private.feed_post_visible(viewer,author_id,'public')
    order by author_id limit 20
  ), seen as materialized(select post_id,max(last_seen_at)at from recsys.daily_exposures
    where user_id=viewer and last_seen_at>statement_timestamp()-interval '24 hours' group by post_id),
  topics as materialized(
    select (c->>'vector')::extensions.vector(384) embedding from jsonb_array_elements(requested_profile)c
      where not(c->>'negative')::boolean
  ), pool as (
    (select id,'fresh'::text source from feed.posts where created_at>statement_timestamp()-interval '7 days' and author_id<>viewer
      and deleted_at is null and moderation_status='allowed' and not (is_repost and text='') and not exists(select 1 from seen where seen.post_id=feed.posts.id)
      order by created_at desc,id limit 300)
    union all
    (select p.id,'social' from social s join feed.posts p on p.author_id=s.author_id
      where p.created_at>statement_timestamp()-interval '7 days' and p.deleted_at is null and p.moderation_status='allowed'
      and not (p.is_repost and p.text='')
      order by p.created_at desc,p.id limit 200)
    union all
    (select p.id,'following' from followed f cross join lateral(
      select post.id,post.created_at from feed.posts post where post.author_id=f.author_id
        and post.created_at>statement_timestamp()-interval '7 days'
        and post.deleted_at is null and post.moderation_status='allowed' and not (post.is_repost and post.text='')
      order by post.created_at desc,post.id limit 10)p
      order by p.created_at desc,p.id limit 200)
    union all
    (select p.id,'author_affinity' from affinity a cross join lateral(
      select id,created_at from feed.posts where author_id=a.author_id and deleted_at is null and moderation_status='allowed'
        and not (is_repost and text='')
        and created_at>statement_timestamp()-interval '7 days'order by created_at desc,id limit 10
    )p order by p.created_at desc,p.id limit 150)
    union all
    (select p.id,'popular' from (select st.post_id,st.quality from recsys.post_statistics st
      where not exists(select 1 from feed.reposts repost where repost.id=st.post_id and not repost.is_quote)
      order by st.quality desc,st.post_id limit 500)st join feed.posts p on p.id=st.post_id
      where p.created_at>statement_timestamp()-interval '7 days' and p.deleted_at is null and p.moderation_status='allowed'
      and not (p.is_repost and p.text='')
      order by st.quality desc,p.id limit 150)
    union all
    (select p.id,'discovery' from (select * from feed.posts where author_id<>viewer and deleted_at is null and moderation_status='allowed'
      and not (is_repost and text='')
      and created_at>statement_timestamp()-interval '7 days'order by created_at desc,id limit 1000)p left join recsys.author_statistics coverage on coverage.author_id=p.author_id
      where p.created_at>statement_timestamp()-interval '7 days' and p.deleted_at is null and p.moderation_status='allowed'
      and not (p.is_repost and p.text='')
      and coalesce(coverage.viewers,0)<20 and coalesce(coverage.impressions,0)<200 and not exists(select 1 from seen where seen.post_id=p.id)
      order by p.created_at desc,p.id limit 150)
    union all
    (select p.id,'read_fallback' from seen join feed.posts p on p.id=seen.post_id
      where p.created_at>statement_timestamp()-interval '7 days' and p.deleted_at is null and p.moderation_status='allowed'
      and not (p.is_repost and p.text='')
      order by seen.at,p.id limit 200)
    union all
    select found.post_id,'semantic' from topics t cross join lateral(
      select em.post_id from recsys.post_embeddings em where em.model=requested_model
        order by em.embedding operator(extensions.<=>) t.embedding limit 100
    )found
    union all
    (select r.original_post_id,'friends_repost'from social f join feed.reposts r on r.author_id=f.author_id
     where not r.is_quote and r.deleted_at is null and r.moderation_status='allowed'
     and r.created_at>statement_timestamp()-interval '7 days'and private.feed_post_visible(viewer,r.author_id,r.audience)
     order by r.created_at desc,r.id limit 200)
    union all
    (select p.id,'nearby' from (
      select post.id,post.latitude,post.longitude,l.latitude origin_lat,l.longitude origin_lon
      from public.user_locations l join feed.posts post on post.latitude is not null
      where l.user_id=viewer and l.updated_at>statement_timestamp()-interval '12 hours'
        and post.created_at>statement_timestamp()-interval '7 days'and post.author_id<>viewer
        and post.deleted_at is null and post.moderation_status='allowed'
        and post.latitude between l.latitude-degrees(50000.0/6371000)and l.latitude+degrees(50000.0/6371000)
        and(abs(post.longitude-l.longitude)<=private.feed_geo_longitude_delta(l.latitude,50000)
          or abs(post.longitude-l.longitude)>=360-private.feed_geo_longitude_delta(l.latitude,50000))
      order by post.created_at desc,post.id limit 500
    )p where private.feed_geo_distance(p.latitude,p.longitude,p.origin_lat,p.origin_lon)<=50000 limit 50)
  ), ids as materialized(select id,array_agg(distinct source order by source) sources from pool group by id),
  -- Fence the bounded retrieval result before applying expensive per-post
  -- permissions. Otherwise the planner may scan/check every post first, then
  -- repeatedly join that result to each candidate under a poor row estimate.
  candidate_posts as materialized(select p.* from ids join feed.posts p on p.id=ids.id),
  authors as materialized(
    select distinct p.author_id,p.audience from candidate_posts p
  ), allowed as materialized(select a.* from authors a where private.feed_post_visible(viewer,a.author_id,a.audience)),
  candidates as (
    select p.id,p.author_id,p.version,p.created_at,coalesce(em.embedding::text,'') vector,ids.sources,
      (exists(select 1 from social where author_id=p.author_id)or exists(select 1 from affinity where author_id=p.author_id)or exists(select 1 from followed where author_id=p.author_id)or 'friends_repost'=any(ids.sources)) social,'nearby'=any(ids.sources)nearby,coalesce(st.impressions,0)impressions,
      coalesce(st.likes,0)likes,coalesce(st.reposts,0)reposts,coalesce(coverage.impressions,0)author_impressions,coalesce(coverage.viewers,0)author_viewers,seen.at is not null seen
    from ids join candidate_posts p on p.id=ids.id join allowed a on a.author_id=p.author_id and a.audience=p.audience
    left join recsys.post_embeddings em on em.post_id=p.id and em.post_version=p.version and em.model=requested_model
    left join recsys.post_statistics st on st.post_id=p.id left join recsys.author_statistics coverage on coverage.author_id=p.author_id left join seen on seen.post_id=p.id
    where p.author_id<>viewer and not (p.is_repost and p.text='') and private.feed_post_accessible(viewer,p)
      and p.created_at>statement_timestamp()-interval '7 days'
      and not exists(select 1 from recsys.hidden_authors h where h.user_id=viewer and h.author_id=p.author_id)
      and not exists(select 1 from recsys.semantic_suppressions h where h.user_id=viewer and h.post_id=p.id)
    order by p.id limit 1200
  )select coalesce(jsonb_agg(to_jsonb(c)order by c.id),'[]'::jsonb)into result from candidates c;
  return result;
end $$;
