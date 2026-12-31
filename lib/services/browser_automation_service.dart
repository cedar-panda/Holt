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
  final Completer<BrowserPageController?> _ready =
      Completer<BrowserPageController?>();
  final Completer<void> _closedSignal = Completer<void>();
  BrowserPageController? _controller;
  Future<void> Function()? _closePage;
  bool _loadFailed = false;
  bool _closed = false;

  bool get isClosed => _closed;
  Future<void> get whenClosed => _closedSignal.future;

  void registerPageCloser(Future<void> Function() closePage) {
    if (_closed) {
      unawaited(closePage());
    } else {
      _closePage = closePage;
    }
  }

  void attach(BrowserPageController controller) {
    if (_closed) {
      unawaited(controller.close());
      return;
    }
    _controller = controller;
    if (!_ready.isCompleted) _ready.complete(controller);
  }

  void failLoad() {
    if (_ready.isCompleted) return;
    _loadFailed = true;
    _ready.complete(null);
  }

  void detach(BrowserPageController controller) {
    if (identical(_controller, controller)) _controller = null;
    _markClosed();
    _closePage = null;
  }

  Future<BrowserPageController> controller() async {
    final controller = _controller ?? await _ready.future;
    if (_loadFailed && !_closed) {
      throw ToolReportedException(
        safeMessage: 'Browser page could not be loaded.',
        domainCode: 'browser.load_failed',
      );
    }
    if (_closed || controller == null) throw const ToolCancelledException();
    return controller;
  }

  Future<T> untilClosed<T>(Future<T> operation) => Future.any<T>([
    operation,
    _closedSignal.future.then<T>((_) => throw const ToolCancelledException()),
  ]);

  void _markClosed() {
    if (_closed) return;
    _closed = true;
    if (!_ready.isCompleted) _ready.complete(null);
    _closedSignal.complete();
  }

  Future<void> close() async {
    if (_closed) return;
    _markClosed();
    final closePage = _closePage;
    _closePage = null;
    if (closePage != null) {
      await closePage();
    } else {
      await _controller?.close();
    }
  }
}

typedef BrowserSessionLauncher =
    Future<void> Function(BrowserAutomationSession session);

final class BrowserAutomationService {
  BrowserAutomationService({required BrowserSessionLauncher launchSession})
    : _launchSession = launchSession;

  final BrowserSessionLauncher _launchSession;
  BrowserAutomationSession? _activeSession;

  static const pageLoadTimeout = Duration(seconds: 60);
  static const operationTimeout = Duration(seconds: 15);
  static const loadTimeoutCode = 'browser.load_timeout';
  static const operationTimeoutCode = 'browser.operation_timeout';

  bool get hasActiveSession => _activeSession?.isClosed == false;

  Future<BrowserObservation> execute(
    BrowserActionRequest request, {
    ToolCancellationToken? cancellationToken,
  }) async {
    cancellationToken?.throwIfCancelled();
    final opening = request.kind == BrowserActionKind.open;
    final previous = _activeSession;
    final session = opening ? BrowserAutomationSession(request.url!) : previous;
    if (session == null || session.isClosed) {
      throw const ToolInputException(
        'Open a browser page before using browser.act.',
      );
    }
    if (opening) {
      _activeSession = session;
      unawaited(
        session.whenClosed.then((_) {
          if (identical(_activeSession, session)) _activeSession = null;
        }),
      );
    }
    final unlink = cancellationToken?.addListener((_) {
      unawaited(_closeSession(session));
    });
    var waitingForPage = opening;
    try {
      if (opening) {
        await session
            .untilClosed(() async {
              await previous?.close();
              if (session.isClosed) throw const ToolCancelledException();
              await _launchSession(session);
              return session.controller();
            }())
            .timeout(pageLoadTimeout);
        waitingForPage = false;
      }
      if (request.kind == BrowserActionKind.finish) {
        return await _finish(session);
      }
      return await session
          .untilClosed(() async {
            final controller = await session.controller();
            cancellationToken?.throwIfCancelled();
            return switch (request.kind) {
              BrowserActionKind.open ||
              BrowserActionKind.inspect => controller.inspect(),
              BrowserActionKind.tap => controller.tap(request.element!),
              BrowserActionKind.type => controller.type(
                request.element!,
                request.text!,
              ),
              BrowserActionKind.scroll => controller.scroll(request.direction!),
              BrowserActionKind.back => controller.back(),
              BrowserActionKind.screenshot => controller.screenshot(),
              BrowserActionKind.finish => throw StateError('Handled above.'),
            };
          }())
          .timeout(operationTimeout);
    } on TimeoutException {
      await _closeSession(session);
      throw ToolTimeoutException(
        message: waitingForPage
            ? 'Browser page loading timed out.'
            : 'Browser operation timed out.',
        domainCode: waitingForPage ? loadTimeoutCode : operationTimeoutCode,
      );
    } on ToolReportedException {
      await _closeSession(session);
      rethrow;
    } finally {
      unlink?.call();
    }
  }

  Future<BrowserObservation> _finish(BrowserAutomationSession session) async {
    await _closeSession(session);
    return const BrowserObservation(
      evidence: 'The controlled browser session is finished.',
      finished: true,
    );
  }

  Future<void> _closeSession(BrowserAutomationSession session) async {
    if (identical(_activeSession, session)) _activeSession = null;
    await session.close();
  }

  Future<void> close() async {
    final session = _activeSession;
    _activeSession = null;
    await session?.close();
  }
}

typedef BrowserOpenPermission =
    Future<bool> Function(Uri url, ToolCancellationToken cancellationToken);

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
    timeout: const Duration(seconds: 80),
    timeoutStartsAfterPermission: true,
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
      final result = await service.execute(
        request,
        cancellationToken: cancellationToken,
      );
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
      final confirmed = await Future.any<bool>([
        _confirmOpen(request.url!, cancellationToken),
        cancellationToken.whenCancelled.then<bool>(
          (reason) => throw ToolCancelledException(reason),
        ),
      ]);
      return confirmed
          ? ToolPermissionDecision.allow
          : ToolPermissionDecision.deny;
    }
    return service.hasActiveSession
        ? ToolPermissionDecision.allow
        : ToolPermissionDecision.deny;
  }
}
