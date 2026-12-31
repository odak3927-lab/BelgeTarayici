import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:google_mlkit_document_scanner/google_mlkit_document_scanner.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart'
    show ImagePickerPlatform;
import 'package:path/path.dart' as p;

/// Temporary files produced by one scan. The PDF is missing when the pages did
/// not come from a document scan.
typedef ScanResult = ({String? pdfPath, List<String> pagePaths});

enum ScanKind {
  document,

  /// One side of an identity card or a similar card.
  cardSide,

  /// Pictures that are already on the phone.
  gallery,
}

/// Opens the scanner. Returns null when the user backs out.
typedef ScanFunction = Future<ScanResult?> Function(ScanKind kind);

Future<ScanResult?> scanOnPhone(ScanKind kind) =>
    kind == ScanKind.gallery ? _pickImages() : _scan(kind);

/// Google's scanner finds the page, takes the picture and crops it by itself.
Future<ScanResult?> _scan(ScanKind kind) async {
  final card = kind == ScanKind.cardSide;
  final scanner = DocumentScanner(
    options: DocumentScannerOptions(
      documentFormats: {if (!card) DocumentFormat.pdf, DocumentFormat.jpeg},
      pageLimit: card ? 1 : 100,
      // Without the automatic image enhancement: it breaks up faint print,
      // makes pictures blotchy, and can turn one side of a card almost white.
      // The app evens out the light by itself.
      mode: ScannerMode.base,
      isGalleryImport: true,
    ),
  );
  try {
    final result = await scanner.scanDocument();
    final pages = result.images ?? const <String>[];
    if (card) {
      if (pages.isEmpty) return null;
      // The scan of the other side may clear the scanner's own files.
      final id = DateTime.now().microsecondsSinceEpoch;
      final copy = p.join(Directory.systemTemp.path, 'kart_$id.jpg');
      await File(pages.first).copy(copy);
      return (pdfPath: null, pagePaths: [copy]);
    }
    final pdf = result.pdf;
    if (pdf == null) return null;
    return (pdfPath: pdf.uri, pagePaths: pages);
  } on PlatformException catch (error) {
    // The plugin reports a cancelled scan as an error with this message.
    if (error.message == 'Operation cancelled') return null;
    rethrow;
  } finally {
    await scanner.close();
  }
}

Future<ScanResult?> _pickImages() async {
  // Android's file window has a button on every picture that opens it in some
  // other app instead of choosing it. The photo picker has not.
  if (ImagePickerPlatform.instance case final ImagePickerAndroid android) {
    android.useAndroidPhotoPicker = true;
  }
  // Resizing also turns formats such as HEIC into JPEG or PNG.
  final picked = await ImagePicker().pickMultiImage(
    maxWidth: 3000,
    maxHeight: 4000,
    imageQuality: 95,
  );
  if (picked.isEmpty) return null;
  return (
    pdfPath: null,
    pagePaths: await uprightJpegs([for (final file in picked) file.path]),
  );
}

/// Rewrites pictures as JPEG files that are upright without extra information.
Future<List<String>> uprightJpegs(List<String> paths) => Isolate.run(() async {
  final out = <String>[];
  for (final path in paths) {
    final image = img.decodeImage(await File(path).readAsBytes());
    if (image == null) throw FormatException('Unknown picture', path);
    final page = img.Image(width: image.width, height: image.height)
      ..clear(img.ColorRgb8(255, 255, 255))
      ..exif = image.exif;
    img.compositeImage(page, image);
    final upright = img.bakeOrientation(page)..exif = img.ExifData();
    final target = '$path.sayfa.jpg';
    await File(target).writeAsBytes(img.encodeJpg(upright, quality: 92));
    out.add(target);
  }
  return out;
});

/// Removes temporary copies of pictures once they are saved, so that no card
/// is left behind in the cache.
Future<void> deleteCopies(List<String> paths) async {
  for (final path in paths) {
    try {
      await File(path).delete();
    } on FileSystemException {
      // Android clears the cache by itself.
    }
  }
}

/// Short technical reason, so that a screenshot is enough to find the cause.
String scanErrorDetail(Object error) {
  final text = error is PlatformException
      ? '${error.code}: ${error.message}'
      : '$error';
  return text.length <= 160 ? text : '${text.substring(0, 160)}…';
}
