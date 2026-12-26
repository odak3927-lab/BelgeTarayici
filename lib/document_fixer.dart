import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'card_fixer.dart';
import 'page_fixer.dart';

/// The corrected pages and a PDF made from them.
typedef FixedPages = ({List<Uint8List> pages, Uint8List pdf});

/// Corrects the pages in the background, so that the screen stays responsive.
/// Returns null when no page needs correcting.
Future<FixedPages?> fixPages(List<String> paths) => Isolate.run(() async {
  final pages = <Uint8List>[];
  var changed = false;
  for (final path in paths) {
    final original = await File(path).readAsBytes();
    final fixed = fixPage(original);
    changed = changed || fixed != null;
    pages.add(fixed ?? original);
  }
  if (!changed) return null;
  return (pages: pages, pdf: await _pdfOf(pages));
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
Future<FixedPages> layOutCard(List<String> paths) => Isolate.run(() async {
  // As dense as fits in 4096 pixels, the most that a phone can show at once.
  // The PDF holds the sides themselves, which are denser.
  const width = 210.0, height = 297.0, dotsPerMm = 350 / 25.4;
  const gap = 10.0;
  // The sides are worked on at the same time, each on its own processor core.
  final images = await Future.wait([
    for (final path in paths) Isolate.run(() => _readSide(path)),
  ]);
  matchBrightness(images);
  livenColors(images);
  final finished = await Future.wait([
    for (final image in images) _finishSide(image, dotsPerMm),
  ]);
  final sides = [for (final side in finished) side.jpeg];
  final sizes = [
    for (final image in images) cardSize(image.width, image.height),
  ];
  final together =
      sizes.fold(0.0, (sum, size) => sum + size.height) +
      gap * (sizes.length - 1);
  // A little above the middle, where a photocopy usually has them.
  var top = (height - together) * .4;
  final places = <({double left, double top})>[];
  for (final size in sizes) {
    places.add((left: (width - size.width) / 2, top: top));
    top += size.height + gap;
  }
  int dots(double mm) => (mm * dotsPerMm).round();

  final page = img.Image(width: dots(width), height: dots(height))
    ..clear(img.ColorRgb8(255, 255, 255));
  for (final (i, side) in finished.indexed) {
    _paste(page, side.print, dots(places[i].left), dots(places[i].top));
  }

  double radius(int i) => looksLikeCard(images[i].width, images[i].height)
      ? _cornerRadius * PdfPageFormat.mm
      : 0;
  final pdf = pw.Document()
    ..addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Stack(
          children: [
            for (final (i, side) in sides.indexed)
              pw.Positioned(
                left: places[i].left * PdfPageFormat.mm,
                top: places[i].top * PdfPageFormat.mm,
                child: pw.ClipRRect(
                  horizontalRadius: radius(i),
                  verticalRadius: radius(i),
                  child: pw.Image(
                    pw.MemoryImage(side),
                    width: sizes[i].width * PdfPageFormat.mm,
                    height: sizes[i].height * PdfPageFormat.mm,
                    fit: pw.BoxFit.fill,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  return (pages: [img.encodeJpg(page, quality: 92)], pdf: await pdf.save());
});

Future<img.Image> _readSide(String path) async {
  final scan = img.decodeJpg(await File(path).readAsBytes())!;
  final side = straightenCard(scan) ?? scan;
  evenLight(side);
  balanceColors(side);
  return side;
}

/// The sharpened side for the PDF, and a copy in the size of the page image.
Future<({Uint8List jpeg, img.Image print})> _finishSide(
  img.Image side,
  double dotsPerMm,
) => Isolate.run(() {
  sharpenCard(side);
  final size = cardSize(side.width, side.height);
  final target = (size.width * dotsPerMm).round();
  final print = img.copyResize(
    side,
    width: target,
    height: (size.height * dotsPerMm).round(),
    interpolation: side.width > target
        ? img.Interpolation.average
        : img.Interpolation.cubic,
  );
  if (looksLikeCard(side.width, side.height)) {
    _whitenCorners(print, (_cornerRadius * dotsPerMm).round());
  }
  return (jpeg: img.encodeJpg(side, quality: 95), print: print);
});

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
