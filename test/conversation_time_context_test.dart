import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/services/api_adapter.dart';
import 'package:project_yanci/models/message.dart';
import 'package:project_yanci/services/conversation_time_context.dart';

void main() {
  group('new year prompt', () {
    String at(DateTime now) => ConversationTimeContext.buildNewYearPrompt(
      now: now,
      userName: '小禾',
      locale: 'zh_TW',
    );

    test('covers the whole night and nothing else', () {
      expect(at(DateTime(2026, 12, 31, 17, 59)), isEmpty);
      expect(at(DateTime(2026, 12, 31, 18)), contains('即將跨年到2027年'));
      expect(at(DateTime(2026, 12, 31, 23, 59)), contains('小禾'));
      expect(at(DateTime(2027, 1, 1)), contains('已經不是2026年'));
      expect(at(DateTime(2027, 1, 1, 6)), isEmpty);
    });
  });

  test('solar term prompt appears only on the day it starts', () {
    String at(DateTime now, String locale) =>
        ConversationTimeContext.buildSolarTermPrompt(now: now, locale: locale);

    expect(at(DateTime(2027, 1, 4, 23, 59), 'zh_TW'), isEmpty);
    expect(at(DateTime(2027, 1, 5), 'zh_TW'), contains('小寒'));
    expect(at(DateTime(2027, 1, 5, 23, 59), 'en'), contains('Minor Cold'));
    expect(at(DateTime(2027, 3, 6, 9), 'zh_CN'), contains('惊蛰'));
    expect(at(DateTime(2027, 1, 6), 'zh_TW'), isEmpty);
  });

  test('absence is counted by calendar date', () {
    String at(DateTime last, DateTime now, {String locale = 'zh_TW'}) =>
        ConversationTimeContext.buildAbsencePrompt(
          lastContactAt: last,
          now: now,
          userName: '小禾',
          locale: locale,
        );

    final night = DateTime(2026, 12, 21, 23, 50);
    expect(at(night, DateTime(2026, 12, 22, 23, 59)), isEmpty);
    // 還不到 48 小時，但日期已經隔了兩天。
    expect(at(night, DateTime(2026, 12, 23, 0, 10)), contains('2 天'));
    expect(at(night, DateTime(2027, 1, 2)), contains('12 天'));
    expect(
      at(night, DateTime(2026, 12, 24), locale: 'en'),
      allOf(contains('小禾'), contains('3 days'), contains('Monday')),
    );
    expect(at(DateTime(2026, 12, 25), DateTime(2026, 12, 21)), isEmpty);
  });

  test('only user history carries its sending time', () {
    Message message(String text, {required bool isUser}) => Message(
      conversationId: 'c',
      text: text,
      isUser: isUser,
      createdAt: DateTime(2026, 5, 2, 15, 2),
    );
    final said = message('我去洗澡了', isUser: true);
    expect(
      said.toPromptHistoryEntry(withSentTime: true)['content'],
      '[5/2 15:02] 我去洗澡了',
    );
    expect(said.toPromptHistoryEntry()['content'], '我去洗澡了');
    expect(
      message('好', isUser: false).toPromptHistoryEntry(
        withSentTime: true,
      )['content'],
      '好',
    );
  });

  group('daily conversation gap prompt', () {
    final previous = DateTime(2026, 10, 30, 12);

    test('stays empty before five minutes', () {
      expect(
        ConversationTimeContext.buildGapPrompt(
          previousMessageAt: previous,
          currentMessageAt: previous.add(
            const Duration(minutes: 4, seconds: 59),
          ),
          locale: 'zh_TW',
        ),
        isEmpty,
      );
    });

    test('appears at five minutes without asking the model to report time', () {
      final prompt = ConversationTimeContext.buildGapPrompt(
        previousMessageAt: previous,
        currentMessageAt: previous.add(const Duration(minutes: 5)),
        locale: 'zh_TW',
      );

      expect(prompt, contains('距離上一條可見消息約5 分鐘'));
      expect(prompt, contains('無需刻意報時'));
    });

    test('uses compact hour and minute wording', () {
      final prompt = ConversationTimeContext.buildGapPrompt(
        previousMessageAt: previous,
        currentMessageAt: previous.add(const Duration(hours: 2, minutes: 7)),
        locale: 'zh_CN',
      );

      expect(prompt, contains('2 小时 7 分钟'));
    });

    test('ignores reversed timestamps', () {
      expect(
        ConversationTimeContext.buildGapPrompt(
          previousMessageAt: previous,
          currentMessageAt: previous.subtract(const Duration(minutes: 10)),
          locale: 'en',
        ),
        isEmpty,
      );
    });

    test('stays in request-only live state instead of the cache prefix', () {
      final gap = ConversationTimeContext.buildGapPrompt(
        previousMessageAt: previous,
        currentMessageAt: previous.add(const Duration(minutes: 8)),
        locale: 'zh_TW',
      );
      final prompt = StructuredPrompt(
        staticPart: 'stable character prefix',
        liveStatePart: gap,
      );

      expect(prompt.cacheableParts.join('\n'), isNot(contains('對話間隔')));
      expect(prompt.requestOnlyPart, contains('距離上一條可見消息'));
    });
  });

  group('absolute search timestamp', () {
    final thursday = DateTime(2026, 10, 29, 23, 52);

    test('traditional Chinese includes year, weekday, and time', () {
      expect(
        ConversationTimeContext.formatAbsoluteTimestamp(
          thursday,
          locale: 'zh_TW',
        ),
        '2026/10/29 週四 23:52',
      );
    });

    test('simplified Chinese includes year, weekday, and time', () {
      expect(
        ConversationTimeContext.formatAbsoluteTimestamp(
          thursday,
          locale: 'zh_CN',
        ),
        '2026/10/29 周四 23:52',
      );
    });

    test('English includes year, weekday, and time', () {
      expect(
        ConversationTimeContext.formatAbsoluteTimestamp(thursday, locale: 'en'),
        '2026/10/29 Thursday 23:52',
      );
    });
  });
}
