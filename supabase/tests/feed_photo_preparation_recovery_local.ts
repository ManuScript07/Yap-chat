import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { setTimeout as wait } from "node:timers/promises";
import type { ClaimedFeedPhoto } from "../functions/_shared/feed_photo_job.ts";
import { releaseFailedPhoto } from "../functions/_shared/feed_photo_preparation.ts";
import { inspectFeedPhoto } from "../functions/_shared/feed_photo_input.ts";

import {
  edge,
  env,
  json,
  origin,
  removeFixture,
  rpc,
  smallPng,
  sql,
  uploadPhoto,
  userAuth,
} from "./feed_photo_local_fixture.ts";

const gatewayPath = "/functions/v1/feed-worker-storage/";
const mediaKey = env("YAP_TEST_MEDIA_GATEWAY_KEY");
const probeKey = env("YAP_TEST_RECOVERY_KEY");
const owner = randomUUID();
const post = randomUUID();
const photo = randomUUID();
const worker = randomUUID();
const auth = userAuth(owner);
const ownerRpc = (name: string, body: object) => rpc(name, body, auth);
function gateway(operation: Request) {
  const headers = new Headers(operation.headers);
  headers.set("x-feed-worker-key", mediaKey);
  return fetch(edge + new URL(operation.url).pathname, {
    method: operation.method,
    headers,
    body: operation.body,
    signal: operation.signal,
    redirect: "error",
  });
}

async function queue(action: string, body: object) {
  const response = await gateway(
    new Request(edge + gatewayPath + "queue/media/" + action, {
      method: "POST",
      headers: { "content-type": json },
      body: JSON.stringify(body),
      signal: AbortSignal.timeout(5_000),
    }),
  );
  assert.equal(response.status, 200, action);
  return response.json();
}

function processPhoto(job: ClaimedFeedPhoto, fault: string, key = probeKey) {
  return fetch(edge + "/recover", {
    method: "POST",
    headers: { "content-type": json, "x-local-recovery-key": key },
    signal: AbortSignal.timeout(20_000),
    body: JSON.stringify({ job, fault }),
  });
}

async function ownerPhotoState() {
  const response = await ownerRpc("get_feed_photo_status", { requested_post: post });
  assert.equal(response.status, 200);
  const { photos } = await response.json();
  assert.equal(photos.length, 1);
  assert.equal(photos[0].id, photo);
  return photos[0].state;
}

function objects() {
  return sql(`select name from storage.objects where starts_with(name, '${owner}/') order by name;`)
    .split("\n").filter(Boolean);
}

interface PhotoJob extends ClaimedFeedPhoto {
  image_path: string;
  thumbnail_path: string;
}
const requestedWorker = { requested_worker: worker };
assert.equal(
  sql("select count(*) from feed.photo_uploads where state in ('queued','processing');"),
  "0",
);
assert.equal(sql("select count(*) from media.workers where expires_at > now();"), "0");
try {
  sql(`insert into auth.users(id,is_sso_user,is_anonymous) values ('${owner}',false,false);`);
  const sourcePath = await uploadPhoto(owner, post, photo, smallPng, "image/png");
  assert.equal(
    (await ownerRpc("feed_media_worker_operation", { requested_action: "claim" })).status,
    403,
  );

  assert.equal(await queue("register", { ...requestedWorker, requested_concurrency: 1 }), true);
  const initial: PhotoJob = (await queue("claim", requestedWorker)).photo;
  assert.equal(initial.id, photo);
  assert.equal((await processPhoto(initial, "after-image", auth.authorization)).status, 403);
  assert.deepEqual(objects(), [sourcePath]);
  const started = performance.now();
  const stopped = await processPhoto(initial, "after-image");
  assert.equal(stopped.status, 502);
  assert.deepEqual(await stopped.json(), { cause: "WorkerRequestCancelled" });
  assert.equal(await ownerPhotoState(), "processing");
  assert.deepEqual(objects(), [initial.image_path, sourcePath].sort());
  assert.equal(sql(`select count(*) from feed.posts where id = '${post}';`), "0");

  await releaseFailedPhoto(gateway, initial, AbortSignal.timeout(5_000));
  assert.equal(await ownerPhotoState(), "queued");
  const stale = await gateway(
    new Request(edge + gatewayPath + "source/" + photo, {
      headers: { "x-feed-lease": initial.lease },
      signal: AbortSignal.timeout(5_000),
    }),
  );
  assert.equal(stale.status, 404);
  // Wait the real first queue backoff (two seconds). Neither clock nor lease is changed.
  await wait(2_000);
  const next: PhotoJob = (await queue("claim", requestedWorker)).photo;
  assert.equal(next.id, photo);
  assert.notEqual(next.lease, initial.lease);
  assert.notEqual(next.image_path, initial.image_path);

  const unconfirmed = await processPhoto(next, "lost-completion");
  assert.equal(unconfirmed.status, 502);
  assert.deepEqual(await unconfirmed.json(), { cause: "gateway-failure" });
  assert.equal(await ownerPhotoState(), "ready");
  await releaseFailedPhoto(gateway, next, AbortSignal.timeout(5_000));
  assert.equal(await ownerPhotoState(), "ready");
  console.log(`crash to recovered ready: ${Math.round(performance.now() - started)} ms`);
  const replay = await processPhoto(initial, "after-image");
  assert.equal(replay.status, 200);
  assert.deepEqual(await replay.json(), { result: "stale" });

  const publication = { requested_id: post, requested_photos: [photo] };
  const [first, repeated] = await Promise.all([
    ownerRpc("publish_feed_post", publication),
    ownerRpc("publish_feed_post", publication),
  ]);
  assert.equal(first.status, 200);
  assert.equal(repeated.status, 200);
  assert.deepEqual(await repeated.json(), await first.json());
  assert.equal(await ownerPhotoState(), "attached");
  assert.equal(sql(`select count(*) from feed.posts where id = '${post}';`), "1");
  for (const path of [next.image_path, next.thumbnail_path]) {
    const image = await fetch(`${origin}/storage/v1/object/authenticated/feed-media/${path}`, {
      headers: auth,
      signal: AbortSignal.timeout(5_000),
    });
    assert.equal(image.status, 200);
    const info = inspectFeedPhoto(new Uint8Array(await image.arrayBuffer()), "image/jpeg");
    assert.deepEqual([info.width, info.height], [2, 3]);
  }

  const discarded = new Set([initial.image_path, initial.thumbnail_path, sourcePath]);
  // Move only this fixture's scheduled cleanup forward. Production still waits its normal interval.
  sql(`update media.cleanup_jobs set available_at = '-infinity' where path in (
    '${initial.image_path}', '${initial.thumbnail_path}', '${sourcePath}');`);
  while (discarded.size) {
    const { cleanup } = await queue("claim", { ...requestedWorker, requested_cleanup_first: true });
    assert.ok(discarded.delete(cleanup.path), "Never operate on another fixture's object");
    const deleted = await gateway(
      new Request(edge + gatewayPath + "cleanup", {
        method: "DELETE",
        headers: { "x-feed-lease": cleanup.lease },
        signal: AbortSignal.timeout(5_000),
      }),
    );
    assert.equal(deleted.status, 204);
    assert.equal(
      await queue("cleanup", { requested_lease: cleanup.lease, requested_flag: true }),
      true,
    );
  }
  assert.deepEqual(objects(), [next.image_path, next.thumbnail_path].sort());
  await queue("unregister", requestedWorker);
  console.log("lease checks, compensation, publication and Storage cleanup passed");
} finally {
  sql(`delete from media.workers where id = '${worker}';`);
  await removeFixture(owner);
}
