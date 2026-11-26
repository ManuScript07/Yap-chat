import { BodyTooLarge, readBounded } from "../feed-worker-storage/handler.ts";
import { InvalidFeedPhoto, maxFeedPhotoBytes } from "./feed_photo_input.ts";
import type { ClaimedFeedPhoto, FeedPhotoJob, PreparedFeedPhoto } from "./feed_photo_job.ts";

type Prepare = (bytes: Uint8Array, mime: string) => Promise<PreparedFeedPhoto>;
export type MediaGatewayCall = (request: Request) => Promise<Response>;

const gatewayUrl = "http://localhost/functions/v1/feed-worker-storage/";
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;

class UnavailablePhotoLease extends Error {}

async function requestMedia(
  gateway: MediaGatewayCall,
  route: string,
  init: RequestInit,
): Promise<Response> {
  init.signal?.throwIfAborted();
  const response = await gateway(new Request(gatewayUrl + route, init));
  if (response.ok) return response;
  await response.body?.cancel();
  if (response.status === 404) throw new UnavailablePhotoLease();
  throw new Error(`Media gateway rejected the operation (${response.status})`);
}

function postResult(
  gateway: MediaGatewayCall,
  action: "complete" | "fail",
  job: ClaimedFeedPhoto,
  result: object,
  signal: AbortSignal,
): Promise<Response> {
  return requestMedia(gateway, "queue/media/" + action, {
    method: "POST",
    signal,
    headers: { "content-type": "application/json" },
    body: JSON.stringify({
      requested_photo: job.id,
      requested_lease: job.lease,
      ...result,
    }),
  });
}

/** Safe to call after a lost response: the RPC only releases a matching live lease. */
export async function releaseFailedPhoto(
  gateway: MediaGatewayCall,
  job: ClaimedFeedPhoto,
  signal: AbortSignal,
): Promise<void> {
  const response = await postResult(gateway, "fail", job, { requested_flag: false }, signal);
  await response.body?.cancel();
}

export async function cleanLeasedPhotoFile(
  gateway: MediaGatewayCall,
  lease: string,
  signal: AbortSignal,
): Promise<void> {
  if (!uuid.test(lease)) throw new Error("Invalid cleanup lease");
  try {
    const deleted = await requestMedia(gateway, "cleanup", {
      method: "DELETE",
      headers: { "x-feed-lease": lease },
      signal,
    });
    await deleted.body?.cancel();
  } catch (error) {
    if (error instanceof UnavailablePhotoLease) return;
    throw error;
  }
  const committed = await requestMedia(gateway, "queue/media/cleanup", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ requested_lease: lease, requested_flag: true }),
    signal,
  });
  await committed.body?.cancel();
}

/** Only a trusted caller supplies an existing server-issued lease and gateway. */
async function prepareLeasedPhoto(
  gateway: MediaGatewayCall,
  job: ClaimedFeedPhoto,
  signal: AbortSignal,
  prepare: Prepare,
): Promise<"ready" | "stale" | "rejected"> {
  if (!uuid.test(job.id) || !uuid.test(job.lease)) throw new Error("Invalid media lease");
  const lease = { "x-feed-lease": job.lease };
  try {
    if (
      !Number.isInteger(job.declared_bytes) || job.declared_bytes < 1 ||
      job.declared_bytes > maxFeedPhotoBytes
    ) throw new InvalidFeedPhoto("Invalid declared photo size");
    const source = await requestMedia(gateway, "source/" + job.id, { signal, headers: lease });
    const bytes = await readBounded(source.body, job.declared_bytes);
    if (bytes.length !== job.declared_bytes) throw new InvalidFeedPhoto("Unexpected photo size");
    const photo = await prepare(bytes, job.declared_mime);

    for (const [kind, body] of [["image", photo.image], ["thumbnail", photo.thumbnail]] as const) {
      const response = await requestMedia(gateway, kind + "/" + job.id, {
        method: "PUT",
        signal,
        headers: { ...lease, "content-type": "image/jpeg" },
        body,
      });
      await response.body?.cancel();
    }
    const committed = await postResult(gateway, "complete", job, {
      requested_result: {
        width: photo.width,
        height: photo.height,
        image_bytes: photo.image.length,
        thumbnail_bytes: photo.thumbnail.length,
        sha256: photo.sha256,
      },
    }, signal);
    const completed: unknown = await committed.json();
    if (typeof completed !== "boolean") throw new Error("Invalid media completion result");
    return completed ? "ready" : "stale";
  } catch (error) {
    if (error instanceof UnavailablePhotoLease) return "stale";
    if (!(error instanceof InvalidFeedPhoto || error instanceof BodyTooLarge)) throw error;
    const response = await postResult(gateway, "fail", job, { requested_flag: true }, signal);
    await response.body?.cancel();
    return "rejected";
  }
}

export function processFeedPhotoJob(media: MediaGatewayCall, prepare: Prepare) {
  return async (job: FeedPhotoJob, signal: AbortSignal) => {
    if (job.photo) return await prepareLeasedPhoto(media, job.photo, signal, prepare);
    if (job.cleanup) await cleanLeasedPhotoFile(media, job.cleanup, signal);
  };
}
