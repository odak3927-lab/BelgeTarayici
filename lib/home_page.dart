import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'album_page.dart';
import 'arrange_page.dart';
import 'backup.dart';
import 'card_page.dart';
import 'document_order.dart';
import 'document_page.dart';
import 'document_store.dart';
import 'export.dart';
import 'folder_dialogs.dart';
import 'gallery.dart';
import 'name_dialog.dart';
import 'night.dart';
import 'ocr.dart';
import 'pdf_import.dart';
import 'photo_album.dart';
import 'received_files.dart';
import 'scanner.dart';
import 'share.dart';
import 'text_page.dart';
import 'text_search.dart';

enum _Safety { night, save, restore }

enum _Action { text, share, move, rename, delete }

enum _Source { gallery, pdf }

enum _FolderAction { rename, dissolve }

/// The large buttons at the top of the home screen.
enum _Tool {
  scan('Tara', Icons.document_scanner_outlined),
  card('Kimlik', Icons.badge_outlined),
  photo('Fotoğraf', Icons.photo_camera_back_outlined),
  text('Metin', Icons.text_snippet_outlined),
  bring('İçe aktar', Icons.file_open_outlined);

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
    required this.gallery,
    required this.takePhotos,
    required this.importPdf,
    required this.inbox,
  });

  final String version;
  final DocumentStore store;
  final ScanFunction scan;
  final CaptureCardFunction captureCard;
  final Sharing sharing;
  final ReadPageFunction readPage;
  final Backup backup;
  final Gallery gallery;
  final TakePhotosFunction takePhotos;
  final ImportPdfFunction importPdf;
  final Inbox inbox;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  /// All documents, in the order the user has chosen.
  List<ScannedDocument>? _documents;
  ListLook _look = defaultLook;
  final _search = TextEditingController();
  bool _scanning = false;

  /// What the user is waiting for, shown above the list.
  String? _progress;
  DateTime? _lastBackup;

  /// The folder that is open, or null for all documents.
  String? _folder;

  /// Folders without documents. They last until the app is closed.
  final _emptyFolders = <String>{};

  /// The pages' text of every document, by its directory.
  final _texts = <String, List<String>>{};

  /// Documents whose text could not be read; not tried again for now.
  final _unreadable = <String>{};

  /// The pages read so far of the document that is being read for the search.
  var _partial = (path: '', pages: <PageText>[]);
  bool _reading = false;

  /// Whether another page of the app covers this one.
  bool _covered = false;
  late final AppLifecycleListener _lifecycle;

  /// Folders of the documents ticked for deleting; null when not choosing.
  Set<String>? _chosen;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _readForSearch);
    _guard(() async {
      _look = await widget.store.listLook();
      await _reload();
    }, 'Taramalar okunamadı.').then((_) => _receive());
    widget.inbox.listen(_receive);
  }

  /// Takes in what another app has sent. Waits while something else is saved.
  Future<void> _receive() async {
    if (_scanning || !mounted) return;
    try {
      if (await widget.inbox.waiting() == 0) return;
    } catch (error) {
      return debugPrint('Nothing can be received: $error');
    }
    if (_scanning || !mounted) return;
    // The progress above the list cannot be seen from another page.
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) {
      _notify('Gönderilen dosya alınıyor…');
    }
    final added = <ScannedDocument>[];
    await _busyWith('Gönderilen dosya alınıyor…', () async {
      final files = await widget.inbox.take();
      final problems = <String>{
        if (files.unreadable > 0)
          'Gönderilen dosya açılamadı. Yalnızca resim ve PDF alınabilir.',
      };
      try {
        if (files.images.isNotEmpty) {
          added.add(
            await _save((pdfPath: null, pagePaths: files.images), card: false),
          );
        }
        for (final file in files.pdfs) {
          try {
            added.add(
              await _keepPdf(await widget.inbox.openPdf(file, _onPage)),
            );
          } on PdfImportProblem catch (problem) {
            problems.add(problem.message);
          }
        }
      } finally {
        _discard(files.folder);
      }
      if (problems.isNotEmpty) _notify(problems.join('\n'));
    }, 'Gönderilen dosya alınamadı. Telefonda boş yer olduğundan emin ol.');
    if (!mounted) return;
    if (added.length == 1) await _open(added.single);
    if (added.length > 1) _notify('${added.length} belge listeye eklendi.');
  }

  /// Shows the list in another way and remembers that.
  Future<void> _changeLook(ListLook look) async {
    setState(() {
      _look = look;
      if (_documents case final documents?) {
        // A copy, because _reload may be going through the old one.
        _documents = [...documents];
        sortDocuments(_documents!, look.order);
      }
    });
    try {
      await widget.store.saveListLook(look);
    } catch (error) {
      // Only the next start of the app will not know it.
      debugPrint('The look of the list was not kept: $error');
    }
  }

  @override
  void dispose() {
    widget.inbox.stopListening();
    _lifecycle.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final documents = await widget.store.list();
    final lastBackup = await widget.store.lastBackup();
    if (!mounted) return;
    setState(() {
      sortDocuments(documents, _look.order);
      _documents = documents;
      _lastBackup = lastBackup;
      final folders = {for (final document in documents) document.folder};
      _emptyFolders.removeAll(folders);
      // The open folder stays when its last document has left it.
      if (_folder case final open? when !folders.contains(open)) {
        _emptyFolders.add(open);
      }
    });
    for (final document in documents) {
      final path = document.directory.path;
      if (_texts.containsKey(path)) continue;
      // Nothing to read in photos; only their album's name counts.
      if (document.isAlbum) {
        _texts[path] = const [];
        continue;
      }
      final text = await widget.store.searchText(document);
      if (text != null) _texts[path] = text;
    }
    if (!mounted) return;
    setState(() {});
    unawaited(_readForSearch());
  }

  /// Documents that a search cannot look into yet.
  List<ScannedDocument> get _unread => [
    for (final document in _documents ?? const <ScannedDocument>[])
      if (!_texts.containsKey(document.directory.path) &&
          !_unreadable.contains(document.directory.path))
        document,
  ];

  /// Reads the text of documents that have none yet, page by page, while the
  /// user does nothing that needs the phone's power. Goes on where it stopped.
  Future<void> _readForSearch() async {
    if (_reading) return;
    _reading = true;
    try {
      while (true) {
        final document = _unread.firstOrNull;
        if (document == null) return;
        final path = document.directory.path;
        try {
          if (_partial.path != document.pdfPath) {
            _partial = (path: document.pdfPath, pages: []);
          }
          final pages = _partial.pages;
          while (pages.length < document.pagePaths.length) {
            final state = WidgetsBinding.instance.lifecycleState;
            if (!mounted ||
                _scanning ||
                _covered ||
                (state != null && state != AppLifecycleState.resumed)) {
              return;
            }
            final page = await widget.readPage(
              document.pagePaths[pages.length],
            );
            // It is worth another try after the next start.
            if (page.problem != null) _unreadable.add(path);
            pages.add(page);
            // The pages may be changing just now.
            if (!mounted || _covered) return;
          }
          if (!_unreadable.contains(path)) {
            await widget.store.saveText(
              document,
              [for (final page in pages) page.text],
              [for (final page in pages) page.lines],
            );
          }
          _texts[path] = [for (final page in pages) page.text];
        } catch (error) {
          debugPrint('Reading for the search failed: $error');
          _unreadable.add(path);
        }
        if (!mounted) return;
        setState(() {});
      }
    } finally {
      _reading = false;
    }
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
                'sayfanın fotoğrafını çek ve İçe aktar düğmesiyle ekle.';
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

  /// Asks for a new album and opens the camera for it.
  Future<void> _startAlbum() async {
    final wish = await showDialog<NewAlbum>(
      context: context,
      builder: (_) =>
          NewAlbumDialog(name: defaultName(DateTime.now(), 'Fotoğraflar')),
    );
    if (wish == null || !mounted) return;
    _covered = true;
    final album = await widget.takePhotos(
      context,
      widget.store,
      () => widget.store.createAlbum(
        name: wish.name,
        album: PhotoAlbum(size: wish.size, year: wish.year),
        folder: _folder,
      ),
    );
    _covered = false;
    await _guard(_reload, 'Taramalar okunamadı.');
    if (album != null && album.pagePaths.isNotEmpty && mounted) {
      await _open(album);
    }
  }

  Future<_Source?> _askForSource() => showModalBottomSheet<_Source>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Galeriden resim'),
            subtitle: const Text(
              'Seçtiğin resimler bir belge olur, sayfaları düzeltilir.',
            ),
            onTap: () => Navigator.pop(context, _Source.gallery),
          ),
          ListTile(
            leading: const Icon(Icons.picture_as_pdf_outlined),
            title: const Text('PDF dosyası'),
            subtitle: const Text(
              'Telefondaki bir PDF listeye eklenir, içi değişmez.',
            ),
            onTap: () => Navigator.pop(context, _Source.pdf),
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );

  Future<void> _importPdf() async {
    ScannedDocument? added;
    await _busyWith('PDF alınıyor…', () async {
      try {
        final pdf = await widget.importPdf(_onPage);
        if (pdf != null) added = await _keepPdf(pdf);
      } on PdfImportProblem catch (problem) {
        _notify(problem.message);
      }
    }, 'PDF alınamadı. Telefonda boş yer olduğundan emin ol.');
    if (added case final document? when mounted) await _open(document);
  }

  void _onPage(int done, int all) {
    if (!mounted) return;
    setState(() => _progress = 'PDF alınıyor: ${done + 1} / $all sayfa');
  }

  Future<ScannedDocument> _keepPdf(ImportedPdf pdf) async {
    try {
      final document = await widget.store.importPdf(
        pdfPath: pdf.pdfPath,
        pagePaths: pdf.pagePaths,
        name: pdf.name,
        folder: _folder,
      );
      await _reload();
      return document;
    } finally {
      _discard(pdf.folder);
    }
  }

  void _discard(Directory folder) =>
      unawaited(folder.delete(recursive: true).then((_) {}, onError: (_) {}));

  /// Saves [result] and corrects its pages.
  Future<ScannedDocument> _save(ScanResult result, {required bool card}) async {
    // Saved before it is corrected, so the scan is safe whatever happens.
    var document = await widget.store.add(
      pdfPath: result.pdfPath,
      pagePaths: result.pagePaths,
      title: card ? 'Kimlik' : 'Tarama',
      folder: _folder,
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
    return document;
  }

  Future<void> _start(_Tool tool) async {
    if (_scanning) return;
    if (tool == _Tool.photo) return _startAlbum();
    if (tool == _Tool.bring) {
      final source = await _askForSource();
      if (source == null || !mounted || _scanning) return;
      if (source == _Source.pdf) return _importPdf();
    }
    setState(() => _scanning = true);
    try {
      final result = await switch (tool) {
        _Tool.scan || _Tool.text => _capture(ScanKind.document),
        _Tool.card => _captureCard(),
        _Tool.bring => _capture(ScanKind.gallery),
        _Tool.photo => throw StateError('Has a way of its own'),
      };
      if (result == null) return;
      await _guard(() async {
        final document = await _save(result, card: tool == _Tool.card);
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
        unawaited(_readForSearch());
        unawaited(_receive());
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
    unawaited(_readForSearch());
    unawaited(_receive());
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

  Future<void> _open(
    ScannedDocument document, {
    int? startPage,
    String search = '',
  }) => _show(
    document,
    document.isAlbum
        ? AlbumPage(
            document: document,
            store: widget.store,
            sharing: widget.sharing,
            gallery: widget.gallery,
            takePhotos: widget.takePhotos,
          )
        : DocumentPage(
            document: document,
            store: widget.store,
            sharing: widget.sharing,
            readPage: widget.readPage,
            startPage: startPage,
            search: search,
          ),
  );

  Future<void> _openText(ScannedDocument document) => _show(
    document,
    TextPage(
      document: document,
      store: widget.store,
      sharing: widget.sharing,
      readPage: widget.readPage,
    ),
  );

  Future<void> _show(ScannedDocument document, Widget page) async {
    // A document that came in may lie over another page.
    final before = _covered;
    _covered = true;
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => page));
    _covered = before;
    // The user may have changed the pages, or had the text read.
    _texts.remove(document.directory.path);
    if (p.isWithin(document.directory.path, _partial.path)) {
      _partial = (path: '', pages: []);
    }
    await _guard(_reload, 'Taramalar okunamadı.');
  }

  Future<void> _makeTable(List<ScannedDocument> chosen) => _guard(() async {
    _covered = true;
    try {
      await openReceipts(
        context,
        chosen,
        widget.store,
        widget.sharing,
        widget.readPage,
      );
    } finally {
      _covered = false;
      unawaited(_reload());
    }
  }, 'Fiş tablosu açılamadı.');

  /// Makes one document of [chosen], page after page as they were ticked.
  Future<void> _merge(List<ScannedDocument> chosen) async {
    final folders = {for (final document in chosen) document.folder};
    _covered = true;
    final made = await Navigator.of(context).push(
      MaterialPageRoute<ScannedDocument>(
        builder: (_) {
          final pages = [
            for (final document in chosen)
              for (var i = 0; i < document.pagePaths.length; i++)
                (document: document, page: i),
          ];
          return ArrangePage(
            title: 'Birleştir',
            pages: pages,
            save: (order) => widget.store.combine(
              [for (final index in order) pages[index]],
              name: defaultName(DateTime.now(), 'Birleşik'),
              folder: folders.length == 1 ? folders.single : null,
            ),
          );
        },
      ),
    );
    _covered = false;
    if (made != null && mounted) setState(() => _chosen = null);
    await _guard(_reload, 'Taramalar okunamadı.');
    if (made == null || !mounted) return;
    _notify('Birleşik belge kaydedildi. Öbür belgeler de listede duruyor.');
    await _open(made);
  }

  /// The names of all folders in the order of the alphabet.
  List<String> get _folders {
    final names = {..._emptyFolders};
    for (final document in _documents ?? const <ScannedDocument>[]) {
      if (document.folder case final folder?) names.add(folder);
    }
    return names.toList()..sort((a, b) => searchKey(a).compareTo(searchKey(b)));
  }

  Future<void> _move(List<ScannedDocument> documents) async {
    final folder = await askForFolder(
      context,
      folders: _folders,
      offerNone: documents.any((document) => document.folder != null),
    );
    if (folder == null) return;
    if (mounted) setState(() => _chosen = null);
    await _moveAll(documents, folder.isEmpty ? null : folder);
  }

  Future<void> _moveAll(List<ScannedDocument> documents, String? folder) =>
      _guard(() async {
        try {
          for (final document in documents) {
            await widget.store.moveTo(document, folder);
          }
        } finally {
          await _reload();
        }
      }, 'Belgeler taşınamadı.');

  Future<void> _addFolder() async {
    final name = await askForFolderName(context, folders: _folders);
    if (name == null || !mounted) return;
    setState(() {
      if (!_folders.contains(name)) _emptyFolders.add(name);
      _folder = name;
    });
  }

  Future<void> _changeFolder(_FolderAction action) async {
    final old = _folder!;
    final inside = [
      for (final document in _documents!)
        if (document.folder == old) document,
    ];
    String? name;
    if (action == _FolderAction.rename) {
      name = await askForFolderName(
        context,
        folders: [..._folders]..remove(old),
        initialName: old,
      );
      if (name == null || name == old) return;
    } else if (inside.isNotEmpty &&
        !await _ask(
          'Klasör kaldırılsın mı?',
          'İçindeki ${inside.length} belge silinmez, "Tümü" listesinde kalır.',
          'Kaldır',
        )) {
      return;
    }
    await _moveAll(inside, name);
    if (!mounted) return;
    setState(() {
      _emptyFolders.remove(old);
      if (name != null && !_folders.contains(name)) _emptyFolders.add(name);
      _folder = name;
    });
  }

  Future<void> _rename(ScannedDocument document) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) =>
          NameDialog(title: 'Yeniden adlandır', initialName: document.name),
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
    () async {
      final albums = documents.where((document) => document.isAlbum).length;
      if (albums > 0 && documents.length > 1) {
        return _notify('Fotoğraf albümleri tek tek paylaşılır.');
      }
      if (albums > 0) return widget.sharing.images(documents.single);
      await sharePdfs(
        context,
        documents,
        widget.store,
        widget.sharing,
        widget.readPage,
      );
    },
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
      case _Action.move:
        _move([document]);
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
      // The back button ends choosing, then the search, then leaves the
      // folder, before it closes the app.
      canPop: !choosing && _search.text.isEmpty && _folder == null,
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        setState(() {
          if (_chosen != null) {
            _chosen = null;
          } else if (_search.text.isNotEmpty) {
            _search.clear();
          } else {
            _folder = null;
          }
        });
      },
      child: _screen(choosing),
    );
  }

  AppBar _choosingBar() {
    final byPath = {
      for (final document in _documents ?? const <ScannedDocument>[])
        document.directory.path: document,
    };
    // In the order in which they were ticked.
    final chosen = [for (final path in _chosen!) ?byPath[path]];
    final hasAlbum = chosen.any((document) => document.isAlbum);
    return AppBar(
      leading: IconButton(
        onPressed: () => setState(() => _chosen = null),
        tooltip: 'Vazgeç',
        icon: const Icon(Icons.close),
      ),
      title: Text(chosen.isEmpty ? 'Belge seç' : '${chosen.length} seçildi'),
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
        PopupMenuButton<void>(
          enabled: chosen.isNotEmpty,
          tooltip: 'Seçilenler menüsü',
          itemBuilder: (_) => [
            PopupMenuItem(
              onTap: () => _move(chosen),
              child: const Text('Klasöre taşı'),
            ),
            PopupMenuItem(
              enabled: chosen.length > 1 && !hasAlbum,
              onTap: () => _merge(chosen),
              child: const Text('Tek belgede birleştir'),
            ),
            PopupMenuItem(
              enabled: !hasAlbum,
              onTap: () => _makeTable(chosen),
              child: const Text('Fişleri tabloya aktar'),
            ),
          ],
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
                  tooltip: 'Yedek ve görünüm',
                  icon: const Icon(Icons.settings_outlined),
                  onSelected: (action) => switch (action) {
                    _Safety.night => Night.toggle(context),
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
                    PopupMenuItem(
                      value: _Safety.night,
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.dark_mode_outlined),
                        title: const Text('Gece görünümü'),
                        trailing: Night.of(context)
                            ? const Icon(Icons.check)
                            : null,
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

  List<String> get _words => searchWords(_search.text);

  /// The documents in the open folder. A search looks into all folders.
  List<ScannedDocument> get _matches {
    final words = _words;
    return [
      for (final document in _documents ?? const <ScannedDocument>[])
        if (words.isEmpty
            ? _folder == null || document.folder == _folder
            : hasWords(
                words,
                document.name,
                _texts[document.directory.path] ?? const [],
              ))
          document,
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
    final found = _matches;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 16, right: 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  // A search looks into all folders.
                  '${_words.isNotEmpty ? 'Bulunan' : _folder ?? 'Belgeler'} '
                  '(${found.length})',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              if (_folder != null && _chosen == null && _words.isEmpty)
                PopupMenuButton<_FolderAction>(
                  tooltip: 'Klasör menüsü',
                  icon: const Icon(Icons.edit_outlined),
                  onSelected: _changeFolder,
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: _FolderAction.rename,
                      child: Text('Klasörü yeniden adlandır'),
                    ),
                    PopupMenuItem(
                      value: _FolderAction.dissolve,
                      child: Text('Klasörü kaldır'),
                    ),
                  ],
                ),
              PopupMenuButton<DocumentOrder>(
                tooltip: 'Sırala',
                icon: const Icon(Icons.sort),
                initialValue: _look.order,
                onSelected: (order) =>
                    _changeLook((order: order, grid: _look.grid)),
                itemBuilder: (_) => [
                  for (final order in DocumentOrder.values)
                    CheckedPopupMenuItem(
                      value: order,
                      checked: order == _look.order,
                      child: Text(order.label),
                    ),
                ],
              ),
              // What a search has found is always a list, to show the words.
              if (_words.isEmpty)
                IconButton(
                  onPressed: () =>
                      _changeLook((order: _look.order, grid: !_look.grid)),
                  tooltip: _look.grid ? 'Liste görünümü' : 'Izgara görünümü',
                  icon: Icon(
                    _look.grid
                        ? Icons.view_list_outlined
                        : Icons.grid_view_outlined,
                  ),
                ),
              if (_chosen == null)
                IconButton(
                  onPressed: () => setState(() => _chosen = {}),
                  tooltip: 'Seç',
                  icon: const Icon(Icons.library_add_check_outlined),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: 'Belgelerin içinde ara',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      onPressed: () => setState(_search.clear),
                      icon: const Icon(Icons.close),
                      tooltip: 'Aramayı temizle',
                    ),
              border: const OutlineInputBorder(),
              isDense: true,
            ),
          ),
        ),
        if (_words.isEmpty)
          _FolderBar(
            folders: _folders,
            open: _folder,
            onOpen: (folder) => setState(() => _folder = folder),
            onAdd: _addFolder,
          )
        else if (_unread.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              '${_unread.length} belgenin yazısı henüz okunmadı, '
              'okundukça sonuçlara eklenir.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        Expanded(
          child: found.isEmpty
              ? _words.isEmpty
                    ? const _Message(
                        icon: Icons.folder_open_outlined,
                        text:
                            'Bu klasör boş.\nBurada taradıkların buraya '
                            'kaydedilir. Eski belgeleri "Klasöre taşı" ile '
                            'ekleyebilirsin.',
                      )
                    : const _Message(
                        icon: Icons.search_off,
                        text: 'Belgelerin adında ve içinde bulunamadı.',
                      )
              : _look.grid && _words.isEmpty
              ? _grid(found)
              : ListView.builder(
                  // Another order starts at the top again.
                  key: ValueKey(_look.order),
                  // Room for the scan button under the last row.
                  padding: const EdgeInsets.only(bottom: 96),
                  itemCount: found.length,
                  itemBuilder: (_, index) => _tile(found[index]),
                ),
        ),
      ],
    );
  }

  String _pageCount(ScannedDocument document) =>
      '${document.pagePaths.length} '
      '${document.isAlbum ? 'fotoğraf' : 'sayfa'}';

  Widget _grid(List<ScannedDocument> documents) => LayoutBuilder(
    builder: (context, constraints) {
      const side = 12.0, gap = 12.0;
      final columns = math.max(2, constraints.maxWidth ~/ 180);
      final width =
          (constraints.maxWidth - 2 * side - (columns - 1) * gap) / columns;
      return GridView.builder(
        key: ValueKey(_look.order),
        // Room for the scan button under the last row.
        padding: const EdgeInsets.fromLTRB(side, 4, side, 96),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          mainAxisSpacing: gap,
          crossAxisSpacing: gap,
          mainAxisExtent:
              width * _GridTile.pictureShape +
              _GridTile.textHeight(MediaQuery.textScalerOf(context)),
        ),
        itemCount: documents.length,
        itemBuilder: (_, index) {
          final document = documents[index];
          final chosen = _chosen?.contains(document.directory.path);
          return _GridTile(
            key: ValueKey(document.directory.path),
            document: document,
            details: [
              _pageCount(document),
              formatDate(document.createdAt).split(' ').first,
              if (_folder == null) ?document.folder,
            ].join(' · '),
            chosen: chosen ?? false,
            onTap: () => chosen == null ? _open(document) : _choose(document),
            onLongPress: () => _choose(document),
            button: _button(document),
          );
        },
      );
    },
  );

  /// The menu of [document], or its tick while choosing.
  Widget _button(ScannedDocument document) => _chosen != null
      ? Checkbox(
          value: _chosen!.contains(document.directory.path),
          onChanged: (_) => _choose(document),
        )
      : PopupMenuButton<_Action>(
          onSelected: (action) => _run(action, document),
          itemBuilder: (_) => [
            if (!document.isAlbum)
              const PopupMenuItem(
                value: _Action.text,
                child: Text('Metne çevir'),
              ),
            const PopupMenuItem(value: _Action.share, child: Text('Paylaş')),
            const PopupMenuItem(
              value: _Action.move,
              child: Text('Klasöre taşı'),
            ),
            const PopupMenuItem(
              value: _Action.rename,
              child: Text('Yeniden adlandır'),
            ),
            const PopupMenuItem(value: _Action.delete, child: Text('Sil')),
          ],
        );

  Widget _tile(ScannedDocument document) {
    final chosen = _chosen;
    final words = _words;
    final text = _texts[document.directory.path] ?? const [];
    final hit = words.isEmpty ? null : findInText(words, text);
    // Only when the text was kept page by page.
    final page = text.length == document.pagePaths.length ? hit?.page : null;
    final folder = _folder == null || words.isNotEmpty ? document.folder : null;
    final details = [
      formatDate(document.createdAt),
      _pageCount(document),
      ?folder,
    ].join(' · ');
    return ListTile(
      key: ValueKey(document.directory.path),
      contentPadding: const EdgeInsets.only(left: 16, right: 4),
      leading: _Thumbnail(path: document.pagePaths.firstOrNull),
      title: Text(document.name, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: hit == null
          ? Text(details)
          : Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: '$details\n'),
                  if (page != null && document.pagePaths.length > 1)
                    TextSpan(text: 'Sayfa ${page + 1}: '),
                  ..._marked(hit, Theme.of(context).colorScheme.primary),
                ],
              ),
            ),
      selected: chosen?.contains(document.directory.path) ?? false,
      onTap: () => chosen == null
          ? _open(document, startPage: page, search: _search.text)
          : _choose(document),
      onLongPress: () => _choose(document),
      trailing: _button(document),
    );
  }
}

/// The snippet with the found words standing out.
List<TextSpan> _marked(TextHit hit, Color color) {
  final style = TextStyle(color: color, fontWeight: FontWeight.bold);
  final spans = <TextSpan>[];
  var at = 0;
  for (final (:start, :end) in hit.marks) {
    spans
      ..add(TextSpan(text: hit.snippet.substring(at, start)))
      ..add(TextSpan(text: hit.snippet.substring(start, end), style: style));
    at = end;
  }
  return [...spans, TextSpan(text: hit.snippet.substring(at))];
}

/// The folders in a row, with all documents first.
class _FolderBar extends StatelessWidget {
  const _FolderBar({
    required this.folders,
    required this.open,
    required this.onOpen,
    required this.onAdd,
  });

  final List<String> folders;
  final String? open;
  final ValueChanged<String?> onOpen;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: Row(
      spacing: 8,
      children: [
        for (final folder in [null, ...folders])
          ChoiceChip(
            label: Text(folder ?? 'Tümü'),
            selected: folder == open,
            showCheckmark: false,
            onSelected: (_) => onOpen(folder),
          ),
        ActionChip(
          avatar: const Icon(Icons.create_new_folder_outlined),
          label: const Text('Yeni klasör'),
          onPressed: onAdd,
        ),
      ],
    ),
  );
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

/// A document in the grid: its first page large, the name below.
class _GridTile extends StatelessWidget {
  const _GridTile({
    super.key,
    required this.document,
    required this.details,
    required this.chosen,
    required this.onTap,
    required this.onLongPress,
    required this.button,
  });

  /// The height of the picture in parts of its width.
  static const pictureShape = 1.2;

  /// Two lines for the name and two for the details.
  static double textHeight(TextScaler scaler) =>
      math.max(48, scaler.scale(14) * 1.43 * 2) +
      scaler.scale(12) * 1.34 * 2 +
      12;

  final ScannedDocument document;
  final String details;
  final bool chosen;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final Widget button;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      color: chosen ? colors.primaryContainer : colors.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _Thumbnail(
                path: document.pagePaths.firstOrNull,
                large: true,
                // The heading tells pages apart, the middle photos.
                alignment: document.isAlbum
                    ? Alignment.center
                    : Alignment.topCenter,
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(left: 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      document.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                  button,
                ],
              ),
            ),
            SizedBox(
              height: MediaQuery.textScalerOf(context).scale(12) * 1.34 * 2 + 8,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text(
                  details,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Thumbnail extends StatelessWidget {
  const _Thumbnail({
    required this.path,
    this.large = false,
    this.alignment = Alignment.center,
  });

  final String? path;

  /// As wide as there is room, for the grid.
  final bool large;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    const placeholder = Icon(Icons.description_outlined);
    final path = this.path;
    return Container(
      width: large ? double.infinity : 44,
      height: large ? double.infinity : 56,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(large ? 12 : 4),
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: path == null
          ? placeholder
          : Image.file(
              File(path),
              fit: BoxFit.cover,
              alignment: alignment,
              cacheWidth: large ? 540 : 160,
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
