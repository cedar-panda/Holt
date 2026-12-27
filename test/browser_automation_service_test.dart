import 'dart:typed_data';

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
      confirmOpen: (_) async {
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

  @override
  Future<BrowserObservation> back() async =>
      const BrowserObservation(evidence: 'back');

  @override
  Future<void> close() async => closed = true;

  @override
  Future<BrowserObservation> inspect() async =>
      const BrowserObservation(evidence: 'inspect');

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
