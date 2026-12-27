import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/models/memory.dart';
import 'package:project_yanci/services/memory_lexical_scorer.dart';

Memory _memory(int id, String content, {String triggers = ''}) => Memory(
  id: id,
  mode: 'romance',
  category: '重要事件',
  content: content,
  triggers: triggers,
  createdAt: DateTime.utc(2026, 9, 24),
  updatedAt: DateTime.utc(2026, 9, 24, 0, id),
);

List<int?> _ids(String query, List<Memory> memories) =>
    MemoryLexicalScorer.rank(
      query,
      memories,
      limit: 5,
    ).map((hit) => hit.memory.id).toList();

void main() {
  test('two-character Chinese words are found inside longer sentences', () {
    final memories = <Memory>[
      _memory(1, '小禾最近在練射箭，箭路偶爾會飄'),
      _memory(2, '顧遠喜歡桂花烏龍茶'),
    ];

    expect(_ids('今天下午又去射箭了', memories), <int?>[1]);
  });

  test('reduplicated query words fall back to their rare single character', () {
    final memories = <Memory>[
      _memory(1, '小禾說懷了就跟顧遠一起帶崽'),
      _memory(2, '他們在渡口買了桂花糕'),
    ];

    expect(_ids('崽崽今天踢我了', memories), <int?>[1]);
  });

  test('cross-word fragments next to function characters do not match', () {
    final memories = <Memory>[_memory(1, '顧遠剛做完就笑了')];

    expect(_ids('我說完就睡著了', memories), isEmpty);
  });

  test('system markers such as call events are ignored', () {
    final memories = <Memory>[_memory(1, '凌晨 00:12 小禾還沒睡')];

    expect(_ids('[call_event:ended 00:12]', memories), isEmpty);
  });

  test('trigger words count even when the content says it differently', () {
    final memories = <Memory>[
      _memory(1, '小禾最近一次量的數字是 138/85', triggers: '血壓'),
      _memory(2, '顧遠喜歡桂花烏龍茶'),
    ];

    expect(_ids('晚安！血壓不量！', memories), <int?>[1]);
  });

  test('terms shared by almost every memory stay below the threshold', () {
    final memories = <Memory>[
      for (var i = 0; i < 40; i++) _memory(i, '第 $i 次聊到最近的天氣與散步'),
      _memory(99, '顧遠把琥珀吊墜交給小禾保管'),
    ];

    expect(_ids('散步', memories), isEmpty);
    expect(_ids('那個琥珀吊墜呢', memories), <int?>[99]);
  });
}
