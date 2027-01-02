import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'document_store.dart';

/// Lets the user tick pages of [document]. [save] gets them in the order of the
/// document; this closes with its answer.
class PickPages extends StatefulWidget {
  const PickPages({super.key, required this.document, required this.save});

  final ScannedDocument document;
  final Future<ScannedDocument> Function(List<int> pages) save;

  @override
  State<PickPages> createState() => _PickPagesState();
}

class _PickPagesState extends State<PickPages> {
  final _chosen = <int>{};
  int _last = 0;
  bool _saving = false;

  void _tap(int page) => setState(() {
    if (!_chosen.remove(page)) _chosen.add(page);
    _last = page;
  });

  /// Ticks everything from the page that was touched last up to this one.
  void _upTo(int page) => setState(() {
    final from = _last < page ? _last : page;
    final to = _last < page ? page : _last;
    _chosen.addAll([for (var i = from; i <= to; i++) i]);
    _last = page;
  });

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final made = await widget.save(_chosen.toList()..sort());
      if (mounted) Navigator.pop(context, made);
    } catch (error, stack) {
      debugPrint('Copying pages failed: $error\n$stack');
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Yeni PDF kaydedilemedi. Telefonda boş yer olduğundan emin ol.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: Scaffold(
      appBar: AppBar(
        title: Text(
          _chosen.isEmpty ? 'Sayfaları seç' : '${_chosen.length} sayfa seçili',
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton(
              onPressed: _saving || _chosen.isEmpty ? null : _save,
              child: const Text('PDF yap'),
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
                  : 'Arka arkaya sayfalar için ilkine dokun, sonuncusuna '
                        'basılı tut.',
            ),
          ),
          Expanded(
            child: AbsorbPointer(
              absorbing: _saving,
              child: GridView.builder(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 140,
                  childAspectRatio: .68,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                ),
                itemCount: widget.document.pagePaths.length,
                itemBuilder: (_, index) => _tile(index),
              ),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _tile(int page) {
    final colours = Theme.of(context).colorScheme;
    final chosen = _chosen.contains(page);
    return Semantics(
      label: 'Sayfa ${page + 1}',
      selected: chosen,
      button: true,
      excludeSemantics: true,
      onTap: () => _tap(page),
      child: GestureDetector(
        key: ValueKey(page),
        behavior: HitTestBehavior.opaque,
        onTap: () => _tap(page),
        onLongPress: () => _upTo(page),
        child: Column(
          children: [
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border.all(
                    color: chosen ? colours.primary : colours.outlineVariant,
                    width: chosen ? 3 : 1,
                  ),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Image.file(
                      File(widget.document.pagePaths[page]),
                      cacheWidth: 280,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) =>
                          const Icon(Icons.image_outlined),
                    ),
                    if (chosen)
                      Align(
                        alignment: Alignment.topRight,
                        child: Padding(
                          padding: const EdgeInsets.all(4),
                          child: CircleAvatar(
                            radius: 13,
                            backgroundColor: colours.primary,
                            child: Icon(
                              Icons.check,
                              size: 18,
                              color: colours.onPrimary,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text('${page + 1}'),
          ],
        ),
      ),
    );
  }
}
