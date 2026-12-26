import 'dart:io';
import 'dart:math' as math;

import 'package:belge_tarayici/card_fixer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

/// A made-up card with a printed frame, a picture and lines of text.
img.Image card({List<int> paper = const [205, 222, 232]}) {
  final card = img.Image(width: 1712, height: 1080)
    ..clear(img.ColorRgb8(paper[0], paper[1], paper[2]));
  img.drawRect(
    card,
    x1: 45,
    y1: 45,
    x2: 1667,
    y2: 1035,
    color: img.ColorRgb8(150, 40, 50),
    thickness: 6,
  );
  img.fillRect(
    card,
    x1: 100,
    y1: 300,
    x2: 480,
    y2: 800,
    color: img.ColorRgb8(110, 120, 140),
  );
  for (var line = 0; line < 6; line++) {
    img.drawString(
      card,
      'ORNEK KART SATIR $line 1234567890',
      font: img.arial48,
      x: 560,
      y: 280 + line * 90,
      color: img.ColorRgb8(30, 30, 30),
    );
  }
  return card;
}

/// The card lying on a wooden table, cut out by the scanner so that the card's
/// corners are at these distances from the corners of the picture.
img.Image onTable(img.Image card, List<List<double>> corners, {int noise = 8}) {
  const w = 1800, h = 1140;
  final random = math.Random(1);
  final out = img.Image(width: w, height: h);
  final [tl, tr, br, bl] = corners;
  final p = [
    [tl[0], tl[1]],
    [w - tr[0], tr[1]],
    [w - br[0], h - br[1]],
    [bl[0], h - bl[1]],
  ];
  for (final pixel in out) {
    // Inverse of the bilinear map, by a few steps of refinement.
    var u = pixel.x / w, v = pixel.y / h;
    for (var i = 0; i < 6; i++) {
      double at(int axis) =>
          (1 - u) * (1 - v) * p[0][axis] +
          u * (1 - v) * p[1][axis] +
          u * v * p[2][axis] +
          (1 - u) * v * p[3][axis];
      final x = at(0), y = at(1);
      u += (pixel.x - x) / w;
      v += (pixel.y - y) / h;
    }
    final shake = random.nextInt(noise + 1) - noise ~/ 2;
    if (u >= 0 && u < 1 && v >= 0 && v < 1) {
      final source = card.getPixel(
        (u * card.width).floor(),
        (v * card.height).floor(),
      );
      pixel.setRgb(source.r + shake, source.g + shake, source.b + shake);
    } else {
      final grain = (12 * math.sin(pixel.y / 9 + pixel.x / 160)).round();
      pixel.setRgb(120 + grain + shake, 82 + grain + shake, 55 + grain + shake);
    }
  }
  return img.gaussianBlur(out, radius: 1);
}

/// How far the printed frame is from where it belongs, in parts of the width.
double frameError(img.Image image) {
  bool red(img.Pixel pixel) => pixel.r - pixel.g > 60 && pixel.g < 130;
  var worst = 0.0;
  for (final part in [.1, .5, .9]) {
    double first(Iterable<img.Pixel> pixels, int length) {
      var i = 0;
      for (final pixel in pixels) {
        if (red(pixel)) return i / length;
        i++;
      }
      return 1;
    }

    final x = (image.width * part).round(), y = (image.height * part).round();
    final rows = [for (var i = 0; i < image.height; i++) image.getPixel(x, i)];
    final cols = [for (var i = 0; i < image.width; i++) image.getPixel(i, y)];
    for (final (distance, wanted) in [
      (first(rows, image.width), 42 / 1712),
      (first(rows.reversed, image.width), 42 / 1712),
      (first(cols, image.width), 42 / 1712),
      (first(cols.reversed, image.width), 42 / 1712),
    ]) {
      worst = math.max(worst, (distance - wanted).abs());
    }
  }
  return worst;
}

void main() {
  test('straightens a card with slanting strips of the table around it', () {
    for (final (name, paper, corners) in [
      (
        'dört yanı eğri',
        [205, 222, 232],
        [
          [40.0, 12.0],
          [18.0, 50.0],
          [55.0, 20.0],
          [20.0, 46.0],
        ],
      ),
      (
        'iki yanı eğri',
        [205, 222, 232],
        [
          [0.0, 0.0],
          [0.0, 42.0],
          [38.0, 42.0],
          [38.0, 0.0],
        ],
      ),
      (
        'beyaz kart',
        [245, 245, 243],
        [
          [60.0, 50.0],
          [30.0, 22.0],
          [44.0, 60.0],
          [70.0, 30.0],
        ],
      ),
    ]) {
      final scan = onTable(card(paper: paper), corners);
      final fixed = straightenCard(scan);
      if (Platform.environment['KART'] case final folder?) {
        File('$folder/$name-1.jpg').writeAsBytesSync(img.encodeJpg(scan));
        if (fixed != null) {
          File('$folder/$name-2.jpg').writeAsBytesSync(img.encodeJpg(fixed));
        }
      }
      expect(fixed, isNotNull, reason: name);
      expect(frameError(scan), greaterThan(.012), reason: name);
      expect(frameError(fixed!), lessThan(.007), reason: name);
      expect(fixed.width / fixed.height, closeTo(cardRatio, .01));
    }
  });

  test('does not cut a well cropped card along its printed frame', () {
    final fixed = straightenCard(card());
    if (fixed != null) expect(frameError(fixed), lessThan(.004));
  });

  test('does not cut off a stripe printed along the edge', () {
    final striped = card();
    img.fillRect(
      striped,
      x1: 0,
      y1: 0,
      x2: 1711,
      y2: 70,
      color: img.ColorRgb8(20, 60, 140),
    );
    expect(straightenCard(striped), isNull);
  });

  test('turns a slightly slanting card without visible edges', () {
    for (final lift in [5.0, 14.0, -14.0]) {
      // The corners lie outside the picture.
      final scan = onTable(card(), [
        [-20, -20 - lift],
        [-20, -20 + lift],
        [-20, -20 - lift],
        [-20, -20 + lift],
      ]);
      final fixed = straightenCard(scan)!;
      double frameTop(double part) {
        final x = (fixed.width * part).round();
        for (var y = 0; y < fixed.height; y++) {
          final pixel = fixed.getPixel(x, y);
          if (pixel.r - pixel.g > 60) return y.toDouble();
        }
        return -1;
      }

      expect(frameTop(.1), closeTo(frameTop(.9), 3), reason: '$lift');
    }
  });

  test('finds narrow strips of the table', () {
    final scan = onTable(card(), [
      [2, 2],
      [2, 14],
      [12, 2],
      [2, 12],
    ]);
    expect(frameError(straightenCard(scan)!), lessThan(.006));
  });

  test('brings the brightness of both sides closer and keeps the hue', () {
    img.Image plain(int r, int g, int b) =>
        img.Image(width: 40, height: 40)..clear(img.ColorRgb8(r, g, b));
    final sides = [plain(170, 190, 200), plain(232, 232, 232)];
    final before =
        sides[1].getPixel(5, 5).luminance - sides[0].getPixel(5, 5).luminance;
    matchBrightness(sides);
    final front = sides[0].getPixel(5, 5), back = sides[1].getPixel(5, 5);
    expect(back.luminance - front.luminance, inInclusiveRange(0, before / 2));
    expect(front.b / front.r, closeTo(200 / 170, .02));
  });

  test('makes pale colours lively in the same way on every side', () {
    img.Image side(img.Color ground) {
      final side = img.Image(width: 856, height: 540)..clear(ground);
      img.fillRect(
        side,
        x1: 100,
        y1: 100,
        x2: 300,
        y2: 300,
        color: img.ColorRgb8(150, 90, 95),
      );
      return img.fillRect(
        side,
        x1: 400,
        y1: 100,
        x2: 700,
        y2: 200,
        color: img.ColorRgb8(85, 85, 85),
      );
    }

    final sides = [
      side(img.ColorRgb8(180, 188, 195)),
      side(img.ColorRgb8(192, 192, 190)),
    ];
    livenColors(sides);
    final red = sides[0].getPixel(200, 200);
    expect(red.r - red.g, greaterThan(70));
    // Stronger, but not darker: a dark red looks dull.
    expect(red.r, greaterThan(155));
    expect(sides[1].getPixel(200, 200).r, red.r);
    expect(sides[0].getPixel(500, 150).luminance, lessThan(65));
    final front = sides[0].getPixel(5, 5), back = sides[1].getPixel(5, 5);
    expect(front.luminance, inInclusiveRange(205, 245));
    expect(front.b, greaterThan(front.r));
    // Grey stays grey, and the paler side stays the paler one.
    expect(back.r - back.b, lessThan(8));
    expect(back.luminance, greaterThan(front.luminance));
  });

  test('makes print crisper and leaves noise alone', () {
    final card = img.Image(width: 856, height: 540)
      ..clear(img.ColorRgb8(200, 200, 200));
    card.setPixelRgb(100, 100, 203, 203, 203);
    // A blurred dark line.
    for (final (i, grey) in [170, 110, 60, 110, 170].indexed) {
      img.drawLine(
        card,
        x1: 400 + i,
        y1: 50,
        x2: 400 + i,
        y2: 490,
        color: img.ColorRgb8(grey, grey, grey),
      );
    }
    sharpenCard(card);
    expect(card.getPixel(402, 300).r, lessThan(60));
    expect(card.getPixel(100, 100).r, 203);
    // No light rim.
    expect(card.getPixel(398, 300).r, lessThanOrEqualTo(203));
  });

  test('leaves other shapes alone', () {
    expect(straightenCard(img.Image(width: 1000, height: 1400)), isNull);
    expect(straightenCard(img.Image(width: 1600, height: 1000)), isNull);
  });

  test('evens out light that falls from one side', () {
    img.Image card(double Function(double x) light) {
      final card = img.Image(width: 856, height: 540);
      for (final pixel in card) {
        final portrait =
            pixel.x > 60 && pixel.x < 280 && pixel.y > 120 && pixel.y < 420;
        final value = (portrait ? 90 : 200) * light(pixel.x / 856);
        pixel.setRgb(value, value, value);
      }
      return card;
    }

    final uneven = card((x) => 1.05 - .55 * x);
    evenLight(uneven);
    final left = uneven.getPixel(20, 270).r,
        right = uneven.getPixel(835, 270).r;
    expect(left - right, inInclusiveRange(-22, 22));
    expect(uneven.getPixel(170, 270).r, lessThan(left * .6));

    // A portrait alone is no reason to change anything.
    final even = card((_) => 1);
    evenLight(even);
    expect(even.getPixel(20, 270).r, 200);
    expect(even.getPixel(170, 270).r, 90);
  });

  test('takes out the colour of a lamp but not of the card', () {
    img.Image card(img.Color ground, List<double> lamp) {
      final card = img.Image(width: 856, height: 540)..clear(ground);
      for (var y = 60; y < 500; y += 90) {
        img.fillRect(
          card,
          x1: 60,
          y1: y,
          x2: 780,
          y2: y + 16,
          color: img.ColorRgb8(38, 38, 38),
        );
      }
      for (final pixel in card) {
        pixel.setRgb(pixel.r * lamp[0], pixel.g * lamp[1], pixel.b * lamp[2]);
      }
      return card;
    }

    final white = card(img.ColorRgb8(200, 200, 200), [1.12, 1, .8]);
    balanceColors(white);
    final paper = white.getPixel(20, 20);
    expect(paper.r - paper.b, lessThan(20));

    // Pink with black print is a pink card.
    final pink = card(img.ColorRgb8(230, 200, 206), [1, 1, 1]);
    balanceColors(pink);
    expect(pink.getPixel(20, 20).r, 230);
    expect(pink.getPixel(20, 20).g, 200);

    // And the same card under the lamp comes out pink, not orange.
    final both = card(img.ColorRgb8(210, 183, 188), [1.12, 1, .8]);
    balanceColors(both);
    final ground = both.getPixel(20, 20);
    expect(ground.r - ground.b, lessThan(45));
  });

  test('leaves an orange card with a black band and white boxes alone', () {
    final card = img.Image(width: 856, height: 540)
      ..clear(img.ColorRgb8(195, 80, 30));
    void box(int x1, int y1, int x2, int y2, img.Color color) =>
        img.fillRect(card, x1: x1, y1: y1, x2: x2, y2: y2, color: color);
    box(0, 40, 855, 165, img.ColorRgb8(48, 36, 32));
    box(20, 325, 400, 450, img.ColorRgb8(205, 200, 200));
    box(440, 325, 830, 450, img.ColorRgb8(205, 200, 200));
    evenLight(card);
    balanceColors(card);
    for (final (x, y) in [(400, 20), (30, 250), (800, 250), (400, 500)]) {
      final pixel = card.getPixel(x, y);
      expect(pixel.r, closeTo(195, 6));
      expect(pixel.g, closeTo(80, 6));
      expect(pixel.b, closeTo(30, 6));
    }
    livenColors([card]);
    final orange = card.getPixel(400, 500);
    // Neither redder nor yellower than it was.
    expect(orange.g / orange.r, closeTo(80 / 195, .07));
  });

  test('the fast way of cutting gives the same picture', () async {
    final random = math.Random(3);
    final photo = img.Image(width: 300, height: 220);
    for (final pixel in photo) {
      final light = 90 + 60 * math.sin(pixel.x / 9) + random.nextInt(40);
      pixel.setRgb(light, 200 - light / 2, pixel.y);
    }
    final corners = [
      img.Point(12.4, 9.7),
      img.Point(280.2, 20.1),
      img.Point(-2, 190.5),
      img.Point(290.8, 215),
    ];
    final slow = cutOut(photo, corners, 240, 151);
    final fast = await cutOutRaw(
      (width: 300, height: 220, rgba: photo.convert(numChannels: 4).getBytes()),
      corners,
      240,
      151,
    );
    expect(fast.rgba.length, 240 * 151 * 4);
    for (final pixel in slow) {
      final at = (pixel.y * 240 + pixel.x) * 4;
      expect(fast.rgba[at], closeTo(pixel.r, 2));
      expect(fast.rgba[at + 1], closeTo(pixel.g, 2));
      expect(fast.rgba[at + 2], closeTo(pixel.b, 2));
    }
  });

  test('a side without black gets the colours of the other side', () {
    // The camera made this side, and the table beside it, too blue.
    final front = img.Image(width: 400, height: 252)
      ..clear(img.ColorRgb8(190, 212, 235));
    img.fillRect(
      front,
      x1: 40,
      y1: 40,
      x2: 160,
      y2: 200,
      color: img.ColorRgb8(10, 25, 60),
    );
    final back = img.Image(width: 400, height: 252)
      ..clear(img.ColorRgb8(230, 230, 230));
    img.fillRect(
      back,
      x1: 0,
      y1: 30,
      x2: 399,
      y2: 90,
      color: img.ColorRgb8(20, 20, 20),
    );
    final balanced = [balanceColors(front), balanceColors(back)];
    expect(balanced.first, isNull);
    expect(balanced.last, isNotNull);

    // Without a difference in the table, the card itself is pale blue.
    matchTables(
      [front, back],
      [
        [120, 100, 80],
        [120, 100, 80],
      ],
      balanced,
    );
    expect(front.getPixel(300, 200).b, 235);

    matchTables(
      [front, back],
      [
        [120, 112, 104],
        [140, 114, 93],
      ],
      balanced,
    );
    final white = front.getPixel(300, 200);
    expect(white.b - white.r, lessThan(16));
    expect(white.b, greaterThanOrEqualTo(white.r));
    expect(back.getPixel(300, 200).b, 230);
  });

  test('the colour of the table stays with the picture', () {
    final jpeg = img.encodeJpg(img.Image(width: 20, height: 12));
    expect(tableIn(jpeg), isNull);
    final noted = withTable(jpeg, [140, 114, 93]);
    expect(tableIn(noted), [140, 114, 93]);
    expect(img.decodeJpg(noted)!.width, 20);
  });
}
