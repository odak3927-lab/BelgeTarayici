import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Straightens the text lines of a scanned page and cleans shadows at its
/// edges. Returns null when the page needs neither.
Uint8List? fixPage(Uint8List jpeg) {
  final decoded = img.decodeJpg(jpeg);
  if (decoded == null) return null;
  var page = _Page.fromImage(decoded);
  if (!_isPaper(page.luma())) return null;

  final cleaned = _cleanEdges(page);
  final bend = findBend(page.luma(), page.width, page.height);
  if (bend != null) page = _straighten(page, bend);
  if (bend == null && !cleaned) return null;
  return img.encodeJpg(page.toImage(), quality: 90);
}

/// Whether most of the page is white or nearly white. Photos and full-colour
/// covers are left exactly as they were scanned.
bool _isPaper(Uint8List luma) {
  var light = 0;
  for (final value in luma) {
    if (value >= 215) light++;
  }
  return light > luma.length * .6;
}

/// 8-bit RGB pixels.
class _Page {
  _Page(this.width, this.height, this.rgb);

  factory _Page.fromImage(img.Image image) => _Page(
    image.width,
    image.height,
    image
        .convert(format: img.Format.uint8, numChannels: 3)
        .getBytes(order: img.ChannelOrder.rgb),
  );

  final int width;
  final int height;
  final Uint8List rgb;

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

// ---------------------------------------------------------------------------
// Straightening

/// How far text lines are displaced vertically across the page.
///
/// Coordinates are relative to the page: x runs from -1 (left) to 1 (right),
/// y from 0 (top) to 1 (bottom). Offsets are fractions of the page width.
/// A page curling towards a book's spine bends more at one end, so tilt and
/// curve may differ between top and bottom.
class PageBend {
  const PageBend(this.values);

  /// Tilt at top and bottom, then curve at top and bottom, then S-curve.
  final List<double> values;

  double offset(double x, double y) {
    final tilt = values[0] + (values[1] - values[0]) * y;
    final curve = values[2] + (values[3] - values[2]) * y;
    return x * (tilt + x * (curve + x * values[4]));
  }

  double get largest {
    var result = 0.0;
    for (final y in const [0.0, 0.5, 1.0]) {
      for (var i = -10; i <= 10; i++) {
        result = math.max(result, offset(i / 10, y).abs());
      }
    }
    return result;
  }
}

/// Finds the bend that makes text lines horizontal, or null when the page is
/// already straight or has no clear lines (a photo, a blank page).
///
/// Straight lines pile their ink up in few pixel rows, with clean gaps in
/// between. So the best bend is the one with the most uneven row totals.
PageBend? findBend(Uint8List luma, int width, int height) {
  final ink = _inkPoints(luma, width, height);
  if (ink.x.length < 400) return null;

  // Rows are measured in 1/600 of the page width.
  const rowsPerWidth = 600.0;
  final aspect = height / width;
  final margin = (rowsPerWidth * 0.3).ceil();
  final rows = Float64List((rowsPerWidth * aspect).ceil() + 2 * margin + 2);

  double score(List<double> values) {
    final bend = PageBend(values);
    rows.fillRange(0, rows.length, 0);
    for (var i = 0; i < ink.x.length; i++) {
      final y = ink.y[i];
      final first = y - bend.offset(ink.x[i], y) / aspect;
      final flat = y - bend.offset(ink.x[i], first) / aspect;
      final row = flat * aspect * rowsPerWidth + margin;
      final low = row.floor();
      if (low < 0 || low + 1 >= rows.length) continue;
      rows[low] += low + 1 - row;
      rows[low + 1] += row - low;
    }
    var sum = 0.0;
    for (final value in rows) {
      sum += value * value;
    }
    return sum;
  }

  // A plain tilt first (up to about 9 degrees), then the finer shape.
  final flatScore = score(const [0, 0, 0, 0, 0]);
  var best = <double>[0, 0, 0, 0, 0];
  var bestScore = flatScore;
  void attempt(List<double> values) {
    final value = score(values);
    if (value > bestScore) {
      bestScore = value;
      best = values;
    }
  }

  for (var top = -20; top <= 20; top++) {
    for (var bottom = top - 8; bottom <= top + 8; bottom++) {
      if (bottom.abs() <= 20) attempt([top * .004, bottom * .004, 0, 0, 0]);
    }
  }
  const limits = [.09, .09, .04, .04, .04];
  for (final step in const [.004, .002, .001, .0005]) {
    for (var round = 0; round < 12; round++) {
      final before = bestScore;
      for (var i = 0; i < best.length; i++) {
        for (final delta in [-step, step]) {
          final value = best[i] + delta;
          if (value.abs() <= limits[i]) attempt([...best]..[i] = value);
        }
      }
      if (bestScore == before) break;
    }
  }

  final bend = PageBend(best);
  if (bestScore < flatScore * 1.15 || bend.largest < .003) return null;
  return bend;
}

typedef _Ink = ({Float64List x, Float64List y});

/// Dark strokes on lighter paper, away from the page's edges.
_Ink _inkPoints(Uint8List luma, int width, int height) {
  final scale = math.max(1, (width / 700).round());
  final w = width ~/ scale, h = height ~/ scale;
  final small = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      var sum = 0;
      for (var dy = 0; dy < scale; dy++) {
        for (var dx = 0; dx < scale; dx++) {
          sum += luma[(y * scale + dy) * width + x * scale + dx];
        }
      }
      small[y * w + x] = sum ~/ (scale * scale);
    }
  }

  final around = _boxMean(small, w, h, 12);
  final xs = <double>[], ys = <double>[];
  final edgeX = (w * .05).round(), edgeY = (h * .02).round();
  for (var y = edgeY; y < h - edgeY; y++) {
    for (var x = edgeX; x < w - edgeX; x++) {
      final i = y * w + x;
      if (small[i] < around[i] - 30) {
        xs.add(2 * (x + .5) / w - 1);
        ys.add((y + .5) / h);
      }
    }
  }
  // Enough points for a sure answer, few enough to be quick on a phone.
  final skip = (xs.length / 25000).ceil().clamp(1, 1 << 30);
  final count = xs.length ~/ skip;
  final random = math.Random(1);
  final outX = Float64List(count), outY = Float64List(count);
  for (var i = 0; i < count; i++) {
    final pick = i * skip + random.nextInt(skip);
    outX[i] = xs[pick];
    outY[i] = ys[pick];
  }
  return (x: outX, y: outY);
}

Uint8List _boxMean(Uint8List source, int w, int h, int radius) {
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

_Page _straighten(_Page page, PageBend bend) {
  final w = page.width, h = page.height;
  // Extra white rows, so that nothing is cut off at the top or bottom.
  final extra = (bend.largest * w).ceil();
  final outHeight = h + 2 * extra;
  final out = Uint8List(w * outHeight * 3)
    ..fillRange(0, w * outHeight * 3, 255);
  for (var row = 0; row < outHeight; row++) {
    final y = (row - extra) / h;
    for (var x = 0; x < w; x++) {
      final from =
          row - extra + bend.offset(2 * (x + .5) / w - 1, y.clamp(0, 1)) * w;
      final low = from.floor();
      if (low < 0 || low + 1 >= h) continue;
      final part = from - low;
      final a = (low * w + x) * 3, b = a + w * 3, o = (row * w + x) * 3;
      for (var c = 0; c < 3; c++) {
        out[o + c] = (page.rgb[a + c] * (1 - part) + page.rgb[b + c] * part)
            .round();
      }
    }
  }
  return _Page(w, outHeight, out);
}

// ---------------------------------------------------------------------------
// Edge shadows

/// Whitens the grey, grainy strip that a book's spine or a page's edge leaves
/// along the left or right side. Changes [page] in place.
///
/// It is careful, because removing writing is worse than leaving a shadow.
/// A strip only counts as shadow when it is grainy (grey mixed with white,
/// unlike a photo or coloured paper), wider than a ruled line, and runs a long
/// way down the page. Dark strokes in it, and what surrounds them, are kept.
bool _cleanEdges(_Page page) {
  final w = page.width, h = page.height;
  final luma = page.luma();
  Uint8List share(bool Function(int value) test, int radius) {
    final marks = Uint8List(w * h);
    for (var i = 0; i < marks.length; i++) {
      if (test(luma[i])) marks[i] = 255;
    }
    return _boxMean(marks, w, h, radius);
  }

  final window = math.max(4, w ~/ 78);
  final grey = share((value) => value < 248, window);
  final white = share((value) => value >= 250, window);
  final soft = _boxMean(luma, w, h, math.max(1, w ~/ 700));

  final band = (w * .12).round();
  final shortest = (h * .08).round();
  final shadow = Uint8List(w * h);
  var found = false;
  for (var x = 0; x < w; x++) {
    if (x == band) x = w - band;
    var start = 0;
    for (var y = 0; y <= h; y++) {
      final i = y * w + x;
      if (y < h && grey[i] > 90 && white[i] > 20) continue;
      if (y - start >= shortest) {
        found = true;
        for (var row = start; row < y; row++) {
          shadow[row * w + x] = 255;
        }
      }
      start = y + 1;
    }
  }
  if (!found) return false;

  final ink = Uint8List(w * h);
  for (var i = 0; i < ink.length; i++) {
    if (luma[i] < 100 || soft[i] < 125) ink[i] = 255;
  }
  final nearInk = _boxMean(ink, w, h, math.max(3, w ~/ 170));
  final strength = _boxMean(shadow, w, h, window ~/ 2);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      if (x == band + window) x = w - band - window;
      final i = y * w + x;
      // More than a stray dark speck means writing.
      if (strength[i] == 0 || nearInk[i] > 5) continue;
      final amount = math.min(1.0, strength[i] / 110);
      for (var c = i * 3; c < i * 3 + 3; c++) {
        page.rgb[c] += ((255 - page.rgb[c]) * amount).round();
      }
    }
  }
  return true;
}
