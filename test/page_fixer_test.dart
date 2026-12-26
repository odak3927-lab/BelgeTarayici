import 'dart:math' as math;
import 'dart:typed_data';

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

  test('leaves a dark picture with tilted lines alone', () {
    final picture = _text(top: .04, bottom: .02);
    for (final pixel in picture) {
      pixel.setRgb(pixel.r * .7, pixel.g * .7, pixel.b * .7);
    }
    expect(fixPage(_jpeg(picture)), isNull);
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
}
