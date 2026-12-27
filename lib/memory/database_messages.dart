part of 'database.dart';

class _MessageStore {
  static List<String> _decodeStringList(Object? raw) {
    if (raw is! String || raw.trim().isEmpty) return const <String>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <String>[];
      return decoded.map((value) => value is String ? value : '').toList();
    } catch (_) {
      return const <String>[];
    }
  }

  static Future<({List<String> descriptions, bool locked})>
  saveMessageImageDescriptionsIfUnlocked(
    int messageId,
    List<String> descriptions, {
    bool lock = false,
  }) async {
    final db = await DatabaseHelper.database;
    return db.transaction((txn) async {
      final rows = await txn.query(
        'messages',
        columns: const <String>[
          'image_paths_json',
          'image_path',
          'image_descriptions_json',
          'image_description_locked',
        ],
        where: 'id = ?',
        whereArgs: <Object?>[messageId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StateError('Message $messageId not found');
      }
      final row = rows.single;
      final alreadyLocked = (row['image_description_locked'] as int? ?? 0) == 1;
      if (!alreadyLocked) {
        final imagePaths = _decodeStringList(row['image_paths_json']);
        final legacyPath = row['image_path']?.toString().trim() ?? '';
        final imageCount = imagePaths.isNotEmpty
            ? imagePaths.length
            : legacyPath.isEmpty
            ? 0
            : 1;
        final normalized = List<String>.filled(imageCount, '');
        for (
          var index = 0;
          index < imageCount && index < descriptions.length;
          index++
        ) {
          normalized[index] = descriptions[index].trim();
        }
        await txn.update(
          'messages',
          <String, Object?>{
            'image_descriptions_json': jsonEncode(normalized),
            if (lock) 'image_description_locked': 1,
          },
          where: 'id = ? AND image_description_locked = 0',
          whereArgs: <Object?>[messageId],
        );
      }
      final finalRows = await txn.query(
        'messages',
        columns: const <String>[
          'image_descriptions_json',
          'image_description_locked',
        ],
        where: 'id = ?',
        whereArgs: <Object?>[messageId],
        limit: 1,
      );
      final finalRow = finalRows.single;
      return (
        descriptions: _decodeStringList(finalRow['image_descriptions_json']),
        locked: (finalRow['image_description_locked'] as int? ?? 0) == 1,
      );
    });
  }

  static Future<void> lockMessageImageDescriptions(
    Iterable<int> messageIds,
  ) async {
    final ids = messageIds.toSet().toList()..sort();
    if (ids.isEmpty) return;
    final db = await DatabaseHelper.database;
    final placeholders = List<String>.filled(ids.length, '?').join(',');
    await db.rawUpdate(
      'UPDATE messages SET image_description_locked = 1 '
      'WHERE image_description_locked = 0 AND id IN ($placeholders) '
      "AND (image_path IS NOT NULL OR image_paths_json != '[]')",
      ids,
    );
  }

  static Future<void> updateMessageDraw(
    int messageId,
    String? imagePath,
    String memoryLog,
  ) async {
    final db = await DatabaseHelper.database;
    final cleanPath = imagePath?.trim();
    final hasPath = cleanPath != null && cleanPath.isNotEmpty;
    await db.update(
      'messages',
      <String, Object?>{
        'image_path': hasPath ? cleanPath : null,
        'image_paths_json': hasPath ? jsonEncode(<String>[cleanPath]) : '[]',
        'memory_log': memoryLog,
      },
      where: 'id = ?',
      whereArgs: [messageId],
    );
  }

  static Future<List<Map<String, dynamic>>> searchMessages({
    required String keyword,
    required String characterId,
    ContextMode contextMode = ContextMode.daily,
    String continuityId = 'main',
    int limit = 5,
  }) async {
    final db = await DatabaseHelper.database;
    final isRp = contextMode == ContextMode.rp;
    final likePattern = DatabaseHelper._likeContains(keyword);
    final args = <Object?>[
      characterId,
      contextMode.storageValue,
      if (isRp) continuityId,
      likePattern,
      likePattern,
      likePattern,
      limit,
    ];
    final rows = await db.rawQuery("""
        SELECT recent.id, recent.text, recent.is_user, recent.created_at,
               recent.title, recent.context_mode, recent.conversation_id,
               recent.image_path, recent.image_paths_json,
               recent.image_descriptions_json
        FROM (
          SELECT m.id, m.text, m.is_user, m.created_at, c.title,
                 c.context_mode, c.id AS conversation_id, m.image_path,
                 m.image_paths_json, m.image_descriptions_json
          FROM messages m
          INNER JOIN conversations c ON m.conversation_id = c.id
          WHERE m.character_id = ?
            AND c.context_mode = ?
            ${isRp ? 'AND c.continuity_id = ?' : ''}
            AND (m.text LIKE ? ESCAPE '\\'
              OR m.image_descriptions_json LIKE ? ESCAPE '\\'
              OR c.title LIKE ? ESCAPE '\\')
          ORDER BY m.created_at DESC, m.id DESC
          LIMIT ?
        ) AS recent
        ORDER BY recent.created_at ASC, recent.id ASC
      """, args);
    final soloRows = rows.map((raw) {
      final row = Map<String, dynamic>.from(raw);
      final paths = _decodeStringList(row['image_paths_json']);
      final legacyPath = row['image_path']?.toString().trim() ?? '';
      final imagePaths = paths.isNotEmpty
          ? paths
          : legacyPath.isEmpty
          ? const <String>[]
          : <String>[legacyPath];
      row['text'] = Message.composePromptTextWithImageContext(
        visibleText: row['text']?.toString() ?? '',
        imagePaths: imagePaths,
        imageDescriptions: _decodeStringList(row['image_descriptions_json']),
      );
      row['is_group'] = 0;
      return row;
    }).toList();

    // RP 群是另一個故事，不屬於當前故事線。
    if (isRp) return soloRows;

    // 同步搜尋這個角色所在的群聊歷史（僅限該角色為成員的群，避免串群洩漏）。
    final groupRows = <Map<String, dynamic>>[];
    try {
      final groupArgs = <Object?>[
        characterId,
        contextMode.storageValue,
        likePattern,
        likePattern,
        likePattern,
        likePattern,
        limit,
      ];
      final rawGroupRows = await db.rawQuery("""
          SELECT gm.id, gm.text, gm.is_user, gm.created_at,
                 gc.title, gc.chat_mode AS context_mode,
                 gc.id AS conversation_id, g.id AS group_id,
                 g.name AS group_name, gm.speaker_character_id,
                 gm.speaker_name, gm.image_paths_json,
                 gm.image_descriptions_json
          FROM group_messages gm
          INNER JOIN group_conversations gc ON gm.conversation_id = gc.id
          INNER JOIN group_chats g ON gm.group_id = g.id
          INNER JOIN group_chat_members mem
            ON mem.group_id = g.id AND mem.character_id = ?
          WHERE gm.event_kind = ''
            AND gc.chat_mode = ?
            AND (gm.text LIKE ? ESCAPE '\\'
              OR gm.image_descriptions_json LIKE ? ESCAPE '\\'
              OR gc.title LIKE ? ESCAPE '\\'
              OR g.name LIKE ? ESCAPE '\\')
          ORDER BY gm.created_at DESC, gm.id DESC
          LIMIT ?
        """, groupArgs);
      for (final raw in rawGroupRows) {
        final row = Map<String, dynamic>.from(raw);
        row['text'] = Message.composePromptTextWithImageContext(
          visibleText: row['text']?.toString() ?? '',
          imagePaths: _decodeStringList(row['image_paths_json']),
          imageDescriptions: _decodeStringList(row['image_descriptions_json']),
        );
        row['is_group'] = 1;
        groupRows.add(row);
      }
    } catch (_) {
      // 舊測試庫尚未建群聊表時靜默退回只查單聊。
    }

    if (groupRows.isEmpty) return soloRows;

    final merged = <Map<String, dynamic>>[...soloRows, ...groupRows];
    merged.sort((a, b) {
      final cmpTime = (b['created_at']?.toString() ?? '').compareTo(
        a['created_at']?.toString() ?? '',
      );
      if (cmpTime != 0) return cmpTime;
      return ((b['id'] as int?) ?? 0).compareTo((a['id'] as int?) ?? 0);
    });
    final top = merged.take(limit).toList()
      ..sort((a, b) {
        final cmpTime = (a['created_at']?.toString() ?? '').compareTo(
          b['created_at']?.toString() ?? '',
        );
        if (cmpTime != 0) return cmpTime;
        return ((a['id'] as int?) ?? 0).compareTo((b['id'] as int?) ?? 0);
      });
    return top;
  }

  static Future<DateTime?> getLastMessageTime(String characterId) async {
    final db = await DatabaseHelper.database;
    final rows = await db.rawQuery(
      'SELECT MAX(created_at) AS last FROM messages WHERE character_id = ?',
      [characterId],
    );
    final v = rows.isEmpty ? null : rows.first['last'] as String?;
    return v == null ? null : DateTime.tryParse(v);
  }

  static Future<DateTime?> getLastUserContactBefore(
    String characterId,
    DateTime before,
  ) async {
    final db = await DatabaseHelper.database;
    final limit = before.toIso8601String();
    final rows = await db.rawQuery(
      '''
        SELECT MAX(created_at) AS last FROM (
          SELECT created_at FROM messages
          WHERE character_id = ? AND is_user = 1 AND created_at < ?
          UNION ALL
          SELECT g.created_at FROM group_messages g
          INNER JOIN group_chat_members mem ON mem.group_id = g.group_id
          WHERE mem.character_id = ? AND g.is_user = 1 AND g.created_at < ?
        )
        ''',
      [characterId, limit, characterId, limit],
    );
    return DateTime.tryParse(rows.first['last']?.toString() ?? '');
  }

  static Future<Set<String>> getCharacterActiveDateKeys(
    String characterId, {
    ContextMode contextMode = ContextMode.daily,
  }) async {
    final db = await DatabaseHelper.database;
    final rows = await db.rawQuery(
      '''
        SELECT m.created_at
        FROM messages m
        INNER JOIN conversations c ON c.id = m.conversation_id
        WHERE m.character_id = ?
          AND m.is_user = 1
          AND c.context_mode = ?
        ORDER BY m.created_at ASC, m.id ASC
        ''',
      [characterId, contextMode.storageValue],
    );
    final dates = <String>{};
    for (final row in rows) {
      final parsed = DateTime.tryParse(row['created_at']?.toString() ?? '');
      if (parsed == null) continue;
      final local = parsed.isUtc ? parsed.toLocal() : parsed;
      dates.add(
        '${local.year.toString().padLeft(4, '0')}-'
        '${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')}',
      );
    }
    return dates;
  }

  static Future<int> insertMessage(Message msg) async {
    final db = await DatabaseHelper.database;
    final id = await db.transaction<int>((txn) async {
      final row = msg.toMap();
      if (!msg.isUser) {
        row['reply_to_message_id'] = await ReplyVariants._precedingUser(
          txn,
          msg.conversationId,
        );
      }
      return txn.insert('messages', row);
    });
    await _ConversationStore.updateConversation(msg.conversationId);
    if (msg.isUser) await _markLocalSyncChange();
    return id;
  }

  static Future<List<Message>> getMessagesFromId(
    String conversationId,
    int fromId,
  ) async {
    final db = await DatabaseHelper.database;
    final maps = await db.query(
      'messages',
      where: 'conversation_id = ? AND id >= ?',
      whereArgs: [conversationId, fromId],
      orderBy: 'created_at ASC, id ASC',
    );
    return maps.map((m) => Message.fromMap(m)).toList();
  }

  static Future<List<Message>> getMessagesAfterId(
    String conversationId,
    int afterId,
  ) async {
    final db = await DatabaseHelper.database;
    final maps = await db.query(
      'messages',
      where: 'conversation_id = ? AND id > ?',
      whereArgs: [conversationId, afterId],
      orderBy: 'id ASC',
    );
    return maps.map((m) => Message.fromMap(m)).toList();
  }

  static Future<int?> getLatestMessageId(String conversationId) async {
    final db = await DatabaseHelper.database;
    final rows = await db.query(
      'messages',
      columns: const <String>['id'],
      where: 'conversation_id = ?',
      whereArgs: <Object?>[conversationId],
      orderBy: 'created_at DESC, id DESC',
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['id'] as int?;
  }

  static Future<Set<int>> getSummaryRecordedMessageIds(
    String conversationId,
  ) async {
    return (await getSummaryRecordedAnchors(conversationId)).keys.toSet();
  }

  static Future<Map<int, int>> getSummaryRecordedAnchors(
    String conversationId,
  ) async {
    final db = await DatabaseHelper.database;
    final rows = await db.query(
      'context_summaries',
      columns: const <String>['id', 'display_anchor_message_id'],
      where:
          "source_conversation_id = ? AND revision_status = 'valid' "
          'AND display_anchor_message_id IS NOT NULL',
      whereArgs: <Object?>[conversationId],
      orderBy: 'created_at ASC, id ASC',
    );
    final anchors = <int, int>{};
    for (final row in rows) {
      final messageId = row['display_anchor_message_id'] as int?;
      final summaryId = row['id'] as int?;
      if (messageId != null && summaryId != null) {
        anchors[messageId] = summaryId;
      }
    }
    if (anchors.isNotEmpty) return anchors;

    final legacyMarkers = await db.query(
      'messages',
      columns: const <String>['id'],
      where: 'conversation_id = ? AND summary_recorded = 1',
      whereArgs: <Object?>[conversationId],
      limit: 1,
    );
    if (legacyMarkers.isEmpty) return anchors;

    final summaries = await db.query(
      'context_summaries',
      columns: const <String>['id', 'created_at'],
      where: "source_conversation_id = ? AND revision_status = 'valid'",
      whereArgs: <Object?>[conversationId],
      orderBy: 'created_at DESC, id DESC',
      limit: 1,
    );
    if (summaries.isEmpty) return anchors;
    final summaryId = summaries.first['id'] as int?;
    final completedAt = summaries.first['created_at']?.toString();
    if (summaryId == null || completedAt == null) return anchors;

    final messageRows = await db.query(
      'messages',
      columns: const <String>['id'],
      where: 'conversation_id = ? AND created_at <= ?',
      whereArgs: <Object?>[conversationId, completedAt],
      orderBy: 'created_at DESC, id DESC',
      limit: 1,
    );
    final messageId = messageRows.isEmpty
        ? null
        : messageRows.first['id'] as int?;
    if (messageId != null) anchors[messageId] = summaryId;
    return anchors;
  }

  static Future<String> branchConversation({
    required String sourceConversationId,
    required int beforeMessageId,
    String? title,
  }) async {
    final db = await DatabaseHelper.database;
    final src = await _ConversationStore.getConversation(sourceConversationId);
    if (src == null) {
      throw StateError('Source conversation $sourceConversationId not found');
    }
    final newId = const Uuid().v4();
    final branchTitle =
        title ??
        ((src.title?.isNotEmpty ?? false) ? '⑂ ${src.title}' : '⑂ 分支對話');

    await db.transaction((txn) async {
      await txn.insert(
        'conversations',
        Conversation(
          id: newId,
          characterId: src.characterId,
          contextMode: src.contextMode,
          continuityId: src.continuityId,
          userPersonaId: src.userPersonaId,
          userPersonaSnapshot: src.userPersonaSnapshot,
          worldbookSetId: src.worldbookSetId,
          title: branchTitle,
        ).toMap(),
      );
      final msgs = await txn.query(
        'messages',
        where: 'conversation_id = ? AND id < ?',
        whereArgs: [sourceConversationId, beforeMessageId],
        orderBy: 'created_at ASC, id ASC',
      );
      final batch = txn.batch();
      for (final m in msgs) {
        final copy = Map<String, dynamic>.from(m)
          ..remove('id')
          ..['conversation_id'] = newId;
        batch.insert('messages', copy);
      }
      await batch.commit(noResult: true);
    });
    return newId;
  }

  static Future<List<Message>> getMessagesBeforeId(
    String conversationId,
    int beforeId, {
    int limit = 50,
  }) async {
    final db = await DatabaseHelper.database;
    final maps = await db.query(
      'messages',
      where: 'conversation_id = ? AND id < ?',
      whereArgs: [conversationId, beforeId],
      orderBy: 'created_at DESC, id DESC',
      limit: limit,
    );
    return maps.map((m) => Message.fromMap(m)).toList().reversed.toList();
  }

  static Future<bool> hasMessagesBefore(
    String conversationId,
    int beforeId,
  ) async {
    final db = await DatabaseHelper.database;
    final rows = await db.query(
      'messages',
      columns: ['id'],
      where: 'conversation_id = ? AND id < ?',
      whereArgs: [conversationId, beforeId],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  static Future<List<Message>> getMessages(
    String conversationId, {
    int? limit,
    int? offset,
  }) async {
    final db = await DatabaseHelper.database;
    if (limit != null) {
      final maps = await db.query(
        'messages',
        where: 'conversation_id = ?',
        whereArgs: [conversationId],
        orderBy: 'created_at DESC, id DESC',
        limit: limit,
        offset: offset,
      );
      return maps.map((m) => Message.fromMap(m)).toList().reversed.toList();
    } else {
      final maps = await db.query(
        'messages',
        where: 'conversation_id = ?',
        whereArgs: [conversationId],
        orderBy: 'created_at ASC, id ASC',
      );
      return maps.map((m) => Message.fromMap(m)).toList();
    }
  }

  static Future<List<Message>> getMessagesUpToId(
    String conversationId,
    int throughMessageId, {
    int limit = 50,
  }) async {
    final db = await DatabaseHelper.database;
    final maps = await db.query(
      'messages',
      where: 'conversation_id = ? AND id <= ?',
      whereArgs: <Object?>[conversationId, throughMessageId],
      orderBy: 'created_at DESC, id DESC',
      limit: limit,
    );
    return maps.map(Message.fromMap).toList().reversed.toList();
  }

  static Future<int> getMessageCount(String conversationId) async {
    final db = await DatabaseHelper.database;
    final result = await db.rawQuery(
      'SELECT COUNT(*) as count FROM messages WHERE conversation_id = ?',
      [conversationId],
    );
    return result.first['count'] as int;
  }

  static Future<bool> hasAnyAssistantMessage() async {
    final db = await DatabaseHelper.database;
    final rows = await db.rawQuery('''
        SELECT 1
        FROM messages
        WHERE is_user = 0
          AND character_id != '__holt_guide__'
        LIMIT 1
      ''');
    return rows.isNotEmpty;
  }

  static Future<int> getRpStorylineSourceCharacterCount({
    required String characterId,
    required String continuityId,
  }) async {
    final db = await DatabaseHelper.database;
    final rows = await db.rawQuery(
      '''
        SELECT COALESCE(SUM(LENGTH(m.text)), 0) AS source_chars
        FROM messages m
        INNER JOIN conversations c ON c.id = m.conversation_id
        WHERE c.character_id = ?
          AND c.context_mode = 'rp'
          AND c.continuity_id = ?
          AND trim(m.text) != ''
        ''',
      <Object?>[
        characterId,
        continuityId.trim().isEmpty ? 'main' : continuityId,
      ],
    );
    return (rows.first['source_chars'] as num?)?.toInt() ?? 0;
  }

  static Future<Message?> getLastMessage(String conversationId) async {
    final db = await DatabaseHelper.database;
    final maps = await db.query(
      'messages',
      where: 'conversation_id = ?',
      whereArgs: [conversationId],
      orderBy: 'created_at DESC, id DESC',
      limit: 1,
    );
    if (maps.isEmpty) return null;
    return Message.fromMap(maps.first);
  }

  static Future<void> deleteMessageById(
    int id, {
    String reason = 'delete',
  }) async {
    final db = await DatabaseHelper.database;
    final cleanup = await db.transaction<({List<String> files, List<int> ids})>((
      txn,
    ) async {
      final rows = await txn.query(
        'messages',
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (rows.isEmpty) return (files: const <String>[], ids: const <int>[]);
      final row = rows.single;
      final files = <String>{...DatabaseHelper._imagePathsFromRow(row)};
      await ReplyVariants._clearPending(txn, id);
      const revisionReasons = <String>{'reroll', 'user_resend', 'reply_switch'};
      if (revisionReasons.contains(reason)) {
        await _MessageInvalidation._archiveMessageRevision(
          txn,
          row,
          reason: reason,
        );
      } else {
        final voices = await txn.query(
          'saved_voices',
          columns: const <String>['file_path'],
          where:
              "message_id = ? OR message_id = ? OR message_id LIKE ? ESCAPE '\\'",
          whereArgs: <Object?>['$id', 'msg_$id', 'msg_$id\\_%'],
        );
        files.addAll(
          voices.map((voice) => voice['file_path']).whereType<String>(),
        );
        await txn.delete(
          'saved_voices',
          where:
              "message_id = ? OR message_id = ? OR message_id LIKE ? ESCAPE '\\'",
          whereArgs: <Object?>['$id', 'msg_$id', 'msg_$id\\_%'],
        );
        await txn.delete(
          'saved_messages',
          where:
              "message_id = ? OR message_id = ? OR message_id LIKE ? ESCAPE '\\'",
          whereArgs: <Object?>['$id', 'msg_$id', 'msg_$id\\_%'],
        );
        await txn.delete(
          'message_revisions',
          where: 'message_id = ? OR reply_user_message_id = ?',
          whereArgs: <Object?>[id, id],
        );
        await txn.delete(
          'chat_diagnostics',
          where: 'source_message_id = ? OR anchor_message_id = ?',
          whereArgs: <Object?>[id, id],
        );
      }
      if (row['is_user'] == 1 && revisionReasons.contains(reason)) {
        await txn.delete(
          'message_revisions',
          where: 'reply_user_message_id = ?',
          whereArgs: [id],
        );
      }
      await _MessageInvalidation._invalidateSummaryChainForMessage(
        txn,
        conversationId: row['conversation_id'] as String,
        messageId: id,
        reason: reason,
      );
      await txn.delete('messages', where: 'id = ?', whereArgs: [id]);
      // Regenerated replies may be selected again; keep their referenced media.
      return (
        files: reason == 'reroll' && row['is_user'] == 0
            ? const <String>[]
            : files.toList(growable: false),
        ids: <int>[id],
      );
    });
    await _clearMessagePreferences(cleanup.ids);
    await AppFileSafety.deleteOwnedFiles(
      await DatabaseHelper.filterUnreferencedOwnedFiles(cleanup.files),
    );
  }

  static Future<void> deleteMessageByFingerprint(
    Message msg, {
    String reason = 'delete',
  }) async {
    final db = await DatabaseHelper.database;
    final cleanup = await db.transaction<({List<String> files, List<int> ids})>((
      txn,
    ) async {
      const where =
          'conversation_id = ? AND character_id = ? AND text = ? '
          'AND is_user = ? AND created_at = ?';
      final args = [
        msg.conversationId,
        msg.characterId,
        msg.text,
        msg.isUser ? 1 : 0,
        msg.createdAt.toIso8601String(),
      ];
      final rows = await txn.query('messages', where: where, whereArgs: args);
      final files = <String>{...rows.expand(DatabaseHelper._imagePathsFromRow)};
      final ids = <int>[];
      const revisionReasons = <String>{'reroll', 'user_resend', 'reply_switch'};
      for (final row in rows) {
        final messageId = row['id'] as int?;
        final conversationId = row['conversation_id'] as String?;
        if (messageId == null || conversationId == null) continue;
        ids.add(messageId);
        await ReplyVariants._clearPending(txn, messageId);
        if (revisionReasons.contains(reason)) {
          await _MessageInvalidation._archiveMessageRevision(
            txn,
            row,
            reason: reason,
          );
        } else {
          final voices = await txn.query(
            'saved_voices',
            columns: const <String>['file_path'],
            where:
                "message_id = ? OR message_id = ? OR message_id LIKE ? ESCAPE '\\'",
            whereArgs: <Object?>[
              '$messageId',
              'msg_$messageId',
              'msg_$messageId\\_%',
            ],
          );
          files.addAll(
            voices.map((voice) => voice['file_path']).whereType<String>(),
          );
          for (final table in const <String>[
            'saved_voices',
            'saved_messages',
          ]) {
            await txn.delete(
              table,
              where:
                  "message_id = ? OR message_id = ? OR message_id LIKE ? ESCAPE '\\'",
              whereArgs: <Object?>[
                '$messageId',
                'msg_$messageId',
                'msg_$messageId\\_%',
              ],
            );
          }
          await txn.delete(
            'message_revisions',
            where: 'message_id = ? OR reply_user_message_id = ?',
            whereArgs: <Object?>[messageId, messageId],
          );
          await txn.delete(
            'chat_diagnostics',
            where: 'source_message_id = ? OR anchor_message_id = ?',
            whereArgs: <Object?>[messageId, messageId],
          );
        }
        await _MessageInvalidation._invalidateSummaryChainForMessage(
          txn,
          conversationId: conversationId,
          messageId: messageId,
          reason: reason,
        );
      }
      await txn.delete('messages', where: where, whereArgs: args);
      return (files: files.toList(growable: false), ids: ids);
    });
    await _clearMessagePreferences(cleanup.ids);
    await AppFileSafety.deleteOwnedFiles(
      await DatabaseHelper.filterUnreferencedOwnedFiles(cleanup.files),
    );
  }

  static Future<void> _clearMessagePreferences(Iterable<int> ids) async {
    final SharedPreferences prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } on MissingPluginException {
      // Preference cleanup must never roll back a completed database delete.
      return;
    }
    for (final id in ids) {
      for (final key in <String>[
        'scratch_msg_$id',
        'scratch_$id',
        'transfer_msg_$id',
        'transfer_$id',
      ]) {
        await prefs.remove(key);
      }
    }
  }

  static Future<Message?> getMessageById(int id) async {
    final db = await DatabaseHelper.database;
    final rows = await db.query(
      'messages',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    return rows.isEmpty ? null : Message.fromMap(rows.first);
  }

  static Future<bool> messageSnapshotsStillCurrent(
    Iterable<Message> snapshots,
  ) async {
    final expected = <int, int>{};
    for (final message in snapshots) {
      final id = message.id;
      if (id != null) expected[id] = message.revision;
    }
    if (expected.isEmpty) return true;
    final db = await DatabaseHelper.database;
    final placeholders = List.filled(expected.length, '?').join(',');
    final rows = await db.rawQuery(
      'SELECT id, revision FROM messages WHERE id IN ($placeholders)',
      <Object?>[...expected.keys],
    );
    if (rows.length != expected.length) return false;
    for (final row in rows) {
      final id = row['id'] as int?;
      if (id == null || (row['revision'] as int? ?? 1) != expected[id]) {
        return false;
      }
    }
    return true;
  }

  static Future<List<ChatDiagnosticEvent>> getChatDiagnostics(
    String conversationId,
  ) async {
    final db = await DatabaseHelper.database;
    final rows = await db.query(
      'chat_diagnostics',
      where: 'conversation_id = ?',
      whereArgs: <Object?>[conversationId],
      orderBy: 'created_at ASC, id ASC',
    );
    return rows.map(ChatDiagnosticEvent.fromMap).toList(growable: false);
  }

  static Future<ChatDiagnosticEvent> upsertChatDiagnostic(
    ChatDiagnosticEvent event,
  ) async {
    final db = await DatabaseHelper.database;
    final id = await db.transaction<int>((txn) async {
      final existing = await txn.query(
        'chat_diagnostics',
        columns: const <String>['id'],
        where: 'conversation_id = ? AND source_message_id = ?',
        whereArgs: <Object?>[event.conversationId, event.sourceMessageId],
        limit: 1,
      );
      final values = event.toMap()..remove('id');
      if (existing.isNotEmpty) {
        final existingId = existing.single['id'] as int;
        await txn.update(
          'chat_diagnostics',
          values,
          where: 'id = ?',
          whereArgs: <Object?>[existingId],
        );
        return existingId;
      }
      return txn.insert('chat_diagnostics', values);
    });
    return ChatDiagnosticEvent(
      id: id,
      conversationId: event.conversationId,
      sourceMessageId: event.sourceMessageId,
      anchorMessageId: event.anchorMessageId,
      category: event.category,
      statusCode: event.statusCode,
      provider: event.provider,
      model: event.model,
      rawLog: event.rawLog,
      createdAt: event.createdAt,
    );
  }

  static Future<void> deleteChatDiagnostic(int id) async {
    final db = await DatabaseHelper.database;
    await db.delete(
      'chat_diagnostics',
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
  }

  static Future<void> deleteChatDiagnosticsForMessages(
    Iterable<int> messageIds,
  ) async {
    final ids = messageIds.toSet().toList(growable: false);
    if (ids.isEmpty) return;
    final db = await DatabaseHelper.database;
    final placeholders = List.filled(ids.length, '?').join(',');
    await db.delete(
      'chat_diagnostics',
      where:
          'source_message_id IN ($placeholders) OR '
          'anchor_message_id IN ($placeholders)',
      whereArgs: <Object?>[...ids, ...ids],
    );
  }

  static Future<void> updateMessageText(
    int id,
    String newText, {
    List<String>? imagePaths,
  }) async {
    final db = await DatabaseHelper.database;
    final deletedMedia = <String>{};
    await db.transaction<void>((txn) async {
      final rows = await txn.query(
        'messages',
        where: 'id = ?',
        whereArgs: <Object?>[id],
        limit: 1,
      );
      if (rows.isEmpty) return;
      final row = rows.single;
      final oldText = row['text'] as String? ?? '';
      final oldPaths = DatabaseHelper._imagePathsFromRow(
        row,
      ).toList(growable: false);
      final normalizedNextPaths = imagePaths == null
          ? oldPaths
          : imagePaths
                .map((p) => p.trim())
                .where((p) => p.isNotEmpty)
                .toList(growable: false);
      final imagesChanged =
          imagePaths != null && !_sameStringList(oldPaths, normalizedNextPaths);
      if (oldText == newText && !imagesChanged) return;
      await ReplyVariants._clearPending(txn, id);
      if (row['is_user'] == 1) {
        await txn.delete(
          'message_revisions',
          where: 'reply_user_message_id = ?',
          whereArgs: [id],
        );
      }
      await _MessageInvalidation._archiveMessageRevision(
        txn,
        row,
        reason: 'edit',
      );
      await _MessageInvalidation._invalidateSummaryChainForMessage(
        txn,
        conversationId: row['conversation_id'] as String,
        messageId: id,
        reason: 'edit',
      );
      final updates = <String, Object?>{
        'text': newText,
        'revision': (row['revision'] as int? ?? 1) + 1,
        'summary_recorded': 0,
        'persona_card_json': '',
      };
      if (imagesChanged) {
        updates['image_path'] = normalizedNextPaths.isEmpty
            ? null
            : normalizedNextPaths.first;
        updates['image_paths_json'] = jsonEncode(normalizedNextPaths);
        final alignedDescriptions = _alignDescriptionsForEditedImages(
          oldPaths: oldPaths,
          nextPaths: normalizedNextPaths,
          rawDescriptionsJson: row['image_descriptions_json'],
        );
        updates['image_descriptions_json'] = jsonEncode(alignedDescriptions);
        if (normalizedNextPaths.isEmpty) {
          updates['image_description_locked'] = 0;
        }
        for (final removed in oldPaths) {
          if (!normalizedNextPaths.contains(removed)) {
            deletedMedia.add(removed);
          }
        }
      }
      await txn.update(
        'messages',
        updates,
        where: 'id = ?',
        whereArgs: <Object?>[id],
      );
    });
    if (deletedMedia.isNotEmpty) {
      await AppFileSafety.deleteOwnedFiles(
        await DatabaseHelper.filterUnreferencedOwnedFiles(deletedMedia),
      );
    }
  }

  static bool _sameStringList(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static List<String> _alignDescriptionsForEditedImages({
    required List<String> oldPaths,
    required List<String> nextPaths,
    required Object? rawDescriptionsJson,
  }) {
    if (nextPaths.isEmpty) return const <String>[];
    final oldDescriptions = <String>[];
    if (rawDescriptionsJson is String && rawDescriptionsJson.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawDescriptionsJson);
        if (decoded is List) {
          oldDescriptions.addAll(decoded.map((e) => e?.toString() ?? ''));
        }
      } catch (_) {}
    }
    if (oldDescriptions.isEmpty) return const <String>[];
    final result = <String>[];
    for (final path in nextPaths) {
      final oldIdx = oldPaths.indexOf(path);
      if (oldIdx >= 0 && oldIdx < oldDescriptions.length) {
        result.add(oldDescriptions[oldIdx]);
      } else {
        result.add('');
      }
    }
    return result;
  }

  /// 貼紙只是畫面上的東西，不算編輯：不動 revision，也不讓摘要失效。
  static Future<void> updateMessageStamps(
    int messageId,
    List<MessageStamp> stamps,
  ) async {
    final db = await DatabaseHelper.database;
    await db.update(
      'messages',
      <String, Object?>{'stamps_json': MessageStamp.encodeAll(stamps)},
      where: 'id = ?',
      whereArgs: <Object?>[messageId],
    );
  }

  static Future<List<Message>> getMessagesWithUntoldStamps(
    String conversationId,
  ) async {
    final db = await DatabaseHelper.database;
    final rows = await db.query(
      'messages',
      where: 'conversation_id = ? AND stamps_json LIKE ?',
      whereArgs: <Object?>[conversationId, '%${MessageStamp.untoldMarker}%'],
    );
    return rows.map(Message.fromMap).toList();
  }

  static Future<bool> updateMessagePersonaCard(
    int messageId,
    PersonaCardState state,
  ) async {
    final db = await DatabaseHelper.database;
    final updated = await db.update(
      'messages',
      <String, Object?>{'persona_card_json': state.encode()},
      where: 'id = ? AND is_user = 0',
      whereArgs: <Object?>[messageId],
    );
    return updated == 1;
  }

  static Future<bool> addCharacterFromPersonaCard({
    required int messageId,
    required Map<String, Object?> character,
    required PersonaCardState cardState,
  }) async {
    final db = await DatabaseHelper.database;
    return db.transaction<bool>((txn) async {
      final rows = await txn.query(
        'messages',
        columns: <String>['id'],
        where: 'id = ? AND is_user = 0',
        whereArgs: <Object?>[messageId],
        limit: 1,
      );
      if (rows.isEmpty) return false;
      await txn.insert('characters', character);
      final updated = await txn.update(
        'messages',
        <String, Object?>{'persona_card_json': cardState.encode()},
        where: 'id = ? AND is_user = 0',
        whereArgs: <Object?>[messageId],
      );
      if (updated != 1) {
        throw StateError('Source reply disappeared while adding character.');
      }
      return true;
    });
  }
}
