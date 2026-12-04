import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {literal, marker, uuid} from './fixture_scope.mjs';

const version = 'pagination-lab-inbox-v1';
const pageSize = 20;
const reactionGroups = 40;
const extraGroups = 9;
const moderatedCommentText = 'лаб · комментарий скрыт модерацией\n'
  + 'это тестовый текст для проверки карточки. откройте её онлайн, затем закройте и откройте без сети. '
  + 'эти две строки должны остаться доступными целиком.';

function fixture(lab) {
  const {run, owner, users} = lab.state;
  const actors = users.filter(user => user.index >= 2).slice(-6);
  assert.match(run, /^[a-f0-9]{12}$/);
  assert.equal(actors.length, 6, 'Inbox needs six seeded test actors');
  const participantIds = [owner, ...actors].map(user => user.id);
  assert.equal(new Set(participantIds).size, participantIds.length);
  for (const userId of participantIds) assert.match(userId, uuid);
  const digest = createHash('sha256').update(`inbox:${run}`).digest('hex');
  const prefix = `${digest.slice(0, 8)}-${digest.slice(8, 12)}-4000-8000-`;
  const id = slot => prefix + String(slot).padStart(12, '0');
  return {
    run, owner, actors, participantIds, id,
    posts: Array.from({length: 44}, (_, index) => id(index + 1)),
    focusPost: id(41), removablePost: id(42), previewPost: id(43),
    moderatedPost: id(44), focusRoot: id(101), focusReply: id(126),
    removableRoot: id(127), removableReply: id(128), preview: id(129),
    likedComment: id(130), moderatedComment: id(131), moderatedCommentWithText: id(132),
    repost: id(201), quote: id(202), postDecision: id(203),
    removalRequest: id(204), commentDecision: id(205), commentWithTextDecision: id(206),
  };
}

function requireInboxSchema(lab) {
  const installed = lab.data(`select to_jsonb(
    to_regprocedure('public.get_feed_inbox(uuid,integer)') is not null
    and to_regprocedure('public.get_feed_inbox_unread(uuid)') is not null
    and to_regprocedure('public.get_feed_inbox_moderation(uuid)') is not null
    and to_regprocedure('public.get_feed_comment_context(uuid,uuid)') is not null
  );`);
  if (!installed) {
    throw Error('Apply the workspace migrations to local Supabase before running the inbox lab');
  }
}

function commentsSql(rows, tag) {
  const tuples = rows.map(([id, postId, rootId, replyTo, authorId, text, createdAt]) =>
    `(${literal(id)}, ${literal(postId)}, ${literal(rootId)}, ${replyTo ? literal(replyTo) : 'null'},
      ${literal(authorId)}, ${literal(text)}, ${createdAt})`).join(',\n');
  return `
    insert into feed.comments(id,post_id,root_id,reply_to_id,author_id,text,post_version,creation_request,created_at,updated_at)
    select row.id::uuid,p.id,row.root_id::uuid,row.reply_to::uuid,row.author_id::uuid,row.body,p.version,
      ${tag}, row.created_at, row.created_at
    from (values ${tuples}) row(id,post_id,root_id,reply_to,author_id,body,created_at)
    join feed.posts p on p.id = row.post_id::uuid
    on conflict (id) do nothing;`;
}

export function seedInbox(lab) {
  requireInboxSchema(lab);
  const f = fixture(lab);
  const {id, owner, actors} = f;
  const tag = `${literal(JSON.stringify({fixture: version, run: f.run}))}::jsonb`;
  const postRows = f.posts.map((postId, index) => {
    const number = index + 1;
    const caption = {
      41: ' · глубокая ветка', 42: ' · цель для удаления',
      43: ' · комментарий и лайк', 44: ' · решение модерации',
    }[number] ?? '';
    return `(${literal(postId)}::uuid, ${literal(`входящие лаб ${String(number).padStart(3, '0')}${caption}`)})`;
  }).join(',\n');
  const clock = seconds => `statement_timestamp() + interval '${seconds} second'`;
  const roots = Array.from({length: 25}, (_, index) => {
    const root = id(101 + index);
    return [root, f.focusPost, root, null, owner.id,
      index === 0 ? 'лаб · корень глубокой ветки' : `лаб · корневой комментарий ${index}`,
      clock(-14_400 + index)];
  });
  roots.push(
    [f.removableRoot, f.removablePost, f.removableRoot, null, owner.id, 'лаб · корень для проверки удаления', clock(-70)],
    [f.likedComment, f.previewPost, f.likedComment, null, owner.id, 'лаб · комментарий с лайком', clock(-65)],
    [f.moderatedComment, f.previewPost, f.moderatedComment, null, owner.id, 'лаб · решение по комментарию', clock(-60)],
    [f.moderatedCommentWithText, f.previewPost, f.moderatedCommentWithText, null, owner.id,
      moderatedCommentText, clock(-61)],
  );
  const earlierReplies = Array.from({length: 23}, (_, index) => [
    id(140 + index), f.focusPost, f.focusRoot, f.focusRoot, owner.id,
    `лаб · предыдущий ответ ${index + 1}`, clock(-7200 + index),
  ]);
  const notifications = [
    [f.focusReply, f.focusPost, f.focusRoot, id(162), actors[0].id, 'лаб · глубокий ответ', clock(-10)],
    [f.removableReply, f.removablePost, f.removableRoot, f.removableRoot, actors[1].id, 'лаб · ответ для удаления', clock(-15)],
    [f.preview, f.previewPost, f.preview, null, actors[2].id, 'лаб · новый комментарий к публикации', clock(-20)],
  ];
  const likeRows = f.posts.slice(0, reactionGroups).flatMap((postId, index) => {
    const likers = index === 0 ? actors : [actors[index % actors.length]];
    return likers.map(actor => `(${literal(postId)}::uuid, ${literal(actor.id)}::uuid, ${clock(-30 - index)})`);
  }).join(',\n');
  const commentIds = [...roots, ...earlierReplies, ...notifications].map(row => literal(row[0]));
  const actorIds = f.participantIds.map(literal).join(',');
  const result = lab.data(`
    begin;
    select pg_advisory_xact_lock(hashtextextended(${literal('pagination-lab-inbox:' + f.run)}, 0));
    do $$
    begin
      if (select count(*) from auth.users
          where id in (${actorIds})
          and raw_user_meta_data->>'pagination_lab' = ${literal(marker)}
          and raw_user_meta_data->>'pagination_run' = ${literal(f.run)}) <> ${f.participantIds.length} then
        raise exception 'Inbox fixture accounts do not belong to this lab';
      end if;
    end $$;

    insert into feed.posts(id,author_id,text,audience,language,creation_request)
    select id,${literal(owner.id)},caption,'public','ru',${tag} from (values ${postRows}) row(id,caption)
    on conflict (id) do nothing;
    do $$
    begin
      if (select count(*) from feed.posts where id in (${f.posts.map(literal)})
          and author_id = ${literal(owner.id)} and creation_request = ${tag}) <> ${f.posts.length} then
        raise exception 'Inbox fixture publication ID conflicts with existing content';
      end if;
    end $$;

    ${commentsSql(roots, tag)}
    ${commentsSql(earlierReplies, tag)}
    ${commentsSql(notifications, tag)}
    do $$
    begin
      if (select count(*) from feed.comments where id in (${commentIds})
          and creation_request = ${tag}) <> ${commentIds.length} then
        raise exception 'Inbox fixture comment ID conflicts with existing content';
      end if;
    end $$;

    insert into feed.post_likes(post_id,user_id,post_version,epoch,created_at)
    select p.id,row.actor,p.version,coalesce(s.epoch,1),row.at
    from (values ${likeRows}) row(post_id,actor,at) join feed.posts p on p.id=row.post_id
    left join recsys.user_states s on s.user_id=row.actor
    on conflict (user_id,post_id) do nothing;
    insert into feed.comment_likes(user_id,comment_id,comment_version,post_version,epoch,created_at)
    select ${literal(actors[3].id)},c.id,c.version,c.post_version,coalesce(s.epoch,1),${clock(-25)}
    from feed.comments c left join recsys.user_states s on s.user_id=${literal(actors[3].id)}
    where c.id=${literal(f.likedComment)}
    on conflict (user_id,comment_id) do nothing;

    set local role authenticated;
    select set_config('request.jwt.claim.sub',${literal(actors[4].id)},true);
    select public.create_feed_repost(${literal(f.repost)},${literal(f.posts[1])},'','public','ru');
    select set_config('request.jwt.claim.sub',${literal(actors[5].id)},true);
    select public.create_feed_repost(${literal(f.quote)},${literal(f.posts[2])},'лаб · цитата публикации','public','ru');
    reset role;
    do $$
    declare decision record;
    begin
      for decision in select * from (values
        (${literal(f.postDecision)}::uuid, 'post', ${literal(f.moderatedPost)}::uuid, 'spam', true),
        (${literal(f.commentDecision)}::uuid, 'comment', ${literal(f.moderatedComment)}::uuid, 'privacy', false),
        (${literal(f.commentWithTextDecision)}::uuid, 'comment', ${literal(f.moderatedCommentWithText)}::uuid, 'privacy', true)
      ) as fixture(id, material_kind, target, reason, allow_excerpt)
      loop
        if exists (
          select from feed.inbox_groups g join feed.inbox_events e on e.group_id = g.id
          where g.subject_id = decision.id and g.recipient_id = ${literal(owner.id)}
            and g.kind = decision.material_kind || '_moderated' and e.source_id = decision.target
        ) then continue; end if;
        if not private.moderate_feed_content(
          decision.id, decision.material_kind, decision.target, decision.reason, decision.allow_excerpt
        ) then
          raise exception 'Inbox fixture moderation notice was not created';
        end if;
      end loop;
    end $$;
    select jsonb_build_object('replyRemoved',deleted_at is not null)
    from feed.comments where id=${literal(f.removableReply)};
    commit;
  `);
  return {groups: reactionGroups + extraGroups - Number(result.replyRemoved), ...result};
}

export async function verifyInbox(lab) {
  requireInboxSchema(lab);
  const f = fixture(lab);
  const owner = f.owner;
  const session = await lab.session(owner);
  const read = (rpc, args = {}) => lab.rpc(owner, rpc, args, session);
  const targetIds = new Set([...f.posts, f.repost, f.quote]);
  const decisions = [
    ['post', f.postDecision, f.moderatedPost, 'входящие лаб 044 · решение модерации'],
    ['comment', f.commentDecision, f.moderatedComment, undefined],
    ['comment', f.commentWithTextDecision, f.moderatedCommentWithText, moderatedCommentText],
  ];
  const decisionIds = new Set(decisions.map(([, decisionId]) => decisionId));
  const fixtureRows = [];
  const allIds = new Set();
  const cursors = new Set();
  const sizes = [];
  let cursor = null;
  let replayed = false;
  let unreadInList = 0;
  for (let page = 0; page < 16; page++) {
    const params = {requested_cursor: cursor, requested_limit: pageSize};
    const result = await read('get_feed_inbox', params);
    assert.ok(result.items.length <= pageSize, 'Oversized inbox page');
    let count = 0;
    for (const item of result.items) {
      assert.ok(!allIds.has(item.id), 'Duplicate inbox row');
      allIds.add(item.id);
      if (item.unread) unreadInList++;
      if (targetIds.has(item.post_id) || decisionIds.has(item.decision_id)) {
        fixtureRows.push(item);
        count++;
      }
    }
    if (count) sizes.push(count);
    if (page === 1) {
      const replay = await read('get_feed_inbox', params);
      assert.deepEqual(replay.items.map(item => item.id), result.items.map(item => item.id));
      assert.equal(replay.next_cursor, result.next_cursor);
      replayed = true;
    }
    cursor = result.next_cursor;
    if (cursor === null) break;
    assert.ok(!cursors.has(cursor), 'Inbox cursor loop');
    cursors.add(cursor);
  }
  assert.equal(cursor, null, 'Inbox scan did not terminate');
  assert.ok(replayed && sizes.length >= 3, 'Expected at least three pages of inbox fixtures');

  let unreadCount = 0;
  cursors.clear();
  for (let page = 0; page < 8; page++) {
    const result = await read('get_feed_inbox_unread', {requested_cursor: cursor});
    unreadCount += result.unread_count;
    cursor = result.next_cursor;
    if (cursor === null) break;
    assert.ok(!cursors.has(cursor), 'Unread inbox cursor loop');
    cursors.add(cursor);
  }
  assert.equal(cursor, null, 'Unread inbox scan did not terminate');
  assert.equal(unreadCount, unreadInList, 'Unread badge differs from the inbox');

  const context = (postId, commentId) => read('get_feed_comment_context', {
    requested_post: postId, requested_comment: commentId,
  });
  const hasPostSnapshot = lab.data(`select to_jsonb(exists (
    select from feed.inbox_moderation_details d
    join feed.inbox_groups g on g.id = d.group_id
    where g.subject_id = ${literal(f.postDecision)} and g.recipient_id = ${literal(owner.id)}
  ));`);
  const removed = await context(f.removablePost, f.removableReply) === null;
  assert.equal(
    fixtureRows.length, reactionGroups + extraGroups - Number(removed),
    'Missing or extra inbox fixtures',
  );
  const likeRows = fixtureRows.filter(item => item.kind === 'post_like');
  assert.deepEqual(likeRows.map(item => item.post_id), f.posts.slice(0, reactionGroups));
  const grouped = likeRows[0];
  assert.equal(grouped.actor_count, f.actors.length);
  assert.equal(grouped.actors.length, 3);
  assert.ok(grouped.actors.every(actor => f.actors.some(user => user.id === actor.id)));

  for (const [kind, destination] of [
    ['post_comment', f.previewPost], ['comment_like', f.previewPost],
    ['post_repost', f.repost], ['post_quote', f.quote],
  ]) {
    assert.ok(fixtureRows.some(item => item.kind === kind && item.post_id === destination));
  }
  for (const [material, decisionId, materialId, text] of decisions) {
    assert.ok(fixtureRows.some(item =>
      item.kind === `${material}_moderated` && item.decision_id === decisionId && item.actors.length === 0));
    const details = await read('get_feed_inbox_moderation', {requested_decision: decisionId});
    assert.equal(details?.material_id, materialId);
    assert.equal(details.material_kind, material);
    const expectedText = material === 'post' && !hasPostSnapshot ? undefined : text;
    assert.equal(details.excerpt, expectedText, 'Moderation text must follow the decision');
  }
  const [peer] = f.actors;
  const peerSession = await lab.session(peer);
  assert.equal(await lab.rpc(peer, 'get_feed_inbox_moderation', {
    requested_decision: f.commentWithTextDecision,
  }, peerSession), null);
  assert.ok(fixtureRows.some(item => item.kind === 'comment_reply' && item.comment_id === f.focusReply));
  assert.equal(fixtureRows.some(item => item.comment_id === f.removableReply), !removed);

  const roots = await read('get_feed_comments', {requested_post: f.focusPost});
  const replies = await read('get_feed_comment_replies', {requested_post: f.focusPost, requested_root: f.focusRoot});
  assert.ok(roots.next_cursor && !roots.items.some(item => item.id === f.focusRoot));
  assert.ok(replies.next_cursor && !replies.items.some(item => item.id === f.focusReply));
  const focus = await context(f.focusPost, f.focusReply);
  assert.equal(focus?.root.id, f.focusRoot);
  assert.equal(focus?.reply.id, f.focusReply);
  assert.equal(await context(f.previewPost, f.focusReply), null);
  return {groups: fixtureRows.length, pages: sizes, groupedActors: grouped.actor_count, unreadCount,
    replayed, deepRootAndReply: true, moderationDetails: true, replyRemoved: removed};
}

export async function removeInboxReply(lab) {
  requireInboxSchema(lab);
  const f = fixture(lab);
  const belongsToFixture = lab.data(`select to_jsonb(exists (
    select from feed.comments c join feed.posts p on p.id=c.post_id
    join auth.users actor on actor.id=c.author_id join auth.users owner on owner.id=p.author_id
    where c.id=${literal(f.removableReply)} and c.post_id=${literal(f.removablePost)}
      and c.author_id=${literal(f.actors[1].id)} and p.author_id=${literal(f.owner.id)}
      and actor.raw_user_meta_data->>'pagination_lab'=${literal(marker)}
      and owner.raw_user_meta_data->>'pagination_lab'=${literal(marker)}
      and actor.raw_user_meta_data->>'pagination_run'=${literal(f.run)}
      and owner.raw_user_meta_data->>'pagination_run'=${literal(f.run)}
      and c.creation_request->>'fixture'=${literal(version)}
      and p.creation_request->>'fixture'=${literal(version)}
      and c.creation_request->>'run'=${literal(f.run)} and p.creation_request->>'run'=${literal(f.run)}
  ));`);
  if (!belongsToFixture) throw Error('Run seedInbox for this lab first');
  const actor = f.actors[1];
  const auth = await lab.session(actor);
  const context = await lab.rpc(actor, 'get_feed_comment_context', {
    requested_post: f.removablePost, requested_comment: f.removableReply,
  }, auth);
  if (context === null) return {replyRemoved: true, alreadyUnavailable: true};
  assert.equal(context.reply?.id, f.removableReply);
  assert.equal(context.reply.author?.id, actor.id);
  await lab.rpc(actor, 'delete_feed_comment', {
    requested_id: f.removalRequest, requested_comment: f.removableReply,
    expected_version: context.reply.version,
  }, auth);
  return {replyRemoved: true};
}
