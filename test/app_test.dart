import 'dart:io';

import 'package:belge_tarayici/document_store.dart';
import 'package:belge_tarayici/main.dart';
import 'package:belge_tarayici/scanner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Keeps documents in memory, because widget tests cannot wait for real files.
class FakeStore extends DocumentStore {
  FakeStore() : super(Directory('/yok'));

  final documents = <ScannedDocument>[];

  @override
  Future<List<ScannedDocument>> list() async => [...documents];

  @override
  Future<ScannedDocument> add({
    required String pdfPath,
    required List<String> pagePaths,
    DateTime? now,
  }) async {
    final document = ScannedDocument(
      directory: Directory('/yok/${documents.length}'),
      name: 'Tarama ${documents.length + 1}',
      createdAt: DateTime(2026, 12, 26),
      pagePaths: pagePaths,
    );
    documents.add(document);
    return document;
  }

  @override
  Future<void> rename(ScannedDocument document, String name) async {
    documents[documents.indexOf(document)] = ScannedDocument(
      directory: document.directory,
      name: name,
      createdAt: document.createdAt,
      pagePaths: document.pagePaths,
    );
  }

  @override
  Future<void> delete(ScannedDocument document) async =>
      documents.remove(document);
}

void main() {
  late FakeStore store;
  final shared = <String>[];

  setUp(() {
    store = FakeStore();
    shared.clear();
  });

  Future<void> start(WidgetTester tester, ScanFunction scan) async {
    await tester.pumpWidget(
      BelgeTarayiciApp(
        store: store,
        scan: scan,
        share: (document) async => shared.add(document.name),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<ScanResult?> twoPages() async =>
      (pdfPath: '/a.pdf', pagePaths: ['/1.jpg', '/2.jpg']);

  Future<void> choose(WidgetTester tester, String action) async {
    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    await tester.tap(find.text(action));
    await tester.pumpAndSettle();
  }

  testWidgets('a scan is saved, opened and listed', (tester) async {
    await start(tester, twoPages);
    expect(find.textContaining('Henüz belge yok'), findsOneWidget);
    await tester.tap(find.text('Tara'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Paylaş'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('Tarama 1'), findsOneWidget);
    expect(find.textContaining('2 sayfa'), findsOneWidget);
  });

  testWidgets('backing out of the scanner saves nothing', (tester) async {
    await start(tester, () async => null);
    await tester.tap(find.text('Tara'));
    await tester.pumpAndSettle();
    expect(store.documents, isEmpty);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('a scanner failure is explained and can be retried', (
    tester,
  ) async {
    var calls = 0;
    await start(tester, () async {
      calls++;
      throw Exception('no Play services');
    });
    await tester.tap(find.text('Tara'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Tarayıcı açılamadı'), findsOneWidget);
    expect(find.textContaining('no Play services'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 5));
    await tester.tap(find.text('Tara'));
    await tester.pump();
    expect(calls, 2);
  });

  testWidgets('rename, search, share and delete', (tester) async {
    await store.add(pdfPath: '/a.pdf', pagePaths: ['/1.jpg']);
    await start(tester, twoPages);

    await choose(tester, 'Yeniden adlandır');
    await tester.enterText(find.byType(TextField).last, 'İş sözleşmesi');
    await tester.tap(find.text('Kaydet'));
    await tester.pumpAndSettle();
    expect(find.text('İş sözleşmesi'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'fatura');
    await tester.pumpAndSettle();
    expect(find.text('Bu adla belge bulunamadı.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'iş');
    await tester.pumpAndSettle();

    await choose(tester, 'Paylaş');
    expect(shared, ['İş sözleşmesi']);

    await choose(tester, 'Sil');
    await tester.tap(find.text('Vazgeç'));
    await tester.pumpAndSettle();
    expect(store.documents, hasLength(1));
    await choose(tester, 'Sil');
    await tester.tap(find.widgetWithText(FilledButton, 'Sil'));
    await tester.pumpAndSettle();
    expect(store.documents, isEmpty);
  });
}
