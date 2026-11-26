// deno-lint-ignore-file no-import-prefix
import type { PreparedFeedPhoto } from "./feed_photo_job.ts";
import {
  AlphaAction,
  ColorSpace,
  ConfigurationFiles,
  FilterType,
  ImageMagick,
  type IMagickImage,
  initializeImageMagick,
  MagickColors,
  MagickFormat,
  MagickGeometry,
  MagickReadSettings,
  type Orientation,
  ResourceLimits,
} from "npm:@imagemagick/magick-wasm@0.0.46";
import {
  inspectFeedPhoto,
  InvalidFeedPhoto,
  maxFeedPhotoBytes,
  maxFeedPhotoDimension,
  maxFeedPhotoPixels,
} from "./feed_photo_input.ts";

const fullEdge = 2048;
const thumbnailEdge = 512;
const memoryMiB = 1024n * 1024n;
const policy = `
<policymap>
  <policy domain="delegate" rights="none" pattern="*" />
  <policy domain="filter" rights="none" pattern="*" />
  <policy domain="module" rights="none" pattern="*" />
  <policy domain="module" rights="read | write" pattern="{JPEG,PNG}" />
  <policy domain="coder" rights="none" pattern="*" />
  <policy domain="coder" rights="read | write" pattern="JPEG" />
  <policy domain="coder" rights="read" pattern="PNG" />
  <policy domain="path" rights="none" pattern="@*" />
  <policy domain="resource" name="map" value="0" />
  <policy domain="resource" name="disk" value="0" />
</policymap>`;

let initialization: Promise<void> | undefined;

async function initialize() {
  const wasm = new URL(
    import.meta.resolve("npm:@imagemagick/magick-wasm@0.0.46/magick.wasm"),
  );
  const module = await WebAssembly.compile(await Deno.readFile(wasm));
  const config = ConfigurationFiles.default;
  config.policy.data = policy;
  await initializeImageMagick(module, config);
  ResourceLimits.memory = 140n * memoryMiB;
  ResourceLimits.maxMemoryRequest = 96n * memoryMiB;
  ResourceLimits.maxProfileSize = 64n * 1024n;
  ResourceLimits.width = BigInt(maxFeedPhotoDimension);
  ResourceLimits.height = BigInt(maxFeedPhotoDimension);
  ResourceLimits.area = BigInt(maxFeedPhotoPixels);
  ResourceLimits.listLength = 2n;
}

function fit(width: number, height: number, edge: number): [number, number] {
  const longest = Math.max(width, height);
  if (longest <= edge) return [width, height];
  return [
    Math.max(1, Math.floor(width * edge / longest)),
    Math.max(1, Math.floor(height * edge / longest)),
  ];
}

function resize(
  image: IMagickImage,
  size: [number, number],
  filter?: FilterType,
) {
  if (image.width === size[0] && image.height === size[1]) return;
  const geometry = new MagickGeometry(...size);
  geometry.ignoreAspectRatio = true;
  if (filter === undefined) image.scale(geometry);
  else image.resize(geometry, filter);
  if (image.width !== size[0] || image.height !== size[1]) {
    throw new Error("Unexpected feed photo derivative dimensions");
  }
}

function encode(image: IMagickImage, quality: number): Uint8Array<ArrayBuffer> {
  image.quality = quality;
  return image.write(MagickFormat.Jpeg, (bytes) => {
    if (!bytes.length || bytes.length > maxFeedPhotoBytes) {
      throw new InvalidFeedPhoto("JPEG derivative exceeds the supported size");
    }
    return new Uint8Array(bytes);
  });
}

/** CPU-only prototype. Callers obtain source bytes through a server-side lease. */
export async function prepareFeedPhoto(
  bytes: Uint8Array,
  declaredMime: string,
): Promise<PreparedFeedPhoto> {
  const input = inspectFeedPhoto(bytes, declaredMime);
  initialization ??= initialize();
  await initialization;

  const settings = new MagickReadSettings({
    format: input.format === "jpeg" ? MagickFormat.Jpeg : MagickFormat.Png,
    frameCount: 1,
  });
  if (input.format === "jpeg" && Math.max(input.width, input.height) > 3072) {
    // Libjpeg decodes a smaller representation before allocating a full raster.
    settings.setDefine(
      MagickFormat.Jpeg,
      "size",
      fit(input.width, input.height, 3072).join("x"),
    );
  }
  const size = fit(input.width, input.height, fullEdge);
  const result = ImageMagick.read(input.bytes, settings, (image) => {
    if (image.width < size[0] || image.height < size[1]) {
      throw new Error("Scaled JPEG decoder returned insufficient resolution");
    }
    // Area resampling keeps the work on a full PNG bounded. The JPEG
    // filter runs after the cheaper reduced-resolution decode.
    resize(
      image,
      size,
      input.format === "jpeg" ? FilterType.Lanczos : undefined,
    );
    image.orientation = input.orientation as Orientation;
    if (input.orientation !== 1) image.autoOrient();
    if (image.colorSpace !== ColorSpace.sRGB) {
      image.colorSpace = ColorSpace.sRGB;
    }
    image.backgroundColor = MagickColors.White;
    image.alpha(AlphaAction.Remove);
    image.strip();
    const width = image.width;
    const height = image.height;
    const full = encode(image, 85);
    resize(image, fit(width, height, thumbnailEdge), FilterType.Triangle);
    return { image: full, thumbnail: encode(image, 80), width, height };
  });
  const digest = new Uint8Array(
    await crypto.subtle.digest("SHA-256", result.image),
  );
  const sha256 = Array.from(
    digest,
    (byte) => byte.toString(16).padStart(2, "0"),
  ).join("");
  return { ...result, sha256 };
}
