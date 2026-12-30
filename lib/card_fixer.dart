import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Pixels as Android keeps them: red, green, blue and alpha.
typedef RawPicture = ({int width, int height, Uint8List rgba});

/// Length by width of identity cards, driving licences and bank cards.
const cardRatio = 85.6 / 53.98;

/// Whether an image of this size can be one of those cards.
bool looksLikeCard(int width, int height) {
  final ratio = math.max(width, height) / math.min(width, height);
  return ratio > 1.46 && ratio < 1.72;
}

/// Cuts a scanned card out along its own edges and makes them straight.
///
/// The scanner often leaves a slanting strip of the table around a card. The
/// card itself is found by its straight edges and by its proportions.
/// Returns null when there is nothing to straighten.
img.Image? straightenCard(img.Image image) {
  if (!looksLikeCard(image.width, image.height)) return null;
  final scale = math.max(image.width, image.height) / 700;
  final small = img.copyResize(
    image,
    width: math.max(1, (image.width / scale).round()),
    height: math.max(1, (image.height / scale).round()),
    interpolation: img.Interpolation.average,
  );
  final w = small.width, h = small.height;
  final target = w > h ? cardRatio : 1 / cardRatio;
  final reach = (math.min(w, h) * .13).round();
  final sides = [
    _edge(w, reach, (along, depth) => small.getPixel(along, depth)),
    _edge(w, reach, (along, depth) => small.getPixel(along, h - 1 - depth)),
    _edge(h, reach, (along, depth) => small.getPixel(depth, along)),
    _edge(h, reach, (along, depth) => small.getPixel(w - 1 - depth, along)),
  ];

  // Take as many edges as fit the shape of a card, so that a stripe printed
  // along one side does not count.
  final before = math.log(image.width / image.height / target).abs();
  List<_Edge>? best;
  var bestCount = 0, bestError = double.infinity;
  for (var choice = 1; choice < 16; choice++) {
    final edges = [
      for (var i = 0; i < 4; i++)
        choice & (1 << i) == 0 ? _border : sides[i] ?? _border,
    ];
    final count = edges.where((edge) => edge != _border).length;
    final [top, bottom, left, right] = edges;
    final width = w - (left.from + left.to + right.from + right.to) / 2;
    final height = h - (top.from + top.to + bottom.from + bottom.to) / 2;
    final error = math.log(width / height / target).abs();
    final tilted = edges.any((edge) => (edge.from - edge.to).abs() >= 3);
    if (count == 0 || error > (tilted ? .04 : math.min(.04, before + .01))) {
      continue;
    }
    if (count > bestCount || (count == bestCount && error < bestError)) {
      best = edges;
      bestCount = count;
      bestError = error;
    }
  }
  if (best == null) return _level(image, small);

  // Slightly inside, so that no line of the table stays.
  const inside = 3.5;
  double grown(double depth) => depth == 0 ? 0 : depth + inside;
  final [top, bottom, left, right] = best;
  img.Point corner(
    _Edge row,
    _Edge column, {
    required bool r,
    required bool b,
  }) {
    // Where the two edges cross; both are close to the image border.
    var x = 0.0, y = 0.0;
    for (var i = 0; i < 3; i++) {
      final dx = grown(column.from + (column.to - column.from) * y / h);
      x = r ? w - dx : dx;
      final dy = grown(row.from + (row.to - row.from) * x / w);
      y = b ? h - dy : dy;
    }
    return img.Point(
      (x * scale).clamp(0, image.width - 1),
      (y * scale).clamp(0, image.height - 1),
    );
  }

  final width =
      ((w - (left.from + left.to + right.from + right.to) / 2) * scale).round();
  return cutOut(
    image,
    [
      corner(top, left, r: false, b: false),
      corner(top, right, r: true, b: false),
      corner(bottom, left, r: false, b: true),
      corner(bottom, right, r: true, b: true),
    ],
    width,
    (width / target).round(),
  );
}

/// Turns a card whose edges cannot be seen, by the direction of its print.
img.Image? _level(img.Image image, img.Image small) {
  final slope = _printSlope(small);
  if (slope.abs() < .002) return null;
  final w = image.width, h = image.height;
  img.Point corner(double x, double y) => img.Point(
    w / 2 + x * w / 2 - y * h / 2 * slope,
    h / 2 + y * h / 2 + x * w / 2 * slope,
  );
  return cutOut(
    image,
    [corner(-1, -1), corner(1, -1), corner(-1, 1), corner(1, 1)],
    w,
    h,
  );
}

/// How much the lines of print fall per pixel to the right, or 0 when there is
/// no clear direction.
///
/// Along the right slope, the upper and lower sides of letters and lines fall
/// in the same rows, so the rows differ most.
double _printSlope(img.Image small) {
  final w = small.width, h = small.height;
  final change = Float64List(w * h);
  for (var y = 1; y < h - 1; y++) {
    for (var x = 0; x < w; x++) {
      change[y * w + x] =
          (small.getPixel(x, y + 1).luminance -
                  small.getPixel(x, y - 1).luminance)
              .toDouble();
    }
  }
  const steps = 40, step = .00125;
  final scores = [
    for (var n = -steps; n <= steps; n++)
      () {
        final rows = Float64List(h);
        for (var x = 0; x < w; x++) {
          final shift = ((x - w / 2) * n * step).round();
          for (var y = 0; y < h; y++) {
            final at = y + shift;
            if (at >= 0 && at < h) rows[y] += change[at * w + x];
          }
        }
        return rows.fold(0.0, (sum, row) => sum + row * row);
      }(),
  ];
  var best = 0;
  for (var i = 1; i < scores.length; i++) {
    if (scores[i] > scores[best]) best = i;
  }
  final usual = ([...scores]..sort())[scores.length ~/ 2];
  // Not at the end of the range, and clearly better than other directions.
  if (best == 0 || best == scores.length - 1) return 0;
  return scores[best] > usual * 1.5 ? (best - steps) * step : 0;
}

/// Evens out the light on a card when one side lies in shadow and the other
/// one near the lamp, in place.
///
/// Light changes little from one place to the next, print changes with a jump.
/// So only the small steps between neighbouring places of the same colour count,
/// and a dark band or a coloured half of the card is not taken for shadow.
void evenLight(img.Image card) {
  const cols = 28, rows = 18;
  final w = card.width, h = card.height;
  // The ground in each square, or null where there is no even ground.
  final cells = <({double light, double red, double blue})?>[];
  for (var row = 0; row < rows; row++) {
    for (var col = 0; col < cols; col++) {
      final pixels = [
        for (var n = 0; n < 196; n++)
          card.getPixel(
            ((col + (n % 14 + .5) / 14) * w / cols).floor(),
            ((row + (n ~/ 14 + .5) / 14) * h / rows).floor(),
          ),
      ]..sort((a, b) => a.luminance.compareTo(b.luminance));
      final low = pixels[100].luminance, high = pixels[175].luminance;
      if (low < 12 || high > 250 || high > low * 1.12 + 4) {
        cells.add(null);
        continue;
      }
      var r = 0.0, g = 0.0, b = 0.0;
      for (final pixel in pixels.sublist(100, 176)) {
        r += pixel.r;
        g += pixel.g;
        b += pixel.b;
      }
      final light = .299 * r + .587 * g + .114 * b;
      cells.add((light: math.log(light / 76), red: r / light, blue: b / light));
    }
  }

  // x, y, x², xy, y² between -1 and 1; how much each differs between two
  // neighbours, and how much the light does.
  List<double> terms(double x, double y) => [x, y, x * x, x * y, y * y];
  List<double> place(int col, int row) =>
      terms((col + .5) / cols * 2 - 1, (row + .5) / rows * 2 - 1);
  final steps = <(List<double>, double)>[];
  for (var row = 0; row < rows; row++) {
    for (var col = 0; col < cols; col++) {
      final here = cells[row * cols + col];
      if (here == null) continue;
      for (final (dx, dy) in const [(1, 0), (0, 1), (2, 0), (0, 2)]) {
        if (col + dx >= cols || row + dy >= rows) continue;
        final there = cells[(row + dy) * cols + col + dx];
        if (there == null) continue;
        final change = there.light - here.light;
        if (change.abs() > .09 * (dx + dy) ||
            (there.red - here.red).abs() > .06 ||
            (there.blue - here.blue).abs() > .06) {
          continue;
        }
        final from = place(col, row), to = place(col + dx, row + dy);
        steps.add(([for (var i = 0; i < 5; i++) to[i] - from[i]], change));
      }
    }
  }
  if (steps.length < 120) return;

  var fit = List.filled(5, 0.0);
  for (var round = 0; round < 10; round++) {
    final sums = [for (var i = 0; i < 5; i++) List.filled(6, 0.0)];
    for (final (t, change) in steps) {
      final off = round == 0 ? 0.0 : change - _dot(fit, t);
      final weight = 1 / (1 + math.pow(off / .015, 2));
      for (var i = 0; i < 5; i++) {
        for (var j = 0; j < 5; j++) {
          sums[i][j] += weight * t[i] * t[j];
        }
        sums[i][5] += weight * t[i] * change;
      }
    }
    for (var i = 0; i < 5; i++) {
      sums[i][i] += .05;
    }
    fit = _solve(sums);
  }
  var low = double.infinity, high = -double.infinity;
  for (var row = 0; row < rows; row++) {
    for (var col = 0; col < cols; col++) {
      final value = _dot(fit, place(col, row));
      low = math.min(low, value);
      high = math.max(high, value);
    }
  }
  if (high - low < .08) return;

  // The light at the brighter end is the right one, unless it is a hot spot.
  final aim = low + (high - low) * .65;
  final data = _pixels(card);
  final across = Float64List(w * 2);
  for (var x = 0; x < w; x++) {
    final u = x / (w - 1) * 2 - 1;
    across[x * 2] = fit[0] * u + fit[2] * u * u;
    across[x * 2 + 1] = fit[3] * u;
  }
  final gains = Float64List(1024);
  for (var i = 0; i < gains.length; i++) {
    gains[i] = math.exp((i - 384) / 256).clamp(.7, 2.2);
  }
  for (var y = 0, i = 0; y < h; y++) {
    final v = y / (h - 1) * 2 - 1;
    final down = fit[1] * v + fit[4] * v * v;
    for (var x = 0; x < w; x++) {
      final light = down + across[x * 2] + across[x * 2 + 1] * v;
      final gain = gains[((aim - light) * 256 + 384).round().clamp(0, 1023)];
      for (var c = 0; c < 3; c++, i++) {
        final value = data[i] * gain;
        data[i] = value >= 255 ? 255 : value.round();
      }
    }
  }
}

/// Takes the colour of the lamp out of a card photo, in place.
///
/// The lightest part of a card is mostly white and its darkest print black, but
/// either may be coloured. So only a pale tint that both of them have is taken
/// for the colour of the lamp.
///
/// Returns how much each colour was strengthened, or null when the card has no
/// light and black parts to judge by.
List<double>? balanceColors(img.Image card) {
  final samples = <(double, double, double, double)>[];
  for (var y = 0; y < 180; y++) {
    for (var x = 0; x < 285; x++) {
      final pixel = card.getPixel(
        ((x + .5) * card.width / 285).floor(),
        ((y + .5) * card.height / 180).floor(),
      );
      samples.add((
        pixel.luminance.toDouble(),
        pixel.r.toDouble(),
        pixel.g.toDouble(),
        pixel.b.toDouble(),
      ));
    }
  }
  samples.sort((a, b) => a.$1.compareTo(b.$1));

  // How much stronger each colour is than the average of the three.
  List<double>? tint(Iterable<(double, double, double, double)> part) {
    var r = 0.0, g = 0.0, b = 0.0;
    var count = 0;
    for (final (_, red, green, blue) in part) {
      r += red;
      g += green;
      b += blue;
      count++;
    }
    if (count < 30) return null;
    final mean = (r + g + b) / 3;
    return mean < 1 ? null : [r / mean, g / mean, b / mean];
  }

  final ground = samples[samples.length * 3 ~/ 4].$1;
  final darkest = samples[samples.length ~/ 200].$1;
  if (darkest > ground * .45) return null;
  // Without the very lightest, which may be a reflection.
  final light = tint(
    samples.sublist(samples.length * 95 ~/ 100, samples.length * 99 ~/ 100),
  );
  final dark = tint(
    samples.takeWhile((s) => s.$1 <= darkest + ground * .06)
    // Close to black, and not a dark blue or red.
    .where((s) {
      final high = math.max(s.$2, math.max(s.$3, s.$4));
      final low = math.min(s.$2, math.min(s.$3, s.$4));
      return high - low < math.max(14, high * .45);
    }),
  );
  if (light == null || dark == null) return null;
  if (light.reduce(math.max) - light.reduce(math.min) > .45) return null;

  final gains = [
    for (var c = 0; c < 3; c++)
      () {
        final a = light[c] - 1, b = dark[c] - 1;
        if (a * b <= 0) return 1.0;
        final both = a.abs() < b.abs() ? a : b;
        return 1 / (1 + both.clamp(-.2, .2));
      }(),
  ];
  return _strengthen(card, gains);
}

/// Multiplies the colours by [gains], but keeps the brightness. Returns what
/// each colour was really multiplied by.
List<double> _strengthen(img.Image card, List<double> gains) {
  final change = .299 * gains[0] + .587 * gains[1] + .114 * gains[2];
  final curves = [
    for (final gain in gains)
      [for (var i = 0; i < 256; i++) (i * gain / change).round().clamp(0, 255)],
  ];
  final data = _pixels(card);
  for (var i = 0; i < data.length; i++) {
    data[i] = curves[i % 3][data[i]];
  }
  return [for (final gain in gains) gain / change];
}

/// Gives sides that [balanceColors] could not judge the colours they have in
/// the light of one that it could.
///
/// The camera guesses the colour of the light anew for every photo, and a large
/// orange area makes it turn white blue. The table looks the same beside both
/// sides, so the difference in [tables], its red, green and blue, shows how
/// differently the camera guessed. [balanced] is what [balanceColors] returned.
void matchTables(
  List<img.Image> sides,
  List<List<int>?> tables,
  List<List<double>?> balanced,
) {
  final known = [
    for (var i = 0; i < sides.length; i++)
      if (tables[i] != null && balanced[i] != null) i,
  ];
  if (known.isEmpty) return;
  final sure = known.first;
  for (final (i, side) in sides.indexed) {
    final table = tables[i];
    if (table == null || balanced[i] != null) continue;
    final wanted = [
      for (var c = 0; c < 3; c++)
        tables[sure]![c] * balanced[sure]![c] / table[c],
    ];
    final mean = (wanted[0] + wanted[1] + wanted[2]) / 3;
    final light = _lightTint(side);
    // Only as far as it makes the lightest part of the card whiter.
    _strengthen(side, [
      for (var c = 0; c < 3; c++)
        () {
          final gain = (wanted[c] / mean).clamp(.8, 1.25);
          final white = 1 / light[c];
          if ((gain - 1) * (white - 1) <= 0) return 1.0;
          return gain > 1 ? math.min(gain, white) : math.max(gain, white);
        }(),
    ]);
  }
}

/// How much stronger each colour is than the average, in the lightest part.
List<double> _lightTint(img.Image card) {
  final samples = <(int, int, int)>[];
  final data = _pixels(card);
  // Every so many pixels, in steps that do not follow the rows.
  for (var i = 0; i + 2 < data.length; i += 3 * 37) {
    samples.add((data[i], data[i + 1], data[i + 2]));
  }
  int light((int, int, int) s) => s.$1 * 299 + s.$2 * 587 + s.$3 * 114;
  samples.sort((a, b) => light(a).compareTo(light(b)));
  var r = 0.0, g = 0.0, b = 0.0;
  for (final (red, green, blue) in samples.sublist(
    samples.length * 95 ~/ 100,
    math.max(samples.length * 99 ~/ 100, samples.length * 95 ~/ 100 + 1),
  )) {
    r += red;
    g += green;
    b += blue;
  }
  final mean = math.max(1, (r + g + b) / 3);
  return [
    for (final value in [r, g, b]) math.max(.01, value / mean),
  ];
}

const _tableMark = 'masa ';

/// Notes the colour of the table in a JPEG file, as a comment that other
/// programs ignore.
Uint8List withTable(Uint8List jpeg, List<int> table) {
  final note = ascii.encode('$_tableMark${table.join(' ')}');
  return Uint8List.fromList([
    ...jpeg.take(2),
    0xff,
    0xfe,
    (note.length + 2) >> 8,
    (note.length + 2) & 255,
    ...note,
    ...jpeg.skip(2),
  ]);
}

/// The colour that [withTable] noted, or null.
List<int>? tableIn(Uint8List jpeg) {
  if (jpeg.length < 6 || jpeg[2] != 0xff || jpeg[3] != 0xfe) return null;
  final end = 4 + (jpeg[4] << 8) + jpeg[5];
  if (end > jpeg.length) return null;
  final note = String.fromCharCodes(jpeg, 6, end);
  if (!note.startsWith(_tableMark)) return null;
  final table = [
    for (final part in note.substring(_tableMark.length).split(' '))
      ?int.tryParse(part),
  ];
  return table.length == 3 && table.every((c) => c > 0) ? table : null;
}

double _dot(List<double> a, List<double> b) {
  var sum = 0.0;
  for (var i = 0; i < a.length; i++) {
    sum += a[i] * b[i];
  }
  return sum;
}

/// Solves linear equations; the last column holds the right-hand sides.
List<double> _solve(List<List<double>> rows) {
  final n = rows.length;
  for (var i = 0; i < n; i++) {
    for (var other = 0; other < n; other++) {
      if (other == i) continue;
      final part = rows[other][i] / rows[i][i];
      for (var j = i; j <= n; j++) {
        rows[other][j] -= part * rows[i][j];
      }
    }
  }
  return [for (var i = 0; i < n; i++) rows[i][n] / rows[i][i]];
}

/// Brings the brightness of a card's sides closer together, because the camera
/// chooses it anew for every picture. Only a little, so that a side that is
/// paler in reality stays so, and no colour is washed out.
void matchBrightness(List<img.Image> sides) {
  if (sides.length < 2) return;
  final light = [for (final side in sides) _lightLevel(side)];
  final target = light.reduce((a, b) => a + b) / light.length;
  for (final (i, side) in sides.indexed) {
    final gain = (target / math.max(1, light[i])).clamp(.92, 1.08);
    if ((gain - 1).abs() < .02) continue;
    final data = _pixels(side);
    for (var j = 0; j < data.length; j++) {
      data[j] = math.min(255, data[j] * gain).round();
    }
  }
}

/// Gives a card photo the depth and colour of the real card: dark print, a
/// light ground and stronger colours, as photos of a flat card come out pale.
///
/// All sides go through the same change, so they still match each other.
void livenColors(List<img.Image> sides) {
  final counts = List.filled(256, 0);
  for (final side in sides) {
    // The sides count equally, whatever their size.
    for (var y = 0; y < 200; y++) {
      for (var x = 0; x < 300; x++) {
        final pixel = side.getPixel(
          x * side.width ~/ 300,
          y * side.height ~/ 200,
        );
        counts[pixel.luminance.round().clamp(0, 255)]++;
      }
    }
  }
  final total = counts.fold(0, (sum, count) => sum + count);
  int level(double part) {
    var below = 0;
    for (var i = 0; i < 256; i++) {
      below += counts[i];
      if (below >= total * part) return i;
    }
    return 255;
  }

  // Limited, so that a card with no print or in bad light is not distorted, and
  // so that the ground never gets darker.
  const mostGain = 1.5;
  final light = level(.95).toDouble();
  final aim = math.max(222.0, light);
  final dark = [
    level(.01) * .5,
    60.0,
    light - aim / mostGain,
  ].reduce(math.min).clamp(0.0, 60.0);
  final gain = (aim / math.max(1, light - dark)).clamp(1.0, mostGain);
  final curve = Uint8List(256);
  for (var i = 0; i < 256; i++) {
    final t = ((i - dark) * gain / 255).clamp(0.0, 1.0);
    // A gentle S: darker shadows, lighter ground.
    curve[i] = (255 * (t + .12 * t * (1 - t) * (2 * t - 1))).round();
  }

  // Changing every colour on its own takes the grey veil off, but pushes orange
  // towards red. Changing all three alike keeps the hue, but leaves pale
  // colours dull. Halfway comes closest to the real card.
  final scales = Float64List(256);
  for (var i = 0; i < 256; i++) {
    scales[i] = curve[i] / math.max(1, i);
  }
  for (final side in sides) {
    final data = _pixels(side);
    for (var i = 0; i < data.length; i += 3) {
      final r = data[i], g = data[i + 1], b = data[i + 2];
      final strongest = r > g ? (r > b ? r : b) : (g > b ? g : b);
      final scale = scales[strongest];
      var red = (curve[r] + r * scale) / 2;
      var green = (curve[g] + g * scale) / 2;
      var blue = (curve[b] + b * scale) / 2;
      // White still looks a little grey next to white paper. Only light places
      // without a strong colour are lifted, and never up to the limit.
      final weakest = math.min(red, math.min(green, blue));
      if (weakest > 150) {
        final most = math.max(red, math.max(green, blue));
        final part = math.min(1.0, (weakest - 150) / 50);
        final lift = 1 + (246 / most - 1).clamp(0.0, .1) * part;
        red *= lift;
        green *= lift;
        blue *= lift;
      }
      data[i] = math.min(255, red.round());
      data[i + 1] = math.min(255, green.round());
      data[i + 2] = math.min(255, blue.round());
    }
  }
}

/// The red, green and blue of every pixel, one after the other. Much faster to
/// go through than the pixels of the image, and changes show in the image.
Uint8List _pixels(img.Image image) {
  assert(image.numChannels == 3 && image.format == img.Format.uint8);
  return image.getBytes(order: img.ChannelOrder.rgb);
}

/// Makes print and fine lines crisper. Noise is left as it is, and no light rim
/// appears around letters.
void sharpenCard(img.Image card) {
  final w = card.width, h = card.height;
  final data = _pixels(card);
  // In sixteenths of a step of brightness.
  final light = Int32List(w * h);
  for (var i = 0, j = 0; i < light.length; i++, j += 3) {
    light[i] = (data[j] * 77 + data[j + 1] * 150 + data[j + 2] * 29) >> 4;
  }
  const unit = 16.0;
  // Blur in the size of the print: about a tenth of a millimetre.
  final reach = math.max(1, (w / 85.6 * .1).round());
  final soft = _blur(_blur(light, w, h, reach), w, h, reach);

  for (var y = 0, i = 0; y < h; y++) {
    final here = y * w;
    final above = math.max(0, y - reach) * w;
    final below = math.min(h - 1, y + reach) * w;
    for (var x = 0; x < w; x++, i++) {
      final detail = light[i] - soft[i];
      if (detail < 4 * unit && detail > -4 * unit) continue;
      final left = math.max(0, x - reach), right = math.min(w - 1, x + reach);
      var low = 255 * 16, high = 0;
      for (final row in [above, here, below]) {
        for (final column in [left, x, right]) {
          final near = light[row + column];
          if (near < low) low = near;
          if (near > high) high = near;
        }
      }
      final part = math.min(1.0, (detail.abs() / unit - 4) / 6);
      final wanted = light[i] + detail * 1.4 * part;
      final by =
          (wanted.clamp(low - 10 * unit, high + 3 * unit) - light[i]) / unit;
      for (var c = i * 3; c < i * 3 + 3; c++) {
        data[c] = (data[c] + by).round().clamp(0, 255);
      }
    }
  }
}

/// The mean of the square around every pixel.
Int32List _blur(Int32List from, int w, int h, int reach) {
  final across = Int32List(w * h), out = Int32List(w * h);
  for (var y = 0; y < h; y++) {
    final row = y * w, end = row + w - 1;
    var sum = from[row] * reach;
    for (var x = 0; x <= reach; x++) {
      sum += from[math.min(end, row + x)];
    }
    for (var i = row; i <= end; i++) {
      across[i] = sum;
      sum +=
          from[math.min(end, i + reach + 1)] - from[math.max(row, i - reach)];
    }
  }
  // Row by row, because going down one column after the other is slow.
  final sums = Int32List(w);
  for (var y = -reach; y <= reach; y++) {
    final row = y.clamp(0, h - 1) * w;
    for (var x = 0; x < w; x++) {
      sums[x] += across[row + x];
    }
  }
  final area = (2 * reach + 1) * (2 * reach + 1);
  for (var y = 0; y < h; y++) {
    final row = y * w;
    final next = math.min(h - 1, y + reach + 1) * w;
    final gone = math.max(0, y - reach) * w;
    for (var x = 0; x < w; x++) {
      out[row + x] = sums[x] ~/ area;
      sums[x] += across[next + x] - across[gone + x];
    }
  }
  return out;
}

/// The brightness that a tenth of the image exceeds.
double _lightLevel(img.Image image) {
  final counts = List.filled(256, 0);
  var total = 0;
  for (var y = 0; y < image.height; y += 4) {
    for (var x = 0; x < image.width; x += 4) {
      counts[image.getPixel(x, y).luminance.round().clamp(0, 255)]++;
      total++;
    }
  }
  var above = 0;
  for (var level = 255; level > 0; level--) {
    above += counts[level];
    if (above * 10 >= total) return level.toDouble();
  }
  return 0;
}

/// Where the camera sees each place of a flat card with these four corners.
class CardView {
  /// In the order top left, top right, bottom left, bottom right.
  factory CardView(List<img.Point> corners) {
    final [a, b, c, d] = [
      for (final corner in corners) (corner.x.toDouble(), corner.y.toDouble()),
    ];
    final (ax, ay) = a;
    final (bx, by) = b;
    final (cx, cy) = c;
    final (dx, dy) = d;
    final sx = ax - bx + dx - cx, sy = ay - by + dy - cy;
    final divisor = (bx - dx) * (cy - dy) - (by - dy) * (cx - dx);
    final g = (sx * (cy - dy) - sy * (cx - dx)) / divisor;
    final h = ((bx - dx) * sy - (by - dy) * sx) / divisor;
    return CardView._(
      ax,
      ay,
      bx - ax + g * bx,
      by - ay + g * by,
      cx - ax + h * cx,
      cy - ay + h * cy,
      g,
      h,
    );
  }

  const CardView._(
    this._x,
    this._y,
    this._ux,
    this._uy,
    this._vx,
    this._vy,
    this._g,
    this._h,
  );

  final double _x, _y, _ux, _uy, _vx, _vy, _g, _h;

  /// How long both sides are in space, compared with each other. The corners
  /// must be given from the middle of the photo, in parts of the focal length.
  ({double across, double down}) get sides => (
    across: math.sqrt(_ux * _ux + _uy * _uy + _g * _g),
    down: math.sqrt(_vx * _vx + _vy * _vy + _h * _h),
  );

  /// [u] goes from the left to the right side of the card, [v] from the top to
  /// the bottom; both from 0 to 1.
  ({double x, double y}) at(double u, double v) {
    final depth = _g * u + _h * v + 1;
    return (
      x: (_ux * u + _vx * v + _x) / depth,
      y: (_uy * u + _vy * v + _y) / depth,
    );
  }
}

/// Turns the area between four [corners] into a full image, as if the camera had
/// been straight above it. They are given in the order top left, top right,
/// bottom left, bottom right. A [strip] around the area, given as a part of the
/// area's width, comes along.
///
/// Cubic, because a simpler mix of pixels blurs small print.
img.Image cutOut(
  img.Image image,
  List<img.Point> corners,
  int width,
  int height, {
  double strip = 0,
}) {
  final source = image
      .convert(format: img.Format.uint8, numChannels: 3)
      .getBytes(order: img.ChannelOrder.rgb);
  final w = image.width, h = image.height;
  final out = Uint8List(width * height * 3);
  final wx = Float64List(4), wy = Float64List(4);
  void weights(Float64List to, double t) {
    to[0] = ((-.5 * t + 1) * t - .5) * t;
    to[1] = (1.5 * t - 2.5) * t * t + 1;
    to[2] = ((-1.5 * t + 2) * t + .5) * t;
    to[3] = (.5 * t - .5) * t * t;
  }

  final view = CardView(corners);
  final stripDown = strip * width / height;
  var target = 0;
  for (var y = 0; y < height; y++) {
    final v = y / (height - 1) * (1 + 2 * stripDown) - stripDown;
    for (var x = 0; x < width; x++) {
      final u = x / (width - 1) * (1 + 2 * strip) - strip;
      final seen = view.at(u, v);
      final sx = seen.x.clamp(0.0, w - 1.0);
      final sy = seen.y.clamp(0.0, h - 1.0);
      final x0 = sx.floor(), y0 = sy.floor();
      weights(wx, sx - x0);
      weights(wy, sy - y0);
      var r = 0.0, g = 0.0, b = 0.0;
      for (var j = 0; j < 4; j++) {
        final row = (y0 + j - 1).clamp(0, h - 1) * w;
        for (var i = 0; i < 4; i++) {
          final at = (row + (x0 + i - 1).clamp(0, w - 1)) * 3;
          final weight = wx[i] * wy[j];
          r += source[at] * weight;
          g += source[at + 1] * weight;
          b += source[at + 2] * weight;
        }
      }
      out[target++] = r.round().clamp(0, 255);
      out[target++] = g.round().clamp(0, 255);
      out[target++] = b.round().clamp(0, 255);
    }
  }
  return img.Image.fromBytes(
    width: width,
    height: height,
    bytes: out.buffer,
    numChannels: 3,
  );
}

/// Like [cutOut], for pixels that come from Android. Much faster: the rows are
/// shared out among several processor cores.
Future<RawPicture> cutOutRaw(
  RawPicture from,
  List<img.Point> corners,
  int width,
  int height,
) async {
  const shares = 4;
  final parts = await Future.wait([
    for (var i = 0; i < shares; i++)
      Isolate.run(
        () => _cutRows(
          from,
          CardView(corners),
          width,
          height,
          height * i ~/ shares,
          height * (i + 1) ~/ shares,
        ),
      ),
  ]);
  final all = BytesBuilder(copy: false);
  parts.forEach(all.add);
  return (width: width, height: height, rgba: all.takeBytes());
}

/// The weights of four pixels in a row, for 256 places between the middle two,
/// in parts of 2048. Whole numbers are much faster here.
final _cubic = () {
  final all = Int32List(256 * 4);
  for (var i = 0; i < 256; i++) {
    final t = i / 256;
    all[i * 4] = ((((-.5 * t + 1) * t - .5) * t) * 2048).round();
    all[i * 4 + 2] = ((((-1.5 * t + 2) * t + .5) * t) * 2048).round();
    all[i * 4 + 3] = (((.5 * t - .5) * t * t) * 2048).round();
    all[i * 4 + 1] = 2048 - all[i * 4] - all[i * 4 + 2] - all[i * 4 + 3];
  }
  return all;
}();

Uint8List _cutRows(
  RawPicture from,
  CardView view,
  int width,
  int height,
  int first,
  int end,
) {
  final source = from.rgba, w = from.width, h = from.height;
  final cubic = _cubic;
  final out = Uint8List((end - first) * width * 4);
  final right = (w - 1) * 256, bottom = (h - 1) * 256;
  var target = 0;
  for (var y = first; y < end; y++) {
    // Along a row, these three grow evenly.
    final v = y / (height - 1), step = 1 / (width - 1);
    var across = (view._vx * v + view._x) * 256;
    var down = (view._vy * v + view._y) * 256;
    var depth = view._h * v + 1;
    final acrossStep = view._ux * step * 256;
    final downStep = view._uy * step * 256;
    final depthStep = view._g * step;
    for (var x = 0; x < width; x++) {
      var sx = across ~/ depth, sy = down ~/ depth;
      across += acrossStep;
      down += downStep;
      depth += depthStep;
      if (sx < 0) sx = 0;
      if (sx > right) sx = right;
      if (sy < 0) sy = 0;
      if (sy > bottom) sy = bottom;
      final column = sx >> 8, line = sy >> 8;
      final wx = (sx & 255) * 4, wy = (sy & 255) * 4;
      final w0 = cubic[wx], w1 = cubic[wx + 1];
      final w2 = cubic[wx + 2], w3 = cubic[wx + 3];
      // Beyond the last pixel, that pixel is repeated.
      final c1 = column * 4;
      final c0 = column > 0 ? c1 - 4 : c1;
      final c2 = column < w - 1 ? c1 + 4 : c1;
      final c3 = column < w - 2 ? c2 + 4 : c2;
      var r = 1 << 21, g = 1 << 21, b = 1 << 21;
      for (var j = 0; j < 4; j++) {
        var from = line + j - 1;
        if (from < 0) from = 0;
        if (from >= h) from = h - 1;
        final row = from * w * 4;
        final a0 = row + c0, a1 = row + c1, a2 = row + c2, a3 = row + c3;
        final share = cubic[wy + j];
        r +=
            share *
            (source[a0] * w0 +
                source[a1] * w1 +
                source[a2] * w2 +
                source[a3] * w3);
        g +=
            share *
            (source[a0 + 1] * w0 +
                source[a1 + 1] * w1 +
                source[a2 + 1] * w2 +
                source[a3 + 1] * w3);
        b +=
            share *
            (source[a0 + 2] * w0 +
                source[a1 + 2] * w1 +
                source[a2 + 2] * w2 +
                source[a3 + 2] * w3);
      }
      r >>= 22;
      g >>= 22;
      b >>= 22;
      out[target] = r < 0 ? 0 : (r > 255 ? 255 : r);
      out[target + 1] = g < 0 ? 0 : (g > 255 ? 255 : g);
      out[target + 2] = b < 0 ? 0 : (b > 255 ? 255 : b);
      out[target + 3] = 255;
      target += 4;
    }
  }
  return out;
}

/// A straight edge near one side of the image: its distance from that side at
/// both ends.
typedef _Edge = ({double from, double to});

const _border = (from: 0.0, to: 0.0);

/// The outermost edge along one side, or null when the card fills the image.
_Edge? _edge(
  int length,
  int reach,
  img.Pixel Function(int along, int depth) at,
) {
  const samples = 64;
  double part(int s) => .06 + .88 * s / (samples - 1);
  // How clear an edge is at every depth, from 0 to 1. The corners of a card are
  // round, so only the middle of the side counts.
  final clear = [
    for (var s = 0; s < samples; s++)
      _steps([
        for (var d = 0; d < reach + 11; d++)
          at((length * part(s)).round().clamp(0, length - 1), d),
      ], reach),
  ];
  final steepest = length * .06;
  final strengths = <_Edge, double>{};
  for (var from = 0; from <= reach; from++) {
    for (var to = 0; to <= reach; to++) {
      if (from + to < 2 || (from - to).abs() > steepest) continue;
      var seen = 0.0;
      for (var s = 0; s < samples; s++) {
        seen += clear[s][(from + (to - from) * part(s)).round()];
      }
      if (seen >= samples * .6) {
        strengths[(from: from.toDouble(), to: to.toDouble())] = seen;
      }
    }
  }
  if (strengths.isEmpty) return null;
  double depth(_Edge edge) => edge.from + edge.to;
  final outer = strengths.keys.map(depth).reduce(math.min);
  // Its neighbours are seen too; the clearest one is the edge itself.
  return strengths.entries
      .where((entry) => depth(entry.key) <= outer + 8)
      .reduce((a, b) => b.value > a.value ? b : a)
      .key;
}

/// An edge is a sudden change to another colour that stays. A printed line has
/// the same colour on both sides and does not count.
List<double> _steps(List<img.Pixel> pixels, int reach) {
  final colors = [
    for (final pixel in pixels)
      [pixel.r.toDouble(), pixel.g.toDouble(), pixel.b.toDouble()],
  ];
  // The median, so that a thin printed line nearby has no influence.
  double middle(int from, int to, int channel) =>
      ([for (var d = from; d <= to; d++) colors[math.max(0, d)][channel]]
        ..sort())[(to - from) ~/ 2];

  double change(double Function(int channel) of) =>
      [for (var c = 0; c < 3; c++) of(c).abs()].reduce(math.max);
  return [
    0,
    for (var d = 1; d <= reach; d++)
      math.min(
        1,
        math.min(
          change((c) => colors[d + 1][c] - colors[d - 1][c]) / 20,
          change((c) => middle(d + 3, d + 10, c) - middle(d - 9, d - 2, c)) /
              24,
        ),
      ),
  ];
}
