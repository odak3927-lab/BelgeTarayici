import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';

import 'document_store.dart';
import 'ocr.dart';
import 'page_lines.dart';
import 'page_marks.dart';
import 'pdf_rewriter.dart';
import 'receipt_page.dart';
import 'searchable_pdf.dart';
import 'share.dart';
import 'word_file.dart';

/// Shares [documents] as PDFs that can be searched. What was not read before is
/// read first; the user may send them without waiting for that. With a
/// [password] they open only with that.
Future<void> sharePdfs(
  BuildContext context,
  List<ScannedDocument> documents,
  DocumentStore store,
  Sharing sharing,
  ReadPageFunction readPage, {
  String? password,
}) async {
  final lines = <String, List<List<PageLine>>>{};
  final unread = <ScannedDocument>[];
  for (final document in documents) {
    if (document.imported && password == null) continue;
    final saved = await store.savedLines(document);
    saved == null ? unread.add(document) : lines[document.pdfPath] = saved;
  }
  if (unread.isNotEmpty) {
    if (!context.mounted) return;
    final go = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ReadingDialog(
        documents: unread,
        store: store,
        readPage: readPage,
        skip: 'Beklemeden paylaş',
        message: "PDF'te arama yapılabilsin diye yazı bir kez okunuyor.",
        onRead: (document, pages) =>
            lines[document.pdfPath] = [for (final page in pages) page.lines],
      ),
    );
    if (go != true) return;
  }
  await sharing.pdfs(documents, (document) async {
    final marks = await _drawings(document, store);
    // A PDF from elsewhere is sharper than pictures of its pages.
    if (document.imported && password == null) {
      if (marks.isEmpty) return null;
      try {
        return await _markOriginal(
          document.pdfPath,
          document.pagePaths.length,
          marks,
        );
      } catch (error) {
        debugPrint('Marks go on pictures of the pages: $error');
      }
    }
    final read =
        lines[document.pdfPath] ??
        (document.imported ? await store.savedLines(document) : null);
    final empty = read == null || read.every((page) => page.isEmpty);
    if (empty && password == null && marks.isEmpty) return null;
    try {
      return await buildPdf(
        await store.pdfPages(document),
        lines: read ?? const [],
        font: await rootBundle.load('assets/font/bos.ttf'),
        password: password,
        marks: marks,
      );
    } catch (error, stack) {
      // Never without the password that the user asked for, or the notes.
      if (password != null || marks.isNotEmpty) rethrow;
      // The PDF as it was saved is better than none.
      debugPrint('Searchable PDF failed: $error\n$stack');
      return null;
    }
  });
}

Future<Uint8List> _markOriginal(
  String path,
  int pages,
  Map<int, MarkDrawing> marks,
) => Isolate.run(
  () async => markPdf(await File(path).readAsBytes(), pages, marks),
);

Future<Map<int, MarkDrawing>> _drawings(
  ScannedDocument document,
  DocumentStore store,
) async {
  final drawings = <int, MarkDrawing>{};
  for (final MapEntry(key: page, value: marks) in (await store.savedMarks(
    document,
  )).entries) {
    final path = document.pagePaths.elementAtOrNull(page);
    final size = path == null ? null : await store.pageSize(path);
    if (size != null) drawings[page] = await drawMarks(marks, size);
  }
  return drawings;
}

/// Shares the pages of [document] as pictures, with the user's notes on them.
Future<void> shareImages(
  ScannedDocument document,
  DocumentStore store,
  Sharing sharing,
) async {
  final marks = await store.savedMarks(document);
  await sharing.images(document, (page) async {
    final own = marks[page];
    return own == null ? null : markPicture(document.pagePaths[page], own);
  });
}

/// The lines of every page of [document]. Reads them if that was not done yet;
/// null when the user does not want to wait or the reading fails.
Future<List<List<PageLine>>?> linesOf(
  BuildContext context,
  ScannedDocument document,
  DocumentStore store,
  ReadPageFunction readPage,
) async {
  final saved = await store.savedLines(document);
  if (saved != null || !context.mounted) return saved;
  List<List<PageLine>>? lines;
  final go = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ReadingDialog(
      documents: [document],
      store: store,
      readPage: readPage,
      message: 'Belgenin içinde arama yapılabilsin diye yazı bir kez okunuyor.',
      onRead: (_, pages) => lines = [for (final page in pages) page.lines],
    ),
  );
  if (go == true && lines == null) throw StateError('Nothing could be read');
  return lines;
}

/// Opens the table of the receipts on the pages of [documents].
Future<void> openReceipts(
  BuildContext context,
  List<ScannedDocument> documents,
  DocumentStore store,
  Sharing sharing,
  ReadPageFunction readPage,
) async {
  final navigator = Navigator.of(context);
  final lines = <String, List<List<PageLine>>>{};
  final unread = <ScannedDocument>[];
  for (final document in documents) {
    final saved = await store.savedLines(document);
    saved == null ? unread.add(document) : lines[document.pdfPath] = saved;
  }
  if (unread.isNotEmpty) {
    if (!context.mounted) return;
    final go = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ReadingDialog(
        documents: unread,
        store: store,
        readPage: readPage,
        message: 'Fişlerin yazısı okunuyor.',
        onRead: (document, pages) =>
            lines[document.pdfPath] = [for (final page in pages) page.lines],
      ),
    );
    if (go != true) return;
  }
  await navigator.push(
    MaterialPageRoute<void>(
      builder: (_) => ReceiptPage(
        documents: documents,
        // A page that could not be read is filled in by hand.
        lines: [
          for (final document in documents)
            lines[document.pdfPath] ?? [for (final _ in document.pagePaths) []],
        ],
        store: store,
        sharing: sharing,
      ),
    ),
  );
}

/// Shares the text of [document] as a Word file.
Future<void> shareWord(
  BuildContext context,
  ScannedDocument document,
  DocumentStore store,
  Sharing sharing,
  ReadPageFunction readPage,
) async {
  final messenger = ScaffoldMessenger.of(context);
  var pages = await store.savedText(document);
  if (pages == null) {
    if (!context.mounted) return;
    final go = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ReadingDialog(
        documents: [document],
        store: store,
        readPage: readPage,
        message: 'Word belgesi için yazı okunuyor.',
        onRead: (_, read) => pages = [for (final page in read) page.text],
      ),
    );
    if (go != true) return;
  }
  final read = pages;
  if (read == null) throw StateError('The text could not be read');
  if (read.every((page) => page.trim().isEmpty)) {
    messenger.showSnackBar(
      const SnackBar(content: Text('Bu taramada yazı bulunamadı.')),
    );
    return;
  }
  await sharing.word(document, wordFile(read));
}

/// Reads [documents] and closes with true. Closes with null when the user gives
/// up, and with true at once when the user presses [skip].
class _ReadingDialog extends StatefulWidget {
  const _ReadingDialog({
    required this.documents,
    required this.store,
    required this.readPage,
    required this.message,
    required this.onRead,
    this.skip,
  });

  final List<ScannedDocument> documents;
  final DocumentStore store;
  final ReadPageFunction readPage;
  final String message;
  final String? skip;
  final void Function(ScannedDocument document, List<PageText> pages) onRead;

  @override
  State<_ReadingDialog> createState() => _ReadingDialogState();
}

class _ReadingDialogState extends State<_ReadingDialog> {
  var _done = 0;
  var _closed = false;

  @override
  void initState() {
    super.initState();
    _read();
  }

  Future<void> _read() async {
    for (final document in widget.documents) {
      try {
        final pages = <PageText>[];
        for (final path in document.pagePaths) {
          pages.add(await widget.readPage(path));
          if (_closed || !mounted) return;
          setState(() => _done++);
        }
        // Read again next time when a part of the reading did not work.
        if (pages.every((page) => page.problem == null)) {
          await widget.store.saveText(
            document,
            [for (final page in pages) page.text],
            [for (final page in pages) page.lines],
          );
        }
        if (_closed || !mounted) return;
        widget.onRead(document, pages);
      } catch (error, stack) {
        debugPrint('Text recognition failed: $error\n$stack');
        if (_closed || !mounted) return;
      }
    }
    _close(true);
  }

  /// Only once: while the dialog fades out, the reading may end as well.
  void _close(bool? go) {
    if (_closed || !mounted) return;
    _closed = true;
    Navigator.of(context).pop(go);
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.documents.fold(
      0,
      (sum, document) => sum + document.pagePaths.length,
    );
    return AlertDialog(
      title: const Text('Yazı okunuyor'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.message),
          const SizedBox(height: 16),
          LinearProgressIndicator(value: total == 0 ? null : _done / total),
          const SizedBox(height: 8),
          Text('$_done / $total sayfa'),
        ],
      ),
      actions: [
        TextButton(onPressed: () => _close(null), child: const Text('Vazgeç')),
        if (widget.skip case final skip?)
          TextButton(onPressed: () => _close(true), child: Text(skip)),
      ],
    );
  }
}
