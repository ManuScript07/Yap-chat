import { feedWorkerStorage } from '../functions/feed-worker-storage/handler.ts';

const serviceRole = Deno.env.get('YAP_SUPABASE_LOCAL_SERVICE_KEY');
const media = Deno.env.get('YAP_TEST_MEDIA_GATEWAY_KEY');
const vision = Deno.env.get('YAP_TEST_VISION_GATEWAY_KEY');
const recommendations = Deno.env.get('YAP_TEST_RECOMMENDATION_GATEWAY_KEY');
if (!serviceRole || !media || !vision || !recommendations) throw new Error('Isolated worker fixtures required');

Deno.serve({ hostname: '127.0.0.1', port: 55329 },
  feedWorkerStorage('http://127.0.0.1:55321', serviceRole, { media, vision, recommendations }));
