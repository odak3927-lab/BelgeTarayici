import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'document_page.dart';
import 'document_store.dart';
import 'ocr.dart';
import 'scanner.dart';
import 'share.dart';
import 'text_page.dart';

enum _Action { text, share, rename, delete }

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.version,
    required this.store,
    required this.scan,
    required this.sharing,
    required this.readPage,
  });

  final String version;
  final DocumentStore store;
  final ScanFunction scan;
  final Sharing sharing;
  final ReadPageFunction readPage;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  List<ScannedDocument>? _documents;
  String _query = '';
  bool _scanning = false;
  bool _fixing = false;

  @override
  void initState() {
    super.initState();
    _guard(_reload, 'Taramalar okunamadı.');
  }

  Future<void> _reload() async {
    final documents = await widget.store.list();
    if (mounted) setState(() => _documents = documents);
  }

  /// Runs [action] and tells the user when it fails.
  Future<void> _guard(Future<void> Function() action, String message) async {
    try {
      await action();
    } catch (error, stack) {
      debugPrint('$message $error\n$stack');
      _notify(message);
    }
  }

  void _notify(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _scan() async {
    if (_scanning) return;
    setState(() => _scanning = true);
    try {
      final ScanResult? result;
      try {
        result = await widget.scan();
      } catch (error, stack) {
        debugPrint('Scan failed: $error\n$stack');
        _notify(
          'Tarayıcı açılamadı. İlk kullanımda internet ve Google Play '
          'hizmetleri gerekir. Biraz sonra yeniden dene.\n'
          'Ayrıntı: ${scanErrorDetail(error)}',
        );
        return;
      }
      if (result == null) return;
      final (:pdfPath, :pagePaths) = result;
      await _guard(() async {
        // Saved before it is corrected, so the scan is safe whatever happens.
        var document = await widget.store.add(
          pdfPath: pdfPath,
          pagePaths: pagePaths,
        );
        if (mounted) setState(() => _fixing = true);
        await _reload();
        try {
          document = await widget.store.addFixed(document);
        } catch (error, stack) {
          debugPrint('Correction failed: $error\n$stack');
          _notify('Sayfalar düzeltilemedi, tarama olduğu gibi kaydedildi.');
        }
        await _reload();
        final stillListed = _documents?.any(
          (other) => other.directory.path == document.directory.path,
        );
        // Do not cover another document that was opened in the meantime.
        if (mounted &&
            stillListed == true &&
            (ModalRoute.of(context)?.isCurrent ?? true)) {
          _open(document);
        }
      }, 'Tarama kaydedilemedi. Telefonda boş yer olduğundan emin ol.');
    } finally {
      if (mounted) {
        setState(() {
          _scanning = false;
          _fixing = false;
        });
      }
    }
  }

  Future<void> _open(ScannedDocument document) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DocumentPage(
          document: document,
          store: widget.store,
          sharing: widget.sharing,
          readPage: widget.readPage,
        ),
      ),
    );
    // The user may have switched between the corrected and original pages.
    await _guard(_reload, 'Taramalar okunamadı.');
  }

  void _openText(ScannedDocument document) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TextPage(
          document: document,
          store: widget.store,
          sharing: widget.sharing,
          readPage: widget.readPage,
        ),
      ),
    );
  }

  Future<void> _rename(ScannedDocument document) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _RenameDialog(initialName: document.name),
    );
    if (name == null || name.trim().isEmpty) return;
    await _guard(() async {
      await widget.store.rename(document, name);
      await _reload();
    }, 'Ad değiştirilemedi.');
  }

  Future<void> _delete(ScannedDocument document) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Belge silinsin mi?'),
        content: Text('"${document.name}" kalıcı olarak silinecek.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Sil'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _guard(() async {
      await widget.store.delete(document);
      await _reload();
    }, 'Belge silinemedi.');
  }

  void _run(_Action action, ScannedDocument document) {
    switch (action) {
      case _Action.text:
        _openText(document);
      case _Action.share:
        _guard(() => widget.sharing.pdf(document), 'Belge paylaşılamadı.');
      case _Action.rename:
        _rename(document);
      case _Action.delete:
        _delete(document);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Belgelerim'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Text(
              'Sürüm ${widget.version}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _scanning ? null : _scan,
        icon: _fixing
            ? const SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.document_scanner_outlined),
        label: Text(_fixing ? 'Sayfalar düzeltiliyor…' : 'Tara'),
      ),
      body: _body(),
    );
  }

  Widget _body() {
    final documents = _documents;
    if (documents == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (documents.isEmpty) {
      return const _Message(
        icon: Icons.document_scanner_outlined,
        text: 'Henüz belge yok.\nBaşlamak için Tara düğmesine dokun.',
      );
    }
    final key = searchKey(_query.trim());
    final matches = [
      for (final document in documents)
        if (searchKey(document.name).contains(key)) document,
    ];
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: TextField(
            onChanged: (value) => setState(() => _query = value),
            textInputAction: TextInputAction.search,
            decoration: const InputDecoration(
              hintText: 'Belgelerde ara',
              prefixIcon: Icon(Icons.search),
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
        ),
        Expanded(
          child: matches.isEmpty
              ? const _Message(
                  icon: Icons.search_off,
                  text: 'Bu adla belge bulunamadı.',
                )
              : ListView.builder(
                  // Room for the scan button under the last row.
                  padding: const EdgeInsets.only(bottom: 96),
                  itemCount: matches.length,
                  itemBuilder: (_, index) => _tile(matches[index]),
                ),
        ),
      ],
    );
  }

  Widget _tile(ScannedDocument document) {
    return ListTile(
      key: ValueKey(document.directory.path),
      contentPadding: const EdgeInsets.only(left: 16, right: 4),
      leading: _Thumbnail(path: document.pagePaths.firstOrNull),
      title: Text(document.name, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        '${formatDate(document.createdAt)} · '
        '${document.pagePaths.length} sayfa',
      ),
      onTap: () => _open(document),
      trailing: PopupMenuButton<_Action>(
        onSelected: (action) => _run(action, document),
        itemBuilder: (_) => const [
          PopupMenuItem(value: _Action.text, child: Text('Metne çevir')),
          PopupMenuItem(value: _Action.share, child: Text('Paylaş')),
          PopupMenuItem(value: _Action.rename, child: Text('Yeniden adlandır')),
          PopupMenuItem(value: _Action.delete, child: Text('Sil')),
        ],
      ),
    );
  }
}

class _Thumbnail extends StatelessWidget {
  const _Thumbnail({required this.path});

  final String? path;

  @override
  Widget build(BuildContext context) {
    const placeholder = Icon(Icons.description_outlined);
    final path = this.path;
    return Container(
      width: 44,
      height: 56,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: path == null
          ? placeholder
          : Image.file(
              File(path),
              fit: BoxFit.cover,
              cacheWidth: 160,
              errorBuilder: (_, _, _) => placeholder,
            ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 64, color: theme.colorScheme.primary),
            const SizedBox(height: 16),
            Text(
              text,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge,
            ),
          ],
        ),
      ),
    );
  }
}

class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.initialName});

  final String initialName;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _controller = TextEditingController(text: widget.initialName)
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.initialName.length,
    );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Yeniden adlandır'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: 80,
        textCapitalization: TextCapitalization.sentences,
        onSubmitted: (value) => Navigator.pop(context, value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Vazgeç'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _controller.text),
          child: const Text('Kaydet'),
        ),
      ],
    );
  }
}
