import process from "node:process";
import { prepareFeedPhoto } from "../functions/_shared/feed_photo_codec.ts";
import { maxFeedPhotoBytes } from "../functions/_shared/feed_photo_input.ts";

if (!Deno.args.length) {
  throw new Error("Provide local JPEG or PNG fixture paths");
}

for (const path of Deno.args) {
  const mime = /\.png$/i.test(path) ? "image/png" : "image/jpeg";
  const file = await Deno.stat(path);
  if (!file.isFile || file.size > maxFeedPhotoBytes) {
    throw new Error("Invalid local fixture");
  }
  const bytes = await Deno.readFile(path);
  const cpuBefore = process.cpuUsage();
  const started = performance.now();
  const out = await prepareFeedPhoto(bytes, mime);
  const cpu = process.cpuUsage(cpuBefore);
  console.log(JSON.stringify({
    file: path,
    input_bytes: bytes.length,
    width: out.width,
    height: out.height,
    jpeg_bytes: out.image.length,
    preview_bytes: out.thumbnail.length,
    cpu_ms: (cpu.user + cpu.system) / 1000,
    elapsed_ms: performance.now() - started,
    peak_process_rss_mib: process.resourceUsage().maxRSS / 1024,
  }));
}
