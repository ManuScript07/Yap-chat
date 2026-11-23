import 'dart:math' as math;

import 'package:flutter/widgets.dart';

const feedPhotoPreviewRadius = 16.0;
const feedPhotoPreviewGap = 6.0;
const feedPhotoPreviewMaxDecodeSize = 900;

/// Shared geometry for a published photo strip and its editable preview.
class FeedPhotoPreviewLayout {
  factory FeedPhotoPreviewLayout({
    required MediaQueryData media,
    required double contentWidth,
    required Iterable<double?> aspectRatios,
    bool compact = false,
  }) {
    final ratios = [for (final ratio in aspectRatios) ratio ?? 1.0];
    assert(ratios.isNotEmpty);
    final available = math.max(1.0, contentWidth);
    final landscape = media.orientation == Orientation.landscape;
    final maxWidth = math.min(available, landscape ? 300.0 : 460.0);
    final heightLimit = _heightLimit(
      media,
      available,
      maxWidth,
      ratios,
      compact,
    );
    final single = ratios.length == 1;
    final height = single
        ? (maxWidth / ratios.single).clamp(compact ? 72.0 : 88.0, heightLimit)
        : heightLimit;
    final minWidth = math.min(maxWidth, height * .55);
    return FeedPhotoPreviewLayout._(height, [
      for (final ratio in ratios)
        single && !landscape
            ? maxWidth
            : (height * ratio).clamp(minWidth, maxWidth),
    ], media.devicePixelRatio);
  }

  const FeedPhotoPreviewLayout._(this.height, this.widths, this._pixelRatio);

  final double height;
  final List<double> widths;
  final double _pixelRatio;

  int decodeSizeAt(int index) => (math.max(widths[index], height) * _pixelRatio)
      .ceil()
      .clamp(1, feedPhotoPreviewMaxDecodeSize);

  static double _heightLimit(
    MediaQueryData media,
    double available,
    double maxWidth,
    List<double> ratios,
    bool compact,
  ) {
    if (media.orientation == Orientation.landscape) {
      return compact
          ? (available * .56).clamp(84.0, 112.0)
          : (media.size.height * .40).clamp(88.0, 164.0);
    }
    if (ratios.length == 1) {
      return compact
          ? (media.size.height * .43).clamp(164.0, 320.0)
          : (media.size.height * .56).clamp(208.0, 440.0);
    }

    final baseline = compact
        ? (available * .56).clamp(84.0, 164.0)
        : (available * .66).clamp(144.0, 208.0);
    if (ratios.every((ratio) => ratio >= 1)) return baseline;
    final taller = compact
        ? (available * .68).clamp(84.0, 196.0)
        : (available * .78).clamp(144.0, 232.0);
    // Keep the shared height and preserve the wide photos' existing framing.
    final widestRatio = ratios.fold(1.0, math.max);
    return math.min(taller, math.max(baseline, maxWidth / widestRatio));
  }
}
