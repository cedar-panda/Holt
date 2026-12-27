import 'package:characters/characters.dart';

String truncateGraphemes(String value, int maxLength) {
  if (maxLength <= 0) return '';
  final graphemes = value.characters;
  return graphemes.length <= maxLength
      ? value
      : graphemes.take(maxLength).toString();
}

final RegExp _stageTag = RegExp(r'\[[^\[\]\n]*(?:\] ?|$)', multiLine: true);

/// 模型寫給人看的一句短話（悄悄話、首頁問候）會把語音用的 `[softly]`
/// 一起帶進來；被字數截斷、沒有收尾的也算。
String stripStageTags(String value) =>
    value.replaceAll(_stageTag, '').replaceAll(RegExp(' {2,}'), ' ').trim();
