import { timingSafeEqual } from 'node:crypto';

const maxPhotoBytes = 5 * 1024 * 1024;
const uuidPattern = '[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}';
const uuid = new RegExp(`^${uuidPattern}$`);
const sourcePath = new RegExp(`^(?:${uuidPattern}/){3}source$`);
const derivativePath = new RegExp(`^(?:${uuidPattern}/){4}(?:image|thumbnail)\\.jpg$`);
const methods = new Map([
  ['source', 'GET'],
  ['vision', 'GET'],
  ['image', 'PUT'],
  ['thumbnail', 'PUT'],
  ['cleanup', 'DELETE'],
]);
const noCache = { 'cache-control': 'no-store' };
const keyPattern = /^[0-9a-f]{64}$/;
const queueRPCs = {
  media: 'feed_media_worker_operation',
  vision: 'feed_vision_worker_operation',
  recommendations: 'feed_recommendation_worker_operation',
};
const queueActions = {
  media: new Set(['contract', 'register', 'heartbeat', 'unregister', 'claim', 'complete',
    'fail', 'cleanup', 'maintenance', 'snapshot']),
  vision: new Set(['contract', 'claim', 'complete', 'retry', 'maintenance']),
  recommendations: new Set(['contract', 'claim', 'profile', 'candidates', 'vision',
    'publish', 'complete-index', 'retry-index', 'retry-refresh', 'cleanup-index',
    'cleanup-recommendations', 'diagnostics']),
};
const queueBodyLimits = { media: 2048, vision: 32 * 1024, recommendations: 512 * 1024 };
type Worker = keyof typeof queueRPCs;

export class BodyTooLarge extends Error {}

export async function readBounded(stream: ReadableStream<Uint8Array> | null, limit = maxPhotoBytes) {
  if (!stream) return new Uint8Array();
  const reader = stream.getReader();
  const chunks: Uint8Array[] = [];
  let size = 0;
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      size += value.length;
      if (size > limit) {
        await reader.cancel();
        throw new BodyTooLarge();
      }
      chunks.push(value);
    }
  } finally {
    reader.releaseLock();
  }
  const bytes = new Uint8Array(size);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.length;
  }
  return bytes;
}

export function readRequest(request: Request, signal: AbortSignal, limit = maxPhotoBytes) {
  if (!request.body) return readBounded(null);
  const bounded = new TransformStream<Uint8Array, Uint8Array>();
  void request.body.pipeTo(bounded.writable, { signal }).catch(() => {});
  return readBounded(bounded.readable, limit);
}

export function feedWorkerStorage(
  origin: string,
  serviceKey: string,
  workerKeys: { media: string; vision?: string; recommendations?: string },
) {
  const encoder = new TextEncoder();
  const keyValues = [workerKeys.media];
  if (workerKeys.vision !== undefined) keyValues.push(workerKeys.vision);
  if (workerKeys.recommendations !== undefined) keyValues.push(workerKeys.recommendations);
  if (keyValues.some((key) => !keyPattern.test(key)) || new Set(keyValues).size !== keyValues.length) {
    throw new Error('Expected distinct worker gateway keys');
  }
  const keys = {
    media: encoder.encode(workerKeys.media),
    vision: workerKeys.vision === undefined ? undefined : encoder.encode(workerKeys.vision),
    recommendations: workerKeys.recommendations === undefined
      ? undefined : encoder.encode(workerKeys.recommendations),
  };
  const headers = { apikey: serviceKey, authorization: `Bearer ${serviceKey}` };
  function rpc(name: string, args: object, signal: AbortSignal) {
    return fetch(`${origin}/rest/v1/rpc/${name}`, {
      redirect: 'error',
      signal,
      method: 'POST',
      headers: { ...headers, 'content-type': 'application/json' },
      body: JSON.stringify(args),
    });
  }

  function resolve(operation: string, lease: string | null, photo: string | null, signal: AbortSignal) {
    return rpc('resolve_feed_worker_storage', {
      requested_operation: operation, requested_lease: lease, requested_photo: photo,
    }, signal);
  }

  async function operateQueue(request: Request, worker: Worker, action: string) {
    const limit = queueBodyLimits[worker];
    if (Number(request.headers.get('content-length')) > limit) {
      return new Response(null, { status: 413, headers: noCache });
    }
    const signal = AbortSignal.any([request.signal, AbortSignal.timeout(10_000)]);
    let input: unknown;
    try {
      const body = await readRequest(request, signal, limit);
      input = body.length ? JSON.parse(new TextDecoder().decode(body)) : {};
    } catch (error) {
      return new Response(null, { status: error instanceof BodyTooLarge ? 413 : 400, headers: noCache });
    }
    if (!input || typeof input !== 'object' || Array.isArray(input)) {
      return new Response(null, { status: 400, headers: noCache });
    }
    try {
      const result = await rpc(queueRPCs[worker], { ...input, requested_action: action }, signal);
      if (!result.ok) {
        await result.body?.cancel();
        return new Response(null, { status: result.status === 400 ? 400 : 502, headers: noCache });
      }
      return new Response(result.body, {
        headers: { ...noCache, 'content-type': 'application/json' },
      });
    } catch {
      return new Response(null, { status: 502, headers: noCache });
    }
  }

  return async (request: Request): Promise<Response> => {
    const url = new URL(request.url);
    const route = /^\/(?:functions\/v1\/)?feed-worker-storage\/([a-z]+)(?:\/([0-9a-f-]+))?$/.exec(url.pathname);
    const [, operation, photo] = route ?? [];
    const readyWorker = /^\/(?:functions\/v1\/)?feed-worker-storage\/ready\/(media|vision|recommendations)$/.exec(url.pathname)?.[1] as Worker | undefined;
    const queueRoute = /^\/(?:functions\/v1\/)?feed-worker-storage\/queue\/(media|vision|recommendations)\/([a-z-]+)$/.exec(url.pathname);
    const queueWorker = queueRoute?.[1] as Worker | undefined;
    const action = queueRoute?.[2];
    const workerKey = request.headers.get('x-feed-worker-key');
    const expectedKey = keys[queueWorker ?? readyWorker ?? (operation === 'vision' ? 'vision' : 'media')];
    const authorized = expectedKey && workerKey && keyPattern.test(workerKey) &&
      timingSafeEqual(encoder.encode(workerKey), expectedKey);
    if (queueWorker && action && queueActions[queueWorker].has(action) && !url.search) {
      if (request.method !== 'POST') return new Response(null, { status: 405, headers: noCache });
      if (!authorized) return new Response(null, { status: 403, headers: noCache });
      return operateQueue(request, queueWorker, action);
    }
    if (readyWorker && request.method === 'GET' && !url.search) {
      if (!authorized) return new Response(null, { status: 403, headers: noCache });
      try {
        const signal = AbortSignal.any([request.signal, AbortSignal.timeout(5_000)]);
        const probes = [
          rpc(queueRPCs[readyWorker], { requested_action: 'contract' }, signal),
        ];
        if (readyWorker !== 'recommendations') probes.push(resolve('ready', null, null, signal));
        const results = await Promise.all(probes);
        await Promise.all(results.map((result) => result.body?.cancel()));
        return new Response(null, { status: results.every((result) => result.ok) ? 204 : 502, headers: noCache });
      } catch {
        return new Response(null, { status: 502, headers: noCache });
      }
    }
    const lease = request.headers.get('x-feed-lease');
    if (!lease || !uuid.test(lease) || !methods.has(operation) ||
      (operation === 'cleanup' ? photo !== undefined : !uuid.test(photo ?? '')) ||
      url.search) {
      return new Response(null, { status: 404, headers: noCache });
    }
    if (methods.get(operation) !== request.method) {
      return new Response(null, { status: 405, headers: noCache });
    }
    if (!authorized) {
      return new Response(null, { status: 403, headers: noCache });
    }
    if (request.method === 'PUT' && request.headers.get('content-type') !== 'image/jpeg') {
      return new Response(null, { status: 415, headers: noCache });
    }
    if (Number(request.headers.get('content-length')) > maxPhotoBytes) {
      return new Response(null, { status: 413, headers: noCache });
    }

    try {
      // Read a bounded upload first so a slow request cannot hold an expired
      // lease between authorization and forwarding its bytes to Storage.
      const signal = AbortSignal.any([request.signal, AbortSignal.timeout(10_000)]);
      const upload = request.method === 'PUT' ? await readRequest(request, signal) : null;
      if (request.method === 'PUT' && !upload?.length) {
        return new Response(null, { status: 400, headers: noCache });
      }
      const upstream: RequestInit = {
        redirect: 'error',
        signal,
      };
      const result = await resolve(operation, lease, photo ?? null, signal);
      if (!result.ok) {
        await result.body?.cancel();
        return new Response(null, { status: 502, headers: noCache });
      }
      const target: { bucket: string; path: string } | null = await result.json();
      if (!target) return new Response(null, { status: 404, headers: noCache });
      const validPath = target.bucket === 'feed-uploads' && sourcePath.test(target.path) ||
        target.bucket === 'feed-media' && derivativePath.test(target.path);
      if (!validPath) {
        return new Response(null, { status: 502, headers: noCache });
      }
      const objectUrl = `${origin}/storage/v1/object`;
      if (operation === 'cleanup') {
        const response = await fetch(`${objectUrl}/${target.bucket}`, {
          ...upstream,
          method: 'DELETE',
          headers: { ...headers, 'content-type': 'application/json' },
          body: JSON.stringify({ prefixes: [target.path] }),
        });
        await response.body?.cancel();
        return new Response(null, { status: response.ok ? 204 : 502, headers: noCache });
      }
      if (upload) {
        const response = await fetch(`${objectUrl}/${target.bucket}/${target.path}`, {
          ...upstream,
          method: 'POST',
          headers: { ...headers, 'content-type': 'image/jpeg', 'x-upsert': 'false' },
          body: upload,
        });
        // Existing worker completion verifies the derivative metadata separately.
        let conflict = response.status === 409;
        if (response.status === 400) {
          const failure = await response.json();
          conflict = failure.code === 'ResourceAlreadyExists' || failure.error === 'Duplicate';
        } else {
          await response.body?.cancel();
        }
        return new Response(null, {
          status: response.ok ? 201 : conflict ? 409 : 502,
          headers: noCache,
        });
      }
      const response = await fetch(`${objectUrl}/authenticated/${target.bucket}/${target.path}`, {
        ...upstream, headers,
      });
      if (!response.ok) {
        // A leased read uses the service identity. A confirmed missing
        // object is terminal for that job, while other failures can recover.
        if (response.status === 400 || response.status === 404) {
          const bytes = await readBounded(response.body, 4096);
          const failure = JSON.parse(new TextDecoder().decode(bytes));
          if (failure?.code === 'NoSuchKey') {
            return new Response(null, { status: 410, headers: noCache });
          }
        } else {
          await response.body?.cancel();
        }
        return new Response(null, { status: 502, headers: noCache });
      }
      const data = await readBounded(response.body);
      return new Response(data, {
        headers: { ...noCache, 'content-type': 'application/octet-stream' },
      });
    } catch (error) {
      return new Response(null, {
        status: error instanceof BodyTooLarge && request.method === 'PUT' ? 413 : 502,
        headers: noCache,
      });
    }
  };
}
