import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'document_store.dart';
import 'share.dart';

/// Shows a scan's pages one under the other; pinch to zoom.
class DocumentPage extends StatefulWidget {
  const DocumentPage({
    super.key,
    required this.document,
    required this.store,
    required this.share,
  });

  final ScannedDocument document;
  final DocumentStore store;
  final ShareFunction share;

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

  @override
  Widget build(BuildContext context) {
    final pages = _document.pagePaths;
    return Scaffold(
      appBar: AppBar(
        title: Text(_document.name),
        actions: [
          IconButton(
            onPressed: () =>
                _guard(() => widget.share(_document), 'Belge paylaşılamadı.'),
            tooltip: 'Paylaş',
            icon: const Icon(Icons.share_outlined),
          ),
          if (_document.hasFixed)
            PopupMenuButton<void>(
              itemBuilder: (_) => [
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
      body: InteractiveViewer(
        maxScale: 5,
        child: ListView.separated(
          padding: const EdgeInsets.all(12),
          itemCount: pages.length,
          separatorBuilder: (_, _) => const SizedBox(height: 12),
          itemBuilder: (_, index) => Image.file(
            File(pages[index]),
            semanticLabel: 'Sayfa ${index + 1}',
            // Sharp enough to zoom without loading the full camera picture.
            cacheWidth: 2000,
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
