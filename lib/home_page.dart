import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'backup.dart';
import 'card_page.dart';
import 'document_page.dart';
import 'document_store.dart';
import 'ocr.dart';
import 'scanner.dart';
import 'share.dart';
import 'text_page.dart';

enum _Safety { save, restore }

enum _Action { text, share, rename, delete }

/// The large buttons at the top of the home screen.
enum _Tool {
  scan('Tara', Icons.document_scanner_outlined),
  card('Kimlik', Icons.badge_outlined),
  text('Metin', Icons.text_snippet_outlined),
  gallery('Galeri', Icons.photo_library_outlined);

  const _Tool(this.label, this.icon);

  final String label;
  final IconData icon;
}

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.version,
    required this.store,
    required this.scan,
    required this.captureCard,
    required this.sharing,
    required this.readPage,
    required this.backup,
  });

  final String version;
  final DocumentStore store;
  final ScanFunction scan;
  final CaptureCardFunction captureCard;
  final Sharing sharing;
  final ReadPageFunction readPage;
  final Backup backup;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  List<ScannedDocument>? _documents;
  String _query = '';
  bool _scanning = false;

  /// What the user is waiting for, shown above the list.
  String? _progress;
  DateTime? _lastBackup;

  /// Folders of the documents ticked for deleting; null when not choosing.
  Set<String>? _chosen;

  @override
  void initState() {
    super.initState();
    _guard(_reload, 'Taramalar okunamadı.');
  }

  Future<void> _reload() async {
    final documents = await widget.store.list();
    final lastBackup = await widget.store.lastBackup();
    if (!mounted) return;
    setState(() {
      _documents = documents;
      _lastBackup = lastBackup;
    });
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

  /// Runs the scanner. Returns null when the user backs out or it fails.
  Future<ScanResult?> _capture(ScanKind kind) async {
    try {
      return await widget.scan(kind);
    } catch (error, stack) {
      debugPrint('Scan failed: $error\n$stack');
      final reason = kind == ScanKind.gallery
          ? 'Resimler alınamadı. Başka bir resimle yeniden dene.'
          : 'Tarayıcı açılamadı. İlk kullanımda internet ve Google Play '
                'hizmetleri gerekir. Biraz sonra yeniden dene. Yine açılmazsa '
                'sayfanın fotoğrafını çek ve Galeri düğmesiyle ekle.';
      _notify('$reason\nAyrıntı: ${scanErrorDetail(error)}');
      return null;
    }
  }

  Future<bool?> _askForBack() => showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) => AlertDialog(
      title: const Text('Ön yüz tamam'),
      content: const Text(
        'Şimdi kartı çevir ve arka yüzünü çek. İkisi tek bir A4 sayfaya '
        'yerleşecek.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Yalnızca ön yüz'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Arka yüzü çek'),
        ),
      ],
    ),
  );

  /// The front and, if the user wants, the back of a card.
  Future<ScanResult?> _captureCard() async {
    final shots = await widget.captureCard(context);
    if (shots == null) return null;
    if (!shots.otherScanner) return (pdfPath: null, pagePaths: shots.paths);
    final front = await _capture(ScanKind.cardSide);
    if (front == null) return null;
    while (mounted) {
      if (await _askForBack() != true) return front;
      final back = await _capture(ScanKind.cardSide);
      if (back != null) {
        return (
          pdfPath: null,
          pagePaths: [...front.pagePaths, ...back.pagePaths],
        );
      }
    }
    return front;
  }

  Future<void> _start(_Tool tool) async {
    if (_scanning) return;
    setState(() => _scanning = true);
    try {
      final result = await switch (tool) {
        _Tool.scan || _Tool.text => _capture(ScanKind.document),
        _Tool.card => _captureCard(),
        _Tool.gallery => _capture(ScanKind.gallery),
      };
      if (result == null) return;
      final card = tool == _Tool.card;
      await _guard(() async {
        // Saved before it is corrected, so the scan is safe whatever happens.
        var document = await widget.store.add(
          pdfPath: result.pdfPath,
          pagePaths: result.pagePaths,
          title: card ? 'Kimlik' : 'Tarama',
        );
        if (result.pdfPath == null) deleteCopies(result.pagePaths);
        if (mounted) setState(() => _progress = 'Sayfalar düzenleniyor…');
        await _reload();
        try {
          document = await (card
              ? widget.store.addCardPage(document)
              : widget.store.addFixed(document));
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
          if (tool == _Tool.text) {
            _openText(document);
          } else {
            _open(document);
          }
        }
      }, 'Tarama kaydedilemedi. Telefonda boş yer olduğundan emin ol.');
    } finally {
      if (mounted) {
        setState(() {
          _scanning = false;
          _progress = null;
        });
      }
    }
  }

  Future<bool> _ask(String title, String text, String yes) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(text),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Vazgeç'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(yes),
            ),
          ],
        ),
      ) ??
      false;

  /// Runs [work], and lets the user start nothing else meanwhile.
  Future<void> _busyWith(
    String progress,
    Future<void> Function() work,
    String message,
  ) async {
    if (_scanning) return;
    setState(() {
      _scanning = true;
      _progress = progress;
    });
    await _guard(work, message);
    if (!mounted) return;
    setState(() {
      _scanning = false;
      _progress = null;
    });
  }

  Future<void> _backUp() async {
    final count = _documents?.length ?? 0;
    if (count == 0) return _notify('Yedeklenecek belge yok.');
    if (!await _ask(
      '$count belge yedeklensin mi?',
      'Hepsi tek bir dosyada toplanır. Şimdi dosyanın yerini seçeceksin. '
          'Telefon bozulursa kaybolmaması için Google Drive gibi telefonun '
          'dışında bir yer daha güvenlidir.\n\n'
          'Dosya şifreli değildir. Kimlik gibi özel belgelerin varsa '
          'yalnızca güvendiğin bir yere kaydet.',
      'Yer seç',
    )) {
      return;
    }
    await _busyWith('Yedekleniyor, uygulamayı kapatma…', () async {
      final now = DateTime.now();
      if (!await widget.backup.save(widget.store.root, backupName(now))) return;
      _notify('$count belge yedeklendi.');
      await widget.store.noteBackup(now);
      await _reload();
    }, 'Yedek alınamadı. Yeterli boş yer olduğundan emin ol.');
  }

  Future<void> _restore() async {
    if (!await _ask(
      'Yedekten geri yüklensin mi?',
      'Yedek dosyasını seç (belge-tarayici-yedek ile başlar). İçindeki '
          'belgeler listeye eklenir. Şu an telefonda olan belgeler silinmez '
          've değişmez.',
      'Dosya seç',
    )) {
      return;
    }
    await _busyWith(
      'Geri yükleniyor, uygulamayı kapatma…',
      () async {
        final folder = await widget.store.prepareRestore();
        final ({int added, int kept}) result;
        try {
          if (!await widget.backup.load(folder)) {
            return await widget.store.dropRestore(folder);
          }
          result = await widget.store.finishRestore(folder);
        } catch (_) {
          await widget.store.dropRestore(folder);
          rethrow;
        }
        await _reload();
        final (:added, :kept) = result;
        final already = kept == 0 ? '' : ' $kept belge zaten telefondaydı.';
        _notify(
          added == 0
              ? 'Yeni belge eklenmedi.$already'
              : '$added belge geri yüklendi.$already',
        );
      },
      'Geri yüklenemedi. Seçtiğin dosya eksik olabilir ya da bu uygulamanın '
          'yedeği değildir. Telefonda boş yer olduğundan da emin ol.',
    );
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

  Future<void> _delete(List<ScannedDocument> documents) async {
    if (documents.isEmpty) return;
    final one = documents.length == 1;
    final confirmed = await _ask(
      one ? 'Belge silinsin mi?' : '${documents.length} belge silinsin mi?',
      one
          ? '"${documents.single.name}" kalıcı olarak silinecek.'
          : 'Seçtiğin belgeler kalıcı olarak silinecek.',
      'Sil',
    );
    if (!confirmed) return;
    if (mounted) setState(() => _chosen = null);
    await _guard(() async {
      try {
        for (final document in documents) {
          await widget.store.delete(document);
        }
      } finally {
        await _reload();
      }
    }, one ? 'Belge silinemedi.' : 'Bazı belgeler silinemedi.');
  }

  Future<void> _share(List<ScannedDocument> documents) => _guard(
    () => widget.sharing.pdfs(documents),
    documents.length == 1 ? 'Belge paylaşılamadı.' : 'Belgeler paylaşılamadı.',
  );

  void _choose(ScannedDocument document) {
    final path = document.directory.path;
    setState(() {
      final chosen = _chosen ??= {};
      if (!chosen.remove(path)) chosen.add(path);
    });
  }

  void _run(_Action action, ScannedDocument document) {
    switch (action) {
      case _Action.text:
        _openText(document);
      case _Action.share:
        _share([document]);
      case _Action.rename:
        _rename(document);
      case _Action.delete:
        _delete([document]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final choosing = _chosen != null;
    return PopScope(
      // The back button ends choosing before it closes the app.
      canPop: !choosing,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) setState(() => _chosen = null);
      },
      child: _screen(choosing),
    );
  }

  AppBar _choosingBar() {
    final chosen = [
      for (final document in _documents ?? const <ScannedDocument>[])
        if (_chosen!.contains(document.directory.path)) document,
    ];
    return AppBar(
      leading: IconButton(
        onPressed: () => setState(() => _chosen = null),
        tooltip: 'Vazgeç',
        icon: const Icon(Icons.close),
      ),
      title: Text(
        chosen.isEmpty ? 'Belge seç' : '${chosen.length} belge seçildi',
      ),
      actions: [
        IconButton(
          onPressed: () {
            final all = {
              for (final document in _matches) document.directory.path,
            };
            setState(() => _chosen = _chosen!.containsAll(all) ? {} : all);
          },
          tooltip: 'Tümünü seç',
          icon: const Icon(Icons.select_all),
        ),
        IconButton(
          onPressed: chosen.isEmpty ? null : () => _share(chosen),
          tooltip: 'Seçilenleri paylaş',
          icon: const Icon(Icons.share_outlined),
        ),
        IconButton(
          onPressed: chosen.isEmpty ? null : () => _delete(chosen),
          tooltip: 'Seçilenleri sil',
          icon: const Icon(Icons.delete_outline),
        ),
      ],
    );
  }

  Widget _screen(bool choosing) {
    return Scaffold(
      appBar: choosing
          ? _choosingBar()
          : AppBar(
              title: const Text('Belgelerim'),
              actions: [
                Text(
                  'Sürüm ${widget.version}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                PopupMenuButton<_Safety>(
                  enabled: !_scanning,
                  tooltip: 'Yedekleme',
                  icon: const Icon(Icons.settings_backup_restore),
                  onSelected: (action) => switch (action) {
                    _Safety.save => _backUp(),
                    _Safety.restore => _restore(),
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: _Safety.save,
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.save_outlined),
                        title: const Text('Yedekle'),
                        subtitle: Text(
                          _lastBackup == null
                              ? 'Henüz yedek alınmadı'
                              : 'Son yedek: ${formatDate(_lastBackup!)}',
                        ),
                      ),
                    ),
                    const PopupMenuItem(
                      value: _Safety.restore,
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.settings_backup_restore),
                        title: Text('Yedekten geri yükle'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
      floatingActionButton: choosing
          ? null
          : FloatingActionButton(
              onPressed: _scanning ? null : () => _start(_Tool.scan),
              tooltip: 'Belge tara',
              child: const Icon(Icons.photo_camera_outlined),
            ),
      body: Column(
        children: [
          // Leaves room for the search results above the keyboard.
          if (!choosing && MediaQuery.viewInsetsOf(context).bottom == 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final tool in _Tool.values)
                    Expanded(
                      child: _ToolButton(
                        tool: tool,
                        onTap: _scanning ? null : () => _start(tool),
                      ),
                    ),
                ],
              ),
            ),
          if (_progress case final progress?) ...[
            const LinearProgressIndicator(),
            Padding(padding: const EdgeInsets.all(8), child: Text(progress)),
          ],
          // The key keeps the search field while the rows above come and go.
          Expanded(key: const ValueKey('list'), child: _body()),
        ],
      ),
    );
  }

  /// The documents that the search leaves over.
  List<ScannedDocument> get _matches {
    final key = searchKey(_query.trim());
    return [
      for (final document in _documents ?? const <ScannedDocument>[])
        if (searchKey(document.name).contains(key)) document,
    ];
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
    final matches = _matches;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 16, right: 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Son belgeler',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              if (_chosen == null)
                TextButton.icon(
                  onPressed: () => setState(() => _chosen = {}),
                  icon: const Icon(Icons.check_box_outlined),
                  label: const Text('Seç'),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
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
    final chosen = _chosen;
    return ListTile(
      key: ValueKey(document.directory.path),
      contentPadding: const EdgeInsets.only(left: 16, right: 4),
      leading: _Thumbnail(path: document.pagePaths.firstOrNull),
      title: Text(document.name, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        '${formatDate(document.createdAt)} · '
        '${document.pagePaths.length} sayfa',
      ),
      selected: chosen?.contains(document.directory.path) ?? false,
      onTap: () => chosen == null ? _open(document) : _choose(document),
      onLongPress: () => _choose(document),
      trailing: chosen != null
          ? Checkbox(
              value: chosen.contains(document.directory.path),
              onChanged: (_) => _choose(document),
            )
          : PopupMenuButton<_Action>(
              onSelected: (action) => _run(action, document),
              itemBuilder: (_) => const [
                PopupMenuItem(value: _Action.text, child: Text('Metne çevir')),
                PopupMenuItem(value: _Action.share, child: Text('Paylaş')),
                PopupMenuItem(
                  value: _Action.rename,
                  child: Text('Yeniden adlandır'),
                ),
                PopupMenuItem(value: _Action.delete, child: Text('Sil')),
              ],
            ),
    );
  }
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({required this.tool, required this.onTap});

  final _Tool tool;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Semantics(
      button: true,
      enabled: onTap != null,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            children: [
              Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  color: colors.primaryContainer,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Icon(
                  tool.icon,
                  size: 30,
                  color: colors.onPrimaryContainer,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                tool.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelLarge,
              ),
            ],
          ),
        ),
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
