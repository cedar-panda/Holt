import 'recall_text_matcher.dart';

/// Keeps stored memory triggers inside the same lexical boundary used by
/// [RecallTextMatcher]. Invalid one-character CJK triggers are expanded only
/// when the memory text supplies adjacent context; otherwise they are dropped.
abstract final class MemoryTriggerPolicy {
  static final RegExp _separator = RegExp(r'[,，、;；\n]+');
  static final RegExp _latinWord = RegExp(r'[A-Za-z0-9]+');
  static const Set<String> _nounSuffixes = <String>{
    '子',
    '兒',
    '儿',
    '仔',
    '寶',
    '宝',
  };
  static const Set<String> _weakCjkContext = <String>{
    '的',
    '了',
    '著',
    '着',
    '在',
    '和',
    '與',
    '与',
    '及',
    '或',
    '把',
    '被',
    '將',
    '将',
    '我',
    '你',
    '他',
    '她',
    '它',
    '們',
    '们',
    '這',
    '这',
    '那',
    '個',
    '个',
    '一',
  };

  static String normalize(
    String raw, {
    required String content,
    int? maxItems,
  }) {
    if (raw.trim().isEmpty) return '';
    final result = <String>[];
    final seen = <String>{};
    for (final part in raw.split(_separator)) {
      final trigger = _clean(part);
      if (trigger.isEmpty) continue;
      final usable = RecallTextMatcher.isUsableKeyword(trigger)
          ? trigger
          : _expandFromContent(trigger, content);
      if (usable == null || !RecallTextMatcher.isUsableKeyword(usable)) {
        continue;
      }
      final key = usable.toLowerCase().replaceAll(RegExp(r'\s+'), '');
      if (!seen.add(key)) continue;
      result.add(usable);
      if (maxItems != null && result.length >= maxItems) break;
    }
    return result.join(',');
  }

  static String _clean(String raw) => raw
      .trim()
      .replaceFirst(RegExp(r'^[@#]+'), '')
      .replaceAll(RegExp(r'''^["'「『]+|["'」』]+$'''), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static String? _expandFromContent(String trigger, String content) {
    final triggerRunes = trigger.runes.toList(growable: false);
    if (triggerRunes.length == 1 && _isCjk(triggerRunes.single)) {
      return _expandSingleCjk(triggerRunes.single, content);
    }
    final compact = trigger.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    if (compact.isEmpty || compact.length >= 3) return null;
    final candidates =
        _latinWord
            .allMatches(content)
            .map((match) => match.group(0)!)
            .where(
              (word) =>
                  word.toLowerCase().contains(compact) &&
                  RecallTextMatcher.isUsableKeyword(word),
            )
            .toList(growable: false)
          ..sort((left, right) => left.length.compareTo(right.length));
    return candidates.isEmpty ? null : candidates.first;
  }

  static String? _expandSingleCjk(int triggerRune, String content) {
    final runes = content.runes.toList(growable: false);
    for (var index = 0; index < runes.length; index++) {
      if (runes[index] != triggerRune) continue;
      final current = String.fromCharCode(triggerRune);
      final left1 = _cjkAt(runes, index - 1);
      final left2 = _cjkAt(runes, index - 2);
      final right1 = _cjkAt(runes, index + 1);

      if (right1 != null && _nounSuffixes.contains(right1)) {
        return '$current$right1';
      }
      if (left2 != null &&
          left1 != null &&
          !_weakCjkContext.contains(left2) &&
          !_weakCjkContext.contains(left1)) {
        return '$left2$left1$current';
      }
      if (left1 != null && !_weakCjkContext.contains(left1)) {
        return '$left1$current';
      }
    }
    return null;
  }

  static String? _cjkAt(List<int> runes, int index) {
    if (index < 0 || index >= runes.length || !_isCjk(runes[index])) {
      return null;
    }
    return String.fromCharCode(runes[index]);
  }

  static bool _isCjk(int rune) =>
      (rune >= 0x3400 && rune <= 0x9fff) ||
      (rune >= 0x3040 && rune <= 0x30ff) ||
      (rune >= 0xac00 && rune <= 0xd7af);
}
