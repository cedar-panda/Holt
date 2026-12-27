import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum ChatComposerDraftScope { conversation, groupConversation }

class ChatComposerDraftStore {
  static const String _prefix = 'chat_composer_draft_v1';
  static final Map<String, String> _pendingValues = <String, String>{};
  static final Map<String, Future<void>> _writeChains =
      <String, Future<void>>{};

  static String preferenceKey(
    ChatComposerDraftScope scope,
    String conversationId,
  ) => '$_prefix:${scope.name}:$conversationId';

  static Future<String> load(
    ChatComposerDraftScope scope,
    String conversationId,
  ) async {
    final key = preferenceKey(scope, conversationId);
    if (_pendingValues.containsKey(key)) return _pendingValues[key]!;
    final prefs = await SharedPreferences.getInstance();
    if (_pendingValues.containsKey(key)) return _pendingValues[key]!;
    return prefs.getString(key) ?? '';
  }

  static Future<bool> has(
    ChatComposerDraftScope scope,
    String conversationId,
  ) async => (await load(scope, conversationId)).isNotEmpty;

  static Future<void> _write(String key, String text) async {
    final prefs = await SharedPreferences.getInstance();
    if (text.isEmpty) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, text);
    }
  }

  static Future<void> save(
    ChatComposerDraftScope scope,
    String conversationId,
    String text,
  ) {
    final key = preferenceKey(scope, conversationId);
    _pendingValues[key] = text;
    final previous = _writeChains[key] ?? Future<void>.value();
    final write = previous.then<void>(
      (_) => _write(key, text),
      onError: (Object _, StackTrace _) => _write(key, text),
    );
    _writeChains[key] = write;
    return write.whenComplete(() {
      if (identical(_writeChains[key], write)) {
        _pendingValues.remove(key);
        _writeChains.remove(key);
      }
    });
  }
}

/// Keeps one controller tied to one durable, conversation-scoped draft.
/// Selection-only changes are ignored so moving the caret does not write disk.
class ChatComposerDraftBinding {
  ChatComposerDraftBinding({
    required this.scope,
    required this.conversationId,
    required this.controller,
  }) : _lastText = controller.text {
    controller.addListener(_handleControllerChanged);
  }

  final ChatComposerDraftScope scope;
  final String conversationId;
  final TextEditingController controller;

  String _lastText;
  bool _editedBeforeRestore = false;
  bool _restoreFinished = false;
  bool _disposed = false;

  Future<void> restore() async {
    try {
      final draft = await ChatComposerDraftStore.load(scope, conversationId);
      if (_disposed) return;
      final shouldRestore =
          !_editedBeforeRestore && controller.text.isEmpty && draft.isNotEmpty;
      _restoreFinished = true;
      if (shouldRestore) {
        controller.value = TextEditingValue(
          text: draft,
          selection: TextSelection.collapsed(offset: draft.length),
        );
      }
    } catch (error) {
      _restoreFinished = true;
      debugPrint('Composer draft restore failed: $error');
    }
  }

  void _handleControllerChanged() {
    final text = controller.text;
    if (text == _lastText) return;
    _lastText = text;
    if (!_restoreFinished) _editedBeforeRestore = true;
    _persist(text);
  }

  void _persist(String text) {
    unawaited(
      ChatComposerDraftStore.save(scope, conversationId, text).catchError(
        (Object error) => debugPrint('Composer draft save failed: $error'),
      ),
    );
  }

  void dispose() {
    if (_disposed) return;
    controller.removeListener(_handleControllerChanged);
    _persist(controller.text);
    _disposed = true;
  }
}
