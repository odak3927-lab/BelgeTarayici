import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Makes a scanned page look like a clean sheet: white paper, no neighbouring
/// page or table at the sides, no edge shadows, and level text lines.
/// Returns null when the page needs none of that, or is not a paper page.
Uint8List? fixPage(Uint8List jpeg) {
  final decoded = img.decodeJpg(jpeg);
  if (decoded == null) return null;
  var page = _Page.fromImage(decoded);
  final paper = _paperColor(page);
  if (paper == null) return null;

  var changed = _whiten(page, paper);
  changed = _cleanEdges(page) || changed;
  final cropped = _cropNeighbours(page);
  if (cropped != null) {
    page = cropped;
    changed = true;
  }
  changed = _clearBorderObjects(page) || changed;
  final bend = findBend(page.luma(), page.width, page.height);
  if (bend != null) {
    page = _straighten(page, bend);
    changed = true;
  }
  return changed ? img.encodeJpg(page.toImage(), quality: 90) : null;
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

/// A small copy for finding things on the page.
class _Small {
  _Small._(this.width, this.height, this.scale, this.rgb);

  factory _Small(_Page page) {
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
    return _Small._(w, h, scale, rgb);
  }

  final int width;
  final int height;

  /// Page pixels per small pixel.
  final int scale;
  final Uint8List rgb;

  late final Uint8List luma = _Page(width, height, rgb).luma();
}

// ---------------------------------------------------------------------------
// Paper

/// The colour of the paper, or null when this is not a paper page.
///
/// A document has a light, colourless margin all around. A photo or a
/// full-colour cover does not, and stays exactly as it was scanned.
List<int>? _paperColor(_Page page) {
  final small = _Small(page);
  final w = small.width, h = small.height;
  final outer = (w * .03).round(), inner = (w * .09).round();
  final channels = [for (var c = 0; c < 3; c++) <int>[]];
  var margin = 0, light = 0, lightMargin = 0;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final i = y * w + x;
      final r = small.rgb[i * 3];
      final g = small.rgb[i * 3 + 1];
      final b = small.rgb[i * 3 + 2];
      final spread = math.max(r, math.max(g, b)) - math.min(r, math.min(g, b));
      final isLight = small.luma[i] > 160 && spread < 40;
      if (isLight) light++;
      final edge = math.min(math.min(x, w - 1 - x), math.min(y, h - 1 - y));
      if (edge < outer || edge >= inner) continue;
      margin++;
      if (!isLight) continue;
      lightMargin++;
      channels[0].add(r);
      channels[1].add(g);
      channels[2].add(b);
    }
  }
  if (lightMargin < margin * .85 || light < w * h * .55) return null;
  return [for (final values in channels) (values..sort())[values.length ~/ 2]];
}

/// Turns grey or tinted paper white, in place, also where light falls off.
/// Colours and writing keep their contrast to the paper.
bool _whiten(_Page page, List<int> paper) {
  if (paper.reduce(math.min) >= 243) return false;
  final small = _Small(page);
  const cell = 16;
  final cols = (small.width / cell).ceil(), rows = (small.height / cell).ceil();
  // How bright the paper is in each cell, compared with the whole page.
  var level = List<double?>.filled(cols * rows, null);
  for (var row = 0; row < rows; row++) {
    for (var col = 0; col < cols; col++) {
      final values = <double>[];
      for (
        var y = row * cell;
        y < math.min(small.height, (row + 1) * cell);
        y++
      ) {
        for (
          var x = col * cell;
          x < math.min(small.width, (col + 1) * cell);
          x++
        ) {
          final i = (y * small.width + x) * 3;
          final parts = [
            for (var c = 0; c < 3; c++) small.rgb[i + c] / paper[c],
          ];
          final low = parts.reduce(math.min), high = parts.reduce(math.max);
          // Printed colours and dark areas say nothing about the paper.
          if (low > .6 && high - low < .07) values.add(low);
        }
      }
      if (values.length < cell * cell * .35) continue;
      values.sort();
      level[row * cols + col] = values[(values.length * .8).floor()];
    }
  }
  if (level.every((value) => value == null)) return false;
  // Cells without paper take the level of the paper around them.
  while (level.contains(null)) {
    level = _around(level, cols, rows, onlyMissing: true);
  }
  level = _around(level, cols, rows, onlyMissing: false);

  final w = page.width;
  final step = cell * small.scale;
  for (var y = 0; y < page.height; y++) {
    final v = (y / step - .5).clamp(0.0, rows - 1.0);
    final top = v.floor(), bottom = math.min(top + 1, rows - 1);
    for (var x = 0; x < w; x++) {
      final u = (x / step - .5).clamp(0.0, cols - 1.0);
      final left = u.floor(), right = math.min(left + 1, cols - 1);
      final a = level[top * cols + left]!, b = level[top * cols + right]!;
      final c = level[bottom * cols + left]!, d = level[bottom * cols + right]!;
      final upper = a + (b - a) * (u - left), lower = c + (d - c) * (u - left);
      final here = math.max(.6, upper + (lower - upper) * (v - top));
      final i = (y * w + x) * 3;
      for (var c = 0; c < 3; c++) {
        final value = page.rgb[i + c] * 255 / (paper[c] * here * .985);
        page.rgb[i + c] = value >= 255 ? 255 : value.round();
      }
    }
  }
  return true;
}

List<double?> _around(
  List<double?> values,
  int cols,
  int rows, {
  required bool onlyMissing,
}) => [
  for (var row = 0; row < rows; row++)
    for (var col = 0; col < cols; col++)
      if (onlyMissing && values[row * cols + col] != null)
        values[row * cols + col]
      else
        () {
          var sum = 0.0;
          var count = 0;
          for (var y = row - 1; y <= row + 1; y++) {
            for (var x = col - 1; x <= col + 1; x++) {
              if (y < 0 || y >= rows || x < 0 || x >= cols) continue;
              final value = values[y * cols + x];
              if (value == null) continue;
              sum += value;
              count++;
            }
          }
          return count == 0 ? null : sum / count;
        }(),
];

// ---------------------------------------------------------------------------
// What lies outside the page

/// Whitens the table, folded corners and other grey patches that come in from
/// the border, in place. A patch must run along the border and stay near it, so
/// writing and lines that run into the page are kept.
bool _clearBorderObjects(_Page page) {
  final small = _Small(page);
  final w = small.width, h = small.height;
  final soft = _boxMean(small.luma, w, h, 1);
  final reach = (w * .14).round();
  final near = (w * .012).ceil();
  final seen = Uint8List(w * h);
  final clear = Uint8List(w * h);
  var found = false;
  for (var start = 0; start < seen.length; start++) {
    final sx = start % w, sy = start ~/ w;
    final edge = math.min(math.min(sx, w - 1 - sx), math.min(sy, h - 1 - sy));
    if (edge > near || seen[start] != 0 || soft[start] >= 243) continue;
    final patch = [start];
    seen[start] = 1;
    var left = sx, right = sx, top = sy, bottom = sy;
    for (var n = 0; n < patch.length; n++) {
      final x = patch[n] % w, y = patch[n] ~/ w;
      left = math.min(left, x);
      right = math.max(right, x);
      top = math.min(top, y);
      bottom = math.max(bottom, y);
      for (var ny = math.max(0, y - 1); ny <= math.min(h - 1, y + 1); ny++) {
        for (var nx = math.max(0, x - 1); nx <= math.min(w - 1, x + 1); nx++) {
          final i = ny * w + nx;
          if (seen[i] != 0 || soft[i] >= 243) continue;
          seen[i] = 1;
          patch.add(i);
        }
      }
    }
    // Measured along the border, so that a word that ends at the border of a
    // tightly cropped page is not taken for the table.
    final atSide =
        (right < reach || left >= w - reach) && bottom - top >= w * .06;
    final atEnd =
        (bottom < reach || top >= h - reach) && right - left >= w * .15;
    if (!atSide && !atEnd) continue;
    found = true;
    for (final i in patch) {
      clear[i] = 255;
    }
  }
  found = _findPaperEdge(soft, w, h, clear) || found;
  if (!found) return false;
  final spread = _boxMean(clear, w, h, 1);
  for (var y = 0; y < h * small.scale; y++) {
    for (var x = 0; x < w * small.scale; x++) {
      if (spread[y ~/ small.scale * w + x ~/ small.scale] == 0) continue;
      page.rgb.fillRange(
        (y * page.width + x) * 3,
        (y * page.width + x) * 3 + 3,
        255,
      );
    }
  }
  return true;
}

/// Marks the thin line that the edge of the paper leaves at the top or bottom.
///
/// It bends with the page, so it can be further inside than other things at the
/// border. A printed line is kept when anything stands between it and the
/// border, such as a page number.
bool _findPaperEdge(Uint8List soft, int w, int h, Uint8List clear) {
  final deep = (h * .035).round();
  // Thinner than the smallest print, which may stand here on a tight crop.
  final thick = math.max(3, (w * .008).round());
  var found = false;
  for (final fromTop in [true, false]) {
    int at(int x, int d) => (fromTop ? d : h - 1 - d) * w + x;
    // For each column the first dark pixel as seen from the border.
    final line = <int, int>{};
    for (var x = 0; x < w; x++) {
      for (var d = 0; d < deep; d++) {
        if (soft[at(x, d)] >= 243) continue;
        var end = d;
        while (end < deep + thick && soft[at(x, end)] < 243) {
          end++;
        }
        // Letters that the crop cut through touch the border.
        if (d > 1 && end - d <= thick) line[x] = d;
        break;
      }
    }
    // The longest run that stays almost level from one column to the next.
    var from = -1, last = -1, dark = 0, bestFrom = 0, bestLast = -1;
    for (final x in line.keys) {
      if (from < 0 ||
          x - last > w * .1 ||
          (line[x]! - line[last]!).abs() > 1 + (x - last) ~/ 10) {
        from = x;
        dark = 0;
      }
      dark++;
      last = x;
      // Faded in places, but still a line rather than a few specks.
      if (last - from > bestLast - bestFrom && dark > (last - from) * .5) {
        bestFrom = from;
        bestLast = last;
      }
    }
    if (bestLast - bestFrom < w * .25) continue;
    found = true;
    var level = line[bestFrom]!;
    for (var x = bestFrom; x <= bestLast; x++) {
      final d = line[x];
      if (d == null) {
        // Too thin to be seen here in the small copy.
        clear[at(x, level)] = 255;
        continue;
      }
      level = d;
      for (var i = d; soft[at(x, i)] < 243 && i < d + thick; i++) {
        clear[at(x, i)] = 255;
      }
    }
  }
  return found;
}

/// Where to cut one side: distances from that side at top and bottom.
typedef _Cut = ({double top, double bottom});

/// Cuts off a strip of the neighbouring page on the left or right.
_Page? _cropNeighbours(_Page page) {
  final small = _Small(page);
  final left = _findCut(small, fromRight: false);
  final right = _findCut(small, fromRight: true);
  if (left == null && right == null) return null;

  final w = page.width, h = page.height;
  double at(_Cut? cut, int y) => cut == null
      ? 0
      : (cut.top + (cut.bottom - cut.top) * y / h) * small.scale;
  int smallest(_Cut? cut) =>
      cut == null ? 0 : (math.min(cut.top, cut.bottom) * small.scale).round();
  final from = smallest(left), to = w - smallest(right);
  final out = Uint8List((to - from) * h * 3)
    ..fillRange(0, (to - from) * h * 3, 255);
  for (var y = 0; y < h; y++) {
    final first = math.max(from, at(left, y).round());
    final last = math.min(to, w - at(right, y).round());
    if (first >= last) continue;
    final target = (y * (to - from) + first - from) * 3;
    out.setRange(
      target,
      target + (last - first) * 3,
      page.rgb,
      (y * w + first) * 3,
    );
  }
  return _Page(to - from, h, out);
}

_Cut? _findCut(_Small small, {required bool fromRight}) {
  final w = small.width, h = small.height;
  int luma(int inward, int y) =>
      small.luma[y * w + (fromRight ? w - 1 - inward : inward)];
  bool ink(int inward, int y) => luma(inward, y) < 232;

  // Rows, in groups, where something is cut off by the side of the picture.
  final touching = [
    for (var y = 0; y < h; y++)
      if (ink(0, y) || ink(1, y) || ink(2, y) || ink(3, y)) y,
  ];
  var groups = touching.isEmpty ? 0 : 1;
  for (var i = 1; i < touching.length; i++) {
    if (touching[i] - touching[i - 1] > 3) groups++;
  }
  final cutOff = groups >= 2 && touching.last - touching.first > h * .15
      ? groups
      : 0;

  // The fold or page edge: one long, almost upright line.
  final reach = (w * .2).round();
  final firstRow = (h * .04).round(), lastRow = (h * .96).round();
  var bestScore = 0.0;
  _Cut? line;
  for (var top = 4; top < reach; top++) {
    for (
      var bottom = math.max(4, top - 30);
      bottom < math.min(reach, top + 31);
      bottom++
    ) {
      for (final sign in const [1, -1]) {
        var sum = 0.0;
        var hits = 0, dark = 0;
        for (var y = firstRow; y < lastRow; y += 2) {
          final x = (top + (bottom - top) * y / h).round();
          final step = sign * (luma(x + 2, y) - luma(x - 2, y));
          sum += step.clamp(-12, 12);
          if (step > 0) hits++;
          if (luma(x, y) < 210 || luma(x + 1, y) < 210) dark++;
        }
        final rows = (lastRow - firstRow + 1) ~/ 2;
        final score = sum / rows;
        // Dark here and there means that the line runs through writing, or
        // along the straight edge of a text column. Never cut there.
        if (dark > rows * .01 && dark < rows * .6) continue;
        if (score > bestScore && score > 3 && hits > rows * .85) {
          bestScore = score;
          line = (top: top + 1.0, bottom: bottom + 1.0);
        }
      }
    }
  }
  if (line != null) {
    // Something whole outside the line is a note in the margin: keep it all.
    var outside = 0;
    for (var y = firstRow; y < lastRow; y++) {
      final x = line.top + (line.bottom - line.top) * y / h - 7;
      for (var inward = 4; inward < x; inward++) {
        if (luma(inward, y) < 225) outside++;
      }
    }
    if (outside < 12 || cutOff > 0) return line;
  }

  // No visible fold, but cut-off lines beyond an empty strip.
  if (cutOff < 3) return null;
  final filled = <bool>[
    for (var x = 0; x < w * .5; x++)
      () {
        var rows = 0;
        for (var y = firstRow; y < lastRow; y++) {
          if (ink(x, y)) rows++;
        }
        return rows > h * .015;
      }(),
  ];
  var gapStart = -1;
  for (var x = 0; x < filled.length && x < w * .42; x++) {
    if (filled[x]) {
      final wide = gapStart >= 0 && x - gapStart >= w * .05;
      if (wide && gapStart > w * .02 && gapStart < w * .3) {
        final middle = (gapStart + x) / 2;
        return (top: middle, bottom: middle);
      }
      gapStart = -1;
    } else if (gapStart < 0) {
      gapStart = x;
    }
  }
  return null;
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
