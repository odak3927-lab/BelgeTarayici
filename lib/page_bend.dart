import 'dart:math' as math;
import 'dart:typed_data';

import 'page_image.dart';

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
///
/// Pictures are left out as well as they can be told from writing: they have
/// much more ink.
_Ink _inkPoints(
  Uint8List luma,
  int width,
  int height, {
  double edge = .05,
  int most = 25000,
  bool writingOnly = false,
}) {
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
  final marks = Uint8List(w * h);
  for (var i = 0; i < marks.length; i++) {
    if (small[i] < around[i] - 30 || small[i] < 90) marks[i] = 255;
  }
  final dense = boxMean(marks, w, h, 14);
  final xs = <double>[], ys = <double>[];
  final edgeX = (w * edge).round(), edgeY = (h * .02).round();
  for (var y = edgeY; y < h - edgeY; y++) {
    for (var x = edgeX; x < w - edgeX; x++) {
      final i = y * w + x;
      if (writingOnly && dense[i] > 115) continue;
      if (small[i] < around[i] - 30) {
        xs.add(2 * (x + .5) / w - 1);
        ys.add((y + .5) / h);
      }
    }
  }
  // Enough points for a sure answer, few enough to be quick on a phone.
  final skip = (xs.length / most).ceil().clamp(1, 1 << 30);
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

/// What is left of the bend of the lines when [PageBend] has been taken out.
///
/// The paper next to the fold of a thick book turns down so steeply that no
/// simple curve fits. So the lines are followed from strip to strip, starting
/// where the page is flat.
class PageCurl {
  const PageCurl(this.strips);

  /// For strips of equal width from left to right, how far the lines are off at
  /// the top, in the middle and at the bottom, in parts of the page width.
  final List<(double, double, double)> strips;

  double offset(double x, double y) {
    // Next to the fold the lines go on as steeply as they arrive there.
    final at = (x + 1) / 2 * strips.length - .5;
    final low = at.floor().clamp(0, strips.length - 2), high = low + 1;
    double strip(int i) => _curve(strips[i], y);
    return strip(low) + (strip(high) - strip(low)) * (at - low);
  }

  static double _curve((double, double, double) at, double y) {
    final (top, middle, bottom) = at;
    return top * (1 - y) * (1 - 2 * y) +
        middle * 4 * y * (1 - y) +
        bottom * y * (2 * y - 1);
  }
}

/// Follows the lines of a page that [bend] makes level in the middle.
PageCurl? findCurl(Uint8List luma, int width, int height, PageBend bend) {
  final ink = _inkPoints(
    luma,
    width,
    height,
    edge: .015,
    most: 60000,
    writingOnly: true,
  );
  if (ink.x.length < 2000) return null;
  const count = 72;
  const rowsPerWidth = 1000.0;
  final aspect = height / width;
  final scale = aspect * rowsPerWidth;
  const margin = 60;
  final length = scale.ceil() + 2 * margin;

  // The ink of every strip, with the bend already taken out.
  final rows = [for (var i = 0; i < count; i++) <double>[]];
  for (var i = 0; i < ink.x.length; i++) {
    final x = ink.x[i], y = ink.y[i];
    final first = y - bend.offset(x, y) / aspect;
    final flat = y - bend.offset(x, first) / aspect;
    if (flat < 0 || flat > 1) continue;
    rows[((x + 1) / 2 * count).floor().clamp(0, count - 1)].add(flat);
  }

  // What the lines followed so far look like: high where there is ink.
  var contrast = 0.0;
  Float64List pattern(Float64List sums) {
    final soft = Float64List(length), out = Float64List(length);
    for (var i = 2; i < length - 2; i++) {
      soft[i] =
          (sums[i - 2] +
              2 * sums[i - 1] +
              3 * sums[i] +
              2 * sums[i + 1] +
              sums[i + 2]) /
          9;
    }
    var total = 0.0;
    const around = 14;
    for (var i = around; i < length - around; i++) {
      var near = 0.0;
      for (var j = i - around; j <= i + around; j++) {
        near += soft[j];
      }
      out[i] = soft[i] - near / (2 * around + 1);
      total += out[i] * out[i];
    }
    contrast = total;
    final size = math.sqrt(total / length);
    if (size > 0) {
      for (var i = 0; i < length; i++) {
        // A few long underlines must not outweigh the writing.
        out[i] = (out[i] / size).clamp(-2.0, 2.0);
      }
    }
    return out;
  }

  void add(Float64List sums, List<double> strip, (double, double, double) at) {
    for (final y in strip) {
      final row = y * scale - PageCurl._curve(at, y) + margin;
      final low = row.floor();
      if (low < 0 || low + 1 >= length) continue;
      sums[low] += low + 1 - row;
      sums[low + 1] += row - low;
    }
  }

  double fit(
    Float64List lines,
    List<double> strip,
    (double, double, double) at,
  ) {
    var sum = 0.0;
    for (final y in strip) {
      final row = (y * scale - PageCurl._curve(at, y) + margin).round();
      if (row >= 0 && row < length) sum += lines[row];
    }
    return sum / strip.length;
  }

  final found = List.filled(count, (0.0, 0.0, 0.0));
  const flat = (0.0, 0.0, 0.0);
  const middle = count ~/ 2, half = count ~/ 16;
  final start = Float64List(length);
  for (var i = middle - half; i < middle + half; i++) {
    add(start, rows[i], flat);
  }

  for (final way in const [1, -1]) {
    var sums = Float64List.fromList(start);
    var last = flat, step = flat;
    for (
      var i = way > 0 ? middle + half : middle - half - 1;
      i >= 0 && i < count;
      i += way
    ) {
      final expected = (
        last.$1 + step.$1,
        last.$2 + step.$2,
        last.$3 + step.$3,
      );
      final before = i - way;
      final strip = [...rows[i], ...rows[before]];
      var best = expected;
      if (rows[i].length >= 60) {
        final lines = pattern(sums);
        var bestScore = double.negativeInfinity;
        void attempt((double, double, double) at) {
          double off(double a, double b) => (a - b) * (a - b);
          final score =
              fit(lines, strip, at) -
              .006 *
                  (off(at.$1, expected.$1) +
                      off(at.$2, expected.$2) +
                      off(at.$3, expected.$3)) -
              // The bend of a sheet of paper changes evenly from top to bottom.
              .004 * off(at.$2, (at.$1 + at.$3) / 2);
          if (score > bestScore) {
            bestScore = score;
            best = at;
          }
        }

        for (final size in const [2.0, .7]) {
          final (top, centre, bottom) = best;
          final reach = size == 2 ? 3 : 2;
          for (var a = -reach; a <= reach; a++) {
            for (var c = -reach; c <= reach; c++) {
              for (var b = -1; b <= 1; b++) {
                attempt((
                  top + a * size,
                  centre + ((a + c) / 2 + b) * size,
                  bottom + c * size,
                ));
              }
            }
          }
        }
        for (var n = 0; n < length; n++) {
          sums[n] *= .88;
        }
        add(sums, rows[i], best);
      }
      step = (
        (step.$1 + best.$1 - last.$1) / 2,
        (step.$2 + best.$2 - last.$2) / 2,
        (step.$3 + best.$3 - last.$3) / 2,
      );
      if (rows[i].length < 60) {
        step = (step.$1 * .8, step.$2 * .8, step.$3 * .8);
      }
      found[i] = last = best;
    }
  }

  // Followed from one strip to the next, small errors add up. Now that all
  // lines are known, every strip is compared with all others.
  for (final size in const [1.5, 1.5, 1.0, .5, .5]) {
    final sums = Float64List(length);
    for (var i = 0; i < count; i++) {
      add(sums, rows[i], found[i]);
    }
    final lines = pattern(sums);
    final now = [...found];
    for (var i = 0; i < count; i++) {
      final before = now[math.max(0, i - 1)];
      final after = now[math.min(count - 1, i + 1)];
      final strip = rows[i].length >= 120
          ? rows[i]
          : [
              if (i > 0) ...rows[i - 1],
              ...rows[i],
              if (i + 1 < count) ...rows[i + 1],
            ];
      if (strip.length < 120) continue;
      final (top, centre, bottom) = now[i];
      var bestScore = double.negativeInfinity;
      for (var a = -2; a <= 2; a++) {
        for (var b = -2; b <= 2; b++) {
          for (var c = -2; c <= 2; c++) {
            final at = (top + a * size, centre + b * size, bottom + c * size);
            double off(double value, double a, double b) {
              final away = value - (a + b) / 2;
              return away * away;
            }

            final score =
                fit(lines, strip, at) -
                .01 *
                    (off(at.$1, before.$1, after.$1) +
                        off(at.$2, before.$2, after.$2) +
                        off(at.$3, before.$3, after.$3)) -
                .002 * off(at.$2, at.$1, at.$3);
            if (score > bestScore) {
              bestScore = score;
              found[i] = at;
            }
          }
        }
      }
    }
  }

  // Lines that are level already hardly get any clearer.
  double clearness(List<(double, double, double)> strips) {
    final sums = Float64List(length);
    for (var i = 0; i < count; i++) {
      add(sums, rows[i], strips[i]);
    }
    pattern(sums);
    return contrast;
  }

  if (clearness(found) < clearness(List.filled(count, flat)) * 1.04) {
    return null;
  }
  final smooth = [
    for (var i = 0; i < count; i++)
      () {
        final b = found[i];
        final inside = i > 0 && i + 1 < count;
        final a = inside ? found[i - 1] : b, c = inside ? found[i + 1] : b;
        double mix(double a, double b, double c) =>
            (a + 2 * b + c) / 4 / rowsPerWidth;
        return (
          mix(a.$1, b.$1, c.$1),
          mix(a.$2, b.$2, c.$2),
          mix(a.$3, b.$3, c.$3),
        );
      }(),
  ];
  return PageCurl(smooth);
}

/// Makes the lines of a page level, and gives letters that are squeezed next to
/// the fold of a book their width back. Returns null when the page is straight.
PageImage? straighten(PageImage page) {
  final w = page.width, h = page.height;
  final luma = page.luma();
  final bend = findBend(luma, w, h);
  final curl = findCurl(
    luma,
    w,
    h,
    bend ?? const PageBend([0, 0, 0, 0, 0, 0, 0]),
  );
  double offset(double x, double y) =>
      (bend?.offset(x, y) ?? 0) + (curl?.offset(x, y) ?? 0);
  var largest = 0.0;
  for (var i = 0; i <= 40; i++) {
    for (final y in const [0.0, .25, .5, .75, 1.0]) {
      largest = math.max(largest, offset(i / 20 - 1, y).abs());
    }
  }
  if (largest < .003) return null;

  final columns = _columns(w, h, offset);
  // Extra white rows, so that nothing is cut off at the top or bottom.
  final extra = (largest * w).ceil();
  final outWidth = columns.length, outHeight = h + 2 * extra;
  final out = Uint8List(outWidth * outHeight * 3)
    ..fillRange(0, outWidth * outHeight * 3, 255);
  // The offset is nearly the same for neighbouring rows.
  const block = 16;
  final above = Float64List(outWidth), below = Float64List(outWidth);
  void measure(Float64List to, int row) {
    final y = ((row - extra) / h).clamp(0.0, 1.0);
    for (var x = 0; x < outWidth; x++) {
      to[x] = offset(2 * (columns[x] + .5) / w - 1, y) * w;
    }
  }

  measure(below, 0);
  for (var row = 0; row < outHeight; row++) {
    if (row % block == 0) {
      above.setAll(0, below);
      measure(below, row + block);
    }
    final part = row % block / block;
    for (var x = 0; x < outWidth; x++) {
      final fromY = row - extra + above[x] + (below[x] - above[x]) * part;
      final low = fromY.floor();
      if (low < 0 || low + 1 >= h) continue;
      final left = columns[x].floor(), right = math.min(left + 1, w - 1);
      final down = fromY - low, across = columns[x] - left;
      final a = (low * w + left) * 3, b = (low * w + right) * 3;
      final o = (row * outWidth + x) * 3, next = w * 3;
      for (var c = 0; c < 3; c++) {
        final top = page.rgb[a + c] * (1 - across) + page.rgb[b + c] * across;
        final bottom =
            page.rgb[a + next + c] * (1 - across) +
            page.rgb[b + next + c] * across;
        out[o + c] = (top * (1 - down) + bottom * down).round();
      }
    }
  }
  return PageImage(outWidth, outHeight, out);
}

/// Which column of the page belongs in each column of the straight page.
///
/// Paper that turns away from the camera looks narrower. How steep it is
/// follows from the lines: further away, top and bottom move together.
Float64List _columns(int w, int h, double Function(double, double) offset) {
  const count = 72, reach = 2;
  double depth(int i) {
    final x = (2 * (i + .5) / count - 1).clamp(-1.0, 1.0);
    return offset(x, 1) - offset(x, 0);
  }

  final steep = [
    for (var i = 0; i < count; i++)
      (depth(math.min(count - 1, i + reach)) - depth(math.max(0, i - reach))) *
          count /
          (math.min(count - 1, i + reach) - math.max(0, i - reach)),
  ];
  // A photo taken at an angle makes the whole page a little steep.
  final usual = ([...steep]..sort())[count ~/ 2];
  // Phones are held about 1.2 page heights above the page.
  const distance = 1.2;
  double width(int i) {
    final x = (i + .5) / count - .5;
    // How fast the paper sinks on the way from the middle to the side. The
    // camera looks from the middle, so it sees sinking paper even narrower.
    final sinks = (usual - steep[i]) * x.sign * distance;
    final seen = 1 - sinks * x.abs() * w / (distance * h);
    return (math.sqrt(1 + sinks * sinks) / math.max(.3, seen)).clamp(1.0, 2.2);
  }

  final wider = [for (var i = 0; i < count; i++) width(i)];
  if (wider.every((value) => value < 1.05)) {
    return Float64List.fromList([for (var x = 0; x < w; x++) x.toDouble()]);
  }
  final columns = <double>[];
  for (var x = 0.0; x <= w - 1;) {
    columns.add(x);
    final at = ((x + .5) / w * count - .5).clamp(0.0, count - 1.0);
    final low = at.floor(), high = math.min(low + 1, count - 1);
    x += 1 / (wider[low] + (wider[high] - wider[low]) * (at - low));
  }
  return Float64List.fromList(columns);
}
