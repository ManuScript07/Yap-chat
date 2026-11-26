"""Generate synthetic source images for the local Edge photo codec benchmark."""

from pathlib import Path
import random
import struct
import sys
import zlib

from PIL import Image, ImageDraw

MAX_BYTES = 5 * 1024 * 1024
SIZE = 4472


def png_chunk(name, data):
    return struct.pack(">I", len(data)) + name + data + struct.pack(">I", zlib.crc32(name + data))


def png(depth, dense_rows=0):
    colors = [60, 145, 225, 100, 225, 155, 70, 255]
    samples = bytes(colors) if depth == 8 else struct.pack(">8H", *(value * 257 for value in colors))
    half = len(samples) // 2
    row = b"\0" + (samples[:half] * (SIZE // 2)) + (samples[half:] * (SIZE // 2))
    compressor = zlib.compressobj()
    rng = random.Random(712)
    blocks = []
    for y in range(SIZE):
        source = b"\0" + rng.randbytes(len(row) - 1) if y < dense_rows else row
        blocks.append(compressor.compress(source))
    blocks.append(compressor.flush())
    return (b"\x89PNG\r\n\x1a\n"
            + png_chunk(b"IHDR", struct.pack(">IIBBBBB", SIZE, SIZE, depth, 6, 0, 0, 0))
            + png_chunk(b"IDAT", b"".join(blocks))
            + png_chunk(b"IEND", b""))


def padded_jpeg(jpeg):
    remaining = MAX_BYTES - len(jpeg)
    segments = []
    while remaining >= 4:
        length = min(remaining, 65537)
        segments.append(b"\xff\xef" + struct.pack(">H", length - 2) + bytes(length - 4))
        remaining -= length
    return jpeg[:2] + b"".join(segments) + jpeg[2:] + bytes(remaining)


def main(output):
    output.mkdir(parents=True)
    (output / "large-8.png").write_bytes(png(8))
    (output / "large-16.png").write_bytes(png(16))
    near_limit = png(16, dense_rows=136)
    (output / "near-5-mib-16.png").write_bytes(near_limit)
    remaining = MAX_BYTES - len(near_limit) - 12
    padding = png_chunk(b"tEXt", b"fixture\0" + b"x" * (remaining - 8))
    (output / "exact-5-mib-16.png").write_bytes(near_limit[:-12] + padding + near_limit[-12:])

    square = output / "large.jpg"
    with Image.new("RGB", (SIZE, SIZE), (130, 60, 10)) as image:
        layer = ImageDraw.Draw(image)
        for n in range(0, SIZE, 5):
            layer.line([(n, 0), (SIZE - n, SIZE)], fill=(n % 251, n % 127, 34), width=3)
        image.save(square, quality=93, progressive=True)
    (output / "exact-5-mib.jpg").write_bytes(padded_jpeg(square.read_bytes()))

    with Image.new("RGB", (8192, 2441), (100, 130, 190)) as image:
        layer = ImageDraw.Draw(image)
        for n in range(0, 8192, 32):
            layer.line([(n, 0), (8192 - n, 2441)], fill=(n % 251, n % 127, 34), width=5)
        exif = image.getexif()
        exif[274] = 6  # Rotate the largest allowed edge to portrait.
        image.save(output / "wide.jpg", quality=79, exif=exif)

    for path in output.iterdir():
        if path.stat().st_size > MAX_BYTES:
            raise RuntimeError(f"{path.name} exceeds the source byte limit")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage: feed_photo_codec_fixtures.py NEW_OUTPUT_DIRECTORY")
    main(Path(sys.argv[1]))
