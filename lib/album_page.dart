import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'document_store.dart';
import 'gallery.dart';
import 'photo_album.dart';
import 'photo_page.dart';
import 'print_fixer.dart';
import 'share.dart';

/// Opens the camera to add photos to [album], or to a new one that [openAlbum]
/// makes. Ends with the album, or null when there is none.
typedef TakePhotosFunction = Future<ScannedDocument?> Function(
  BuildContext context,
  DocumentStore store,
  Future<ScannedDocument> Function() openAlbum, {
  ScannedDocument? album,
});

Future<ScannedDocument?> takePhotosOnPhone(
  BuildContext context,
  DocumentStore store,
  Future<ScannedDocument> Function() openAlbum, {
  ScannedDocument? album,
}) => Navigator.of(context).push(
  MaterialPageRoute<ScannedDocument>(
    builder: (_) => PhotoPage(openAlbum: openAlbum, store: store, album: album),
  ),
);

typedef NewAlbum = ({String name, int? year, PrintSize size});

/// Asks for what all photos of a new album have in common.
class NewAlbumDialog extends StatefulWidget {
  const NewAlbumDialog({super.key, required this.name});

  final String name;

  @override
  State<NewAlbumDialog> createState() => _NewAlbumDialogState();
}

class _NewAlbumDialogState extends State<NewAlbumDialog> {
  late final _name = TextEditingController(
    text: widget.name,
  )..selection = TextSelection(baseOffset: 0, extentOffset: widget.name.length);
  final _year = TextEditingController();
  var _size = PrintSize.small;
  String? _wrongYear;

  @override
  void dispose() {
    _name.dispose();
    _year.dispose();
    super.dispose();
  }

  void _done() {
    final typed = _year.text.trim();
    final year = int.tryParse(typed);
    if (typed.isNotEmpty &&
        (year == null || year < 1840 || year > DateTime.now().year)) {
      setState(() => _wrongYear = 'Dört rakam yaz, örneğin 1985');
      return;
    }
    final name = _name.text.trim();
    Navigator.pop<NewAlbum>(context, (
      name: name.isEmpty ? widget.name : name,
      year: year,
      size: _size,
    ));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Yeni fotoğraf albümü'),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _name,
          maxLength: 60,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'Albüm adı'),
        ),
        TextField(
          key: const ValueKey('year'),
          controller: _year,
          keyboardType: TextInputType.number,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(4),
          ],
          decoration: InputDecoration(
            labelText: 'Yaklaşık yıl (istersen)',
            errorText: _wrongYear,
          ),
        ),
        const SizedBox(height: 16),
        const Text('Fotoğrafların boyu'),
        const SizedBox(height: 8),
        SizeChoice(
          size: _size,
          onChoose: (size) => setState(() => _size = size),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Vazgeç'),
      ),
      FilledButton(onPressed: _done, child: const Text('Çekmeye başla')),
    ],
  );
}

class SizeChoice extends StatelessWidget {
  const SizeChoice({super.key, required this.size, required this.onChoose});

  final PrintSize size;
  final ValueChanged<PrintSize> onChoose;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Wrap(
        spacing: 8,
        children: [
          for (final other in PrintSize.values)
            ChoiceChip(
              label: Text(other.label),
              selected: other == size,
              showCheckmark: false,
              onSelected: (_) => onChoose(other),
            ),
        ],
      ),
      const SizedBox(height: 4),
      Text(
        size == PrintSize.own
            ? 'Her fotoğraf kendi biçiminde kalır, hiç kesilmez.'
            : 'Hepsi aynı boyda olur, beyaz boşluk kalmaz. Oranı biraz farklı '
                  'olanın kenarından ince bir şerit kesilir, çok farklı olan '
                  'kendi biçiminde kalır.',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ],
  );
}

/// The photos of an album next to each other.
class AlbumPage extends StatefulWidget {
  const AlbumPage({
    super.key,
    required this.document,
    required this.store,
    required this.sharing,
    required this.gallery,
    required this.takePhotos,
  });

  final ScannedDocument document;
  final DocumentStore store;
  final Sharing sharing;
  final Gallery gallery;
  final TakePhotosFunction takePhotos;

  @override
  State<AlbumPage> createState() => _AlbumPageState();
}

class _AlbumPageState extends State<AlbumPage> {
  late ScannedDocument _document = widget.document;

  /// What is going on now, with the part that is done.
  ({String text, double done})? _progress;

  PhotoAlbum get _album => _document.album!;

  int get _unsaved => _album.photos.where((photo) => !photo.isInGallery).length;

  int get _doubtful => _album.photos.where((photo) => !photo.sure).length;

  void _notify(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _guard(Future<void> Function() action, String message) async {
    try {
      await action();
    } catch (error, stack) {
      debugPrint('$message $error\n$stack');
      _notify(message);
    }
  }

  Future<void> _takeMore() async {
    final document = await widget.takePhotos(
      context,
      widget.store,
      () async => _document,
      album: _document,
    );
    if (document != null && mounted) setState(() => _document = document);
  }

  Future<void> _saveToGallery() async {
    if (_progress != null) return;
    final waiting = [
      for (final (index, photo) in _album.photos.indexed)
        if (!photo.isInGallery) (index, photo),
    ];
    if (waiting.isEmpty) return;
    var saved = 0;
    Object? problem;
    try {
      for (final (index, photo) in waiting) {
        if (!mounted) return;
        setState(
          () => _progress = (
            text: 'Galeriye kaydediliyor: ${saved + 1} / ${waiting.length}',
            done: saved / waiting.length,
          ),
        );
        final place = await widget.gallery.save(
          _document.finishedOf(photo),
          album: _document.name,
          name: '${_document.name} ${(index + 1).toString().padLeft(3, '0')}',
          instead: photo.gallery,
        );
        final noted = await widget.store.noteInGallery(_document, photo, place);
        saved++;
        if (!mounted) return;
        setState(() => _document = noted);
      }
    } catch (error, stack) {
      debugPrint('Not in the gallery: $error\n$stack');
      problem = error;
    }
    if (!mounted) return;
    setState(() => _progress = null);
    _notify(
      problem == null
          ? '$saved fotoğraf galeriye kaydedildi. '
                'Galeride "${_document.name}" albümünde.'
          : Gallery.isDenied(problem)
          ? 'Galeriye kaydetmek için izin gerekiyor. İzni telefonun '
                'ayarlarından da verebilirsin.'
          : '$saved fotoğraf kaydedildi, sonra durdu. Telefonda boş yer '
                'olduğundan emin ol ve yeniden dene.',
    );
  }

  Future<void> _changeSize() async {
    final size = await showDialog<PrintSize>(
      context: context,
      builder: (_) => _SizeDialog(size: _album.size),
    );
    // The same size again also brings photos of an older version up to date.
    if (size == null || !mounted) return;
    final count = _album.photos.length;
    void show(int done) {
      if (!mounted) return;
      setState(
        () => _progress = (
          text: 'Boy değiştiriliyor: $done / $count',
          done: count == 0 ? 0 : done / count,
        ),
      );
    }

    show(0);
    await _guard(() async {
      final changed = await widget.store.resizeAlbum(
        _document,
        size,
        onDone: show,
      );
      if (mounted) setState(() => _document = changed);
    }, 'Boy değiştirilemedi. Telefonda boş yer olduğundan emin ol.');
    if (mounted) setState(() => _progress = null);
  }

  Future<void> _openPhoto(int index) async {
    final changed = await Navigator.of(context).push(
      MaterialPageRoute<ScannedDocument>(
        builder: (_) => AlbumPhotoPage(
          document: _document,
          store: widget.store,
          start: index,
        ),
      ),
    );
    if (changed != null && mounted) setState(() => _document = changed);
  }

  @override
  Widget build(BuildContext context) {
    final photos = _album.photos;
    final busy = _progress != null;
    return PopScope(
      // The photos are being written anew.
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          title: Text(_document.name),
          actions: [
            IconButton(
              onPressed: busy || photos.isEmpty
                  ? null
                  : () => _guard(
                      () => widget.sharing.images(_document),
                      'Fotoğraflar paylaşılamadı.',
                    ),
              tooltip: 'Paylaş',
              icon: const Icon(Icons.share_outlined),
            ),
            PopupMenuButton<void>(
              enabled: !busy,
              itemBuilder: (_) => [
                PopupMenuItem(
                  onTap: _changeSize,
                  child: Text('Boyu değiştir (${_album.size.label})'),
                ),
              ],
            ),
          ],
        ),
        body: Column(
          children: [
            if (_doubtful > 0 && !busy)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(
                  '$_doubtful fotoğrafın kenarlarını kontrol et. '
                  'Sarı işaretli olanlara dokun.',
                ),
              ),
            if (_progress case final progress?) ...[
              LinearProgressIndicator(value: progress.done),
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(progress.text),
              ),
            ],
            Expanded(
              child: photos.isEmpty
                  ? const Center(child: Text('Bu albümde fotoğraf yok.'))
                  : GridView.builder(
                      padding: const EdgeInsets.all(8),
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 160,
                            mainAxisSpacing: 8,
                            crossAxisSpacing: 8,
                          ),
                      itemCount: photos.length,
                      itemBuilder: (_, index) => _tile(index, busy),
                    ),
            ),
          ],
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Row(
              spacing: 12,
              children: [
                Expanded(
                  flex: 2,
                  child: OutlinedButton.icon(
                    onPressed: busy ? null : _takeMore,
                    icon: const Icon(Icons.photo_camera_outlined),
                    label: const Text('Devam et'),
                  ),
                ),
                Expanded(
                  flex: 3,
                  child: FilledButton.icon(
                    onPressed: busy || _unsaved == 0 ? null : _saveToGallery,
                    icon: Icon(
                      photos.isNotEmpty && _unsaved == 0
                          ? Icons.check
                          : Icons.save_alt,
                    ),
                    label: Text(
                      photos.isNotEmpty && _unsaved == 0
                          ? 'Galeride'
                          : 'Galeriye kaydet ($_unsaved)',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tile(int index, bool busy) {
    final path = _document.pagePaths[index];
    final sure = _album.photos[index].sure;
    return Semantics(
      button: true,
      label: sure
          ? 'Fotoğraf ${index + 1}'
          : 'Fotoğraf ${index + 1}, kenarlarını kontrol et',
      child: InkWell(
        key: ValueKey(path),
        onTap: busy ? null : () => _openPhoto(index),
        child: ColoredBox(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image.file(
                  File(path),
                  fit: BoxFit.contain,
                  cacheWidth: 360,
                  errorBuilder: (_, _, _) =>
                      const Icon(Icons.broken_image_outlined),
                ),
                if (!sure)
                  const Align(
                    alignment: Alignment.topRight,
                    child: CircleAvatar(
                      radius: 14,
                      backgroundColor: Color(0xFFFFB300),
                      foregroundColor: Colors.black,
                      child: Icon(Icons.crop, size: 18),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SizeDialog extends StatefulWidget {
  const _SizeDialog({required this.size});

  final PrintSize size;

  @override
  State<_SizeDialog> createState() => _SizeDialogState();
}

class _SizeDialogState extends State<_SizeDialog> {
  late var _size = widget.size;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Fotoğrafların boyu'),
    content: SizeChoice(
      size: _size,
      onChoose: (size) => setState(() => _size = size),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Vazgeç'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _size),
        child: const Text('Değiştir'),
      ),
    ],
  );
}

/// One photo of an album, to turn it, to compare its colours with those on the
/// paper, or to delete it. Swipe for the next one.
class AlbumPhotoPage extends StatefulWidget {
  const AlbumPhotoPage({
    super.key,
    required this.document,
    required this.store,
    required this.start,
  });

  final ScannedDocument document;
  final DocumentStore store;
  final int start;

  @override
  State<AlbumPhotoPage> createState() => _AlbumPhotoPageState();
}

class _AlbumPhotoPageState extends State<AlbumPhotoPage> {
  late ScannedDocument _document = widget.document;
  late int _index = widget.start;
  late final _pages = PageController(initialPage: widget.start);
  final _zoom = TransformationController();
  int _fingers = 0;
  bool _enlarged = false;
  bool _busy = false;

  AlbumPhoto get _photo => _document.album!.photos[_index];

  @override
  void initState() {
    super.initState();
    _zoom.addListener(() {
      final enlarged = _zoom.value.getMaxScaleOnAxis() > 1.01;
      if (enlarged != _enlarged) setState(() => _enlarged = enlarged);
    });
  }

  @override
  void dispose() {
    _pages.dispose();
    _zoom.dispose();
    super.dispose();
  }

  Future<void> _change(
    Future<ScannedDocument> Function() change,
    String message,
  ) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final changed = await change();
      if (!mounted) return;
      if (changed.album!.photos.isEmpty) {
        Navigator.pop(context, changed);
        return;
      }
      _zoom.value = Matrix4.identity();
      setState(() {
        _document = changed;
        _index = _index.clamp(0, changed.album!.photos.length - 1);
      });
    } catch (error, stack) {
      debugPrint('$message $error\n$stack');
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _correct() async {
    final photo = _photo;
    final corners = await correctCorners(context, _document, photo);
    if (corners == null || !mounted) return;
    await _change(
      () => widget.store.changePhoto(_document, photo, corners: corners),
      'Kenarlar değiştirilemedi.',
    );
  }

  Future<void> _delete() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Fotoğraf silinsin mi?'),
        content: Text(
          _photo.gallery == null
              ? 'Bu fotoğraf kalıcı olarak silinecek.'
              : 'Bu fotoğraf albümden silinecek. Galerideki kopyası kalır.',
        ),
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
    if (sure != true) return;
    await _change(
      () => widget.store.removePhoto(_document, _photo),
      'Fotoğraf silinemedi.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final count = _document.album!.photos.length;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && !_busy) Navigator.pop(context, _document);
      },
      child: Scaffold(
        appBar: AppBar(title: Text('${_index + 1} / $count')),
        body: Column(
          children: [
            SizedBox(
              height: 4,
              child: _busy ? const LinearProgressIndicator() : null,
            ),
            Expanded(
              child: Listener(
                onPointerDown: (_) => setState(() => _fingers++),
                onPointerUp: (_) => setState(() => _fingers--),
                onPointerCancel: (_) => setState(() => _fingers--),
                child: PageView.builder(
                  controller: _pages,
                  // Zooming and leafing need the same finger movements.
                  physics: _enlarged || _fingers > 1 || _busy
                      ? const NeverScrollableScrollPhysics()
                      : null,
                  onPageChanged: (index) {
                    _zoom.value = Matrix4.identity();
                    setState(() => _index = index);
                  },
                  itemCount: count,
                  itemBuilder: (_, index) => InteractiveViewer(
                    transformationController: index == _index ? _zoom : null,
                    panEnabled: _enlarged,
                    maxScale: 6,
                    child: Center(
                      child: Image.file(
                        File(_document.pagePaths[index]),
                        key: ValueKey(_document.pagePaths[index]),
                        gaplessPlayback: true,
                        errorBuilder: (_, _, _) =>
                            const Icon(Icons.broken_image_outlined, size: 64),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                IconButton(
                  onPressed: _busy
                      ? null
                      : () => _change(
                          () => widget.store.changePhoto(
                            _document,
                            _photo,
                            turns: _photo.turns + 1,
                          ),
                          'Fotoğraf döndürülemedi.',
                        ),
                  tooltip: 'Sağa döndür',
                  icon: const Icon(Icons.rotate_right),
                ),
                IconButton(
                  onPressed: _busy ? null : _correct,
                  tooltip: 'Kenarları düzelt',
                  icon: Badge(
                    isLabelVisible: !_photo.sure,
                    backgroundColor: const Color(0xFFFFB300),
                    child: const Icon(Icons.crop),
                  ),
                ),
                Expanded(
                  child: Center(
                    // Otherwise the bar takes the whole screen.
                    heightFactor: 1,
                    child: FilterChip(
                      label: const Text('Renkleri canlandır'),
                      selected: !_photo.plain,
                      onSelected: _busy
                          ? null
                          : (on) => _change(
                              () => widget.store.changePhoto(
                                _document,
                                _photo,
                                plain: !on,
                              ),
                              'Renkler değiştirilemedi.',
                            ),
                    ),
                  ),
                ),
                IconButton(
                  onPressed: _busy ? null : _delete,
                  tooltip: 'Sil',
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
