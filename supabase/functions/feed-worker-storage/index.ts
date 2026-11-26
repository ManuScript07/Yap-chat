import { feedWorkerStorage } from './handler.ts';

const url = Deno.env.get('SUPABASE_URL');
const key = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
const media = Deno.env.get('FEED_MEDIA_GATEWAY_KEY');
const vision = Deno.env.get('FEED_VISION_GATEWAY_KEY');
const recommendations = Deno.env.get('FEED_RECOMMENDATION_GATEWAY_KEY');
if (!url || !key || !media || !vision) throw new Error('Storage gateway configuration missing');

Deno.serve(feedWorkerStorage(url, key, { media, vision, recommendations }));
