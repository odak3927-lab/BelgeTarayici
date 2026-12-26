import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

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

/// Puts the sides of a card under each other on one A4 page, at the size they
/// have in reality, so that a print looks like a photocopy. The colours stay
/// as they were scanned.
Future<FixedPages> layOutCard(List<String> paths) => Isolate.run(() async {
  const width = 210.0, height = 297.0, dotsPerMm = 300 / 25.4;
  final sides = [for (final path in paths) await File(path).readAsBytes()];
  final images = [for (final side in sides) img.decodeJpg(side)!];
  final sizes = [
    for (final image in images) cardSize(image.width, image.height),
  ];
  // Every side is centred in its own equal part of the page.
  final part = height / sides.length;
  ({double left, double top}) place(int i) => (
    left: (width - sizes[i].width) / 2,
    top: sides.length == 1
        ? (height - sizes[i].height) / 4
        : part * i + (part - sizes[i].height) / 2,
  );
  int dots(double mm) => (mm * dotsPerMm).round();

  final page = img.Image(width: dots(width), height: dots(height))
    ..clear(img.ColorRgb8(255, 255, 255));
  for (final (i, image) in images.indexed) {
    img.compositeImage(
      page,
      img.copyResize(
        image,
        width: dots(sizes[i].width),
        height: dots(sizes[i].height),
        interpolation: img.Interpolation.average,
      ),
      dstX: dots(place(i).left),
      dstY: dots(place(i).top),
    );
  }

  final pdf = pw.Document()
    ..addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Stack(
          children: [
            for (final (i, side) in sides.indexed)
              pw.Positioned(
                left: place(i).left * PdfPageFormat.mm,
                top: place(i).top * PdfPageFormat.mm,
                child: pw.Image(
                  pw.MemoryImage(side),
                  width: sizes[i].width * PdfPageFormat.mm,
                  height: sizes[i].height * PdfPageFormat.mm,
                  fit: pw.BoxFit.fill,
                ),
              ),
          ],
        ),
      ),
    );
  return (pages: [img.encodeJpg(page, quality: 92)], pdf: await pdf.save());
});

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
