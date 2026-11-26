import assert from "node:assert/strict";
import { prepareFeedPhoto } from "../functions/_shared/feed_photo_codec.ts";
import {
  inspectFeedPhoto,
  InvalidFeedPhoto,
  maxFeedPhotoBytes,
} from "../functions/_shared/feed_photo_input.ts";

function join(...parts: Uint8Array[]): Uint8Array<ArrayBuffer> {
  const data = new Uint8Array(
    parts.reduce((length, part) => length + part.length, 0),
  );
  let offset = 0;
  for (const part of parts) {
    data.set(part, offset);
    offset += part.length;
  }
  return data;
}

function pngChunk(name: string, payload: Uint8Array): Uint8Array {
  const body = join(new TextEncoder().encode(name), payload);
  let crc = 0xffffffff;
  for (const value of body) {
    crc ^= value;
    for (let bit = 0; bit < 8; bit++) {
      crc = (crc >>> 1) ^ (crc & 1 ? 0xedb88320 : 0);
    }
  }
  const chunk = new Uint8Array(body.length + 8);
  const view = new DataView(chunk.buffer);
  view.setUint32(0, payload.length);
  chunk.set(body, 4);
  view.setUint32(body.length + 4, crc ^ 0xffffffff);
  return chunk;
}

function pngHeader(width: number, height: number) {
  const dimensions = new Uint8Array(13);
  const view = new DataView(dimensions.buffer);
  view.setUint32(0, width);
  view.setUint32(4, height);
  dimensions.set([8, 6], 8);
  return join(
    new Uint8Array([137, 80, 78, 71, 13, 10, 26, 10]),
    pngChunk("IHDR", dimensions),
  );
}

async function pngFixture(
  extra: Uint8Array = new Uint8Array(),
): Promise<Uint8Array<ArrayBuffer>> {
  // A small transparent image with two different RGBA samples per row.
  const row = [0, 200, 30, 0, 128, 0, 150, 40, 255];
  const compressed = new Blob([new Uint8Array([...row, ...row, ...row])])
    .stream().pipeThrough(new CompressionStream("deflate"));
  return join(
    pngHeader(2, 3),
    extra,
    pngChunk(
      "IDAT",
      new Uint8Array(await new Response(compressed).arrayBuffer()),
    ),
    pngChunk("IEND", new Uint8Array()),
  );
}

Deno.test("codec rejects oversized, corrupt, animated and mislabeled images", async () => {
  const png = await pngFixture();
  assert.throws(() => inspectFeedPhoto(png, "image/jpeg"), InvalidFeedPhoto);
  assert.throws(() => inspectFeedPhoto(png, "image/gif"), InvalidFeedPhoto);
  assert.throws(
    () => inspectFeedPhoto(pngHeader(8192, 8192), "image/png"),
    InvalidFeedPhoto,
  );
  assert.throws(
    () => inspectFeedPhoto(new Uint8Array(maxFeedPhotoBytes + 1), "image/png"),
    InvalidFeedPhoto,
  );
  assert.throws(
    () => inspectFeedPhoto(png.subarray(0, png.length - 1), "image/png"),
    InvalidFeedPhoto,
  );
  const damaged = png.slice();
  damaged[damaged.length - 5] ^= 1;
  assert.throws(() => inspectFeedPhoto(damaged, "image/png"), InvalidFeedPhoto);
  const animated = await pngFixture(pngChunk("acTL", new Uint8Array(8)));
  assert.throws(
    () => inspectFeedPhoto(animated, "image/png"),
    InvalidFeedPhoto,
  );
});

Deno.test("codec discards compressed PNG metadata and produces two canonical JPEGs", async () => {
  const png = await pngFixture();
  const tagged = await pngFixture(
    pngChunk(
      "iCCP",
      new TextEncoder().encode("profile\0\0discarded before decoding"),
    ),
  );
  assert.deepEqual(inspectFeedPhoto(tagged, "image/png").bytes, png);
  const result = await prepareFeedPhoto(tagged, "image/png");
  assert.deepEqual([result.width, result.height], [2, 3]);
  assert.match(result.sha256, /^[0-9a-f]{64}$/);
  for (const data of [result.image, result.thumbnail]) {
    const prepared = inspectFeedPhoto(data, "image/jpeg");
    assert.deepEqual([prepared.width, prepared.height, prepared.orientation], [
      2,
      3,
      1,
    ]);
    assert.deepEqual(prepared.bytes, data);
  }
});

Deno.test("codec applies EXIF orientation without exposing its payload", async () => {
  const { image } = await prepareFeedPhoto(await pngFixture(), "image/png");
  // APP1 with a single little-endian TIFF orientation entry (value 6).
  const exif = new Uint8Array([
    0xff,
    0xe1,
    0,
    34,
    69,
    120,
    105,
    102,
    0,
    0,
    73,
    73,
    42,
    0,
    8,
    0,
    0,
    0,
    1,
    0,
    0x12,
    1,
    3,
    0,
    1,
    0,
    0,
    0,
    6,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
  ]);
  const source = join(image.subarray(0, 2), exif, image.subarray(2));
  const inspected = inspectFeedPhoto(source, "image/jpeg");
  assert.equal(inspected.orientation, 6);
  assert.deepEqual(inspected.bytes, image);
  const output = await prepareFeedPhoto(source, "image/jpeg");
  assert.deepEqual([output.width, output.height], [3, 2]);
  assert.equal(inspectFeedPhoto(output.image, "image/jpeg").orientation, 1);
  assert.throws(
    () => inspectFeedPhoto(image.subarray(0, image.length - 2), "image/jpeg"),
    InvalidFeedPhoto,
  );
  const oversized = image.slice();
  const frame = oversized.findIndex((byte, index) =>
    byte === 0xff && oversized[index + 1] === 0xc0
  );
  assert.ok(frame > 0);
  new DataView(oversized.buffer).setUint16(frame + 7, 8193);
  assert.throws(
    () => inspectFeedPhoto(oversized, "image/jpeg"),
    InvalidFeedPhoto,
  );
});
