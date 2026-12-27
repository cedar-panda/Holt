import 'solar_term.dart';

/// Request-only temporal context for ordinary daily conversations.
///
/// Message timestamps remain local metadata. These helpers only format the
/// small live-state hints sent with the current request.
abstract final class ConversationTimeContext {
  static const Duration gapThreshold = Duration(minutes: 5);

  /// 跨年提醒從 12/31 傍晚一路帶到元旦天亮前。
  static const int _newYearEveFromHour = 18;
  static const int _newYearUntilHour = 6;

  static String buildNewYearPrompt({
    required DateTime now,
    required String userName,
    required String locale,
  }) {
    final isEve =
        now.month == 12 && now.day == 31 && now.hour >= _newYearEveFromHour;
    final justCrossed =
        now.month == 1 && now.day == 1 && now.hour < _newYearUntilHour;
    if (!isEve && !justCrossed) return '';
    if (locale == 'en') {
      final state = isEve
          ? 'Today is ${now.year}-12-31. It is about to become ${now.year + 1}.'
          : 'It is ${now.year}-01-01. The new year has just begun; it is no '
                'longer ${now.year - 1}.';
      return '$state Keep this in mind and let it show naturally in the '
          'conversation. Once it has come up, decide what to do next from how '
          '$userName reacts, and do not repeat it every turn.';
    }
    if (locale == 'zh_CN') {
      final state = isEve
          ? '今天日期${now.year}年12月31日，即将跨年到${now.year + 1}年。'
          : '现在是${now.year}年1月1日，刚跨完年，已经不是${now.year - 1}年了。';
      return '$state请注意这一点，需要自然表现在对话中；对话中提及后，根据$userName的反应决定接下来怎么做，不用每轮重复。';
    }
    final state = isEve
        ? '今天日期${now.year}年12月31日，即將跨年到${now.year + 1}年。'
        : '現在是${now.year}年1月1日，剛跨完年，已經不是${now.year - 1}年了。';
    return '$state請注意這一點，需要自然表現在對話中；對話中提及後，根據$userName的反應決定接下來怎麼做，不用每輪重複。';
  }

  /// 交節當天才有，其他日子是空的。
  static String buildSolarTermPrompt({
    required DateTime now,
    required String locale,
  }) {
    final term = SolarTerm.startingOn(now)?.labelIn(locale);
    if (term == null) return '';
    return switch (locale) {
      'en' =>
        'Today is $term, one of the 24 solar terms. Bring it up if it fits '
            'naturally; do not repeat it every turn.',
      'zh_CN' => '今天是二十四节气的$term。想到就自然带一句，不用每轮都提。',
      _ => '今天是二十四節氣的$term。想到就自然帶一句，不用每輪都提。',
    };
  }

  /// 幾天沒來才告訴角色，按日期算。
  static const int absenceDays = 2;

  /// 兩個時間差幾個日期，跟幾點無關；用 UTC 日期算，夏令時間換日不會少一天。
  static int calendarDaysBetween(DateTime from, DateTime to) {
    final start = from.toLocal();
    final end = to.toLocal();
    return DateTime.utc(
      end.year,
      end.month,
      end.day,
    ).difference(DateTime.utc(start.year, start.month, start.day)).inDays;
  }

  /// user 隔了好幾天才來找這個角色；不到 [absenceDays] 天是空的。
  static String buildAbsencePrompt({
    required DateTime lastContactAt,
    required DateTime now,
    required String userName,
    required String locale,
  }) {
    final days = calendarDaysBetween(lastContactAt, now);
    if (days < absenceDays) return '';
    final last = formatAbsoluteTimestamp(lastContactAt, locale: locale);
    return switch (locale) {
      'en' =>
        'By calendar date, $userName has not come to you for $days days; the '
            'last time was $last. This is a fact for you to know, not a line '
            'to recite. React the way you naturally would, and once is enough.',
      'zh_CN' =>
        '按日期算，$userName已经 $days 天没来找你了，上次是 $last。这是让你知道的事实，不是要你照念；怎么反应照你自己的性子，提过一次就好。',
      _ =>
        '按日期算，$userName已經 $days 天沒來找你了，上次是 $last。這是讓你知道的事實，不是要你照念；怎麼反應照你自己的性子，提過一次就好。',
    };
  }

  /// 歷史裡標在 user 訊息上的發送時間；單聊和群聊共用。
  static String sentTimeLabel(DateTime at) {
    String two(int value) => value.toString().padLeft(2, '0');
    final local = at.toLocal();
    return '${local.month}/${local.day} ${two(local.hour)}:${two(local.minute)}';
  }

  /// 說明歷史裡 user 訊息開頭那個時間是什麼（`Message.toPromptHistoryEntry`
  /// 的 withSentTime 加的）。
  static String sentTimeNote({
    required String userName,
    required String locale,
  }) => switch (locale) {
    'en' =>
      'The [month/day hour:minute] at the start of $userName\'s messages is '
          'the sending time added by the system, not something $userName '
          'typed. Do not write such marks in your replies.',
    'zh_CN' =>
      '$userName的消息开头的 [月/日 时:分] 是系统标的发送时间，不是$userName打的字；你的回复里不要写这种标记。',
    _ =>
      '$userName的訊息開頭的 [月/日 時:分] 是系統標的發送時間，不是$userName打的字；你的回覆裡不要寫這種標記。',
  };

  /// 「不催你」：user 在忙的事心裡有數；要不要提醒看 user 自己怎麼說。
  static String buildPacePrompt({
    required String userName,
    required String locale,
  }) => switch (locale) {
    'en' =>
      'When $userName mentions going to do something or being in the middle '
          'of it, count from the time of that message and privately estimate '
          'how long it takes. Until then, assume $userName is still busy with '
          'it; there is no need to say the estimate aloud. Whether to remind '
          'follows what $userName asked for: if $userName asked you to '
          'remind them, do it the way they said; if not, just carry on the '
          'conversation naturally.',
    'zh_CN' =>
      '$userName提到要去做或正在做某件事时，从那句话的时间算起，心里估一下大概需要多久；还没到，就当$userName还在忙，估的时间不用说出来。要不要提醒，以$userName提出的需求为准：$userName请你提醒的，照$userName说的来；没有请你提醒，就自然地继续聊天。',
    _ =>
      '$userName提到要去做或正在做某件事時，從那句話的時間算起，心裡估一下大概需要多久；還沒到，就當$userName還在忙，估的時間不用說出來。要不要提醒，以$userName提出的需求為準：$userName請你提醒的，照$userName說的來；沒有請你提醒，就自然地繼續聊天。',
  };

  static String buildGapPrompt({
    required DateTime previousMessageAt,
    required DateTime currentMessageAt,
    required String locale,
  }) {
    final elapsed = currentMessageAt.difference(previousMessageAt);
    if (elapsed.isNegative || elapsed < gapThreshold) return '';

    final duration = _formatElapsed(elapsed, locale: locale);
    if (locale == 'en') {
      return 'About $duration has passed since the previous visible message. '
          'Use this only to sense the passage of time; do not announce the '
          'time or mention this note unless it matters naturally.';
    }
    if (locale == 'zh_CN') {
      return '距离上一条可见消息约$duration。这只用于感知时间流逝；无需刻意报时或提及这段说明。';
    }
    return '距離上一條可見消息約$duration。這只用於感知時間流逝；無需刻意報時或提及這段說明。';
  }

  static String formatAbsoluteTimestamp(
    DateTime timestamp, {
    required String locale,
  }) {
    final local = timestamp.toLocal();
    final year = local.year.toString().padLeft(4, '0');
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    if (locale == 'en') {
      const weekdays = <String>[
        'Monday',
        'Tuesday',
        'Wednesday',
        'Thursday',
        'Friday',
        'Saturday',
        'Sunday',
      ];
      return '$year/$month/$day ${weekdays[local.weekday - 1]} $hour:$minute';
    }
    const weekdays = <String>['一', '二', '三', '四', '五', '六', '日'];
    final weekPrefix = locale == 'zh_CN' ? '周' : '週';
    return '$year/$month/$day $weekPrefix${weekdays[local.weekday - 1]} '
        '$hour:$minute';
  }

  static String _formatElapsed(Duration elapsed, {required String locale}) {
    final totalMinutes = elapsed.inMinutes;
    final days = totalMinutes ~/ Duration.minutesPerDay;
    final hours = (totalMinutes % Duration.minutesPerDay) ~/ 60;
    final minutes = totalMinutes % 60;

    if (locale == 'en') {
      if (days > 0) {
        return '$days ${days == 1 ? 'day' : 'days'}'
            '${hours > 0 ? ' $hours ${hours == 1 ? 'hour' : 'hours'}' : ''}';
      }
      if (hours > 0) {
        return '$hours ${hours == 1 ? 'hour' : 'hours'}'
            '${minutes > 0 ? ' $minutes ${minutes == 1 ? 'minute' : 'minutes'}' : ''}';
      }
      return '$totalMinutes ${totalMinutes == 1 ? 'minute' : 'minutes'}';
    }

    final dayUnit = locale == 'zh_CN' ? '天' : '天';
    final hourUnit = locale == 'zh_CN' ? '小时' : '小時';
    final minuteUnit = locale == 'zh_CN' ? '分钟' : '分鐘';
    if (days > 0) {
      return '$days $dayUnit${hours > 0 ? ' $hours $hourUnit' : ''}';
    }
    if (hours > 0) {
      return '$hours $hourUnit${minutes > 0 ? ' $minutes $minuteUnit' : ''}';
    }
    return '$totalMinutes $minuteUnit';
  }
}
