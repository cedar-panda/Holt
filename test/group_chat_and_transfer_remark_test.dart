import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/memory/database.dart';
import 'package:project_yanci/models/context_mode.dart';
import 'package:project_yanci/models/group_chat.dart';
import 'package:project_yanci/models/memory.dart';
import 'package:project_yanci/services/api_adapter.dart';
import 'package:project_yanci/services/character_remark_service.dart';
import 'package:project_yanci/services/group_chat_engine.dart';
import 'package:project_yanci/services/group_memory_service.dart';
import 'package:project_yanci/services/group_shell_ledger.dart';
import 'package:project_yanci/services/group_window_summary_service.dart';
import 'package:project_yanci/services/locale_strings.dart';
import 'package:project_yanci/services/model_action_protocol.dart';
import 'package:project_yanci/services/scratch_service.dart';
import 'package:project_yanci/services/transfer_service.dart';
import 'package:project_yanci/services/web_search_intent.dart';
import 'package:project_yanci/services/web_search_service.dart';
import 'package:project_yanci/theme/app_theme.dart';
import 'package:project_yanci/utils/split_reply_parser.dart';
import 'package:project_yanci/widgets/chat_avatar.dart';
import 'package:project_yanci/widgets/chat_bubble.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  group('Multi-bubble thinking / mood / memory placement', () {
    test('thinking stays with the first bubble', () {
      final parts = splitReplyParagraphs(
        '<think>先想一下</think>\n\n第一句先出來\n\n第二句收尾',
      );
      expect(parts, hasLength(2));
      expect(parts.first, startsWith('<think>先想一下</think>'));
      expect(parts.first, endsWith('第一句先出來'));
      expect(parts.last, '第二句收尾');
    });

    testWidgets(
      'thinking sits above the first bubble and tails under the last; nothing moves',
      (tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final originalFlatMode = YanciTheme.aiBubbleFlat;
        YanciTheme.aiBubbleFlat = false;
        addTearDown(() => YanciTheme.aiBubbleFlat = originalFlatMode);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  const ChatBubble(
                    key: ValueKey('multi-part-0'),
                    text: '<think>思考過程</think>\n第一顆氣泡',
                    isUser: false,
                    showAvatar: true,
                    animateEntry: false,
                    // 定稿時標成剛完成：Thinking 不能再展開一次把氣泡往下頂。
                    animateContextReveal: true,
                  ),
                  ChatBubble(
                    key: const ValueKey('multi-part-1'),
                    text: '第二顆氣泡',
                    isUser: false,
                    showAvatar: true,
                    timestamp: DateTime(2026, 12, 12, 21, 30),
                    memoryLog: '記憶已寫入\nDone',
                    animateEntry: false,
                    animateContextReveal: true,
                  ),
                ],
              ),
            ),
          ),
        );

        Finder inPart(String part, Finder matching) =>
            find.descendant(of: find.byKey(ValueKey(part)), matching: matching);
        final firstSurface = inPart(
          'multi-part-0',
          find.byKey(const ValueKey('chat-bubble-surface')),
        );
        final secondSurface = inPart(
          'multi-part-1',
          find.byKey(const ValueKey('chat-bubble-surface')),
        );
        final initialFirstTop = tester.getTopLeft(firstSurface).dy;
        final initialSecondTop = tester.getTopLeft(secondSurface).dy;

        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        final launcher = inPart(
          'multi-part-0',
          find.byKey(const ValueKey('thinking-chain-container')),
        );
        expect(launcher, findsOneWidget);
        expect(
          tester.getBottomLeft(launcher).dy,
          lessThanOrEqualTo(tester.getTopLeft(firstSurface).dy),
        );
        // 頭像跟氣泡頂端對齊，不跟上面的 Thinking 入口並排。
        expect(
          tester.getTopLeft(inPart('multi-part-0', find.byType(ChatAvatar))).dy,
          closeTo(tester.getTopLeft(firstSurface).dy, 0.5),
        );
        expect(
          tester.getTopLeft(firstSurface).dy,
          closeTo(initialFirstTop, 0.1),
        );
        expect(
          tester.getTopLeft(secondSurface).dy,
          closeTo(initialSecondTop, 0.1),
        );
        final memo = inPart(
          'multi-part-1',
          find.byKey(const ValueKey('bubble-action-memo')),
        );
        expect(
          tester.getTopLeft(memo).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(secondSurface).dy),
        );
      },
    );
  });

  group('Transfer excess guard & pending awareness', () {
    test('resolveOutgoingCharTransferAmount prevents unclaimable excess', () {
      expect(
        TransferService.resolveOutgoingCharTransferAmount(
          requestedAmount: 100,
          characterCoins: 15,
        ),
        15,
      );
      expect(
        TransferService.resolveOutgoingCharTransferAmount(
          requestedAmount: 10,
          characterCoins: 15,
          pendingOutgoingReserved: 15,
        ),
        0,
      );
      expect(
        TransferService.resolveOutgoingCharTransferAmount(
          requestedAmount: 20,
          characterCoins: 0,
        ),
        0,
      );
      expect(
        TransferService.resolveOutgoingCharTransferAmount(
          requestedAmount: 25,
          characterCoins: 50,
          pendingOutgoingReserved: 10,
        ),
        25,
      );
    });

    test(
      'accepting a char transfer larger than its balance pays out all it has',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        await ScratchService.setCoins('char_a', 920);
        await TransferService.saveData(
          'msg_901',
          const TransferData(
            amount: 1000,
            direction: 'toUser',
            userPersonaId: 'p1',
          ),
        );
        final before = await ScratchService.getUserCoins('p1');
        final ok = await TransferService.acceptTransfer('msg_901', 'char_a');
        expect(ok, isTrue);
        expect(await ScratchService.getCoins('char_a'), 0);
        expect(await ScratchService.getUserCoins('p1'), before + 920);
        final saved = await TransferService.getData('msg_901');
        expect(saved!.amount, 920);
        expect(saved.status, 'accepted');
      },
    );

    test('untouched char transfers auto-return after the TTL', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      const pending = TransferData(amount: 50, direction: 'toUser');
      await TransferService.saveData('msg_902', pending);
      final created = DateTime(2026, 12, 10, 8);
      final fresh = await TransferService.expireIfStale(
        'msg_902',
        pending,
        createdAt: created,
        now: created.add(const Duration(hours: 1)),
      );
      expect(fresh.status, 'pending');
      final stale = await TransferService.expireIfStale(
        'msg_902',
        pending,
        createdAt: created,
        now: created.add(TransferService.pendingToUserTtl),
      );
      expect(stale.status, 'declined');
    });

    test(
      'buildPendingToUserTransferPrompt notifies char of untouched transfers',
      () {
        expect(
          TransferService.buildPendingToUserTransferPrompt(pendingAmounts: []),
          isEmpty,
        );
        final single = TransferService.buildPendingToUserTransferPrompt(
          pendingAmounts: [50],
        );
        expect(single, contains('50'));

        final multi = TransferService.buildPendingToUserTransferPrompt(
          pendingAmounts: [20, 30],
        );
        expect(multi, contains('2'));
        expect(multi, contains('50'));
      },
    );
  });

  group('Character remark edit strong reaction prompt', () {
    test(
      'records remark change and requires noticeable in-character reaction',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        await L.setLocale('zh_TW');
        await CharacterRemarkService.recordChange(
          characterId: 'char_ci',
          previousRemark: '言辭',
          nextRemark: '笨蛋小辭',
        );
        final prompt = await CharacterRemarkService.buildPendingPrompt(
          characterId: 'char_ci',
          characterName: '言辭',
        );
        expect(prompt.isNotEmpty, isTrue);
        expect(prompt.text, contains('笨蛋小辭'));
        expect(prompt.text, contains('言辭'));
        expect(prompt.text, contains('不是身分變更'));

        await prompt.commit();
        final afterCommit = await CharacterRemarkService.buildPendingPrompt(
          characterId: 'char_ci',
          characterName: '言辭',
        );
        expect(afterCommit.isNotEmpty, isFalse);
      },
    );
  });

  group('GroupChatEngine cache lanes, anti-hallucination & group renames', () {
    final group = GroupChat(
      id: 'g1',
      name: '深夜火鍋局',
      topic: '週末吃火鍋',
      maxAutoResponders: 2,
      createdAt: DateTime(2026, 12, 10),
      updatedAt: DateTime(2026, 12, 10),
      members: const <GroupChatMember>[
        GroupChatMember(
          groupId: 'g1',
          characterId: 'ci',
          provider: 'claude',
          model: 'claude-sonnet-4-5',
          sortOrder: 0,
        ),
        GroupChatMember(
          groupId: 'g1',
          characterId: 'yan',
          provider: 'openai_compatible',
          model: 'gpt-5',
          sortOrder: 1,
        ),
        GroupChatMember(
          groupId: 'g1',
          characterId: 'tang',
          provider: 'gemini',
          model: 'gemini-2.5-pro',
          groupNickname: '草莓教主',
          sortOrder: 2,
        ),
      ],
    );

    final memberNames = <String, String>{
      'ci': '言辭',
      'yan': '沈硯',
      'tang': '草莓教主(夏棠)',
    };

    test(
      'preserves byte-identical append-only prefix & broadcasts rename events',
      () {
        final t1 = DateTime(2026, 12, 10, 20, 0);
        final turn1History = <GroupMessage>[
          GroupMessage(
            id: 1,
            conversationId: 'c1',
            groupId: 'g1',
            speakerName: '阿明',
            text: '今晚吃什麼？',
            isUser: true,
            createdAt: t1,
          ),
        ];
        final ciTurn1 = GroupChatEngine.projectMessagesForMember(
          history: turn1History,
          speakerCharacterId: 'ci',
          userName: '阿明',
          memberNamesById: memberNames,
        );

        final turn2History = <GroupMessage>[
          ...turn1History,
          GroupMessage(
            id: 2,
            conversationId: 'c1',
            groupId: 'g1',
            speakerCharacterId: 'ci',
            speakerName: '言辭',
            provider: 'claude',
            model: 'claude-sonnet-4-5',
            text: '鴛鴦鍋吧。',
            isUser: false,
            createdAt: t1.add(const Duration(seconds: 5)),
          ),
          GroupMessage(
            id: 3,
            conversationId: 'c1',
            groupId: 'g1',
            speakerCharacterId: 'tang',
            speakerName: '草莓教主',
            eventKind: GroupMessage.eventGroupRename,
            text: '草莓教主 將群聊名稱從「深夜火鍋局」改為「減肥失敗互助會」',
            isUser: false,
            createdAt: t1.add(const Duration(seconds: 8)),
          ),
          GroupMessage(
            id: 4,
            conversationId: 'c1',
            groupId: 'g1',
            speakerCharacterId: 'yan',
            speakerName: '沈硯',
            provider: 'openai_compatible',
            model: 'gpt-5',
            text: '湯底我已經訂好了。',
            isUser: false,
            createdAt: t1.add(const Duration(seconds: 10)),
          ),
          GroupMessage(
            id: 5,
            conversationId: 'c1',
            groupId: 'g1',
            speakerName: '阿明',
            text: '哈哈誰改的群名！',
            isUser: true,
            createdAt: t1.add(const Duration(seconds: 20)),
          ),
        ];

        final ciTurn2 = GroupChatEngine.projectMessagesForMember(
          history: turn2History,
          speakerCharacterId: 'ci',
          userName: '阿明',
          memberNamesById: memberNames,
        );
        expect(ciTurn2.length, 3);
        expect(ciTurn2[0], equals(ciTurn1[0]));
        expect(ciTurn2[1], equals({'role': 'assistant', 'content': '鴛鴦鍋吧。'}));
        expect(
          ciTurn2[2]['content'],
          contains('<room_event>草莓教主 將群聊名稱從「深夜火鍋局」改為「減肥失敗互助會」</room_event>'),
        );
        expect(
          ciTurn2[2]['content'],
          contains('<peer speaker="沈硯">湯底我已經訂好了。</peer>'),
        );
        expect(
          ciTurn2[2]['content'],
          contains('<user_turn speaker="阿明">哈哈誰改的群名！</user_turn>'),
        );

        // Verify staticPart stays 100% identical after renaming group mid-window!
        final conv = GroupConversation(
          id: 'c1',
          groupId: 'g1',
          pinnedGroupName: '深夜火鍋局',
          createdAt: t1,
          updatedAt: t1,
        );
        final profiles = <String, Map<String, dynamic>>{
          'ci': {'id': 'ci', 'name': '言辭'},
          'yan': {'id': 'yan', 'name': '沈硯'},
          'tang': {'id': 'tang', 'name': '夏棠'},
        };
        final beforePrompt = GroupChatEngine.buildMemberStructuredPrompt(
          group: group,
          conversation: conv,
          speakerCharacterId: 'ci',
          pinnedProfilesById: profiles,
          liveCharactersById: profiles,
          userName: '阿明',
          splitReplyEnabled: true,
        );
        final renamedGroup = group.copyWith(name: '減肥失敗互助會');
        final afterPrompt = GroupChatEngine.buildMemberStructuredPrompt(
          group: renamedGroup,
          conversation: conv,
          speakerCharacterId: 'ci',
          pinnedProfilesById: profiles,
          liveCharactersById: profiles,
          userName: '阿明',
          splitReplyEnabled: true,
        );
        expect(afterPrompt.staticPart, equals(beforePrompt.staticPart));
        expect(afterPrompt.liveStatePart, contains('減肥失敗互助會'));
        expect(afterPrompt.liveStatePart, contains('草莓教主'));

        // 窗內改主題、加新成員也不動 staticPart，差異只出現在 liveStatePart。
        final reshaped = renamedGroup.copyWith(
          topic: '改去吃燒烤',
          members: <GroupChatMember>[
            ...renamedGroup.members,
            const GroupChatMember(groupId: 'g1', characterId: 'lin'),
          ],
        );
        final reshapedPrompt = GroupChatEngine.buildMemberStructuredPrompt(
          group: reshaped,
          conversation: conv,
          speakerCharacterId: 'ci',
          pinnedProfilesById: profiles,
          liveCharactersById: <String, Map<String, dynamic>>{
            ...profiles,
            'lin': {'id': 'lin', 'name': '林栩'},
          },
          userName: '阿明',
          splitReplyEnabled: true,
        );
        expect(reshapedPrompt.staticPart, equals(beforePrompt.staticPart));
        expect(reshapedPrompt.windowPart, equals(beforePrompt.windowPart));
        expect(reshapedPrompt.liveStatePart, contains('改去吃燒烤'));
        expect(reshapedPrompt.liveStatePart, contains('新加入群聊：林栩'));
      },
    );

    test(
      'members share the common static prefix; shared lane shares everything',
      () {
        final t0 = DateTime(2026, 1, 1);
        final group = GroupChat(
          id: 'g2',
          name: '讀書會',
          createdAt: t0,
          updatedAt: t0,
          members: const [
            GroupChatMember(groupId: 'g2', characterId: 'a'),
            GroupChatMember(groupId: 'g2', characterId: 'b'),
          ],
        );
        final conv = GroupConversation(
          id: 'gc2',
          groupId: 'g2',
          pinnedGroupName: '讀書會',
          createdAt: t0,
          updatedAt: t0,
        );
        final profiles = <String, Map<String, dynamic>>{
          'a': {'id': 'a', 'name': '阿寧', 'description': '愛讀詩'},
          'b': {'id': 'b', 'name': '小柏', 'description': '愛讀史'},
        };
        StructuredPrompt build(String speaker, {String? lane}) =>
            GroupChatEngine.buildMemberStructuredPrompt(
              group: group,
              conversation: conv,
              speakerCharacterId: speaker,
              pinnedProfilesById: profiles,
              liveCharactersById: profiles,
              userName: '小禾',
              splitReplyEnabled: true,
              stickerPrompt: 'STICKERS-$speaker',
              sharedLaneKey: lane,
            );
        String commonOf(String text) =>
            text.substring(0, text.lastIndexOf('\n\n# '));
        String characterOf(String text) =>
            text.substring(text.lastIndexOf('\n\n# '));

        final a = build('a');
        final b = build('b');
        expect(a.staticPart, isNot(b.staticPart));
        // 共通段的名單帶每位成員的一行簡介，全員一樣才能共用前綴；
        // 完整角色設定只在自己那段，不放別人的。
        expect(commonOf(a.staticPart), commonOf(b.staticPart));
        expect(commonOf(a.staticPart), allOf(contains('愛讀詩'), contains('愛讀史')));
        expect(characterOf(a.staticPart), contains('愛讀詩'));
        expect(characterOf(a.staticPart), isNot(contains('愛讀史')));

        const lane = 'shared~claude~claude-sonnet-4-5';
        final sa = build('a', lane: lane);
        final sb = build('b', lane: lane);
        expect(sa.staticPart, sb.staticPart);
        expect(sa.windowPart, sb.windowPart);
        expect(sa.staticPart, allOf(contains('愛讀詩'), contains('愛讀史')));
        expect(sa.liveStatePart, contains('阿寧'));
        expect(sa.liveStatePart, contains('STICKERS-a'));
        expect(sb.liveStatePart, contains('小柏'));
        expect(sa.sessionIdentity!.conversationId, 'gc2::lane::$lane');

        final history = <GroupMessage>[
          GroupMessage(
            id: 1,
            conversationId: 'gc2',
            groupId: 'g2',
            text: '今天讀什麼？',
            isUser: true,
            createdAt: t0,
          ),
          GroupMessage(
            id: 2,
            conversationId: 'gc2',
            groupId: 'g2',
            speakerCharacterId: 'a',
            speakerName: '阿寧',
            text: '讀詩吧',
            isUser: false,
            createdAt: t0,
          ),
        ];
        List<Map<String, String>> project(String speaker) =>
            GroupChatEngine.projectMessagesForMember(
              history: history,
              speakerCharacterId: speaker,
              userName: '小禾',
              memberNamesById: const {'a': '阿寧', 'b': '小柏'},
              neutral: true,
            );
        expect(project('a'), project('b'));
        expect(project('a').map((m) => m['role']), <String>[
          'user',
          'assistant',
          'user',
        ]);
        expect(
          project('a')[1]['content'],
          contains('<peer speaker="阿寧">讀詩吧</peer>'),
        );
      },
    );

    test(
      'shared lane only joins same provider + model members on cache',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final t0 = DateTime(2026, 1, 1);
        const same = GroupChatMember(
          groupId: 'g3',
          characterId: 'a',
          provider: 'claude',
          model: 'claude-sonnet-4-5',
          contextMode: GroupContextMode.cache,
        );
        const twin = GroupChatMember(
          groupId: 'g3',
          characterId: 'b',
          provider: 'claude',
          model: 'claude-sonnet-4-5',
          contextMode: GroupContextMode.cache,
        );
        const other = GroupChatMember(
          groupId: 'g3',
          characterId: 'c',
          provider: 'gemini',
          model: 'gemini-2.5-pro',
          contextMode: GroupContextMode.cache,
        );
        final group = GroupChat(
          id: 'g3',
          name: '混搭群',
          sharedCacheLane: true,
          createdAt: t0,
          updatedAt: t0,
          members: const [same, twin, other],
        );
        Future<String?> keyOf(GroupChat g, GroupChatMember m) async =>
            GroupChatEngine.sharedLaneKeyFor(
              g,
              m,
              await GroupChatEngine.resolveMemberRoute(m),
            );

        expect(await keyOf(group, same), 'shared~claude~claude-sonnet-4-5');
        expect(await keyOf(group, twin), 'shared~claude~claude-sonnet-4-5');
        expect(await keyOf(group, other), isNull);
        expect(
          await keyOf(group.copyWith(sharedCacheLane: false), same),
          isNull,
        );
      },
    );

    test(
      'extracts <group_rename> & <group_nick> and hides tags during stream',
      () {
        const raw =
            '那我把群名改掉囉！<group_rename>「減肥失敗互助會」</group_rename>'
            '<group_nick>火鍋守門員</group_nick>';
        final actions = GroupChatEngine.extractMemberGroupActions(raw);
        expect(actions.newGroupName, '減肥失敗互助會');
        expect(actions.newGroupNickname, '火鍋守門員');

        final cleaned = GroupChatEngine.sanitizeMemberOutput(
          raw,
          speakerName: '言辭',
          otherSpeakerNames: ['沈硯', '夏棠'],
        );
        expect(cleaned, '那我把群名改掉囉！');

        // Partial unclosed tag at tail during streaming is also hidden cleanly.
        final streamingPartial = GroupChatEngine.sanitizeMemberOutput(
          '先說好不許搶牛肉！<group_rena',
          speakerName: '言辭',
          otherSpeakerNames: ['沈硯'],
        );
        expect(streamingPartial, '先說好不許搶牛肉！');
      },
    );

    test(
      'hides solo protocol tags, unsend/user-nick tags and foreign stickers',
      () {
        const raw =
            '<emo>開心</emo>\n\n好啦好啦[sticker:7][sticker:99]'
            '<group_unsend>剛剛那句</group_unsend>'
            '<group_user_nick>小火鍋</group_user_nick>';
        final actions = GroupChatEngine.extractMemberGroupActions(raw);
        expect(actions.unsendSnippets, ['剛剛那句']);
        expect(actions.newUserNickname, '小火鍋');

        final cleaned = GroupChatEngine.sanitizeMemberOutput(
          raw,
          speakerName: '言辭',
          otherSpeakerNames: ['沈硯'],
          allowedStickerIds: {7},
        );
        // 只剩協議標籤的那段不會留下來變成空氣泡；user 的 99 號表情被拿掉。
        expect(cleaned, '好啦好啦[sticker:7]');
      },
    );

    test(
      'selectRespondersForTurn honors @groupNickname as well as @name/@remark',
      () {
        final charsById = <String, Map<String, dynamic>>{
          'ci': {'id': 'ci', 'name': '言辭', 'remark': ''},
          'yan': {'id': 'yan', 'name': '沈硯', 'remark': ''},
          'tang': {'id': 'tang', 'name': '夏棠', 'remark': '小棠'},
        };
        final mentionedByGroupNick = GroupChatEngine.selectRespondersForTurn(
          group: group,
          userText: '@草莓教主 妳剛剛是不是偷改群名！',
          charactersById: charsById,
          history: const [],
        );
        expect(mentionedByGroupNick.map((m) => m.characterId).toList(), [
          'tang',
        ]);
      },
    );
  });

  group('Group chat database v96 persistence, renames & deletion cascade', () {
    late Database db;

    setUp(() async {
      db = await databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(
          version: DatabaseHelper.schemaVersionForTesting,
          onCreate: (db, version) => DatabaseHelper.createSchemaForTesting(db),
        ),
      );
      DatabaseHelper.useDatabaseForTesting(db);
      final nowIso = DateTime.now().toIso8601String();
      for (var i = 1; i <= 6; i++) {
        await db.insert('characters', <String, Object?>{
          'id': 'c$i',
          'name': '角色$i',
          'description': '設定$i',
          'created_at': nowIso,
          'updated_at': nowIso,
        });
      }
    });

    tearDown(() async {
      DatabaseHelper.useDatabaseForTesting(null);
      await db.close();
    });

    test(
      'persists renames, in-group nicknames, room events, and character deletion',
      () async {
        final created = await DatabaseGroupChatsExtension.createGroupChat(
          name: '初始群名',
          members: const [
            GroupChatMember(
              groupId: '',
              characterId: 'c1',
              provider: 'claude',
              model: 'claude-sonnet-4-5',
            ),
            GroupChatMember(
              groupId: '',
              characterId: 'c2',
              provider: 'gemini',
              model: 'gemini-2.5-pro',
            ),
          ],
        );

        final conv = GroupConversation(
          id: 'gc1',
          groupId: created.id,
          pinnedGroupName: created.name,
          pinnedMemberProfilesJson: jsonEncode({
            'c1': {'name': '角色1'},
          }),
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        );
        await DatabaseGroupChatsExtension.createGroupConversation(conv);

        final nickUpdated =
            await DatabaseGroupChatsExtension.updateMemberGroupNickname(
              groupId: created.id,
              characterId: 'c1',
              groupNickname: '小隊長',
            );
        expect(nickUpdated!.memberFor('c1')!.groupNickname, '小隊長');

        final renamed = await DatabaseGroupChatsExtension.renameGroupChat(
          groupId: created.id,
          newName: '新群名',
        );
        expect(renamed!.name, '新群名');

        await DatabaseGroupChatsExtension.appendGroupRoomEvent(
          groupId: created.id,
          conversationId: 'gc1',
          actorCharacterId: 'c1',
          actorName: '小隊長',
          eventKind: GroupMessage.eventGroupRename,
          text: '小隊長 將群聊名稱改為「新群名」',
        );

        final msgs = await DatabaseGroupChatsExtension.getGroupMessages('gc1');
        expect(msgs.single.isRoomEvent, isTrue);
        expect(msgs.single.text, '小隊長 將群聊名稱改為「新群名」');

        // Deleting characters removes them from group_chat_members and cleans empty groups.
        await DatabaseHelper.deleteCharacter('c1');
        await DatabaseHelper.deleteCharacter('c2');
        expect(
          await DatabaseGroupChatsExtension.getGroupChat(created.id),
          isNull,
        );
      },
    );

    test('deleting a member removes groups left below two members', () async {
      final pair = await DatabaseGroupChatsExtension.createGroupChat(
        name: '兩人群',
        members: const [
          GroupChatMember(groupId: '', characterId: 'c4'),
          GroupChatMember(groupId: '', characterId: 'c5'),
        ],
      );
      final trio = await DatabaseGroupChatsExtension.createGroupChat(
        name: '三人群',
        members: const [
          GroupChatMember(groupId: '', characterId: 'c4'),
          GroupChatMember(groupId: '', characterId: 'c5'),
          GroupChatMember(groupId: '', characterId: 'c6'),
        ],
      );

      await DatabaseHelper.deleteCharacter('c4');

      expect(await DatabaseGroupChatsExtension.getGroupChat(pair.id), isNull);
      final remaining = await DatabaseGroupChatsExtension.getGroupChat(trio.id);
      expect(
        remaining!.members.map((m) => m.characterId),
        unorderedEquals(<String>['c5', 'c6']),
      );
    });

    test('group shell recovery writes a missing event exactly once', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final created = await DatabaseGroupChatsExtension.createGroupChat(
        name: '紅包群',
        members: const [
          GroupChatMember(groupId: '', characterId: 'c1'),
          GroupChatMember(groupId: '', characterId: 'c2'),
        ],
      );
      await DatabaseGroupChatsExtension.createGroupConversation(
        GroupConversation(
          id: 'gc9',
          groupId: created.id,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        ),
      );
      const eventText = '小禾 發了 10 貝殼拼手氣紅包（1 份）：角色1 10';
      // 同內容的另一筆紅包已經正常寫好事件，不能被拿來冒充下面那筆。
      await DatabaseGroupChatsExtension.appendGroupRoomEvent(
        groupId: created.id,
        conversationId: 'gc9',
        actorName: '小禾',
        eventKind: GroupMessage.eventLuckyPacket,
        text: eventText,
        operationId: 'op-done',
      );
      // 模擬閃退：待辦已存、錢包已動，但事件還沒寫、錢包也沒標記完成。
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'group_shell_pending_v1:op-crash',
        jsonEncode(<String, Object?>{
          'group_id': created.id,
          'conversation_id': 'gc9',
          'actor_name': '小禾',
          'event_kind': GroupMessage.eventLuckyPacket,
          'text': eventText,
        }),
      );
      await ScratchService.applyWalletOperation(
        operationId: 'op-crash',
        deltas: const <String, int>{'c1': 10},
      );

      await GroupShellLedger.recover('gc9');
      await GroupShellLedger.recover('gc9');

      final msgs = await DatabaseGroupChatsExtension.getGroupMessages('gc9');
      expect(
        msgs
            .where((m) => m.eventKind == GroupMessage.eventLuckyPacket)
            .map((m) => m.operationId),
        <String>['op-done', 'op-crash'],
      );
      expect(
        await ScratchService.isWalletOperationApplied('op-crash'),
        isFalse,
      );
      expect(
        prefs.getKeys().where((k) => k.startsWith('group_shell_pending_v1:')),
        isEmpty,
      );
    });

    test(
      'group memories, 3-tier 1v1 memory modes, and 1v1 group recall',
      () async {
        final group = await DatabaseGroupChatsExtension.createGroupChat(
          name: '深夜火鍋局',
          members: const [
            GroupChatMember(
              groupId: '',
              characterId: 'c1',
              soloMemoryMode: SoloMemoryAccessMode.isolated,
            ),
            GroupChatMember(
              groupId: '',
              characterId: 'c2',
              soloMemoryMode: SoloMemoryAccessMode.discreet,
            ),
            GroupChatMember(
              groupId: '',
              characterId: 'c3',
              soloMemoryMode: SoloMemoryAccessMode.full,
            ),
          ],
        );

        // Seed 5 solo 1v1 memories for c1, c2, c3.
        for (final cid in const ['c1', 'c2', 'c3']) {
          for (var i = 1; i <= 5; i++) {
            await DatabaseHelper.insertMemory(
              Memory(
                mode: 'daily',
                content: '私下 1v1 秘密記憶 #$i（草莓蛋糕）',
                category: '偏好',
                characterId: cid,
                contextMode: ContextMode.daily,
                triggers: '草莓,蛋糕',
              ),
            );
          }
        }

        // 1. Isolated -> empty
        expect(
          await GroupMemoryService.buildMemberSoloMemorySection(
            characterId: 'c1',
            mode: SoloMemoryAccessMode.isolated,
            recentContextText: '草莓蛋糕',
          ),
          isEmpty,
        );
        // 2. Discreet -> capped at 3 lines + secrecy guidance
        final discreet = await GroupMemoryService.buildMemberSoloMemorySection(
          characterId: 'c2',
          mode: SoloMemoryAccessMode.discreet,
          recentContextText: '草莓蛋糕',
        );
        expect(discreet, contains('默契保密'));
        expect('- '.allMatches(discreet).length, 3);
        // 3. Full -> up to 5 (cap 8) + free cue guidance
        final full = await GroupMemoryService.buildMemberSoloMemorySection(
          characterId: 'c3',
          mode: SoloMemoryAccessMode.full,
          recentContextText: '草莓蛋糕',
        );
        expect(full, contains('完全調用'));
        expect('- '.allMatches(full).length, 5);

        // Save 4 group memories written by c1 (with deduplication check).
        final now = DateTime.now();
        for (var i = 1; i <= 4; i++) {
          await DatabaseGroupChatsExtension.insertGroupMemory(
            GroupMemory(
              groupId: group.id,
              actorCharacterId: 'c1',
              content: '跨年火鍋局約定 #$i：大家一起去海邊看日出',
              keywords: '火鍋,海邊,日出',
              createdAt: now,
              updatedAt: now,
            ),
          );
        }
        // c2 想記同一件事：不另存，併進「誰記得」。
        await DatabaseGroupChatsExtension.insertGroupMemory(
          GroupMemory(
            groupId: group.id,
            actorCharacterId: 'c2',
            content: '跨年火鍋局約定 #1：大家一起去海邊看日出',
            createdAt: now,
            updatedAt: now,
          ),
        );
        final allGroupMems = await DatabaseGroupChatsExtension.getGroupMemories(
          group.id,
        );
        expect(allGroupMems.length, 4);
        final first = allGroupMems.firstWhere((m) => m.content.contains('#1'));
        expect(first.rememberedBy.toSet(), <String>{'c1', 'c2'});

        // 1v1 unrelated message triggers ZERO group memories!
        final unrelated =
            await GroupMemoryService.buildSoloSecondaryGroupRecallPrompt(
              characterId: 'c1',
              userMessageText: '今天早安，睡得好嗎？',
            );
        expect(unrelated, isEmpty);

        // 提到群名：只給 c1 自己記得的，按群分段。
        final mentioned =
            await GroupMemoryService.buildSoloSecondaryGroupRecallPrompt(
              characterId: 'c1',
              userMessageText: '昨天深夜火鍋局真好玩',
            );
        expect(mentioned, contains('【深夜火鍋局｜你在】'));
        expect('\n- '.allMatches(mentioned).length, 4);

        // c3 一條都沒記住：不知道。
        expect(
          await GroupMemoryService.buildSoloSecondaryGroupRecallPrompt(
            characterId: 'c3',
            userMessageText: '昨天深夜火鍋局真好玩',
          ),
          isEmpty,
        );

        // 提到同群的人：只給跟他有關的那條。
        final aboutPeer =
            await GroupMemoryService.buildSoloSecondaryGroupRecallPrompt(
              characterId: 'c1',
              userMessageText: '上次角色2說的那件事',
            );
        expect(aboutPeer, contains('角色2 都在'));
        expect('\n- '.allMatches(aboutPeer).length, 1);

        // c2 退群後：標在成員關係上，標題寫已退出。
        await DatabaseGroupChatsExtension.updateGroupChat(
          groupId: group.id,
          name: group.name,
          members: <GroupChatMember>[
            for (final m in group.members)
              if (m.characterId != 'c2') m,
          ],
        );
        expect(
          (await DatabaseGroupChatsExtension.getGroupDepartures())[group.id],
          <String>{'c2'},
        );
        final afterLeave =
            await GroupMemoryService.buildSoloSecondaryGroupRecallPrompt(
              characterId: 'c1',
              userMessageText: '上次角色2說的那件事',
            );
        expect(afterLeave, contains('角色2 已退出'));
      },
    );
  });

  group('Web search fixes (triggers, PII date guard, model aliases)', () {
    test('recognizes 聯網/帮我查 cues, <web_search> tag, and web.search action', () {
      expect(
        WebSearchIntentParser.explicitUserQuery('幫我聯網搜一下 iPhone 17 價格'),
        isNotNull,
      );
      expect(
        WebSearchIntentParser.parse('<web_search>台北週末天氣</web_search>').query,
        '台北週末天氣',
      );
      final normalized = ModelActionProtocol.normalizeForLegacyProcessors(
        '好，我查一下。\n${ModelActionProtocol.jsonStart}\n'
        '{"actions":[{"type":"web.search","arguments":{"query":"東京天氣"}}]}\n'
        '${ModelActionProtocol.jsonEnd}',
      );
      expect(normalized, contains('<search_web>東京天氣</search_web>'));
    });

    test('8-digit calendar dates are not falsely blocked as personal data', () {
      expect(
        WebSearchRequest(
          query: '20261210 台北新聞',
          sensitiveQueryConfirmed: false,
        ).query,
        '20261210 台北新聞',
      );
    });
  });

  group('Group chat mentions, chaining, red packets & history scope', () {
    final group = GroupChat(
      id: 'g2',
      name: '週末讀書會',
      createdAt: DateTime(2026, 12, 11),
      updatedAt: DateTime(2026, 12, 11),
      members: const <GroupChatMember>[
        GroupChatMember(groupId: 'g2', characterId: 'a', sortOrder: 0),
        GroupChatMember(
          groupId: 'g2',
          characterId: 'b',
          groupNickname: '書蟲',
          talkativeness: GroupTalkativeness.quiet,
          sortOrder: 1,
        ),
        GroupChatMember(
          groupId: 'g2',
          characterId: 'c',
          talkativeness: GroupTalkativeness.chatty,
          sortOrder: 2,
        ),
      ],
    );
    final chars = <String, Map<String, dynamic>>{
      'a': {'id': 'a', 'name': '林知夏'},
      'b': {'id': 'b', 'name': '周以安'},
      'c': {'id': 'c', 'name': '許清川'},
    };

    test('mentionedMembers separates @ from plain mentions in text order', () {
      final hits = GroupChatEngine.mentionedMembers(
        text: '許清川你覺得呢？＠書蟲 也說說',
        group: group,
        charactersById: chars,
        excludeCharacterId: 'a',
      );
      expect(hits.map((h) => h.member.characterId).toList(), ['c', 'b']);
      expect(hits.map((h) => h.explicit).toList(), [false, true]);
    });

    test('followUpsFromReply never includes the speaker', () {
      final follow = GroupChatEngine.followUpsFromReply(
        replyText: '@林知夏 @周以安 一起來',
        speakerCharacterId: 'a',
        group: group,
        charactersById: chars,
      );
      expect(follow.map((m) => m.characterId).toList(), ['b']);
    });

    test('splitLuckyPacket keeps total and gives everyone at least 1', () {
      for (var seed = 0; seed < 50; seed++) {
        final shares = GroupChatEngine.splitLuckyPacket(
          10,
          5,
          random: Random(seed),
        );
        expect(shares.length, 5);
        expect(shares.reduce((a, b) => a + b), 10);
        expect(shares.every((s) => s >= 1), isTrue);
      }
    });

    test('cache scope trims in fixed steps; window scope slides', () {
      List<GroupMessage> history(int n) => [
        for (var i = 0; i < n; i++)
          GroupMessage(
            id: i,
            conversationId: 'c',
            groupId: 'g2',
            text: '$i',
            isUser: true,
            createdAt: DateTime(2026, 12, 11),
          ),
      ];
      final cap = GroupChatEngine.cacheHistoryMax;
      final step = GroupChatEngine.cacheHistoryTrimStep;
      expect(
        GroupChatEngine.scopeHistoryForMember(
          history(cap),
          useCache: true,
        ).length,
        cap,
      );
      final first = GroupChatEngine.scopeHistoryForMember(
        history(cap + 1),
        useCache: true,
      ).first.id;
      final later = GroupChatEngine.scopeHistoryForMember(
        history(cap + step - 1),
        useCache: true,
      ).first.id;
      expect(first, step);
      expect(later, step, reason: 'start stays put within one step');
      expect(
        GroupChatEngine.scopeHistoryForMember(
          history(100),
          useCache: false,
        ).length,
        GroupChatEngine.windowHistoryCount,
      );
    });

    test('renaming a member does not rewrite earlier peer lines', () {
      final history = <GroupMessage>[
        GroupMessage(
          id: 1,
          conversationId: 'c',
          groupId: 'g2',
          speakerCharacterId: 'b',
          speakerName: '周以安',
          text: '我先讀第一章 [sticker:7]',
          isUser: false,
          createdAt: DateTime(2026, 12, 11),
        ),
      ];
      final before = GroupChatEngine.projectMessagesForMember(
        history: history,
        speakerCharacterId: 'a',
        userName: '小禾',
        memberNamesById: const {'b': '周以安'},
        stickerLabels: const {7: '比心'},
      );
      final after = GroupChatEngine.projectMessagesForMember(
        history: history,
        speakerCharacterId: 'a',
        userName: '小禾',
        memberNamesById: const {'b': '書蟲(周以安)'},
        stickerLabels: const {7: '比心'},
      );
      expect(after, equals(before));
      expect(before.single['content'], contains('<peer speaker="周以安">'));
      // 群友的表情 ID 被翻成描述（語系不同括號不同，只驗描述與 ID 消失）。
      expect(before.single['content'], contains('比心'));
      expect(before.single['content'], isNot(contains('[sticker:7]')));
    });
  });

  group('Group window summaries', () {
    late Database db;

    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      db = await databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(
          version: DatabaseHelper.schemaVersionForTesting,
          onCreate: (db, version) => DatabaseHelper.createSchemaForTesting(db),
        ),
      );
      DatabaseHelper.useDatabaseForTesting(db);
      final nowIso = DateTime.now().toIso8601String();
      for (var i = 1; i <= 2; i++) {
        await db.insert('characters', <String, Object?>{
          'id': 'c$i',
          'name': '角色$i',
          'description': '',
          'created_at': nowIso,
          'updated_at': nowIso,
        });
      }
    });

    tearDown(() async {
      DatabaseHelper.useDatabaseForTesting(null);
      await db.close();
    });

    test('transcript keeps speaker names and events in order', () {
      final text = GroupChatEngine.summaryTranscript(
        <GroupMessage>[
          GroupMessage(
            conversationId: 'c',
            groupId: 'g',
            text: '大家晚安',
            isUser: true,
            createdAt: DateTime(2026, 12, 12),
          ),
          GroupMessage(
            conversationId: 'c',
            groupId: 'g',
            speakerCharacterId: 'c1',
            speakerName: '小柏柏',
            text: '晚安～明天見',
            isUser: false,
            createdAt: DateTime(2026, 12, 12),
          ),
          GroupMessage(
            conversationId: 'c',
            groupId: 'g',
            eventKind: GroupMessage.eventGroupRename,
            text: '群名改為「夜貓」',
            isUser: false,
            createdAt: DateTime(2026, 12, 12),
          ),
        ],
        userName: '小禾',
        memberNamesById: const {'c1': '柏舟'},
      );
      expect(text.split('\n'), ['小禾：大家晚安', '小柏柏：晚安～明天見', '［群名改為「夜貓」］']);
    });

    test(
      'trimmed history gets the stored summary in front; switch off writes nothing',
      () async {
        final group = await DatabaseGroupChatsExtension.createGroupChat(
          name: '夜貓',
          members: const [
            GroupChatMember(groupId: '', characterId: 'c1'),
            GroupChatMember(groupId: '', characterId: 'c2'),
          ],
        );
        final conv = GroupConversation(
          id: 'gs1',
          groupId: group.id,
          createdAt: DateTime(2026, 12, 12),
          updatedAt: DateTime(2026, 12, 12),
        );
        await DatabaseGroupChatsExtension.createGroupConversation(conv);
        final history = <GroupMessage>[];
        for (var i = 0; i < GroupChatEngine.windowHistoryCount + 5; i++) {
          final msg = GroupMessage(
            conversationId: conv.id,
            groupId: group.id,
            text: '第$i句',
            isUser: true,
            createdAt: DateTime(2026, 12, 12),
          );
          history.add(
            msg.copyWith(
              id: await DatabaseGroupChatsExtension.insertGroupMessage(msg),
            ),
          );
        }
        await DatabaseGroupChatsExtension.insertGroupWindowSummary(
          GroupWindowSummary(
            groupId: group.id,
            conversationId: conv.id,
            fromMessageId: history.first.id!,
            toMessageId: history[GroupWindowSummaryService.chunkSize - 1].id!,
            messageCount: GroupWindowSummaryService.chunkSize,
            content: '小禾跟大家道晚安。',
            createdAt: DateTime(2026, 12, 12),
          ),
        );
        final scoped = GroupChatEngine.scopeHistoryForMember(
          history,
          useCache: false,
        );

        final block = await GroupWindowSummaryService.leadingBlockFor(
          group: group,
          conversation: conv,
          history: history,
          scoped: scoped,
          useCache: false,
          userName: '小禾',
          memberNamesById: const {},
        );
        expect(block, startsWith('<group_summary'));
        expect(block, contains('小禾跟大家道晚安。'));
        expect(
          await DatabaseGroupChatsExtension.getGroupWindowSummaries(conv.id),
          hasLength(1),
          reason: 'auto summary is off, so nothing new is written',
        );

        expect(
          await GroupWindowSummaryService.leadingBlockFor(
            group: group,
            conversation: conv,
            history: history.take(10).toList(),
            scoped: history.take(10).toList(),
            useCache: false,
            userName: '小禾',
            memberNamesById: const {},
          ),
          isEmpty,
          reason: 'nothing trimmed, nothing injected',
        );

        await DatabaseGroupChatsExtension.deleteGroupConversation(conv.id);
        expect(
          await DatabaseGroupChatsExtension.getGroupWindowSummaries(conv.id),
          isEmpty,
        );
      },
    );
  });

  test('user turns carry their sending time only when asked', () {
    final history = <GroupMessage>[
      GroupMessage(
        conversationId: 'w',
        groupId: 'g',
        text: '我去洗澡',
        isUser: true,
        createdAt: DateTime(2026, 12, 26, 9, 5),
      ),
    ];
    String project({required bool withSentTime}) =>
        GroupChatEngine.projectMessagesForMember(
          history: history,
          speakerCharacterId: 'a',
          userName: '小禾',
          memberNamesById: const <String, String>{'a': '甲'},
          withSentTime: withSentTime,
        ).single['content']!;
    expect(
      project(withSentTime: true),
      '<user_turn speaker="小禾" at="12/26 09:05">我去洗澡</user_turn>',
    );
    expect(
      project(withSentTime: false),
      '<user_turn speaker="小禾">我去洗澡</user_turn>',
    );
  });
}
