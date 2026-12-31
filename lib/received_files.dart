import 'dart:io';

import 'package:flutter/services.dart';

import 'pdf_import.dart';

/// What another app has sent: pictures as upright JPEG files, and PDFs. All are
/// in [folder], which can go once they are saved. [unreadable] files were left out.
typedef ReceivedFiles = ({
  Directory folder,
  List<String> images,
  List<({String path, String name})> pdfs,
  int unreadable,
});

/// Files that the user sends to this app by "share" or "open with".
class Inbox {
  const Inbox();

  static const _channel = MethodChannel('belge_tarayici/received');

  /// Calls [onArrival] whenever something has come in while the app is open.
  void listen(void Function() onArrival) =>
      _channel.setMethodCallHandler((_) async => onArrival());

  void stopListening() => _channel.setMethodCallHandler(null);

  /// How many files are waiting.
  Future<int> waiting() async =>
      await _channel.invokeMethod<int>('waiting') ?? 0;

  /// Takes everything that is waiting.
  Future<ReceivedFiles> take() async {
    final folder = await Directory.systemTemp.createTemp('gelen_');
    try {
      final files = (await _channel.invokeListMethod<Map<Object?, Object?>>(
        'take',
        {'folder': folder.path},
      ))!;
      return (
        folder: folder,
        images: [
          for (final file in files)
            if (file['kind'] == 'image') file['path']! as String,
        ],
        pdfs: [
          for (final file in files)
            if (file['kind'] == 'pdf')
              (path: file['path']! as String, name: file['name']! as String),
        ],
        unreadable: files.where((file) => file['kind'] == 'other').length,
      );
    } catch (_) {
      await folder.delete(recursive: true);
      rethrow;
    }
  }

  /// Makes pictures of the pages of a PDF that has come in.
  Future<ImportedPdf> openPdf(
    ({String path, String name}) pdf,
    void Function(int done, int all) onPage,
  ) async {
    final folder = await Directory.systemTemp.createTemp('pdf_');
    return openPdfIn(folder, pdf.path, pdf.name, onPage);
  }
}
