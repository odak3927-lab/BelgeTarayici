import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'document_store.dart';
import 'ocr.dart';
import 'page_lines.dart';
import 'share.dart';
import 'word_file.dart';

/// Shows the text of a scan, ready to select, copy or share.
class TextPage extends StatefulWidget {
  const TextPage({
    super.key,
    required this.document,
    required this.store,
    required this.sharing,
    required this.readPage,
  });

  final ScannedDocument document;
  final DocumentStore store;
  final Sharing sharing;
  final ReadPageFunction readPage;

  @override
  State<TextPage> createState() => _TextPageState();
}

class _TextPageState extends State<TextPage> {
  String? _text;
  List<String> _pages = const [];
  int _done = 0;
  bool _failed = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _read();
  }

  Future<void> _read() async {
    try {
      var pages = await widget.store.savedText(widget.document);
      if (pages == null) {
        pages = [];
        final lines = <List<PageLine>>[];
        for (final path in widget.document.pagePaths) {
          final page = await widget.readPage(path);
          pages.add(page.text);
          lines.add(page.lines);
          _problem ??= page.problem;
          // Stop when the user has left the screen.
          if (!mounted) return;
          setState(() => _done++);
        }
        // Read again next time when a part of the reading did not work.
        if (_problem == null) {
          await widget.store.saveText(widget.document, pages, lines);
        }
      }
      _pages = pages;
      final text = pages.where((page) => page.isNotEmpty).join('\n\n');
      if (mounted) setState(() => _text = text);
    } catch (error, stack) {
      debugPrint('Text recognition failed: $error\n$stack');
      if (mounted) setState(() => _failed = true);
    }
  }

  void _notify(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    _notify('Metin kopyalandı.');
  }

  Future<void> _share(String text) async {
    try {
      await widget.sharing.text(text);
    } catch (error, stack) {
      debugPrint('Share failed: $error\n$stack');
      _notify('Metin paylaşılamadı.');
    }
  }

  Future<void> _shareWord() async {
    try {
      await widget.sharing.word(widget.document, wordFile(_pages));
    } catch (error, stack) {
      debugPrint('Share failed: $error\n$stack');
      _notify('Word belgesi paylaşılamadı.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = _text;
    final ready = text != null && text.isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Metin'),
        actions: [
          if (ready) ...[
            IconButton(
              onPressed: _shareWord,
              tooltip: 'Word olarak paylaş',
              icon: const Icon(Icons.description_outlined),
            ),
            IconButton(
              onPressed: () => _share(text),
              tooltip: 'Metni paylaş',
              icon: const Icon(Icons.share_outlined),
            ),
          ],
        ],
      ),
      floatingActionButton: ready
          ? FloatingActionButton.extended(
              onPressed: () => _copy(text),
              icon: const Icon(Icons.copy),
              label: const Text('Tümünü kopyala'),
            )
          : null,
      body: ready
          ? SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_problem case final problem?)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        'Türkçe düzeltme çalışmadı, metinde daha çok hata '
                        'olabilir.\nAyrıntı: $problem',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  SelectableText(
                    text,
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                ],
              ),
            )
          : Center(child: _status(text)),
    );
  }

  Widget _status(String? text) {
    if (_failed) return const Text('Yazı okunamadı. Yeniden dene.');
    if (text != null) return const Text('Bu taramada yazı bulunamadı.');
    final total = widget.document.pagePaths.length;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const CircularProgressIndicator(),
        const SizedBox(height: 16),
        Text('Yazı okunuyor… $_done / $total sayfa'),
      ],
    );
  }
}
