import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import 'card_fixer.dart';
import 'phone_images.dart';
import 'print_border.dart';
import 'print_colour.dart';
import 'print_finder.dart';
import 'print_strip.dart';

/// How much of a photo may be cut off, both sides together, to bring it to the
/// proportions of the others.
const _mostCropped = .12;

/// The size that all photos of an album get. In their [own] one nothing is cut
/// off. In the others, a photo of slightly other
/// proportions loses a strip at two sides, one of very different proportions
/// keeps them. There is never any white around it.
enum PrintSize {
  own('kendi', 'Kendi oranı', long: 0, short: 0, centimetres: 0),
  small('10x15', '10×15 cm', long: 2700, short: 1800, centimetres: 15),
  large('13x18', '13×18 cm', long: 2880, short: 2080, centimetres: 18);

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

  /// Where the photo lies in the original, in parts of its width and height:
  /// x and y of the upper left, upper right, lower left and lower right
  /// corner. The photo fills the original without them.
  List<double>? corners,
});

/// Finds the one printed photo in the picture of a table. The answer has the
/// picture, upright, the corners of the photo in it as in [PrintWish], and
/// whether they can be relied on.
typedef FindPrintFunction =
    Future<({String path, List<double> corners, bool sure})> Function(
      String shot,
    );

/// The corners of a whole picture.
const wholePicture = [0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 1.0, 1.0];

/// Writes the photo at [original] to [out] as the album shows it.
typedef FinishPrintFunction = Future<void> Function(
  String original,
  PrintWish wish,
  String out,
);

/// More does not show in a photo that is held at arm's length, and hundreds of
/// photos have to fit on the phone.
const _longest = 3300;

/// Height of the picture in which the photo is looked for.
const _smallHeight = 400;

Future<({String path, List<double> corners, bool sure})> findPrintFile(
  String path,
) async {
  final out = p.join(
    Directory.systemTemp.path,
    'foto_${DateTime.now().microsecondsSinceEpoch}.jpg',
  );
  ({List<double> corners, bool sure}) found;
  try {
    final photo = await PhonePhoto.open(
      path,
      smallHeight: _smallHeight,
      colour: true,
    );
    try {
      found = await _findPrint(
        width: photo.width,
        height: photo.height,
        small: SmallPicture.fromRgba(
          photo.colours!,
          photo.small.width,
          photo.small.height,
        ),
        flat: photo.flat,
      );
      // The table stays in it, so that the corners can be changed later.
      await photo.save(out, 88);
    } finally {
      await photo.close();
    }
  } catch (error) {
    debugPrint('Slow way for the photo: $error');
    found = await _findSlowly(path, out);
  }
  await File(path).delete();
  return (path: out, corners: found.corners, sure: found.sure);
}

Future<({List<double> corners, bool sure})> _findSlowly(
  String path,
  String out,
) async {
  final photo = await _decodeSlowly(path);
  final small = await Isolate.run(() {
    return img.copyResize(
      _asImage(photo),
      width: (photo.width / photo.height * _smallHeight).round(),
      height: _smallHeight,
      interpolation: img.Interpolation.average,
    );
  });
  final found = await _findPrint(
    width: photo.width,
    height: photo.height,
    small: SmallPicture.fromRgba(
      small.toUint8List(),
      small.width,
      small.height,
    ),
    flat: (corners, width, height) async =>
        (await cutOutRaw(photo, corners, width, height)).rgba,
  );
  await File(out).writeAsBytes(await _encodeSlowly(photo));
  return found;
}

/// Looks once more whether there is still table inside of the [lines].
Future<List<img.Point>> _withoutTable(
  List<img.Point> lines,
  int width,
  int height,
  Future<Uint8List> Function(List<img.Point>, int, int) flat,
) async {
  Future<({PrintArea area, double ratio, Uint8List seen})> around(
    List<img.Point> corners,
  ) async {
    final ratio = trueRatio(corners, width, height);
    final area = printSurroundings(corners, ratio);
    final seen = await flat(area.corners, area.width, area.height);
    return (area: area, ratio: ratio, seen: seen);
  }

  final (:area, ratio: _, :seen) = await around(lines);
  final (wide, high) = (area.width, area.height);
  final cut = await Isolate.run(
    () => withoutTable(
      seen,
      wide - 2 * printMargin,
      high - 2 * printMargin,
      printMargin,
      lines,
    ),
  );
  var same = true;
  for (var i = 0; i < 4; i++) {
    if (cut[i].x != lines[i].x || cut[i].y != lines[i].y) same = false;
  }
  if (same) return lines;
  final again = await around(cut);
  final (pixels, ratio) = (again.seen, again.ratio);
  // Not far, or the same line in the wood would be found again.
  return Isolate.run(() => exactPrint(pixels, cut, ratio, reach: 14));
}

Future<({List<double> corners, bool sure})> _findPrint({
  required int width,
  required int height,
  required SmallPicture small,
  required Future<Uint8List> Function(List<img.Point>, int, int) flat,
}) async {
  final found = await Isolate.run(() => findPrint(small));
  if (found == null) return (corners: wholePicture, sure: false);
  final scale = height / small.height;
  final (:topLeft, :topRight, :bottomLeft, :bottomRight) = found.corners;
  final rough = [
    for (final corner in [topLeft, topRight, bottomLeft, bottomRight])
      img.Point((corner.x + .5) * scale - .5, (corner.y + .5) * scale - .5),
  ];
  final ratio = trueRatio(rough, width, height);
  final around = printSurroundings(rough, ratio);
  final seen = await flat(around.corners, around.width, around.height);
  final lines = await Isolate.run(() => exactPrint(seen, rough, ratio));
  final edges = await _withoutTable(lines, width, height, flat);
  // Only the photo is wanted, not the white paper around it.
  final view = borderView(trueRatio(edges, width, height));
  final paper = await flat(edges, view.width, view.height);
  final corners = await Isolate.run(
    () => withoutBorder(paper, view.width, view.height, edges),
  );
  return (
    corners: [
      for (final corner in corners) ...[
        (corner.x / (width - 1)).clamp(0.0, 1.0),
        (corner.y / (height - 1)).clamp(0.0, 1.0),
      ],
    ],
    sure: found.sure,
  );
}

typedef PaperPlace = ({
  int width,
  int height,
  int left,
  int top,
  int wide,
  int high,
});

/// Where a photo of [width] by [height] goes on paper of the wished size.
PaperPlace placeOnPaper(int width, int height, PrintSize size) {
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
  final least = math.min(paperWidth / width, paperHeight / height);
  final full = math.max(paperWidth / width, paperHeight / height);
  // Losing a strip is fine, but not the people at the edge of the photo.
  if (1 - least / full > _mostCropped) {
    final wide = (width * least).round(), high = (height * least).round();
    return (width: wide, height: high, left: 0, top: 0, wide: wide, high: high);
  }
  final wide = math.max(paperWidth, (width * full).round());
  final high = math.max(paperHeight, (height * full).round());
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
  final sized = await _cutToSize(original, wish);
  final place = sized.place;
  final page = await Isolate.run(() {
    final colours = wish.plain ? null : PrintColours.of(sized.photo);
    final rgba = colours?.on(sized.photo.rgba) ?? sized.photo.rgba;
    if (place.wide == place.width && place.high == place.height) return rgba;
    // Where the photo is larger than the paper, its middle counts.
    final page = Uint8List(place.width * place.height * 4);
    for (var y = 0; y < place.height; y++) {
      page.setRange(
        y * place.width * 4,
        (y + 1) * place.width * 4,
        rgba,
        ((y - place.top) * place.wide - place.left) * 4,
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

/// Cuts the photo out of its [original], turned and as large as it will be on
/// the paper.
Future<({RawPicture photo, PaperPlace place})> _cutToSize(
  String original,
  PrintWish wish,
) async {
  PhonePhoto? open;
  RawPicture? slow;
  try {
    open = await PhonePhoto.open(original, smallHeight: 16);
  } catch (error) {
    debugPrint('Slow way for the photo: $error');
    slow = await _decodeSlowly(original);
  }
  try {
    final width = open?.width ?? slow!.width;
    final height = open?.height ?? slow!.height;
    final parts = wish.corners ?? wholePicture;
    final corners = [
      for (var i = 0; i < 8; i += 2)
        img.Point(parts[i] * (width - 1), parts[i + 1] * (height - 1)),
    ];
    double side(int a, int b) => math.sqrt(
      math.pow(corners[a].x - corners[b].x, 2) +
          math.pow(corners[a].y - corners[b].y, 2),
    );
    // A whole picture was not taken at an angle.
    final ratio = parts.every((part) => part == 0 || part == 1)
        ? width / height
        : trueRatio(corners, width, height);
    final long = math.min(
      _longest.toDouble(),
      [side(0, 1), side(2, 3), side(0, 2), side(1, 3)].reduce(math.max) + 1,
    );
    final across = math.max(2, (ratio >= 1 ? long : long * ratio).round());
    final down = math.max(2, (ratio >= 1 ? long / ratio : long).round());
    final lying = wish.turns.isOdd;
    final place = placeOnPaper(
      lying ? down : across,
      lying ? across : down,
      wish.size,
    );

    // Only the part with the photo, exactly as it is.
    var left = 0, top = 0;
    if (open != null) {
      int within(double value, int size) => value.round().clamp(0, size - 1);
      final xs = [for (final corner in corners) corner.x.toDouble()]..sort();
      final ys = [for (final corner in corners) corner.y.toDouble()]..sort();
      left = within(xs.first - 3, width);
      top = within(ys.first - 3, height);
      slow = await open.part(
        left,
        top,
        within(xs.last + 3, width) - left + 1,
        within(ys.last + 3, height) - top + 1,
      );
    }
    // Clockwise by a quarter, the lower left corner comes to the upper left.
    final [a, b, c, d] = [
      for (final corner in corners) img.Point(corner.x - left, corner.y - top),
    ];
    img.Point corner(int i) => [a, b, d, c][(i - wish.turns) % 4];
    final photo = await cutOutRaw(
      slow!,
      [corner(0), corner(1), corner(3), corner(2)],
      place.wide,
      place.high,
    );
    return (photo: photo, place: place);
  } finally {
    await open?.close();
  }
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
