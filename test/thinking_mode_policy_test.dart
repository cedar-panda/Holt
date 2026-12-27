import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:project_yanci/models/message.dart';
import 'package:project_yanci/services/api_adapter.dart';
import 'package:project_yanci/services/locale_strings.dart';
import 'package:project_yanci/services/openai_compatible_service.dart';
import 'package:project_yanci/services/openrouter_service.dart';
import 'package:project_yanci/services/provider_content_parser.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await L.setLocale('en');
  });

  test('Thinking instructions stay outside the cacheable prefix', () {
    final off = ThinkingModePolicy.runtimeInstruction(enabled: false);
    final prompt = StructuredPrompt(
      staticPart: 'STATIC',
      profilePart: 'PROFILE',
      windowPart: 'WINDOW',
      controlPart: 'STABLE CONTROL',
      liveStatePart: off,
    );

    expect(prompt.cacheableParts.join('\n'), isNot(contains('Thinking Mode')));
    expect(prompt.cacheableParts.join('\n'), isNot(contains('<think>')));
    expect(prompt.requestOnlyPart, contains('Thinking Mode is off'));
  });

  test('handwritten thinking lives in the cacheable control layer', () {
    final rule = ThinkingModePolicy.handwrittenInstruction(
      characterName: 'Arden',
      customPrompt: 'what you really wanted to say',
    );
    final prompt = StructuredPrompt(staticPart: 'STATIC', controlPart: rule);
    final cacheable = prompt.cacheableParts.join('\n');
    expect(cacheable, contains('Every reply must use the following format:'));
    expect(
      cacheable,
      contains('earlier messages use different tags or contain no inner voice'),
    );
    expect(cacheable, contains('Arden'));
    expect(cacheable, contains('what you really wanted to say'));
    // 手寫用專屬標籤，才分得出中轉模型自己吐的原生 <think>。
    expect(cacheable, contains('<inner_voice>'));
    expect(cacheable, isNot(contains('<think>')));
  });

  test('Chinese handwritten prompt has one explicit output format', () async {
    await L.setLocale('zh_TW');
    final rule = ThinkingModePolicy.handwrittenInstruction(
      characterName: '顧遠',
      customPrompt: '留意日常的小事',
    );
    expect(rule, contains('<inner_voice>角色的內心獨白</inner_voice>\n正式回覆'));
    expect(rule, contains('心聲以「顧遠」的第一人稱撰寫'));
    expect(rule, contains('即使歷史訊息使用不同標籤或沒有心聲'));
    expect(rule, contains('其他協議標籤也必須放在 </inner_voice> 之後'));
    expect(rule, endsWith('對方想在心聲裡看到的：\n留意日常的小事'));
    await L.setLocale('zh_CN');
    expect(
      ThinkingModePolicy.handwrittenInstruction(),
      contains('即使历史消息使用不同标签或没有心声'),
    );
  });

  test(
    'handwritten control persists across three generic relay turns',
    () async {
      final rule = ThinkingModePolicy.handwrittenInstruction(
        characterName: 'Arden',
      );
      final service = OpenAICompatibleService(
        apiKey: 'test',
        baseUrl: 'https://example.com/v1',
      );
      final history = <Map<String, String>>[];
      final rawReplies = <String>[
        '<inner_voice>想喝茶。</inner_voice>早安。',
        '今天好冷。\n\n要喝茶嗎？',
        '好的。',
      ];
      final expectedHistory = <String>[
        '<think>想喝茶。</think>早安。',
        rawReplies[1],
        rawReplies[2],
      ];
      for (var index = 0; index < rawReplies.length; index++) {
        history.add(<String, String>{'role': 'user', 'content': '第 $index 輪'});
        final body = await service.debugBuildBodyForTesting(
          messages: history,
          model: 'relay-model',
          structuredPrompt: StructuredPrompt(
            staticPart: 'STATIC',
            controlPart: rule,
          ),
          stream: true,
        );
        expect(body.toString(), contains(rule));
        for (final previous in expectedHistory.take(index)) {
          expect(body.toString(), contains(previous));
        }
        final visible = VisibleModelOutput.reply(
          rawReplies[index],
          thinkingEnabled: true,
          handwritten: true,
        );
        expect(visible, expectedHistory[index]);
        history.add(
          Message(
            conversationId: 'test',
            isUser: false,
            text: visible,
          ).toPromptHistoryEntry(),
        );
      }
    },
  );

  test('handwritten mode drops native thinking written into the body', () {
    String visible(String raw) => ThinkingModePolicy.sanitizeVisibleReply(
      raw,
      enabled: true,
      handwritten: true,
    );
    // 有專屬標籤：<think> 全是原生，丟掉；心聲換回 <think> 給氣泡。
    expect(
      visible(
        '<think>The user wants...</think><inner_voice>想抱他</inner_voice>早安',
      ),
      '<think>想抱他</think>早安',
    );
    // 串流中：原生還沒關、心聲已開始。
    expect(visible('<think>Let me plan<inner_voice>想抱'), '<think>想抱');
    // 照歷史學了 <think>：多段只留最後一段。
    expect(
      visible('<think>reasoning</think><think>想抱他</think>早安'),
      '<think>想抱他</think>早安',
    );
    // 只有一段就當手寫，照常顯示；重複套用結果不變。
    const single = '<think>想抱他</think>早安';
    expect(visible(single), single);
    expect(visible(visible(single)), single);
  });

  test('off mode removes only new visible thinking blocks', () {
    expect(
      ThinkingModePolicy.sanitizeVisibleReply(
        '<think>private chain</think>Final answer',
        enabled: false,
      ),
      'Final answer',
    );
    expect(
      ThinkingModePolicy.sanitizeVisibleReply(
        '<thinking>unfinished chain',
        enabled: false,
      ),
      isEmpty,
    );
    expect(
      ThinkingModePolicy.sanitizeVisibleReply(
        '<think>visible chain</think>Final answer',
        enabled: true,
      ),
      '<think>visible chain</think>Final answer',
    );
  });

  test('relay thinking variants are normalized or removed fail-closed', () {
    for (final raw in <String>[
      '<thought>內心戲</thought>正式台詞',
      '◁think▷內心戲◁/think▷正式台詞',
      '<THINK attr="1">內心戲</THINK>正式台詞',
      '<|begin_of_thought|>內心戲<|end_of_thought|>正式台詞',
    ]) {
      expect(
        ThinkingModePolicy.sanitizeVisibleReply(raw, enabled: false),
        '正式台詞',
      );
      expect(
        ThinkingModePolicy.sanitizeVisibleReply(raw, enabled: true),
        '<think>內心戲</think>正式台詞',
      );
    }
  });

  test('orphan thinking prefixes never reach persistence', () {
    for (final raw in <String>[
      '沒有開頭標籤的長篇思考……</think>真正的回覆',
      '思考……</thought>真正的回覆',
    ]) {
      expect(
        ThinkingModePolicy.sanitizeVisibleReply(raw, enabled: false),
        '真正的回覆',
      );
      expect(
        ThinkingModePolicy.sanitizeVisibleReply(raw, enabled: true),
        contains('<think>'),
      );
    }
  });

  test('structured thought blocks split reasoning from visible content', () {
    final content = <Map<String, Object>>[
      <String, Object>{'type': 'text', 'thought': true, 'text': '思考'},
      <String, Object>{'type': 'text', 'text': '回覆'},
    ];
    expect(ProviderContentParser.visibleText(content), '回覆');
    expect(
      ProviderReasoning.fromMap(<String, Object>{'content': content}),
      '思考',
    );
  });

  test('clock tags survive a thinking block when Thinking is off', () {
    final normalized = ThinkingModePolicy.moveProtocolTagsOutsideThinking(
      '<think>記錄作息 <clock>08:00 早餐 @早餐</clock></think>早安',
    );
    expect(
      ThinkingModePolicy.sanitizeVisibleReply(normalized, enabled: false),
      '<clock>08:00 早餐 @早餐</clock>早安',
    );
  });

  test('diary and JSON actions are moved out of thinking', () {
    final normalized = ThinkingModePolicy.moveProtocolTagsOutsideThinking(
      '<think>想寫日記<holt_diary version="1"><title>今天</title>'
      '<body>很好</body></holt_diary>'
      '[[HOLT_ACTIONS]]{"actions":[]}[[/HOLT_ACTIONS]]</think>晚安',
    );
    expect(
      normalized,
      '<think>想寫日記</think><holt_diary version="1"><title>今天</title>'
      '<body>很好</body></holt_diary>'
      '[[HOLT_ACTIONS]]{"actions":[]}[[/HOLT_ACTIONS]]晚安',
    );
    expect(
      ThinkingModePolicy.sanitizeVisibleReply(normalized, enabled: false),
      contains('<holt_diary'),
    );
  });

  test('clock tags survive truncated thinking output', () {
    final normalized = ThinkingModePolicy.moveProtocolTagsOutsideThinking(
      '<think>記錄作息 <clock>08:00 早餐 @早餐</clock>',
    );
    expect(
      ThinkingModePolicy.sanitizeVisibleReply(normalized, enabled: false),
      '<clock>08:00 早餐 @早餐</clock>',
    );
  });

  test('visible model output hides protocol blocks even with Thinking on', () {
    const raw =
        '<think>先想想 <memo>不應顯示</memo></think>正文'
        '<persona_note>內部註記</persona_note>';
    final visible = VisibleModelOutput.reply(raw, thinkingEnabled: true);
    expect(visible, '<think>先想想 </think>正文');
    expect(visible, isNot(contains('內部註記')));
    expect(visible, isNot(contains('<memo>')));
  });

  test('visible model output removes provider empty fenced blocks', () {
    const raw = '正文\n\n```json\n\n```';
    expect(VisibleModelOutput.reply(raw, thinkingEnabled: true), '正文');
    expect(VisibleModelOutput.protocolStripped(raw), '正文');
  });

  test('stream output hides unfinished persona JSON and partial tags', () {
    expect(
      VisibleModelOutput.streaming(
        '先說的正文<holt_persona_draft>{"name":"',
        thinkingEnabled: false,
      ),
      '先說的正文',
    );
    expect(
      VisibleModelOutput.streaming('先說的正文<mem', thinkingEnabled: false),
      '先說的正文',
    );
  });

  test('final-only output cannot leak thinking or XML into titles', () {
    expect(
      VisibleModelOutput.finalOnly(
        '<think>English reasoning</think><memo>fact</memo>夜雨',
      ),
      '夜雨',
    );
  });

  test('OpenRouter sends Thinking as a top-level request policy', () async {
    final offBody =
        await OpenRouterService(
          apiKey: 'test',
          thinkingEnabled: false,
        ).debugBuildBodyForTesting(
          messages: const <Map<String, String>>[
            <String, String>{'role': 'user', 'content': 'hello'},
          ],
          model: 'anthropic/claude-sonnet-4',
          structuredPrompt: StructuredPrompt(
            staticPart: 'SAME STATIC PREFIX',
            liveStatePart: ThinkingModePolicy.runtimeInstruction(
              enabled: false,
            ),
          ),
        );
    final offStaticHash = OpenRouterService.lastCacheDiagnostics['static_hash'];
    final onBody =
        await OpenRouterService(
          apiKey: 'test',
          thinkingEnabled: true,
        ).debugBuildBodyForTesting(
          messages: const <Map<String, String>>[
            <String, String>{'role': 'user', 'content': 'hello'},
          ],
          model: 'anthropic/claude-sonnet-4',
          structuredPrompt: StructuredPrompt(
            staticPart: 'SAME STATIC PREFIX',
            liveStatePart: ThinkingModePolicy.runtimeInstruction(enabled: true),
          ),
        );
    final onStaticHash = OpenRouterService.lastCacheDiagnostics['static_hash'];

    // 強度跟顯示分開：不顯示時照送強度，只是 exclude 掉思考。
    expect(offBody['reasoning'], <String, dynamic>{
      'effort': 'medium',
      'exclude': true,
    });
    expect(onBody['reasoning'], <String, dynamic>{'effort': 'medium'});
    expect(offStaticHash, isNotEmpty);
    expect(onStaticHash, offStaticHash);
  });
}
