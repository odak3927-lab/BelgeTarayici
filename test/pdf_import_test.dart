import 'dart:io';

import 'package:belge_tarayici/document_store.dart';
import 'package:belge_tarayici/pdf_import.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('belge_tarayici/pdf');
  Object chosen = 'Fatura.PDF';
  Object count = 2;

  setUp(() {
    chosen = 'Fatura.PDF';
    count = 2;
    messenger.setMockMethodCallHandler(channel, (call) async {
      final path = (call.arguments as Map)['path'] as String;
      switch (call.method) {
        case 'choose':
          File(path).writeAsStringSync('%PDF');
          return chosen;
        case 'count':
          return count is Exception ? throw count : count;
        case _:
          final target = (call.arguments as Map)['target'] as String;
          File(
            target,
          ).writeAsBytesSync(img.encodeJpg(img.Image(width: 20, height: 30)));
          return null;
      }
    });
  });

  test('a PDF stays as it is until its pages change', () async {
    final steps = <String>[];
    final pdf = (await importPdfOnPhone(
      (done, all) => steps.add('$done/$all'),
    ))!;
    addTearDown(() => pdf.folder.deleteSync(recursive: true));
    expect(steps, ['0/2', '1/2']);
    expect(pdf.name, 'Fatura');

    final root = Directory.systemTemp.createTempSync('pdf_test');
    addTearDown(() => root.deleteSync(recursive: true));
    final store = DocumentStore(root);
    var document = await store.importPdf(
      pdfPath: pdf.pdfPath,
      pagePaths: pdf.pagePaths,
      name: pdf.name,
    );
    await store.rename(document, 'Elektrik');
    await store.moveTo((await store.list()).single, 'Ev');
    document = (await store.list()).single;
    expect(document.name, 'Elektrik');
    expect(document.folder, 'Ev');
    expect(document.imported, isTrue);
    expect(document.pagePaths, hasLength(2));
    expect(File(document.pdfPath).readAsStringSync(), '%PDF');

    // Then the old PDF does not match any more, and a new one is made.
    document = await store.arrange(document, [1]);
    expect(document.imported, isFalse);
    expect(File(document.pdfPath).lengthSync(), greaterThan(100));
  });

  test('says why a PDF cannot be taken in', () async {
    Future<void> fails(Object answer, String words) {
      count = answer;
      return expectLater(
        importPdfOnPhone((_, _) {}),
        throwsA(
          isA<PdfImportProblem>().having(
            (problem) => problem.message,
            'message',
            contains(words),
          ),
        ),
      );
    }

    await fails(PlatformException(code: 'password'), 'şifreli');
    await fails(PlatformException(code: 'pdf'), 'açılamadı');
    await fails(0, 'açılamadı');
    await fails(501, '501 sayfa');
    chosen = false;
    expect(await importPdfOnPhone((_, _) {}), isNull);
  });
}
