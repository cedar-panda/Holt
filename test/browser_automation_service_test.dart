import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/services/browser_automation_service.dart';
import 'package:project_yanci/services/locale_strings.dart';
import 'package:project_yanci/services/tool_runner.dart';
import 'package:project_yanci/services/tool_prompts.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BrowserActionRequest', () {
    test('accepts public HTTPS open and bounded low-risk actions', () {
      final open = BrowserActionRequest.parse(<String, Object?>{
        'action': 'open',
        'url': 'https://example.com/article',
      });
      final type = BrowserActionRequest.parse(<String, Object?>{
        'action': 'type',
        'element': 2,
        'text': 'search words',
      });

      expect(open.url, Uri.parse('https://example.com/article'));
      expect(type.element, 2);
      expect(type.text, 'search words');
    });

    test('rejects private, plaintext and excessive input', () {
      for (final url in <String>[
        'http://example.com',
        'https://localhost/private',
        'https://192.168.1.5/private',
        'https://user@example.com/private',
        'https://example.com:444/private',
        'https://[::1]/private',
        'https://2130706433/private',
        'https://0x7f000001/private',
      ]) {
        expect(
          () => BrowserActionRequest.parse(<String, Object?>{
            'action': 'open',
            'url': url,
          }),
          throwsA(isA<ToolInputException>()),
        );
      }
      expect(
        () => BrowserActionRequest.parse(<String, Object?>{
          'action': 'type',
          'element': 1,
          'text': List<String>.filled(201, 'x').join(),
        }),
        throwsA(isA<ToolInputException>()),
      );
    });

    test('rejects unknown arguments instead of silently widening scope', () {
      expect(
        () => BrowserActionRequest.parse(<String, Object?>{
          'action': 'inspect',
          'script': 'alert(1)',
        }),
        throwsA(isA<ToolInputException>()),
      );
    });
  });

  test('service keeps one visible session and closes it on finish', () async {
    final controller = _FakeBrowserController();
    final service = BrowserAutomationService(
      launchSession: (session) async => session.attach(controller),
    );

    final opened = await service.execute(
      BrowserActionRequest.parse(<String, Object?>{
        'action': 'open',
        'url': 'https://example.com',
      }),
    );
    final tapped = await service.execute(
      BrowserActionRequest.parse(<String, Object?>{
        'action': 'tap',
        'element': 3,
      }),
    );
    final shot = await service.execute(
      BrowserActionRequest.parse(<String, Object?>{'action': 'screenshot'}),
    );
    final finished = await service.execute(
      BrowserActionRequest.parse(<String, Object?>{'action': 'finish'}),
    );

    expect(opened.evidence, 'inspect');
    expect(tapped.evidence, 'tap:3');
    expect(shot.screenshotBytes, Uint8List.fromList(<int>[1, 2, 3]));
    expect(finished.finished, isTrue);
    expect(controller.closed, isTrue);
    expect(service.hasActiveSession, isFalse);
  });

  test('bridge asks permission only for a new URL', () async {
    var confirmations = 0;
    final controller = _FakeBrowserController();
    final service = BrowserAutomationService(
      launchSession: (session) async => session.attach(controller),
    );
    final bridge = BrowserToolBridge(
      service: service,
      confirmOpen: (_, _) async {
        confirmations++;
        return true;
      },
    );
    final definition = bridge.createDefinition();
    final token = ToolCancellationController().token;
    final context = ToolContext(mode: ToolRunMode.live);
    final open = ToolCall.create(
      name: BrowserToolBridge.toolName,
      arguments: <String, Object?>{
        'action': 'open',
        'url': 'https://example.com',
      },
    );

    expect(
      await bridge.requestPermission(
        call: open,
        definition: definition,
        context: context,
        cancellationToken: token,
      ),
      ToolPermissionDecision.allow,
    );
    await service.execute(BrowserActionRequest.parse(open.arguments));
    final inspect = ToolCall.create(
      name: BrowserToolBridge.toolName,
      arguments: <String, Object?>{'action': 'inspect'},
    );
    expect(
      await bridge.requestPermission(
        call: inspect,
        definition: definition,
        context: context,
        cancellationToken: token,
      ),
      ToolPermissionDecision.allow,
    );
    expect(confirmations, 1);
  });

  testWidgets('waiting for confirmation does not use execution time', (
    tester,
  ) async {
    final permission = Completer<bool>();
    final page = _FakeBrowserController();
    final service = BrowserAutomationService(
      launchSession: (session) async => session.attach(page),
    );
    final runner = _browserRunner(service, (_, _) => permission.future);
    ToolResult? result;
    unawaited(
      runner
          .run(
            call: _openCall(),
            context: ToolContext(mode: ToolRunMode.live),
          )
          .then((value) => result = value),
    );
    await tester.pump(const Duration(seconds: 90));
    expect(result, isNull);
    expect(service.hasActiveSession, isFalse);
    permission.complete(true);
    await tester.pump();
    expect(result?.status, ToolResultStatus.success);
    expect(page.inspections, 1);
    await service.close();
  });

  testWidgets(
    'cancellation while waiting for confirmation ignores late approval',
    (tester) async {
      final permission = Completer<bool>();
      var launches = 0;
      final service = BrowserAutomationService(
        launchSession: (_) async {
          launches++;
        },
      );
      final runner = _browserRunner(service, (_, _) => permission.future);
      final call = _openCall();
      final pending = runner.run(
        call: call,
        context: ToolContext(mode: ToolRunMode.live),
      );
      await tester.pump();
      expect(runner.cancel(call.id), isTrue);
      await tester.pump();
      expect((await pending).status, ToolResultStatus.cancelled);
      expect(runner.inFlightCount, 0);
      permission.complete(true);
      await tester.pump();
      expect(launches, 0);
    },
  );

  for (final scenario in ['cancel', 'close', 'timeout']) {
    final timedOut = scenario == 'timeout';
    testWidgets('$scenario during page load releases pending route', (
      tester,
    ) async {
      late BrowserAutomationSession session;
      var routeCloses = 0;
      final navigatorKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigatorKey,
          home: const Scaffold(body: Text('Chat fixture')),
        ),
      );
      final service = BrowserAutomationService(
        launchSession: (value) async {
          session = value;
          final navigator = navigatorKey.currentState!;
          final route = MaterialPageRoute<void>(
            builder: (_) =>
                const Scaffold(body: Text('Browser loading fixture')),
          );
          unawaited(navigator.push(route).then((_) => session.close()));
          session.registerPageCloser(() async {
            routeCloses++;
            await Future<void>.delayed(Duration.zero);
            if (navigator.mounted && route.isActive) {
              navigator.removeRoute(route);
            }
          });
        },
      );
      final runner = _browserRunner(service, (_, _) async => true);
      final call = _openCall();
      ToolResult? result;
      unawaited(
        runner
            .run(
              call: call,
              context: ToolContext(mode: ToolRunMode.live),
            )
            .then((value) => result = value),
      );
      await tester.pumpAndSettle();
      expect(service.hasActiveSession, isTrue);
      expect(find.text('Browser loading fixture'), findsOneWidget);
      await tester.pump(const Duration(seconds: 59));
      expect(result, isNull);
      if (scenario == 'cancel') {
        expect(runner.cancel(call.id), isTrue);
        await tester.pump();
      } else if (scenario == 'close') {
        navigatorKey.currentState!.pop();
        await tester.pump();
      } else {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pumpAndSettle();
      expect(
        result?.status,
        timedOut ? ToolResultStatus.timedOut : ToolResultStatus.cancelled,
      );
      if (timedOut) {
        expect(
          result?.failure?.domainCode,
          BrowserAutomationService.loadTimeoutCode,
        );
      }
      expect(session.isClosed, isTrue);
      expect(service.hasActiveSession, isFalse);
      expect(routeCloses, 1);
      expect(runner.inFlightCount, 0);
      expect(find.text('Browser loading fixture'), findsNothing);
      expect(find.text('Chat fixture'), findsOneWidget);
      final latePage = _FakeBrowserController();
      session.attach(latePage);
      await tester.pump();
      expect(latePage.closed, isTrue);
      expect(latePage.inspections, 0);
    });
  }

  testWidgets('first inspection gets its own 15 seconds after a slow load', (
    tester,
  ) async {
    late BrowserAutomationSession session;
    final page = _FakeBrowserController()
      ..inspection = Completer<BrowserObservation>();
    final service = BrowserAutomationService(
      launchSession: (value) async {
        session = value;
      },
    );
    final runner = _browserRunner(service, (_, _) async => true);
    ToolResult? result;
    unawaited(
      runner
          .run(
            call: _openCall(),
            context: ToolContext(mode: ToolRunMode.live),
          )
          .then((value) => result = value),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 59));
    session.attach(page);
    await tester.pump();
    expect(page.inspections, 1);
    await tester.pump(const Duration(seconds: 14));
    expect(result, isNull);
    await tester.pump(const Duration(seconds: 1));
    expect(result?.status, ToolResultStatus.timedOut);
    expect(
      result?.failure?.domainCode,
      BrowserAutomationService.operationTimeoutCode,
    );
    expect(page.closed, isTrue);
    expect(service.hasActiveSession, isFalse);
    expect(runner.inFlightCount, 0);
    page.inspection!.complete(
      const BrowserObservation(evidence: 'late result'),
    );
    await tester.pump();
    expect(result?.status, ToolResultStatus.timedOut);
  });

  testWidgets('closing browser during inspection cancels promptly', (
    tester,
  ) async {
    final page = _FakeBrowserController()
      ..inspection = Completer<BrowserObservation>();
    final service = BrowserAutomationService(
      launchSession: (session) async => session.attach(page),
    );
    final runner = _browserRunner(service, (_, _) async => true);
    final pending = runner.run(
      call: _openCall(),
      context: ToolContext(mode: ToolRunMode.live),
    );
    await tester.pump();
    expect(page.inspections, 1);
    await service.close();
    await tester.pump();
    expect((await pending).status, ToolResultStatus.cancelled);
    expect(runner.inFlightCount, 0);
    expect(page.closed, isTrue);
    page.inspection!.complete(
      const BrowserObservation(evidence: 'late result'),
    );
    await tester.pump();
  });

  test('browser prompt follows the interface locale', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await L.setLocale('zh_TW');
    expect(ToolPrompts.webBrowser(), contains('"type":"browser.act"'));
    expect(ToolPrompts.webBrowser(), contains('受控網頁'));

    await L.setLocale('en');
    expect(ToolPrompts.webBrowser(), contains('Controlled Web Page'));
  });
}

final class _FakeBrowserController implements BrowserPageController {
  bool closed = false;
  int inspections = 0;
  Completer<BrowserObservation>? inspection;

  @override
  Future<BrowserObservation> back() async =>
      const BrowserObservation(evidence: 'back');

  @override
  Future<void> close() async => closed = true;

  @override
  Future<BrowserObservation> inspect() async {
    inspections++;
    return inspection?.future ?? const BrowserObservation(evidence: 'inspect');
  }

  @override
  Future<BrowserObservation> screenshot() async => BrowserObservation(
    evidence: 'screenshot',
    screenshotBytes: Uint8List.fromList(<int>[1, 2, 3]),
  );

  @override
  Future<BrowserObservation> scroll(String direction) async =>
      BrowserObservation(evidence: 'scroll:$direction');

  @override
  Future<BrowserObservation> tap(int element) async =>
      BrowserObservation(evidence: 'tap:$element');

  @override
  Future<BrowserObservation> type(int element, String text) async =>
      BrowserObservation(evidence: 'type:$element:$text');
}

ToolCall _openCall() => ToolCall.create(
  name: BrowserToolBridge.toolName,
  arguments: {'action': 'open', 'url': 'https://example.com'},
);

ToolRunner _browserRunner(
  BrowserAutomationService service,
  BrowserOpenPermission confirm,
) {
  final bridge = BrowserToolBridge(service: service, confirmOpen: confirm);
  return ToolRunner(
    registry: ToolRegistry()..register(bridge.createDefinition()),
    permissionPolicy: _BrowserPermissionPolicy(bridge),
  );
}

final class _BrowserPermissionPolicy implements ToolPermissionPolicy {
  _BrowserPermissionPolicy(this.bridge);
  final BrowserToolBridge bridge;

  @override
  Future<ToolPermissionDecision> requestPermission({
    required ToolCall call,
    required ToolDefinition definition,
    required ToolContext context,
    required ToolCancellationToken cancellationToken,
  }) => bridge.requestPermission(
    call: call,
    definition: definition,
    context: context,
    cancellationToken: cancellationToken,
  );
}
