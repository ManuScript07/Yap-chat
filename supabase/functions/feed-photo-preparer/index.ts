import { feedWorkerStorage } from "../feed-worker-storage/handler.ts";
import { prepareFeedPhoto } from "../_shared/feed_photo_codec.ts";
import { processFeedPhotoJob } from "../_shared/feed_photo_preparation.ts";
import { feedPhotoPreparer, redeemFeedPhotoDispatch } from "./handler.ts";

const url = Deno.env.get("SUPABASE_URL");
const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
const mediaKey = Deno.env.get("FEED_MEDIA_GATEWAY_KEY");
const signingKey = Deno.env.get("FEED_PHOTO_DISPATCH_SIGNING_KEY");
if (!url || !serviceKey || !mediaKey || !signingKey || mediaKey === signingKey) {
  throw new Error("Photo preparer configuration missing or not isolated");
}

const media = feedWorkerStorage(url, serviceKey, { media: mediaKey });
Deno.serve(feedPhotoPreparer(
  signingKey,
  (ticket, signal) => redeemFeedPhotoDispatch(url, serviceKey, ticket, signal),
  processFeedPhotoJob((request) => {
    const headers = new Headers(request.headers);
    headers.set("x-feed-worker-key", mediaKey);
    return media(new Request(request, { headers }));
  }, prepareFeedPhoto),
));
