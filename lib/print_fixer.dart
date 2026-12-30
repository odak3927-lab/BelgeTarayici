import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import 'card_fixer.dart';
import 'phone_images.dart';
import 'print_colour.dart';
import 'print_finder.dart';

/// The size that all photos of an album get. A photo of other proportions is
/// not cropped; it gets white paper at two sides.
enum PrintSize {
  small('10x15', '10×15 cm', long: 2700, short: 1800, centimetres: 15),
  large('13x18', '13×18 cm', long: 2880, short: 2080, centimetres: 18),
  own('kendi', 'Kendi oranı', long: 0, short: 0, centimetres: 0);

  const PrintSize(
    this.id,
    this.label, {
    required this.long,
    required this.short,
    required this.centimetres,
  });

  static PrintSize byId(Object? id) =>
      values.firstWhere((size) => size.id == id, orElse: () => small);

  final String id;
  final String label;
  final int long, short;
  final int centimetres;
}

/// How a photo is made from its original.
typedef PrintWish = ({
  PrintSize size,

  /// Quarter turns clockwise.
  int turns,

  /// Without any change of its colours.
  bool plain,
  int? year,
});

/// Cuts one printed photo out of the picture of a table. The answer says
/// whether its edges were found; if not, the whole picture is kept.
typedef CutPrintFunction = Future<({String path, bool found})> Function(
  String photo,
);

/// Writes the photo at [original] to [out] as the album shows it.
typedef FinishPrintFunction = Future<void> Function(
  String original,
  PrintWish wish,
  String out,
);

/// More does not show in a photo that is held at arm's length, and the
/// originals of hundreds of photos have to fit on the phone.
const _longest = 3300;

Future<({String path, bool found})> cutPrintFile(String path) async {
  final out = p.join(
    Directory.systemTemp.path,
    'foto_${DateTime.now().microsecondsSinceEpoch}.jpg',
  );
  bool found;
  try {
    final photo = await PhonePhoto.open(path, smallHeight: 480, colour: true);
    try {
      final (picture, seen) = await _cutPrint(
        width: photo.width,
        height: photo.height,
        small: SmallPicture.fromRgba(
          photo.colours!,
          photo.small.width,
          photo.small.height,
        ),
        flat: photo.flat,
        part: photo.part,
      );
      found = seen;
      await writeOnPhone(picture, out);
    } finally {
      await photo.close();
    }
  } catch (error) {
    debugPrint('Slow way for the photo: $error');
    found = await _cutSlowly(path, out);
  }
  await File(path).delete();
  return (path: out, found: found);
}

Future<bool> _cutSlowly(String path, String out) async {
  final photo = await _decodeSlowly(path);
  final small = await Isolate.run(() {
    final whole = _asImage(photo);
    return img.copyResize(
      whole,
      width: (photo.width / photo.height * 480).round(),
      height: 480,
      interpolation: img.Interpolation.average,
    );
  });
  final (picture, found) = await _cutPrint(
    width: photo.width,
    height: photo.height,
    small: SmallPicture.fromRgba(
      small.toUint8List(),
      small.width,
      small.height,
    ),
    flat: (corners, width, height) async =>
        (await cutOutRaw(photo, corners, width, height)).rgba,
    part: (left, top, width, height) async {
      final rgba = Uint8List(width * height * 4);
      for (var y = 0; y < height; y++) {
        rgba.setRange(
          y * width * 4,
          (y + 1) * width * 4,
          photo.rgba,
          ((top + y) * photo.width + left) * 4,
        );
      }
      return (width: width, height: height, rgba: rgba);
    },
  );
  await File(out).writeAsBytes(await _encodeSlowly(picture));
  return found;
}

Future<(RawPicture, bool)> _cutPrint({
  required int width,
  required int height,
  required SmallPicture small,
  required Future<Uint8List> Function(List<img.Point>, int, int) flat,
  required Future<RawPicture> Function(int, int, int, int) part,
}) async {
  final rough = await Isolate.run(() => findPrint(small));
  var corners = <img.Point>[
    img.Point(0, 0),
    img.Point(width - 1, 0),
    img.Point(0, height - 1),
    img.Point(width - 1, height - 1),
  ];
  var ratio = width / height;
  if (rough != null) {
    final scale = height / small.height;
    corners = [
      for (final corner in [
        rough.topLeft,
        rough.topRight,
        rough.bottomLeft,
        rough.bottomRight,
      ])
        img.Point((corner.x + .5) * scale - .5, (corner.y + .5) * scale - .5),
    ];
    final about = corners;
    ratio = trueRatio(about, width, height);
    final around = printSurroundings(about, ratio);
    final seen = await flat(around.corners, around.width, around.height);
    final guess = ratio;
    corners = await Isolate.run(() => exactPrint(seen, about, guess));
    ratio = trueRatio(corners, width, height);
  }

  // Only the part with the photo, exactly as it is.
  int within(double value, int size) => value.round().clamp(0, size - 1);
  final across = [for (final corner in corners) corner.x.toDouble()]..sort();
  final down = [for (final corner in corners) corner.y.toDouble()]..sort();
  final left = within(across.first - 3, width);
  final top = within(down.first - 3, height);
  final piece = await part(
    left,
    top,
    within(across.last + 3, width) - left + 1,
    within(down.last + 3, height) - top + 1,
  );
  double side(int a, int b) => math.sqrt(
    math.pow(corners[a].x - corners[b].x, 2) +
        math.pow(corners[a].y - corners[b].y, 2),
  );
  final long = math.min(
    _longest.toDouble(),
    [side(0, 1), side(2, 3), side(0, 2), side(1, 3)].reduce(math.max) + 1,
  );
  final picture = await cutOutRaw(
    piece,
    [for (final corner in corners) img.Point(corner.x - left, corner.y - top)],
    math.max(2, (ratio >= 1 ? long : long * ratio).round()),
    math.max(2, (ratio >= 1 ? long / ratio : long).round()),
  );
  return (picture, rough != null);
}

/// Where a photo of [width] by [height] goes on paper of the wished size.
({int width, int height, int left, int top, int wide, int high}) placeOnPaper(
  int width,
  int height,
  PrintSize size,
) {
  if (size == PrintSize.own) {
    return (
      width: width,
      height: height,
      left: 0,
      top: 0,
      wide: width,
      high: height,
    );
  }
  final lying = width > height;
  final paperWidth = lying ? size.long : size.short;
  final paperHeight = lying ? size.short : size.long;
  var scale = math.min(paperWidth / width, paperHeight / height);
  final full = math.max(paperWidth / width, paperHeight / height);
  // A hair's breadth of white paper would look like a mistake.
  if (full / scale < 1.025) scale = full;
  final wide = (width * scale).round(), high = (height * scale).round();
  return (
    width: paperWidth,
    height: paperHeight,
    left: (paperWidth - wide) ~/ 2,
    top: (paperHeight - high) ~/ 2,
    wide: wide,
    high: high,
  );
}

Future<void> finishPrint(String original, PrintWish wish, String out) async {
  RawPicture photo;
  try {
    photo = await decodeOnPhone(original);
  } catch (error) {
    debugPrint('Slow way for the photo: $error');
    photo = await _decodeSlowly(original);
  }
  final (:width, :height, rgba: _) = photo;
  final lying = wish.turns.isOdd;
  final place = placeOnPaper(
    lying ? height : width,
    lying ? width : height,
    wish.size,
  );
  final right = width - 1, bottom = height - 1;
  final around = [
    img.Point(0, 0),
    img.Point(right, 0),
    img.Point(right, bottom),
    img.Point(0, bottom),
  ];
  // Clockwise by a quarter, the lower left corner comes to the upper left.
  img.Point corner(int i) => around[(i - wish.turns) % 4];
  final sized = await cutOutRaw(
    photo,
    [corner(0), corner(1), corner(3), corner(2)],
    place.wide,
    place.high,
  );
  final page = await Isolate.run(() {
    final colours = wish.plain ? null : PrintColours.of(photo);
    final rgba = colours?.on(sized.rgba) ?? sized.rgba;
    if (place.wide == place.width && place.high == place.height) return rgba;
    final page = Uint8List(place.width * place.height * 4)
      ..fillRange(0, place.width * place.height * 4, 255);
    // Where the photo is a little larger than the paper, its middle counts.
    final skipX = math.max(0, -place.left), skipY = math.max(0, -place.top);
    final left = math.max(0, place.left), top = math.max(0, place.top);
    final wide = math.min(place.width, place.wide);
    final high = math.min(place.height, place.high);
    for (var y = 0; y < high; y++) {
      final to = ((top + y) * place.width + left) * 4;
      page.setRange(
        to,
        to + wide * 4,
        rgba,
        ((skipY + y) * place.wide + skipX) * 4,
      );
    }
    return page;
  });
  final picture = (width: place.width, height: place.height, rgba: page);
  Uint8List jpeg;
  try {
    jpeg = await encodeOnPhone(picture, 94);
  } catch (_) {
    jpeg = await _encodeSlowly(picture);
  }
  final file = File('$out.tmp');
  await file.writeAsBytes(withPrintNotes(jpeg, wish), flush: true);
  await file.rename(out);
}

/// Adds how large the photo is on paper, and the year it was taken, by which
/// the gallery sorts.
Uint8List withPrintNotes(Uint8List jpeg, PrintWish wish) {
  final exif = img.ExifData();
  if (wish.size != PrintSize.own) {
    final dots = (wish.size.long / wish.size.centimetres * 2.54).round();
    exif.imageIfd
      ..['XResolution'] = img.IfdValueRational(dots, 1)
      ..['YResolution'] = img.IfdValueRational(dots, 1)
      ..['ResolutionUnit'] = img.IfdValueShort(2);
  }
  if (wish.year case final year?) {
    exif.exifIfd['DateTimeOriginal'] = img.IfdValueAscii(
      '${year.toString().padLeft(4, '0')}:07:01 12:00:00',
    );
  }
  if (exif.isEmpty) return jpeg;
  return img.injectJpgExif(jpeg, exif) ?? jpeg;
}

img.Image _asImage(RawPicture picture) => img.Image.fromBytes(
  width: picture.width,
  height: picture.height,
  bytes: picture.rgba.buffer,
  bytesOffset: picture.rgba.offsetInBytes,
  numChannels: 4,
);

Future<RawPicture> _decodeSlowly(String path) => Isolate.run(() async {
  final decoded = img.decodeImage(await File(path).readAsBytes());
  if (decoded == null) throw FormatException('Unknown picture', path);
  final photo = img
      .bakeOrientation(decoded)
      .convert(format: img.Format.uint8, numChannels: 4, alpha: 255);
  return (width: photo.width, height: photo.height, rgba: photo.toUint8List());
});

Future<Uint8List> _encodeSlowly(RawPicture picture) =>
    Isolate.run(() => img.encodeJpg(_asImage(picture), quality: 94));
