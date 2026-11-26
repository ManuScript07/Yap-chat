import assert from "node:assert/strict";
import { Buffer } from "node:buffer";
import { createHmac, randomUUID } from "node:crypto";
import { setTimeout as wait } from "node:timers/promises";
import {
  anon,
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

const cron = "test-feed-photo-dispatch-stage7";
const target = "http://yap-feed-photo-edge:9000";
const endpoint = edge + "/functions/v1/feed-photo-preparer";
const users = [randomUUID(), randomUUID(), randomUUID()];
const [first, second, viewer] = users;
const signingKey = env("YAP_TEST_DISPATCH_SIGNING_KEY");
assert.match(signingKey, /^[0-9a-f]{64}$/);
const secretName = "feed_photo_dispatch_signing_key";
const smallPost = randomUUID();
const smallPhoto = randomUUID();
const readFixture = (file: string) => Deno.readFile(env("YAP_TEST_DISPATCH_FIXTURES") + "/" + file);
const resetRun =
  `update media.photo_dispatch set enabled = false, request_id = null, deadline = null,
  ticket = null, photo_id = null, photo_lease = null, cleanup_lease = null,
  next_dispatch_at = '-infinity', next_cleanup_at = '-infinity' where singleton`;
const statusOf = (id: string) =>
  sql(`select state || ':' || attempts from feed.photo_uploads where id = '${id}'`);

async function until<T>(read: () => T | null, maxMs: number, message: string): Promise<T> {
  const deadline = performance.now() + maxMs;
  do {
    const result = read();
    if (result !== null) return result;
    await wait(650);
  } while (performance.now() < deadline);
  throw new Error(message);
}

function send(body: string) {
  return fetch(endpoint, {
    method: "POST",
    headers: { "content-type": json },
    signal: AbortSignal.timeout(15_000),
    body,
  });
}

function makeTicket(id: string, expiry: number) {
  const message = id + "." + expiry;
  return message + "." +
    createHmac("sha256", Buffer.from(signingKey, "hex")).update(message).digest("hex");
}

const feeds = { requested_session: randomUUID(), requested_limit: 10 };
const viewerAuth = userAuth(viewer);
async function readFeed(samples: number[]) {
  const start = performance.now();
  const response = await rpc("get_for_you_feed_v2", feeds, viewerAuth);
  assert.equal(response.status, 200);
  assert.ok(Array.isArray((await response.json()).items));
  samples.push(performance.now() - start);
}

function stats(samples: number[]) {
  samples.sort((a, b) => a - b);
  const at = (q: number) => Math.round(samples[Math.ceil(q * samples.length) - 1]);
  return { count: samples.length, p50: at(0.5), p95: at(0.95), max: at(1) };
}

// The test temporarily enables a real scheduler. Refuse to take over another run.
assert.equal(sql("select not enabled and request_id is null from media.photo_dispatch"), "t");
assert.equal(sql(`select count(*) from vault.secrets where name = '${secretName}'`), "0");
assert.equal(sql(`select count(*) from cron.job where jobname = '${cron}'`), "0");
assert.equal(sql("select count(*) from media.workers where expires_at > now()"), "0");
assert.equal(
  sql("select count(*) from media.cleanup_jobs where attempts < 8 and available_at <= now()"),
  "0",
);
assert.equal(
  sql("select count(*) from feed.photo_uploads where state in ('queued','processing')"),
  "0",
);

let cronId: string | undefined;
try {
  assert.equal(
    sql(
      `select not has_function_privilege('anon','public.redeem_feed_photo_dispatch(uuid)','execute')
    and not has_function_privilege('authenticated','public.redeem_feed_photo_dispatch(uuid)','execute')
    and not has_function_privilege('yap_feed_media_worker','public.redeem_feed_photo_dispatch(uuid)','execute')
    and not has_function_privilege('service_role','media.tick_feed_photo(text)','execute')
    and not has_table_privilege('service_role','media.photo_dispatch','select')`,
    ),
    "t",
  );
  sql(`insert into auth.users(id,is_sso_user,is_anonymous) values
    ${users.map((id) => `('${id}',false,false)`).join(",")}`);
  const getQueue = await fetch(origin + "/rest/v1/http_request_queue?select=id&limit=1", {
    signal: AbortSignal.timeout(5_000),
    headers: { ...viewerAuth, "accept-profile": "net" },
  });
  assert.equal(getQueue.status, 406);
  const badRpc = await rpc(
    "redeem_feed_photo_dispatch",
    { requested_ticket: randomUUID() },
    viewerAuth,
  );
  assert.equal(badRpc.status, 403);
  await badRpc.body?.cancel();
  const anonRpc = await rpc("redeem_feed_photo_dispatch", { requested_ticket: randomUUID() }, {
    apikey: anon,
  });
  assert.ok([401, 403].includes(anonRpc.status));
  await anonRpc.body?.cancel();

  const now = Math.floor(Date.now() / 1000);
  const intact = makeTicket(randomUUID(), now + 14);
  const tampered = intact.slice(0, -1) + (intact.endsWith("0") ? "1" : "0");
  assert.equal(
    (await send(JSON.stringify({ ticket: makeTicket(randomUUID(), now - 1) }))).status,
    403,
  );
  assert.equal(
    (await send(JSON.stringify({ ticket: tampered }))).status,
    403,
  );
  assert.equal(
    (await send(JSON.stringify({ ticket: makeTicket(randomUUID(), now + 14) }))).status,
    403,
  );
  assert.equal((await send(JSON.stringify({ ticket: "x".repeat(512) }))).status, 413);

  sql(`select vault.create_secret('${signingKey}','${secretName}');
       update media.photo_dispatch set enabled = true where singleton;`);
  assert.equal(sql(`select media.tick_feed_photo('${target}') is null`), "t");
  console.log("client JWT denial, REST schema fencing, signature, expiry and idle tick passed");

  const original = await uploadPhoto(first, smallPost, smallPhoto, smallPng, "image/png");
  const faultHeaders = { "x-local-recovery-key": env("YAP_TEST_RECOVERY_KEY") };
  const arm = await fetch(edge + "/dispatch-faults", {
    method: "POST",
    headers: faultHeaders,
    signal: AbortSignal.timeout(5_000),
  });
  assert.equal(arm.status, 204);
  const replay = sql(`begin;
    select media.tick_feed_photo('${target}') is not null;
    select media.tick_feed_photo('${target}') is null;
    select convert_from(body, 'UTF8')::jsonb ->> 'ticket' from net.http_request_queue
      where id = (select request_id from media.photo_dispatch);
    commit;`).split("\n");
  assert.equal(replay[0] === "t" && replay[1] === "t" && replay.length === 3, true);
  cronId = sql(`select cron.schedule('${cron}','5 seconds',
    $$select media.tick_feed_photo('${target}')$$)`);
  await until(
    () => statusOf(smallPhoto) === "processing:1" ? true : null,
    10_000,
    "First claim missing",
  );
  const oldLease = sql(`select lease from feed.photo_uploads where id = '${smallPhoto}'`);
  assert.match(oldLease, /^[0-9a-f-]{36}$/);
  assert.equal((await send(JSON.stringify({ ticket: replay[2] }))).status, 403);
  await until(
    () => statusOf(smallPhoto) === "ready:2" ? true : null,
    55_000,
    "Cron did not retry the claimed photo",
  );
  // The endpoint discarded the success response of attempt two.
  await until(
    () => sql("select photo_id is null from media.photo_dispatch") === "t" ? true : null,
    28_000,
    "Cron did not reap the lost success",
  );
  assert.equal(statusOf(smallPhoto), "ready:2");
  assert.equal(
    sql(`select position('${oldLease}' in image_path) = 0
    from feed.photo_uploads where id = '${smallPhoto}'`),
    "t",
  );
  const faults = await fetch(edge + "/dispatch-faults", {
    headers: faultHeaders,
    signal: AbortSignal.timeout(5_000),
  });
  assert.equal(faults.status, 200);
  assert.deepEqual(await faults.json(), { remaining: 0 });
  const publishedSmall = await rpc("publish_feed_post", {
    requested_id: smallPost,
    requested_photos: [smallPhoto],
  }, userAuth(first));
  assert.equal(publishedSmall.status, 200);
  await publishedSmall.body?.cancel();
  console.log(
    "one request per tick, consumed ticket denial and both persisted restart paths passed",
  );
  await until(
    () =>
      sql(`select not exists(select 1 from storage.objects where bucket_id = 'feed-uploads'
      and name = '${original}')`) === "t"
        ? true
        : null,
    15_000,
    "Scheduled cleanup did not remove the original",
  );
  console.log("scheduled cleanup removed the original");

  if (env("YAP_TEST_DISPATCH_CONTROL_ONLY") !== "1") {
    const jpeg = await readFixture("exact-5-mib.jpg");
    const png = await readFixture("exact-5-mib-16.png");
    const wide = await readFixture("wide.jpg");
    assert.equal(jpeg.length, 5 * 1024 * 1024);
    assert.equal(png.length, 5 * 1024 * 1024);
    const baseline: number[] = [];
    for (let i = 0; i < 24; i++) {
      await readFeed(baseline);
      await wait(250);
    }
    const drafts = [first, second].map((owner) => ({
      owner,
      post: randomUUID(),
      photos: Array.from({ length: 3 }, () => randomUUID()),
    }));
    const batchStartedAt = performance.now();
    await Promise.all(drafts.map(async ({ owner, post, photos }) => {
      await uploadPhoto(owner, post, photos[0], jpeg, "image/jpeg");
      await uploadPhoto(owner, post, photos[1], png, "image/png");
      await uploadPhoto(owner, post, photos[2], wide, "image/jpeg");
    }));
    const ids = drafts.flatMap(({ photos }) => photos).map((id) => `'${id}'`).join(",");
    const during: number[] = [];
    let measure = true;
    let sampleError: unknown;
    const sampled = (async () => {
      while (measure) {
        await readFeed(during);
        await wait(350);
      }
    })().catch((error) => {
      sampleError = error;
    });
    let prepared: { ready: number; active: number; attempts: number };
    try {
      prepared = await until(
        () => {
          const result = JSON.parse(
            sql(`select jsonb_build_object('ready', count(*) filter (where state = 'ready'),
        'active', count(*) filter (where state = 'processing'), 'attempts', sum(attempts))
        from feed.photo_uploads where id in (${ids})`),
          );
          assert.ok(result.active <= 1);
          return result.ready === 6 ? result : null;
        },
        118_000,
        "Heavy JPEG/PNG backlog did not clear",
      );
    } finally {
      measure = false;
      await sampled;
    }
    if (sampleError) throw sampleError;
    const batchSeconds = Math.round((performance.now() - batchStartedAt) / 100) / 10;
    assert.ok(during.length >= 20);
    await Promise.all(drafts.map(async ({ owner, post, photos }) => {
      const response = await rpc("publish_feed_post", {
        requested_id: post,
        requested_photos: photos,
      }, userAuth(owner));
      assert.equal(response.status, 200);
      await response.body?.cancel();
    }));
    console.log(
      JSON.stringify({
        prepared,
        batchSeconds,
        feedIdleMs: stats(baseline),
        feedBusyMs: stats(during),
      }),
    );
  }
} finally {
  sql("update media.photo_dispatch set enabled = false where singleton");
  if (cronId && /^\d+$/.test(cronId)) sql(`select cron.unschedule(${cronId}::bigint)`);
  // Only test users and the known idle dispatch registration into which we opted in are removed.
  sql(`delete from media.workers where id = (select worker_id from media.photo_dispatch);
       ${resetRun}; delete from vault.secrets where name = '${secretName}'`);
  for (const user of users) await removeFixture(user);
}
