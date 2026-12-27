/// 角色自己提出的作息，只擋兩種看得出來記錯的：別人的、只發生一次的。
///
/// 不要求正文先說出「我每天幾點做什麼」：平常聊天幾乎不會那樣講話，
/// 那樣要求等於什麼都記不進來。其餘交給提示詞，記錯的在作息頁刪。
abstract final class BioClockRoutineEvidence {
  static const _otherZh = r'你|妳|您|他|她|對方|对方|使用者|用戶|用户';
  static const _otherEn = r'\b(?:you|your|he|his|she|her|they|their|user)\b';
  static const _otherKo = r'너는|네가|당신|그녀';
  static const _relatives =
      r'我的?(?:媽|妈|爸|哥|姐|弟|妹|朋友|同事)|'
      r'\bmy\s+(?:mom|mother|dad|father|friend|partner|sister|brother)\b';
  static const _self = r'我|咱|\b(?:I|we|my|our)\b|나는|내가|저는|제가|우리';

  /// 「陪你」「with you」裡的你是受詞，做事的還是角色自己。
  static const _notObject =
      r'(?<![陪跟和與与同幫帮給给替為为])(?<!\bwith )(?<!\bfor )';

  static final _oneOff = RegExp(
    r'今天|今晚|今早|昨天|昨晚|明天|明早|明晚|剛才|刚才|這次|这次|'
    r'\b(?:today|tonight|yesterday|tomorrow)\b|오늘|어제|내일',
    caseSensitive: false,
  );
  static final _sentenceEnd = RegExp(r'[。！？!?；;\n]');

  static bool isOwnRoutine({
    required String visibleReply,
    required String content,
    String userName = '',
  }) {
    final activity = content.trim().toLowerCase();
    if (activity.isEmpty || _oneOff.hasMatch(activity)) return false;

    final name = userName.trim();
    final other = [
      if (name.isNotEmpty) RegExp.escape(name),
      _relatives,
      _otherZh,
      _otherEn,
      _otherKo,
    ].join('|');
    if (RegExp('^(?:$other)', caseSensitive: false).hasMatch(activity)) {
      return false;
    }

    // 正文提到這件事時，看動作前面最近的主詞是誰；沒提到就相信角色。
    final subject = RegExp(
      '$_notObject($other)|$_self',
      caseSensitive: false,
    );
    var saidOfOther = false;
    for (final sentence in visibleReply.toLowerCase().split(_sentenceEnd)) {
      final at = sentence.indexOf(activity);
      if (at < 0) continue;
      final subjects = subject.allMatches(sentence.substring(0, at));
      if (subjects.isEmpty) continue;
      if (subjects.last.group(1) == null) return true;
      saidOfOther = true;
    }
    return !saidOfOther;
  }
}
