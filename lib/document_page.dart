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
  final _zoom = TransformationController();
  bool _zoomedIn = false;

  @override
  void initState() {
    super.initState();
    _zoom.addListener(() {
      if (!_zoomedIn && _zoom.value.getMaxScaleOnAxis() > 1.3) {
        setState(() => _zoomedIn = true);
      }
    });
  }

  @override
  void dispose() {
    _zoom.dispose();
    super.dispose();
  }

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
      body: pages.isEmpty
          ? const Center(child: Text('Bu belgenin sayfaları bulunamadı.'))
          : InteractiveViewer(
              transformationController: _zoom,
              maxScale: 5,
              child: ListView.separated(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
                itemCount: pages.length,
                separatorBuilder: (_, _) => const SizedBox(height: 12),
                itemBuilder: (_, index) => _PageImage(
                  key: ValueKey(pages[index]),
                  path: pages[index],
                  label: 'Sayfa ${index + 1}',
                  // Many sharp pages at once would need too much memory.
                  sharp: _zoomedIn && pages.length == 1,
                ),
              ),
            ),
    );
  }
}

/// One page, as sharp as the zoom needs.
///
/// Some phones draw nothing at all, without an error, when a picture is too
/// large for their graphics chip. So a moderate size is always there, and the
/// sharp one only covers it.
class _PageImage extends StatelessWidget {
  const _PageImage({
    super.key,
    required this.path,
    required this.label,
    required this.sharp,
  });

  final String path;
  final String label;
  final bool sharp;

  ImageProvider _image(int width, int height) => ResizeImage(
    FileImage(File(path)),
    width: width,
    height: height,
    policy: ResizeImagePolicy.fit,
  );

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Image(
          image: _image(2000, 2900),
          semanticLabel: label,
          width: double.infinity,
          fit: BoxFit.fitWidth,
          frameBuilder: (_, child, frame, _) => frame == null
              ? const SizedBox(
                  height: 160,
                  child: Center(child: Text('Sayfa açılıyor…')),
                )
              : child,
          errorBuilder: (_, _, _) => const SizedBox(
            height: 160,
            child: Center(child: Text('Bu sayfa gösterilemiyor.')),
          ),
        ),
        if (sharp)
          Positioned.fill(
            child: Image(
              // The largest side that every current phone can draw.
              image: _image(4096, 4096),
              fit: BoxFit.fill,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          ),
      ],
    );
  }
}
