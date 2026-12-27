import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/widgets/sidebar/holt_sidebar_shell.dart';

void main() {
  testWidgets('left-edge drag opens and both dismiss paths close sidebar', (
    tester,
  ) async {
    final sidebarKey = GlobalKey<HoltSidebarShellState>();
    await tester.pumpWidget(
      MaterialApp(
        home: HoltSidebarShell(
          key: sidebarKey,
          background: const ColoredBox(color: Colors.black),
          sidebar: const Text('Sidebar content'),
          child: const Scaffold(body: Center(child: Text('Home content'))),
        ),
      ),
    );

    expect(find.text('Sidebar content'), findsNothing);

    await tester.dragFrom(const Offset(1, 300), const Offset(260, 0));
    await tester.pumpAndSettle();

    expect(find.text('Sidebar content'), findsOneWidget);
    final inheritedStyle = DefaultTextStyle.of(
      tester.element(find.text('Sidebar content')),
    ).style;
    expect(inheritedStyle.decoration, isNot(TextDecoration.underline));

    expect(sidebarKey.currentState!.isOpen, isTrue);
    await tester.drag(
      find.byKey(const ValueKey('sidebar-dismiss-surface')),
      const Offset(-200, 0),
    );
    await tester.pumpAndSettle();

    expect(sidebarKey.currentState!.isClosed, isTrue);
    expect(find.text('Sidebar content'), findsNothing);

    await tester.dragFrom(const Offset(1, 300), const Offset(260, 0));
    await tester.pumpAndSettle();
    expect(sidebarKey.currentState!.isOpen, isTrue);

    await tester.tap(find.byKey(const ValueKey('sidebar-dismiss-surface')));
    await tester.pumpAndSettle();
    expect(sidebarKey.currentState!.isClosed, isTrue);
  });

  testWidgets(
    'system back opens the closed sidebar and rapid back closes it without exiting app',
    (tester) async {
      var navigatorPopCalls = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'SystemNavigator.pop') {
              navigatorPopCalls++;
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );

      final sidebarKey = GlobalKey<HoltSidebarShellState>();
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.android),
          home: HoltSidebarShell(
            key: sidebarKey,
            background: const ColoredBox(color: Colors.black),
            sidebar: const Text('Sidebar content'),
            child: const Scaffold(body: Text('Home content')),
          ),
        ),
      );

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(sidebarKey.currentState!.isOpen, isTrue);
      expect(navigatorPopCalls, 0);

      // Immediate second back within 1.2s must close the sidebar instead of
      // sending the Android app to the background.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(sidebarKey.currentState!.isClosed, isTrue);
      expect(navigatorPopCalls, 0);
    },
  );

  testWidgets(
    'left-edge drag strip expands past Android systemGestureInsets.left',
    (tester) async {
      final sidebarKey = GlobalKey<HoltSidebarShellState>();
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.android),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(400, 800),
              systemGestureInsets: EdgeInsets.only(left: 36, right: 36),
            ),
            child: HoltSidebarShell(
              key: sidebarKey,
              background: const ColoredBox(color: Colors.black),
              sidebar: const Text('Sidebar content'),
              child: const Scaffold(body: Center(child: Text('Home content'))),
            ),
          ),
        ),
      );

      // Start past the old 44 px strip but inside systemGestureInsets.left + 28.
      await tester.dragFrom(const Offset(56, 360), const Offset(240, 0));
      await tester.pumpAndSettle();

      expect(sidebarKey.currentState!.isOpen, isTrue);
    },
  );

  testWidgets(
    'Android left-edge system gesture exclusion tracks sidebar and route state',
    (tester) async {
      const channel = MethodChannel('com.yanci.holt/sidebar_gesture');
      final states = <bool>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'setLeftEdgeExclusion') {
              final args = call.arguments as Map<Object?, Object?>;
              states.add(args['enabled'] == true);
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );

      final sidebarKey = GlobalKey<HoltSidebarShellState>();
      final navigatorKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigatorKey,
          theme: ThemeData(platform: TargetPlatform.android),
          home: HoltSidebarShell(
            key: sidebarKey,
            background: const ColoredBox(color: Colors.black),
            sidebar: const Text('Sidebar content'),
            child: const Scaffold(body: Text('Home content')),
          ),
        ),
      );
      await tester.pump();
      expect(states, <bool>[true]);

      sidebarKey.currentState!.open();
      await tester.pumpAndSettle();
      expect(states, <bool>[true, false]);

      sidebarKey.currentState!.close();
      await tester.pumpAndSettle();
      expect(states, <bool>[true, false, true]);

      navigatorKey.currentState!.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Subpage')),
        ),
      );
      await tester.pumpAndSettle();
      expect(states, <bool>[true, false, true, false]);

      navigatorKey.currentState!.pop();
      await tester.pumpAndSettle();
      expect(states, <bool>[true, false, true, false, true]);
    },
  );

  testWidgets('a flick opens and closes the sidebar completely', (
    tester,
  ) async {
    final sidebarKey = GlobalKey<HoltSidebarShellState>();
    await tester.pumpWidget(
      MaterialApp(
        home: HoltSidebarShell(
          key: sidebarKey,
          background: const ColoredBox(color: Colors.black),
          sidebar: const Text('Sidebar content'),
          child: const Scaffold(body: Text('Home content')),
        ),
      ),
    );

    await tester.flingFrom(const Offset(1, 300), const Offset(120, 0), 1200);
    await tester.pumpAndSettle();
    expect(sidebarKey.currentState!.isOpen, isTrue);

    await tester.fling(
      find.byKey(const ValueKey('sidebar-dismiss-surface')),
      const Offset(-120, 0),
      1200,
    );
    await tester.pumpAndSettle();
    expect(sidebarKey.currentState!.isClosed, isTrue);
    expect(find.text('Sidebar content'), findsNothing);
  });

  testWidgets('left swipe on the closed edge does not block the page', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: HoltSidebarShell(
          background: const ColoredBox(color: Colors.black),
          sidebar: const Text('Sidebar content'),
          child: Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => taps++,
                child: const Text('Home button'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.dragFrom(const Offset(40, 300), const Offset(-36, 0));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('sidebar-dismiss-surface')), findsNothing);
    await tester.tap(find.text('Home button'));
    expect(taps, 1);
  });

  testWidgets('closing sidebar releases a focused numeric field', (
    tester,
  ) async {
    final sidebarKey = GlobalKey<HoltSidebarShellState>();
    await tester.pumpWidget(
      MaterialApp(
        home: HoltSidebarShell(
          key: sidebarKey,
          background: const ColoredBox(color: Colors.black),
          sidebar: const Material(
            child: TextField(
              key: ValueKey<String>('sidebar-count-field'),
              keyboardType: TextInputType.number,
            ),
          ),
          child: const Scaffold(body: Text('Home content')),
        ),
      ),
    );

    sidebarKey.currentState!.open();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('sidebar-count-field')));
    await tester.pump();
    final fieldFocus = tester
        .widget<EditableText>(find.byType(EditableText))
        .focusNode;
    expect(fieldFocus.hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);

    sidebarKey.currentState!.close();
    await tester.pumpAndSettle();

    expect(tester.testTextInput.isVisible, isFalse);
    expect(fieldFocus.hasFocus, isFalse);
  });
}
