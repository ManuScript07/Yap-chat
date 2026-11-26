export const maxFeedPhotoBytes = 5 * 1024 * 1024;
export const maxFeedPhotoPixels = 20_000_000;
export const maxFeedPhotoDimension = 8192;
const maxRecords = 4096;
const pngSignature = [137, 80, 78, 71, 13, 10, 26, 10];
const pngDepths: Record<number, readonly number[]> = {
  0: [1, 2, 4, 8, 16],
  2: [8, 16],
  3: [1, 2, 4, 8],
  4: [8, 16],
  6: [8, 16],
};

export class InvalidFeedPhoto extends Error {}

export interface FeedPhotoInput {
  bytes: Uint8Array;
  format: "jpeg" | "png";
  width: number;
  height: number;
  orientation: number;
}

function invalid(): never {
  throw new InvalidFeedPhoto("Invalid JPEG or PNG");
}

function checkDimensions(width: number, height: number) {
  if (
    width < 1 || height < 1 || width > maxFeedPhotoDimension ||
    height > maxFeedPhotoDimension ||
    width * height > maxFeedPhotoPixels
  ) invalid();
}

function joinParts(source: Uint8Array, parts: Uint8Array[]): Uint8Array {
  const length = parts.reduce((sum, part) => sum + part.length, 0);
  if (length === source.length) return source;
  const output = new Uint8Array(length);
  let offset = 0;
  for (const part of parts) {
    output.set(part, offset);
    offset += part.length;
  }
  return output;
}

function exifOrientation(data: Uint8Array): number {
  if (data.length < 8) return 1;
  const littleEndian = data[0] === 0x49 && data[1] === 0x49;
  if (!littleEndian && !(data[0] === 0x4d && data[1] === 0x4d)) return 1;
  const view = new DataView(data.buffer, data.byteOffset, data.byteLength);
  if (view.getUint16(2, littleEndian) !== 42) return 1;
  const directory = view.getUint32(4, littleEndian);
  if (directory < 8 || directory + 2 > data.length) return 1;
  const count = Math.min(view.getUint16(directory, littleEndian), 128);
  for (let index = 0; index < count; index++) {
    const field = directory + 2 + 12 * index;
    if (field + 12 > data.length) break;
    if (
      view.getUint16(field, littleEndian) === 0x112 &&
      view.getUint16(field + 2, littleEndian) === 3 &&
      view.getUint32(field + 4, littleEndian) === 1
    ) {
      const value = view.getUint16(field + 8, littleEndian);
      return value >= 1 && value <= 8 ? value : 1;
    }
  }
  return 1;
}

const crcTable = Uint32Array.from({ length: 256 }, (_, index) => {
  let value = index;
  for (let bit = 0; bit < 8; bit++) {
    value = (value >>> 1) ^ (value & 1 ? 0xedb88320 : 0);
  }
  return value;
});

function crc32(data: Uint8Array, start: number, end: number): number {
  let value = 0xffffffff;
  for (let index = start; index < end; index++) {
    value = (value >>> 8) ^ crcTable[(value ^ data[index]) & 0xff];
  }
  return (value ^ 0xffffffff) >>> 0;
}

function readPng(data: Uint8Array): FeedPhotoInput {
  if (
    data.length < 33 ||
    !pngSignature.every((byte, index) => data[index] === byte)
  ) {
    invalid();
  }
  const view = new DataView(data.buffer, data.byteOffset, data.byteLength);
  if (view.getUint32(8) !== 13 || view.getUint32(12) !== 0x49484452) invalid();
  const width = view.getUint32(16);
  const height = view.getUint32(20);
  checkDimensions(width, height);
  if (
    !pngDepths[data[25]]?.includes(data[24]) || data[26] || data[27] ||
    data[28] > 1
  ) {
    invalid();
  }
  const parts = [data.subarray(0, 8)];
  let orientation = 1;
  let sawImageData = false;
  let offset = 8;
  for (
    let count = 0;
    count < maxRecords && offset + 12 <= data.length;
    count++
  ) {
    const length = view.getUint32(offset);
    const crcPosition = offset + 8 + length;
    const end = crcPosition + 4;
    if (
      end > data.length ||
      crc32(data, offset + 4, crcPosition) !== view.getUint32(crcPosition)
    ) {
      invalid();
    }
    const name = String.fromCharCode(...data.subarray(offset + 4, offset + 8));
    switch (name) {
      case "IHDR":
        if (offset !== 8) invalid();
        parts.push(data.subarray(offset, end));
        break;
      case "PLTE":
      case "tRNS":
        parts.push(data.subarray(offset, end));
        break;
      case "IDAT":
        sawImageData = true;
        parts.push(data.subarray(offset, end));
        break;
      case "IEND":
        if (!sawImageData || length !== 0) invalid();
        parts.push(data.subarray(offset, end));
        return {
          bytes: joinParts(data, parts),
          format: "png",
          width,
          height,
          orientation,
        };
      case "eXIf":
        orientation = exifOrientation(data.subarray(offset + 8, crcPosition));
        break;
      case "acTL":
      case "fcTL":
      case "fdAT":
        return invalid();
      default:
        // Drop ancillary chunks, including compressed profiles and text.
        // An unrecognized critical chunk cannot be discarded safely.
        if ((data[offset + 4] & 0x20) === 0) invalid();
    }
    offset = end;
  }
  return invalid();
}

function jpegMarkerByte(data: Uint8Array, offset: number): number {
  while (data[offset] === 0xff) offset++;
  return offset;
}

function endOfJpegScan(data: Uint8Array, offset: number): number {
  while (offset < data.length) {
    const marker = data.indexOf(0xff, offset);
    if (marker < 0) break;
    const position = jpegMarkerByte(data, marker);
    const value = data[position];
    if (value !== 0 && !(value >= 0xd0 && value <= 0xd7)) return marker;
    offset = position + 1;
  }
  return invalid();
}

function readJpeg(data: Uint8Array): FeedPhotoInput {
  if (data[0] !== 0xff || data[1] !== 0xd8) invalid();
  const view = new DataView(data.buffer, data.byteOffset, data.byteLength);
  const parts = [data.subarray(0, 2)];
  let width = 0;
  let height = 0;
  let orientation = 1;
  let scanned = false;
  let offset = 2;
  for (let count = 0; count < maxRecords && offset < data.length; count++) {
    if (data[offset] !== 0xff) invalid();
    const position = jpegMarkerByte(data, offset);
    const marker = data[position];
    if (marker === 0xd9) {
      if (!scanned || !width) invalid();
      parts.push(data.subarray(offset, position + 1));
      return {
        bytes: joinParts(data, parts),
        format: "jpeg",
        width,
        height,
        orientation,
      };
    }
    if (
      position + 3 > data.length || marker === 0 ||
      (marker >= 0xd0 && marker <= 0xd8)
    ) {
      invalid();
    }
    const length = view.getUint16(position + 1);
    const end = position + 1 + length;
    if (length < 2 || end > data.length) invalid();
    if (marker === 0xc0 || marker === 0xc1 || marker === 0xc2) {
      if (width || length < 8 || data[position + 3] !== 8) invalid();
      const components = data[position + 8];
      if (
        !(components === 1 || components === 3 || components === 4) ||
        length !== 8 + 3 * components
      ) invalid();
      height = view.getUint16(position + 4);
      width = view.getUint16(position + 6);
      checkDimensions(width, height);
    } else if (
      !(marker === 0xc4 || marker === 0xda || marker === 0xdb ||
        marker === 0xdd ||
        marker === 0xfe || marker >= 0xe0 && marker <= 0xef)
    ) {
      // Only baseline/sequential and progressive Huffman JPEGs are supported.
      invalid();
    }
    if (marker === 0xda) {
      if (!width) invalid();
      const stop = endOfJpegScan(data, end);
      parts.push(data.subarray(offset, stop));
      scanned = true;
      offset = stop;
      continue;
    }
    const payload = position + 3;
    if (
      marker === 0xe1 && length >= 8 &&
      view.getUint32(payload) === 0x45786966 &&
      view.getUint16(payload + 4) === 0
    ) {
      orientation = exifOrientation(data.subarray(payload + 6, end));
    }
    // Keep the color-transform hints from JFIF and Adobe, without thumbnails
    // or profiles. Other APP and comment segments never reach the decoder.
    const jfif = marker === 0xe0 && length === 16 &&
      view.getUint32(payload) === 0x4a464946 &&
      data[payload + 4] === 0 && data[payload + 12] === 0 &&
      data[payload + 13] === 0;
    const adobe = marker === 0xee && length === 14 &&
      view.getUint32(payload) === 0x41646f62 &&
      data[payload + 4] === 0x65;
    if (
      jfif || adobe || !(marker === 0xfe || marker >= 0xe0 && marker <= 0xef)
    ) {
      parts.push(data.subarray(offset, end));
    }
    offset = end;
  }
  return invalid();
}

export function inspectFeedPhoto(
  data: Uint8Array,
  mime: string,
): FeedPhotoInput {
  if (!data.length || data.length > maxFeedPhotoBytes) invalid();
  if (mime === "image/jpeg") return readJpeg(data);
  if (mime === "image/png") return readPng(data);
  return invalid();
}
