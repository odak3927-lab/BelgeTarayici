import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'arrange_page.dart';
import 'document_store.dart';
import 'export.dart';
import 'find_in_pages.dart';
import 'mark_page.dart';
import 'night.dart';
import 'ocr.dart';
import 'page_lines.dart';
import 'page_marks.dart';
import 'page_viewer.dart';
import 'password_dialog.dart';
import 'pick_pages.dart';
import 'share.dart';
import 'sign_page.dart';
import 'text_page.dart';

/// Shows a scan's pages one under the other; pinch to zoom.
class DocumentPage extends StatefulWidget {
  const DocumentPage({
    super.key,
    required this.document,
    required this.store,
    required this.sharing,
    required this.readPage,
    this.startPage,
    this.search = '',
  });

  final ScannedDocument document;
  final DocumentStore store;
  final Sharing sharing;
  final ReadPageFunction readPage;

  /// Where a search found something. Without it, the document opens where the
  /// user left it.
  final int? startPage;

  /// What was searched for in all documents, to go on with in this one.
  final String search;

  @override
  State<DocumentPage> createState() => _DocumentPageState();
}

class _DocumentPageState extends State<DocumentPage> {
  late ScannedDocument _document = widget.document;
  int _startPage = 0;

  /// False until it is known where to start and what is on the pages.
  bool _ready = false;
  Map<int, PageMarks> _marks = const {};

  /// The sizes of the pages with marks; the others are not needed.
  List<Size?> _sizes = const [];
  final _page = ValueNotifier(0);
  Timer? _noting;
  int _changes = 0;

  /// The lines and picture sizes of all pages while searching, else null.
  ({List<List<PageLine>> lines, List<Size?> sizes})? _searching;
  final _query = TextEditingController();
  List<PlaceHit> _hits = const [];
  int _hit = 0;

  @override
  void initState() {
    super.initState();
    _open();
    if (widget.search.trim().isEmpty) return;
    _goOnSearching();
  }

  Future<void> _open() async {
    final document = _document;
    final page = widget.startPage ?? await widget.store.lastPage(document);
    await _loadMarks();
    if (!mounted) return;
    setState(() {
      _page.value = _startPage = page.clamp(
        0,
        document.pagePaths.isEmpty ? 0 : document.pagePaths.length - 1,
      );
      _ready = true;
    });
  }

  Future<void> _loadMarks() async {
    final document = _document;
    final marks = await widget.store.savedMarks(document);
    final sizes = [
      for (final (index, path) in document.pagePaths.indexed)
        marks.containsKey(index) ? await widget.store.pageSize(path) : null,
    ];
    if (!mounted || document != _document) return;
    setState(() {
      _marks = marks;
      _sizes = sizes;
    });
  }

  /// Another document, or this one with other pages.
  Future<void> _change(ScannedDocument document, int page) async {
    _notePage();
    setState(() {
      _document = document;
      _page.value = _startPage = page;
      _marks = const {};
      _sizes = const [];
      _changes++;
    });
    await _loadMarks();
  }

  void _turned(int page) {
    _page.value = page;
    _noting?.cancel();
    _noting = Timer(const Duration(milliseconds: 400), _notePage);
  }

  /// Keeps the place, when it has changed since the last time.
  void _notePage() {
    if (_noting == null) return;
    _noting!.cancel();
    _noting = null;
    unawaited(widget.store.saveLastPage(_document, _page.value));
  }

  @override
  void dispose() {
    _notePage();
    _page.dispose();
    _query.dispose();
    super.dispose();
  }

  /// Without waiting for a reading; the search button does that.
  Future<void> _goOnSearching() async {
    final lines = await widget.store.savedLines(_document);
    if (lines == null || !mounted) return;
    _query.text = widget.search.trim();
    await _startSearch(lines);
  }

  Future<void> _openSearch() => _guard(() async {
    final lines = await linesOf(
      context,
      _document,
      widget.store,
      widget.readPage,
    );
    if (lines != null) await _startSearch(lines);
  }, 'Belgenin içinde aranamadı.');

  Future<void> _startSearch(List<List<PageLine>> lines) async {
    final sizes = await Future.wait(
      _document.pagePaths.map(widget.store.pageSize),
    );
    if (!mounted) return;
    setState(() => _searching = (lines: lines, sizes: sizes));
    _find();
  }

  void _find() => setState(() {
    final (:lines, :sizes) = _searching!;
    _hits = findPlaces(_query.text, lines, sizes);
    _hit = 0;
  });

  void _closeSearch() => setState(() {
    _searching = null;
    _query.clear();
    _hits = const [];
  });

  /// Goes to the next place, or back; after the last one comes the first.
  void _step(int by) => setState(() => _hit = (_hit + by) % _hits.length);

  AppBar _searchBar() => AppBar(
    leading: IconButton(
      onPressed: _closeSearch,
      tooltip: 'Aramayı kapat',
      icon: const Icon(Icons.arrow_back),
    ),
    titleSpacing: 0,
    title: TextField(
      controller: _query,
      autofocus: _query.text.isEmpty,
      onChanged: (_) => _find(),
      textInputAction: TextInputAction.search,
      decoration: const InputDecoration(
        hintText: 'Bu belgede ara',
        border: InputBorder.none,
      ),
    ),
    actions: [
      if (_query.text.isNotEmpty)
        IconButton(
          onPressed: () {
            _query.clear();
            _find();
          },
          tooltip: 'Yazıyı sil',
          icon: const Icon(Icons.close),
        ),
    ],
  );

  Widget _hitBar() {
    final some = _hits.isNotEmpty;
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                some
                    ? '${_hit + 1} / ${_hits.length} · '
                          'Sayfa ${_hits[_hit].page + 1}'
                    : _query.text.trim().length < 2
                    ? 'Aradığın kelimeyi yaz.'
                    : 'Bu belgede bulunamadı.',
              ),
            ),
            IconButton(
              onPressed: some ? () => _step(-1) : null,
              tooltip: 'Önceki',
              icon: const Icon(Icons.keyboard_arrow_up),
            ),
            IconButton(
              onPressed: some ? () => _step(1) : null,
              tooltip: 'Sonraki',
              icon: const Icon(Icons.keyboard_arrow_down),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pageNumber(int count) => Positioned(
    left: 12,
    bottom: 28,
    child: IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: .6),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: ValueListenableBuilder(
            valueListenable: _page,
            builder: (_, page, _) => Text(
              '${page + 1} / $count',
              style: const TextStyle(color: Colors.white),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _viewer(List<String> pages) {
    final marks = <int, List<Rect>>{};
    for (final hit in _hits) {
      (marks[hit.page] ??= []).addAll(hit.boxes);
    }
    final now = _hits.elementAtOrNull(_hit);
    return PageViewer(
      key: ValueKey((_document.directory.path, _changes)),
      pages: pages,
      startPage: _startPage.clamp(0, pages.length - 1),
      sizes: _searching?.sizes ?? _sizes,
      own: _marks,
      night: Night.of(context),
      onPage: _turned,
      marks: marks,
      target: now == null ? null : (page: now.page, place: now.boxes.first),
    );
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
    if (mounted) await _change(changed, _page.value);
  }

  Future<void> _sharePdf({String? password}) => _guard(
    () => sharePdfs(
      context,
      [_document],
      widget.store,
      widget.sharing,
      widget.readPage,
      password: password,
    ),
    'Belge paylaşılamadı.',
  );

  Future<void> _makeTable() => _guard(
    () => openReceipts(
      context,
      [_document],
      widget.store,
      widget.sharing,
      widget.readPage,
    ),
    'Fiş tablosu açılamadı.',
  );

  Future<void> _shareLocked() async {
    final password = await showDialog<String>(
      context: context,
      builder: (_) => const PasswordDialog(),
    );
    if (password != null && mounted) await _sharePdf(password: password);
  }

  Future<void> _arrange() async {
    final document = _document;
    final changed = await Navigator.of(context).push(
      MaterialPageRoute<ScannedDocument>(
        builder: (_) => ArrangePage(
          title: 'Sayfaları düzenle',
          pages: [
            for (var i = 0; i < document.pagePaths.length; i++)
              (document: document, page: i),
          ],
          warnOfLoss: true,
          save: (order) => widget.store.arrange(document, order),
        ),
      ),
    );
    if (changed == null || !mounted) return;
    // The files have the same names as before but show other pages.
    imageCache
      ..clear()
      ..clearLiveImages();
    await _change(changed, 0);
  }

  Future<void> _mark() async {
    final page = await Navigator.of(context).push(
      MaterialPageRoute<int>(
        builder: (_) => MarkPage(
          document: _document,
          store: widget.store,
          startPage: _page.value,
        ),
      ),
    );
    if (!mounted) return;
    await _loadMarks();
    if (page == null || page == _page.value || !mounted) return;
    setState(() {
      _startPage = page;
      _changes++;
    });
    _turned(page);
  }

  Future<void> _newPdf() async {
    final made = await Navigator.of(context).push(
      MaterialPageRoute<ScannedDocument>(
        builder: (_) => PickPages(
          document: _document,
          save: (pages) => widget.store.copyPages(_document, pages),
        ),
      ),
    );
    if (made == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Yeni PDF kaydedildi. Asıl belge de listede duruyor.'),
      ),
    );
    await _change(made, 0);
  }

  Future<void> _sign() async {
    final signed = await Navigator.of(context).push(
      MaterialPageRoute<PageRef>(
        builder: (_) => SignPage(document: _document, store: widget.store),
      ),
    );
    if (signed == null || !mounted) return;
    unawaited(_change(signed.document, signed.page));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'İmzalı kopya kaydedildi. İmzasız belge de listede duruyor.',
        ),
      ),
    );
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
    return PopScope(
      canPop: _searching == null,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _closeSearch();
      },
      child: Scaffold(
        appBar: _searching != null
            ? _searchBar()
            : AppBar(
                title: Text(_document.name),
                actions: [
                  if (pages.isNotEmpty)
                    IconButton(
                      onPressed: _openSearch,
                      tooltip: 'Belgede ara',
                      icon: const Icon(Icons.search),
                    ),
                  IconButton(
                    onPressed: _sharePdf,
                    tooltip: 'Paylaş',
                    icon: const Icon(Icons.share_outlined),
                  ),
                  PopupMenuButton<void>(
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        onTap: () => _guard(
                          () => shareImages(
                            _document,
                            widget.store,
                            widget.sharing,
                          ),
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
                      PopupMenuItem(
                        onTap: _shareLocked,
                        child: const Text('Şifreli PDF paylaş'),
                      ),
                      if (pages.isNotEmpty)
                        PopupMenuItem(
                          onTap: _makeTable,
                          child: const Text('Fiş tablosu yap'),
                        ),
                      if (pages.isNotEmpty)
                        PopupMenuItem(
                          onTap: _sign,
                          child: const Text('İmzala'),
                        ),
                      PopupMenuItem(
                        onTap: () => Night.toggle(context),
                        child: Row(
                          children: [
                            const Expanded(child: Text('Gece görünümü')),
                            if (Night.of(context)) const Icon(Icons.check),
                          ],
                        ),
                      ),
                      if (pages.length > 1)
                        PopupMenuItem(
                          onTap: _newPdf,
                          child: const Text('Seçilen sayfalardan yeni PDF'),
                        ),
                      if (pages.length > 1)
                        PopupMenuItem(
                          onTap: _arrange,
                          child: const Text('Sayfaları düzenle'),
                        ),
                      if (_document.hasFixed)
                        PopupMenuItem(
                          onTap: () => _guard(
                            _switchVersion,
                            'Görünüm değiştirilemedi.',
                          ),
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
        floatingActionButton: _searching != null
            ? null
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (pages.isNotEmpty) ...[
                    FloatingActionButton(
                      heroTag: 'mark',
                      onPressed: _ready ? _mark : null,
                      tooltip: 'Vurgula, çiz, not yaz',
                      child: const Icon(Icons.edit_outlined),
                    ),
                    const SizedBox(width: 12),
                  ],
                  FloatingActionButton.extended(
                    onPressed: _openText,
                    icon: const Icon(Icons.text_snippet_outlined),
                    label: const Text('Metne çevir'),
                  ),
                ],
              ),
        body: pages.isEmpty
            ? const Center(child: Text('Bu belgenin sayfaları bulunamadı.'))
            : Column(
                children: [
                  Expanded(
                    child: !_ready
                        ? const SizedBox.expand()
                        : Stack(
                            children: [
                              Positioned.fill(child: _viewer(pages)),
                              if (pages.length > 1 && _searching == null)
                                _pageNumber(pages.length),
                            ],
                          ),
                  ),
                  if (_searching != null) _hitBar(),
                ],
              ),
      ),
    );
  }
}
