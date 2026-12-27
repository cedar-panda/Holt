import 'dart:async';
import 'dart:typed_data';

import 'tool_runner.dart';
import 'public_web_uri.dart';

enum BrowserActionKind {
  open,
  inspect,
  tap,
  type,
  scroll,
  back,
  screenshot,
  finish,
}

final class BrowserActionRequest {
  const BrowserActionRequest({
    required this.kind,
    this.url,
    this.element,
    this.text,
    this.direction,
  });

  final BrowserActionKind kind;
  final Uri? url;
  final int? element;
  final String? text;
  final String? direction;

  static BrowserActionRequest parse(Map<String, Object?> arguments) {
    final action = arguments['action']?.toString().trim().toLowerCase() ?? '';
    final kind = BrowserActionKind.values.where(
      (value) => value.name == action,
    );
    if (kind.isEmpty) {
      throw const ToolInputException('browser.act action is invalid.');
    }
    final resolved = kind.single;
    final allowedKeys = <String>{'action'};
    Uri? url;
    int? element;
    String? text;
    String? direction;
    switch (resolved) {
      case BrowserActionKind.open:
        allowedKeys.add('url');
        final raw = arguments['url']?.toString().trim() ?? '';
        url = safeWebSearchSourceUri(raw);
        if (url == null) {
          throw const ToolInputException(
            'browser.act only opens safe public HTTPS URLs.',
          );
        }
      case BrowserActionKind.tap:
        allowedKeys.add('element');
        element = _elementNumber(arguments['element']);
      case BrowserActionKind.type:
        allowedKeys.addAll(<String>{'element', 'text'});
        element = _elementNumber(arguments['element']);
        text = arguments['text']?.toString() ?? '';
        if (text.trim().isEmpty || text.runes.length > 200) {
          throw const ToolInputException(
            'browser.act text must contain 1 to 200 characters.',
          );
        }
      case BrowserActionKind.scroll:
        allowedKeys.add('direction');
        direction = arguments['direction']?.toString().trim().toLowerCase();
        if (direction != 'up' && direction != 'down') {
          throw const ToolInputException(
            'browser.act scroll direction must be up or down.',
          );
        }
      case BrowserActionKind.inspect:
      case BrowserActionKind.back:
      case BrowserActionKind.screenshot:
      case BrowserActionKind.finish:
        break;
    }
    if (arguments.keys.any((key) => !allowedKeys.contains(key))) {
      throw const ToolInputException(
        'browser.act contains unsupported arguments.',
      );
    }
    return BrowserActionRequest(
      kind: resolved,
      url: url,
      element: element,
      text: text,
      direction: direction,
    );
  }

  static int _elementNumber(Object? value) {
    final number = value is int ? value : int.tryParse(value?.toString() ?? '');
    if (number == null || number < 1 || number > 40) {
      throw const ToolInputException(
        'browser.act element must be between 1 and 40.',
      );
    }
    return number;
  }
}

final class BrowserObservation {
  const BrowserObservation({
    required this.evidence,
    this.screenshotBytes,
    this.finished = false,
  });

  final String evidence;
  final Uint8List? screenshotBytes;
  final bool finished;
}

abstract interface class BrowserPageController {
  Future<BrowserObservation> inspect();
  Future<BrowserObservation> tap(int element);
  Future<BrowserObservation> type(int element, String text);
  Future<BrowserObservation> scroll(String direction);
  Future<BrowserObservation> back();
  Future<BrowserObservation> screenshot();
  Future<void> close();
}

final class BrowserAutomationSession {
  BrowserAutomationSession(this.initialUrl);

  final Uri initialUrl;
  final Completer<BrowserPageController> _ready =
      Completer<BrowserPageController>();
  BrowserPageController? _controller;
  bool _closed = false;

  bool get isClosed => _closed;

  void attach(BrowserPageController controller) {
    if (_closed) {
      unawaited(controller.close());
      return;
    }
    _controller = controller;
    if (!_ready.isCompleted) _ready.complete(controller);
  }

  void detach(BrowserPageController controller) {
    if (identical(_controller, controller)) _controller = null;
    _closed = true;
    if (!_ready.isCompleted) {
      _ready.completeError(StateError('Browser closed before it was ready.'));
    }
  }

  Future<BrowserPageController> controller() async {
    if (_closed) throw StateError('Browser session is closed.');
    return _controller ?? _ready.future;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _controller?.close();
  }
}

typedef BrowserSessionLauncher =
    Future<void> Function(BrowserAutomationSession session);

final class BrowserAutomationService {
  BrowserAutomationService({required BrowserSessionLauncher launchSession})
    : _launchSession = launchSession;

  final BrowserSessionLauncher _launchSession;
  BrowserAutomationSession? _activeSession;

  bool get hasActiveSession => _activeSession?.isClosed == false;

  Future<BrowserObservation> execute(BrowserActionRequest request) async {
    if (request.kind == BrowserActionKind.open) {
      await _activeSession?.close();
      final session = BrowserAutomationSession(request.url!);
      _activeSession = session;
      await _launchSession(session);
      return (await session.controller()).inspect();
    }
    final session = _activeSession;
    if (session == null || session.isClosed) {
      throw const ToolInputException(
        'Open a browser page before using browser.act.',
      );
    }
    final controller = await session.controller();
    return switch (request.kind) {
      BrowserActionKind.inspect => controller.inspect(),
      BrowserActionKind.tap => controller.tap(request.element!),
      BrowserActionKind.type => controller.type(
        request.element!,
        request.text!,
      ),
      BrowserActionKind.scroll => controller.scroll(request.direction!),
      BrowserActionKind.back => controller.back(),
      BrowserActionKind.screenshot => controller.screenshot(),
      BrowserActionKind.finish => _finish(session),
      BrowserActionKind.open => throw StateError('Handled above.'),
    };
  }

  Future<BrowserObservation> _finish(BrowserAutomationSession session) async {
    await session.close();
    if (identical(_activeSession, session)) _activeSession = null;
    return const BrowserObservation(
      evidence: 'The controlled browser session is finished.',
      finished: true,
    );
  }

  Future<void> close() async {
    final session = _activeSession;
    _activeSession = null;
    await session?.close();
  }
}

typedef BrowserOpenPermission = Future<bool> Function(Uri url);

final class BrowserToolBridge {
  BrowserToolBridge({
    required this.service,
    required BrowserOpenPermission confirmOpen,
  }) : _confirmOpen = confirmOpen;

  static const String toolName = 'browser.act';

  final BrowserAutomationService service;
  final BrowserOpenPermission _confirmOpen;

  ToolDefinition createDefinition() => ToolDefinition(
    name: toolName,
    description: 'Operate one visible, isolated public HTTPS webpage.',
    permission: ToolPermissionRequirement.network,
    timeout: const Duration(seconds: 25),
    validateArguments: (arguments) {
      try {
        BrowserActionRequest.parse(arguments);
        return null;
      } on ToolInputException catch (error) {
        return error.message;
      }
    },
    liveHandler: (call, context, cancellationToken) async {
      cancellationToken.throwIfCancelled();
      final request = BrowserActionRequest.parse(call.arguments);
      final result = await service.execute(request);
      cancellationToken.throwIfCancelled();
      return result;
    },
  );

  Future<ToolPermissionDecision> requestPermission({
    required ToolCall call,
    required ToolDefinition definition,
    required ToolContext context,
    required ToolCancellationToken cancellationToken,
  }) async {
    cancellationToken.throwIfCancelled();
    if (call.name != toolName || context.mode != ToolRunMode.live) {
      return ToolPermissionDecision.deny;
    }
    final request = BrowserActionRequest.parse(call.arguments);
    if (request.kind == BrowserActionKind.open) {
      return await _confirmOpen(request.url!)
          ? ToolPermissionDecision.allow
          : ToolPermissionDecision.deny;
    }
    return service.hasActiveSession
        ? ToolPermissionDecision.allow
        : ToolPermissionDecision.deny;
  }
}
