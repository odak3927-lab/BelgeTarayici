import 'dart:math' as math;
import 'dart:typed_data';

import 'page_image.dart';

/// How the light falls on a photographed sheet of paper, and what on it is a
/// picture instead of writing.
///
/// Paper is followed from one pixel to the next: shade comes and goes slowly,
/// while a picture starts with a jump. So a shadow over the page is evened out
/// and a picture is not mistaken for dark paper.
class PaperLight {
  PaperLight._(this._small, this._level, this._picture);

  /// Whether the paper was white from the start.
  late final bool isWhite = _level.every((channel) {
    var grey = 0;
    for (final value in channel) {
      if (value < 243) grey++;
    }
    return grey < channel.length * .1;
  });

  /// The writing is measured in squares of so many small pixels.
  static const _cell = 20;

  final SmallCopy _small;

  /// What [_strokes] gave for the page that [find] looked at.
  List<double?>? _found;

  /// The colour that blank paper has at every small pixel, 0 to 255.
  final List<Float32List> _level;

  /// 1 where a picture is printed.
  final Uint8List _picture;

  /// Returns null when this is not a sheet of paper. A document has a light,
  /// colourless margin all around. A photo or a full-colour cover does not.
  static PaperLight? find(PageImage page) {
    final small = SmallCopy(page);
    final w = small.width, h = small.height, size = w * h;
    // Without the writing, which is thinner than twice this reach.
    final reach = math.max(3, (w * .011).round());
    final ground = [
      for (var c = 0; c < 3; c++)
        _furthest(
          _furthest(_channel(small.rgb, c), w, h, reach, lightest: true),
          w,
          h,
          reach,
          lightest: false,
        ),
    ];
    final light = Uint8List(size);
    for (var i = 0; i < size; i++) {
      light[i] =
          (ground[0][i] * 77 + ground[1][i] * 150 + ground[2][i] * 29) >> 8;
    }

    // The usual paper: bright, compared with the rest, and without much colour.
    double redness(int i) => ground[0][i] / math.max(1, light[i]);
    double blueness(int i) => ground[2][i] / math.max(1, light[i]);
    final values = <int>[
      for (var i = 0; i < size; i += 3)
        if (light[i] > 60 &&
            (redness(i) - blueness(i)).abs() < .32 &&
            redness(i) < 1.25)
          light[i],
    ]..sort();
    if (values.length < size / 3 * .4) return null;
    final usual = values[(values.length * .7).floor()];
    if (usual < 90) return null;
    final reds = <double>[], blues = <double>[];
    for (var i = 0; i < size; i += 3) {
      if ((light[i] / usual - 1).abs() > .06) continue;
      reds.add(redness(i));
      blues.add(blueness(i));
    }
    final red = (reds..sort())[reds.length ~/ 2];
    final blue = (blues..sort())[blues.length ~/ 2];
    if ((red - blue).abs() > .32) return null;
    bool colourless(int i, double limit) =>
        (redness(i) - red).abs() < limit && (blueness(i) - blue).abs() < limit;

    bool smooth(int a, int b) =>
        (light[a] - light[b]).abs() <
        math.max(3, .045 * math.max(light[a], light[b]));
    final paper = Uint8List(size);
    final queue = <int>[];
    for (var i = 0; i < size; i++) {
      if ((light[i] / usual - 1).abs() < .06 && colourless(i, .025)) {
        paper[i] = 1;
        queue.add(i);
      }
    }
    void follow() {
      while (queue.isNotEmpty) {
        final i = queue.removeLast();
        final x = i % w;
        for (final next in [
          if (x > 0) i - 1,
          if (x < w - 1) i + 1,
          if (i >= w) i - w,
          if (i < size - w) i + w,
        ]) {
          if (paper[next] != 0 ||
              light[next] < usual * .3 ||
              !smooth(i, next) ||
              !colourless(next, .035)) {
            continue;
          }
          paper[next] = 1;
          queue.add(next);
        }
      }
    }

    follow();
    _dropIslands(paper, w, h);
    // How much the ground changes between two places.
    double change(int a, int b) => [
      (light[a] - light[b]).abs() / usual,
      (redness(a) - redness(b)).abs(),
      (blueness(a) - blueness(b)).abs(),
    ].reduce(math.max);
    final picture = _pictures(paper, light, w, h, usual, colourless, change);
    _framed(paper, picture, small.luma, w, h, usual);

    // A picture without a paper margin is no document.
    final outer = (w * .03).round(), inner = (w * .09).round();
    var margin = 0, lightMargin = 0, found = 0;
    for (var i = 0; i < size; i++) {
      final isPaper = paper[i] != 0 && light[i] > usual * .45;
      if (isPaper) found++;
      final x = i % w, y = i ~/ w;
      final edge = math.min(math.min(x, w - 1 - x), math.min(y, h - 1 - y));
      if (edge < outer || edge >= inner) continue;
      margin++;
      if (isPaper) lightMargin++;
    }
    if (lightMargin < margin * .8 || found < size * .4) return null;

    final result = PaperLight._(small, [
      for (final channel in ground)
        _spread(boxMean(channel, w, h, 1), paper, w, h),
    ], picture);
    // Something grey without any writing, or that is mostly dark, is a photo.
    var dim = 0;
    for (var i = 0; i < size; i++) {
      if (paper[i] != 0 && light[i] < usual * .6) dim++;
    }
    if (dim > found * .25) return null;
    final strokes = result._strokes(page);
    if (!result.isWhite) result._found = strokes;
    final written = strokes.where((value) => value != null);
    return result.isWhite || written.length >= 3 ? result : null;
  }

  /// Makes the paper white, in place, and faint print darker. Pictures only get
  /// even light. Returns whether anything had to change.
  bool clean(PageImage page) {
    final w = _small.width, h = _small.height, scale = _small.scale;
    const cell = _cell;
    final cols = (w / cell).ceil(), rows = (h / cell).ceil();
    final dark = _everywhere(_found ?? _strokes(page), cols, rows);
    if (isWhite && dark.every((value) => value < .4)) return false;

    // What becomes black, in parts of the paper's brightness.
    const white = .94, wanted = .16;
    final black = [
      for (final value in dark)
        ((value - wanted * white) / (1 - wanted)).clamp(0.0, .55),
    ];
    final soft = boxMean(
      Uint8List.fromList([for (final value in _picture) value * 255]),
      w,
      h,
      1,
    );
    // Between the small pixels everything changes evenly: first down to the
    // height of a row, then along it.
    final columns = _Mixes(page.width, scale, w);
    final cells = _Mixes(page.width, scale * cell, cols);
    final [reds, greens, blues] = [for (var c = 0; c < 3; c++) Float64List(w)];
    final parts = Float64List(w), blacks = Float64List(cols);
    void at(_Mix row, List<num> from, Float64List to) {
      final length = to.length;
      final top = row.low * length, bottom = row.high * length;
      for (var x = 0; x < length; x++) {
        to[x] = from[top + x] + (from[bottom + x] - from[top + x]) * row.part;
      }
    }

    final rgb = page.rgb;
    for (var y = 0; y < page.height; y++) {
      final row = _Mix(y, scale, h);
      at(row, _level[0], reds);
      at(row, _level[1], greens);
      at(row, _level[2], blues);
      at(row, soft, parts);
      at(_Mix(y, scale * cell, rows), black, blacks);
      var i = y * page.width * 3;
      for (var x = 0; x < page.width; x++, i += 3) {
        final low = columns.low[x], high = columns.high[x];
        final mix = columns.part[x];
        final r = rgb[i] / _paper(reds[low] + (reds[high] - reds[low]) * mix);
        final g =
            rgb[i + 1] /
            _paper(greens[low] + (greens[high] - greens[low]) * mix);
        final b =
            rgb[i + 2] / _paper(blues[low] + (blues[high] - blues[low]) * mix);
        final part = (parts[low] + (parts[high] - parts[low]) * mix) / 255;
        if (part == 0 && r >= white && g >= white && b >= white) {
          rgb[i] = rgb[i + 1] = rgb[i + 2] = 255;
          continue;
        }
        final cellLow = blacks[cells.low[x]], cellHigh = blacks[cells.high[x]];
        final from = cellLow + (cellHigh - cellLow) * cells.part[x];
        final red = (r - from) / (white - from);
        final green = (g - from) / (white - from);
        final blue = (b - from) / (white - from);
        // Where the camera saw the writing blurred, thin strokes are paler than
        // thick ones and would break. Bright colours stay as they are.
        final lightest = red > green
            ? (red > blue ? red : blue)
            : (green > blue ? green : blue);
        final stronger = lightest > 0 && lightest < 1
            ? 1 - math.min(.7, from * 1.4) * (1 - lightest)
            : 1.0;
        rgb[i] = _byte(red, r, part, stronger);
        rgb[i + 1] = _byte(green, g, part, stronger);
        rgb[i + 2] = _byte(blue, b, part, stronger);
      }
    }
    _removeGrain(page);
    return true;
  }

  static double _paper(double level) => level < 20 ? 20 : level;

  /// The new value of one colour: [print] in writing, [value] in a picture.
  static int _byte(double print, double value, double part, double stronger) {
    if (print > 0) print *= stronger;
    final result = (print + (value - print) * part) * 255;
    return result <= 0
        ? 0
        : result >= 255
        ? 255
        : (result + .5).toInt();
  }

  /// Grain of a dark photo is not writing: single grey dots on white paper.
  void _removeGrain(PageImage page) {
    final w = page.width, scale = _small.scale;
    final light = page.luma();
    final around = boxMean(light, w, page.height, math.max(1, w ~/ 900));
    for (var i = 0; i < light.length; i++) {
      if (light[i] == 255 || light[i] < 110 || around[i] < 231) continue;
      final x = math.min(i % w ~/ scale, _small.width - 1);
      final y = math.min(i ~/ w ~/ scale, _small.height - 1);
      if (_picture[y * _small.width + x] != 0) continue;
      final part = math.min(1, (around[i] - 231) / 12);
      for (var c = i * 3; c < i * 3 + 3; c++) {
        page.rgb[c] += ((255 - page.rgb[c]) * part).round();
      }
    }
  }

  /// How dark the strokes of the writing are in each cell, from 0 (black) to 1
  /// (as light as the paper). Null where there is no writing.
  List<double?> _strokes(PageImage page) {
    const cell = _cell;
    final w = _small.width, scale = _small.scale;
    final cols = (w / cell).ceil(), rows = (_small.height / cell).ceil();
    final counts = Int32List(cols * rows * 100);
    final totals = Int32List(cols * rows);
    for (var y = 0; y < _small.height * scale; y += 2) {
      final row = y ~/ scale;
      for (var x = 0; x < w * scale; x += 2) {
        final i = row * w + x ~/ scale;
        if (_picture[i] != 0) continue;
        final value =
            page.rgb[(y * page.width + x) * 3 + 1] / math.max(20, _level[1][i]);
        final at = row ~/ cell * cols + x ~/ scale ~/ cell;
        totals[at]++;
        if (value < .8) counts[at * 100 + (value * 100).floor()]++;
      }
    }
    return [
      for (var at = 0; at < totals.length; at++)
        () {
          final bins = Int32List.sublistView(counts, at * 100, at * 100 + 100);
          final dark = bins.fold(0, (sum, count) => sum + count);
          if (dark < math.max(30, totals[at] * .015)) return null;
          var left = dark * .25;
          for (var bin = 0; bin < 100; bin++) {
            left -= bins[bin];
            if (left <= 0) return bin / 100;
          }
        }(),
    ];
  }

  static List<double> _everywhere(List<double?> found, int cols, int rows) {
    if (found.every((value) => value == null)) {
      return List.filled(found.length, .2);
    }
    while (found.contains(null)) {
      found = _around(found, cols, rows, onlyMissing: true);
    }
    return _around(found, cols, rows, onlyMissing: false).cast<double>();
  }
}

/// Removes from [paper] what the paper around does not reach, such as a light
/// sky within a picture.
void _dropIslands(Uint8List paper, int w, int h) {
  final near = (w * .08).round();
  final seen = Uint8List(w * h);
  for (var start = 0; start < seen.length; start++) {
    if (paper[start] == 0 || seen[start] != 0) continue;
    final patch = [start];
    seen[start] = 1;
    var outside = false;
    for (var n = 0; n < patch.length; n++) {
      final i = patch[n], x = i % w, y = i ~/ w;
      if (math.min(math.min(x, w - 1 - x), math.min(y, h - 1 - y)) < near) {
        outside = true;
      }
      for (final next in [
        if (x > 0) i - 1,
        if (x < w - 1) i + 1,
        if (y > 0) i - w,
        if (y < h - 1) i + w,
      ]) {
        if (paper[next] == 0 || seen[next] != 0) continue;
        seen[next] = 1;
        patch.add(next);
      }
    }
    if (outside || patch.length > paper.length * .12) continue;
    for (final i in patch) {
      paper[i] = 0;
    }
  }
}

/// Marks the pictures among everything that is not [paper]. Shaded paper with a
/// sharp edge, such as under the shadow of a phone, is added to [paper].
Uint8List _pictures(
  Uint8List paper,
  Uint8List light,
  int w,
  int h,
  int usual,
  bool Function(int i, double limit) colourless,
  double Function(int a, int b) change,
) {
  final picture = Uint8List(w * h);
  final boxes = <(int, int, int, int)>[];
  final seen = Uint8List(w * h);
  for (var start = 0; start < seen.length; start++) {
    if (paper[start] != 0 || seen[start] != 0) continue;
    final patch = [start];
    seen[start] = 1;
    var left = w, right = 0, top = h, bottom = 0, plain = 0;
    for (var n = 0; n < patch.length; n++) {
      final i = patch[n], x = i % w, y = i ~/ w;
      left = math.min(left, x);
      right = math.max(right, x);
      top = math.min(top, y);
      bottom = math.max(bottom, y);
      if (colourless(i, .07)) plain++;
      for (final next in [
        if (x > 0) i - 1,
        if (x < w - 1) i + 1,
        if (y > 0) i - w,
        if (y < h - 1) i + w,
      ]) {
        if (paper[next] != 0 || seen[next] != 0) continue;
        seen[next] = 1;
        patch.add(next);
      }
    }
    if (right - left < w * .05 || bottom - top < w * .05) continue;
    if (patch.length < w * w * .004) continue;
    if (_fadesOut(patch, paper, light, w, h, usual, change)) {
      for (final i in patch) {
        paper[i] = 1;
      }
      continue;
    }
    final atBorder = left <= 1 || right >= w - 2 || top <= 1 || bottom >= h - 2;
    if (atBorder && plain > patch.length * .9) {
      final levels = [for (final i in patch) light[i]]..sort();
      final low = levels[levels.length ~/ 10];
      final high = levels[levels.length * 9 ~/ 10];
      if (low > usual * .35 && high < low * 1.6) {
        for (final i in patch) {
          paper[i] = 1;
        }
        continue;
      }
    }
    for (final i in patch) {
      picture[i] = 1;
    }
    if (!atBorder) boxes.add((left, top, right, bottom));
  }

  // Light parts of a picture, such as the sky, may look like paper and split
  // it. Pictures are rectangular, so everything within the box belongs to it.
  for (var i = 0; i < boxes.length; i++) {
    for (var j = 0; j < boxes.length; j++) {
      final (aLeft, aTop, aRight, aBottom) = boxes[i];
      final (bLeft, bTop, bRight, bBottom) = boxes[j];
      if (i == j ||
          aRight < bLeft ||
          bRight < aLeft ||
          aBottom < bTop ||
          bBottom < aTop) {
        continue;
      }
      boxes[i] = (
        math.min(aLeft, bLeft),
        math.min(aTop, bTop),
        math.max(aRight, bRight),
        math.max(aBottom, bBottom),
      );
      boxes.removeAt(j);
      i = -1;
      break;
    }
  }
  for (final (left, top, right, bottom) in boxes) {
    var filled = 0;
    for (var y = top; y <= bottom; y++) {
      for (var x = left; x <= right; x++) {
        filled += picture[y * w + x];
      }
    }
    if (filled < (right - left) * (bottom - top) * .4) continue;
    for (var y = top; y <= bottom; y++) {
      picture.fillRange(y * w + left, y * w + right + 1, 1);
      paper.fillRange(y * w + left, y * w + right + 1, 0);
    }
  }
  return picture;
}

/// Whether [patch] is light and turns into the paper around it bit by bit. That
/// is paper on which the light has another colour, as near the fold of a book.
/// Everything printed, however pale, begins with a jump.
bool _fadesOut(
  List<int> patch,
  Uint8List paper,
  Uint8List light,
  int w,
  int h,
  int usual,
  double Function(int a, int b) change,
) {
  var pale = 0;
  for (final i in patch) {
    if (light[i] > usual * .72) pale++;
  }
  if (pale < patch.length * .95) return false;
  const reach = 3;
  final jumps = <double>[];
  for (final i in patch) {
    final x = i % w, y = i ~/ w;
    if (x < reach || x >= w - reach || y < reach || y >= h - reach) continue;
    for (final step in [1, -1, w, -w]) {
      if (paper[i + step] == 0) continue;
      jumps.add(change(i - step * reach, i + step * reach));
    }
  }
  if (jumps.length < 20) return false;
  jumps.sort();
  return jumps[jumps.length ~/ 2] < .025 && jumps[jumps.length * 9 ~/ 10] < .06;
}

/// Marks what stands within a printed frame as a picture, unless it is only
/// writing, as in a table. The frame is too thin to be anything but writing
/// itself, so a photo on a white ground would be taken for paper with stains.
void _framed(
  Uint8List paper,
  Uint8List picture,
  Uint8List luma,
  int w,
  int h,
  int usual,
) {
  final seen = Uint8List(w * h);
  for (var start = 0; start < seen.length; start++) {
    if (seen[start] != 0 || luma[start] < usual * .72) continue;
    final patch = [start];
    seen[start] = 1;
    var left = w, right = 0, top = h, bottom = 0;
    for (var n = 0; n < patch.length; n++) {
      final i = patch[n], x = i % w, y = i ~/ w;
      left = math.min(left, x);
      right = math.max(right, x);
      top = math.min(top, y);
      bottom = math.max(bottom, y);
      for (final next in [
        if (x > 0) i - 1,
        if (x < w - 1) i + 1,
        if (y > 0) i - w,
        if (y < h - 1) i + w,
      ]) {
        if (seen[next] != 0 || luma[next] < usual * .72) continue;
        seen[next] = 1;
        patch.add(next);
      }
    }
    if (left == 0 || right == w - 1 || top == 0 || bottom == h - 1) continue;
    final area = (right - left + 1) * (bottom - top + 1);
    if (right - left < w * .12 || bottom - top < w * .12) continue;
    if (patch.length < area * .4) continue;
    var solid = 0;
    for (var y = top; y <= bottom; y++) {
      for (var x = left; x <= right; x++) {
        if (paper[y * w + x] == 0) solid++;
      }
    }
    if (solid < area * .05) continue;
    for (var y = top; y <= bottom; y++) {
      picture.fillRange(y * w + left, y * w + right + 1, 1);
      paper.fillRange(y * w + left, y * w + right + 1, 0);
    }
  }
}

/// A [_Mix] for every one of [length] pixels.
class _Mixes {
  _Mixes(int length, int size, int count)
    : low = Int32List(length),
      high = Int32List(length),
      part = Float64List(length) {
    for (var i = 0; i < length; i++) {
      final mix = _Mix(i, size, count);
      low[i] = mix.low;
      high[i] = mix.high;
      part[i] = mix.part;
    }
  }

  final Int32List low;
  final Int32List high;
  final Float64List part;
}

/// Where a pixel lies between the centres of two larger ones.
class _Mix {
  factory _Mix(int pixel, int size, int count) {
    final at = ((pixel + .5) / size - .5).clamp(0.0, count - 1.0);
    final low = at.floor();
    return _Mix._(low, math.min(low + 1, count - 1), at - low);
  }

  _Mix._(this.low, this.high, this.part);

  final int low;
  final int high;
  final double part;

  double of(num a, num b) => a + (b - a) * part;
}

Uint8List _channel(Uint8List rgb, int channel) {
  final out = Uint8List(rgb.length ~/ 3);
  for (var i = 0; i < out.length; i++) {
    out[i] = rgb[i * 3 + channel];
  }
  return out;
}

/// The lightest or darkest value of the square around every pixel.
Uint8List _furthest(
  Uint8List source,
  int w,
  int h,
  int reach, {
  required bool lightest,
}) {
  Uint8List along(Uint8List from, int step, int lines, int next, int length) {
    final out = Uint8List(from.length);
    for (var line = 0; line < lines; line++) {
      for (var n = 0; n < length; n++) {
        final last = math.min(length - 1, n + reach);
        var value = from[line * next + n * step];
        for (var m = math.max(0, n - reach); m <= last; m++) {
          final other = from[line * next + m * step];
          if (lightest ? other > value : other < value) value = other;
        }
        out[line * next + n * step] = value;
      }
    }
    return out;
  }

  return along(along(source, 1, h, w, w), w, w, 1, h);
}

/// Smooths [values] over the paper and carries them on below everything else.
Float32List _spread(Uint8List values, Uint8List paper, int w, int h) {
  final value = Float32List(w * h), weight = Float32List(w * h);
  for (var i = 0; i < value.length; i++) {
    if (paper[i] == 0) continue;
    value[i] = values[i].toDouble();
    weight[i] = 1;
  }
  return _filled(value, weight, w, h);
}

/// Fills gaps from ever coarser copies. [value] is already multiplied by
/// [weight].
Float32List _filled(Float32List value, Float32List weight, int w, int h) {
  final out = Float32List(w * h);
  if (w == 1 && h == 1) {
    out[0] = weight[0] == 0 ? 255 : value[0] / weight[0];
    return out;
  }
  Float32List? coarse;
  final cw = (w + 1) ~/ 2, ch = (h + 1) ~/ 2;
  if (weight.any((value) => value < 1)) {
    final sums = Float32List(cw * ch), weights = Float32List(cw * ch);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        sums[y ~/ 2 * cw + x ~/ 2] += value[y * w + x] / 4;
        weights[y ~/ 2 * cw + x ~/ 2] += weight[y * w + x] / 4;
      }
    }
    coarse = _filled(sums, weights, cw, ch);
  }
  for (var y = 0; y < h; y++) {
    final row = _Mix(y, 2, ch);
    for (var x = 0; x < w; x++) {
      final i = y * w + x;
      out[i] = value[i];
      if (coarse == null || weight[i] >= 1) continue;
      final at = _Mix(x, 2, cw);
      out[i] +=
          (1 - weight[i]) *
          row.of(
            at.of(
              coarse[row.low * cw + at.low],
              coarse[row.low * cw + at.high],
            ),
            at.of(
              coarse[row.high * cw + at.low],
              coarse[row.high * cw + at.high],
            ),
          );
    }
  }
  return out;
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
