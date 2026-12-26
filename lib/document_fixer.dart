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
  // Dense enough to read the small print of a card on the screen.
  const width = 210.0, height = 297.0, dotsPerMm = 450 / 25.4;
  const gap = 10.0;
  final images = <img.Image>[];
  for (final path in paths) {
    final scan = await File(path).readAsBytes();
    final image = img.decodeJpg(scan)!;
    final straight = straightenCard(image);
    images.add(straight ?? image);
  }
  matchBrightness(images);
  livenColors(images);
  images.forEach(sharpenCard);
  final sides = [for (final side in images) img.encodeJpg(side, quality: 95)];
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
  for (final (i, image) in images.indexed) {
    final target = dots(sizes[i].width);
    final card = img.copyResize(
      image,
      width: target,
      height: dots(sizes[i].height),
      interpolation: image.width > target
          ? img.Interpolation.average
          : img.Interpolation.cubic,
    );
    if (looksLikeCard(image.width, image.height)) {
      _whitenCorners(card, dots(_cornerRadius));
    }
    img.compositeImage(
      page,
      card,
      dstX: dots(places[i].left),
      dstY: dots(places[i].top),
    );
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
