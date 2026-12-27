import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/theme/holt_page_transitions.dart';

class _HeavyPage extends StatefulWidget {
  const _HeavyPage({this.loadTime = const Duration(milliseconds: 20)});

  final Duration loadTime;

  @override
  State<_HeavyPage> createState() => _HeavyPageState();
}

class _HeavyPageState extends State<_HeavyPage> {
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await Future<void>.delayed(widget.loadTime);
    if (!mounted) return;
    await pageEntranceSettled(context);
    if (!mounted) return;
    setState(() => _loaded = true);
    await revealPreparedPage(context);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: _loaded ? const Text('messages') : const PageLoadingIndicator(),
  );
}

void main() {
  Widget app(TargetPlatform platform) => MaterialApp(
    theme: ThemeData(
      platform: platform,
      pageTransitionsTheme: HoltPageTransitionsBuilder.theme,
    ),
    home: Builder(
      builder: (context) => Scaffold(
        body: Align(
          alignment: Alignment.bottomRight,
          child: TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const Scaffold(body: Text('second page')),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('page grows from the tapped button on $platform', (
      tester,
    ) async {
      await tester.pumpWidget(app(platform));
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));

      // 點右下角：還沒長滿時，左上角離螢幕左上有一段距離。
      final growing = tester.getTopLeft(find.byType(Scaffold).last);
      expect(growing.dx, greaterThan(0));
      expect(growing.dy, greaterThan(0));

      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.byType(Scaffold).last), Offset.zero);
      expect(find.text('open'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('iOS edge swipe still goes back', (tester) async {
    await tester.pumpWidget(app(TargetPlatform.iOS));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.dragFrom(const Offset(5, 300), const Offset(600, 0));
    await tester.pumpAndSettle();
    expect(find.text('second page'), findsNothing);
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('leaving stays visible while it shrinks', (tester) async {
    await tester.pumpWidget(app(TargetPlatform.iOS));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    Navigator.of(tester.element(find.text('second page'))).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    final page = find
        .ancestor(of: find.text('second page'), matching: find.byType(Opacity))
        .first;
    expect(tester.widget<Opacity>(page).opacity, 1);
    expect(
      tester.getSize(find.byType(MaterialApp)).width,
      greaterThan(tester.getRect(find.byType(Scaffold).last).width),
    );
    await tester.pumpAndSettle();
    expect(find.text('second page'), findsNothing);
  });

  testWidgets('heavy content waits for the entrance without a spinner flash', (
    tester,
  ) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        theme: ThemeData(
          pageTransitionsTheme: HoltPageTransitionsBuilder.theme,
        ),
        home: const SizedBox(),
      ),
    );
    navigator.currentState!.push(
      MaterialPageRoute<void>(builder: (_) => const _HeavyPage()),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('messages'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(find.text('messages'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('leaving during the entrance does not throw', (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        theme: ThemeData(
          pageTransitionsTheme: HoltPageTransitionsBuilder.theme,
        ),
        home: const SizedBox(),
      ),
    );
    navigator.currentState!.push(
      MaterialPageRoute<void>(builder: (_) => const _HeavyPage()),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.byType(_HeavyPage), findsNothing);
    expect(tester.takeException(), isNull);
  });

  double pageOpacity(WidgetTester tester) => tester
      .widget<Opacity>(
        find
            .ancestor(
              of: find.byType(_HeavyPage),
              matching: find.byType(Opacity),
            )
            .first,
      )
      .opacity;

  Future<void> openPrepared(WidgetTester tester, Duration loadTime) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        theme: ThemeData(
          pageTransitionsTheme: HoltPageTransitionsBuilder.theme,
        ),
        home: const SizedBox(),
      ),
    );
    navigator.currentState!.push(
      PreparedPageRoute<void>(builder: (_) => _HeavyPage(loadTime: loadTime)),
    );
    await tester.pump();
  }

  testWidgets('prepared page stays hidden until its content is laid out', (
    tester,
  ) async {
    await openPrepared(tester, const Duration(milliseconds: 100));
    var sawPageWithoutContent = false;
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      if (pageOpacity(tester) > 0.01 &&
          find.text('messages').evaluate().isEmpty) {
        sawPageWithoutContent = true;
      }
    }
    expect(sawPageWithoutContent, isFalse);
    expect(pageOpacity(tester), 1);
    expect(find.text('messages'), findsOneWidget);
    await tester.pumpAndSettle();
  });

  testWidgets('prepared page opens anyway when loading is slow', (
    tester,
  ) async {
    await openPrepared(tester, const Duration(seconds: 3));
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(pageOpacity(tester), 1);
    expect(find.text('messages'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('messages'), findsOneWidget);
  });
}
