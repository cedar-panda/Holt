import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/memory/database.dart';
import 'package:project_yanci/models/context_mode.dart';
import 'package:project_yanci/services/external_chat_import_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Database db;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    DatabaseHelper.useDatabaseForTesting(db);
    await DatabaseHelper.createSchemaForTesting(db);
    const now = '2026-10-04T00:00:00.000Z';
    await db.insert('characters', <String, Object?>{
      'id': 'char-a',
      'name': '測試角色',
      'created_at': now,
      'updated_at': now,
    });
  });

  tearDown(() async {
    DatabaseHelper.useDatabaseInitializerForTesting(null);
    DatabaseHelper.useDatabaseForTesting(null);
    await db.close();
  });

  test('parses the active ChatGPT branch in chronological order', () {
    final preview = ExternalChatImportService.parseText(
      jsonEncode(<Object?>[
        <String, Object?>{
          'id': 'chat-1',
          'title': '雨夜',
          'current_node': 'a2',
          'mapping': <String, Object?>{
            'root': <String, Object?>{'parent': null, 'message': null},
            'u1': <String, Object?>{
              'parent': 'root',
              'message': <String, Object?>{
                'author': <String, Object?>{'role': 'user'},
                'content': <String, Object?>{
                  'parts': <String>['你來了。'],
                },
                'create_time': 100,
              },
            },
            'a2': <String, Object?>{
              'parent': 'u1',
              'message': <String, Object?>{
                'author': <String, Object?>{'role': 'assistant'},
                'content': <String, Object?>{
                  'parts': <String>['我來了。'],
                },
                'create_time': 101,
              },
            },
            'discarded': <String, Object?>{
              'parent': 'u1',
              'message': <String, Object?>{
                'author': <String, Object?>{'role': 'assistant'},
                'content': <String, Object?>{
                  'parts': <String>['舊的重 roll。'],
                },
                'create_time': 102,
              },
            },
          },
        },
      ]),
      fileName: 'conversations.json',
    );

    expect(preview.source, ExternalChatSource.chatGpt);
    expect(preview.conversations, hasLength(1));
    expect(
      preview.conversations.single.messages.map((message) => message.text),
      <String>['你來了。', '我來了。'],
    );
  });

  test('parses Claude chat_messages and mixed content blocks', () {
    final preview = ExternalChatImportService.parseText(
      jsonEncode(<Object?>[
        <String, Object?>{
          'uuid': 'claude-1',
          'name': '書院',
          'chat_messages': <Object?>[
            <String, Object?>{'sender': 'human', 'text': '開門。'},
            <String, Object?>{
              'sender': 'assistant',
              'content': <Object?>[
                <String, Object?>{'text': '門開了。'},
              ],
            },
          ],
        },
      ]),
      fileName: 'claude.json',
    );

    expect(preview.source, ExternalChatSource.claude);
    expect(preview.messageCount, 2);
    expect(preview.conversations.single.messages.last.isUser, isFalse);
  });

  test(
    'prefers Claude visible text blocks and imports sibling memory bullets',
    () async {
      final directory = await Directory.systemTemp.createTemp('holt-claude-');
      addTearDown(() => directory.delete(recursive: true));
      await File('${directory.path}/conversations.json').writeAsString(
        jsonEncode(<Object?>[
          <String, Object?>{
            'uuid': 'claude-real-shaped',
            'name': '有工具的對話',
            'chat_messages': <Object?>[
              <String, Object?>{
                'uuid': 'u1',
                'sender': 'human',
                'text': '你好',
                'content': <Object?>[
                  <String, Object?>{'type': 'text', 'text': '你好'},
                ],
                'created_at': '2026-11-01T00:00:00Z',
              },
              <String, Object?>{
                'uuid': 'a1',
                'sender': 'assistant',
                'parent_message_uuid': 'u1',
                'text':
                    'This block is not supported on your current device yet.',
                'content': <Object?>[
                  <String, Object?>{'type': 'thinking', 'thinking': 'internal'},
                  <String, Object?>{'type': 'text', 'text': '真正的回覆。'},
                ],
                'created_at': '2026-11-01T00:00:01Z',
              },
              <String, Object?>{
                'uuid': 'a2',
                'sender': 'assistant',
                'parent_message_uuid': 'u1',
                'text': '另一個分支',
                'content': <Object?>[
                  <String, Object?>{'type': 'text', 'text': '另一個分支'},
                ],
              },
            ],
          },
        ]),
      );
      await File('${directory.path}/profile.md').writeAsString(
        '---\nname: profile\ndescription: test\n---\n\n'
        '- 小禾是 Holt 開發者\n'
        '- 第二條記憶\n  延續內容',
      );

      final preview = await ExternalChatImportService.parseFile(
        '${directory.path}/conversations.json',
      );

      expect(preview.source, ExternalChatSource.claude);
      expect(preview.messageCount, 3);
      expect(preview.conversations.single.messages[1].text, '真正的回覆。');
      expect(preview.memoryCount, 2);
      expect(preview.memories.last.content, '第二條記憶\n延續內容');
      expect(preview.warnings.single, contains('alternate branches'));
    },
  );

  test('streams Claude ZIP text and ignores macOS metadata entries', () async {
    final directory = await Directory.systemTemp.createTemp('holt-claude-zip-');
    addTearDown(() => directory.delete(recursive: true));
    final archive = Archive()
      ..addFile(
        ArchiveFile.string(
          'Claude/conversations.json',
          jsonEncode(<Object?>[
            <String, Object?>{
              'uuid': 'claude-zip-1',
              'name': '壓縮檔對話',
              'chat_messages': <Object?>[
                <String, Object?>{'sender': 'human', 'text': '第一句'},
                <String, Object?>{'sender': 'assistant', 'text': '第二句'},
              ],
            },
          ]),
        ),
      )
      ..addFile(ArchiveFile.string('Claude/memory.md', '- 一條記憶'))
      ..addFile(
        ArchiveFile.bytes('__MACOSX/Claude/._memory.md', <int>[0, 0x80, 0]),
      );
    final file = File('${directory.path}/claude.zip');
    await file.writeAsBytes(ZipEncoder().encodeBytes(archive));

    final preview = await ExternalChatImportService.parseFile(file.path);

    expect(preview.source, ExternalChatSource.claude);
    expect(preview.messageCount, 2);
    expect(preview.memoryCount, 1);
    expect(preview.memories.single.content, '一條記憶');
  });

  test('labels Gemini and Grok generic message exports by provider', () {
    ExternalImportPreview parse(String provider) =>
        ExternalChatImportService.parseText(
          jsonEncode(<String, Object?>{
            'provider': provider,
            'conversations': <Object?>[
              <String, Object?>{
                'id': '$provider-1',
                'messages': <Object?>[
                  <String, Object?>{'role': 'user', 'text': '第一句'},
                  <String, Object?>{
                    'role': provider == 'xAI Grok' ? 'grok' : 'model',
                    'text': '第二句',
                  },
                ],
              },
            ],
          }),
          fileName: 'export.json',
        );

    expect(parse('Google Gemini').source, ExternalChatSource.gemini);
    expect(parse('Google Gemini').messageCount, 2);
    expect(parse('xAI Grok').source, ExternalChatSource.grok);
    expect(parse('xAI Grok').messageCount, 2);
  });

  test('markdown without speaker headings remains reference-only', () {
    final preview = ExternalChatImportService.parseText(
      '# Memory\nThis is a project note, not a transcript.',
      fileName: 'memory.md',
    );

    expect(preview.source, ExternalChatSource.markdown);
    expect(preview.canImport, isFalse);
    expect(preview.referenceDocument, isNotEmpty);
  });

  test('markdown with speaker headings becomes one conversation', () {
    final preview = ExternalChatImportService.parseText(
      '## User\n第一句\n\n## Assistant\n第二句',
      fileName: 'chat.md',
    );

    expect(preview.canImport, isTrue);
    expect(preview.messageCount, 2);
    expect(preview.conversations.single.messages.first.isUser, isTrue);
  });

  test('file parsing runs off the UI isolate and returns a preview', () async {
    final directory = await Directory.systemTemp.createTemp('holt-import-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/chat.md');
    await file.writeAsString('## User\n在嗎\n\n## Assistant\n在。');

    final preview = await ExternalChatImportService.parseFile(file.path);

    expect(preview.source, ExternalChatSource.markdown);
    expect(preview.messageCount, 2);
  });

  test(
    'additive import is idempotent and does not create RP projections',
    () async {
      final preview = ExternalChatImportService.parseText(
        jsonEncode(<String, Object?>{
          'conversations': <Object?>[
            <String, Object?>{
              'id': 'generic-1',
              'title': 'Imported story',
              'messages': <Object?>[
                <String, Object?>{'role': 'user', 'content': '你好'},
                <String, Object?>{'role': 'assistant', 'content': '你好。'},
              ],
            },
          ],
        }),
        fileName: 'export.json',
      );

      final first = await ExternalChatImportService.importPreview(
        preview: preview,
        characterId: 'char-a',
        contextMode: ContextMode.daily,
      );
      final second = await ExternalChatImportService.importPreview(
        preview: preview,
        characterId: 'char-a',
        contextMode: ContextMode.daily,
      );

      expect(first.importedConversations, 1);
      expect(first.importedMessages, 2);
      expect(second.importedConversations, 0);
      expect(second.skippedDuplicates, 1);
      expect(await db.query('conversations'), hasLength(1));
      expect(await db.query('messages'), hasLength(2));
      expect(await db.query('context_summaries'), isEmpty);
      expect(await db.query('memories'), isEmpty);
      expect(await db.query('rp_story_states'), isEmpty);
    },
  );

  test(
    're-import appends only a clean extension of the same source window',
    () async {
      ExternalImportPreview preview(String last) =>
          ExternalChatImportService.parseText(
            jsonEncode(<String, Object?>{
              'conversations': <Object?>[
                <String, Object?>{
                  'id': 'growing-1',
                  'title': 'Growing story',
                  'messages': <Object?>[
                    <String, Object?>{'role': 'user', 'content': '第一句'},
                    <String, Object?>{'role': 'assistant', 'content': '第二句'},
                    if (last.isNotEmpty)
                      <String, Object?>{'role': 'user', 'content': last},
                  ],
                },
              ],
            }),
            fileName: 'export.json',
          );

      await ExternalChatImportService.importPreview(
        preview: preview(''),
        characterId: 'char-a',
        contextMode: ContextMode.daily,
      );
      final result = await ExternalChatImportService.importPreview(
        preview: preview('第三句'),
        characterId: 'char-a',
        contextMode: ContextMode.daily,
      );

      expect(result.importedConversations, 0);
      expect(result.updatedConversations, 1);
      expect(result.importedMessages, 1);
      expect(await db.query('conversations'), hasLength(1));
      expect(await db.query('messages'), hasLength(3));
    },
  );
}
