import type { FeedPhotoJob } from "../_shared/feed_photo_job.ts";
import { BodyTooLarge, readRequest } from "../feed-worker-storage/handler.ts";

const signingKeyPattern = /^[0-9a-f]{64}$/;
const ticketPattern = /^([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})\.(\d{10})\.([0-9a-f]{64})$/;
const maxEnvelope = 160;
const headers = { "cache-control": "no-store" };

type Redeem = (ticket: string, signal: AbortSignal) => Promise<FeedPhotoJob | null>;

export async function redeemFeedPhotoDispatch(
  origin: string,
  serviceKey: string,
  ticket: string,
  signal: AbortSignal,
): Promise<FeedPhotoJob | null> {
  const response = await fetch(origin + "/rest/v1/rpc/redeem_feed_photo_dispatch", {
    method: "POST",
    headers: {
      apikey: serviceKey,
      authorization: `Bearer ${serviceKey}`,
      "content-type": "application/json",
    },
    body: JSON.stringify({ requested_ticket: ticket }),
    redirect: "error",
    signal,
  });
  if (!response.ok) {
    await response.body?.cancel();
    throw new Error("Photo dispatcher redemption failed");
  }
  return await response.json();
}

function fromHex(value: string): Uint8Array<ArrayBuffer> {
  const bytes = new Uint8Array(value.length / 2);
  for (let index = 0; index < bytes.length; index++) {
    bytes[index] = Number.parseInt(value.slice(index * 2, index * 2 + 2), 16);
  }
  return bytes;
}

export function feedPhotoPreparer(
  signingKey: string,
  redeem: Redeem,
  process: (job: FeedPhotoJob, signal: AbortSignal) => Promise<unknown>,
): (request: Request) => Promise<Response> {
  if (!signingKeyPattern.test(signingKey)) throw new Error("Invalid photo dispatcher signing key");
  const encoder = new TextEncoder();
  const key = crypto.subtle.importKey(
    "raw",
    fromHex(signingKey),
    {
      name: "HMAC",
      hash: "SHA-256",
    },
    false,
    ["verify"],
  );

  return async (request) => {
    if (request.method !== "POST") return new Response(null, { status: 405, headers });
    if (Number(request.headers.get("content-length")) > maxEnvelope) {
      return new Response(null, { status: 413, headers });
    }
    if (request.headers.get("content-type")?.split(";")[0] !== "application/json") {
      return new Response(null, { status: 415, headers });
    }
    const readSignal = AbortSignal.any([request.signal, AbortSignal.timeout(2_000)]);
    let parsed: { ticket?: unknown } | null;
    try {
      parsed = JSON.parse(
        new TextDecoder().decode(await readRequest(request, readSignal, maxEnvelope)),
      );
    } catch (error) {
      return new Response(null, { status: error instanceof BodyTooLarge ? 413 : 400, headers });
    }
    const match = typeof parsed?.ticket === "string" ? ticketPattern.exec(parsed.ticket) : null;
    if (!match) return new Response(null, { status: 403, headers });
    const [, ticket, expiry, signature] = match;
    const expiresIn = Number(expiry) - Math.floor(Date.now() / 1000);
    if (
      expiresIn < 1 || expiresIn > 15 ||
      !await crypto.subtle.verify(
        "HMAC",
        await key,
        fromHex(signature),
        encoder.encode(ticket + "." + expiry),
      )
    ) return new Response(null, { status: 403, headers });

    try {
      const signal = AbortSignal.any([request.signal, AbortSignal.timeout(12_000)]);
      const job = await redeem(ticket, signal);
      if (job === null) return new Response(null, { status: 403, headers });
      await process(job, signal);
      return new Response(null, { status: 204, headers });
    } catch {
      // The database still has the claim and will release it after the deadline.
      return new Response(null, { status: 502, headers });
    }
  };
}
