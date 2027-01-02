import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'document_store.dart';
import 'night.dart';
import 'page_marks.dart';
import 'page_viewer.dart';

enum _MarkTool {
  marker('Vurgu', Icons.border_color_outlined, [
    Color(0xFFFFEE58),
    Color(0xFFA5E887),
    Color(0xFFFFA9C6),
    Color(0xFF90D5FF),
  ]),
  pen('Kalem', Icons.edit_outlined, [
    Color(0xFF1A3FBF),
    Color(0xFFD32F2F),
    Color(0xFF1B1B1B),
    Color(0xFF2E7D32),
  ]),
  note('Not', Icons.sticky_note_2_outlined, []),
  eraser('Silgi', Icons.auto_fix_normal_outlined, []);

  const _MarkTool(this.label, this.icon, this.colours);

  final String label;
  final IconData icon;
  final List<Color> colours;
}

/// Lets the user mark, draw and note on the pages of [document]. Every change is
/// saved at once. Closes with the page that was open last.
class MarkPage extends StatefulWidget {
  const MarkPage({
    super.key,
    required this.document,
    required this.store,
    this.startPage = 0,
  });

  final ScannedDocument document;
  final DocumentStore store;
  final int startPage;

  @override
  State<MarkPage> createState() => _MarkPageState();
}

class _MarkPageState extends State<MarkPage> {
  late int _page = widget.startPage;
  Map<int, PageMarks>? _marks;

  /// Null while it is looked up, and for a page that cannot be shown.
  Size? _size;

  /// Pages as they were before each change.
  final _before = <({int page, PageMarks marks})>[];
  var _tool = _MarkTool.marker;
  final _colour = <_MarkTool, int>{};
  final _zoom = TransformationController();
  bool _enlarged = false;

  final _fingers = <int>{};

  /// What the finger is drawing, from where it was put down.
  List<Offset>? _line;
  Offset _down = Offset.zero;
  bool _moved = false;

  /// The note under the finger, and where the finger holds it.
  ({int index, Offset hold})? _held;

  /// What the page looked like before the eraser was put down.
  PageMarks? _unerased;
  bool _asking = false;

  PageMarks get _now => _marks?[_page] ?? PageMarks.none;

  @override
  void initState() {
    super.initState();
    _zoom.addListener(() {
      final enlarged = _zoom.value.getMaxScaleOnAxis() > 1.01;
      if (enlarged != _enlarged) setState(() => _enlarged = enlarged);
    });
    _start();
  }

  @override
  void dispose() {
    _zoom.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final marks = await widget.store.savedMarks(widget.document);
    if (!mounted) return;
    setState(() => _marks = {...marks});
    await _measure();
  }

  Future<void> _measure() async {
    final page = _page;
    final size = await widget.store.pageSize(widget.document.pagePaths[page]);
    if (mounted && page == _page) setState(() => _size = size);
  }

  void _goTo(int page) {
    _drop();
    _zoom.value = Matrix4.identity();
    setState(() {
      _page = page;
      _size = null;
    });
    _measure();
  }

  Future<void> _saving = Future.value();

  void _save() {
    final marks = {..._marks!};
    _saving = _saving.then((_) async {
      try {
        await widget.store.saveMarks(widget.document, marks);
      } catch (error, stack) {
        debugPrint('Saving marks failed: $error\n$stack');
        if (!mounted) return;
        ScaffoldMessenger.of(context)
          ..removeCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text(
                'Notların kaydedilemedi. Telefonda boş yer olduğundan emin ol.',
              ),
            ),
          );
      }
    });
  }

  void _change(PageMarks marks, {PageMarks? from}) {
    _before.add((page: _page, marks: from ?? _now));
    setState(() => _marks![_page] = marks);
    _save();
  }

  void _undo() {
    final (:page, :marks) = _before.removeLast();
    if (page != _page) _goTo(page);
    setState(() => _marks![page] = marks);
    _save();
  }

  Future<void> _close() async {
    await _saving;
    if (mounted) Navigator.pop(context, _page);
  }

  Color get _ink => _tool.colours[_colour[_tool] ?? 0];

  MarkStroke? _stroke(List<Offset> line, Size area) {
    if (_tool == _MarkTool.pen) return MarkStroke(line, _ink);
    // A marker goes straight, and level along a line of print.
    final from = line.first;
    var to = line.last;
    final dx = (to.dx - from.dx) * area.width;
    final dy = (to.dy - from.dy) * area.height;
    if (math.sqrt(dx * dx + dy * dy) < 6) return null;
    if (dy.abs() < dx.abs() * .25) to = Offset(to.dx, from.dy);
    return MarkStroke([from, to], _ink, marker: true);
  }

  Offset _part(Offset place, Size area) => Offset(
    (place.dx / area.width).clamp(0.0, 1.0),
    (place.dy / area.height).clamp(0.0, 1.0),
  );

  /// Gives up what one finger has begun, because it was meant as a zoom.
  void _drop() {
    final unerased = _unerased;
    if (unerased != null) _marks![_page] = unerased;
    _line = null;
    _held = null;
    _unerased = null;
  }

  void _fingerDown(PointerDownEvent event, Size area) {
    _fingers.add(event.pointer);
    if (_fingers.length > 1) return setState(_drop);
    final place = event.localPosition;
    _down = place;
    _moved = false;
    switch (_tool) {
      case _MarkTool.marker || _MarkTool.pen:
        setState(() => _line = [_part(place, area)]);
      case _MarkTool.note:
        final index = _now.notes.lastIndexWhere(
          (note) => note.on(area).contains(place),
        );
        _line = [_part(place, area)];
        if (index < 0) return;
        final box = _now.notes[index].on(area);
        _held = (index: index, hold: place - box.topLeft);
        _unerased = _now;
      case _MarkTool.eraser:
        _unerased = _now;
        _erase(place, area);
    }
  }

  void _fingerMove(PointerMoveEvent event, Size area) {
    if (_fingers.length != 1) return;
    final place = event.localPosition;
    final scale = _zoom.value.getMaxScaleOnAxis();
    if ((place - _down).distance * scale > 8) _moved = true;
    switch (_tool) {
      case _MarkTool.marker || _MarkTool.pen:
        final line = _line;
        if (line == null) return;
        final point = _part(place, area);
        final far = Offset(
          (point.dx - line.last.dx) * area.width,
          (point.dy - line.last.dy) * area.height,
        ).distance;
        if (far * scale >= 1.5) setState(() => line.add(point));
      case _MarkTool.note:
        final held = _held;
        if (held == null || !_moved) return;
        final notes = [..._now.notes];
        final note = notes[held.index];
        final corner = _part(place - held.hold, area);
        // Where it really is, so that it does not lag behind at the edges.
        final box = PageNote(note.text, corner).on(area);
        notes[held.index] = PageNote(note.text, _part(box.topLeft, area));
        setState(() => _marks![_page] = _now.copyWith(notes: notes));
      case _MarkTool.eraser:
        if (_unerased != null) _erase(place, area);
    }
  }

  void _erase(Offset place, Size area) {
    final reach = 10 / _zoom.value.getMaxScaleOnAxis();
    final left = _now.without(place, area, reach);
    if (left != _now) setState(() => _marks![_page] = left);
  }

  void _fingerUp(PointerEvent event, Size area) {
    _fingers.remove(event.pointer);
    if (_fingers.isNotEmpty) return setState(() {});
    if (event is PointerCancelEvent) return setState(_drop);
    final line = _line, held = _held, before = _unerased;
    _line = null;
    _held = null;
    _unerased = null;
    if (line != null && _tool.colours.isNotEmpty) {
      final stroke = _stroke(line, area);
      if (stroke == null) return setState(() {});
      _change(_now.copyWith(strokes: [..._now.strokes, stroke]));
    } else if (before != null && before != _now) {
      _change(_now, from: before);
    } else if (_tool == _MarkTool.note && line != null && !_moved) {
      _write(held?.index, line.single);
    }
  }

  /// Asks for the words of a new note, or of the one at [index].
  Future<void> _write(int? index, Offset place) async {
    if (_asking) return;
    _asking = true;
    final page = _page;
    final old = index == null ? null : _now.notes[index];
    final text = await showDialog<String>(
      context: context,
      builder: (_) => _NoteDialog(text: old?.text),
    );
    _asking = false;
    if (text == null || !mounted || page != _page) return;
    final notes = [..._now.notes];
    if (index != null) notes.removeAt(index);
    if (text.isNotEmpty) {
      notes.insert(index ?? notes.length, PageNote(text, old?.place ?? place));
    }
    _change(_now.copyWith(notes: notes));
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.document.pagePaths.length;
    final several = _fingers.length > 1;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _close();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Not al'),
          actions: [
            IconButton(
              onPressed: _before.isEmpty ? null : _undo,
              tooltip: 'Geri al',
              icon: const Icon(Icons.undo),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton(
                onPressed: _close,
                child: const Text('Bitti'),
              ),
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: ClipRect(
                  child: InteractiveViewer(
                    transformationController: _zoom,
                    panEnabled: several,
                    maxScale: 8,
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: _pageArea(),
                      ),
                    ),
                  ),
                ),
              ),
              _tools(),
              _details(count),
            ],
          ),
        ),
      ),
    );
  }

  Widget _pageArea() {
    final size = _size;
    if (size == null || _marks == null) return const SizedBox.expand();
    return AspectRatio(
      aspectRatio: size.aspectRatio,
      child: LayoutBuilder(
        builder: (_, constraints) {
          final area = constraints.biggest;
          final line = _tool.colours.isEmpty ? null : _line;
          final stroke = line == null ? null : _stroke(line, area);
          return Listener(
            key: const ValueKey('sheet'),
            behavior: HitTestBehavior.opaque,
            onPointerDown: (event) => _fingerDown(event, area),
            onPointerMove: (event) => _fingerMove(event, area),
            onPointerUp: (event) => _fingerUp(event, area),
            onPointerCancel: (event) => _fingerUp(event, area),
            child: ShownPage(
              key: ValueKey(_page),
              path: widget.document.pagePaths[_page],
              label: 'Sayfa ${_page + 1}',
              sharp: _enlarged,
              size: size,
              night: Night.of(context),
              own: stroke == null
                  ? _now
                  : _now.copyWith(strokes: [..._now.strokes, stroke]),
            ),
          );
        },
      ),
    );
  }

  Widget _tools() => Padding(
    padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
    child: Row(
      children: [
        for (final tool in _MarkTool.values)
          Expanded(
            child: _ToolButton(
              tool: tool,
              chosen: tool == _tool,
              onTap: () => setState(() {
                _drop();
                _tool = tool;
              }),
            ),
          ),
      ],
    ),
  );

  Widget _details(int count) => SizedBox(
    height: 56,
    child: Row(
      children: [
        const SizedBox(width: 8),
        Expanded(
          child: _tool.colours.isEmpty
              ? Text(
                  _tool == _MarkTool.note
                      ? 'Not yazmak için sayfaya dokun.'
                      : 'Silmek istediğinin üstünden geç.',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                )
              : FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Row(
                    children: [
                      for (final (index, colour) in _tool.colours.indexed)
                        _dot(index, colour),
                    ],
                  ),
                ),
        ),
        if (count > 1) ...[
          IconButton(
            onPressed: _page == 0 ? null : () => _goTo(_page - 1),
            tooltip: 'Önceki sayfa',
            icon: const Icon(Icons.chevron_left),
          ),
          Text('${_page + 1} / $count'),
          IconButton(
            onPressed: _page == count - 1 ? null : () => _goTo(_page + 1),
            tooltip: 'Sonraki sayfa',
            icon: const Icon(Icons.chevron_right),
          ),
        ],
      ],
    ),
  );

  Widget _dot(int index, Color colour) {
    final chosen = (_colour[_tool] ?? 0) == index;
    return Semantics(
      label: 'Renk ${index + 1}',
      button: true,
      selected: chosen,
      child: InkResponse(
        onTap: () => setState(() => _colour[_tool] = index),
        radius: 22,
        child: SizedBox(
          width: 42,
          height: 44,
          child: Center(
            child: Container(
              width: chosen ? 32 : 24,
              height: chosen ? 32 : 24,
              decoration: BoxDecoration(
                color: colour,
                shape: BoxShape.circle,
                border: Border.all(
                  color: Theme.of(context).colorScheme.onSurface,
                  width: chosen ? 3 : 1,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({
    required this.tool,
    required this.chosen,
    required this.onTap,
  });

  final _MarkTool tool;
  final bool chosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colours = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: chosen,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Ink(
          padding: const EdgeInsets.symmetric(vertical: 6),
          decoration: BoxDecoration(
            color: chosen ? colours.secondaryContainer : null,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            children: [
              Icon(tool.icon),
              Text(tool.label, maxLines: 1, overflow: TextOverflow.ellipsis),
            ],
          ),
        ),
      ),
    );
  }
}

/// Closes with the words, or with none to remove the note.
class _NoteDialog extends StatefulWidget {
  const _NoteDialog({this.text});

  final String? text;

  @override
  State<_NoteDialog> createState() => _NoteDialogState();
}

class _NoteDialogState extends State<_NoteDialog> {
  late final _text = TextEditingController(text: widget.text);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.text == null ? 'Not yaz' : 'Notu düzenle'),
    content: TextField(
      controller: _text,
      autofocus: true,
      maxLength: 200,
      minLines: 2,
      maxLines: 5,
      textCapitalization: TextCapitalization.sentences,
      decoration: const InputDecoration(hintText: 'Kısa not'),
    ),
    actions: [
      if (widget.text != null)
        TextButton(
          onPressed: () => Navigator.pop(context, ''),
          child: const Text('Notu sil'),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Vazgeç'),
      ),
      FilledButton(
        onPressed: () {
          final text = _text.text.trim();
          Navigator.pop(context, text.isEmpty ? null : text);
        },
        child: const Text('Kaydet'),
      ),
    ],
  );
}
