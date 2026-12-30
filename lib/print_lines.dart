import 'dart:math' as math;
import 'dart:typed_data';

typedef _P = math.Point<double>;

/// One nearly straight line across the whole picture. For a lying line [from]
/// and [to] are its heights at the left and right border, for a standing one
/// its distances from the left at the upper and lower border.
class _Line {
  _Line(this.from, this.to, this.worth);

  final double from, to, worth;

  /// Sums of how clearly it is seen, up to each place along it.
  late Float32List sums;
}

/// What speaks for four lines being the edges of a photo.
typedef PrintGuess = ({
  List<math.Point<double>> corners,
  double score,
  double weakest,
});

/// Looks for the four edges of a photo by themselves: long, straight, and with
/// nothing but table outside of them. Works when the photo and the table have
/// colours in common, where one cannot tell the areas apart.
///
/// [unlike] says for each place how much it differs from the table, 1 for
/// clearly. [hints] are corners found in another way, to be judged as well.
/// Of the lying and the standing lines, the clearest [most] are combined.
///
/// The corners come clockwise from the upper left; the best guess is first.
List<PrintGuess> guessPrints(
  List<Uint8List> channels,
  int width,
  int height,
  Float64List unlike, {
  List<List<math.Point<double>>> hints = const [],
  int most = 26,
}) {
  final lying = _Family(channels, width, height, false, most);
  final standing = _Family(channels, width, height, true, most);
  for (final [a, b, c, d] in hints) {
    lying
      ..add(a, b)
      ..add(d, c);
    standing
      ..add(a, d)
      ..add(b, c);
  }
  final rows = lying.lines..sort((a, b) => a._middle.compareTo(b._middle));
  final columns = standing.lines
    ..sort((a, b) => a._middle.compareTo(b._middle));

  // Quick look at all, close look at the best.
  final found = <PrintGuess>[];
  var least = double.negativeInfinity;
  for (var t = 0; t < rows.length; t++) {
    for (var b = t + 1; b < rows.length; b++) {
      if (rows[b]._middle - rows[t]._middle < height * .18) continue;
      for (var l = 0; l < columns.length; l++) {
        for (var r = l + 1; r < columns.length; r++) {
          if (columns[r]._middle - columns[l]._middle < width * .18) continue;
          final guess = _judge(
            rows[t],
            rows[b],
            columns[l],
            columns[r],
            lying,
            standing,
            width,
            height,
          );
          if (guess == null || guess.score < least) continue;
          found.add(guess);
          if (found.length >= 600) {
            found.sort((a, b) => b.score.compareTo(a.score));
            found.length = 200;
            least = found.last.score;
          }
        }
      }
    }
  }
  found.sort((a, b) => b.score.compareTo(a.score));
  if (found.length > 200) found.length = 200;

  final inside = _Inside(unlike, width, height);
  final judged = [
    for (final guess in found)
      (
        corners: guess.corners,
        score: guess.score + inside.score(guess.corners),
        weakest: guess.weakest,
      ),
  ]..sort((a, b) => b.score.compareTo(a.score));
  return judged;
}

extension on _Line {
  double get _middle => (from + to) / 2;
}

PrintGuess? _judge(
  _Line t,
  _Line b,
  _Line l,
  _Line r,
  _Family lying,
  _Family standing,
  int width,
  int height,
) {
  _P cross(_Line row, _Line column) {
    // y = f + s x and x = g + u y.
    final s = (row.to - row.from) / (width - 1);
    final u = (column.to - column.from) / (height - 1);
    final x = (column.from + u * row.from) / (1 - u * s);
    return _P(x, row.from + s * x);
  }

  final a = cross(t, l), c = cross(b, r);
  if (a.x < -4 || a.y < -4 || c.x > width + 3 || c.y > height + 3) return null;
  final o = cross(t, r), d = cross(b, l);
  if (o.x > width + 3 || o.y < -4 || d.x < -4 || d.y > height + 3) return null;
  final shape = _shape(a, o, d, c, width, height);
  if (shape > .5) return null;

  final sides = [
    lying.seen(t, a.x, o.x),
    lying.seen(b, d.x, c.x),
    standing.seen(l, a.y, d.y),
    standing.seen(r, o.y, c.y),
  ];
  final weakest = sides.reduce(math.min);
  if (weakest < .12) return null;
  // Grain and lines in the picture go on where the edge of a photo ends.
  final beyond =
      lying.beyond(t, a.x, o.x) +
      lying.beyond(b, d.x, c.x) +
      standing.beyond(l, a.y, d.y) +
      standing.beyond(r, o.y, c.y);
  final total = sides.reduce((x, y) => x + y);
  return (
    corners: [a, o, c, d],
    score: total + weakest - .6 * beyond - 2 * shape,
    weakest: weakest,
  );
}

/// How far four corners are from a rectangle seen from any side, 0 for one.
double _shape(_P a, _P b, _P c, _P d, int width, int height) {
  final focal = .77 * math.max(width, height);
  final mx = width / 2, my = height / 2;
  final ax = (a.x - mx) / focal, ay = (a.y - my) / focal;
  final bx = (b.x - mx) / focal, by = (b.y - my) / focal;
  final cx = (c.x - mx) / focal, cy = (c.y - my) / focal;
  final dx = (d.x - mx) / focal, dy = (d.y - my) / focal;
  final sx = ax - bx + dx - cx, sy = ay - by + dy - cy;
  final divisor = (bx - dx) * (cy - dy) - (by - dy) * (cx - dx);
  if (divisor == 0) return 9;
  final g = (sx * (cy - dy) - sy * (cx - dx)) / divisor;
  final h = ((bx - dx) * sy - (by - dy) * sx) / divisor;
  final (ux, uy, uz) = (bx - ax + g * bx, by - ay + g * by, g);
  final (vx, vy, vz) = (cx - ax + h * cx, cy - ay + h * cy, h);
  final across = math.sqrt(ux * ux + uy * uy + uz * uz);
  final down = math.sqrt(vx * vx + vy * vy + vz * vz);
  if (across == 0 || down == 0) return 9;
  final skew = ((ux * vx + uy * vy + uz * vz) / (across * down)).abs();
  final long = math.max(across / down, down / across);
  // Nobody holds the phone very askew, so a strong slant is a wrong guess.
  final slant = math.max(0.0, math.max(g.abs(), h.abs()) - .55);
  return math.max(0.0, skew - .035) + math.max(0.0, long - 1.9) + slant;
}

/// All lines that run about the same way.
class _Family {
  _Family(
    List<Uint8List> channels,
    int width,
    int height,
    this.standing,
    this.most,
  ) : long = standing ? height : width,
      deep = standing ? width : height {
    _clear = _edges(channels, width);
    _search();
  }

  final bool standing;

  /// So many lines are enough.
  final int most;

  /// Size of the picture along the lines and across them.
  final int long, deep;

  /// How clearly there is an edge, by depth and place along.
  late final Float32List _clear;
  final lines = <_Line>[];

  Float32List _edges(List<Uint8List> channels, int width) {
    final out = Float32List(long * deep);
    final along = standing ? width : 1, across = standing ? 1 : width;
    const reach = 6;
    final sums = Int32List(deep + 2 * reach + 1);
    final all = Float32List(deep);
    for (var x = 0; x < long; x++) {
      all.fillRange(0, deep, 0);
      for (var k = 0; k < channels.length; k++) {
        final channel = channels[k];
        // Three neighbours along the line together, against noise.
        final here = x * along;
        final before = math.max(0, x - 1) * along;
        final after = math.min(long - 1, x + 1) * along;
        for (var i = 0; i < deep + 2 * reach; i++) {
          var d = i - reach;
          d = d < 0 ? 0 : (d >= deep ? deep - 1 : d);
          final row = d * across;
          sums[i + 1] =
              sums[i] +
              channel[row + here] * 2 +
              channel[row + before] +
              channel[row + after];
        }
        // Colour changes less than brightness, and grain has none.
        final gain = k == 0 ? 1.0 : 2.0;
        for (var d = 0; d < deep; d++) {
          // The edge lies between the pixels d - 1 and d.
          final i = d + reach;
          final sudden = (sums[i + 2] - 2 * sums[i] + sums[i - 2]) / 8 * gain;
          final lasting =
              (sums[i + reach] - 2 * sums[i] + sums[i - reach]) /
              (4 * reach) *
              gain;
          if (sudden * lasting <= 0) continue;
          final step = math.min(sudden.abs(), lasting.abs() * 1.6);
          if (step > all[d]) all[d] = step;
        }
      }
      for (var d = 0; d < deep; d++) {
        final value = (all[d] - 3) / 11;
        out[d * long + x] = value <= 0 ? 0 : (value > 1 ? 1 : value);
      }
    }
    return out;
  }

  double _at(double depth, int x) {
    final d = depth.floor();
    if (d < 0 || d >= deep - 1) return 0;
    final rest = depth - d, i = d * long + x;
    return _clear[i] * (1 - rest) + _clear[i + long] * rest;
  }

  void _search() {
    const step = 3;
    final steepest = (long * .42).round();
    final all = <_Line>[];
    for (var from = -steepest ~/ 2; from < deep + steepest ~/ 2; from += 2) {
      for (
        var to = math.max(-steepest ~/ 2, from - steepest);
        to <= math.min(deep + steepest ~/ 2, from + steepest);
        to += 2
      ) {
        // The best stretch of the line, for a photo is shorter than it.
        final slope = (to - from) / (long - 1) * step;
        var depth = from.toDouble();
        var run = 0.0, best = 0.0;
        for (var x = 0; x < long; x += step) {
          final d = (depth + .5).floor();
          depth += slope;
          final seen = d < 0 || d >= deep ? 0.0 : _clear[d * long + x];
          run += seen - .3;
          if (run < 0) run = 0;
          if (run > best) best = run;
        }
        if (best > long / step * .06) {
          all.add(_Line(from.toDouble(), to.toDouble(), best));
        }
      }
    }
    all.sort((a, b) => b.worth.compareTo(a.worth));
    for (final line in all) {
      if (lines.any(
        (other) =>
            (other.from - line.from).abs() < 7 &&
            (other.to - line.to).abs() < 7,
      )) {
        continue;
      }
      lines.add(_centred(line));
      if (lines.length == most) break;
    }
  }

  /// Takes a line through two points as well.
  void add(_P one, _P two) {
    final (x1, y1) = standing ? (one.y, one.x) : (one.x, one.y);
    final (x2, y2) = standing ? (two.y, two.x) : (two.x, two.y);
    if ((x2 - x1).abs() < 5) return;
    final slope = (y2 - y1) / (x2 - x1);
    if (slope.abs() > .6) return;
    final from = y1 - slope * x1;
    lines.add(_centred(_Line(from, from + slope * (long - 1), 0)));
  }

  /// Moves a line by up to two pixels to where it is seen best.
  _Line _centred(_Line line) {
    var best = line, most = -1.0;
    for (var a = -2.0; a <= 2; a++) {
      for (var b = -2.0; b <= 2; b++) {
        final from = line.from + a, to = line.to + b;
        final slope = (to - from) / (long - 1);
        var run = 0.0, top = 0.0;
        for (var x = 0; x < long; x += 2) {
          run = math.max(0.0, run + _at(from + slope * x, x) - .3);
          top = math.max(top, run);
        }
        if (top > most) {
          most = top;
          best = _Line(from, to, line.worth);
        }
      }
    }
    final slope = (best.to - best.from) / (long - 1);
    final sums = Float32List(long + 1);
    for (var x = 0; x < long; x++) {
      final depth = best.from + slope * x;
      // Paper is not quite straight.
      final seen = math.max(
        _at(depth, x),
        math.max(_at(depth - 1, x), _at(depth + 1, x)),
      );
      sums[x + 1] = sums[x] + seen;
    }
    return best..sums = sums;
  }

  /// How clearly [line] is seen between two places, from 0 to 1.
  double seen(_Line line, double from, double to) {
    final off = (to - from) * .03;
    final a = (from + off).round().clamp(0, long);
    final b = (to - off).round().clamp(0, long);
    return b - a < 5 ? 0 : (line.sums[b] - line.sums[a]) / (b - a);
  }

  /// How clearly it goes on outside of them, at both ends together.
  double beyond(_Line line, double from, double to) {
    final reach = math.max(8, (to - from) * .15).round();
    final a = (from - 3).round().clamp(0, long);
    final b = (to + 3).round().clamp(0, long);
    final before = math.max(0, a - reach), after = math.min(long, b + reach);
    return (line.sums[a] - line.sums[before]) / reach +
        (line.sums[after] - line.sums[b]) / reach;
  }
}

/// Judges what lies in and around four corners.
class _Inside {
  _Inside(this._unlike, this._width, this._height)
    : _across = _width ~/ _step,
      _down = _height ~/ _step {
    _much = Float32List(_across * _down);
    for (var y = 0; y < _down; y++) {
      for (var x = 0; x < _across; x++) {
        var sum = 0.0;
        for (var v = 0; v < _step; v++) {
          for (var u = 0; u < _step; u++) {
            sum += _soft((y * _step + v) * _width + x * _step + u);
          }
        }
        _all += _much[y * _across + x] = sum / (_step * _step);
      }
    }
  }

  static const _step = 5;
  final Float64List _unlike;
  final int _width, _height, _across, _down;
  late final Float32List _much;
  double _all = 0;

  double _soft(int i) => ((_unlike[i] - .55) / .6).clamp(0.0, 1.0);

  double score(List<_P> corners) {
    var within = 0.0, places = 0;
    for (var y = 0; y < _down; y++) {
      final py = (y + .5) * _step - .5;
      // Where the row enters and leaves the quadrilateral.
      var left = double.infinity, right = double.negativeInfinity;
      for (var i = 0; i < 4; i++) {
        final a = corners[i], b = corners[(i + 1) % 4];
        if ((a.y <= py) == (b.y <= py)) continue;
        final x = a.x + (py - a.y) / (b.y - a.y) * (b.x - a.x);
        left = math.min(left, x);
        right = math.max(right, x);
      }
      if (left >= right) continue;
      final from = math.max(0, (left / _step).round());
      final to = math.min(_across, (right / _step).round());
      for (var x = from; x < to; x++) {
        within += _much[y * _across + x];
        places++;
      }
    }
    // What is not table belongs to the photo, and little of the rest does.
    final outside = _all < 1 ? 0.0 : (_all - within) / _all;
    final empty = places == 0 ? 1.0 : 1 - within / places;

    // Beside each edge: table outside, and not the same table inside.
    var wrong = 0.0;
    for (var i = 0; i < 4; i++) {
      final a = corners[i], b = corners[(i + 1) % 4];
      final length = a.distanceTo(b);
      final nx = (b.y - a.y) / length, ny = -(b.x - a.x) / length;
      var out = 0.0, both = 0.0;
      const samples = 24;
      for (var s = 0; s < samples; s++) {
        final part = .06 + .88 * s / (samples - 1);
        double at(double off) {
          final x = (a.x + (b.x - a.x) * part + nx * off).round();
          final y = (a.y + (b.y - a.y) * part + ny * off).round();
          return x < 0 || y < 0 || x >= _width || y >= _height
              ? 0
              : _soft(y * _width + x);
        }

        final outer = math.max(at(3), math.max(at(5), at(8)));
        final inner = math.max(at(-4), at(-8));
        out += outer / samples;
        both += (1 - outer) * (1 - inner) / samples;
      }
      wrong += out * .5 + both * .25;
    }
    return -2.2 * outside - .5 * empty - wrong;
  }
}
