type SupabaseConfig = { url: string; anonKey: string; serviceKey: string };

const uuid = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i;
const headers = {
  "access-control-allow-origin": "*",
  "access-control-allow-headers": "authorization, apikey, x-client-info, content-type",
  "access-control-allow-methods": "POST, OPTIONS",
  "cache-control": "private, no-store",
  "x-content-type-options": "nosniff",
};

function failure(status: number, error: string): Response {
  return Response.json({ error }, { status, headers });
}

async function readIds(request: Request) {
  const reader = request.body?.getReader();
  if (!reader) return null;
  const bytes = new Uint8Array(256);
  let length = 0;
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      if (length + value.byteLength > bytes.byteLength) {
        await reader.cancel();
        return null;
      }
      bytes.set(value, length);
      length += value.byteLength;
    }
    const body = JSON.parse(new TextDecoder().decode(bytes.subarray(0, length)));
    if (typeof body?.decision_id !== "string" || !uuid.test(body.decision_id) ||
        typeof body?.photo_id !== "string" || !uuid.test(body.photo_id)) {
      return null;
    }
    return { requested_decision: body.decision_id, requested_photo: body.photo_id };
  } catch {
    return null;
  } finally {
    reader.releaseLock();
  }
}

export function createThumbnailHandler(config: SupabaseConfig) {
  return async (request: Request): Promise<Response> => {
    if (request.method === "OPTIONS") return new Response(null, { status: 204, headers });
    if (request.method !== "POST") return failure(405, "method_not_allowed");
    const authorization = request.headers.get("authorization");
    if (!authorization?.startsWith("Bearer ")) return failure(401, "unauthorized");
    if (!config.url || !config.anonKey || !config.serviceKey) {
      return failure(503, "thumbnail_unavailable");
    }
    const ids = await readIds(request);
    if (!ids) return failure(400, "invalid_thumbnail_request");

    try {
      const signal = AbortSignal.timeout(8_000);
      const claim = await fetch(new URL("/rest/v1/rpc/claim_feed_moderation_thumbnail", config.url), {
        method: "POST",
        headers: { authorization, apikey: config.anonKey, "content-type": "application/json" },
        body: JSON.stringify(ids),
        redirect: "error",
        signal,
      });
      if (claim.status === 401) return failure(401, "unauthorized");
      const result = await claim.json();
      if (!claim.ok) {
        if (claim.status === 429 || result?.code === "42901") {
          return failure(429, "thumbnail_rate_limited");
        }
        if (claim.status === 403 || result?.code === "P0001") {
          return failure(404, "thumbnail_not_found");
        }
        return failure(503, "thumbnail_unavailable");
      }
      if (typeof result !== "string") return failure(404, "thumbnail_not_found");

      // Only a matching attachment may reach the privileged download. The
      // object path and bucket never come from the request body or headers.
      const prefix = result.split("/");
      if (prefix.pop() !== "thumbnail.jpg" || prefix.length !== 4 ||
          !prefix.every((segment) => uuid.test(segment))) {
        return failure(404, "thumbnail_not_found");
      }
      const url = new URL("/storage/v1/object/feed-media/" + result, config.url);
      const object = await fetch(url, {
        headers: {
          authorization: "Bearer " + config.serviceKey,
          apikey: config.serviceKey,
        },
        redirect: "error",
        signal,
      });
      if (!object.ok || !object.body) {
        await object.body?.cancel();
        return object.status === 404 || object.status === 400
          ? failure(404, "thumbnail_not_found")
          : failure(503, "thumbnail_unavailable");
      }
      return new Response(object.body, {
        headers: { ...headers, "content-type": "application/octet-stream" },
      });
    } catch {
      return failure(503, "thumbnail_unavailable");
    }
  };
}
