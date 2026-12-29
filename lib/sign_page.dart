import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'document_store.dart';
import 'signature.dart';

/// Puts a signature on one page of a document. Closes with the signed page
/// of a copy.
class SignPage extends StatefulWidget {
  const SignPage({super.key, required this.document, required this.store});

  final ScannedDocument document;
  final DocumentStore store;

  @override
  State<SignPage> createState() => _SignPageState();
}

class _SignPageState extends State<SignPage> {
  Signature? _signature;
  // Most documents are signed at the end.
  late int _page = widget.document.pagePaths.length - 1;

  /// The middle of the signature and its width, in parts of the page.
  Offset _middle = const Offset(.7, .8);
  double _width = .32;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    final saved = await widget.store.signature();
    if (!mounted) return;
    if (saved != null) return setState(() => _signature = saved);
    // The page has to be there before another one can cover it.
    WidgetsBinding.instance.addPostFrameCallback((_) => _draw());
    WidgetsBinding.instance.scheduleFrame();
  }

  Future<void> _draw() async {
    if (!mounted) return;
    final drawn = await Navigator.of(
      context,
    ).push(MaterialPageRoute<Signature>(builder: (_) => const _SignaturePad()));
    if (!mounted) return;
    if (drawn == null) {
      if (_signature == null) Navigator.pop(context);
      return;
    }
    setState(() => _signature = drawn);
    try {
      await widget.store.saveSignature(drawn);
    } catch (error) {
      // It can still be used this time.
      debugPrint('Saving the signature failed: $error');
    }
  }

  Rect _placeOn(Size page, Signature signature) {
    final width = _width * page.width;
    return Rect.fromCenter(
      center: Offset(_middle.dx * page.width, _middle.dy * page.height),
      width: width,
      height: width * signature.height / signature.width,
    );
  }

  Size _area = Size.zero;

  Future<void> _save() async {
    final signature = _signature;
    if (signature == null || _area.isEmpty) return;
    final place = _placeOn(_area, signature);
    setState(() => _saving = true);
    try {
      final signed = await widget.store.addSigned(
        widget.document,
        _page,
        signature,
        Rect.fromLTRB(
          place.left / _area.width,
          place.top / _area.height,
          place.right / _area.width,
          place.bottom / _area.height,
        ),
      );
      if (mounted) Navigator.pop(context, (document: signed, page: _page));
    } catch (error, stack) {
      debugPrint('Signing failed: $error\n$stack');
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'İmzalı kopya kaydedilemedi. Telefonda boş yer olduğundan emin ol.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.document.pagePaths.length;
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('İmzala'),
          actions: [
            IconButton(
              onPressed: _saving ? null : _draw,
              tooltip: 'Yeni imza çiz',
              icon: const Icon(Icons.draw_outlined),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton(
                onPressed: _saving || _signature == null ? null : _save,
                child: const Text('Kaydet'),
              ),
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              if (_saving) const LinearProgressIndicator(),
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  'İmzayı yerine sürükle. Boyunu köşesindeki yuvarlakla ayarla.',
                  textAlign: TextAlign.center,
                ),
              ),
              Expanded(
                child: AbsorbPointer(
                  absorbing: _saving,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Stack(
                        children: [
                          Image(
                            key: ValueKey(_page),
                            image: ResizeImage(
                              FileImage(File(widget.document.pagePaths[_page])),
                              width: 1600,
                              height: 2300,
                              policy: ResizeImagePolicy.fit,
                            ),
                            semanticLabel: 'Sayfa ${_page + 1}',
                            errorBuilder: (_, _, _) => const SizedBox(
                              width: 300,
                              height: 400,
                              child: Center(
                                child: Text('Bu sayfa gösterilemiyor.'),
                              ),
                            ),
                          ),
                          if (_signature case final signature?)
                            Positioned.fill(
                              child: LayoutBuilder(
                                builder: (_, area) =>
                                    _overlay(area.biggest, signature),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (count > 1)
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      onPressed: _saving || _page == 0
                          ? null
                          : () => setState(() => _page--),
                      tooltip: 'Önceki sayfa',
                      icon: const Icon(Icons.chevron_left),
                    ),
                    Text('Sayfa ${_page + 1} / $count'),
                    IconButton(
                      onPressed: _saving || _page == count - 1
                          ? null
                          : () => setState(() => _page++),
                      tooltip: 'Sonraki sayfa',
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                )
              else
                const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
  }

  Widget _overlay(Size area, Signature signature) {
    _area = area;
    // Before the picture is there, the page has no size.
    if (area.width < 40 || area.height < 40) return const SizedBox.shrink();
    final place = _placeOn(area, signature);
    final color = Theme.of(context).colorScheme.primary;
    const knob = 22.0;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fromRect(
          rect: place,
          child: GestureDetector(
            onPanUpdate: (details) => setState(() {
              _middle = Offset(
                (_middle.dx + details.delta.dx / area.width).clamp(0.0, 1.0),
                (_middle.dy + details.delta.dy / area.height).clamp(0.0, 1.0),
              );
            }),
            child: Semantics(
              label: 'İmza',
              child: Container(
                decoration: BoxDecoration(border: Border.all(color: color)),
                child: CustomPaint(painter: _SignaturePainter(signature)),
              ),
            ),
          ),
        ),
        Positioned(
          left: (place.right - knob).clamp(0.0, area.width - knob * 2),
          top: (place.bottom - knob).clamp(0.0, area.height - knob * 2),
          child: GestureDetector(
            onPanUpdate: (details) => setState(() {
              // The top left corner stays where it is.
              final wide = (_width + details.delta.dx / area.width)
                  .clamp(math.min(.08, 60 / area.width), .95)
                  .toDouble();
              final grown = wide - _width;
              _width = wide;
              final ratio = signature.height / signature.width;
              _middle += Offset(
                grown / 2,
                grown * area.width * ratio / area.height / 2,
              );
            }),
            child: Semantics(
              label: 'İmzanın boyu',
              child: Container(
                width: knob * 2,
                height: knob * 2,
                color: Colors.transparent,
                alignment: Alignment.center,
                child: Container(
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _SignaturePainter extends CustomPainter {
  const _SignaturePainter(this.signature);

  final Signature signature;

  @override
  void paint(Canvas canvas, Size size) => signature.paint(canvas, size);

  @override
  bool shouldRepaint(_SignaturePainter old) => old.signature != signature;
}

/// A white area to draw a signature on. Closes with the signature.
class _SignaturePad extends StatefulWidget {
  const _SignaturePad();

  @override
  State<_SignaturePad> createState() => _SignaturePadState();
}

class _SignaturePadState extends State<_SignaturePad> {
  final _strokes = <List<Offset>>[];
  int? _finger;

  void _use() {
    final signature = Signature.of(_strokes);
    final messenger = ScaffoldMessenger.of(context)..removeCurrentSnackBar();
    if (signature != null) return Navigator.pop(context, signature);
    messenger.showSnackBar(const SnackBar(content: Text('Önce imzanı çiz.')));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('İmzanı çiz')),
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Beyaz alana parmağınla imzanı at. İmzan yalnızca bu telefonda '
              'saklanır.',
            ),
            const SizedBox(height: 16),
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 300),
                child: Listener(
                  key: const ValueKey('pad'),
                  onPointerDown: (event) {
                    if (_finger != null) return;
                    _finger = event.pointer;
                    setState(() => _strokes.add([event.localPosition]));
                  },
                  onPointerMove: (event) {
                    if (event.pointer != _finger) return;
                    setState(() => _strokes.last.add(event.localPosition));
                  },
                  onPointerUp: (_) => _finger = null,
                  onPointerCancel: (_) => _finger = null,
                  // Takes the touches, so that nothing else follows them.
                  child: GestureDetector(
                    onPanStart: (_) {},
                    child: Container(
                      constraints: const BoxConstraints.expand(),
                      clipBehavior: Clip.hardEdge,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        border: Border.all(
                          color: Theme.of(context).colorScheme.outline,
                        ),
                      ),
                      child: CustomPaint(painter: _StrokePainter(_strokes)),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => setState(_strokes.clear),
                  child: const Text('Temizle'),
                ),
                const SizedBox(width: 8),
                FilledButton(onPressed: _use, child: const Text('Kullan')),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

class _StrokePainter extends CustomPainter {
  const _StrokePainter(this.strokes);

  final List<List<Offset>> strokes;

  @override
  void paint(Canvas canvas, Size size) =>
      Signature.paintStrokes(canvas, strokes);

  // The list is the same one, only longer.
  @override
  bool shouldRepaint(_StrokePainter old) => true;
}
