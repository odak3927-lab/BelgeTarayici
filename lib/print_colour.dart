import 'dart:math' as math;
import 'dart:typed_data';

import 'card_fixer.dart';

/// Brings back the contrast and colours that an old print has lost, without
/// making up any: every colour channel is stretched and slightly bent, then pale
/// colours are made somewhat stronger.
///
/// The three lists give the new value for each old one. [tint] is how much of
/// the colour of a black and white photo stays; 1 for photos in colour.
class PrintColours {
  const PrintColours(this.curves, this.tint, [this.livelier = 0]);

  /// Works out what [photo] needs.
  factory PrintColours.of(RawPicture photo) {
    final (:width, :height, :rgba) = photo;
    // Without the border of the paper, which says nothing about the picture.
    final left = width * 7 ~/ 100, top = height * 7 ~/ 100;
    final step = math.max(1, math.sqrt(width * height / 160000).round());
    final counts = [for (var c = 0; c < 4; c++) Int32List(256)];
    final reds = <int>[], greens = <int>[], blues = <int>[];
    final spots = _Spots(width - 2 * left, height - 2 * top);
    for (var y = top; y < height - top; y += step) {
      for (var x = left; x < width - left; x += step) {
        final i = (y * width + x) * 4;
        final r = rgba[i], g = rgba[i + 1], b = rgba[i + 2];
        counts[0][r]++;
        counts[1][g]++;
        counts[2][b]++;
        counts[3][_light(r, g, b)]++;
        reds.add(r);
        greens.add(g);
        blues.add(b);
        spots.add(x - left, y - top, r, g, b);
      }
    }
    final total = reds.length;
    if (total == 0) return PrintColours(List.filled(3, _same), 1);
    int part(Int32List counts, double share) {
      var value = 0;
      for (var seen = counts[0]; seen < total * share && value < 255;) {
        seen += counts[++value];
      }
      return value;
    }

    final low = part(counts[3], .004).toDouble();
    final high = math.max(low + 20, part(counts[3], .996).toDouble());
    // Fading takes colour and contrast alike. When in doubt it is a photo in
    // colour: losing all of it is far worse than a slight tint that stays.
    final isGrey = spots.ownColour() * 235 / (high - low) < _leastColour;
    final tint = isGrey ? _toneOf(reds, greens, blues) : 1.0;
    // A dark photo may be meant dark, a pale one was not always pale.
    final black = math.min(8.0, low), white = math.max(246.0, high);
    final gain = math.min(2.4, (white - black) / (high - low));
    // A photo that has not faded gets a little more life instead.
    final fresh = (1 - (gain - 1) / .35).clamp(0.0, 1.0);
    // Where the gain is limited, the light parts stay light.
    final lows = <double>[], highs = <double>[];
    for (var c = 0; c < 3; c++) {
      // A lamp or faded ink shifts the ends of one colour. Halfway for what may
      // be the real colour of the scene.
      const own = .7;
      final cLow = part(counts[c], .004), cHigh = part(counts[c], .996);
      lows.add(low + (cLow - low) * own);
      final top = high + (cHigh - high) * own;
      final cGain = ((white - black) / math.max(12, top - lows[c])).clamp(
        gain / 1.25,
        gain * 1.25,
      );
      highs.add(lows[c] + (white - black) / cGain);
    }
    double stretched(int c, double value) =>
        ((value - lows[c]) / (highs[c] - lows[c]) * (white - black) + black)
            .clamp(0, 255);

    // The middle: not too dark, and without the cast that is left.
    final middles = [
      for (var c = 0; c < 3; c++) stretched(c, part(counts[c], .5).toDouble()),
    ];
    final middle = math.max(1, middles.reduce((a, b) => a + b) / 3);
    double bend(double from, double to, double most) =>
        (math.log(to.clamp(20, 235) / 255) /
                math.log(from.clamp(20, 235) / 255))
            .clamp(1 / most, most);
    final lift = bend(middle.toDouble(), middle + (118 - middle) * .3, 1.18);
    final curves = [
      for (var c = 0; c < 3; c++)
        () {
          final cast = bend(
            middles[c],
            middles[c] + (middle - middles[c]) * .25,
            1.12,
          );
          final power = lift * cast;
          return Uint8List.fromList([
            for (var v = 0; v < 256; v++)
              (_deeper(
                        math
                            .pow(stretched(c, v.toDouble()) / 255, power)
                            .toDouble(),
                        fresh,
                      ) *
                      255)
                  .round()
                  .clamp(0, 255),
          ]);
        }(),
    ];
    if (!isGrey) return PrintColours(curves, 1, (_livelier * fresh).round());
    // One curve for all, so that the tone of an old print does not break up.
    final grey = Uint8List.fromList([
      for (var v = 0; v < 256; v++)
        (math.pow((((v - low) * gain + black) / 255).clamp(0.0, 1.0), lift) *
                255)
            .round(),
    ]);
    return PrintColours([grey, grey, grey], tint);
  }

  final List<Uint8List> curves;
  final double tint;

  /// How much stronger pale colours get, in parts of 256.
  final int livelier;

  static final _same = Uint8List.fromList([for (var v = 0; v < 256; v++) v]);

  Uint8List on(Uint8List rgba) {
    final [reds, greens, blues] = curves;
    final out = Uint8List(rgba.length);
    if (tint == 1) {
      for (var i = 0; i < out.length; i += 4) {
        final r = reds[rgba[i]], g = greens[rgba[i + 1]];
        final b = blues[rgba[i + 2]];
        // Pale colours get stronger, strong ones hardly.
        final light = _light(r, g, b);
        final int top = math.max(r, math.max(g, b));
        final int bottom = math.min(r, math.min(g, b));
        final range = top - bottom;
        final more = 256 + ((255 - range) * livelier >> 8);
        for (var c = 0; c < 3; c++) {
          final old = c == 0 ? r : (c == 1 ? g : b);
          final value = light + ((old - light) * more >> 8);
          out[i + c] = value < 0 ? 0 : (value > 255 ? 255 : value);
        }
        out[i + 3] = 255;
      }
      return out;
    }
    final keep = (tint * 256).round();
    for (var i = 0; i < out.length; i += 4) {
      final r = rgba[i], g = rgba[i + 1], b = rgba[i + 2];
      final light = _light(r, g, b), now = greens[light];
      for (var c = 0; c < 3; c++) {
        final value = now + ((rgba[i + c] - light) * keep >> 8);
        out[i + c] = value < 0 ? 0 : (value > 255 ? 255 : value);
      }
      out[i + 3] = 255;
    }
    return out;
  }
}

/// The most that pale colours get stronger, in parts of 256.
const _livelier = 64;

/// A little more contrast in the middle; black and white stay.
double _deeper(double value, double much) =>
    value - .028 * much * math.sin(2 * math.pi * value);

int _light(int r, int g, int b) => (r * 77 + g * 150 + b * 29) >> 8;

/// Photos in colour, even pale ones with a single colourful thing, have more
/// than this in [_Spots.ownColour], black and white ones in uneven light less.
const _leastColour = 9.0;

/// The mean colours of small squares of a photo, which hide its grain.
class _Spots {
  _Spots(int width, int height)
    : size = math.max(1, (math.max(width, height) / 96).ceil()) {
    across = (width / size).ceil();
    down = (height / size).ceil();
    sums = [for (var k = 0; k < 4; k++) Float64List(across * down)];
  }

  final int size;
  late final int across, down;
  late final List<Float64List> sums;

  void add(int x, int y, int r, int g, int b) {
    final spot = y ~/ size * across + x ~/ size;
    sums[0][spot] += r;
    sums[1][spot] += g;
    sums[2][spot] += b;
    sums[3][spot]++;
  }

  /// How far the most colourful places are from the colour that the ink, the
  /// yellowed paper and the light of the room explain. The first two depend on
  /// the brightness alone; the light changes evenly over the photo, and only so
  /// much: a blue sky above a brown field is no lamp.
  double ownColour() {
    const terms = 6;
    final rows = <Float64List>[], warm = <double>[], pink = <double>[];
    for (var spot = 0; spot < across * down; spot++) {
      final count = sums[3][spot];
      if (count == 0) continue;
      final r = sums[0][spot] / count, g = sums[1][spot] / count;
      final b = sums[2][spot] / count;
      final x = (spot % across + .5) / across * 2 - 1;
      final y = (spot ~/ across + .5) / down * 2 - 1;
      final light = (r * 77 + g * 150 + b * 29) / 256 / 128 - 1;
      rows.add(
        Float64List.fromList([
          1,
          light,
          light * light,
          light * light * light,
          (light + 1) * x,
          (light + 1) * y,
        ]),
      );
      warm.add(r - b);
      pink.add(r + b - 2 * g);
    }
    if (rows.length < terms * 4) return double.infinity;
    final far = Float64List(rows.length);
    var drift = 0.0;
    for (final (colours, weight) in [(warm, 25), (pink, 50)]) {
      final parts = _fit(rows, colours);
      final slope = math.sqrt(parts[4] * parts[4] + parts[5] * parts[5]) / 128;
      drift = math.max(drift, slope * weight);
      for (var i = 0; i < rows.length; i++) {
        var expected = 0.0;
        for (var k = 0; k < terms; k++) {
          expected += parts[k] * rows[i][k];
        }
        far[i] += math.pow(colours[i] - expected, 2);
      }
    }
    far.sort();
    return math.max(drift, math.sqrt(far[far.length * 98 ~/ 100]));
  }
}

/// The parts of each term that together come closest to [values].
Float64List _fit(List<Float64List> rows, List<double> values) {
  final n = rows.first.length;
  final sums = [for (var i = 0; i < n; i++) Float64List(n + 1)];
  for (var row = 0; row < rows.length; row++) {
    final terms = rows[row];
    for (var i = 0; i < n; i++) {
      for (var k = 0; k < n; k++) {
        sums[i][k] += terms[i] * terms[k];
      }
      sums[i][n] += terms[i] * values[row];
    }
  }
  // Keeps it solvable for a photo of a single brightness. What brightness can
  // explain as well as the light of the room (the last two) goes to it.
  for (var i = 0; i < n; i++) {
    sums[i][i] += rows.length * (i < n - 2 ? 1e-6 : 1e-3);
  }
  for (var i = 0; i < n; i++) {
    for (var other = 0; other < n; other++) {
      if (other == i) continue;
      final much = sums[other][i] / sums[i][i];
      for (var k = i; k <= n; k++) {
        sums[other][k] -= much * sums[i][k];
      }
    }
  }
  return Float64List.fromList([
    for (var i = 0; i < n; i++) sums[i][n] / sums[i][i],
  ]);
}

/// How much of the tone of a black and white photo to keep. A slight one comes
/// from the lamp, a strong one is the brown of a sepia print.
double _toneOf(List<int> r, List<int> g, List<int> b) {
  const steps = 16;
  final warm = Float64List(steps), pink = Float64List(steps);
  for (var i = 0; i < r.length; i++) {
    final step = _light(r[i], g[i], b[i]) * steps ~/ 256;
    warm[step] += r[i] - b[i];
    pink[step] += r[i] + b[i] - 2 * g[i];
  }
  double mean(Float64List sums) =>
      sums.fold(0.0, (all, sum) => all + sum.abs()) / r.length;
  final strength = mean(warm), pinkness = mean(pink);
  // Pink and green come from faded paper, never from the print itself.
  return strength < 1 || pinkness > strength * .4
      ? 0
      : math.max(0, strength - 28) / strength;
}
