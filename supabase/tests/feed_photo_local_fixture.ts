import assert from "node:assert/strict";
import { Buffer } from "node:buffer";
import { createHmac } from "node:crypto";

export const origin = "http://127.0.0.1:55321";
export const json = "application/json";
assert.equal(Deno.env.get("YAP_SUPABASE_LOCAL_URL"), origin);

export function env(name: string): string {
  const value = Deno.env.get(name);
  assert.ok(value, `Missing local fixture setting ${name}`);
  return value;
}

const edgePort = Number(env("YAP_TEST_PHOTO_EDGE_PORT"));
assert.ok(Number.isInteger(edgePort) && edgePort > 0 && edgePort <= 65535);
export const edge = `http://127.0.0.1:${edgePort}`;

export const service = env("YAP_SUPABASE_LOCAL_SERVICE_KEY");
export const anon = env("YAP_SUPABASE_LOCAL_ANON_KEY");
export const smallPng = new Uint8Array(Buffer.from(
  "iVBORw0KGgoAAAANSUhEUgAAAAIAAAADCAYAAAC56t6BAAAAFElEQVR4nGM4IcfQwDBN4z8DBgMAerUJaqFxaIcAAAAASUVORK5CYII=",
  "base64",
));

export function userAuth(owner: string) {
  const encode = (value: object) => Buffer.from(JSON.stringify(value)).toString("base64url");
  const claims = encode({ alg: "HS256", typ: "JWT" }) + "." + encode({
    role: "authenticated",
    aud: "authenticated",
    sub: owner,
    exp: Math.floor(Date.now() / 1000) + 600,
  });
  const signature = createHmac("sha256", env("YAP_SUPABASE_LOCAL_JWT_SECRET"))
    .update(claims).digest("base64url");
  return { apikey: anon, authorization: `Bearer ${claims}.${signature}` };
}

export function sql(query: string): string {
  const result = new Deno.Command("docker", {
    args: [
      "exec",
      "-e",
      "PGOPTIONS=-c statement_timeout=5000",
      "supabase_db_yap_stage7",
      "psql",
      "-XqAt",
      "-v",
      "ON_ERROR_STOP=1",
      "-U",
      "postgres",
      "-d",
      "postgres",
      "-c",
      query,
    ],
    stdout: "piped",
    stderr: "piped",
  }).outputSync();
  const decoder = new TextDecoder();
  assert.ok(result.success, "Local fixture SQL failed");
  return decoder.decode(result.stdout).trim();
}

export function rpc(name: string, body: object, auth: Record<string, string>) {
  return fetch(`${origin}/rest/v1/rpc/${name}`, {
    method: "POST",
    signal: AbortSignal.timeout(5_000),
    headers: { ...auth, "content-type": json },
    body: JSON.stringify(body),
  });
}

export async function uploadPhoto(
  owner: string,
  post: string,
  photo: string,
  source: Uint8Array<ArrayBuffer>,
  mime: string,
) {
  const auth = userAuth(owner);
  const path = `${owner}/${post}/${photo}/source`;
  const reservation = await rpc("reserve_feed_photo", {
    requested_post: post,
    requested_photo: photo,
    requested_bytes: source.length,
    requested_mime: mime,
  }, auth);
  assert.equal(reservation.status, 200);
  assert.equal((await reservation.json()).path, path);
  const upload = await fetch(`${origin}/storage/v1/object/feed-uploads/${path}`, {
    method: "POST",
    headers: { ...auth, "content-type": mime },
    body: source,
    signal: AbortSignal.timeout(5_000),
  });
  assert.equal(upload.status, 200);
  await upload.body?.cancel();
  const confirmed = await rpc("confirm_feed_photo", { requested_photo: photo }, auth);
  assert.equal(confirmed.status, 200);
  await confirmed.body?.cancel();
  return path;
}

export async function removeFixture(owner: string) {
  for (const bucket of ["feed-media", "feed-uploads"]) {
    const paths = sql(`select name from storage.objects where bucket_id = '${bucket}'
      and starts_with(name, '${owner}/');`).split("\n").filter(Boolean);
    if (!paths.length) continue;
    const deleted = await fetch(`${origin}/storage/v1/object/${bucket}`, {
      method: "DELETE",
      headers: { apikey: service, authorization: `Bearer ${service}`, "content-type": json },
      body: JSON.stringify({ prefixes: paths }),
      signal: AbortSignal.timeout(5_000),
    });
    assert.equal(deleted.status, 200, "Fixture teardown");
    await deleted.body?.cancel();
  }
  sql(`delete from auth.users where id = '${owner}';
       delete from media.cleanup_jobs where starts_with(path, '${owner}/');`);
}
