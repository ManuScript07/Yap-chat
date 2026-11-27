-- Return the authoritative count in the deletion receipt and in idempotent replays.
create or replace function private.mutate_feed_comment_impl(
  requested_id uuid, requested_comment uuid, expected_version integer,
  requested_text text, deleting boolean
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c feed.comments%rowtype;
  p feed.posts%rowtype;
  result jsonb;
  total bigint;
  total_revision bigint;
  fingerprint jsonb := jsonb_build_array(
    'comment_mutation', requested_comment, expected_version, requested_text, deleting
  );
begin
  perform private.require_social_account();
  perform private.consume_social_quota(case when deleting then 'comment_delete' else 'comment_edit' end);
  if deleting is null or expected_version is null or expected_version < 1 or
     (not deleting and (requested_text is null or char_length(requested_text) not between 1 and 200
       or requested_text !~ '[^[:space:]]')) then
    raise exception using errcode = '22023', message = 'invalid_comment';
  end if;

  perform private.lock_recommendation_user(auth.uid());
  result := private.replay_recommendation_action(auth.uid(), requested_id, fingerprint);
  if result is not null then return result; end if;

  select post.* into p from feed.comments subject
    join feed.posts post on post.id = subject.post_id
    where subject.id = requested_comment for share of post;
  if not found or not private.feed_post_accessible(auth.uid(), p) then
    raise exception using errcode = 'PT404', message = 'comment_not_found';
  end if;
  select * into c from feed.comments where id = requested_comment and author_id = auth.uid() for update;
  if not found then raise exception using errcode = 'PT404', message = 'comment_not_found'; end if;
  if c.version <> expected_version then
    raise exception using errcode = 'PT409', message = 'comment_version_conflict';
  end if;
  if not deleting and (c.deleted_at is not null or c.moderation_status <> 'allowed') then
    raise exception using errcode = '22023', message = 'comment_unavailable';
  end if;

  if deleting and c.deleted_at is null then
    update feed.comments set text = '', deleted_at = statement_timestamp(),
      updated_at = statement_timestamp(), version = version + 1 where id = c.id returning * into c;
  elsif not deleting and c.text <> requested_text then
    update feed.comments set text = requested_text, version = version + 1,
      updated_at = statement_timestamp() where id = c.id returning * into c;
  end if;
  result := jsonb_build_object('id', c.id, 'version', c.version, 'deleted', c.deleted_at is not null,
    'request_id', requested_id, 'replayed', false);

  if deleting then
    select st.comment_count, st.comment_count_revision into total, total_revision
      from recsys.post_statistics st where st.post_id = c.post_id;
    result := result || jsonb_build_object('post_comment_count', coalesce(total, 0),
      'post_comment_count_revision', coalesce(total_revision, 0));
  end if;
  insert into recsys.action_requests(user_id, id, payload, response)
    values (auth.uid(), requested_id, fingerprint, result);
  return result;
end $$;
