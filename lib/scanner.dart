import 'package:flutter/services.dart';
import 'package:google_mlkit_document_scanner/google_mlkit_document_scanner.dart';

/// Temporary files produced by one scan.
typedef ScanResult = ({String pdfPath, List<String> pagePaths});

/// Opens the scanner. Returns null when the user backs out.
typedef ScanFunction = Future<ScanResult?> Function();

/// Google's scanner finds the page, takes the picture and crops it by itself.
Future<ScanResult?> scanWithMlKit() async {
  final scanner = DocumentScanner(
    options: DocumentScannerOptions(
      documentFormats: const {DocumentFormat.pdf, DocumentFormat.jpeg},
      pageLimit: 100,
      mode: ScannerMode.full,
      isGalleryImport: true,
    ),
  );
  try {
    final result = await scanner.scanDocument();
    final pdf = result.pdf;
    if (pdf == null) return null;
    return (pdfPath: pdf.uri, pagePaths: result.images ?? const <String>[]);
  } on PlatformException catch (error) {
    // The plugin reports a cancelled scan as an error with this message.
    if (error.message == 'Operation cancelled') return null;
    rethrow;
  } finally {
    await scanner.close();
  }
}

/// Short technical reason, so that a screenshot is enough to find the cause.
String scanErrorDetail(Object error) {
  final text = error is PlatformException
      ? '${error.code}: ${error.message}'
      : '$error';
  return text.length <= 160 ? text : '${text.substring(0, 160)}…';
}
