/// 記憶正文開頭的記錄日期 `[2026/12/23]`。
///
/// 舊資料只有 `[12/23]` 或完全沒寫，跨年後分不出是哪一年；讀寫都經過這裡，
/// 格式只有一份。完全沒寫的只補年份，寫成 `[2026]`。
abstract final class MemoryDatePrefix {
  static final RegExp pattern = RegExp(
    r'^\[(?:(?:(\d{4})[/-])?(\d{1,2})[/-](\d{1,2})|20\d{2})\]\s*',
  );

  /// 沒寫日期的舊記憶都是 2026 年記下的。裝置已經進到 2027 就不再補：
  /// 那時分不出是哪一年寫的。
  static const int _undatedYear = 2026;

  /// 新記憶寫入時加上當天日期。模型自己已經寫了今天就換成完整格式。
  static String stamp(String content, DateTime date) {
    final match = pattern.firstMatch(content);
    final sameDay =
        match != null &&
        match.group(2) != null &&
        int.parse(match.group(2)!) == date.month &&
        int.parse(match.group(3)!) == date.day;
    final body = sameDay ? content.substring(match.end) : content;
    return '[${date.year}/${date.month}/${date.day}] $body';
  }

  /// 替舊記憶補年份；不用補就回 null。
  ///
  /// `[月/日]` 的記錄日期不會晚於建立時間，所以比建立日還晚的一定是前一年
  /// （1 月整理 12 月的記憶）。留一天給時區誤差。
  static String? withYear(
    String content,
    DateTime createdAt, {
    required DateTime now,
  }) {
    final match = pattern.firstMatch(content);
    if (match == null) {
      return now.year == _undatedYear ? '[$_undatedYear] $content' : null;
    }
    if (match.group(1) != null || match.group(2) == null) return null;
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    final created = createdAt.toLocal();
    final isLater = DateTime(
      created.year,
      month,
      day,
    ).isAfter(DateTime(created.year, created.month, created.day + 1));
    final year = isLater ? created.year - 1 : created.year;
    return '[$year/$month/$day] ${content.substring(match.end)}';
  }

  static String strip(String content) => content.replaceFirst(pattern, '');

  /// 還原成補年份之前的樣子，只給向量雜湊用。
  static String withoutYear(String content) => content.replaceFirstMapped(
    pattern,
    (match) => match.group(2) == null
        ? ''
        : '[${match.group(2)}/${match.group(3)}] ',
  );
}
