import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:belge_tarayici/card_finder.dart';
import 'package:belge_tarayici/card_fixer.dart';
import 'package:belge_tarayici/print_border.dart';
import 'package:belge_tarayici/print_colour.dart';
import 'package:belge_tarayici/print_finder.dart';
import 'package:belge_tarayici/print_fixer.dart';
import 'package:belge_tarayici/print_strip.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

/// A photo with a white border on a table with grain and uneven light. The
/// left third of the photo is red, the rest is green.
img.Image scene(
  List<img.Point> corners, {
  int width = 900,
  int height = 1200,
  bool grain = true,
}) {
  final random = math.Random(4);
  final picture = img.Image(width: width, height: height, numChannels: 4);
  for (final pixel in picture) {
    final light =
        1 +
        .3 * (pixel.x / width - .5) +
        (grain ? .08 * math.sin(pixel.y / 7 + pixel.x / 90) : 0);
    final noise = random.nextInt(7) - 3;
    pixel.setRgba(
      95 * light + noise,
      66 * light + noise,
      45 * light + noise,
      255,
    );
  }
  final [a, b, c, d] = corners;
  final view = CardView([a, b, c, d]);
  void area(double l, double t, double r, double bottom, img.Color color) {
    img.fillPolygon(
      picture,
      vertices: [
        for (final (u, v) in [(l, t), (r, t), (r, bottom), (l, bottom)])
          img.Point(view.at(u, v).x, view.at(u, v).y),
      ],
      color: color,
    );
  }

  area(0, 0, 1, 1, img.ColorRgba8(222, 218, 205, 255));
  area(.04, .05, .35, .95, img.ColorRgba8(170, 60, 55, 255));
  area(.35, .05, .96, .95, img.ColorRgba8(70, 120, 60, 255));
  return picture;
}

double worst(List<img.Point> found, List<img.Point> real) => [
  for (var i = 0; i < 4; i++)
    math.sqrt(
      math.pow(found[i].x - real[i].x, 2) + math.pow(found[i].y - real[i].y, 2),
    ),
].reduce(math.max);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final shapes = {
    'lying': [
      img.Point(110, 380),
      img.Point(800, 350),
      img.Point(125, 850),
      img.Point(815, 822),
    ],
    'standing and small': [
      img.Point(300, 300),
      img.Point(610, 320),
      img.Point(272, 740),
      img.Point(585, 762),
    ],
    'seen at an angle': [
      img.Point(210, 250),
      img.Point(700, 262),
      img.Point(150, 930),
      img.Point(770, 940),
    ],
  };
  for (final MapEntry(key: name, value: corners) in shapes.entries) {
    test('finds a photo that is $name', () {
      final picture = scene(corners);
      final small = img.copyResize(
        picture,
        width: 360,
        interpolation: img.Interpolation.average,
      );
      final found = findPrint(
        SmallPicture.fromRgba(small.toUint8List(), small.width, small.height),
      )!;
      expect(
        worst([
          for (final p in [
            found.corners.topLeft,
            found.corners.topRight,
            found.corners.bottomLeft,
            found.corners.bottomRight,
          ])
            img.Point(p.x * 2.5, p.y * 2.5),
        ], corners),
        lessThan(14),
      );
      expect(found.sure, isTrue);
    });
  }

  test('is not sure of a photo that is not all in view', () {
    final picture = scene([
      img.Point(210, 250),
      img.Point(700, 262),
      img.Point(190, 1300),
      img.Point(720, 1310),
    ]);
    final small = img.copyResize(
      picture,
      width: 300,
      interpolation: img.Interpolation.average,
    );
    final found = findPrint(
      SmallPicture.fromRgba(small.toUint8List(), small.width, small.height),
    );
    expect(found?.sure ?? false, isFalse);
  });

  test('finds a photo on a light table with grain of the same tones', () {
    final random = math.Random(7);
    final picture = img.Image(width: 600, height: 800, numChannels: 4);
    final veins = [
      for (var i = 0; i < 90; i++)
        (random.nextInt(800), random.nextDouble() * 6, random.nextDouble()),
    ];
    final dark = List.filled(800, 0.0);
    for (final (at, wide, much) in veins) {
      for (var y = 0; y < 800; y++) {
        dark[y] += 24 * much * math.exp(-math.pow((y - at) / (1 + wide), 2));
      }
    }
    for (final p in picture) {
      final wave = (p.y + 9 * math.sin(p.x / 130)).round().clamp(0, 799);
      final grey = 196 - math.min(70, dark[wave]) - .05 * p.x;
      p.setRgba(grey + random.nextInt(9), grey - 6, grey - 22, 255);
    }
    // A room with light and dark parts like those of the table.
    img.fillRect(
      picture,
      x1: 140,
      y1: 200,
      x2: 460,
      y2: 640,
      color: img.ColorRgba8(128, 118, 112, 255),
    );
    img.fillRect(
      picture,
      x1: 190,
      y1: 300,
      x2: 330,
      y2: 560,
      color: img.ColorRgba8(35, 40, 60, 255),
    );
    img.fillRect(
      picture,
      x1: 350,
      y1: 260,
      x2: 420,
      y2: 480,
      color: img.ColorRgba8(190, 180, 165, 255),
    );
    final small = img.copyResize(
      picture,
      width: 300,
      interpolation: img.Interpolation.average,
    );
    final found = findPrint(
      SmallPicture.fromRgba(small.toUint8List(), 300, 400),
    )!;
    expect(found.sure, isTrue);
    expect(
      found.corners.topLeft.distanceTo(const math.Point(70, 100)),
      lessThan(4),
    );
    expect(
      found.corners.bottomRight.distanceTo(const math.Point(230, 320)),
      lessThan(4),
    );
  });

  test('sees the colours of a camera frame', () {
    // As bright as the table everywhere, so only its colour tells.
    final bytes = Uint8List(480 * 640)..fillRange(0, 480 * 640, 120);
    GreyImage colour(int table, int photo) {
      final out = Uint8List(240 * 320)..fillRange(0, 240 * 320, table);
      for (var y = 80; y < 240; y++) {
        out.fillRange(y * 240 + 50, y * 240 + 190, photo);
      }
      return GreyImage(out, 240, 320);
    }

    final small = SmallPicture.fromFrame(
      GreyImage(
        bytes,
        480,
        640,
        colours: () => [colour(120, 160), colour(130, 100)],
      ),
    );
    expect(small.channels, hasLength(3));
    final found = findPrint(small, quick: true)!;
    expect(
      found.corners.topLeft.distanceTo(const math.Point(50, 80)),
      lessThan(3),
    );
  });

  test('sees no photo on an empty table', () {
    final empty = img.Image(width: 300, height: 400, numChannels: 4)
      ..clear(img.ColorRgba8(90, 70, 50, 255));
    expect(
      findPrint(SmallPicture.fromRgba(empty.toUint8List(), 300, 400)),
      null,
    );
    expect(
      findPrint(
        SmallPicture.fromFrame(
          GreyImage(
            Uint8List(480 * 640)..fillRange(0, 480 * 640, 80),
            480,
            640,
          ),
        ),
      ),
      null,
    );
  });

  test('tells one photo from the next', () {
    Float64List lookOf(img.Image picture) {
      final small = SmallPicture.fromFrame(
        GreyImage(
          Uint8List.fromList([for (final p in picture) p.luminance.round()]),
          picture.width,
          picture.height,
        ),
      );
      return printLook(small, findPrint(small)!.corners);
    }

    final first = lookOf(scene(shapes['lying']!));
    final moved = lookOf(
      scene([for (final p in shapes['lying']!) img.Point(p.x + 9, p.y - 14)]),
    );
    final other = scene(shapes['lying']!);
    img.fillCircle(
      other,
      x: 600,
      y: 600,
      radius: 130,
      color: img.ColorRgba8(20, 20, 20, 255),
    );
    expect(likeness(first, moved), greaterThan(.95));
    expect(likeness(first, lookOf(other)), lessThan(.9));
  });

  group('files', () {
    late Directory folder;
    setUp(() async => folder = await Directory.systemTemp.createTemp('foto'));
    tearDown(() => folder.delete(recursive: true));

    img.Image read(String path) => img.decodeJpg(File(path).readAsBytesSync())!;

    test('cuts out a photo and brings it to 10 by 15', () async {
      final photo = File('${folder.path}/masa.jpg');
      final corners = shapes['lying']!;
      await photo.writeAsBytes(img.encodeJpg(scene(corners), quality: 95));
      final cut = await findPrintFile(photo.path);
      addTearDown(() => File(cut.path).delete());
      expect(cut.sure, isTrue);
      expect(await photo.exists(), isFalse);
      // The table stays in it, for corners that are put right later.
      expect([read(cut.path).width, read(cut.path).height], [900, 1200]);
      final uncut = '${folder.path}/kendi.jpg';
      await finishPrint(cut.path, (
        size: PrintSize.own,
        turns: 0,
        plain: true,
        year: null,
        corners: cut.corners,
      ), uncut);
      final original = read(uncut);
      expect(original.width / original.height, closeTo(1.49, .05));
      // Neither the table nor the white border is left on any side.
      for (final (u, v) in [(.5, .01), (.5, .99), (.01, .5), (.99, .5)]) {
        final pixel = original.getPixel(
          (u * original.width).floor(),
          (v * original.height).floor(),
        );
        expect(pixel.b, inInclusiveRange(50, 75), reason: '$u $v');
      }

      final out = '${folder.path}/hazir.jpg';
      await finishPrint(cut.path, (
        size: PrintSize.small,
        turns: 1,
        plain: false,
        year: 1985,
        corners: cut.corners,
      ), out);
      final finished = read(out);
      expect([finished.width, finished.height], [1800, 2700]);
      // Turned clockwise, the red left part is at the top.
      final top = finished.getPixel(900, 500);
      final low = finished.getPixel(900, 1900);
      expect(top.r, greaterThan(top.g));
      expect(low.g, greaterThan(low.r));
      expect(
        '${finished.exif.exifIfd['DateTimeOriginal']}',
        startsWith('1985:07'),
      );
      expect(finished.exif.imageIfd['XResolution']!.toDouble(), 457);
    });

    test('keeps the whole picture when no photo is seen', () async {
      final photo = File('${folder.path}/bos.jpg');
      await photo.writeAsBytes(
        img.encodeJpg(
          img.Image(width: 300, height: 400)..clear(img.ColorRgb8(90, 70, 50)),
        ),
      );
      final cut = await findPrintFile(photo.path);
      addTearDown(() => File(cut.path).delete());
      expect(cut.sure, isFalse);
      expect(cut.corners, wholePicture);
      expect([read(cut.path).width, read(cut.path).height], [300, 400]);
    });
  });

  test('leaves no white around a photo, whatever its proportions', () {
    // A square one keeps everybody in it.
    final square = placeOnPaper(1000, 1000, PrintSize.small);
    expect((square.width, square.height), (1800, 1800));
    expect((square.wide, square.high), (1800, 1800));
    // Usual proportions are brought to the common size.
    for (final (width, height) in [
      (1300, 900),
      (900, 1300),
      (1800, 1300),
      (1200, 900),
      (1520, 1000),
    ]) {
      final place = placeOnPaper(width, height, PrintSize.small);
      expect((
        place.width,
        place.height,
      ), width > height ? (2700, 1800) : (1800, 2700));
      expect(place.wide, greaterThanOrEqualTo(place.width));
      expect(place.high, greaterThanOrEqualTo(place.height));
      expect(place.wide / place.high, closeTo(width / height, .002));
    }
    final own = placeOnPaper(700, 900, PrintSize.own);
    expect((own.width, own.height), (700, 900));
  });

  group('table left inside', () {
    const width = 700, height = 1000, margin = 53;
    final corners = [
      img.Point(0, 0),
      img.Point(width, 0),
      img.Point(0, height),
      img.Point(width, height),
    ];
    // Grain runs along the lower edge, the darkest line where it was cut.
    List<img.Point> cut(int strip) {
      final random = math.Random(5);
      final grain = [
        for (var y = 0; y < height + 2 * margin; y++)
          14 * math.sin(y / 2.3) + 9 * math.sin(y / 5.1 + 1),
      ];
      grain.fillRange(margin + height - 2, margin + height + 2, -50);
      final photo = img.Image(
        width: width + 2 * margin,
        height: height + 2 * margin,
        numChannels: 4,
      );
      for (final p in photo) {
        final x = p.x - margin, y = p.y - margin;
        final noise = random.nextInt(9);
        x >= 0 && y >= 0 && x < width && y < height - strip
            ? p.setRgba(205 + noise, 198 + noise, 190 + noise, 255)
            : p.setRgba(
                165 + grain[p.y] + noise,
                148 + grain[p.y] + noise,
                122 + grain[p.y] + noise,
                255,
              );
      }
      return withoutTable(photo.toUint8List(), width, height, margin, corners);
    }

    test('is cut off', () {
      for (final strip in [18, 40, 80]) {
        final [a, _, c, d] = cut(strip);
        expect(a.y, closeTo(0, .01));
        for (final corner in [c, d]) {
          expect(height - corner.y, closeTo(strip + 2, 8), reason: '$strip');
        }
      }
    });

    test('is not made up', () => expect(cut(0), same(corners)));
  });

  group('white border', () {
    const width = 1000, height = 700;
    final corners = [
      img.Point(0, 0),
      img.Point(width, 0),
      img.Point(0, height),
      img.Point(width, height),
    ];
    // Paper around the area, and a sky as light as it in the upper left part.
    List<img.Point> cut(int border, {bool sky = false, bool wall = false}) {
      final random = math.Random(2);
      final photo = img.Image(width: width, height: height, numChannels: 4);
      for (final p in photo) {
        final inside =
            p.x >= border &&
            p.y >= border &&
            p.x < width - border &&
            p.y < height - border;
        final light =
            !inside || (sky && p.y < 250 && p.x < 650) || (wall && p.y < 60);
        final noise = random.nextInt(7);
        light
            ? p.setRgba(214 + noise, 208 + noise, 192 + noise, 255)
            : p.setRgba(90 + noise + p.x ~/ 20, 80 + noise, 60 + noise, 255);
      }
      return withoutBorder(photo.toUint8List(), width, height, corners);
    }

    test('is cut off, also beside a light sky', () {
      for (final sky in [false, true]) {
        final [a, _, _, d] = cut(40, sky: sky);
        for (final off in [a.x - 40, a.y - 40, 960 - d.x, 660 - d.y]) {
          expect(off, inInclusiveRange(0, 7), reason: 'sky: $sky');
        }
      }
    });

    test('is not made up', () {
      expect(cut(0), same(corners));
      expect(cut(0, wall: true), same(corners));
      expect(cut(0, sky: true), same(corners));
    });
  });

  group('colours', () {
    RawPicture painted((num, num, num) Function(double x, double y) colour) {
      const size = 200;
      final rgba = Uint8List(size * size * 4);
      for (var i = 0; i < size * size; i++) {
        final (r, g, b) = colour(i % size / size, (i ~/ size) / size);
        rgba.setAll(i * 4, [r.round(), g.round(), b.round(), 255]);
      }
      return (width: size, height: size, rgba: rgba);
    }

    List<int> at(Uint8List rgba, double x, double y) {
      final i = ((y * 200).floor() * 200 + (x * 200).floor()) * 4;
      return rgba.sublist(i, i + 3);
    }

    (num, num, num) garden(double x, double y) => y < .5
        ? (90 + 130 * x, 120 + 110 * x, 160 + 80 * x)
        : (20 + 180 * x, 30 + 150 * x, 10 + 60 * x);

    test('brings back what has faded to pink', () {
      final faded = painted((x, y) {
        final (r, g, b) = garden(x, y);
        return (r * .72 + 75, g * .6 + 58, b * .55 + 62);
      });
      final real = painted(garden);
      double off(Uint8List rgba) {
        var sum = 0.0;
        for (var i = 0; i < rgba.length; i++) {
          sum += (rgba[i] - real.rgba[i]).abs();
        }
        return sum / rgba.length;
      }

      final renewed = PrintColours.of(faded).on(faded.rgba);
      expect(off(renewed), lessThan(off(faded.rgba) * .5));
    });

    test('stay in a pale photo with a small colourful thing', () {
      // A grey room with a wooden floor and something orange, as in a dull
      // print; such a photo was once taken for a grey one.
      final room = painted((x, y) {
        if (x > .5 && x < .58 && y > .45 && y < .6) return (135, 88, 70);
        final light = 70 + 90 * x;
        return y > .7 && y < .8
            ? (light + 8, light, light - 14)
            : (light, light, light + 3);
      });
      final renewed = PrintColours.of(room).on(room.rgba);
      final [r, _, b] = at(renewed, .54, .5);
      expect(r - b, greaterThan(65));
    });

    test('of the light in the room do not stay in a grey photo', () {
      // A window on the left, a lamp on the right.
      final old = painted((x, y) {
        final light = 60 + 75 * (1 + math.sin(x * 9) * math.cos(y * 7));
        return (light * (.9 + .2 * x), light, light * (1.1 - .2 * x));
      });
      final colours = PrintColours.of(old);
      expect(colours.tint, lessThan(.5));
    });

    test('makes a yellowed black and white photo grey', () {
      final old = painted((x, y) => (60 + 150 * x, 55 + 145 * x, 45 + 130 * x));
      final renewed = PrintColours.of(old).on(old.rgba);
      final [r, g, b] = at(renewed, .5, .5);
      expect([r - g, g - b], everyElement(inInclusiveRange(-2, 2)));
      expect(at(renewed, .9, .5)[0], greaterThan(215));
      expect(at(renewed, .1, .5)[0], lessThan(50));

      // Sepia stays a little brown, faded pink does not stay.
      final sepia = painted(
        (x, y) => (80 + 150 * x, 60 + 135 * x, 35 + 110 * x),
      );
      final brown = at(PrintColours.of(sepia).on(sepia.rgba), .5, .5);
      expect(brown[0] - brown[2], inInclusiveRange(8, 50));
      final pink = painted(
        (x, y) => (95 + 140 * x, 60 + 110 * x, 60 + 110 * x),
      );
      final grey = at(PrintColours.of(pink).on(pink.rgba), .5, .5);
      expect(grey[0] - grey[2], inInclusiveRange(-2, 2));
    });
  });
}
