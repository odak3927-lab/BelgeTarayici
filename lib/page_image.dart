import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// 8-bit RGB pixels.
class PageImage {
  PageImage(this.width, this.height, this.rgb);

  factory PageImage.fromImage(img.Image image) => PageImage(
    image.width,
    image.height,
    image
        .convert(format: img.Format.uint8, numChannels: 3)
        .getBytes(order: img.ChannelOrder.rgb),
  );

  /// From red, green, blue and alpha, as Android has them.
  factory PageImage.fromRgba(int width, int height, Uint8List rgba) {
    final rgb = Uint8List(width * height * 3);
    for (var i = 0, j = 0; i < rgb.length; i += 3, j += 4) {
      rgb[i] = rgba[j];
      rgb[i + 1] = rgba[j + 1];
      rgb[i + 2] = rgba[j + 2];
    }
    return PageImage(width, height, rgb);
  }

  final int width;
  final int height;
  final Uint8List rgb;

  Uint8List toRgba() {
    final rgba = Uint8List(width * height * 4);
    for (var i = 0, j = 0; i < rgb.length; i += 3, j += 4) {
      rgba[j] = rgb[i];
      rgba[j + 1] = rgb[i + 1];
      rgba[j + 2] = rgb[i + 2];
      rgba[j + 3] = 255;
    }
    return rgba;
  }

  img.Image toImage() => img.Image.fromBytes(
    width: width,
    height: height,
    bytes: rgb.buffer,
    bytesOffset: rgb.offsetInBytes,
    numChannels: 3,
  );

  Uint8List luma() {
    final out = Uint8List(width * height);
    for (var i = 0, j = 0; i < out.length; i++, j += 3) {
      out[i] = (rgb[j] * 77 + rgb[j + 1] * 150 + rgb[j + 2] * 29) >> 8;
    }
    return out;
  }
}

/// A small copy for finding things on the page.
class SmallCopy {
  SmallCopy._(this.width, this.height, this.scale, this.rgb);

  factory SmallCopy(PageImage page) {
    final scale = math.max(1, (page.width / 400).round());
    final w = page.width ~/ scale, h = page.height ~/ scale;
    final rgb = Uint8List(w * h * 3);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        for (var c = 0; c < 3; c++) {
          var sum = 0;
          for (var dy = 0; dy < scale; dy++) {
            var i = ((y * scale + dy) * page.width + x * scale) * 3 + c;
            for (var dx = 0; dx < scale; dx++, i += 3) {
              sum += page.rgb[i];
            }
          }
          rgb[(y * w + x) * 3 + c] = sum ~/ (scale * scale);
        }
      }
    }
    return SmallCopy._(w, h, scale, rgb);
  }

  final int width;
  final int height;

  /// Page pixels per small pixel.
  final int scale;
  final Uint8List rgb;

  late final Uint8List luma = PageImage(width, height, rgb).luma();
}

/// The mean of the square around every pixel.
Uint8List boxMean(Uint8List source, int w, int h, int radius) {
  final sums = Uint32List((w + 1) * (h + 1));
  for (var y = 0; y < h; y++) {
    var row = 0;
    for (var x = 0; x < w; x++) {
      row += source[y * w + x];
      sums[(y + 1) * (w + 1) + x + 1] = sums[y * (w + 1) + x + 1] + row;
    }
  }
  final out = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    final top = math.max(0, y - radius), bottom = math.min(h, y + radius + 1);
    for (var x = 0; x < w; x++) {
      final left = math.max(0, x - radius);
      final right = math.min(w, x + radius + 1);
      final sum =
          sums[bottom * (w + 1) + right] -
          sums[top * (w + 1) + right] -
          sums[bottom * (w + 1) + left] +
          sums[top * (w + 1) + left];
      out[y * w + x] = sum ~/ ((bottom - top) * (right - left));
    }
  }
  return out;
}
