import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/widgets/message_image_grid.dart';

void main() {
  Future<void> openViewer(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ImageGalleryViewer(
                  paths: const ['missing-a.png', 'missing-b.png'],
                  initialIndex: 0,
                  onSave: (_) {},
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('swiping sideways moves to the next image', (tester) async {
    await openViewer(tester);
    expect(find.text('1/2'), findsOneWidget);
    await tester.fling(
      find.byType(ImageGalleryViewer),
      const Offset(-300, 0),
      1200,
    );
    await tester.pumpAndSettle();
    expect(find.text('2/2'), findsOneWidget);
  });

  testWidgets('dragging down closes the viewer', (tester) async {
    await openViewer(tester);
    await tester.drag(find.byType(ImageGalleryViewer), const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(find.byType(ImageGalleryViewer), findsNothing);
  });
}
