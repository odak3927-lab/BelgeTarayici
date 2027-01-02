import 'dart:io';
import 'dart:ui' show clampDouble;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'page_marks.dart';

/// Pages one under the other. Pinch or double tap to zoom.
///
/// The list and the zoom would compete for the same finger movements. So the
/// list lets go as soon as there is a second finger or the page is enlarged;
/// from then on it only moves when the enlarged part reaches its end.
class PageViewer extends StatefulWidget {
  const PageViewer({
    super.key,
    required this.pages,
    this.startPage = 0,
    this.sizes = const [],
    this.marks = const {},
    this.target,
    this.own = const {},
    this.night = false,
    this.onPage,
  });

  final List<String> pages;

  /// The page at the top at first; the earlier ones are above it.
  final int startPage;

  /// The size of every page's picture, where known. Lets a page take its room
  /// before its picture is there.
  final List<Size?> sizes;

  /// Places to mark on the pages, in parts of a page's width and height.
  final Map<int, List<Rect>> marks;

  /// The place to show now. It is marked more strongly than the others.
  final ({int page, Rect place})? target;

  /// What the user has drawn and noted, by page. Needs the page's size.
  final Map<int, PageMarks> own;

  /// Whether paper is dark and print light.
  final bool night;

  /// Hears which page is now being read.
  final void Function(int page)? onPage;

  @override
  State<PageViewer> createState() => _PageViewerState();
}

class _PageViewerState extends State<PageViewer>
    with SingleTickerProviderStateMixin {
  static const _tapScale = 2.5;

  final _zoom = TransformationController();
  final _scroll = ScrollController();
  late final _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  )..addListener(_animate);
  Matrix4Tween? _path;
  final _fingers = <int>{};
  Offset _tapped = Offset.zero;
  double _lastTop = 0;
  bool _enlarged = false;
  bool _wasEnlarged = false;

  late int _start = widget.startPage;
  late int _shown = widget.startPage;
  final _keys = <int, GlobalKey>{};

  /// Finds the page that is a little above the middle of the screen.
  void _notePage() {
    final tell = widget.onPage;
    if (tell == null || !mounted) return;
    final area = context.findRenderObject()! as RenderBox;
    final line = area.size.height * .4;
    for (final MapEntry(key: page, value: key) in _keys.entries) {
      final box = key.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final top = box.localToGlobal(Offset.zero, ancestor: area).dy;
      final bottom = box
          .localToGlobal(Offset(0, box.size.height), ancestor: area)
          .dy;
      if (top > line || bottom <= line) continue;
      if (page != _shown) tell(_shown = page);
      return;
    }
  }

  @override
  void didUpdateWidget(PageViewer old) {
    super.didUpdateWidget(old);
    final target = widget.target;
    if (target == null || target == old.target) return;
    _animation.stop();
    _zoom.value = Matrix4.identity();
    _start = target.page;
    WidgetsBinding.instance.addPostFrameCallback((_) => _show(target));
  }

  /// Moves the place to the upper half of the screen.
  void _show(({int page, Rect place}) target) {
    final size = widget.sizes.elementAtOrNull(target.page);
    if (!mounted || size == null || !_scroll.hasClients) return;
    final position = _scroll.position;
    final width = context.size!.width - 24;
    final height = width * size.height / size.width;
    _scroll.jumpTo(
      clampDouble(
        12 + target.place.top * height - position.viewportDimension * .3,
        position.minScrollExtent,
        position.maxScrollExtent,
      ),
    );
  }

  double get _scale => _zoom.value.getMaxScaleOnAxis();
  double get _top => _zoom.value.getTranslation().y;
  bool get _zooming => _enlarged || _fingers.length > 1;

  @override
  void initState() {
    super.initState();
    _zoom.addListener(() {
      final enlarged = _scale > 1.01;
      if (enlarged == _enlarged) return;
      setState(() {
        _enlarged = enlarged;
        _wasEnlarged = true;
      });
    });
  }

  @override
  void dispose() {
    _animation.dispose();
    _zoom.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _animate() => _zoom.value = _path!.transform(
    Curves.easeOutCubic.transform(_animation.value),
  );

  void _touch(PointerEvent event, {required bool down}) {
    if (down) _animation.stop();
    final before = _zooming;
    down ? _fingers.add(event.pointer) : _fingers.remove(event.pointer);
    if (_zooming != before) setState(() {});
  }

  void _toggleZoom() {
    final target = Matrix4.identity();
    if (!_enlarged) {
      // The tapped place stays under the finger.
      target
        ..translateByDouble(
          _tapped.dx * (1 - _tapScale),
          _tapped.dy * (1 - _tapScale),
          0,
          1,
        )
        ..scaleByDouble(_tapScale, _tapScale, 1, 1);
    }
    _path = Matrix4Tween(begin: _zoom.value, end: target);
    _animation.forward(from: 0);
  }

  /// Hands the rest of a movement to the list at the enlarged part's end.
  void _moveOn(ScaleUpdateDetails details, double height) {
    final moved = _top - _lastTop;
    _lastTop = _top;
    if (details.pointerCount != 1 || !_enlarged || !_scroll.hasClients) return;
    final rest = details.focalPointDelta.dy - moved;
    final atStart = _top > -.5 && rest > 0;
    final atEnd = _top < -height * (_scale - 1) + .5 && rest < 0;
    if (!atStart && !atEnd) return;
    final position = _scroll.position;
    _scroll.jumpTo(
      clampDouble(
        position.pixels - rest / _scale,
        position.minScrollExtent,
        position.maxScrollExtent,
      ),
    );
  }

  static const _startKey = ValueKey('start');

  Widget _page(int index) => Padding(
    key: _keys[index] ??= GlobalKey(),
    padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
    child: ShownPage(
      key: ValueKey(widget.pages[index]),
      path: widget.pages[index],
      label: 'Sayfa ${index + 1}',
      // Many sharp pages at once would need too much memory.
      sharp: _wasEnlarged && widget.pages.length == 1,
      size: widget.sizes.elementAtOrNull(index),
      marks: widget.marks[index] ?? const [],
      strong: widget.target?.page == index ? widget.target!.place : null,
      own: widget.own[index] ?? PageMarks.none,
      night: widget.night,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final start = _start;
    final media = MediaQuery.of(context);
    return LayoutBuilder(
      builder: (context, area) => Listener(
        onPointerDown: (event) => _touch(event, down: true),
        onPointerUp: (event) => _touch(event, down: false),
        onPointerCancel: (event) => _touch(event, down: false),
        child: GestureDetector(
          onDoubleTapDown: (details) => _tapped = details.localPosition,
          onDoubleTap: _toggleZoom,
          child: MediaQuery(
            // Follow small finger movements too.
            data: _zooming
                ? media.copyWith(
                    gestureSettings: const DeviceGestureSettings(touchSlop: 4),
                  )
                : media,
            child: InteractiveViewer(
              transformationController: _zoom,
              minScale: 1,
              maxScale: 8,
              onInteractionStart: (_) => _lastTop = _top,
              onInteractionUpdate: (details) =>
                  _moveOn(details, area.maxHeight),
              onInteractionEnd: (_) => _notePage(),
              child: NotificationListener<ScrollUpdateNotification>(
                onNotification: (_) {
                  // The pages move in this frame, and are in place after it.
                  WidgetsBinding.instance.addPostFrameCallback(
                    (_) => _notePage(),
                  );
                  return false;
                },
                child: CustomScrollView(
                  controller: _scroll,
                  physics: _zooming
                      ? const NeverScrollableScrollPhysics()
                      : null,
                  // Its start is where the list begins, however high the pages
                  // above it turn out to be.
                  center: _startKey,
                  slivers: [
                    SliverList.builder(
                      itemCount: start,
                      itemBuilder: (_, index) => _page(start - 1 - index),
                    ),
                    SliverList.builder(
                      key: _startKey,
                      itemCount: widget.pages.length - start,
                      itemBuilder: (_, index) => _page(start + index),
                    ),
                    const SliverToBoxAdapter(child: SizedBox(height: 84)),
                  ],
                ),
              ),
            ),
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
class ShownPage extends StatelessWidget {
  const ShownPage({
    super.key,
    required this.path,
    required this.label,
    required this.sharp,
    required this.size,
    this.marks = const [],
    this.strong,
    this.own = PageMarks.none,
    this.night = false,
  });

  final String path;
  final String label;
  final bool sharp;
  final Size? size;
  final List<Rect> marks;
  final Rect? strong;
  final PageMarks own;
  final bool night;

  /// Turns light into dark but keeps the hue, and white paper not quite black.
  static const _dark = ColorFilter.matrix([
    .488, -1.216, -.122, 0, 234.6, //
    -.362, -.366, -.122, 0, 234.6, //
    -.362, -1.216, .728, 0, 234.6, //
    0, 0, 0, 1, 0, //
  ]);

  ImageProvider _image(int width, int height) => ResizeImage(
    FileImage(File(path)),
    width: width,
    height: height,
    policy: ResizeImagePolicy.fit,
  );

  Widget _room(Widget child) => switch (size) {
    final size? => AspectRatio(aspectRatio: size.aspectRatio, child: child),
    null => SizedBox(height: 160, child: child),
  };

  @override
  Widget build(BuildContext context) =>
      night ? ColorFiltered(colorFilter: _dark, child: _stack()) : _stack();

  Widget _stack() {
    return Stack(
      children: [
        Image(
          image: _image(2000, 2900),
          semanticLabel: label,
          width: double.infinity,
          fit: BoxFit.fitWidth,
          frameBuilder: (_, child, frame, _) => frame == null
              ? _room(const Center(child: Text('Sayfa açılıyor…')))
              : child,
          errorBuilder: (_, _, _) =>
              _room(const Center(child: Text('Bu sayfa gösterilemiyor.'))),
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
        if (size != null && !own.isEmpty)
          Positioned.fill(child: CustomPaint(painter: MarksPainter(own))),
        if (marks.isNotEmpty)
          Positioned.fill(
            child: CustomPaint(painter: _MarkPainter(marks, strong)),
          ),
      ],
    );
  }
}

/// Draws what the user has put on a page.
class MarksPainter extends CustomPainter {
  const MarksPainter(this.marks);

  final PageMarks marks;

  @override
  void paint(Canvas canvas, Size size) => marks.paint(canvas, size);

  @override
  bool shouldRepaint(MarksPainter old) => old.marks != marks;
}

/// Colours the found places like a text marker.
class _MarkPainter extends CustomPainter {
  const _MarkPainter(this.marks, this.strong);

  final List<Rect> marks;
  final Rect? strong;

  @override
  void paint(Canvas canvas, Size size) {
    for (final mark in marks) {
      final box = Rect.fromLTRB(
        mark.left * size.width,
        mark.top * size.height,
        mark.right * size.width,
        mark.bottom * size.height,
      ).inflate(1.5);
      canvas.drawRRect(
        RRect.fromRectAndRadius(box, const Radius.circular(2)),
        Paint()
          ..blendMode = BlendMode.multiply
          ..color = mark == strong
              ? const Color(0xFFFFA726)
              : const Color(0xFFFFF176),
      );
    }
  }

  @override
  bool shouldRepaint(_MarkPainter old) =>
      old.marks != marks || old.strong != strong;
}
