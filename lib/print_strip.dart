import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'card_fixer.dart';

/// Takes away a strip of the table that was left inside of the [corners] at one
/// side, because a line in the wood was taken for the edge of the photo.
///
/// [rgba] is the photo of [width] by [height] between the corners, with
/// [margin] more pixels of the table on every side.
List<img.Point> withoutTable(
  Uint8List rgba,
  int width,
  int height,
  int margin,
  List<img.Point> corners,
) {
  final row = width + 2 * margin;
  int at(int x, int y) => ((y + margin) * row + x + margin) * 4;
  final sides = [
    _stripOf(rgba, width, height, margin, (a, d) => at(a, d)),
    _stripOf(rgba, width, height, margin, (a, d) => at(a, height - 1 - d)),
    _stripOf(rgba, height, width, margin, (a, d) => at(d, a)),
    _stripOf(rgba, height, width, margin, (a, d) => at(width - 1 - d, a)),
  ];
  if (sides.every((side) => side == null)) return corners;
  const more = 2.0;
  double depth(int side, double part) => switch (sides[side]) {
    null => 0,
    (:final from, :final to) => from + (to - from) * part + more,
  };
  final view = CardView(corners);
  img.Point corner(bool right, bool low) {
    var x = right ? width.toDouble() : 0.0, y = low ? height.toDouble() : 0.0;
    for (var i = 0; i < 3; i++) {
      final dx = depth(right ? 3 : 2, y / height);
      final dy = depth(low ? 1 : 0, x / width);
      x = right ? width - dx : dx;
      y = low ? height - dy : dy;
    }
    final seen = view.at(x / width, y / height);
    return img.Point(seen.x, seen.y);
  }

  return [
    corner(false, false),
    corner(true, false),
    corner(false, true),
    corner(true, true),
  ];
}

/// Where the photo begins, by its distance from one side at both ends, when
/// there is still table before it.
({double from, double to})? _stripOf(
  Uint8List rgba,
  int length,
  int across,
  int margin,
  int Function(int along, int depth) at,
) {
  // Whole pieces of the side are compared: single places of a grained table
  // differ too much from each other.
  const pieces = 24, beside = 10, first = 6;
  final deepest = math.min(110, across ~/ 4);
  final outer = margin - 3;
  final depths = outer + deepest + beside + 2;
  double part(int p) => (p + .5) / pieces;
  // Sums of brightness and twice the colours, from outside inwards.
  final sums = [
    for (var p = 0; p < pieces; p++)
      [for (var c = 0; c < 3; c++) Float64List(depths + 1)],
  ];
  for (var p = 0; p < pieces; p++) {
    final from = (length * p / pieces).round() + 2;
    final to = math.max(from + 1, (length * (p + 1) / pieces).round() - 2);
    for (var i = 0; i < depths; i++) {
      var r = 0, g = 0, b = 0, count = 0;
      for (var a = from; a < to; a += 2) {
        final k = at(a, i - outer);
        r += rgba[k];
        g += rgba[k + 1];
        b += rgba[k + 2];
        count++;
      }
      final light = (r * .3 + g * .59 + b * .11) / count;
      final values = [
        light,
        (b / count - light) * 1.4,
        (r / count - light) * 1.6,
      ];
      for (var c = 0; c < 3; c++) {
        sums[p][c][i + 1] = sums[p][c][i] + values[c];
      }
    }
  }
  // The mean between two depths.
  double mean(int p, int c, int from, int to) =>
      (sums[p][c][to + outer] - sums[p][c][from + outer]) / (to - from);
  double apart(int p, int a, int b, int c, int d) {
    var most = 0.0;
    for (var k = 0; k < 3; k++) {
      most = math.max(most, (mean(p, k, a, b) - mean(p, k, c, d)).abs());
    }
    return most;
  }

  // How much the table differs from itself out there.
  final own = [
    for (var p = 0; p < pieces; p++)
      apart(p, -outer, -outer ~/ 2 - 1, -outer ~/ 2, -2),
  ]..sort();
  final like = math.min(14.0, math.max(7.0, own[pieces * 3 ~/ 4] * 1.3));

  // What each piece says about an edge at each depth. Of several places that
  // are clear enough, the one with the largest step is the edge.
  double edgeAt(int p, int d) {
    if (apart(p, 1, d - 1, -outer, -2) > like) return 0;
    final step = apart(
      p,
      d + 1,
      d + 1 + beside,
      d - math.min(d, beside),
      d - 1,
    );
    final photo = apart(p, d + 1, d + 1 + beside, -outer, -2);
    return _share(step, like) *
        _share(photo, like) *
        (1 + math.min(step, 80) / 400);
  }

  final isEdge = [
    for (var p = 0; p < pieces; p++)
      Float64List.fromList([
        for (var d = 0; d <= deepest; d++) d < first ? 0 : edgeAt(p, d),
      ]),
  ];
  ({double from, double to})? best;
  var most = .6;
  for (var f = first; f <= deepest; f++) {
    for (var t = math.max(first, f - 30); t <= math.min(deepest, f + 30); t++) {
      var sum = 0.0;
      for (var p = 0; p < pieces; p++) {
        sum += isEdge[p][(f + (t - f) * part(p)).round()];
      }
      final worth = sum / pieces;
      if (worth > most) {
        most = worth;
        best = (from: f.toDouble(), to: t.toDouble());
      }
    }
  }
  return best;
}

/// From 0 for no difference that means anything to 1 for a clear one.
double _share(double apart, double like) =>
    ((apart - like * .7) / (like * .8)).clamp(0.0, 1.0);
