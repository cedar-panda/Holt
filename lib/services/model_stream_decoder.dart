import 'protocol_tags.dart';

/// Incrementally separates user-visible prose from Holt's hidden action
/// protocol while provider chunks are still arriving.
///
/// The raw provider response must be stored separately for action processing.
/// This decoder owns presentation only: hidden XML/JSON actions are never
/// appended to the visible stream, so they cannot flash and then reflow the
/// completed reply.
class ModelStreamDecoder {
  ModelStreamDecoder();

  static const String jsonActionStart = '[[HOLT_ACTIONS]]';
  static const String jsonActionEnd = '[[/HOLT_ACTIONS]]';
  static const Map<String, String> _specialThinkingOpeners = <String, String>{
    '◁think▷': '◁/think▷',
    '<|begin_of_thought|>': '<|end_of_thought|>',
  };
  static final Set<String> _specialThinkingClosers = _specialThinkingOpeners
      .values
      .toSet();
  static final Set<String> _specialThinkingMarkers = <String>{
    ..._specialThinkingOpeners.keys,
    ..._specialThinkingClosers,
  };

  /// Bare JSON action blocks the model sometimes outputs without sentinels.
  /// Only matched as a prefix of the `{` currently being examined.
  static final RegExp _bareJsonActionStart = ProtocolTags.bareJsonActionStart;

  static const Set<String> _blockTags = <String>{
    ...ProtocolTags.block,
    'think',
    'thinking',
    'thought',
  };

  static const Set<String> _standaloneTags = ProtocolTags.standalone;

  static final Set<String> _knownTags = <String>{
    ..._blockTags,
    ..._standaloneTags,
  };

  String _pending = '';
  String _heldWhitespace = '';
  String? _hiddenClose;

  /// When hiding a bare JSON action block (no sentinels), track brace depth
  /// to find the matching closing `}`. Braces inside JSON strings (for
  /// example a free-text `note`) are ignored.
  int _jsonBraceDepth = 0;
  bool _jsonInString = false;
  bool _jsonEscaped = false;

  /// Adds a provider chunk and returns only newly available visible text.
  String add(String chunk, {void Function()? onOrphanThinkingClosed}) {
    if (chunk.isEmpty) return '';
    _pending += chunk;
    final out = StringBuffer();
    _drain(
      out,
      finishing: false,
      onOrphanThinkingClosed: onOrphanThinkingClosed,
    );
    return out.toString();
  }

  /// Flushes a final non-protocol fragment. An unfinished hidden action stays
  /// hidden fail-closed instead of leaking its payload into the reply.
  String close({void Function()? onOrphanThinkingClosed}) {
    final out = StringBuffer();
    _drain(
      out,
      finishing: true,
      onOrphanThinkingClosed: onOrphanThinkingClosed,
    );
    if (_hiddenClose == null && _jsonBraceDepth == 0 && _pending.isNotEmpty) {
      _emitVisible(_pending, out);
    }
    _pending = '';
    if (_hiddenClose == null &&
        _jsonBraceDepth == 0 &&
        _heldWhitespace.isNotEmpty) {
      out.write(_heldWhitespace);
    }
    _heldWhitespace = '';
    _resetJson();
    return out.toString();
  }

  void reset() {
    _pending = '';
    _heldWhitespace = '';
    _hiddenClose = null;
    _resetJson();
  }

  void _resetJson() {
    _jsonBraceDepth = 0;
    _jsonInString = false;
    _jsonEscaped = false;
  }

  void _drain(
    StringBuffer out, {
    required bool finishing,
    void Function()? onOrphanThinkingClosed,
  }) {
    while (_pending.isNotEmpty) {
      final hiddenClose = _hiddenClose;
      if (hiddenClose != null) {
        final closeRange = _hiddenCloseRange(_pending, hiddenClose);
        if (closeRange != null) {
          _pending = _pending.substring(closeRange.end);
          _hiddenClose = null;
          _heldWhitespace = '';
          continue;
        }
        if (finishing) {
          _pending = '';
          _heldWhitespace = '';
          return;
        }
        final keep = hiddenClose.length + 16;
        if (_pending.length > keep) {
          _pending = _pending.substring(_pending.length - keep);
        }
        return;
      }

      // ── Bare JSON action block (brace-depth tracking) ──
      if (_jsonBraceDepth > 0) {
        for (var i = 0; i < _pending.length; i++) {
          final ch = _pending.codeUnitAt(i);
          if (_jsonInString) {
            if (_jsonEscaped) {
              _jsonEscaped = false;
            } else if (ch == 0x5C) {
              _jsonEscaped = true;
            } else if (ch == 0x22) {
              _jsonInString = false;
            }
            continue;
          }
          if (ch == 0x22) {
            _jsonInString = true;
          } else if (ch == 0x7B) {
            _jsonBraceDepth++;
          } else if (ch == 0x7D) {
            _jsonBraceDepth--;
            if (_jsonBraceDepth == 0) {
              _pending = _pending.substring(i + 1);
              _heldWhitespace = '';
              _resetJson();
              break;
            }
          }
        }
        if (_jsonBraceDepth > 0) {
          // Still inside the JSON block — consume everything.
          _pending = '';
          return;
        }
        continue;
      }

      final xmlIndex = _pending.indexOf('<');
      final jsonIndex = _pending.indexOf('[');
      final braceIndex = _pending.indexOf('{');
      final triangleIndex = _pending.indexOf('◁');
      final candidateIndex = _firstOfFour(
        xmlIndex,
        jsonIndex,
        braceIndex,
        triangleIndex,
      );
      if (candidateIndex < 0) {
        _emitVisible(_pending, out);
        _pending = '';
        return;
      }
      if (candidateIndex > 0) {
        _emitVisible(_pending.substring(0, candidateIndex), out);
        _pending = _pending.substring(candidateIndex);
        continue;
      }

      final lowerPending = _pending.toLowerCase();
      String? specialMarker;
      for (final marker in _specialThinkingMarkers) {
        if (lowerPending.startsWith(marker)) {
          specialMarker = marker;
          break;
        }
      }
      if (specialMarker != null) {
        _pending = _pending.substring(specialMarker.length);
        _heldWhitespace = '';
        final close = _specialThinkingOpeners[specialMarker];
        if (close != null) {
          _hiddenClose = close;
        } else {
          out.clear();
          onOrphanThinkingClosed?.call();
        }
        continue;
      }
      if (!finishing &&
          _specialThinkingMarkers.any(
            (marker) => marker.startsWith(lowerPending),
          )) {
        return;
      }
      if (_pending.startsWith('◁')) {
        _emitVisible(_pending[0], out);
        _pending = _pending.substring(1);
        continue;
      }

      // ── Bare JSON action: {"actions":[ or {"type":"call.start" ──
      if (_pending.startsWith('{')) {
        if (_bareJsonActionStart.matchAsPrefix(_pending) != null) {
          _resetJson();
          _jsonBraceDepth = 1;
          _pending = _pending.substring(1);
          _heldWhitespace = '';
          continue;
        }
        if (!finishing && ProtocolTags.couldBeBareJsonAction(_pending)) {
          // Could still become a bare action — wait for more.
          return;
        }
        // Not an action block — emit the brace as visible text.
        _emitVisible(_pending[0], out);
        _pending = _pending.substring(1);
        continue;
      }

      if (_pending.startsWith('[')) {
        if (jsonActionStart.startsWith(_pending) && !finishing) return;
        if (_pending.startsWith(jsonActionStart)) {
          _pending = _pending.substring(jsonActionStart.length);
          _hiddenClose = jsonActionEnd;
          _heldWhitespace = '';
          continue;
        }
        _emitVisible(_pending[0], out);
        _pending = _pending.substring(1);
        continue;
      }

      final tagEnd = _pending.indexOf('>');
      if (tagEnd < 0) {
        if (!finishing && _couldBeKnownTagPrefix(_pending)) return;
        _emitVisible(_pending[0], out);
        _pending = _pending.substring(1);
        continue;
      }

      final opening = _pending.substring(0, tagEnd + 1);
      final match = RegExp(
        r'^<\s*(/?)\s*([A-Za-z_][A-Za-z0-9_:.-]*)\b',
      ).firstMatch(opening);
      final isClose = match?.group(1)?.isNotEmpty ?? false;
      final name = match?.group(2)?.toLowerCase();
      final isAction = name != null && ProtocolTags.isActionTag(name);
      if (name == null || (!isAction && !_knownTags.contains(name))) {
        _emitVisible(opening, out);
        _pending = _pending.substring(tagEnd + 1);
        continue;
      }

      _pending = _pending.substring(tagEnd + 1);
      _heldWhitespace = '';
      if (isClose) {
        if (const <String>{'think', 'thinking', 'thought'}.contains(name)) {
          out.clear();
          onOrphanThinkingClosed?.call();
        }
        continue;
      }
      final selfClosing = opening.trimRight().endsWith('/>');
      if ((isAction || _blockTags.contains(name)) && !selfClosing) {
        _hiddenClose = '</$name>';
      }
    }
  }

  void _emitVisible(String value, StringBuffer out) {
    if (value.isEmpty) return;
    for (final rune in value.runes) {
      final character = String.fromCharCode(rune);
      if (RegExp(r'\s').hasMatch(character)) {
        _heldWhitespace += character;
      } else {
        if (_heldWhitespace.isNotEmpty) {
          out.write(_heldWhitespace);
          _heldWhitespace = '';
        }
        out.write(character);
      }
    }
  }

  static int _firstCandidate(int xmlIndex, int jsonIndex) {
    if (xmlIndex < 0) return jsonIndex;
    if (jsonIndex < 0) return xmlIndex;
    return xmlIndex < jsonIndex ? xmlIndex : jsonIndex;
  }

  static int _firstOfThree(int a, int b, int c) =>
      _firstCandidate(_firstCandidate(a, b), c);

  static int _firstOfFour(int a, int b, int c, int d) =>
      _firstCandidate(_firstOfThree(a, b, c), d);

  static int _indexOfIgnoreCase(String value, String needle) =>
      value.toLowerCase().indexOf(needle.toLowerCase());

  static ({int start, int end})? _hiddenCloseRange(String value, String close) {
    if (close.startsWith('</') && close.endsWith('>')) {
      final name = close.substring(2, close.length - 1);
      final match = RegExp(
        '</\\s*${RegExp.escape(name)}\\s*>',
        caseSensitive: false,
      ).firstMatch(value);
      if (match != null) return (start: match.start, end: match.end);
      return null;
    }
    final start = _indexOfIgnoreCase(value, close);
    return start < 0 ? null : (start: start, end: start + close.length);
  }

  static bool _couldBeKnownTagPrefix(String value) {
    final normalized = value.toLowerCase().replaceFirst(RegExp(r'^<\s*'), '');
    if (normalized.isEmpty) return true;
    final name = normalized.split(RegExp(r'[\s>/]')).first;
    return _knownTags.any((known) => known.startsWith(name)) ||
        ProtocolTags.couldBeActionTag(name);
  }
}
