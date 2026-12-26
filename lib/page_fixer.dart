import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'page_image.dart';
import 'page_light.dart';

/// Makes a scanned page look like a clean sheet: white paper, no neighbouring
/// page or table at the sides, no edge shadows, and level text lines.
/// Returns null when the page needs none of that, or is not a paper page.
Uint8List? fixPage(Uint8List jpeg) {
  final decoded = img.decodeJpg(jpeg);
  if (decoded == null) return null;
  var page = PageImage.fromImage(decoded);
  final paper = PaperLight.find(page);
  if (paper == null) return null;

  // Another scanner's cleanup leaves a grainy strip where a shadow was.
  var changed = paper.isWhite && _cleanEdges(page);
  changed = paper.clean(page) || changed;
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
  final lean = findLean(page.luma(), page.width, page.height);
  if (lean != null) {
    page = _upright(page, lean);
    changed = true;
  }
  return changed ? img.encodeJpg(page.toImage(), quality: 90) : null;
}

// ---------------------------------------------------------------------------
// What lies outside the page

/// Whitens the table, folded corners and other grey patches that come in from
/// the border, in place. A patch must run along the border and stay near it, so
/// writing and lines that run into the page are kept.
bool _clearBorderObjects(PageImage page) {
  final small = SmallCopy(page);
  final w = small.width, h = small.height;
  final soft = boxMean(small.luma, w, h, 1);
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
    var left = sx, right = sx, top = sy, bottom = sy, depth = 0;
    for (var n = 0; n < patch.length; n++) {
      final x = patch[n] % w, y = patch[n] ~/ w;
      left = math.min(left, x);
      right = math.max(right, x);
      top = math.min(top, y);
      bottom = math.max(bottom, y);
      depth = math.max(
        depth,
        math.min(math.min(x, w - 1 - x), math.min(y, h - 1 - y)),
      );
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
    final long = bottom - top >= w * .06 || right - left >= w * .15;
    if (depth >= reach || !long) continue;
    found = true;
    for (final i in patch) {
      clear[i] = 255;
    }
  }
  found = _findPaperEdge(soft, w, h, clear) || found;
  if (!found) return false;
  final spread = boxMean(clear, w, h, 1);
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
PageImage? _cropNeighbours(PageImage page) {
  final small = SmallCopy(page);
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
  return PageImage(to - from, h, out);
}

_Cut? _findCut(SmallCopy small, {required bool fromRight}) {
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

  /// Tilt at top and bottom, then curve at top and bottom, then S-curve, then
  /// the curl next to a book's fold on the left and on the right.
  final List<double> values;

  double offset(double x, double y) {
    final tilt = values[0] + (values[1] - values[0]) * y;
    final curve = values[2] + (values[3] - values[2]) * y;
    final left = math.max(0.0, -x - .4), right = math.max(0.0, x - .4);
    return x * (tilt + x * (curve + x * values[4])) +
        values[5] * left * left +
        values[6] * right * right;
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
  final flatScore = score(const [0, 0, 0, 0, 0, 0, 0]);
  var best = <double>[0, 0, 0, 0, 0, 0, 0];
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
      if (bottom.abs() > 20) continue;
      attempt([top * .004, bottom * .004, 0, 0, 0, 0, 0]);
    }
  }
  const limits = [.09, .09, .04, .04, .04, .12, .12];
  // Curl reaches its full height only at the very side of the page.
  const sizes = [1, 1, 1, 1, 1, 3, 3];
  for (final step in const [.004, .002, .001, .0005]) {
    for (var round = 0; round < 12; round++) {
      final before = bestScore;
      for (var i = 0; i < best.length; i++) {
        for (final delta in [-step * sizes[i], step * sizes[i]]) {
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

  final around = boxMean(small, w, h, 12);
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

PageImage _straighten(PageImage page, PageBend bend) {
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
  return PageImage(w, outHeight, out);
}

/// How the sides of the text lean: pixels to the right for every pixel down.
class PageLean {
  const PageLean(this.from, this.to, this.left, this.right);

  /// Where the text begins and ends, as parts of the page width.
  final double from;
  final double to;
  final double left;
  final double right;

  double at(double x) => left + (right - left) * (x - from) / (to - from);
}

/// Finds out how the margins of the text lean on a page with level lines, or
/// null when they are upright or not clear. A photo taken at an angle leaves
/// them leaning, each to its own side when the camera was tipped up or down.
PageLean? findLean(Uint8List luma, int width, int height) {
  final scale = math.max(1, (width / 1000).round());
  final w = width ~/ scale, h = height ~/ scale;
  bool ink(int x, int y) => luma[y * scale * width + x * scale] < 150;

  // Where each printed line begins and ends.
  final starts = <(double, double)>[], ends = <(double, double)>[];
  final edge = (w * .02).round();
  var top = -1;
  for (var y = 0; y <= h; y++) {
    var count = 0;
    if (y < h) {
      for (var x = edge; x < w - edge; x++) {
        if (ink(x, y)) count++;
      }
    }
    if (count > w * .02) {
      if (top < 0) top = y;
      continue;
    }
    if (top >= 0 && y - top >= w * .006 && y - top <= w * .05) {
      final rows = [for (var row = top; row < y; row++) row];
      final filled = [
        for (var x = edge; x < w - edge; x++)
          if (rows.any((row) => ink(x, row))) x,
      ];
      // Bullets and numbers stand apart from the text; so do margin notes.
      final gap = w * .03;
      var from = 0, to = 0, bestFrom = 0, bestTo = 0;
      for (var i = 1; i <= filled.length; i++) {
        if (i < filled.length && filled[i] - filled[i - 1] <= gap) {
          to = i;
          continue;
        }
        if (filled[to] - filled[from] > filled[bestTo] - filled[bestFrom]) {
          bestFrom = from;
          bestTo = to;
        }
        from = to = i;
      }
      if (filled[bestTo] - filled[bestFrom] > w * .3) {
        final middle = (top + y) / 2;
        starts.add((filled[bestFrom].toDouble(), middle));
        ends.add((filled[bestTo].toDouble(), middle));
      }
    }
    top = -1;
  }
  if (starts.length < 8) return null;
  // Lines at one height only say nothing about the whole page.
  if (starts.last.$2 - starts.first.$2 < h * .35) return null;

  final left = _margin(starts, w), right = _margin(ends, w);
  if (left == null) return null;
  final to = right?.$1 ?? w * .95;
  if (to - left.$1 < w * .3) return null;
  final leanRight = right?.$2 ?? left.$2;
  if (left.$2.abs() < .004 && leanRight.abs() < .004) return null;
  return PageLean(left.$1 / w, to / w, left.$2, leanRight);
}

/// The straight line that most of [points] are on: its place in the middle of
/// the page and its lean. Indented lines may stand beside it.
(double, double)? _margin(List<(double, double)> points, int w) {
  final middle = (points.first.$2 + points.last.$2) / 2;
  var best = 0.0, place = 0.0, lean = 0.0;
  var most = 0;
  for (var step = -45; step <= 45; step++) {
    final slope = step * .002;
    for (final (x, y) in points) {
      final here = x - slope * (y - middle);
      var score = 0.0;
      var count = 0;
      for (final (otherX, otherY) in points) {
        final off = (otherX - slope * (otherY - middle) - here).abs();
        if (off > w * .005) continue;
        score += 1 - off / (w * .005);
        count++;
      }
      // Of equally good ones, the most upright.
      if (score > best + .01 ||
          (score > best - .01 && slope.abs() < lean.abs())) {
        best = score;
        place = here;
        lean = slope;
        most = count;
      }
    }
  }
  return most >= 7 && most >= points.length * .4 ? (place, lean) : null;
}

/// Sets leaning margins upright.
PageImage _upright(PageImage page, PageLean lean) {
  final w = page.width, h = page.height;
  final middle = h / 2;
  // Extra white at the sides, so that nothing is cut off.
  final extra = (math.max(lean.at(0).abs(), lean.at(1).abs()) * middle).ceil();
  final outWidth = w + 2 * extra;
  final out = Uint8List(outWidth * h * 3)..fillRange(0, outWidth * h * 3, 255);
  for (var y = 0; y < h; y++) {
    final down = y - middle;
    for (var x = 0; x < outWidth; x++) {
      // The place in the photo moves with the lean at that same place.
      final flat = (x - extra) / w;
      final from = x - extra + lean.at(flat + lean.at(flat) * down / w) * down;
      final low = from.floor();
      if (low < 0 || low + 1 >= w) continue;
      final part = from - low;
      final a = (y * w + low) * 3, o = (y * outWidth + x) * 3;
      for (var c = 0; c < 3; c++) {
        out[o + c] = (page.rgb[a + c] * (1 - part) + page.rgb[a + 3 + c] * part)
            .round();
      }
    }
  }
  return PageImage(outWidth, h, out);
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
bool _cleanEdges(PageImage page) {
  final w = page.width, h = page.height;
  final luma = page.luma();
  Uint8List share(bool Function(int value) test, int radius) {
    final marks = Uint8List(w * h);
    for (var i = 0; i < marks.length; i++) {
      if (test(luma[i])) marks[i] = 255;
    }
    return boxMean(marks, w, h, radius);
  }

  final window = math.max(4, w ~/ 78);
  final grey = share((value) => value < 248, window);
  final white = share((value) => value >= 250, window);
  final soft = boxMean(luma, w, h, math.max(1, w ~/ 700));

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
  final nearInk = boxMean(ink, w, h, math.max(3, w ~/ 170));
  final strength = boxMean(shadow, w, h, window ~/ 2);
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
