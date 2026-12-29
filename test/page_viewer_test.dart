import 'package:belge_tarayici/page_viewer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<void> show(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: PageViewer(pages: [for (var i = 0; i < 20; i++) '/yok$i.jpg']),
      ),
    ),
  );

  double scale(WidgetTester tester) => tester
      .widget<InteractiveViewer>(find.byType(InteractiveViewer))
      .transformationController!
      .value
      .getMaxScaleOnAxis();

  double scrolled(WidgetTester tester) =>
      tester.state<ScrollableState>(find.byType(Scrollable)).position.pixels;

  Future<void> doubleTap(WidgetTester tester) async {
    final center = tester.getCenter(find.byType(PageViewer));
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(center);
    await tester.pumpAndSettle();
  }

  testWidgets('one finger moves through the pages', (tester) async {
    await show(tester);
    await tester.drag(find.byType(PageViewer), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(scrolled(tester), greaterThan(200));
    expect(scale(tester), 1);
  });

  testWidgets('fingers moving up and down zoom, not scroll', (tester) async {
    await show(tester);
    final center = tester.getCenter(find.byType(PageViewer));
    final one = await tester.startGesture(center - const Offset(0, 40));
    await tester.pump(const Duration(milliseconds: 16));
    final two = await tester.startGesture(center + const Offset(0, 40));
    await tester.pump(const Duration(milliseconds: 16));
    for (var i = 0; i < 16; i++) {
      await one.moveBy(const Offset(0, -5));
      await two.moveBy(const Offset(0, 5));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(scale(tester), greaterThan(2));
    expect(scrolled(tester), 0);

    // And back again.
    for (var i = 0; i < 16; i++) {
      await one.moveBy(const Offset(0, 5));
      await two.moveBy(const Offset(0, -5));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(scale(tester), lessThan(1.2));
    await one.up();
    await two.up();
    await tester.pumpAndSettle();
  });

  testWidgets('a double tap enlarges and returns', (tester) async {
    await show(tester);
    await doubleTap(tester);
    expect(scale(tester), closeTo(2.5, .01));
    await doubleTap(tester);
    expect(scale(tester), closeTo(1, .01));
  });

  testWidgets('an enlarged page can be left at its end', (tester) async {
    await show(tester);
    await doubleTap(tester);
    // First to the end of the enlarged part, then through the list.
    await tester.timedDrag(
      find.byType(PageViewer),
      const Offset(0, -200),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
    expect(scrolled(tester), 0);
    for (var i = 0; i < 6; i++) {
      await tester.timedDrag(
        find.byType(PageViewer),
        const Offset(0, -250),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
    }
    expect(scrolled(tester), greaterThan(100));
    expect(scale(tester), closeTo(2.5, .01));
  });

  testWidgets('starts at a page and still reaches those above', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PageViewer(
            pages: [for (var i = 0; i < 20; i++) '/yok$i.jpg'],
            startPage: 7,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    double top(int page) =>
        tester.getTopLeft(find.byKey(ValueKey('/yok$page.jpg'))).dy;
    expect(top(7), 12);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 200));
    await tester.pumpAndSettle();
    expect(top(6), lessThan(top(7)));
    expect(top(6), greaterThan(0));
    await tester.fling(
      find.byType(CustomScrollView),
      const Offset(0, 3000),
      9000,
    );
    await tester.pumpAndSettle();
    expect(top(0), 12);
  });
}
