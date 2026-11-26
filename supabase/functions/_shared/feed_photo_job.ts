export interface ClaimedFeedPhoto {
  id: string;
  lease: string;
  declared_bytes: number;
  declared_mime: string;
}

export interface PreparedFeedPhoto {
  image: Uint8Array<ArrayBuffer>;
  thumbnail: Uint8Array<ArrayBuffer>;
  width: number;
  height: number;
  sha256: string;
}

export interface FeedPhotoJob {
  photo?: ClaimedFeedPhoto;
  cleanup?: string;
}
