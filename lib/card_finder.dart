import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'card_fixer.dart';

/// An upright grey picture from the camera.
class GreyImage {
  GreyImage(this.bytes, this.width, this.height, {this.colours});

  /// Turns a camera frame upright by [quarterTurns] clockwise.
  factory GreyImage.fromPlane(
    Uint8List plane, {
    required int width,
    required int height,
    required int rowStride,
    required int pixelStride,
    required int quarterTurns,
    List<GreyImage> Function()? colours,
  }) {
    final turned = quarterTurns.isOdd;
    final w = turned ? height : width, h = turned ? width : height;
    final out = Uint8List(w * h);
    // Where the upright pixel (x, y) comes from, as start + x * dx + y * dy.
    final right = pixelStride, down = rowStride;
    final (start, dx, dy) = switch (quarterTurns % 4) {
      1 => ((height - 1) * down, -down, right),
      2 => ((height - 1) * down + (width - 1) * right, -right, -down),
      3 => ((width - 1) * right, down, -right),
      _ => (0, right, down),
    };
    var at = 0;
    for (var y = 0; y < h; y++) {
      var from = start + y * dy;
      for (var x = 0; x < w; x++) {
        out[at++] = plane[from];
        from += dx;
      }
    }
    return GreyImage(out, w, h, colours: colours);
  }

  /// How blue and how red it is, in two pictures that can be smaller. Only
  /// worked out when asked for; missing if the camera gives no colours.
  final List<GreyImage> Function()? colours;

  final Uint8List bytes;
  final int width;
  final int height;
}

/// The frame on the screen that the card belongs in, in the middle of every
/// picture of the camera.
///
/// Pictures of one camera can differ in proportions. They share the centre and
/// the long side, so the frame is measured in parts of the long side.
class CardFrame {
  const CardFrame(this.width);

  /// Width of the frame by height of the picture.
  final double width;

  math.Rectangle<double> on(int imageWidth, int imageHeight) {
    final w = width * imageHeight, h = w / cardRatio;
    return math.Rectangle((imageWidth - w) / 2, (imageHeight - h) / 2, w, h);
  }
}

typedef Corners = ({
  math.Point<double> topLeft,
  math.Point<double> topRight,
  math.Point<double> bottomLeft,
  math.Point<double> bottomRight,
});

/// How a card lies in the frame.
enum CardPlace { none, tooFar, tooClose, askew, inPlace }

CardPlace placeInFrame(Corners? card, math.Rectangle<double> frame) {
  if (card == null) return CardPlace.none;
  final (:topLeft, :topRight, :bottomLeft, :bottomRight) = card;
  final width =
      (topLeft.distanceTo(topRight) + bottomLeft.distanceTo(bottomRight)) / 2;
  if (width < frame.width * .74) return CardPlace.tooFar;
  if (width > frame.width * 1.06) return CardPlace.tooClose;
  double slope(math.Point<double> a, math.Point<double> b) =>
      ((b.y - a.y) / (b.x - a.x)).abs();
  if (math.max(slope(topLeft, topRight), slope(bottomLeft, bottomRight)) >
      .18) {
    return CardPlace.askew;
  }
  final x = (topLeft.x + topRight.x + bottomLeft.x + bottomRight.x) / 4;
  final y = (topLeft.y + topRight.y + bottomLeft.y + bottomRight.y) / 4;
  final offX = (x - frame.left - frame.width / 2).abs();
  final offY = (y - frame.top - frame.height / 2).abs();
  if (math.max(offX, offY) > frame.width * .1) return CardPlace.none;
  return CardPlace.inPlace;
}

/// Finds the edges of a card that lies about where [frame] is, or null.
///
/// Each side of the card is the straight line near that side of the frame along
/// which the brightness changes most often. The four lines together must have
/// the proportions of a card, so print and patterns do not count.
Corners? findCard(GreyImage image, math.Rectangle<double> frame) {
  final outward = (frame.height * .16).round();
  final inward = (frame.height * .32).round();
  List<_Line> side(
    double length,
    (double, double) Function(double along, double depth) at,
  ) => _lines(image, length, outward, inward, at);
  final f = frame;
  final top = side(f.width, (a, d) => (f.left + a, f.top + d));
  final bottom = side(f.width, (a, d) => (f.left + a, f.bottom - d));
  final left = side(f.height, (a, d) => (f.left + d, f.top + a));
  final right = side(f.height, (a, d) => (f.right - d, f.top + a));

  Corners? best;
  var bestScore = 0.0;
  for (final t in top) {
    for (final b in bottom) {
      for (final l in left) {
        for (final r in right) {
          math.Point<double> corner(_Line row, _Line column, bool e, bool s) {
            // Both lines are nearly straight, so this settles at once.
            var x = 0.0, y = 0.0;
            for (var i = 0; i < 3; i++) {
              final dx = column.at((s ? f.height - y : y) / f.height);
              x = dx;
              final dy = row.at((e ? f.width - x : x) / f.width);
              y = dy;
            }
            return math.Point(
              e ? f.right - x : f.left + x,
              s ? f.bottom - y : f.top + y,
            );
          }

          final corners = (
            topLeft: corner(t, l, false, false),
            topRight: corner(t, r, true, false),
            bottomLeft: corner(b, l, false, true),
            bottomRight: corner(b, r, true, true),
          );
          final up = corners.topLeft.distanceTo(corners.topRight);
          final down = corners.bottomLeft.distanceTo(corners.bottomRight);
          final shape = _unlikeCard(corners, image.width, image.height);
          if (shape > .16) continue;
          final score =
              t.strength +
              b.strength +
              l.strength +
              r.strength -
              shape * 4 +
              // The outer edge rather than a border printed on the card.
              (up + down) / 2 / f.width;
          if (score > bestScore) {
            best = corners;
            bestScore = score;
          }
        }
      }
    }
  }
  return best;
}

/// How far the four corners are from those of a card, 0 for an exact match.
///
/// From an angle a card looks like an uneven quadrilateral. With the angle of
/// view of a phone's main camera, its true proportions and right angles can be
/// worked out from the corners.
double _unlikeCard(Corners corners, int width, int height) {
  final focal = .77 * math.max(width, height);
  (double, double) seen(math.Point<double> corner) =>
      ((corner.x - width / 2) / focal, (corner.y - height / 2) / focal);
  final (ax, ay) = seen(corners.topLeft);
  final (bx, by) = seen(corners.topRight);
  final (cx, cy) = seen(corners.bottomLeft);
  final (dx, dy) = seen(corners.bottomRight);
  final sx = ax - bx + dx - cx, sy = ay - by + dy - cy;
  final divisor = (bx - dx) * (cy - dy) - (by - dy) * (cx - dx);
  if (divisor == 0) return double.infinity;
  final g = (sx * (cy - dy) - sy * (cx - dx)) / divisor;
  final h = ((bx - dx) * sy - (by - dy) * sx) / divisor;
  // The directions of the long and the short side in space.
  final (ux, uy, uz) = (bx - ax + g * bx, by - ay + g * by, g);
  final (vx, vy, vz) = (cx - ax + h * cx, cy - ay + h * cy, h);
  final long = math.sqrt(ux * ux + uy * uy + uz * uz);
  final short = math.sqrt(vx * vx + vy * vy + vz * vz);
  if (long == 0 || short == 0) return double.infinity;
  final skew = (ux * vx + uy * vy + uz * vz) / (long * short);
  return math.log(long / short / cardRatio).abs() + skew.abs();
}

/// The part of the frame, from 0 to 1, where a lamp blinds the camera.
double glare(GreyImage image, math.Rectangle<double> frame) {
  var bright = 0, count = 0;
  final left = math.max(0, frame.left.round());
  final right = math.min(image.width, frame.right.round());
  final bottom = math.min(image.height, frame.bottom.round());
  for (var y = math.max(0, frame.top.round()); y < bottom; y += 3) {
    for (var x = left; x < right; x += 3) {
      if (image.bytes[y * image.width + x] >= 252) bright++;
      count++;
    }
  }
  return count == 0 ? 0 : bright / count;
}

/// What lies in [frame], in 16 by 10 squares; only for [sameLook].
Float64List look(GreyImage image, math.Rectangle<double> frame) {
  const cols = 16, rows = 10;
  final sums = Float64List(cols * rows);
  // Without the outer part, where the table shows.
  final left = frame.left + frame.width * .1;
  final top = frame.top + frame.height * .1;
  final width = frame.width * .8, height = frame.height * .8;
  for (var y = 0; y < rows * 6; y++) {
    final row = (top + (y + .5) / (rows * 6) * height).floor();
    for (var x = 0; x < cols * 6; x++) {
      final column = (left + (x + .5) / (cols * 6) * width).floor();
      sums[y ~/ 6 * cols + x ~/ 6] +=
          image.bytes[row.clamp(0, image.height - 1) * image.width +
              column.clamp(0, image.width - 1)] /
          36;
    }
  }
  return sums;
}

/// How much two looks differ, in steps of brightness.
double lookChange(Float64List a, Float64List b) {
  var sum = 0.0;
  for (var i = 0; i < a.length; i++) {
    sum += (a[i] - b[i]).abs();
  }
  return sum / a.length;
}

/// Whether two looks can be the same side of a card, whatever the light.
bool sameLook(Float64List a, Float64List b) {
  double mean(Float64List values) =>
      values.reduce((x, y) => x + y) / values.length;
  final meanA = mean(a), meanB = mean(b);
  var both = 0.0, spreadA = 0.0, spreadB = 0.0;
  for (var i = 0; i < a.length; i++) {
    both += (a[i] - meanA) * (b[i] - meanB);
    spreadA += math.pow(a[i] - meanA, 2);
    spreadB += math.pow(b[i] - meanB, 2);
  }
  // Too plain to tell.
  if (math.min(spreadA, spreadB) < a.length * 9) return true;
  return both > .55 * math.sqrt(spreadA * spreadB);
}

/// How sharp the picture is inside [frame]; only for comparing pictures of the
/// same scene.
double sharpness(GreyImage image, math.Rectangle<double> frame) {
  var sum = 0, count = 0;
  final left = math.max(0, frame.left.round());
  final right = math.min(image.width - 2, frame.right.round());
  final bottom = math.min(image.height, frame.bottom.round());
  for (var y = math.max(0, frame.top.round()); y < bottom; y += 3) {
    final row = y * image.width;
    for (var x = left; x < right; x++) {
      final change = image.bytes[row + x + 2] - image.bytes[row + x];
      sum += change * change;
      count++;
    }
  }
  return count == 0 ? 0 : sum / count;
}

/// A line near one side of the frame: its distance inwards from that side at
/// both ends, and how much of it is seen, from 0 to 1.
class _Line {
  const _Line(this.from, this.to, this.strength);

  final double from;
  final double to;
  final double strength;

  double at(double part) => from + (to - from) * part;
}

List<_Line> _lines(
  GreyImage image,
  double length,
  int outward,
  int inward,
  (double, double) Function(double along, double depth) at,
) {
  // The corners of a card are round, so they do not count.
  const samples = 40, reach = 9;
  final depths = outward + inward + 1;
  double part(int s) => .1 + .8 * s / (samples - 1);
  final clear = [
    for (var s = 0; s < samples; s++)
      () {
        // Sums of the brightness along a line that crosses the side.
        final sums = Float64List(depths + 2 * reach + 1);
        for (var i = 0; i < depths + 2 * reach; i++) {
          final (x, y) = at(length * part(s), (i - reach - outward).toDouble());
          final px = x.round().clamp(0, image.width - 1);
          final py = y.round().clamp(0, image.height - 1);
          sums[i + 1] = sums[i] + image.bytes[py * image.width + px];
        }
        double mean(int from, int to) => (sums[to] - sums[from]) / (to - from);
        return Float64List.fromList([
          for (var i = reach; i < depths + reach; i++)
            // A sudden change that stays; a printed line has the same
            // brightness on both sides.
            () {
              final sudden = mean(i + 1, i + 4) - mean(i - 3, i);
              final lasting =
                  mean(i + 2, i + reach) - mean(i - reach + 1, i - 1);
              if (sudden * lasting <= 0) return 0.0;
              return sudden.sign *
                  math.min(1, math.min(sudden.abs() / 6, lasting.abs() / 4));
            }(),
        ]);
      }(),
  ];

  // How much of a line is seen. From light to dark or the other way round, but
  // the same everywhere along it.
  double seen(double from, double to) {
    var sum = 0.0;
    for (var s = 0; s < samples; s++) {
      final depth = from + (to - from) * part(s);
      final before = depth.floor().clamp(0, depths - 1);
      final after = math.min(depths - 1, before + 1);
      final rest = depth - before;
      sum += clear[s][before] * (1 - rest) + clear[s][after] * rest;
    }
    return sum.abs() / samples;
  }

  // Steep enough for a card seen from an angle.
  final steepest = (depths * .7).round();
  final found = <_Line>[];
  for (var from = 0; from < depths; from += 2) {
    final last = math.min(depths - 1, from + steepest);
    for (var to = math.max(0, from - steepest); to <= last; to += 2) {
      final strength = seen(from + .5, to + .5);
      if (strength >= .5) {
        found.add(_Line(from.toDouble(), to.toDouble(), strength));
      }
    }
  }
  found.sort((a, b) => b.strength.compareTo(a.strength));
  // The clearest of every group of neighbours.
  final apart = <_Line>[];
  for (final line in found) {
    if (apart.every(
      (other) => (other.from + other.to - line.from - line.to).abs() > 12,
    )) {
      apart.add(line);
      if (apart.length == 5) break;
    }
  }
  return [
    for (final line in apart)
      if (_centred(line, seen, depths) case final exact
          when exact.strength >= .55)
        _Line(exact.from - outward, exact.to - outward, exact.strength),
  ];
}

/// The middle of the range in which a line is seen about equally well.
_Line _centred(
  _Line line,
  double Function(double from, double to) seen,
  int depths,
) {
  var from = 0.0, to = 0.0, weight = 0.0, best = 0.0;
  for (var a = -3.0; a <= 3; a++) {
    for (var b = -3.0; b <= 3; b++) {
      final f = line.from + a, t = line.to + b;
      if (f < 0 || t < 0 || f > depths - 1 || t > depths - 1) continue;
      final strength = seen(f, t);
      best = math.max(best, strength);
      final share = math.pow(strength, 8).toDouble();
      from += f * share;
      to += t * share;
      weight += share;
    }
  }
  return _Line(from / weight, to / weight, best);
}

/// Cuts the card out of a photo along its edges, as if seen from straight above.
/// Without visible edges, the area of the frame is taken.
img.Image cutCard(img.Image photo, CardFrame frame) {
  final smallHeight = smallHeightFor(frame);
  final small = img.copyResize(
    photo,
    width: (photo.width / photo.height * smallHeight).round(),
    height: smallHeight,
    interpolation: img.Interpolation.average,
  );
  final grey = GreyImage(
    Uint8List.fromList([
      for (final pixel in small) pixel.luminance.round().clamp(0, 255),
    ]),
    small.width,
    small.height,
  );
  final rough = roughCorners(grey, frame, photo.height / smallHeight);
  final view = CardView(rough);
  final corners = exactCorners(rough, photo.width, photo.height, (x, y) {
    final at = view.at(x / _wide, y / _high);
    final pixel = photo.getPixel(
      at.x.round().clamp(0, photo.width - 1),
      at.y.round().clamp(0, photo.height - 1),
    );
    return (pixel.r.toInt(), pixel.g.toInt(), pixel.b.toInt());
  });
  final target = cutWidth(rough);
  return cutOut(photo, corners, target, (target / cardRatio).round());
}

/// How high the small copy of a photo is in which the card is looked for.
int smallHeightFor(CardFrame frame) => (420 / frame.width).round();

/// How wide the cut out card becomes. Enough for 500 dots per inch; more only
/// makes everything slower.
int cutWidth(List<img.Point> corners) {
  double side(int a, int b) => math.sqrt(
    math.pow(corners[a].x - corners[b].x, 2) +
        math.pow(corners[a].y - corners[b].y, 2),
  );
  return math.min(1700, (side(0, 1) + side(2, 3)) / 2).round();
}

/// About where the corners of the card are in a photo that is [scale] times as
/// large as [grey], in the order of [CardView].
List<img.Point> roughCorners(GreyImage grey, CardFrame frame, double scale) {
  final place = frame.on(grey.width, grey.height);
  final card =
      findCard(grey, place) ??
      (
        topLeft: place.topLeft,
        topRight: place.topRight,
        bottomLeft: place.bottomLeft,
        bottomRight: place.bottomRight,
      );
  return [
    for (final corner in [
      card.topLeft,
      card.topRight,
      card.bottomLeft,
      card.bottomRight,
    ])
      img.Point(corner.x * scale, corner.y * scale),
  ];
}

// The unit of length around a card: a thousandth of its width.
const _wide = 1000, _high = 631;

/// How far from the rough edge the exact one is looked for. Further outwards,
/// because a stripe on the card can look like its edge.
const _outward = 130, _inward = 110;

/// How far around the card [exactCorners] looks, in thousandths of its width.
const _around = _outward + 10;

/// The card with some of the table around it, one pixel for each thousandth of
/// its width: what has to be cut out of the photo for [exactCornersIn].
({List<img.Point> corners, int width, int height}) surroundings(
  List<img.Point> corners,
) {
  final view = CardView(corners);
  img.Point at(int x, int y) {
    final seen = view.at(x / _wide, y / _high);
    return img.Point(seen.x, seen.y);
  }

  const width = _wide + 2 * _around, height = _high + 2 * _around;
  const right = width - 1 - _around, bottom = height - 1 - _around;
  return (
    corners: [
      at(-_around, -_around),
      at(right, -_around),
      at(-_around, bottom),
      at(right, bottom),
    ],
    width: width,
    height: height,
  );
}

/// The usual red, green and blue of the table around the card in the
/// [surroundings], or null when it is too dark or too bright to tell.
List<int>? tableColour(Uint8List rgba) {
  const width = _wide + 2 * _around, height = _high + 2 * _around;
  const strip = 40;
  final counts = [for (var c = 0; c < 3; c++) Int32List(256)];
  var count = 0;
  for (var y = 0; y < height; y += 3) {
    final whole = y < strip || y >= height - strip;
    for (var x = 0; x < width; x += 3) {
      if (!whole && x >= strip && x < width - strip) continue;
      final i = (y * width + x) * 4;
      for (var c = 0; c < 3; c++) {
        counts[c][rgba[i + c]]++;
      }
      count++;
    }
  }
  final table = [
    for (final values in counts)
      () {
        var value = 0;
        for (var seen = values[0]; seen * 2 < count; seen += values[value]) {
          value++;
        }
        return value;
      }(),
  ];
  return table.every((c) => c > 24 && c < 245) ? table : null;
}

/// [exactCorners] from the red, green, blue and alpha of the [surroundings].
List<img.Point> exactCornersIn(
  Uint8List rgba,
  List<img.Point> corners,
  int photoWidth,
  int photoHeight,
) {
  const width = _wide + 2 * _around, height = _high + 2 * _around;
  return exactCorners(corners, photoWidth, photoHeight, (x, y) {
    final column = (x.round() + _around).clamp(0, width - 1);
    final row = (y.round() + _around).clamp(0, height - 1);
    final i = (row * width + column) * 4;
    return (rgba[i], rgba[i + 1], rgba[i + 2]);
  });
}

/// Moves roughly known [corners] to where the edges of the card really are, by
/// looking closely and in colour. An edge that cannot be seen stays. [seen]
/// gives the red, green and blue at a place in thousandths of the card's width.
///
/// Stripes and tables have straight edges too. As in [findCard], the four edges
/// together must have the proportions of a card in a photo of [photoWidth] by
/// [photoHeight].
List<img.Point> exactCorners(
  List<img.Point> corners,
  int photoWidth,
  int photoHeight,
  (int, int, int) Function(double x, double y) seen,
) {
  const wide = _wide, high = _high;
  final view = CardView(corners);
  final table = _Table(seen);
  final top = _exactEdges(wide, table, (a, d) => seen(a, d));
  final bottom = _exactEdges(wide, table, (a, d) => seen(a, high - d));
  final left = _exactEdges(high, table, (a, d) => seen(d, a));
  final right = _exactEdges(high, table, (a, d) => seen(wide - d, a));

  math.Point<double> corner(
    _Line row,
    _Line column,
    double inside, {
    bool r = false,
    bool b = false,
  }) {
    var x = 0.0, y = 0.0;
    for (var i = 0; i < 3; i++) {
      final dx = column.at(y / high) + inside;
      x = r ? wide - dx : dx;
      final dy = row.at(x / wide) + inside;
      y = b ? high - dy : dy;
    }
    final at = view.at(x / wide, y / high);
    return math.Point(at.x, at.y);
  }

  Corners card(_Line t, _Line b, _Line l, _Line r, double inside) => (
    topLeft: corner(t, l, inside),
    topRight: corner(t, r, inside, r: true),
    bottomLeft: corner(b, l, inside, b: true),
    bottomRight: corner(b, r, inside, r: true, b: true),
  );

  // Rather the outer one of two similar edges: the card, not its print.
  double worth(_Line line) => line.strength - (line.from + line.to) / 2 * .003;

  var best = (top.first, bottom.first, left.first, right.first);
  var bestScore = double.negativeInfinity;
  for (final t in top) {
    for (final b in bottom) {
      for (final l in left) {
        for (final r in right) {
          final shape = _unlikeCard(
            card(t, b, l, r, 0),
            photoWidth,
            photoHeight,
          );
          final score = worth(t) + worth(b) + worth(l) + worth(r) - shape * 10;
          if (score > bestScore) {
            best = (t, b, l, r);
            bestScore = score;
          }
        }
      }
    }
  }

  // Slightly inside, so that no line of the table stays.
  final (t, b, l, r) = best;
  final found = card(t, b, l, r, 2);
  return [
    for (final corner in [
      found.topLeft,
      found.topRight,
      found.bottomLeft,
      found.bottomRight,
    ])
      img.Point(corner.x, corner.y),
  ];
}

/// What the table around the card looks like. The grain of wood and the shadow
/// beside a card make lines that are as clear as the edge of the card.
class _Table {
  _Table(this._seen) {
    const out = _outward - 5;
    for (var step = 0; step < 30; step += 3) {
      final d = (step - out).toDouble();
      for (var a = 0.0; a <= 1; a += .02) {
        _add(a * _wide, d);
        _add(a * _wide, _high - d);
        _add(d, a * _high);
        _add(_wide - d, a * _high);
      }
    }
    for (var c = 0; c < 3; c++) {
      _usual[c] /= _count;
      _spread[c] = math.sqrt(
        math.max(0, _spread[c] / _count - _usual[c] * _usual[c]),
      );
    }
  }

  final (int, int, int) Function(double x, double y) _seen;
  final _usual = Float64List(3), _spread = Float64List(3);
  var _count = 0;

  void _add(double x, double y) {
    final (r, g, b) = _seen(x, y);
    for (final (c, value) in [r, g, b].indexed) {
      _usual[c] += value;
      _spread[c] += value * value;
    }
    _count++;
  }

  /// How much speaks against [line] being the edge of the card, from 0 to 1,
  /// because the table goes on inside of it.
  double doubt(
    _Line line,
    int length,
    (int, int, int) Function(double along, double depth) at,
  ) {
    // A plain table has no lines, and a card of the same colour may lie on it.
    final grain = ((_spread.reduce(math.max) - 6) / 6).clamp(0.0, 1.0);
    const samples = 40;
    var table = 0, shadow = 0;
    for (var s = 0; s < samples; s++) {
      final part = .1 + .8 * s / (samples - 1);
      final along = length * part, depth = line.at(part);
      List<double> mean(int from, int to) {
        final sum = [0.0, 0.0, 0.0];
        for (var d = from; d < to; d++) {
          final (r, g, b) = at(along, depth + d);
          sum[0] += r;
          sum[1] += g;
          sum[2] += b;
        }
        return [for (final value in sum) value / (to - from)];
      }

      final inside = mean(3, 11);
      var same = true;
      for (var c = 0; c < 3; c++) {
        final apart = (inside[c] - _usual[c]).abs();
        if (apart > 1.5 * _spread[c] + 8) same = false;
      }
      if (same) table++;
      if (_isShadow(mean(3, 7))) {
        // A shadow ends at the card, which is brighter.
        for (var d = 7; d < 40; d += 3) {
          final further = mean(d, d + 4);
          if (further.reduce(math.max) > inside.reduce(math.max) + 50) {
            shadow++;
            break;
          }
        }
      }
    }
    return math.max(
      grain * .8 * table / samples,
      shadow > samples * .6 ? .4 : 0,
    );
  }

  /// The colour of the table, only darker.
  bool _isShadow(List<double> colour) {
    final light =
        colour.reduce((a, b) => a + b) / _usual.reduce((a, b) => a + b);
    if (light > .8) return false;
    for (var c = 0; c < 3; c++) {
      if ((colour[c] - light * _usual[c]).abs() > 14) return false;
    }
    return true;
  }
}

/// The clearest straight edges near one side of the card, in distance inwards
/// from that side, with a strength from 0 to 1. The side as it is comes last,
/// for when nothing is seen.
List<_Line> _exactEdges(
  int length,
  _Table table,
  (int, int, int) Function(double along, double depth) at,
) {
  const samples = 60, near = 4;
  const depths = _outward + _inward + 1;
  double part(int s) => .08 + .84 * s / (samples - 1);
  // For every place along the side and every depth, how much each colour
  // changes from outside to inside.
  final changes = [
    for (var c = 0; c < 3; c++)
      [for (var s = 0; s < samples; s++) Float64List(depths)],
  ];
  for (var s = 0; s < samples; s++) {
    final sums = [
      for (var c = 0; c < 3; c++) Float64List(depths + 2 * near + 1),
    ];
    for (var i = 0; i < depths + 2 * near; i++) {
      final (r, g, b) = at(length * part(s), (i - near - _outward).toDouble());
      sums[0][i + 1] = sums[0][i] + r;
      sums[1][i + 1] = sums[1][i] + g;
      sums[2][i + 1] = sums[2][i] + b;
    }
    for (var c = 0; c < 3; c++) {
      for (var d = 0; d < depths; d++) {
        final i = d + near;
        final inner = sums[c][i + near + 1] - sums[c][i + 1];
        final outer = sums[c][i] - sums[c][i - near];
        changes[c][s][d] = (inner - outer) / near;
      }
    }
  }

  // Limited, so that a few letters do not outweigh a faint long edge. But then
  // a clear edge is equally strong a little beside itself.
  double strength(double from, double to, {double limit = 25, int step = 1}) {
    var best = 0.0;
    for (final change in changes) {
      var sum = 0.0;
      for (var s = 0; s < samples; s += step) {
        final depth = (from + (to - from) * part(s) + _outward + .5).toInt();
        final value = change[s][depth.clamp(0, depths - 1)];
        sum += value > limit ? limit : (value < -limit ? -limit : value);
      }
      best = math.max(best, sum.abs() / samples * step);
    }
    return best;
  }

  final all = <_Line>[];
  for (var f = -_outward; f <= _inward; f += 2) {
    final last = math.min(_inward, f + 50);
    for (var t = math.max(-_outward, f - 50); t <= last; t += 2) {
      final found = strength(f.toDouble(), t.toDouble(), step: 3);
      if (found >= 3) all.add(_Line(f.toDouble(), t.toDouble(), found));
    }
  }
  all.sort((a, b) => b.strength.compareTo(a.strength));
  // The clearest of every group of neighbours, then to half a unit.
  final apart = <_Line>[];
  for (final line in all) {
    if (apart.length == 8) break;
    if (apart.any(
      (other) => (other.from + other.to - line.from - line.to).abs() < 16,
    )) {
      continue;
    }
    apart.add(line);
  }
  return [
    for (final line in apart)
      () {
        var best = const _Line(0, 0, 0);
        for (var a = -5.0; a <= 5; a += .5) {
          for (var b = -5.0; b <= 5; b += .5) {
            final f = line.from + a, t = line.to + b;
            final found = strength(f, t, limit: 100, step: 2);
            if (found > best.strength) best = _Line(f, t, found);
          }
        }
        // From a certain clearness on, edges are equally good.
        final clear = math.min(1.0, line.strength / 12);
        final doubt = table.doubt(best, length, at);
        // A line that touches a much clearer one at one end is that one, askew.
        final askew = apart.any((other) {
          final ends = [
            (other.from - line.from).abs(),
            (other.to - line.to).abs(),
          ];
          return other.strength > line.strength * 1.7 &&
              ends.reduce(math.min) < 10 &&
              ends.reduce(math.max) < 50;
        });
        return _Line(best.from, best.to, clear - doubt - (askew ? .3 : 0));
      }(),
    const _Line(0, 0, 0),
  ];
}
