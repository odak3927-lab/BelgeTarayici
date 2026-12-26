import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'document_store.dart';
import 'share.dart';

/// Shows a scan's pages one under the other; pinch to zoom.
class DocumentPage extends StatelessWidget {
  const DocumentPage({super.key, required this.document, required this.share});

  final ScannedDocument document;
  final ShareFunction share;

  Future<void> _share(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await share(document);
    } catch (error, stack) {
      debugPrint('Share failed: $error\n$stack');
      messenger.showSnackBar(
        const SnackBar(content: Text('Belge paylaşılamadı.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final pages = document.pagePaths;
    return Scaffold(
      appBar: AppBar(
        title: Text(document.name),
        actions: [
          IconButton(
            onPressed: () => _share(context),
            tooltip: 'Paylaş',
            icon: const Icon(Icons.share_outlined),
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
