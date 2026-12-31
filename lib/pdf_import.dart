import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

/// A PDF from outside the app: a copy of it, a picture of every page, and its
/// name. All files are in [folder], which can go once they are saved.
typedef ImportedPdf = ({
  Directory folder,
  String pdfPath,
  List<String> pagePaths,
  String name,
});

/// Why a PDF could not be taken in, in words for the user.
class PdfImportProblem implements Exception {
  const PdfImportProblem(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Lets the user choose a PDF. Returns null when they back out. [onPage] hears
/// how many of all pages are done.
typedef ImportPdfFunction = Future<ImportedPdf?> Function(
  void Function(int done, int all) onPage,
);

const _channel = MethodChannel('belge_tarayici/pdf');

/// More would fill the phone with pictures.
const mostPdfPages = 500;

Future<ImportedPdf?> importPdfOnPhone(
  void Function(int done, int all) onPage,
) async {
  final folder = await Directory.systemTemp.createTemp('pdf_');
  try {
    final pdf = p.join(folder.path, 'secilen.pdf');
    // False when no file was chosen, else its name.
    final name = await _channel.invokeMethod<Object>('choose', {'path': pdf});
    if (name is! String) {
      await folder.delete(recursive: true);
      return null;
    }
    return await openPdfIn(folder, pdf, name, onPage);
  } catch (_) {
    if (await folder.exists()) await folder.delete(recursive: true);
    rethrow;
  }
}

/// Makes pictures of the pages of [pdf] in [folder], which goes when it fails.
Future<ImportedPdf> openPdfIn(
  Directory folder,
  String pdf,
  String name,
  void Function(int done, int all) onPage,
) async {
  try {
    final all = await _pageCount(pdf);
    if (all > mostPdfPages) {
      throw PdfImportProblem(
        'Bu PDF $all sayfa. En çok $mostPdfPages sayfalık bir PDF alınabilir.',
      );
    }
    final pages = <String>[];
    for (var i = 0; i < all; i++) {
      onPage(i, all);
      final target = p.join(folder.path, 'sayfa_$i.jpg');
      await _channel.invokeMethod<void>('page', {
        'path': pdf,
        'index': i,
        'target': target,
      });
      pages.add(target);
    }
    return (
      folder: folder,
      pdfPath: pdf,
      pagePaths: pages,
      name: pdfTitle(name),
    );
  } catch (_) {
    if (await folder.exists()) await folder.delete(recursive: true);
    rethrow;
  }
}

Future<int> _pageCount(String pdf) async {
  try {
    final count = (await _channel.invokeMethod<int>('count', {'path': pdf}))!;
    if (count > 0) return count;
  } on PlatformException catch (error) {
    if (error.code == 'password') {
      throw const PdfImportProblem(
        'Bu PDF şifreli. Şifresiz bir kopyasını seç.',
      );
    }
  }
  throw const PdfImportProblem(
    'Bu dosya açılamadı. Bozuk olabilir ya da PDF değildir.',
  );
}

/// The name of a file as the name of a document.
String pdfTitle(String fileName) {
  final name = fileName
      .replaceFirst(RegExp(r'\.pdf$', caseSensitive: false), '')
      .trim();
  return name.isEmpty ? 'PDF' : name;
}
