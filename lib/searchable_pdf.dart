import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'card_fixer.dart';
import 'document_store.dart';
import 'page_lines.dart';

/// The PDF of [document] with the read [lines] of every page laid invisibly
/// over the picture, so that it can be searched and its text selected.
Future<Uint8List> makeSearchable(
  ScannedDocument document,
  List<List<PageLine>> lines,
) async {
  final font = await rootBundle.load('assets/font/bos.ttf');
  return buildSearchable(document.pdfPath, document.pagePaths, lines, font);
}

/// [font] has a shape without area for every character.
Future<Uint8List> buildSearchable(
  String pdfPath,
  List<String> pagePaths,
  List<List<PageLine>> lines,
  ByteData font,
) => Isolate.run(() async {
  // A page put together from several pictures, such as an identity card, holds
  // them at their full density. They are kept that way.
  final parts = pagePaths.length == 1
      ? readPlacedPictures(await File(pdfPath).readAsBytes())
      : null;
  final pdf = pw.Document();
  final letters = pw.Font.ttf(font);
  for (final (index, path) in pagePaths.indexed) {
    final page = pw.MemoryImage(await File(path).readAsBytes());
    final format =
        parts?.format ?? PdfPageFormat(page.width! / 2, page.height! / 2);
    pdf.addPage(
      pw.Page(
        pageFormat: format,
        margin: pw.EdgeInsets.zero,
        build: (context) => pw.Stack(
          fit: pw.StackFit.expand,
          children: [
            if (parts == null)
              pw.Image(page, fit: pw.BoxFit.fill)
            else
              for (final part in parts.pictures) _placed(part, format),
            pw.CustomPaint(
              painter: (canvas, size) => _write(
                canvas,
                letters.getFont(context),
                index < lines.length ? lines[index] : const [],
                size.x / page.width!,
                size.y / page.height!,
                size.y,
              ),
            ),
          ],
        ),
      ),
    );
  }
  return pdf.save();
});

pw.Widget _placed(PlacedPicture part, PdfPageFormat format) {
  final image = pw.MemoryImage(part.jpeg);
  // Cards have round corners.
  final radius = looksLikeCard(image.width!, image.height!)
      ? 3.18 * PdfPageFormat.mm
      : 0.0;
  return pw.Positioned(
    left: part.left,
    top: format.height - part.bottom - part.height,
    child: pw.ClipRRect(
      horizontalRadius: radius,
      verticalRadius: radius,
      child: pw.Image(
        image,
        width: part.width,
        height: part.height,
        fit: pw.BoxFit.fill,
      ),
    ),
  );
}

void _write(
  PdfGraphics canvas,
  PdfFont font,
  List<PageLine> lines,
  double scaleX,
  double scaleY,
  double pageHeight,
) {
  for (final line in lines) {
    final words = line.text.split(' ').where((word) => word.isNotEmpty);
    final places = placeWords(line);
    final size = math.max(1.0, (line.bottom - line.top) * scaleY * .8);
    final base = pageHeight - line.bottom * scaleY + size * .25;
    for (final (index, word) in words.indexed) {
      final place = places[index];
      final width = (place.right - place.left) * scaleX;
      if (width <= 0) continue;
      // The font's characters are half as wide as high.
      final natural = word.runes.length * size * .5;
      canvas.drawString(
        font,
        size,
        // The space keeps the words apart when the text is copied.
        '$word ',
        place.left * scaleX,
        base,
        scale: width / natural,
        mode: PdfTextRenderingMode.invisible,
      );
    }
  }
}

/// Where each word of [line] stands. When the reading did not tell, the line is
/// shared out by the usual width of the letters.
List<({double left, double right})> placeWords(PageLine line) {
  final words = [
    for (final word in line.text.split(' '))
      if (word.isNotEmpty) word,
  ];
  if (line.words.length == words.length) return line.words;
  final widths = [for (final word in words) _widthOf(word)];
  final whole =
      widths.fold(0.0, (sum, width) => sum + width) +
      _spaceWidth * (words.length - 1);
  if (whole <= 0) return [];
  final unit = (line.right - line.left) / whole;
  var at = line.left;
  final places = <({double left, double right})>[];
  for (final width in widths) {
    places.add((left: at, right: at + width * unit));
    at += (width + _spaceWidth) * unit;
  }
  return places;
}

const _spaceWidth = .28;
final _capital = RegExp(r'^\p{Lu}$', unicode: true);

double _widthOf(String word) => word.runes.fold(0.0, (sum, rune) {
  final letter = String.fromCharCode(rune);
  if ("ıiİIjltfr.,;:!'’|()[]-".contains(letter)) return sum + .3;
  if ('mwMW—…'.contains(letter)) return sum + .85;
  return sum + (_capital.hasMatch(letter) ? .68 : .52);
});

/// A picture in a PDF and where it stands on the page, in points from the
/// bottom left.
typedef PlacedPicture = ({
  Uint8List jpeg,
  double left,
  double bottom,
  double width,
  double height,
});

/// The pictures on the only page of a PDF that this app made. Null for any
/// other PDF.
({PdfPageFormat format, List<PlacedPicture> pictures})? readPlacedPictures(
  Uint8List pdf,
) {
  final text = latin1.decode(pdf);
  final box = RegExp(r'/MediaBox\[0 0 ([\d.]+) ([\d.]+)\]/Contents (\d+) 0 R')
      .allMatches(text)
      .toList();
  if (box.length != 1) return null;
  final content = _stream(pdf, text, int.parse(box.single[3]!));
  if (content == null) return null;
  final String drawing;
  try {
    drawing = latin1.decode(zlib.decode(content));
  } on FormatException {
    return null;
  }
  // Pictures are only ever moved and stretched, never turned.
  var now = (1.0, 1.0, 0.0, 0.0);
  final before = [now];
  final numbers = <double>[];
  var name = '';
  final pictures = <PlacedPicture>[];
  for (final token in drawing.split(RegExp(r'\s+'))) {
    final number = double.tryParse(token);
    if (number != null) {
      numbers.add(number);
      continue;
    }
    switch (token) {
      case 'q':
        before.add(now);
      case 'Q':
        if (before.length > 1) now = before.removeLast();
      case 'cm':
        if (numbers.length < 6) return null;
        final [a, b, c, d, e, f] = numbers.sublist(numbers.length - 6);
        if (b != 0 || c != 0) return null;
        final (sx, sy, x, y) = now;
        now = (sx * a, sy * d, x + sx * e, y + sy * f);
      case 'Do':
        final id = int.tryParse(name.replaceFirst('/I', ''));
        final jpeg = id == null ? null : _stream(pdf, text, id, 'DCTDecode');
        if (jpeg == null) return null;
        final (sx, sy, x, y) = now;
        pictures.add((jpeg: jpeg, left: x, bottom: y, width: sx, height: sy));
      default:
        name = token;
    }
    numbers.clear();
  }
  if (pictures.isEmpty) return null;
  return (
    format: PdfPageFormat(
      double.parse(box.single[1]!),
      double.parse(box.single[2]!),
    ),
    pictures: pictures,
  );
}

Uint8List? _stream(
  Uint8List pdf,
  String text,
  int id, [
  String filter = 'FlateDecode',
]) {
  final start = text.indexOf('\n$id 0 obj\n');
  if (start < 0) return null;
  final open = text.indexOf('>>stream\n', start);
  if (open < 0) return null;
  final head = text.substring(start, open + 2);
  final length = RegExp(r'/Length (\d+)>>$').firstMatch(head);
  if (length == null || !head.contains('/Filter/$filter')) return null;
  final from = open + '>>stream\n'.length;
  final to = from + int.parse(length[1]!);
  return to > pdf.length ? null : Uint8List.sublistView(pdf, from, to);
}
