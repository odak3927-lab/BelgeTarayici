import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'document_store.dart';

/// Lets the user drag [pages] into order and leave some out. [save] gets the
/// old places of the pages in their new order; this closes with its answer.
class ArrangePage extends StatefulWidget {
  const ArrangePage({
    super.key,
    required this.title,
    required this.pages,
    required this.save,
    this.warnOfLoss = false,
  });

  final String title;
  final List<PageRef> pages;
  final Future<ScannedDocument> Function(List<int> order) save;

  /// Whether pages that are left out are gone for good.
  final bool warnOfLoss;

  @override
  State<ArrangePage> createState() => _ArrangePageState();
}

class _ArrangePageState extends State<ArrangePage> {
  late final _order = [for (var i = 0; i < widget.pages.length; i++) i];
  bool _saving = false;

  bool get _changed =>
      _order.length != widget.pages.length ||
      _order.indexed.any((entry) => entry.$1 != entry.$2);

  Future<void> _save() async {
    final gone = widget.pages.length - _order.length;
    if (gone > 0 && widget.warnOfLoss) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('$gone sayfa silinsin mi?'),
          content: const Text('Çıkardığın sayfalar geri getirilemez.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Vazgeç'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Sil ve kaydet'),
            ),
          ],
        ),
      );
      if (sure != true || !mounted) return;
    }
    setState(() => _saving = true);
    try {
      final document = await widget.save([..._order]);
      if (mounted) Navigator.pop(context, document);
    } catch (error, stack) {
      debugPrint('Arranging failed: $error\n$stack');
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Kaydedilemedi, belgelerin olduğu gibi duruyor. Telefonda boş '
            'yer olduğundan emin ol.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final several = {
      for (final page in widget.pages) page.document.directory.path,
    };
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.title),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton(
                onPressed:
                    _saving ||
                        _order.isEmpty ||
                        // A new document is worth saving as it is.
                        (several.length == 1 && !_changed)
                    ? null
                    : _save,
                child: const Text('Kaydet'),
              ),
            ),
          ],
        ),
        body: Column(
          children: [
            if (_saving) const LinearProgressIndicator(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Text(
                _saving
                    ? 'Kaydediliyor…'
                    : 'Sırayı değiştirmek için sayfayı sağdaki çizgilerden '
                          'tutup sürükle.',
              ),
            ),
            Expanded(
              child: AbsorbPointer(
                absorbing: _saving,
                child: ReorderableListView.builder(
                  buildDefaultDragHandles: false,
                  itemCount: _order.length,
                  onReorderItem: (from, to) =>
                      setState(() => _order.insert(to, _order.removeAt(from))),
                  itemBuilder: (_, index) =>
                      _row(index, showsName: several.length > 1),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(int index, {required bool showsName}) {
    final (:document, :page) = widget.pages[_order[index]];
    return Padding(
      key: ValueKey(_order[index]),
      padding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
      child: Row(
        children: [
          Container(
            width: 72,
            height: 96,
            decoration: BoxDecoration(
              border: Border.all(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
            ),
            child: Image.file(
              File(document.pagePaths[page]),
              cacheWidth: 240,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => const Icon(Icons.image_outlined),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${index + 1}. sayfa',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                if (showsName)
                  Text(
                    document.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
          IconButton(
            onPressed: () => setState(() => _order.removeAt(index)),
            tooltip: '${index + 1}. sayfayı çıkar',
            icon: const Icon(Icons.remove_circle_outline),
          ),
          ReorderableDragStartListener(
            index: index,
            child: const Padding(
              padding: EdgeInsets.all(12),
              child: Icon(Icons.drag_handle),
            ),
          ),
        ],
      ),
    );
  }
}
