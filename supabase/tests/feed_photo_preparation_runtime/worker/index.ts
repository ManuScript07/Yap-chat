import { prepareFeedPhoto } from "../../../functions/_shared/feed_photo_codec.ts";
import type { ClaimedFeedPhoto } from "../../../functions/_shared/feed_photo_job.ts";
import { processFeedPhotoJob } from "../../../functions/_shared/feed_photo_preparation.ts";

if (Deno.env.has("YAP_SUPABASE_LOCAL_SERVICE_KEY")) {
  throw new Error("Service role must stay in the gateway");
}
const mediaKey = Deno.env.get("YAP_TEST_MEDIA_GATEWAY_KEY")!;

Deno.serve(async (request) => {
  const { job, fault }: { job: ClaimedFeedPhoto; fault?: string } = await request.json();
  const signal = AbortSignal.timeout(12_000);
  try {
    const process = processFeedPhotoJob(
      async (operation) => {
        const path = new URL(operation.url).pathname;
        const headers = new Headers(operation.headers);
        headers.set("x-feed-worker-key", mediaKey);
        const response = await fetch("http://127.0.0.1:9000" + path, {
          method: operation.method,
          headers,
          signal: operation.signal,
          body: operation.body,
          redirect: "error",
        });
        if (fault === "after-image" && response.ok && path.includes("/image/")) {
          // Test fixture only. The runtime must kill this isolate after Storage commits.
          const until = performance.now() + 6_000;
          while (performance.now() < until) { /* burn the test CPU budget */ }
        }
        if (
          fault === "lost-completion" && response.ok && path.endsWith("/queue/media/complete") &&
          await response.clone().json() === true
        ) return new Response(null, { status: 502 });
        return response;
      },
      prepareFeedPhoto,
    );
    const result = await process({ photo: job }, signal);
    return Response.json({ result });
  } catch {
    return Response.json({ cause: "gateway-failure" }, { status: 502 });
  }
});
