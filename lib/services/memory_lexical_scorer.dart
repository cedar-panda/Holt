import 'dart:math';

import '../models/memory.dart';
import 'recall_text_matcher.dart';

/// 每輪記憶注入用的字詞評分：對同一角色車道的活躍記憶即時計算 BM25。
///
/// 中文沒有空白分詞，SQLite trigram 又看不見兩字詞（「射箭」「孩子」），
/// 逐字二元組則會切出「完就」「我了」這類跨詞碎片。這裡只取兩側都是實義字的
/// 相鄰兩字，加上夠稀有的單字（如「崽」）；查詢端的疊字（崽崽、抱抱）還原成
/// 單字。純 Dart 計算，iOS／Android／Web 行為一致，不依賴平台 SQLite 是否帶
/// FTS5 或分詞擴展，也不需要改資料表或任何寫入路徑。
abstract final class MemoryLexicalScorer {
  static const double _k1 = 1.2;
  static const double _b = 0.75;

  /// 觸發詞是寫入者明確指定的召回入口，詞頻加權。
  static const int _triggerTermBoost = 2;

  /// 單字只有在不超過這個比例的記憶裡出現時才計分；常見單字是雜訊。
  static const double _rareCharDocumentRatio = 0.03;

  /// 門檻 = 係數 × ln(1 + 記憶數)：記憶越多，單一巧合命中越不可信。
  static const double _minScorePerLogDocs = 0.85;

  /// 記憶少於此數時任何字詞命中都有意義；BM25 的 IDF 在極小語料下不穩定。
  static const int _smallCorpusSize = 12;

  /// 虛字與代詞：與它相鄰的兩字多半是跨詞碎片，不當成詞。
  static const String _functionChars =
      '我你他她它們们的了是在就都也還还要會会很嗎吗呢吧啊呀嘛哦喔着著過过'
      '被把給给和跟與与或這这那個个一不有沒没好嗯哈欸誒喲呃';

  /// [RecallTextMatcher] 常用詞之外，日常閒聊裡幾乎每段都會出現的時間與泛稱詞。
  static const Set<String> _extraStopTerms = <String>{
    '今天',
    '明天',
    '昨天',
    '今晚',
    '晚上',
    '早上',
    '時候',
    '时候',
    '東西',
    '东西',
    '為什',
    '为什',
    '麼樣',
    '么样',
    '怎樣',
    '怎样',
  };

  static final RegExp _systemMarker = RegExp(r'\[[a-z_]+:[^\]]*\]');
  static final RegExp _latinOrNumber = RegExp(r'[a-z]{3,}|\d+(?:/\d+)+|\d{3,}');
  static final RegExp _cjkRun = RegExp(r'[㐀-鿿]+');
  static final RegExp _triggerSeparators = RegExp(r'[,，、;；|｜=＝]+');

  /// 依分數排序回傳過門檻的記憶（同分時提及次數多、較新者優先）。
  static List<({Memory memory, double score})> rank(
    String query,
    List<Memory> memories, {
    required int limit,
  }) {
    if (limit <= 0 || memories.isEmpty) return const [];
    final queryTerms = _terms(query, query: true).toSet();
    if (queryTerms.isEmpty) return const [];

    final hitsByDoc = <Map<String, int>>[];
    final lengths = <int>[];
    final documentFrequency = <String, int>{};
    var totalLength = 0;
    for (final memory in memories) {
      final hits = <String, int>{};
      var length = 0;
      void count(String text, int weight) {
        for (final term in _terms(text, query: false)) {
          length += weight;
          if (queryTerms.contains(term)) {
            hits[term] = (hits[term] ?? 0) + weight;
          }
        }
      }

      count(memory.content, 1);
      count(
        memory.triggers.replaceAll(_triggerSeparators, ' '),
        _triggerTermBoost,
      );
      for (final term in hits.keys) {
        documentFrequency[term] = (documentFrequency[term] ?? 0) + 1;
      }
      hitsByDoc.add(hits);
      lengths.add(length);
      totalLength += length;
    }

    final docCount = memories.length;
    final averageLength = max(1.0, totalLength / docCount);
    final rareCharLimit = max(1.0, docCount * _rareCharDocumentRatio);
    final minScore = docCount < _smallCorpusSize
        ? 0.0
        : _minScorePerLogDocs * log(1 + docCount);

    final ranked = <({Memory memory, double score})>[];
    for (var index = 0; index < docCount; index++) {
      var score = 0.0;
      hitsByDoc[index].forEach((term, frequency) {
        final docsWithTerm = documentFrequency[term]!;
        if (term.length == 1 && docsWithTerm > rareCharLimit) return;
        final idf = log(
          1 + (docCount - docsWithTerm + 0.5) / (docsWithTerm + 0.5),
        );
        final norm =
            frequency + _k1 * (1 - _b + _b * lengths[index] / averageLength);
        score += idf * frequency * (_k1 + 1) / norm;
      });
      if (score > 0 && score >= minScore) {
        ranked.add((memory: memories[index], score: score));
      }
    }
    ranked.sort((left, right) {
      final byScore = right.score.compareTo(left.score);
      if (byScore != 0) return byScore;
      final byMentions = right.memory.mentionCount.compareTo(
        left.memory.mentionCount,
      );
      if (byMentions != 0) return byMentions;
      return right.memory.updatedAt.compareTo(left.memory.updatedAt);
    });
    return ranked.take(limit).toList(growable: false);
  }

  /// 記憶端額外保留稀有單字（供「崽」這類單字查詢命中）；查詢端只把疊字還原為
  /// 單字，避免一句話裡每個字都去碰運氣。
  static List<String> _terms(String text, {required bool query}) {
    final normalized = text.toLowerCase().replaceAll(_systemMarker, ' ');
    final terms = <String>[
      for (final match in _latinOrNumber.allMatches(normalized))
        match.group(0)!,
    ];
    for (final match in _cjkRun.allMatches(normalized)) {
      final run = match.group(0)!;
      if (!query) {
        for (var i = 0; i < run.length; i++) {
          if (!_functionChars.contains(run[i])) terms.add(run[i]);
        }
      }
      for (var i = 0; i + 1 < run.length; i++) {
        final left = run[i];
        final right = run[i + 1];
        if (left == right) {
          if (query && !_functionChars.contains(left)) terms.add(left);
        } else if (!_functionChars.contains(left) &&
            !_functionChars.contains(right)) {
          terms.add('$left$right');
        }
      }
    }
    return terms
        .where(
          (term) =>
              !_extraStopTerms.contains(term) &&
              !RecallTextMatcher.isCommonCjkTerm(term),
        )
        .toList(growable: false);
  }
}
