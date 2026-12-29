import 'package:material_ui/material_ui.dart';

import 'document_store.dart';
import 'export.dart';
import 'ocr.dart';
import 'page_viewer.dart';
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
    this.startPage = 0,
  });

  final ScannedDocument document;
  final DocumentStore store;
  final Sharing sharing;
  final ReadPageFunction readPage;

  /// Where a search found something.
  final int startPage;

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
              () => sharePdfs(
                context,
                [_document],
                widget.store,
                widget.sharing,
                widget.readPage,
              ),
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
              PopupMenuItem(
                onTap: () => _guard(
                  () => shareWord(
                    context,
                    _document,
                    widget.store,
                    widget.sharing,
                    widget.readPage,
                  ),
                  'Word belgesi paylaşılamadı.',
                ),
                child: const Text('Word olarak paylaş'),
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
      body: pages.isEmpty
          ? const Center(child: Text('Bu belgenin sayfaları bulunamadı.'))
          : PageViewer(
              key: ValueKey(_document.showsOriginal),
              pages: pages,
              startPage: widget.startPage.clamp(0, pages.length - 1),
            ),
    );
  }
}
