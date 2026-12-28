import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'page_bend.dart';
import 'page_image.dart';
import 'page_light.dart';

/// Makes a scanned page look like a clean sheet: white paper, no neighbouring
/// page or table at the sides, no edge shadows, and level text lines.
/// Returns null when the page needs none of that, or is not a paper page.
Uint8List? fixPage(Uint8List jpeg) {
  final decoded = img.decodeJpg(jpeg);
  if (decoded == null) return null;
  final fixed = cleanPage(PageImage.fromImage(decoded));
  return fixed == null ? null : img.encodeJpg(fixed.toImage(), quality: 90);
}

/// [fixPage] for a page that is not compressed. May change [page] itself.
PageImage? cleanPage(PageImage page) {
  var paper = PaperLight.find(page);
  if (paper == null) return null;

  // The fold shows best while its shadow is still there.
  var changed = false;
  final small = SmallCopy(page);
  _Cut? left, right;
  if (!paper.isWhite) {
    left = _findFold(small, fromRight: false);
    right = _findFold(small, fromRight: true);
    final single = _cut(page, small.scale, left, right);
    final light = single == null ? null : PaperLight.find(single);
    if (light == null) {
      left = right = null;
    } else {
      page = single!;
      paper = light;
      changed = true;
    }
  }
  // Another scanner's cleanup leaves a grainy strip where a shadow was.
  changed = paper.isWhite && _cleanEdges(page) || changed;
  changed = paper.clean(page) || changed;
  // A dark corner still reaches the border here; past the cut it would not.
  if (left != null || right != null) _clearBorderObjects(page);
  _clearCut(page, small.scale, left, right);
  final cropped = _cropNeighbours(page);
  if (cropped != null) {
    page = cropped;
    changed = true;
  }
  changed = _clearBorderObjects(page) || changed;
  changed = _clearPaleMarks(page) || changed;
  // An edge that is not straight counts as several lines.
  for (var i = 0; i < 4 && _clearSideLines(page); i++) {
    changed = true;
  }
  changed = _clearChips(page) || changed;
  _smoothRim(page);
  final straight = straighten(page);
  if (straight != null) {
    page = straight;
    changed = true;
  }
  final lean = findLean(page.luma(), page.width, page.height);
  if (lean != null) {
    page = _upright(page, lean);
    changed = true;
  }
  return changed ? page : null;
}

// ---------------------------------------------------------------------------
// What lies outside the page

/// The last columns and rows do not fill a pixel of the [SmallCopy], so nothing
/// above has cleaned them. They become like the ones next to them. Otherwise a
/// thin dark line stays, and straightening moves it into the page.
void _smoothRim(PageImage page) {
  final scale = math.max(1, (page.width / 400).round());
  final rgb = page.rgb, w = page.width, h = page.height;
  final right = w ~/ scale * scale, bottom = h ~/ scale * scale;
  for (var y = 0; y < bottom; y++) {
    final from = (y * w + right - 1) * 3;
    for (var i = (y * w + right) * 3; i < (y + 1) * w * 3; i++) {
      rgb[i] = rgb[from + i % 3];
    }
  }
  for (var y = bottom; y < h; y++) {
    rgb.setRange(y * w * 3, (y + 1) * w * 3, rgb, (bottom - 1) * w * 3);
  }
}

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
    var left = sx, right = sx, top = sy, bottom = sy, depth = 0, touching = 0;
    // The columns in which it reaches the very top or bottom of the picture.
    final outermost = <int>{};
    for (var n = 0; n < patch.length; n++) {
      final x = patch[n] % w, y = patch[n] ~/ w;
      left = math.min(left, x);
      right = math.max(right, x);
      top = math.min(top, y);
      bottom = math.max(bottom, y);
      final away = math.min(math.min(x, w - 1 - x), math.min(y, h - 1 - y));
      depth = math.max(depth, away);
      if (away <= near) touching++;
      if (math.min(y, h - 1 - y) <= 1) outermost.add(x);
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
    final high = bottom - top;
    // Taller than any letter, and upright: a piece of the paper's edge.
    final upright =
        high >= w * .028 &&
        right - left < high * .35 &&
        math.min(left, w - 1 - right) <= near;
    final long = high >= w * .06 || right - left >= w * .15 || upright;
    // A crumb in a corner of the picture.
    final corner =
        math.min(left, w - 1 - right) <= near &&
        math.min(top, h - 1 - bottom) <= near &&
        math.max(right - left, high) <= w * .03;
    // A flat wedge of the table near a corner. The top half of a word would
    // have gaps along the border.
    final wide = right - left + 1;
    final wedge =
        wide >= w * .03 &&
        high <= w * .03 &&
        high < wide * .5 &&
        outermost.length >= wide * .8 &&
        math.min(left, w - 1 - right) <= w * .2;
    if (depth >= reach || !(long || corner || wedge)) continue;
    // A printed line across the page only ends at the border.
    final across = right - left > (bottom - top) * 5;
    if (across && depth > near && touching < (right - left) * .3) continue;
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

/// Whitens grey smears close to the border, in place: what is left of a shadow
/// or of the edge of the paper. Writing has dark strokes, so it is kept.
bool _clearPaleMarks(PageImage page) {
  final small = SmallCopy(page);
  final w = small.width, h = small.height, scale = small.scale;
  final zone = (w * .07).round();
  // Every small pixel by its darkest page pixel.
  final darkest = Uint8List(w * h)..fillRange(0, w * h, 255);
  final coloured = Uint8List(w * h);
  bool inside(int x, int y) =>
      math.min(math.min(x, w - 1 - x), math.min(y, h - 1 - y)) >= zone;
  for (var y = 0; y < h * scale; y++) {
    for (var x = 0; x < w * scale; x++) {
      final sx = x ~/ scale, sy = y ~/ scale;
      if (inside(sx, sy)) continue;
      final i = (y * page.width + x) * 3, to = sy * w + sx;
      final r = page.rgb[i], g = page.rgb[i + 1], b = page.rgb[i + 2];
      final low = math.min(r, math.min(g, b));
      if (low < darkest[to]) darkest[to] = low;
      if (math.max(r, math.max(g, b)) - low > 55) coloured[to] = 1;
    }
  }
  final seen = Uint8List(w * h);
  var found = false;
  const gap = 3;
  for (var start = 0; start < seen.length; start++) {
    if (seen[start] != 0 || darkest[start] >= 250) continue;
    final patch = [start];
    seen[start] = 1;
    var pale = true;
    var dark = 0;
    for (var n = 0; n < patch.length; n++) {
      final x = patch[n] % w, y = patch[n] ~/ w;
      final here = darkest[patch[n]];
      if (here < 135 || coloured[patch[n]] != 0) pale = false;
      if (here < 170) dark++;
      for (
        var ny = math.max(0, y - gap);
        ny <= math.min(h - 1, y + gap);
        ny++
      ) {
        for (
          var nx = math.max(0, x - gap);
          nx <= math.min(w - 1, x + gap);
          nx++
        ) {
          // It may go on into the page: then it is something else.
          if (inside(nx, ny)) {
            if (small.luma[ny * w + nx] < 225) pale = false;
            continue;
          }
          final i = ny * w + nx;
          if (seen[i] != 0 || darkest[i] >= 250) continue;
          seen[i] = 1;
          patch.add(i);
        }
      }
    }
    if (!pale || dark > patch.length * .3) continue;
    found = true;
    for (final i in patch) {
      final left = i % w * scale, top = i ~/ w * scale;
      for (var y = top; y < top + scale; y++) {
        final row = (y * page.width + left) * 3;
        page.rgb.fillRange(row, row + scale * 3, 255);
      }
    }
  }
  return found;
}

/// Whitens the thin line that the edge of the paper, or of the pages below it,
/// leaves at the left or right side, in place.
///
/// Nothing stands between such a line and the border, and nothing but white is
/// next to it. The side of a table is joined to lines across, so it is kept.
bool _clearSideLines(PageImage page) {
  final scale = math.max(1, (page.width / 400).round());
  final w = page.width ~/ scale, h = page.height ~/ scale;
  final deep = (w * .055).round(), wide = (w * .04).round();
  final thick = math.max(3, (w * .008).round());
  final shortest = (h * .06).round();
  var found = false;
  for (final fromRight in [false, true]) {
    // Every small pixel by its darkest page pixel: the line may be very thin.
    bool ink(int inward, int y) {
      final x = fromRight ? w - 1 - inward : inward;
      for (var py = y * scale; py < (y + 1) * scale; py++) {
        for (var px = x * scale; px < (x + 1) * scale; px++) {
          if (page.rgb[(py * page.width + px) * 3 + 1] < 215) return true;
        }
      }
      return false;
    }

    final first = Int32List(h)..fillRange(0, h, -1);
    final width = Int32List(h);
    // Rows with something else right next to it, as in writing or a table.
    final beside = Uint8List(h);
    for (var y = 0; y < h; y++) {
      for (var d = 0; d < deep; d++) {
        if (!ink(d, y)) continue;
        var end = d + 1;
        while (end < d + wide && ink(end, y)) {
          end++;
        }
        first[y] = d;
        width[y] = end - d;
        for (var next = end; next < d + wide; next++) {
          if (ink(next, y)) beside[y] = 1;
        }
        break;
      }
    }
    // The straight line that most rows are on.
    var best = 0, bestTop = 0, bestLean = 0.0;
    for (var step = -20; step <= 20; step++) {
      final lean = step * .003;
      final votes = <int, int>{};
      for (var y = 0; y < h; y++) {
        if (first[y] < 0 || width[y] > thick) continue;
        final top = (first[y] - lean * y).round();
        votes[top] = (votes[top] ?? 0) + 1;
      }
      for (final MapEntry(key: top, value: count) in votes.entries) {
        final near = count + (votes[top - 1] ?? 0) + (votes[top + 1] ?? 0);
        if (near <= best) continue;
        best = near;
        bestTop = top;
        bestLean = lean;
      }
    }
    if (best < shortest) continue;
    bool on(int y) =>
        first[y] >= 0 && (first[y] - bestTop - bestLean * y).abs() <= 2;
    final rows = [
      for (var y = 0; y < h; y++)
        if (on(y)) y,
    ];
    // Right at the top and bottom the paper's other edges join in.
    final inner = [
      for (final y in rows)
        if (y > h * .03 && y < h * .97) y,
    ];
    final others = inner.where((y) => beside[y] != 0 || width[y] > thick);
    // A thin line may have gaps. Letters below each other have more of them.
    if (others.length > inner.length * .1 ||
        inner.any((y) => width[y] >= wide) ||
        rows.length < (rows.last - rows.first) * .4) {
      continue;
    }
    found = true;
    for (var y = 0; y < h; y++) {
      if (!on(y) || width[y] > thick) continue;
      final cells = math.min(w, first[y] + width[y] + 1);
      for (var py = y * scale; py < (y + 1) * scale; py++) {
        final from = fromRight ? (w - cells) * scale : 0;
        final to = fromRight ? page.width : cells * scale;
        final row = py * page.width;
        page.rgb.fillRange((row + from) * 3, (row + to) * 3, 255);
      }
    }
  }
  return found;
}

/// Whitens the crumbs that a torn or curled edge of the paper leaves one below
/// the other in the left or right margin, in place.
///
/// Digits are wider than such crumbs, and a pencil line is longer. If anything
/// like that stands in the margin, all of it is kept.
bool _clearChips(PageImage page) {
  final small = SmallCopy(page);
  final w = small.width, h = small.height, scale = small.scale;
  final zone = (w * .18).round();
  var found = false;
  for (final fromRight in [false, true]) {
    // Every small pixel by its darkest page pixel; x counts from the side.
    final darkest = Uint8List(zone * h)..fillRange(0, zone * h, 255);
    for (var y = 0; y < h * scale; y++) {
      for (var x = 0; x < zone * scale; x++) {
        final column = fromRight ? w * scale - 1 - x : x;
        final i = (y * page.width + column) * 3;
        final low = math.min(
          page.rgb[i],
          math.min(page.rgb[i + 1], page.rgb[i + 2]),
        );
        final to = y ~/ scale * zone + x ~/ scale;
        if (low < darkest[to]) darkest[to] = low;
      }
    }
    // The outermost things in the margin, up to the first wide empty strip.
    final empty = List.filled(zone, true);
    for (var i = 0; i < darkest.length; i++) {
      if (darkest[i] < 235) empty[i % zone] = false;
    }
    final outermost = empty.indexOf(false);
    if (outermost < 0) continue;
    final strip = (w * .025).ceil();
    var margin = outermost + 1;
    for (var x = margin; x < zone && x - margin < strip; x++) {
      if (!empty[x]) margin = x + 1;
    }
    // Something wider, or it may go on further inside.
    if (margin + strip > zone) continue;

    final seen = Uint8List(zone * h);
    final crumbs = <int>[];
    var pieces = 0, nearest = zone, furthest = 0;
    var other = false;
    for (var start = 0; start < seen.length && !other; start++) {
      if (start % zone >= margin) continue;
      if (seen[start] != 0 || darkest[start] >= 235) continue;
      final patch = [start];
      seen[start] = 1;
      var left = zone, right = 0, dark = 0;
      final top = start ~/ zone;
      var bottom = top;
      for (var n = 0; n < patch.length; n++) {
        final x = patch[n] % zone, y = patch[n] ~/ zone;
        left = math.min(left, x);
        right = math.max(right, x);
        bottom = math.max(bottom, y);
        if (darkest[patch[n]] < 150) dark++;
        for (var ny = math.max(0, y - 1); ny <= math.min(h - 1, y + 1); ny++) {
          for (
            var nx = math.max(0, x - 1);
            nx <= math.min(zone - 1, x + 1);
            nx++
          ) {
            final i = ny * zone + nx;
            if (seen[i] != 0 || darkest[i] >= 235) continue;
            seen[i] = 1;
            patch.add(i);
          }
        }
      }
      final wide = right - left + 1, high = bottom - top + 1;
      final pale = dark == 0;
      if (right >= margin ||
          wide > w * (pale ? .025 : .012) ||
          (high < wide && wide > 2) ||
          (!pale && high > w * .045)) {
        other = true;
      }
      pieces++;
      nearest = math.min(nearest, left);
      furthest = math.max(furthest, right);
      crumbs.addAll(patch);
    }
    if (other || pieces < 3 || furthest - nearest > w * .04) continue;
    found = true;
    for (final i in crumbs) {
      final x = i % zone, top = i ~/ zone * scale;
      final left = (fromRight ? w - 1 - x : x) * scale;
      for (var y = top; y < top + scale; y++) {
        final row = (y * page.width + left) * 3;
        page.rgb.fillRange(row, row + scale * 3, 255);
      }
    }
  }
  return found;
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
  return _cut(
    page,
    small.scale,
    _findCut(small, fromRight: false),
    _findCut(small, fromRight: true),
  );
}

/// The fold: the page gets darker towards it, and the darkest place is one
/// long, almost upright line from top to bottom.
_Cut? _findFold(SmallCopy small, {required bool fromRight}) {
  final w = small.width, h = small.height;
  int index(int inward, int y) => y * w + (fromRight ? w - 1 - inward : inward);
  int luma(int inward, int y) => small.luma[index(inward, y)];
  final reach = (w * .16).round();
  final firstRow = (h * .04).round(), lastRow = (h * .96).round();
  final rows = (lastRow - firstRow + 1) ~/ 2;
  var bestScore = 6.0;
  _Cut? line;
  for (var top = 3; top < reach; top++) {
    for (
      var bottom = math.max(3, top - 40);
      bottom < math.min(reach, top + 41);
      bottom++
    ) {
      var sum = 0;
      var hits = 0;
      for (var y = firstRow; y < lastRow; y += 2) {
        final x = (top + (bottom - top) * y / h).round();
        final step = luma(x + 2, y) - luma(x - 2, y);
        sum += step.clamp(-12, 12);
        if (step > 0) hits++;
      }
      // Letters are never dark all the way down.
      if (sum / rows > bestScore && hits > rows * .92) {
        bestScore = sum / rows;
        line = (top: top.toDouble(), bottom: bottom.toDouble());
      }
    }
  }
  if (line == null) return null;

  // The middle value over all rows, at a distance from the line.
  final cut = line;
  int usual(num away, int Function(int i) value) {
    final values = [
      for (var y = firstRow; y < lastRow; y += 2)
        value(
          index(
            math.max(
              0,
              (cut.top + (cut.bottom - cut.top) * y / h + away).round(),
            ),
            y,
          ),
        ),
    ]..sort();
    return values[values.length ~/ 2];
  }

  int light(int i) => small.luma[i];
  int colour(int i) {
    final r = small.rgb[i * 3];
    final g = small.rgb[i * 3 + 1];
    final b = small.rgb[i * 3 + 2];
    return math.max(r, math.max(g, b)) - math.min(r, math.min(g, b));
  }

  // A coloured bar printed along the side has a sharp edge too, but no shadow
  // next to it, and it is not the colour of the paper.
  final inside = w * .12;
  if (usual(4, light) > usual(inside, light) * .95) return null;
  if (usual(-3, colour) > usual(inside, colour) + 30) return null;
  return (top: cut.top + 3, bottom: cut.bottom + 3);
}

double _place(_Cut? cut, int y, int height) =>
    cut == null ? 0 : cut.top + (cut.bottom - cut.top) * y / height;

/// Whitens what [_cut] drew out to the sides, in place, and the last grey of
/// the shadow that reaches in from there.
void _clearCut(PageImage page, int scale, _Cut? left, _Cut? right) {
  final w = page.width, h = page.height;
  int width(_Cut? cut, int y) => cut == null
      ? 0
      : ((_place(cut, y, h) - math.min(cut.top, cut.bottom) + 1) * scale)
            .round();
  for (var y = 0; y < h; y++) {
    for (final (cut, fromRight) in [(left, false), (right, true)]) {
      if (cut == null) continue;
      final sure = width(cut, y);
      for (var x = 0; x < sure + w * .05; x++) {
        final i = (y * w + (fromRight ? w - 1 - x : x)) * 3;
        final r = page.rgb[i], g = page.rgb[i + 1], b = page.rgb[i + 2];
        final low = math.min(r, math.min(g, b));
        final high = math.max(r, math.max(g, b));
        if (x >= sure && (low < 140 || low > 252 || high - low > 30)) break;
        page.rgb.fillRange(i, i + 3, 255);
      }
    }
  }
}

/// Cuts both sides off. Where a cut is slanted, the page's own border is drawn
/// out to the new side, so that the light there can still be measured.
PageImage? _cut(PageImage page, int scale, _Cut? left, _Cut? right) {
  if (left == null && right == null) return null;
  final w = page.width, h = page.height;
  double at(_Cut? cut, int y) => _place(cut, y, h) * scale;
  int smallest(_Cut? cut) =>
      cut == null ? 0 : (math.min(cut.top, cut.bottom) * scale).round();
  final from = smallest(left), to = w - smallest(right);
  final out = Uint8List((to - from) * h * 3)
    ..fillRange(0, (to - from) * h * 3, 255);
  for (var y = 0; y < h; y++) {
    final first = math.max(from, at(left, y).round());
    final last = math.min(to, w - at(right, y).round());
    if (first >= last) continue;
    for (var x = from; x < to; x++) {
      final source = (y * w + x.clamp(first, last - 1)) * 3;
      final target = (y * (to - from) + x - from) * 3;
      out[target] = page.rgb[source];
      out[target + 1] = page.rgb[source + 1];
      out[target + 2] = page.rgb[source + 2];
    }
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
  final rgb = page.rgb;
  for (var y = 0; y < h; y++) {
    final down = y - middle;
    // The place in the photo moves with the lean at that same place. Along a
    // row that is a straight line, so two points are enough.
    double from(int x) {
      final flat = (x - extra) / w;
      return x - extra + lean.at(flat + lean.at(flat) * down / w) * down;
    }

    final start = from(0), step = (from(outWidth) - start) / outWidth;
    var o = y * outWidth * 3;
    for (var x = 0; x < outWidth; x++, o += 3) {
      final place = start + step * x;
      if (place < 0) continue;
      final low = place.toInt();
      if (low + 1 >= w) break;
      final part = ((place - low) * 256).toInt(), rest = 256 - part;
      final a = (y * w + low) * 3;
      out[o] = (rgb[a] * rest + rgb[a + 3] * part + 128) >> 8;
      out[o + 1] = (rgb[a + 1] * rest + rgb[a + 4] * part + 128) >> 8;
      out[o + 2] = (rgb[a + 2] * rest + rgb[a + 5] * part + 128) >> 8;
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
