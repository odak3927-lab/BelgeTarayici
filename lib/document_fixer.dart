import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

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
  return (pages: pages, pdf: await pdf.save());
});
