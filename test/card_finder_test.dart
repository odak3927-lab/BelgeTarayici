import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:belge_tarayici/card_camera.dart';
import 'package:belge_tarayici/card_finder.dart';
import 'package:belge_tarayici/card_fixer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

typedef _P = math.Point<double>;

void main() {
  const frame = CardFrame(.88 * .75);

  /// A light card on a dark table, seen by a phone tilted by [tilt] and turned
  /// by [turn] degrees.
  ({img.Image photo, List<_P> corners}) scene({
    double tilt = 0,
    double turn = 0,
    int width = 960,
  }) {
    final height = width * 4 ~/ 3;
    final focal = .77 * height;
    final w = .84 * width, h = w / cardRatio;
    final a = tilt * math.pi / 180, b = turn * math.pi / 180;
    _P seen(double u, double v) {
      final x = u * w / 2, y = v * h / 2;
      final flatX = x * math.cos(b) - y * math.sin(b);
      final flatY = x * math.sin(b) + y * math.cos(b);
      final near = focal / (focal + flatY * math.sin(a));
      return _P(
        width / 2 + flatX * near,
        height / 2 + flatY * math.cos(a) * near,
      );
    }

    img.Image area(img.Image on, List<_P> points, img.Color color) =>
        img.fillPolygon(
          on,
          vertices: [for (final p in points) img.Point(p.x, p.y)],
          color: color,
        );
    final photo = img.Image(width: width, height: height)
      ..clear(img.ColorRgb8(90, 70, 55));
    area(photo, [
      seen(-1, -1),
      seen(1, -1),
      seen(1, 1),
      seen(-1, 1),
    ], img.ColorRgb8(200, 210, 215));
    // A square of print in the middle of the card.
    final side = h * .4 / w;
    area(photo, [
      seen(-side, -.4),
      seen(side, -.4),
      seen(side, .4),
      seen(-side, .4),
    ], img.ColorRgb8(40, 40, 60));
    return (
      photo: photo,
      corners: [seen(-1, -1), seen(1, -1), seen(-1, 1), seen(1, 1)],
    );
  }

  GreyImage grey(img.Image image) => GreyImage(
    Uint8List.fromList([for (final p in image) p.luminance.round()]),
    image.width,
    image.height,
  );

  test('turns camera frames upright', () {
    // Two rows of three pixels, each row with one unused byte at its end.
    final plane = Uint8List.fromList([1, 2, 3, 0, 4, 5, 6, 0]);
    List<int> turned(int turns) => GreyImage.fromPlane(
      plane,
      width: 3,
      height: 2,
      rowStride: 4,
      pixelStride: 1,
      quarterTurns: turns,
    ).bytes;
    expect(turned(0), [1, 2, 3, 4, 5, 6]);
    expect(turned(1), [4, 1, 5, 2, 6, 3]);
    expect(turned(2), [6, 5, 4, 3, 2, 1]);
    expect(turned(3), [3, 6, 2, 5, 1, 4]);
  });

  for (final (tilt, turn) in [
    (0.0, 0.0),
    (0.0, 3.0),
    (20.0, 0.0),
    (-22.0, 2.0),
  ]) {
    test('finds a card at a tilt of $tilt and a turn of $turn', () {
      final made = scene(tilt: tilt, turn: turn, width: 480);
      final image = grey(made.photo);
      final place = frame.on(image.width, image.height);
      final card = findCard(image, place)!;
      final found = [
        card.topLeft,
        card.topRight,
        card.bottomLeft,
        card.bottomRight,
      ];
      for (final (i, corner) in found.indexed) {
        expect(corner.distanceTo(made.corners[i]), lessThan(5));
      }
      if (tilt == 0) expect(placeInFrame(card, place), CardPlace.inPlace);
    });
  }

  test('sees no card on an empty table', () {
    final image = GreyImage(
      Uint8List(480 * 640)..fillRange(0, 9999, 90),
      480,
      640,
    );
    final place = frame.on(480, 640);
    expect(findCard(image, place), isNull);
    expect(placeInFrame(null, place), CardPlace.none);
  });

  test('says where the card should go', () {
    final place = frame.on(480, 640);
    Corners card(double size, {double fall = 0}) {
      final w = place.width * size / 2, h = w / cardRatio;
      return (
        topLeft: _P(240 - w, 320 - h - fall),
        topRight: _P(240 + w, 320 - h + fall),
        bottomLeft: _P(240 - w, 320 + h - fall),
        bottomRight: _P(240 + w, 320 + h + fall),
      );
    }

    expect(placeInFrame(card(.7), place), CardPlace.tooFar);
    expect(placeInFrame(card(1.1), place), CardPlace.tooClose);
    expect(placeInFrame(card(.95, fall: 40), place), CardPlace.askew);
    expect(placeInFrame(card(.95), place), CardPlace.inPlace);
  });

  test('a black band near the edge is not taken for the edge', () {
    // The red above the band is just as light as the table.
    final photo = img.Image(width: 1200, height: 1600)
      ..clear(img.ColorRgb8(127, 91, 70));
    const left = 120, top = 497, wide = 960, high = 605;
    void area(int from, int to, img.Color color) => img.fillRect(
      photo,
      x1: left,
      y1: top + from,
      x2: left + wide - 1,
      y2: top + to - 1,
      color: color,
    );
    area(0, high, img.ColorRgb8(200, 62, 30));
    area(52, 175, img.ColorRgb8(30, 28, 30));
    area(175, high, img.ColorRgb8(235, 130, 60));
    final card = cutCard(photo, frame);
    final x = card.width ~/ 2;
    // Nearly a tenth of the height is above the band.
    final above = card.getPixel(x, (card.height * .05).round());
    expect(above.r, greaterThan(150));
    expect(card.getPixel(x, (card.height * .1).round()).r, lessThan(60));
    expect(card.getPixel(x, card.height - 4).r, greaterThan(150));
  });

  test('the grain and shadow of a wooden table are not the edge', () {
    final photo = img.Image(width: 1200, height: 1600);
    final random = math.Random(3);
    // Long light and dark lines, as clear as the edge of the card.
    var shade = 0;
    for (var y = 0; y < photo.height; y++) {
      if (y % 9 == 0) shade = random.nextInt(70) - 35;
      for (var x = 0; x < photo.width; x++) {
        photo.setPixelRgb(x, y, 190 + shade, 172 + shade, 150 + shade);
      }
    }
    const left = 120, top = 497, wide = 960, high = 605;
    for (var x = 0; x < 16; x++) {
      for (var y = top; y < top + high; y++) {
        // Darker towards the card.
        final p = photo.getPixel(left - 1 - x, y);
        final light = .3 + .02 * x;
        photo.setPixelRgb(p.x, p.y, p.r * light, p.g * light, p.b * light);
      }
    }
    img.fillRect(
      photo,
      x1: left,
      y1: top,
      x2: left + wide - 1,
      y2: top + high - 1,
      color: img.ColorRgb8(232, 236, 250),
    );
    img.fillRect(
      photo,
      x1: left + 300,
      y1: top + 200,
      x2: left + 700,
      y2: top + 400,
      color: img.ColorRgb8(200, 60, 30),
    );
    final card = cutCard(photo, frame);
    for (final (x, y) in [(.3, .01), (.7, .01), (.3, .99), (.7, .99)]) {
      final pixel = card.getPixel(
        (card.width * x).round(),
        (card.height * y).round(),
      );
      expect(pixel.b, greaterThan(225), reason: '$x $y');
    }
    for (final y in [.2, .8]) {
      final row = (card.height * y).round();
      expect(card.getPixel(8, row).b, greaterThan(225));
      expect(card.getPixel(card.width - 9, row).b, greaterThan(225));
    }
  });

  test('a photo taken at an angle becomes a straight card', () {
    final card = cutCard(scene(tilt: 24, turn: 2, width: 1200).photo, frame);
    expect(card.width / card.height, closeTo(cardRatio, .02));
    final straight = straightenCard(card) ?? card;
    // Nothing of the table is left along the sides.
    for (final (x, y) in [(.5, .01), (.5, .99), (.01, .5), (.99, .5)]) {
      final pixel = straight.getPixel(
        (straight.width * x).round(),
        (straight.height * y).round(),
      );
      expect(pixel.g, greaterThan(180), reason: '$x $y');
    }
    // The square is a square again.
    final row = [
      for (var x = 0; x < straight.width; x++)
        if (straight.getPixel(x, straight.height ~/ 2).g < 100) x,
    ];
    final column = [
      for (var y = 0; y < straight.height; y++)
        if (straight.getPixel(straight.width ~/ 2, y).g < 100) y,
    ];
    expect(row.length / column.length, closeTo(1, .06));
    expect(
      (row.first + row.last) / 2,
      closeTo(straight.width / 2, straight.width * .02),
    );
  });

  test('cuts a card out of a photo that the phone stored sideways', () async {
    final folder = await Directory.systemTemp.createTemp('kart_foto');
    addTearDown(() => folder.delete(recursive: true));
    // Turned to the left, with a note that it must be turned back.
    final stored = img.copyRotate(scene(tilt: 10).photo, angle: -90)
      ..exif.imageIfd.orientation = 6;
    final photo = File('${folder.path}/foto.jpg');
    await photo.writeAsBytes(img.encodeJpg(stored));
    final path = await cutCardFile(photo.path, frame);
    addTearDown(() => File(path).delete());
    expect(await photo.exists(), isFalse);
    final card = img.decodeJpg(await File(path).readAsBytes())!;
    expect(card.width / card.height, closeTo(cardRatio, .02));
    expect(card.getPixel(card.width ~/ 2, card.height ~/ 2).g, lessThan(80));
    expect(
      card.getPixel(card.width ~/ 10, card.height ~/ 2).g,
      greaterThan(180),
    );
  });

  test('without visible edges it takes the area of the frame', () {
    final photo = img.Image(width: 900, height: 1200)
      ..clear(img.ColorRgb8(200, 200, 200));
    final card = cutCard(photo, frame);
    expect(card.width / card.height, closeTo(cardRatio, .02));
    expect(card.width, closeTo(.88 * 900, 3));
  });
}
