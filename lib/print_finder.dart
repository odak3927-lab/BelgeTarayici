import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'card_finder.dart';
import 'card_fixer.dart';
import 'print_lines.dart';

/// A small picture, one list for each colour; a camera frame has only one.
class SmallPicture {
  SmallPicture(this.channels, this.width, this.height);

  /// A smaller copy of a camera frame, quick enough to look at many of them.
  factory SmallPicture.fromFrame(GreyImage frame, {int longSide = 320}) {
    final step = math.max(
      1,
      (math.max(frame.width, frame.height) / longSide).round(),
    );
    final width = frame.width ~/ step, height = frame.height ~/ step;
    Uint8List smaller(GreyImage image) {
      // Along both sides, as the colours can have fewer pixels.
      final each = math.max(1, step * image.width ~/ frame.width);
      final out = Uint8List(width * height);
      for (var y = 0; y < height; y++) {
        final top = math.min(
          image.height - each,
          y * step * image.height ~/ frame.height,
        );
        for (var x = 0; x < width; x++) {
          final left = math.min(
            image.width - each,
            x * step * image.width ~/ frame.width,
          );
          var sum = 0;
          for (var v = 0; v < each; v++) {
            final row = (top + v) * image.width + left;
            for (var u = 0; u < each; u++) {
              sum += image.bytes[row + u];
            }
          }
          out[y * width + x] = sum ~/ (each * each);
        }
      }
      return out;
    }

    List<GreyImage> colours;
    try {
      colours = frame.colours?.call() ?? const [];
    } catch (_) {
      // A camera that arranges its colours in another way.
      colours = const [];
    }
    return SmallPicture(
      [smaller(frame), for (final colour in colours) smaller(colour)],
      width,
      height,
    );
  }

  /// Brightness and two of colour, as the camera frames have them too.
  factory SmallPicture.fromRgba(Uint8List rgba, int width, int height) {
    final light = Uint8List(width * height);
    final blue = Uint8List(width * height), red = Uint8List(width * height);
    for (var i = 0, from = 0; i < light.length; i++, from += 4) {
      final r = rgba[from], g = rgba[from + 1], b = rgba[from + 2];
      light[i] = (r * 77 + g * 150 + b * 29) >> 8;
      blue[i] = (((b * 128 - r * 43 - g * 85) >> 8) + 128).clamp(0, 255);
      red[i] = (((r * 128 - g * 107 - b * 21) >> 8) + 128).clamp(0, 255);
    }
    return SmallPicture([light, blue, red], width, height);
  }

  final List<Uint8List> channels;
  final int width;
  final int height;
}

/// A photo that was found, and whether its edges can be relied on.
typedef FoundPrint = ({
  Corners corners,
  bool sure,
  double score,
  double margin,
});

/// Finds a printed photo of any size that lies on a table, or null. The [quick]
/// way is for the moving picture of the camera.
FoundPrint? findPrint(SmallPicture picture, {bool quick = false}) {
  final w = picture.width, h = picture.height;
  if (w < 40 || h < 40) return null;
  final guesses = _guesses(picture, quick);
  if (guesses.isEmpty) return null;
  final best = guesses.first;
  if (best.score < 1.2) return null;
  final [a, b, c, d] = best.corners;
  // How much better it is than the next one that says something else.
  final apart = math.max(w, h) * .03;
  final other = guesses.where((guess) {
    for (var i = 0; i < 4; i++) {
      if (guess.corners[i].distanceTo(best.corners[i]) > apart) return true;
    }
    return false;
  }).firstOrNull;
  final margin = other == null ? 1.0 : best.score - other.score;
  // What reaches the border of the picture may go on outside of it.
  final brim = math.max(w, h) * .015;
  final whole = best.corners.every(
    (p) => p.x > brim && p.y > brim && p.x < w - 1 - brim && p.y < h - 1 - brim,
  );
  return (
    corners: (topLeft: a, topRight: b, bottomRight: c, bottomLeft: d),
    sure: whole && best.score > 3.2 && best.weakest > .3 && margin > .12,
    score: best.score,
    margin: margin,
  );
}

List<PrintGuess> _guesses(SmallPicture picture, bool quick) {
  final w = picture.width, h = picture.height;
  final unlike = _unlikeTable(picture);
  // First by what does not look like the table. How much a grained table
  // differs from itself is a guess, so several are tried.
  final hints = <List<math.Point<double>>>[];
  for (final limit in quick ? const [1.0] : const [1.0, .7, 1.4]) {
    final found = _printBeyond(limit, unlike, w, h);
    if (found == null) continue;
    final (:topLeft, :topRight, :bottomLeft, :bottomRight) = found.corners;
    hints.add([topLeft, topRight, bottomRight, bottomLeft]);
    if (found.fill > .96) break;
  }
  return guessPrints(
    picture.channels,
    w,
    h,
    unlike,
    hints: hints,
    most: quick ? 16 : 26,
  );
}

({Corners corners, double fill})? _printBeyond(
  double limit,
  Float64List unlike,
  int w,
  int h,
) {
  // The table, spreading inwards from the border.
  final table = Uint8List(w * h);
  final queue = Int32List(w * h);
  var end = 0;
  void reach(int i) {
    if (table[i] != 0 || unlike[i] > limit) return;
    table[i] = 1;
    queue[end++] = i;
  }

  for (var x = 0; x < w; x++) {
    reach(x);
    reach((h - 1) * w + x);
  }
  for (var y = 0; y < h; y++) {
    reach(y * w);
    reach(y * w + w - 1);
  }
  for (var next = 0; next < end; next++) {
    final i = queue[next], x = i % w;
    if (x > 0) reach(i - 1);
    if (x < w - 1) reach(i + 1);
    if (i >= w) reach(i - w);
    if (i < (h - 1) * w) reach(i + w);
  }

  // Specks and thin lines of the table do not belong to the photo.
  final speck = math.max(1, (math.min(w, h) * .012).round());
  var print = Uint8List.fromList([for (final t in table) 1 - t]);
  print = _spread(_spread(print, w, h, speck, 0), w, h, speck, 1);

  final area = _middlePart(print, w, h);
  if (area == null) return null;
  final quad = _largestQuad(_hull(area.edge));
  if (quad == null) return null;
  final size = _areaOf(quad);
  if (size < w * h * .05 || size > w * h * .95) return null;
  final filled = area.count / size;
  if (filled < .84 || filled > 1.12) return null;
  final corners = _ordered(quad);
  final sides = [
    corners.topLeft.distanceTo(corners.topRight),
    corners.topRight.distanceTo(corners.bottomRight),
    corners.bottomRight.distanceTo(corners.bottomLeft),
    corners.bottomLeft.distanceTo(corners.topLeft),
  ];
  // A photo does not look like a wedge or a strip.
  if (math.min(sides[0], sides[2]) < math.max(sides[0], sides[2]) * .6 ||
      math.min(sides[1], sides[3]) < math.max(sides[1], sides[3]) * .6 ||
      sides.reduce(math.min) < sides.reduce(math.max) * .25) {
    return null;
  }
  return (corners: corners, fill: math.min(filled, 1 / filled));
}

/// How much every place differs from the table, 1 for clearly. The light on the table may change
/// evenly from one side to the other.
Float64List _unlikeTable(SmallPicture picture) {
  final w = picture.width, h = picture.height;
  final ring = math.max(2, (math.min(w, h) * .03).round());
  final places = <(int, int)>[
    for (var y = 0; y < h; y += 3)
      for (var x = y % 6 ~/ 3; x < w; x += 3)
        if (x < ring || y < ring || x >= w - ring || y >= h - ring) (x, y),
  ];
  final out = Float64List(w * h);
  for (final channel in picture.channels) {
    // Brightness as a + b * x + c * y, without the places far off from that:
    // the photo may touch the border.
    var plane = [0.0, 0.0, 0.0];
    final values = Float64List.fromList([
      for (final (x, y) in places) channel[y * w + x].toDouble(),
    ]);
    final sorted = [...values]..sort();
    plane[0] = sorted[sorted.length ~/ 2];
    var spread = 40.0;
    double at(int x, int y) =>
        plane[0] + plane[1] * (x / w - .5) + plane[2] * (y / h - .5);
    for (var round = 0; round < 6; round++) {
      final rows = [for (var i = 0; i < 3; i++) Float64List(4)];
      for (final (i, (x, y)) in places.indexed) {
        final off = (values[i] - at(x, y)) / (2 * spread + 2);
        final weight = 1 / (1 + off * off * off * off);
        final terms = [1.0, x / w - .5, y / h - .5, values[i]];
        for (var r = 0; r < 3; r++) {
          for (var c = 0; c < 4; c++) {
            rows[r][c] += weight * terms[r] * terms[c];
          }
        }
      }
      plane = _solve3(rows) ?? plane;
      final off = [
        for (final (i, (x, y)) in places.indexed) (values[i] - at(x, y)).abs(),
      ]..sort();
      spread = off[off.length ~/ 2] * 1.48;
    }
    // Colour changes less than brightness does.
    final limit = identical(channel, picture.channels.first)
        ? math.max(14, 3.2 * spread + 6)
        : math.max(6, 3.2 * spread + 3);
    for (var y = 0; y < h; y++) {
      final above = math.max(0, y - 1) * w, row = y * w;
      final below = math.min(h - 1, y + 1) * w;
      for (var x = 0; x < w; x++) {
        final l = math.max(0, x - 1), r = math.min(w - 1, x + 1);
        final mean =
            (channel[above + l] +
                channel[above + x] +
                channel[above + r] +
                channel[row + l] +
                channel[row + x] +
                channel[row + r] +
                channel[below + l] +
                channel[below + x] +
                channel[below + r]) /
            9;
        final off = (mean - at(x, y)).abs() / limit;
        if (off > out[row + x]) out[row + x] = off;
      }
    }
  }
  return out;
}

List<double>? _solve3(List<Float64List> rows) {
  for (var i = 0; i < 3; i++) {
    if (rows[i][i].abs() < 1e-9) return null;
    for (var r = 0; r < 3; r++) {
      if (r == i) continue;
      final share = rows[r][i] / rows[i][i];
      for (var c = i; c < 4; c++) {
        rows[r][c] -= share * rows[i][c];
      }
    }
  }
  return [for (var i = 0; i < 3; i++) rows[i][3] / rows[i][i]];
}

/// Lets the places with [value] grow by [reach] in all directions.
Uint8List _spread(Uint8List from, int w, int h, int reach, int value) {
  Uint8List along(Uint8List from, int lines, int length, int step, int next) {
    final out = Uint8List(from.length);
    for (var line = 0; line < lines; line++) {
      final start = line * next;
      var last = -reach - 1;
      // The nearest one before each place, then the nearest one after it.
      for (var i = 0; i < length; i++) {
        if (from[start + i * step] == value) last = i;
        out[start + i * step] = i - last <= reach ? value : 1 - value;
      }
      last = length + reach;
      for (var i = length - 1; i >= 0; i--) {
        if (from[start + i * step] == value) last = i;
        if (last - i <= reach) out[start + i * step] = value;
      }
    }
    return out;
  }

  return along(along(from, h, w, 1, w), w, h, w, 1);
}

/// The large area nearest to the middle, and the places at both ends of each
/// of its rows and columns.
({int count, List<math.Point<double>> edge})? _middlePart(
  Uint8List print,
  int w,
  int h,
) {
  final label = Int32List(w * h);
  final queue = Int32List(w * h);
  var best = 0, bestWorth = 0.0, bestCount = 0, labels = 0;
  for (var start = 0; start < print.length; start++) {
    if (print[start] == 0 || label[start] != 0) continue;
    labels++;
    var end = 0, sumX = 0, sumY = 0;
    void reach(int i) {
      if (print[i] == 0 || label[i] != 0) return;
      label[i] = labels;
      queue[end++] = i;
    }

    reach(start);
    for (var next = 0; next < end; next++) {
      final i = queue[next], x = i % w;
      sumX += x;
      sumY += i ~/ w;
      if (x > 0) reach(i - 1);
      if (x < w - 1) reach(i + 1);
      if (i >= w) reach(i - w);
      if (i < (h - 1) * w) reach(i + w);
    }
    final offX = (sumX / end / w - .5).abs(),
        offY = (sumY / end / h - .5).abs();
    final worth =
        end * (1 - math.min(.95, 1.6 * math.max(offX, offY))).toDouble();
    if (worth > bestWorth) {
      best = labels;
      bestWorth = worth;
      bestCount = end;
    }
  }
  if (best == 0) return null;
  final edge = <math.Point<double>>[];
  for (var y = 0; y < h; y++) {
    var first = -1, last = -1;
    for (var x = 0; x < w; x++) {
      if (label[y * w + x] != best) continue;
      if (first < 0) first = x;
      last = x;
    }
    if (first < 0) continue;
    // The outer sides of the pixels.
    for (final v in [y - .5, y + .5]) {
      edge
        ..add(math.Point(first - .5, v))
        ..add(math.Point(last + .5, v));
    }
  }
  return (count: bestCount, edge: edge);
}

double _turn(
  math.Point<double> a,
  math.Point<double> b,
  math.Point<double> c,
) => (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);

List<math.Point<double>> _hull(List<math.Point<double>> points) {
  final sorted = [...points]
    ..sort((a, b) => a.x != b.x ? a.x.compareTo(b.x) : a.y.compareTo(b.y));
  List<math.Point<double>> half(Iterable<math.Point<double>> points) {
    final out = <math.Point<double>>[];
    for (final point in points) {
      while (out.length > 1 &&
          _turn(out[out.length - 2], out.last, point) <= 0) {
        out.removeLast();
      }
      out.add(point);
    }
    return out..removeLast();
  }

  return [...half(sorted), ...half(sorted.reversed)];
}

double _areaOf(List<math.Point<double>> polygon) {
  var sum = 0.0;
  for (var i = 0; i < polygon.length; i++) {
    final a = polygon[i], b = polygon[(i + 1) % polygon.length];
    sum += a.x * b.y - b.x * a.y;
  }
  return sum.abs() / 2;
}

/// The four corners of the hull that enclose the most.
List<math.Point<double>>? _largestQuad(List<math.Point<double>> hull) {
  // Corners that hardly stick out go first.
  final points = [...hull];
  while (points.length > 26) {
    var least = 0;
    var leastArea = double.infinity;
    for (var i = 0; i < points.length; i++) {
      final area = _turn(
        points[(i + points.length - 1) % points.length],
        points[i],
        points[(i + 1) % points.length],
      ).abs();
      if (area < leastArea) {
        least = i;
        leastArea = area;
      }
    }
    points.removeAt(least);
  }
  final n = points.length;
  if (n < 4) return null;
  List<math.Point<double>>? best;
  var bestArea = 0.0;
  // For every diagonal, the farthest corner on either side.
  for (var a = 0; a < n - 2; a++) {
    for (var c = a + 2; c < n; c++) {
      var b = -1, d = -1;
      var one = 0.0, other = 0.0;
      for (var i = 0; i < n; i++) {
        if (i == a || i == c) continue;
        final area = _turn(points[a], points[c], points[i]).abs();
        if (i > a && i < c) {
          if (area > one) (one, b) = (area, i);
        } else if (area > other) {
          (other, d) = (area, i);
        }
      }
      if (b >= 0 && d >= 0 && one + other > bestArea) {
        bestArea = one + other;
        best = [points[a], points[b], points[c], points[d]];
      }
    }
  }
  return best;
}

/// The corners by their places in the picture, whichever way the photo is
/// turned.
Corners _ordered(List<math.Point<double>> quad) {
  final x = quad.fold(0.0, (sum, p) => sum + p.x) / 4;
  final y = quad.fold(0.0, (sum, p) => sum + p.y) / 4;
  final around = [...quad]
    ..sort(
      (a, b) =>
          math.atan2(a.y - y, a.x - x).compareTo(math.atan2(b.y - y, b.x - x)),
    );
  // Of the four ways to start, the one whose upper side is most level and up.
  var start = 0;
  var best = double.negativeInfinity;
  for (var i = 0; i < 4; i++) {
    final a = around[i], b = around[(i + 1) % 4];
    final level = (b.x - a.x) / a.distanceTo(b);
    if (level > best) (best, start) = (level, i);
  }
  return (
    topLeft: around[start],
    topRight: around[(start + 1) % 4],
    bottomRight: around[(start + 2) % 4],
    bottomLeft: around[(start + 3) % 4],
  );
}

/// Width by height of a flat rectangle whose corners are seen at [corners] in
/// a photo of [width] by [height], also when it was taken at an angle.
double trueRatio(List<img.Point> corners, int width, int height) {
  final focal = .77 * math.max(width, height);
  final view = CardView([
    for (final corner in corners)
      img.Point(
        (corner.x - width / 2) / focal,
        (corner.y - height / 2) / focal,
      ),
  ]);
  final (:across, :down) = view.sides;
  return across / down;
}

/// How many units the longer side of a photo is long in [printSurroundings].
const _long = 1000;

/// How far outwards and inwards from the rough edge the exact one is looked
/// for.
const _outward = 45, _inward = 45, _margin = _outward + 8;

/// How much of the table is around the photo in [printSurroundings].
const printMargin = _margin;

typedef PrintArea = ({List<img.Point> corners, int width, int height});

(int, int) _unitSize(double ratio) => ratio >= 1
    ? (_long, (_long / ratio).round())
    : ((_long * ratio).round(), _long);

/// The photo with some of the table around it, as [exactPrint] needs it.
PrintArea printSurroundings(List<img.Point> corners, double ratio) {
  final (wide, high) = _unitSize(ratio);
  final view = CardView(corners);
  img.Point at(int x, int y) {
    final seen = view.at(x / wide, y / high);
    return img.Point(seen.x, seen.y);
  }

  final width = wide + 2 * _margin, height = high + 2 * _margin;
  final right = width - 1 - _margin, bottom = height - 1 - _margin;
  return (
    corners: [
      at(-_margin, -_margin),
      at(right, -_margin),
      at(-_margin, bottom),
      at(right, bottom),
    ],
    width: width,
    height: height,
  );
}

/// Moves the rough [corners] to the edges of the photo that are seen in the
/// [printSurroundings], given as red, green, blue and alpha. They are looked
/// for up to [reach] thousandths away.
List<img.Point> exactPrint(
  Uint8List rgba,
  List<img.Point> corners,
  double ratio, {
  int reach = _outward,
}) {
  final (wide, high) = _unitSize(ratio);
  final width = wide + 2 * _margin;
  int at(int x, int y) => ((y + _margin) * width + x + _margin) * 4;
  // Distance inwards at both ends of each side.
  final top = _edge(rgba, wide, (a, d) => at(a, d), reach);
  final bottom = _edge(rgba, wide, (a, d) => at(a, high - 1 - d), reach);
  final left = _edge(rgba, high, (a, d) => at(d, a), reach);
  final right = _edge(rgba, high, (a, d) => at(wide - 1 - d, a), reach);
  final view = CardView(corners);
  // Slightly inside, because the edge of old paper is never quite straight.
  const inside = 2.5;

  img.Point corner(_Side row, _Side column, bool e, bool s) {
    var x = e ? wide.toDouble() : 0.0, y = s ? high.toDouble() : 0.0;
    for (var i = 0; i < 3; i++) {
      final dx = column.at(y / high) + inside;
      final dy = row.at(x / wide) + inside;
      x = e ? wide - dx : dx;
      y = s ? high - dy : dy;
    }
    final seen = view.at(x / wide, y / high);
    return img.Point(seen.x, seen.y);
  }

  return [
    corner(top, left, false, false),
    corner(top, right, true, false),
    corner(bottom, left, false, true),
    corner(bottom, right, true, true),
  ];
}

typedef _Side = ({double from, double to});

extension on _Side {
  double at(double part) => from + (to - from) * part;
}

/// Whether a dark strip begins at [i] that ends soon at something brighter: the
/// shadow of a photo that does not lie flat, rather than the photo.
bool _isShadow(List<Float64List> colours, int i, int near, List<double> table) {
  double light(int at) =>
      colours[0][at] * .3 + colours[1][at] * .59 + colours[2][at] * .11;
  var here = 0.0;
  for (var k = i; k < i + near; k++) {
    here += light(k) / near;
  }
  final usual = table[0] * .3 + table[1] * .59 + table[2] * .11;
  if (here > usual * .85) return false;
  final end = math.min(colours[0].length - 3, i + 32);
  for (var k = i + near; k < end; k++) {
    if ((light(k) + light(k + 1) + light(k + 2)) / 3 > here + 35) return true;
  }
  return false;
}

/// The edge of the photo near one side: a sudden change of colour, with the
/// table outside of it and something else inside. [at] gives the place of a
/// pixel by its distance along and inwards from the rough side.
_Side _edge(Uint8List rgba, int length, int Function(int, int) at, int reach) {
  const samples = 64, near = 3, wide = 11;
  const depths = _outward + _inward + 1;
  double part(int s) => .05 + .9 * s / (samples - 1);
  // How clearly each place is an edge, from 0 to 1.
  final clear = [for (var s = 0; s < samples; s++) Float64List(depths)];
  for (var s = 0; s < samples; s++) {
    final along = (length * part(s)).round().clamp(1, length - 2);
    final colours = [
      for (var c = 0; c < 3; c++) Float64List(depths + 2 * near),
    ];
    for (var i = 0; i < depths + 2 * near; i++) {
      for (var beside = -1; beside <= 1; beside++) {
        final from = at(along + beside, i - near - _outward);
        for (var c = 0; c < 3; c++) {
          colours[c][i] += rgba[from + c] / 3;
        }
      }
    }
    // The table a little further out than the rough edge can be wrong.
    final table = [
      for (final colour in colours)
        ([for (var i = 0; i < 20; i++) colour[i]]..sort())[10],
    ];
    for (var d = 0; d < depths; d++) {
      final i = d + near;
      var change = 0.0, unlike = 0.0;
      for (var c = 0; c < 3; c++) {
        double mean(int from, int to) {
          var sum = 0.0;
          for (var k = from; k < to; k++) {
            sum += colours[c][k];
          }
          return sum / (to - from);
        }

        final inner = mean(i, i + near), outer = mean(i - near, i);
        // Grain is sudden too, but beside it the table is the same again.
        final lasting =
            (mean(i, math.min(colours[c].length, i + wide)) -
                    mean(math.max(0, i - wide), i))
                .abs();
        change = math.max(
          change,
          math.min((inner - outer).abs(), lasting * 1.6),
        );
        unlike = math.max(unlike, (inner - table[c]).abs());
      }
      clear[s][d] =
          math.min(1.0, change / 26) *
          ((unlike - 6) / 20).clamp(.0, 1.0) *
          (_isShadow(colours, i, near, table) ? .2 : 1);
    }
  }

  double seen(double from, double to) {
    var sum = 0.0;
    for (var s = 0; s < samples; s++) {
      final depth = from + (to - from) * part(s) + _outward;
      final d = depth.floor().clamp(0, depths - 1);
      final next = math.min(depths - 1, d + 1);
      final rest = (depth - d).clamp(0.0, 1.0);
      sum += clear[s][d] * (1 - rest) + clear[s][next] * rest;
    }
    return sum / samples;
  }

  final all = <(double, double, double)>[];
  var best = 0.0;
  for (var f = -reach; f <= reach; f += 2) {
    final last = math.min(reach, f + 24);
    for (var t = math.max(-reach, f - 24); t <= last; t += 2) {
      final found = seen(f.toDouble(), t.toDouble());
      best = math.max(best, found);
      all.add((f.toDouble(), t.toDouble(), found));
    }
  }
  if (best < .22) return (from: 0, to: 0);
  // The border of the paper rather than that of the picture on it.
  var line = (0.0, 0.0, -1.0);
  for (final (f, t, found) in all) {
    if (found < best * .72) continue;
    final worth = found / best - (f + t) / 2 * .006 - (f - t).abs() * .004;
    if (worth > line.$3) line = (f, t, worth);
  }
  var exact = (from: line.$1, to: line.$2);
  var strength = 0.0;
  for (var a = -4.0; a <= 4; a += .5) {
    for (var b = -4.0; b <= 4; b += .5) {
      final found = seen(line.$1 + a, line.$2 + b);
      if (found > strength) {
        strength = found;
        exact = (from: line.$1 + a, to: line.$2 + b);
      }
    }
  }
  return exact;
}

/// What a photo shows, in 16 by 10 squares, for [likeness].
Float64List printLook(SmallPicture picture, Corners corners) {
  const cols = 16, rows = 10, each = 3;
  final view = CardView([
    for (final corner in [
      corners.topLeft,
      corners.topRight,
      corners.bottomLeft,
      corners.bottomRight,
    ])
      img.Point(corner.x, corner.y),
  ]);
  final out = Float64List(cols * rows);
  for (var y = 0; y < rows * each; y++) {
    for (var x = 0; x < cols * each; x++) {
      final (x: px, y: py) = view.at(
        .06 + .88 * (x + .5) / (cols * each),
        .06 + .88 * (y + .5) / (rows * each),
      );
      out[y ~/ each * cols + x ~/ each] +=
          picture.channels.first[py.round().clamp(0, picture.height - 1) *
                  picture.width +
              px.round().clamp(0, picture.width - 1)] /
          (each * each);
    }
  }
  return out;
}

/// How alike two looks are, whatever the light: 1 for the same photo, about 0
/// for two that have nothing in common.
double likeness(Float64List a, Float64List b) {
  double mean(Float64List values) =>
      values.reduce((x, y) => x + y) / values.length;
  final meanA = mean(a), meanB = mean(b);
  var both = 0.0, spreadA = 0.0, spreadB = 0.0;
  for (var i = 0; i < a.length; i++) {
    both += (a[i] - meanA) * (b[i] - meanB);
    spreadA += math.pow(a[i] - meanA, 2);
    spreadB += math.pow(b[i] - meanB, 2);
  }
  final plain = a.length * 9;
  if (spreadA < plain && spreadB < plain) return 1;
  if (spreadA == 0 || spreadB == 0) return 0;
  return both / math.sqrt(spreadA * spreadB);
}
