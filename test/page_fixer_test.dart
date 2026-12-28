import 'dart:math' as math;
import 'dart:typed_data';

import 'package:belge_tarayici/page_bend.dart';
import 'package:belge_tarayici/page_fixer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

const _width = 800, _height = 1100;

img.Image _paper() =>
    img.Image(width: _width, height: _height)
      ..clear(img.ColorRgb8(255, 255, 255));

void _dot(img.Image image, int x, double y, int grey) {
  final color = img.ColorRgb8(grey, grey, grey);
  for (var dy = 0; dy < 3; dy++) {
    for (var dx = 0; dx < 3; dx++) {
      image.setPixel(x + dx, y.round() + dy, color);
    }
  }
}

/// Word-like marks on lines that tilt by [top] at the top of the page and by
/// [bottom] at the bottom, as fractions of half the page width.
img.Image _text({double top = 0, double bottom = 0}) {
  final image = _paper();
  final random = math.Random(3);
  for (var line = 120; line < _height - 120; line += 36) {
    final tilt = top + (bottom - top) * line / _height;
    for (var x = 90; x < _width - 90; x += 4) {
      if (random.nextInt(4) == 0) continue;
      final lift = tilt * (2 * x / _width - 1) * _width;
      _dot(image, x, line + lift + random.nextInt(9), 30);
    }
  }
  return image;
}

/// How far a mark stands below its line. Never a slope over several marks,
/// because that looks like the lines of a curled page.
double _wave(int x, int line) => ((x + 13 * line) * 7919 % 101 % 9).toDouble();

/// A straight column of lines between [left] and [right].
img.Image _column(int left, int right) {
  final page = _paper();
  for (var line = 120; line < _height - 120; line += 36) {
    for (var x = left; x < right; x += 4) {
      _dot(page, x, line + _wave(x, line), 30);
    }
  }
  return page;
}

int _inkCount(img.Image image) =>
    image.where((pixel) => pixel.luminance < 110).length;

Uint8List _jpeg(img.Image image) => img.encodeJpg(image, quality: 95);

Uint8List _luma(img.Image image) =>
    Uint8List.fromList([for (final pixel in image) pixel.r.toInt()]);

void main() {
  test('finds a tilt that changes down the page', () {
    final bend = findBend(
      _luma(_text(top: -.04, bottom: -.01)),
      _width,
      _height,
    )!;
    expect(bend.offset(1, .15) - bend.offset(-1, .15), closeTo(-.071, .008));
    expect(bend.offset(1, .85) - bend.offset(-1, .85), closeTo(-.029, .008));
  });

  test('straightens a tilted page without cutting it', () {
    final fixed = img.decodeJpg(fixPage(_jpeg(_text(top: .04, bottom: .02)))!)!;
    expect(fixed.width, _width);
    expect(fixed.height, greaterThan(_height));
    expect(findBend(_luma(fixed), fixed.width, fixed.height), isNull);
  });

  /// [_text] on a page whose right side sinks into the fold: the lines run
  /// together there, and the letters get narrower.
  img.Image curled() {
    final flat = _text();
    final page = _paper();
    for (var x = 0; x < _width; x++) {
      final near = math.max(0, x / _width - .75) / .25;
      final shrink = 1 - .16 * near * near;
      for (var y = 0; y < _height; y++) {
        final from = _height / 2 + (y - _height / 2) / shrink;
        if (from < 0 || from >= _height - 1) continue;
        page.setPixel(x, y, flat.getPixelInterpolate(x, from));
      }
    }
    return page;
  }

  /// How much darker the lines are than the gaps between them, near the right
  /// side of the page.
  double clearness(img.Image page) {
    final rows = [
      for (var y = 100; y < page.height - 100; y++)
        () {
          var dark = 0;
          for (var x = page.width - 200; x < page.width - 60; x++) {
            if (page.getPixel(x, y).luminance < 150) dark++;
          }
          return dark;
        }(),
    ];
    final empty = rows.where((dark) => dark < 4).length;
    return empty / rows.length;
  }

  test('straightens lines that curl into the fold', () {
    final page = curled();
    final fixed = img.decodeJpg(fixPage(_jpeg(page))!)!;
    expect(clearness(page), lessThan(.65));
    expect(clearness(fixed), greaterThan(.72));
    // Squeezed letters get some of their width back.
    expect(fixed.width, greaterThan(_width + 5));
  });

  img.Image shaded(img.Image page, double Function(int x) light) {
    for (final pixel in page) {
      final part = light(pixel.x);
      pixel.setRgb(pixel.r * part, pixel.g * part, pixel.b * part);
    }
    return page;
  }

  test('cuts at the shadow of the fold', () {
    final page = _column(90, 640);
    for (var line = 150; line < 950; line += 36) {
      for (var x = 760; x < _width - 3; x += 4) {
        _dot(page, x, line + _wave(x, line), 30);
      }
    }
    // Darkest at 740, and lighter again on the next page.
    shaded(page, (x) => x < 740 ? .82 - .3 * math.pow(x / 740, 6) : .75);
    final fixed = img.decodeJpg(fixPage(_jpeg(page))!)!;
    expect(fixed.width, inInclusiveRange(680, 745));
    expect(_inkCount(fixed), closeTo(_inkCount(_column(90, 640)), 1500));
    for (var y = 50; y < _height - 50; y += 50) {
      expect(fixed.getPixel(fixed.width - 8, y).luminance, greaterThan(245));
    }
  });

  test('keeps a coloured bar printed along the side', () {
    final page = _column(90, 640);
    for (final pixel in page) {
      if (pixel.x >= 740) pixel.setRgb(90, 150, 220);
    }
    shaded(page, (x) => .8);
    final fixed = fixPage(_jpeg(page));
    if (fixed != null) {
      final shown = img.decodeJpg(fixed)!;
      expect(shown.width, greaterThan(_width - 30));
    }
  });

  test('keeps pale colours of a photo in a thin frame', () {
    final page = _text();
    img.fillRect(
      page,
      x1: 200,
      y1: 200,
      x2: 600,
      y2: 500,
      color: img.ColorRgb8(0, 0, 0),
    );
    img.fillRect(
      page,
      x1: 206,
      y1: 206,
      x2: 594,
      y2: 494,
      color: img.ColorRgb8(255, 255, 255),
    );
    img.fillRect(
      page,
      x1: 260,
      y1: 260,
      x2: 340,
      y2: 460,
      color: img.ColorRgb8(60, 70, 120),
    );
    // A white blouse in front of white.
    img.fillRect(
      page,
      x1: 400,
      y1: 260,
      x2: 480,
      y2: 460,
      color: img.ColorRgb8(238, 236, 230),
    );
    shaded(page, (x) => .75);
    final fixed = img.decodeJpg(fixPage(_jpeg(page))!)!;
    final blouse = fixed.getPixel(440, 360).luminance;
    expect(blouse, inInclusiveRange(222, 246));
    expect(fixed.getPixel(540, 360).luminance - blouse, greaterThan(8));
  });

  test('leaves straight, blank and photo-like pages alone', () {
    expect(fixPage(_jpeg(_text())), isNull);
    expect(fixPage(_jpeg(_paper())), isNull);
    final photo = _paper();
    for (final pixel in photo) {
      final value = 130 + 80 * math.sin(pixel.x / 90) * math.cos(pixel.y / 70);
      pixel.setRgb(value, value, value);
    }
    expect(fixPage(_jpeg(photo)), isNull);
  });

  test('leaves a picture without a paper margin alone', () {
    final picture = _text(top: .04, bottom: .02);
    for (final pixel in picture) {
      if (pixel.x < 60 || pixel.x > 740) pixel.setRgb(40, 90, 160);
    }
    expect(fixPage(_jpeg(picture)), isNull);
  });

  test('turns grey, unevenly lit paper white and keeps the writing', () {
    final page = _text();
    for (final pixel in page) {
      final light = .72 + .16 * pixel.x / _width;
      pixel.setRgb(pixel.r * light, pixel.g * light, pixel.b * light * .97);
    }
    final fixed = img.decodeJpg(fixPage(_jpeg(page))!)!;
    for (final x in const [40, 400, 760]) {
      expect(fixed.getPixel(x, 60).luminance, greaterThan(248));
    }
    expect(_inkCount(fixed), closeTo(_inkCount(_text()), 2500));
  });

  test('cuts off a strip of the neighbouring page', () {
    final page = _column(60, 560);
    for (var line = 150; line < 950; line += 36) {
      for (var x = 700; x < _width - 3; x += 4) {
        _dot(page, x, line + _wave(x, line), 30);
      }
    }
    final fixed = img.decodeJpg(fixPage(_jpeg(page))!)!;
    expect(fixed.width, inInclusiveRange(570, 695));
    expect(_inkCount(fixed), closeTo(_inkCount(_column(60, 560)), 300));
  });

  test('cuts at the page edge, but not when there are margin notes', () {
    img.Image withEdge() {
      final page = _column(200, 700);
      for (var y = 0; y < _height; y++) {
        for (var x = 100; x < 106; x++) {
          page.setPixelRgb(x, y, 190, 190, 190);
        }
      }
      return page;
    }

    final fixed = img.decodeJpg(fixPage(_jpeg(withEdge()))!)!;
    expect(fixed.width, inInclusiveRange(685, 705));

    final notes = withEdge();
    for (var x = 30; x < 80; x += 4) {
      _dot(notes, x, 500, 30);
      _dot(notes, x, 530, 30);
    }
    final kept = fixPage(_jpeg(notes));
    if (kept != null) {
      expect(img.decodeJpg(kept)!.width, _width);
      expect(_inkCount(img.decodeJpg(kept)!), closeTo(_inkCount(notes), 300));
    }
  });

  test('never cuts along the edge of a text column', () {
    for (final (left, right) in const [(60, 700), (100, 740), (40, 760)]) {
      final fixed = fixPage(_jpeg(_column(left, right)));
      if (fixed != null) expect(img.decodeJpg(fixed)!.width, _width);
    }
  });

  test('keeps words that end at the border of a tightly cropped page', () {
    final page = _column(60, 640);
    for (var line = 120; line < _height - 120; line += 36) {
      for (var x = 720; x < _width - 3; x += 4) {
        if (line % 72 == 48) _dot(page, x, line + _wave(x, line), 30);
      }
      for (var x = 640; x < 720; x += 4) {
        if (line % 72 != 48) _dot(page, x, line + _wave(x, line), 30);
      }
    }
    final fixed = fixPage(_jpeg(page));
    if (fixed != null) {
      expect(_inkCount(img.decodeJpg(fixed)!), closeTo(_inkCount(page), 300));
    }
  });

  test('clears a dark corner of the table', () {
    final page = _text();
    for (var y = 0; y < 70; y++) {
      for (var x = 0; x < 90 - y; x++) {
        page.setPixelRgb(x, y, 60, 50, 40);
      }
    }
    final fixed = img.decodeJpg(fixPage(_jpeg(page))!)!;
    expect(fixed.getPixel(10, 10).luminance, greaterThan(248));
    expect(_inkCount(fixed), closeTo(_inkCount(_text()), 300));
  });

  test('clears a pale smear near the border, not a page number', () {
    final page = _text();
    final random = math.Random(5);
    for (var x = 60; x < 300; x++) {
      for (var y = 0; y < 14; y++) {
        final grey = 185 + random.nextInt(60);
        page.setPixelRgb(x, 1082 - x ~/ 12 + y, grey, grey, grey);
      }
    }
    for (var x = 390; x < 410; x += 4) {
      _dot(page, x, 1060, 30);
    }
    final fixed = img.decodeJpg(fixPage(_jpeg(page))!)!;
    var smear = 0;
    for (var x = 60; x < 300; x++) {
      for (var y = 1040; y < 1100; y++) {
        if (fixed.getPixel(x, y).luminance < 240) smear++;
      }
    }
    expect(smear, 0);
    expect(fixed.getPixel(391, 1061).luminance, lessThan(80));
  });

  test('removes the line along the paper edge, not one above a number', () {
    img.Image page({required bool number}) {
      final page = _text();
      for (var x = 60; x < 600; x++) {
        page.setPixelRgb(x, 1072 + x ~/ 100, 20, 20, 20);
      }
      if (number) {
        for (var x = 200; x < 520; x += 4) {
          _dot(page, x, 1090, 30);
        }
      }
      return page;
    }

    int ink(img.Image page) =>
        _inkCount(img.copyCrop(page, x: 0, y: 1060, width: _width, height: 24));
    final cleaned = img.decodeJpg(fixPage(_jpeg(page(number: false)))!)!;
    expect(ink(cleaned), 0);
    expect(_inkCount(cleaned), greaterThan(_inkCount(_text()) * .8));
    final kept = fixPage(_jpeg(page(number: true)));
    expect(kept == null ? 540 : ink(img.decodeJpg(kept)!), greaterThan(400));
  });

  test('removes the line of the paper edge at the side, not a table', () {
    img.Image page({required bool table}) {
      final page = _column(90, 640);
      for (var y = 60; y < 1050; y++) {
        // The edge is so thin that it is seen in pieces.
        if (!table && y % 40 > 27) continue;
        page.setPixelRgb(776 - y ~/ 100, y, 40, 40, 60);
      }
      if (table) {
        for (var y = 60; y < 1050; y += 90) {
          for (var x = 60; x < 776 - y ~/ 100; x++) {
            page.setPixelRgb(x, y, 40, 40, 60);
          }
        }
      }
      return page;
    }

    int ink(img.Image page) =>
        _inkCount(img.copyCrop(page, x: 760, y: 0, width: 40, height: 1100));
    final cleaned = img.decodeJpg(fixPage(_jpeg(page(table: false)))!)!;
    expect(ink(cleaned), 0);
    expect(_inkCount(cleaned), closeTo(_inkCount(_column(90, 640)), 1500));
    final kept = fixPage(_jpeg(page(table: true)));
    expect(kept == null ? 990 : ink(img.decodeJpg(kept)!), greaterThan(800));
  });

  test('leaves no line where the table shows at the last pixels', () {
    // Not a multiple of the small copy that everything is measured in.
    final page = img.copyExpandCanvas(
      _text(top: .02, bottom: .01),
      newWidth: 801,
      newHeight: 1101,
      position: img.ExpandCanvasPosition.topLeft,
      backgroundColor: img.ColorRgb8(40, 40, 40),
    );
    final fixed = img.decodeJpg(fixPage(_jpeg(page))!)!;
    for (final pixel in fixed) {
      if (pixel.x < fixed.width - 60) continue;
      expect(pixel.luminance, greaterThan(150), reason: '$pixel');
    }
  });

  /// The darkest pixel of an area, given in parts of the page.
  num darkestOf(img.Image page, double x1, double y1, double x2, double y2) {
    var low = 255.0;
    for (var y = (y1 * page.height).round(); y < y2 * page.height; y++) {
      for (var x = (x1 * page.width).round(); x < x2 * page.width; x++) {
        low = math.min(low, page.getPixel(x, y).luminance.toDouble());
      }
    }
    return low;
  }

  void box(img.Image page, int x, int y, int wide, int high) => img.fillRect(
    page,
    x1: x,
    y1: y,
    x2: x + wide - 1,
    y2: y + high - 1,
    color: img.ColorRgb8(60, 60, 60),
  );

  test('removes a wedge of the table at the top and crumbs at the side', () {
    final page = _text(top: .1, bottom: .05);
    final w = page.width;
    img.fillPolygon(
      page,
      vertices: [
        img.Point(w * .02, 0),
        img.Point(w * .1, 0),
        img.Point(w * .02, w * .015),
      ],
      color: img.ColorRgb8(40, 30, 25),
    );
    for (final (i, y) in [300, 330, 600, 640].indexed) {
      box(page, w - 30 + i % 2, y, 4, 18);
    }
    final fixed = img.decodeJpg(fixPage(_jpeg(page))!)!;
    expect(darkestOf(fixed, 0, 0, .12, .04), greaterThan(200));
    expect(darkestOf(fixed, .95, .1, 1, .9), greaterThan(200));
  });

  test('keeps numbers and a pencil line in the margin', () {
    for (final (wide, high, places) in [
      (12, 18, [300, 500, 700]),
      (3, 60, [300]),
    ]) {
      final page = _text(top: .1, bottom: .05);
      for (final y in places) {
        box(page, page.width - 40, y, wide, high);
      }
      final fixed = fixPage(_jpeg(page));
      final after = fixed == null ? page : img.decodeJpg(fixed)!;
      expect(darkestOf(after, .9, .1, 1, .9), lessThan(130));
    }
  });

  test('keeps a column of writing close to the side', () {
    final page = _column(12, 640);
    final fixed = fixPage(_jpeg(page));
    if (fixed != null) {
      expect(
        _inkCount(img.decodeJpg(fixed)!),
        closeTo(_inkCount(page), _inkCount(page) * .06),
      );
    }
  });

  test('whitens paper on which the light changes its colour', () {
    img.Image page({required bool printed}) {
      final page = _column(150, 700);
      for (final pixel in page) {
        final across = ((pixel.x - 130) / 110).abs();
        final down = ((pixel.y - 700) / 260).abs();
        final near = math.max(0.0, 1 - math.max(across, down));
        // Printed colour begins all at once, light does so bit by bit.
        final tint = printed
            ? (near > .3 ? .07 : 0.0)
            : .09 * math.min(1.0, near * 1.6);
        pixel.setRgb(
          pixel.r * .75 * (1 - tint),
          pixel.g * .75,
          pixel.b * .75 * (1 + tint / 3),
        );
      }
      return page;
    }

    num red(img.Image page) => page.getPixel(110, 700).r;
    expect(
      red(img.decodeJpg(fixPage(_jpeg(page(printed: false)))!)!),
      greaterThan(250),
    );
    expect(
      red(img.decodeJpg(fixPage(_jpeg(page(printed: true)))!)!),
      lessThan(246),
    );
  });

  test('removes a grainy strip but keeps writing next to it', () {
    final page = _text();
    final random = math.Random(5);
    for (var y = 200; y < 1000; y++) {
      for (var x = 755; x < 785; x++) {
        final grey = 140 + random.nextInt(116);
        page.setPixelRgb(x, y, grey, grey, grey);
      }
    }
    double mean(img.Image image, int left, int right) {
      var sum = 0.0;
      for (var y = 250; y < 950; y++) {
        for (var x = left; x < right; x++) {
          sum += image.getPixel(x, y).r;
        }
      }
      return sum / (700 * (right - left));
    }

    final fixed = img.decodeJpg(fixPage(_jpeg(page))!)!;
    expect(mean(page, 760, 780), lessThan(205));
    expect(mean(fixed, 760, 780), greaterThan(235));
    expect(mean(fixed, 640, 715), closeTo(mean(page, 640, 715), 2));
  });

  test('evens out a sharp shadow and keeps a picture as it is', () {
    final page = _text();
    for (final pixel in page) {
      if (pixel.x >= 250 && pixel.x < 550 && pixel.y >= 400 && pixel.y < 620) {
        // Light at the top, like a sky.
        final light = pixel.y < 480 ? 205 : 90;
        pixel.setRgb(light, light, light - 60);
      }
      final shade = pixel.x + (_height - pixel.y) < 420 ? .6 : .85;
      pixel.setRgb(pixel.r * shade, pixel.g * shade, pixel.b * shade * .95);
    }
    final fixed = img.decodeJpg(fixPage(_jpeg(page))!)!;
    expect(fixed.getPixel(30, 1060).luminance, greaterThan(245));
    expect(fixed.getPixel(700, 60).luminance, greaterThan(245));
    final sky = fixed.getPixel(400, 440), ground = fixed.getPixel(400, 560);
    expect(sky.r, closeTo(205, 14));
    expect(sky.r - sky.b, greaterThan(40));
    expect(ground.r, closeTo(90, 12));
  });

  test('darkens faint print', () {
    final page = _text();
    for (final pixel in page) {
      final value = pixel.r < 128 ? 125 : 215;
      pixel.setRgb(value, value, value);
    }
    final fixed = img.decodeJpg(fixPage(_jpeg(page))!)!;
    expect(_inkCount(fixed), greaterThan(_inkCount(_text()) * .6));
  });

  test('sets leaning margins upright', () {
    final page = _paper();
    double left(int y) => 120 + (y - 550) * .05;
    double right(int y) => 680 - (y - 550) * .05;
    for (var line = 100; line < 1000; line += 36) {
      for (var x = left(line); x < right(line); x += 4) {
        _dot(page, x.round(), line + x.round() % 9, 30);
      }
    }
    final lean = findLean(_luma(page), _width, _height)!;
    expect(lean.left, closeTo(.05, .006));
    expect(lean.right, closeTo(-.05, .006));
    final fixed = img.decodeJpg(fixPage(_jpeg(page))!)!;
    expect(findLean(_luma(fixed), fixed.width, fixed.height), isNull);
    expect(findLean(_luma(_text()), _width, _height), isNull);
  });
}
