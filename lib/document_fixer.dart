import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'card_fixer.dart';
import 'page_fixer.dart';
import 'page_image.dart';
import 'phone_images.dart';

/// The corrected pages and a PDF made from them.
typedef FixedPages = ({List<Uint8List> pages, Uint8List pdf});

/// Corrects the pages in the background, so that the screen stays responsive.
/// Returns null when no page needs correcting.
Future<FixedPages?> fixPages(List<String> paths) async {
  final fixed = List<Uint8List?>.filled(paths.length, null);
  var next = 0;
  Future<void> work() async {
    while (next < paths.length) {
      final index = next++;
      fixed[index] = await _fixPage(paths[index]);
    }
  }

  // Two at a time at most; more would need too much memory at once.
  await Future.wait([work(), if (await hasMuchMemory()) work()]);
  if (fixed.every((page) => page == null)) return null;
  return Isolate.run(() async {
    final pages = [
      for (final (index, page) in fixed.indexed)
        page ?? await File(paths[index]).readAsBytes(),
    ];
    return (pages: pages, pdf: await _pdfOf(pages));
  });
}

/// Android reads and writes the picture, which is much quicker. Where it cannot,
/// all of the work is done here.
Future<Uint8List?> _fixPage(String path) async {
  try {
    final scan = await decodeOnPhone(path);
    final fixed = await _cleaned(scan);
    // Android keeps less of the colours than this app does at the same number.
    return fixed == null ? null : await encodeOnPhone(fixed, 94);
  } catch (error) {
    debugPrint('Fixing with Android failed: $error');
  }
  try {
    return await Isolate.run(
      () async => fixPage(await File(path).readAsBytes()),
    );
  } catch (error) {
    // This page stays as it was scanned; the others are still corrected.
    debugPrint('Fixing a page failed: $error');
    return null;
  }
}

Future<RawPicture?> _cleaned(RawPicture scan) => Isolate.run(() {
  final page = cleanPage(
    PageImage.fromRgba(scan.width, scan.height, scan.rgba),
  );
  if (page == null) return null;
  return (width: page.width, height: page.height, rgba: page.toRgba());
});

/// A PDF of pages that did not come with one.
Future<Uint8List> pdfFromPages(List<String> paths) => Isolate.run(
  () async =>
      _pdfOf([for (final path in paths) await File(path).readAsBytes()]),
);

Future<Uint8List> _pdfOf(List<Uint8List> pages) {
  final pdf = pw.Document();
  for (final page in pages) {
    final image = pw.MemoryImage(page);
    pdf.addPage(
      pw.Page(
        // The same scale as the scanner's own PDF: 144 pixels per inch.
        pageFormat: PdfPageFormat(image.width! / 2, image.height! / 2),
        build: (_) => pw.Image(image, fit: pw.BoxFit.fill),
      ),
    );
  }
  return pdf.save();
}

/// Puts the sides of a card close together on one A4 page, at the size they
/// have in reality, so that a print looks like a photocopy. The colours stay
/// as they were scanned.
Future<FixedPages> layOutCard(List<String> paths) async {
  // Reading and writing pictures takes longest, so Android does it if it can.
  List<RawPicture>? scans;
  try {
    scans = await Future.wait(paths.map(decodeOnPhone));
  } catch (error) {
    debugPrint('Slow way for reading the card: $error');
  }
  final cards = scans;
  final sides = await Isolate.run(() => _layOut(paths, cards));
  ({List<Uint8List> sides, Uint8List page}) written;
  try {
    written = await composeOnPhone(
      width: _dots(_pageWidth),
      height: _dots(_pageHeight),
      sides: [for (final side in sides) side.picture],
      prints: [
        for (final side in sides)
          (
            picture: side.print,
            left: _dots(side.place.left),
            top: _dots(side.place.top),
          ),
      ],
    );
  } catch (error) {
    debugPrint('Slow way for writing the card: $error');
    written = await Isolate.run(() => _compose(sides));
  }
  final places = [for (final side in sides) side.place];
  final pdf = await Isolate.run(() => _cardPdf(written.sides, places));
  return (pages: [written.page], pdf: pdf);
}

// An A4 page in millimetres. As dense as fits in 4096 pixels, the most that a
// phone can show at once. The PDF holds the sides themselves, which are denser.
const _pageWidth = 210.0, _pageHeight = 297.0, _dotsPerMm = 350 / 25.4;
int _dots(double mm) => (mm * _dotsPerMm).round();

/// Where a side goes on the page, in millimetres.
typedef _Place = ({
  double left,
  double top,
  double width,
  double height,
  double radius,
});

/// A finished side, and a copy of it in the size of the page image.
typedef _Side = ({_Place place, RawPicture picture, RawPicture print});

Future<List<_Side>> _layOut(List<String> paths, List<RawPicture>? scans) async {
  const gap = 10.0;
  // The sides are worked on at the same time, each on its own processor core.
  final read = await Future.wait([
    for (final (i, path) in paths.indexed) _readSide(path, scans?[i]),
  ]);
  final images = [for (final side in read) side.image];
  matchTables(
    images,
    [for (final side in read) side.table],
    [for (final side in read) side.balanced],
  );
  matchBrightness(images);
  livenColors(images);
  final sizes = [
    for (final image in images) cardSize(image.width, image.height),
  ];
  final together =
      sizes.fold(0.0, (sum, size) => sum + size.height) +
      gap * (sizes.length - 1);
  // A little above the middle, where a photocopy usually has them.
  var top = (_pageHeight - together) * .4;
  final places = <_Place>[];
  for (final (i, size) in sizes.indexed) {
    places.add((
      left: (_pageWidth - size.width) / 2,
      top: top,
      width: size.width,
      height: size.height,
      radius: looksLikeCard(images[i].width, images[i].height)
          ? _cornerRadius
          : 0,
    ));
    top += size.height + gap;
  }
  return Future.wait([
    for (final (i, image) in images.indexed) _finishSide(image, places[i]),
  ]);
}

Future<({img.Image image, List<int>? table, List<double>? balanced})> _readSide(
  String path,
  RawPicture? raw,
) => Isolate.run(() async {
  final file = await File(path).readAsBytes();
  final scan = raw == null ? img.decodeJpg(file)! : _fromRaw(raw);
  // The app's own camera has cut the card out along its edges already.
  final isCut = scan.height == (scan.width / cardRatio).round();
  final side = isCut ? scan : straightenCard(scan) ?? scan;
  evenLight(side);
  final balanced = balanceColors(side);
  return (image: side, table: tableIn(file), balanced: balanced);
});

Future<_Side> _finishSide(img.Image side, _Place place) => Isolate.run(() {
  sharpenCard(side);
  final target = _dots(place.width);
  final print = img.copyResize(
    side,
    width: target,
    height: _dots(place.height),
    interpolation: side.width > target
        ? img.Interpolation.average
        : img.Interpolation.cubic,
  );
  if (place.radius > 0) _whitenCorners(print, _dots(place.radius));
  return (place: place, picture: _toRaw(side), print: _toRaw(print));
});

/// What Android does in [composeOnPhone].
({List<Uint8List> sides, Uint8List page}) _compose(List<_Side> sides) {
  final page = img.Image(width: _dots(_pageWidth), height: _dots(_pageHeight))
    ..clear(img.ColorRgb8(255, 255, 255));
  for (final side in sides) {
    final left = _dots(side.place.left), top = _dots(side.place.top);
    _paste(page, _fromRaw(side.print), left, top);
  }
  return (
    sides: [
      for (final side in sides)
        img.encodeJpg(_fromRaw(side.picture), quality: 95),
    ],
    page: img.encodeJpg(page, quality: 92),
  );
}

Future<Uint8List> _cardPdf(List<Uint8List> sides, List<_Place> places) {
  const mm = PdfPageFormat.mm;
  final pdf = pw.Document()
    ..addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Stack(
          children: [
            for (final (i, side) in sides.indexed)
              pw.Positioned(
                left: places[i].left * mm,
                top: places[i].top * mm,
                child: pw.ClipRRect(
                  horizontalRadius: places[i].radius * mm,
                  verticalRadius: places[i].radius * mm,
                  child: pw.Image(
                    pw.MemoryImage(side),
                    width: places[i].width * mm,
                    height: places[i].height * mm,
                    fit: pw.BoxFit.fill,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  return pdf.save();
}

img.Image _fromRaw(RawPicture raw) {
  final from = raw.rgba;
  final to = Uint8List(raw.width * raw.height * 3);
  for (var i = 0, j = 0; j < to.length; i += 4, j += 3) {
    to[j] = from[i];
    to[j + 1] = from[i + 1];
    to[j + 2] = from[i + 2];
  }
  return img.Image.fromBytes(
    width: raw.width,
    height: raw.height,
    bytes: to.buffer,
    numChannels: 3,
  );
}

RawPicture _toRaw(img.Image image) {
  final from = image.getBytes(order: img.ChannelOrder.rgb);
  final to = Uint8List(image.width * image.height * 4);
  for (var i = 0, j = 0; j < from.length; i += 4, j += 3) {
    to[i] = from[j];
    to[i + 1] = from[j + 1];
    to[i + 2] = from[j + 2];
    to[i + 3] = 255;
  }
  return (width: image.width, height: image.height, rgba: to);
}

/// Copies [image] onto [page] row by row, much faster than blending it in.
void _paste(img.Image page, img.Image image, int left, int top) {
  final to = page.getBytes(order: img.ChannelOrder.rgb);
  final from = image.getBytes(order: img.ChannelOrder.rgb);
  final row = image.width * 3;
  for (var y = 0; y < image.height; y++) {
    final start = ((top + y) * page.width + left) * 3;
    to.setRange(start, start + row, from, y * row);
  }
}

/// Cards have round corners of 3.18 mm, and the table shows behind them.
const _cornerRadius = 3.18;

void _whitenCorners(img.Image card, int radius) {
  for (var y = 0; y < radius; y++) {
    for (var x = 0; x < radius; x++) {
      final dx = radius - x, dy = radius - y;
      if (dx * dx + dy * dy <= radius * radius) continue;
      for (final cx in [x, card.width - 1 - x]) {
        for (final cy in [y, card.height - 1 - y]) {
          card.setPixelRgb(cx, cy, 255, 255, 255);
        }
      }
    }
  }
}

/// The real size in millimetres of a card scanned at these proportions.
///
/// Identity cards, driving licences and bank cards are 85.6 mm wide. Something
/// squarer is taken for a passport page, which is 125 mm wide.
({double width, double height}) cardSize(int width, int height) {
  final ratio = math.max(width, height) / math.min(width, height);
  final long = ratio >= 1.5 ? 85.6 : 125.0;
  final short = long / ratio;
  return width >= height
      ? (width: long, height: short)
      : (width: short, height: long);
}
