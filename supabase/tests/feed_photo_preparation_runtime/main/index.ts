import { timingSafeEqual } from "node:crypto";
import { Buffer } from "node:buffer";
import { processFeedPhotoJob } from "../../../functions/_shared/feed_photo_preparation.ts";
import {
  feedPhotoPreparer,
  redeemFeedPhotoDispatch,
} from "../../../functions/feed-photo-preparer/handler.ts";
import { feedWorkerStorage } from "../../../functions/feed-worker-storage/handler.ts";

const mediaKey = Deno.env.get("YAP_TEST_MEDIA_GATEWAY_KEY")!;
const probeKey = Deno.env.get("YAP_TEST_RECOVERY_KEY")!;
const signingKey = Deno.env.get("YAP_TEST_DISPATCH_SIGNING_KEY");
const controlOnly = Deno.env.get("YAP_TEST_DISPATCH_CONTROL_ONLY") === "1";
const serviceKey = Deno.env.get("YAP_SUPABASE_LOCAL_SERVICE_KEY")!;
const localSupabase = "http://supabase_kong_yap_stage7:8000";
const scope = /^[0-9a-f]{64}$/;
if (!scope.test(probeKey)) throw new Error("Missing local recovery key");
const encoder = new TextEncoder();
const secret = encoder.encode(probeKey);
const gateway = feedWorkerStorage(
  localSupabase,
  serviceKey,
  { media: mediaKey, vision: Deno.env.get("YAP_TEST_VISION_GATEWAY_KEY")! },
);

// The runtime supplies this API to the main isolate.
declare const EdgeRuntime: {
  userWorkers: {
    create(options: {
      servicePath: string;
      memoryLimitMb: number;
      workerTimeoutMs: number;
      cpuTimeSoftLimitMs: number;
      cpuTimeHardLimitMs: number;
      forceCreate: boolean;
      envVars: [string, string][];
    }): Promise<{ fetch(request: Request): Promise<Response> }>;
  };
};

function isTestController(request: Request): boolean {
  const key = request.headers.get("x-local-recovery-key") ?? "";
  return scope.test(key) && timingSafeEqual(encoder.encode(key), secret);
}

const workerLimits = {
  memoryLimitMb: 256,
  workerTimeoutMs: 120_000,
  cpuTimeSoftLimitMs: 1_600,
  cpuTimeHardLimitMs: 2_000,
};
const faults: string[] = [];
const redeem = (ticket: string, signal: AbortSignal) =>
  redeemFeedPhotoDispatch(localSupabase, serviceKey, ticket, signal);
const failAfterClaim = signingKey && feedPhotoPreparer(
  signingKey,
  async (ticket, signal) => {
    const job = await redeem(ticket, signal);
    if (job?.photo) {
      faults.shift();
      throw new Error("Simulated failure after the database claimed the photo");
    }
    return job;
  },
  () => Promise.reject(new Error("This fixture stops before Storage")),
);
const withoutCodec = controlOnly && signingKey && feedPhotoPreparer(
  signingKey,
  redeem,
  processFeedPhotoJob(
    (request) => {
      const headers = new Headers(request.headers);
      headers.set("x-feed-worker-key", mediaKey);
      return gateway(new Request(request, { headers }));
    },
    async () => {
      // 2 by 3 JPEG generated for the SQL/Storage-only test. Never used in the codec run.
      const image = new Uint8Array(Buffer.from(
        "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/2wBDAQkJCQwLDBgNDRgyIRwhMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjL/wAARCAADAAIDASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAb/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFAEBAAAAAAAAAAAAAAAAAAAABv/EABQRAQAAAAAAAAAAAAAAAAAAAAD/2gAMAwEAAhEDEQA/AJwA1HX/2Q==",
        "base64",
      ));
      const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", image));
      const sha256 = Array.from(digest, (byte) => byte.toString(16).padStart(2, "0")).join("");
      return { image, thumbnail: image, width: 2, height: 3, sha256 };
    },
  ),
);

async function invokePreparer(request: Request, signingKey: string) {
  if (withoutCodec) return withoutCodec(request);
  const worker = await EdgeRuntime.userWorkers.create({
    ...workerLimits,
    servicePath: "/probe/functions/feed-photo-preparer",
    forceCreate: false,
    envVars: [
      ["SUPABASE_URL", localSupabase],
      ["SUPABASE_SERVICE_ROLE_KEY", serviceKey],
      ["FEED_MEDIA_GATEWAY_KEY", mediaKey],
      ["FEED_PHOTO_DISPATCH_SIGNING_KEY", signingKey],
    ],
  });
  return worker.fetch(request);
}

Deno.serve(async (request) => {
  const path = new URL(request.url).pathname;
  if (path === "/health") return new Response(null, { status: 204 });
  if (path.startsWith("/functions/v1/feed-worker-storage/")) return gateway(request);
  if (signingKey && path === "/dispatch-faults") {
    if (!isTestController(request)) return new Response(null, { status: 403 });
    if (request.method === "GET") return Response.json({ remaining: faults.length });
    if (request.method !== "POST") return new Response(null, { status: 405 });
    faults.push("lost-claim", "lost-success");
    return new Response(null, { status: 204 });
  }
  if (signingKey && path === "/functions/v1/feed-photo-preparer") {
    if (faults[0] === "lost-claim" && failAfterClaim) {
      return failAfterClaim(request);
    }
    try {
      const response = await invokePreparer(request, signingKey);
      if (faults[0] === "lost-success" && response.status === 204) {
        faults.shift();
        return new Response(null, { status: 502 });
      }
      return response;
    } catch {
      return new Response(null, { status: 502 });
    }
  }
  if (path !== "/recover" || request.method !== "POST") {
    return new Response(null, { status: 404 });
  }
  if (!isTestController(request)) {
    return new Response(null, { status: 403 });
  }
  try {
    const worker = await EdgeRuntime.userWorkers.create({
      ...workerLimits,
      servicePath: "/probe/tests/feed_photo_preparation_runtime/worker",
      workerTimeoutMs: 15_000,
      forceCreate: true,
      envVars: [["YAP_TEST_MEDIA_GATEWAY_KEY", mediaKey]],
    });
    return await worker.fetch(request);
  } catch (error) {
    // Resource errors are reported to the supervisor after the child is gone.
    return Response.json({ cause: error instanceof Error ? error.name : "unknown" }, {
      status: 502,
    });
  }
});
