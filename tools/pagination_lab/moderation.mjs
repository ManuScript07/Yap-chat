import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readPhotoFixture} from './feed_photos.mjs';
import {literal, marker, uuid} from './fixture_scope.mjs';

const fixtureMark = 'pagination-lab-moderation-photo-v1';
const operator = 'pagination lab';
const samples = [
  {key: 'removed', text: 'лаб · удалённый пост с фото', reason: 'spam',
    names: ['square'], excerpt: true, removed: true},
  {key: 'restricted', text: 'лаб · показ материала запрещён', reason: 'privacy',
    names: ['landscape'], excerpt: false},
  {key: 'revocable', text: 'лаб · пост для отзыва доступа', reason: 'harassment',
    names: ['square'], excerpt: true},
  {key: 'allowed', text: 'лаб · текст и две миниатюры доступны', reason: 'rules_violation',
    names: ['portrait', 'landscape'], excerpt: true},
];

function fixture(lab) {
  const {run, owner, hub} = lab.state;
  assert.match(run, /^[a-f0-9]{12}$/);
  assert.match(owner.id, uuid);
  assert.match(hub.id, uuid);
  const id = key => {
    const hex = createHash('sha256').update(`${fixtureMark}:${run}:${key}`).digest('hex');
    return `${hex.slice(0,8)}-${hex.slice(8,12)}-4${hex.slice(13,16)}-8${hex.slice(17,20)}-${hex.slice(20,32)}`;
  };
  const cases = samples.map(sample => ({
    ...sample, post: id(sample.key), decision: id(`decision:${sample.key}`),
  }));
  const tag = `${literal(JSON.stringify({fixture: fixtureMark, run}))}::jsonb`;
  const ownerClause = `id = ${literal(owner.id)}
    and raw_user_meta_data->>'pagination_lab' = ${literal(marker)}
    and raw_user_meta_data->>'pagination_run' = ${literal(run)}`;
  return {owner, hub, id, cases, tag, ownerClause, lock: literal(`${fixtureMark}:${run}`)};
}

function requireSchema(lab) {
  if (!lab.data(`select to_jsonb(
    to_regprocedure('private.remove_feed_content(uuid,text,uuid,text,text,boolean,uuid)') is not null
    and to_regprocedure('public.claim_feed_moderation_thumbnail(uuid,uuid)') is not null
  );`)) {
    throw Error('Примените миграции модерации к локальной Supabase.');
  }
}

function media(f, cases) {
  return cases.flatMap(sample => sample.names.map((name, slot) => {
    const photo = f.id(`photo:${sample.key}:${slot}`);
    const prefix = `${f.owner.id}/${sample.post}/${photo}/${f.id(`lease:${sample.key}:${slot}`)}`;
    const asset = readPhotoFixture(name);
    return {
      ...asset, photo, slot, post: sample.post,
      source: `${prefix}/source.jpg`, image: `${prefix}/image.jpg`,
      thumbnail: `${prefix}/thumbnail.jpg`,
    };
  }));
}

export async function seedModeration(lab) {
  requireSchema(lab);
  const f = fixture(lab);
  const posts = f.cases.map(sample => literal(sample.post)).join(',');
  const existing = lab.data(`select jsonb_build_object(
    'ownerExists', exists(select from auth.users where ${f.ownerClause}),
    'posts', (select count(*) from feed.posts where id in (${posts})),
    'decisions', (select count(*) from feed.inbox_groups g
      join feed.inbox_events e on e.group_id = g.id
      join feed.posts p on p.id = e.source_id
      where g.recipient_id = ${literal(f.owner.id)} and p.author_id = g.recipient_id
        and p.creation_request = ${f.tag}
        and (p.id, g.subject_id) in (${f.cases.map(sample =>
          `(${literal(sample.post)}::uuid,${literal(sample.decision)}::uuid)`).join(',')}))
  );`);
  assert.ok(existing.ownerExists, 'Владелец примеров не принадлежит этой лаборатории');
  if (existing.decisions === f.cases.length) return describe(lab, f);
  assert.equal(existing.posts, 0, 'Обнаружен конфликт идентификаторов примеров модерации');

  const rows = media(f, f.cases);
  const names = rows.flatMap(row => [row.image, row.thumbnail]).map(literal).join(',');
  const stored = new Set(lab.data(`select coalesce(jsonb_agg(name),'[]')
    from storage.objects where bucket_id = 'feed-media' and name in (${names});`));
  for (const row of rows) {
    for (const [path, bytes] of [[row.image, row.full], [row.thumbnail, row.thumb]]) {
      if (!stored.has(path)) {
        await lab.request(`/storage/v1/object/feed-media/${path}`, {
          method: 'POST', bytes, contentType: 'image/jpeg',
        });
      }
    }
  }

  lab.sql(`
    begin;
    select pg_advisory_xact_lock(hashtextextended(${f.lock}, 0));
    do $$ begin
      if not exists(select from auth.users where ${f.ownerClause}) then
        raise exception 'Moderation fixture owner is not in this lab';
      end if;
    end $$;
    insert into feed.posts(id,author_id,text,audience,language,photo_count,creation_request)
    values ${f.cases.map(sample =>
      `(${literal(sample.post)},${literal(f.owner.id)},${literal(sample.text)},'public','ru',${sample.names.length},${f.tag})`).join(',')};
    insert into feed.post_drafts(id,owner_id,published_at)
    select p.id,p.author_id,statement_timestamp() from feed.posts p where p.id in (${posts});
    insert into feed.photo_uploads(id,draft_id,slot,position,declared_bytes,declared_mime,source_path,
      state,image_path,thumbnail_path,width,height,image_bytes,thumbnail_bytes,sha256)
    values ${rows.map(row => `(${literal(row.photo)},${literal(row.post)},${row.slot},${row.slot},
      ${row.full.length},'image/jpeg',${literal(row.source)},'attached',${literal(row.image)},${literal(row.thumbnail)},
      ${row.size[0]},${row.size[1]},${row.full.length},${row.thumb.length},
      ${literal(createHash('sha256').update(row.full).digest('hex'))})`).join(',')};
    do $$ begin
      ${f.cases.map(sample => `
      if not ${sample.removed ? 'private.remove_feed_content' : 'private.moderate_feed_content'}(
        ${literal(sample.decision)},'post',${literal(sample.post)},${literal(sample.reason)},
        ${sample.removed ? `${literal(operator)},` : ''}${sample.excerpt}) then
        raise exception 'Moderation sample could not be created';
      end if;`).join('')}
    end $$;
    commit;
  `);
  return describe(lab, f);
}

function describe(lab, f) {
  const revoked = lab.data(`select to_jsonb(exists(
    select from private.feed_moderation_removals where decision_id = ${literal(f.id('revoke-preview'))}
  ));`);
  return {examples: f.cases.toReversed().map(sample => ({
    post: sample.post, decision: sample.decision, reason: sample.reason,
    text: sample.excerpt && !(revoked && sample.key === 'revocable') ? sample.text : null,
    previews: sample.excerpt && !sample.removed && !(revoked && sample.key === 'revocable')
      ? sample.names.length : 0,
  })), previewRevoked: revoked};
}

export function revokeModerationPreview(lab) {
  requireSchema(lab);
  const f = fixture(lab);
  const sample = f.cases.find(item => item.key === 'revocable');
  const result = lab.data(`
    begin;
    select pg_advisory_xact_lock(hashtextextended(${f.lock}, 0));
    select to_jsonb(private.remove_feed_content(
      ${literal(f.id('revoke-preview'))},'post',p.id,'privacy',${literal(operator)},false))
    from feed.posts p
    where p.id = ${literal(sample.post)} and p.author_id = ${literal(f.owner.id)}
      and p.creation_request = ${f.tag} and exists (
        select from auth.users where ${f.ownerClause}
      );
    commit;
  `);
  assert.equal(result, true, 'Сначала создайте примеры модерации в этой лаборатории');
  return {post: sample.post, previousDecision: sample.decision, previewRevoked: true};
}

export async function verifyModeration(lab) {
  requireSchema(lab);
  const f = fixture(lab);
  const {examples, previewRevoked} = describe(lab, f);
  const owner = await lab.session(f.owner);
  const other = await lab.session(f.hub);
  const edge = '/functions/v1/feed-moderation-thumbnail';
  for (const expected of examples) {
    const body = {requested_decision: expected.decision};
    const details = await lab.rpc(f.owner, 'get_feed_inbox_moderation', body, owner);
    assert.equal(details?.material_id, expected.post, 'Сначала создайте примеры модерации');
    assert.equal(details.excerpt ?? null, expected.text);
    assert.equal(details.review_photos?.length ?? 0, expected.previews);
    assert.equal(await lab.rpc(f.hub, 'get_feed_inbox_moderation', body, other), null);
    const sample = f.cases.find(item => item.post === expected.post);
    const photos = media(f, [sample]);
    const [first] = photos;
    const request = (row, session) => lab.request(edge, {
      method: 'POST', token: session.access_token, binary: true,
      body: {decision_id: expected.decision, photo_id: row.photo},
    });
    await assert.rejects(request(first, other), /: 404 thumbnail_not_found/);
    if (expected.previews) {
      for (const row of photos) assert.deepEqual(await request(row, owner), row.thumb);
      await assert.rejects(lab.request(`/storage/v1/object/feed-media/${first.thumbnail}`, {
        token: owner.access_token, binary: true,
      }), /: (400|403|404) /);
    } else {
      await assert.rejects(request(first, owner), /: 404 thumbnail_not_found/);
    }
  }
  return {verified: examples.length, previewRevoked};
}
