import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { createHash, createHmac, randomBytes, randomUUID } from 'node:crypto';
import { setTimeout as wait } from 'node:timers/promises';
import { feedWorkerStorage } from '../functions/feed-worker-storage/handler.ts';

const origin = 'http://127.0.0.1:55321';
assert.equal(process.env.YAP_SUPABASE_LOCAL_URL, origin);
const key = process.env.YAP_SUPABASE_LOCAL_SERVICE_KEY;
const anon = process.env.YAP_SUPABASE_LOCAL_ANON_KEY;
const jwtSecret = process.env.YAP_SUPABASE_LOCAL_JWT_SECRET;
assert.ok(key && anon && jwtSecret, 'Reject missing isolated Supabase configuration');
const runtime = process.env.YAP_TEST_MEDIA_GATEWAY_KEY && process.env.YAP_TEST_VISION_GATEWAY_KEY;
const workerKeys = runtime
  ? { media: process.env.YAP_TEST_MEDIA_GATEWAY_KEY, vision: process.env.YAP_TEST_VISION_GATEWAY_KEY,
    recommendations: process.env.YAP_TEST_RECOMMENDATION_GATEWAY_KEY }
  : { media: randomBytes(32).toString('hex'), vision: randomBytes(32).toString('hex'),
    recommendations: randomBytes(32).toString('hex') };
assert.ok(workerKeys.recommendations, 'Isolated recommendation fixture key required');
const gateway = feedWorkerStorage(origin, key, workerKeys);
const proxyOrigin = runtime ? 'http://127.0.0.1:55329' : origin;
const gatewayPath = '/functions/v1/feed-worker-storage';
const owner = randomUUID();
const post = randomUUID();
const photo = randomUUID();
const mediaWorker = randomUUID();
const wrongLease = randomUUID();
const sample = Buffer.from([255, 216, 255, 217]);
const source = Buffer.alloc(5 * 1024 * 1024, sample);
let sourcePath;
let lease;
let preparedPaths = [];

function sql(query) {
  const result = spawnSync('docker', [
    'exec', '-i', 'supabase_db_yap_stage7', 'psql', '-XqAt',
    '-v', 'ON_ERROR_STOP=1', '-U', 'postgres', '-d', 'postgres',
  ], { input: query, encoding: 'utf8' });
  assert.equal(result.status, 0, result.stderr);
  return result.stdout.trim();
}

const encode = (value) => Buffer.from(JSON.stringify(value)).toString('base64url');
function token(role) {
  const claims = `${encode({ alg: 'HS256', typ: 'JWT' })}.${encode({
    role, aud: 'authenticated', sub: owner, exp: Math.floor(Date.now() / 1000) + 600,
  })}`;
  return `${claims}.${createHmac('sha256', jwtSecret).update(claims).digest('base64url')}`;
}

const userToken = token('authenticated');

function rpc(name, params, token = userToken) {
  return fetch(`${origin}/rest/v1/rpc/${name}`, {
    method: 'POST',
    headers: { apikey: anon, authorization: `Bearer ${token}`, 'content-type': 'application/json' },
    body: JSON.stringify(params),
  });
}

async function request(operation, id, leaseHeader, status, method = 'GET', data,
  workerKey = operation === 'vision' ? workerKeys.vision : workerKeys.media) {
  const send = runtime ? fetch : gateway;
  const response = await send(new Request(
    `${proxyOrigin}${gatewayPath}/${operation}${id ? '/' + id : ''}`,
    { method, headers: {
      'x-feed-lease': leaseHeader, 'x-feed-worker-key': workerKey, 'content-type': 'image/jpeg',
    }, body: data },
  ));
  assert.equal(response.status, status, `${method} ${operation}`);
  assert.equal(response.headers.get('cache-control'), 'no-store');
  return response;
}

const mediaQueue = (action, body = {}, status = 200, workerKey = workerKeys.media) =>
  request('queue/media/' + action, null, '', status, 'POST', JSON.stringify(body), workerKey);

async function compareReadTimes() {
  const mediaToken = token('yap_feed_media_worker');
  const elapsed = { direct: [], gateway: [] };
  for (let pass = 0; pass < 11; pass++) {
    const direct = async () => {
      const response = await fetch(`${origin}/storage/v1/object/authenticated/feed-uploads/${sourcePath}`, {
        headers: { apikey: anon, authorization: `Bearer ${mediaToken}` },
      });
      assert.equal(response.status, 200);
      return response;
    };
    const proxied = () => request('source', photo, lease, 200);
    const cases = [['direct', direct], ['gateway', proxied]];
    if (pass % 2) cases.reverse();
    for (const [kind, transfer] of cases) {
      const start = performance.now();
      assert.equal((await (await transfer()).arrayBuffer()).byteLength, source.length);
      if (pass > 0) elapsed[kind].push(performance.now() - start);
    }
  }
  for (const [kind, samples] of Object.entries(elapsed)) {
    samples.sort((a, b) => a - b);
    console.log(`5 MiB read ${kind}: median ${Math.round((samples[4] + samples[5]) / 2)} ms, max ${Math.round(samples.at(-1))} ms`);
  }
}

assert.equal(sql("select enabled from recsys.vision_settings;"), 'f');
assert.equal(sql("select count(*) from feed.photo_uploads where state in ('queued','processing');"), '0');
try {
  await request('ready/recommendations', null, '', 204, 'GET', undefined, workerKeys.recommendations);
  await request('ready/recommendations', null, '', 403, 'GET', undefined, workerKeys.media);
  await request('ready/recommendations', null, '', 403, 'GET', undefined, workerKeys.vision);
  const recommendations = await request('queue/recommendations/contract', null, '', 200, 'POST', '{}', workerKeys.recommendations);
  assert.equal((await recommendations.json()).personalization.policy_version, 'hybrid-v2');
  await request('queue/recommendations/set-rollout', null, '', 404, 'POST', '{}', workerKeys.recommendations);
  await request('queue/media/contract', null, '', 403, 'POST', '{}', workerKeys.recommendations);
  sql(`insert into auth.users(id, is_sso_user, is_anonymous) values ('${owner}',false,false);`);
  const config = await rpc('reserve_feed_photo', {
    requested_post: post, requested_photo: photo, requested_bytes: source.length, requested_mime: 'image/jpeg',
  });
  assert.equal(config.status, 200);
  sourcePath = (await config.json()).path;
  assert.equal((await fetch(`${origin}/storage/v1/object/feed-uploads/${sourcePath}`, {
    method: 'POST', headers: { apikey: anon, authorization: `Bearer ${userToken}`, 'content-type': 'image/jpeg' },
    body: source,
  })).status, 200);
  assert.equal((await rpc('confirm_feed_photo', { requested_photo: photo })).status, 200);
  assert.equal((await rpc('feed_media_worker_operation', { requested_action: 'claim' })).status, 403);
  await mediaQueue('contract', {}, 403, workerKeys.vision);
  await mediaQueue('claim', { requested_worker: mediaWorker }, 400);
  await mediaQueue('complete', { oversized: 'x'.repeat(2048) }, 413);
  assert.equal(await (await mediaQueue('register', {
    requested_worker: mediaWorker, requested_concurrency: 1,
  })).json(), true);
  assert.equal(await (await mediaQueue('heartbeat', { requested_worker: mediaWorker })).json(), true);
  const initial = await (await mediaQueue('claim', { requested_worker: mediaWorker })).json();
  assert.equal(initial.photo.id, photo);
  await mediaQueue('fail', { requested_photo: photo, requested_lease: initial.photo.lease, requested_flag: false });
  await request('source', photo, initial.photo.lease, 404);
  sql(`update feed.photo_uploads set available_at = now() where id = '${photo}';`);
  const recovered = await (await mediaQueue('claim', { requested_worker: mediaWorker })).json();
  assert.equal(recovered.photo.id, photo);
  assert.notEqual(recovered.photo.lease, initial.photo.lease);
  lease = recovered.photo.lease;
  preparedPaths = [recovered.photo.image_path, recovered.photo.thumbnail_path];

  const denied = await rpc('resolve_feed_worker_storage', {
    requested_operation: 'source', requested_lease: lease, requested_photo: photo,
  });
  assert.equal(denied.status, 403);
  const deniedQueue = await rpc('feed_vision_worker_operation', { requested_action: 'contract' });
  assert.equal(deniedQueue.status, 403);
  await request('source', photo, lease, 403, 'GET', undefined, '');
  await request('source', photo, lease, 403, 'GET', undefined, workerKeys.vision);
  await request('source', photo, wrongLease, 404);
  await request('source', randomUUID(), lease, 404);
  await request('vision', photo, lease, 404);
  await request('source', photo, lease, 405, 'DELETE');
  sql(`update feed.photo_uploads set locked_until = now() - interval '1 second' where id = '${photo}';`);
  await request('source', photo, lease, 404);
  await request('image', photo, lease, 404, 'PUT', sample);
  sql(`update feed.photo_uploads set locked_until = now() + interval '2 minutes' where id = '${photo}';`);
  const start = performance.now();
  assert.deepEqual(Buffer.from(await (await request('source', photo, lease, 200)).arrayBuffer()), source);
  await request('image', photo, lease, 201, 'PUT', sample);
  await request('thumbnail', photo, lease, 201, 'PUT', sample);
  console.log(`source and two derivative transfers: ${Math.round(performance.now() - start)} ms`);
  if (runtime) await compareReadTimes();
  await request('image', photo, lease, 413, 'PUT', Buffer.alloc(5 * 1024 * 1024 + 1));
  await request('image', photo, wrongLease, 404, 'PUT', sample);
  await request('image', photo, lease, 409, 'PUT', Buffer.concat([sample, Buffer.from([1])]));
  const hash = createHash('sha256').update(sample).digest('hex');
  const prepared = {
    requested_photo: photo, requested_lease: lease,
    requested_result: { width: 1, height: 1, image_bytes: sample.length, thumbnail_bytes: sample.length, sha256: hash },
  };
  assert.equal(await (await mediaQueue('complete', { ...prepared, requested_lease: initial.photo.lease })).json(), false);
  assert.equal(await (await mediaQueue('complete', prepared)).json(), true);
  assert.equal(await (await mediaQueue('complete', prepared)).json(), false);
  await request('image', photo, lease, 404, 'PUT', sample);
  await request('source', photo, lease, 404);

  sql("select recsys.set_vision_rollout('shadow');");
  assert.equal((await rpc('publish_feed_post', { requested_id: post, requested_photos: [photo] })).status, 200);
  const queue = (action, body = {}, status = 200, workerKey = workerKeys.vision) =>
    request('queue/vision/' + action, null, '', status, 'POST', JSON.stringify(body), workerKey);
  await queue('contract', {}, 403, workerKeys.media);
  await queue('unsupported', {}, 404);
  await queue('complete', { oversized: 'x'.repeat(32768) }, 413);
  const contract = await (await queue('contract', { requested_action: 'claim' })).json();
  assert.equal(contract.dimension, 768);
  assert.equal(contract.claim_interval_seconds, 5);
  sql("update recsys.vision_claim_limits set next_claim_at = '-infinity' where singleton;");
  const firstJob = await (await queue('claim')).json();
  assert.equal(firstJob.id, photo);
  assert.equal(firstJob.space, contract.space);
  await request('vision', photo, firstJob.lease, 403, 'GET', undefined, workerKeys.media);
  await request('source', photo, firstJob.lease, 404);
  assert.deepEqual(Buffer.from(await (await request('vision', photo, firstJob.lease, 200)).arrayBuffer()), sample);
  const result = {
    requested_photo: photo, requested_sha: hash, requested_space: contract.space,
    requested_vector: JSON.stringify([1, ...new Array(767).fill(0)]),
  };
  assert.equal(await (await queue('complete', { ...result, requested_lease: wrongLease })).json(), false);
  await queue('retry', { requested_photo: photo, requested_lease: firstJob.lease, requested_terminal: false });
  await request('vision', photo, firstJob.lease, 404);
  sql(`update recsys.vision_jobs set available_at = now() where photo_id = '${photo}';`);
  assert.equal(await (await queue('claim')).json(), null, 'Gateway claim interval must survive a released lease');
  await wait(contract.claim_interval_seconds * 1000);
  const secondJob = await (await queue('claim')).json();
  assert.notEqual(secondJob.lease, firstJob.lease);
  sql(`update feed.posts set audience = 'friends' where id = '${post}';`);
  await request('vision', photo, secondJob.lease, 404);
  assert.equal(await (await queue('complete', { ...result, requested_lease: secondJob.lease })).json(), false);
  assert.equal(await (await queue('maintenance')).json(), 0);

  sql(`update feed.posts set audience = 'public' where id = '${post}';
       insert into recsys.vision_jobs(photo_id, source_sha, space)
       select '${photo}', '${hash}', space from recsys.vision_settings;
       update recsys.vision_claim_limits set next_claim_at = '-infinity' where singleton;`);
  const missingJob = await (await queue('claim')).json();
  assert.equal(missingJob.id, photo);
  const removed = await fetch(`${origin}/storage/v1/object/feed-media`, {
    method: 'DELETE', headers: { apikey: key, authorization: `Bearer ${key}`, 'content-type': 'application/json' },
    body: JSON.stringify({ prefixes: [recovered.photo.image_path] }),
  });
  assert.ok(removed.ok);
  await removed.arrayBuffer();

  await request('vision', photo, missingJob.lease, 403, 'GET', undefined, workerKeys.media);
  await request('vision', photo, wrongLease, 404);
  await request('vision', photo, missingJob.lease, 410);
  assert.equal(await (await queue('complete', { ...result, requested_lease: missingJob.lease })).json(), false);
  await request('vision', photo, missingJob.lease, 404);
  sql(`do $$ begin
    if not exists (select 1 from recsys.vision_jobs where photo_id = '${photo}' and failed_at is not null and lease is null)
       or exists (select 1 from recsys.vision_embeddings where photo_id = '${photo}')
       or not exists (select 1 from feed.posts where id = '${post}' and deleted_at is null) then
        raise exception 'A deleted derivative retained a lease or affected its surviving post';
    end if;
  end $$;`);

  const claimed = await (await mediaQueue('claim', {
    requested_worker: mediaWorker, requested_cleanup_first: true,
  })).json();
  assert.equal(claimed.cleanup.path, sourcePath);
  const cleanupLease = claimed.cleanup.lease;
  await request('cleanup', null, wrongLease, 404, 'DELETE');
  assert.equal(await (await mediaQueue('cleanup', { requested_lease: wrongLease, requested_flag: true })).json(), false);
  await request('cleanup', null, cleanupLease, 204, 'DELETE');
  assert.equal(await (await mediaQueue('cleanup', { requested_lease: cleanupLease, requested_flag: true })).json(), true);
  await request('cleanup', null, cleanupLease, 404, 'DELETE');
  await mediaQueue('unregister', { requested_worker: mediaWorker });
  await mediaQueue('claim', { requested_worker: mediaWorker }, 400);
  console.log('real Storage transfers, authorization and lease revocation passed');
} finally {
  sql("select recsys.set_vision_rollout('off'); update recsys.vision_claim_limits set next_claim_at = '-infinity' where singleton;");
  for (const [bucket, prefixes] of [['feed-media', preparedPaths],
    ['feed-uploads', sourcePath ? [sourcePath] : []]]) {
    if (!prefixes.length) continue;
    await fetch(`${origin}/storage/v1/object/${bucket}`, {
      method: 'DELETE', headers: { apikey: key, authorization: `Bearer ${key}`, 'content-type': 'application/json' },
      body: JSON.stringify({ prefixes }),
    });
  }
  sql(`delete from media.workers where id = '${mediaWorker}';
       delete from auth.users where id = '${owner}';
       delete from media.cleanup_jobs where starts_with(path, '${owner}/');`);
}
