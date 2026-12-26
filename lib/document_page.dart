import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'document_store.dart';
import 'ocr.dart';
import 'share.dart';
import 'text_page.dart';

/// Shows a scan's pages one under the other; pinch to zoom.
class DocumentPage extends StatefulWidget {
  const DocumentPage({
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
  State<DocumentPage> createState() => _DocumentPageState();
}

class _DocumentPageState extends State<DocumentPage> {
  late ScannedDocument _document = widget.document;

  Future<void> _guard(Future<void> Function() action, String message) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await action();
    } catch (error, stack) {
      debugPrint('$message $error\n$stack');
      messenger.showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _switchVersion() async {
    final changed = await widget.store.showOriginal(
      _document,
      !_document.showsOriginal,
    );
    if (mounted) setState(() => _document = changed);
  }

  void _openText() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TextPage(
          document: _document,
          store: widget.store,
          sharing: widget.sharing,
          readPage: widget.readPage,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pages = _document.pagePaths;
    return Scaffold(
      appBar: AppBar(
        title: Text(_document.name),
        actions: [
          IconButton(
            onPressed: () => _guard(
              () => widget.sharing.pdf(_document),
              'Belge paylaşılamadı.',
            ),
            tooltip: 'Paylaş',
            icon: const Icon(Icons.share_outlined),
          ),
          PopupMenuButton<void>(
            itemBuilder: (_) => [
              PopupMenuItem(
                onTap: () => _guard(
                  () => widget.sharing.images(_document),
                  'Belge paylaşılamadı.',
                ),
                child: const Text('Resim olarak paylaş'),
              ),
              if (_document.hasFixed)
                PopupMenuItem(
                  onTap: () =>
                      _guard(_switchVersion, 'Görünüm değiştirilemedi.'),
                  child: Text(
                    _document.showsOriginal
                        ? 'Düzeltilmiş hâline dön'
                        : 'Orijinal taramaya dön',
                  ),
                ),
            ],
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _openText,
        icon: const Icon(Icons.text_snippet_outlined),
        label: const Text('Metne çevir'),
      ),
      body: InteractiveViewer(
        maxScale: 5,
        child: ListView.separated(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
          itemCount: pages.length,
          separatorBuilder: (_, _) => const SizedBox(height: 12),
          itemBuilder: (_, index) => Image.file(
            File(pages[index]),
            semanticLabel: 'Sayfa ${index + 1}',
            // Sharp enough to zoom without loading the full camera picture.
            // A card is only a part of its page and needs more.
            cacheWidth: pages.length == 1 ? 4000 : 2000,
            errorBuilder: (_, _, _) => const SizedBox(
              height: 160,
              child: Center(child: Text('Bu sayfa gösterilemiyor.')),
            ),
          ),
        ),
      ),
    );
  }
}
