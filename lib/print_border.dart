import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'card_fixer.dart';

/// How many units the longer side of the flat photo has in here.
const _long = 1000;

/// So much of the longer side can be white border; instant pictures have a wide
/// one at one side.
const _deepest = 260;

/// How close to its line the end of the border has to be.
const _near = 3;

/// The size in which [withoutBorder] needs the photo, for its proportions.
({int width, int height}) borderView(double ratio) => ratio >= 1
    ? (width: _long, height: (_long / ratio).round())
    : (width: (_long * ratio).round(), height: _long);

typedef _Side = ({double from, double to, double hits, double early});

/// Moves the [corners] of a photo inwards past the white border of the paper,
/// if it has one. [rgba] is the photo between them in the size of [borderView].
List<img.Point> withoutBorder(
  Uint8List rgba,
  int width,
  int height,
  List<img.Point> corners,
) {
  final sides = [
    _borderOf(
      rgba,
      width,
      math.min(_deepest, height ~/ 3),
      (a, d) => (d * width + a) * 4,
    ),
    _borderOf(
      rgba,
      width,
      math.min(_deepest, height ~/ 3),
      (a, d) => ((height - 1 - d) * width + a) * 4,
    ),
    _borderOf(
      rgba,
      height,
      math.min(_deepest, width ~/ 3),
      (a, d) => (a * width + d) * 4,
    ),
    _borderOf(
      rgba,
      height,
      math.min(_deepest, width ~/ 3),
      (a, d) => (a * width + width - 1 - d) * 4,
    ),
  ];
  double middle(_Side side) => (side.from + side.to) / 2;
  final clear = [
    for (final side in sides)
      if (side.hits >= .5 && side.early < .2) middle(side),
  ]..sort();
  // A white wall in the picture is no border: that goes around the photo.
  if (clear.length < 2) return corners;
  final usual = clear[(clear.length - 1) ~/ 2];
  var seen = 0;
  final cuts = <_Side?>[];
  for (final side in sides) {
    final isClear = side.hits >= .5 && side.early < .2;
    // Where the sky is as light as the paper, only a part of the line shows.
    final isLikely =
        side.hits >= .15 &&
        side.early < .2 &&
        (middle(side) - usual).abs() < math.max(8, usual * .35);
    if (isClear || isLikely) seen++;
    cuts.add(isClear || isLikely ? side : null);
  }
  // On a light table, the edges can have been taken from the picture itself at
  // some sides already. Then the others have to be very clear.
  final isRest =
      seen == 2 &&
      clear.last - clear.first < math.max(8, usual * .35) &&
      sides.where((side) => side.hits >= .8 && side.early < .1).length == 2;
  if (seen < 3 && !isRest) return corners;

  // A little further, because the border never ends quite sharply.
  const more = 3.0;
  double depth(int side, double part) {
    final cut = cuts[side];
    return cut == null ? 0 : cut.from + (cut.to - cut.from) * part + more;
  }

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

/// The line at which the even, light paper ends along one side. [hits] is the
/// part of the places where it does, [early] where it ends before.
_Side _borderOf(
  Uint8List rgba,
  int length,
  int depths,
  int Function(int along, int depth) at,
) {
  const samples = 72, first = 5;
  const none = (from: 0.0, to: 0.0, hits: 0.0, early: 1.0);
  double part(int s) => .06 + .88 * s / (samples - 1);
  final ends = Float64List(samples);
  final paper = [for (var s = 0; s < samples; s++) Float64List(3)];
  final all = <List<Float64List>>[];
  for (var s = 0; s < samples; s++) {
    final along = (length * part(s)).round().clamp(2, length - 3);
    final colours = [for (var c = 0; c < 3; c++) Float64List(depths)];
    for (var d = 0; d < depths; d++) {
      for (var beside = -2; beside <= 2; beside++) {
        final from = at(along + beside, d);
        for (var c = 0; c < 3; c++) {
          colours[c][d] += rgba[from + c] / 5;
        }
      }
    }
    all.add(colours);
    for (var c = 0; c < 3; c++) {
      for (var d = first; d < first + 4; d++) {
        paper[s][c] += colours[c][d] / 4;
      }
    }
  }
  // What is seen along the whole side is the paper.
  final usual = [
    for (var c = 0; c < 3; c++)
      ([for (final colour in paper) colour[c]]..sort())[samples ~/ 2],
  ];
  final light = usual.reduce(math.max), dark = usual.reduce(math.min);
  if (light < 120 || light - dark > light * .33) return none;
  for (var s = 0; s < samples; s++) {
    bool isPaper(int d) {
      for (var c = 0; c < 3; c++) {
        // Light falls unevenly, but only slowly so.
        final here = (all[s][c][d - 1] + all[s][c][d] + all[s][c][d + 1]) / 3;
        if ((here - paper[s][c]).abs() > 15) return false;
      }
      return true;
    }

    final like = [for (var c = 0; c < 3; c++) (paper[s][c] - usual[c]).abs()]
        .reduce(math.max);
    if (like > 45) continue;
    var d = first;
    while (d < depths - 1 && isPaper(d)) {
      d++;
    }
    ends[s] = d >= depths - 1 ? double.infinity : d.toDouble();
  }

  var best = none;
  var most = 0.0;
  for (var f = first + 1; f < depths; f++) {
    for (
      var t = math.max(first + 1, f - 16);
      t <= math.min(depths - 1, f + 16);
      t++
    ) {
      var hits = 0, early = 0;
      for (var s = 0; s < samples; s++) {
        final off = ends[s] - (f + (t - f) * part(s));
        if (off.abs() <= _near) {
          hits++;
        } else if (off < 0) {
          early++;
        }
      }
      // Of two, the one along the side: with a light sky only a short piece
      // is seen, which does not tell how it runs.
      final worth = (hits - early * .5) / samples - (f - t).abs() * .003;
      if (worth > most) {
        most = worth;
        best = (
          from: f.toDouble(),
          to: t.toDouble(),
          hits: hits / samples,
          early: early / samples,
        );
      }
    }
  }
  if (best.hits == 0) return none;
  // Many lines close to each other fit as well; the middle of the places is
  // the right one.
  final offs = [
    for (var s = 0; s < samples; s++)
      ends[s] - (best.from + (best.to - best.from) * part(s)),
  ].where((off) => off.abs() <= _near).toList();
  final off = offs.reduce((a, b) => a + b) / offs.length;
  return (
    from: best.from + off,
    to: best.to + off,
    hits: best.hits,
    early: best.early,
  );
}
