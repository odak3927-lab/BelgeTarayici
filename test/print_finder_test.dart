import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:belge_tarayici/card_finder.dart';
import 'package:belge_tarayici/card_fixer.dart';
import 'package:belge_tarayici/print_colour.dart';
import 'package:belge_tarayici/print_finder.dart';
import 'package:belge_tarayici/print_fixer.dart';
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
            found.topLeft,
            found.topRight,
            found.bottomLeft,
            found.bottomRight,
          ])
            img.Point(p.x * 2.5, p.y * 2.5),
        ], corners),
        lessThan(14),
      );
    });
  }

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
      return printLook(small, findPrint(small)!);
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
      final cut = await cutPrintFile(photo.path);
      addTearDown(() => File(cut.path).delete());
      expect(cut.found, isTrue);
      expect(await photo.exists(), isFalse);
      final original = read(cut.path);
      expect(original.width / original.height, closeTo(1.46, .05));
      // The white border is still there on all sides, and no table.
      for (final (u, v) in [(.5, .01), (.5, .99), (.01, .5), (.99, .5)]) {
        final pixel = original.getPixel(
          (u * original.width).floor(),
          (v * original.height).floor(),
        );
        expect(pixel.b, greaterThan(150), reason: '$u $v');
      }

      final out = '${folder.path}/hazir.jpg';
      await finishPrint(cut.path, (
        size: PrintSize.small,
        turns: 1,
        plain: false,
        year: 1985,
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
      final cut = await cutPrintFile(photo.path);
      addTearDown(() => File(cut.path).delete());
      expect(cut.found, isFalse);
      expect([read(cut.path).width, read(cut.path).height], [300, 400]);
    });
  });

  test('never crops a photo of other proportions', () {
    final square = placeOnPaper(1000, 1000, PrintSize.small);
    expect((square.width, square.height), (1800, 2700));
    expect((square.wide, square.high, square.top), (1800, 1800, 450));
    // But a sliver of white would look wrong.
    final nearly = placeOnPaper(1480, 1000, PrintSize.small);
    expect(nearly.wide, greaterThanOrEqualTo(2700));
    expect(nearly.high, greaterThanOrEqualTo(1800));
    final own = placeOnPaper(700, 900, PrintSize.own);
    expect((own.width, own.height), (700, 900));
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
