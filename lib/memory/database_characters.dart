part of 'database.dart';

class _CharacterStore {
  static Future<void> insertCharacter(Map<String, dynamic> char) async {
    final db = await DatabaseHelper.database;
    await db.insert(
      'characters',
      char,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  static Future<void> updateCharacter(
    String id,
    Map<String, dynamic> updates,
  ) async {
    final db = await DatabaseHelper.database;
    final safeUpdates = sanitizeCharacterUpdates(updates);
    await db.update(
      'characters',
      safeUpdates,
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  static Future<void> updateCharacterWhisper(
    String id, {
    String? userText,
    String? modelText,
    String? source,
    bool? modelOverrideEnabled,
  }) async {
    final updates = <String, Object?>{};
    if (userText != null) updates['whisper_user_text'] = userText;
    if (modelText != null) updates['whisper_model_text'] = modelText;
    if (source != null) updates['whisper_source'] = source;
    if (modelOverrideEnabled != null) {
      updates['whisper_model_override'] = modelOverrideEnabled ? 1 : 0;
    }
    if (updates.isEmpty) return;
    final db = await DatabaseHelper.database;
    await db.update('characters', updates, where: 'id = ?', whereArgs: [id]);
  }

  static Future<void> updateCharacterSignature(
    String id,
    String signature,
  ) async {
    final db = await DatabaseHelper.database;
    final bounded = signature
        .trim()
        .split(RegExp(r'\r?\n'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .take(4)
        .join('\n');
    await db.update(
      'characters',
      {'signature': String.fromCharCodes(bounded.runes.take(64))},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  static Map<String, dynamic> sanitizeCharacterUpdates(
    Map<String, dynamic> updates, {
    String? updatedAt,
  }) {
    final safeUpdates = Map<String, dynamic>.from(updates)
      ..remove('id')
      ..remove('created_at');
    safeUpdates['updated_at'] = updatedAt ?? DateTime.now().toIso8601String();
    return safeUpdates;
  }

  static Future<List<Map<String, dynamic>>> getCharacters() async {
    final db = await DatabaseHelper.database;
    final rows = await db.query('characters', orderBy: 'updated_at DESC');
    return rows
        .map((row) => Map<String, dynamic>.from(row))
        .toList(growable: true);
  }

  static Future<Map<String, dynamic>?> getCharacter(String id) async {
    final db = await DatabaseHelper.database;
    final maps = await db.query(
      'characters',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return maps.isEmpty ? null : Map<String, dynamic>.from(maps.first);
  }

  static Future<void> deleteCharacter(String id) async {
    final db = await DatabaseHelper.database;
    final deletedConversationIds = <String>[];
    final deletedMessageIds = <int>[];
    final filesToDelete = await db.transaction<Set<String>>((txn) async {
      final files = <String>{};
      final characterRows = await txn.query(
        'characters',
        columns: const <String>['name', 'avatar_path'],
        where: 'id = ?',
        whereArgs: <Object?>[id],
        limit: 1,
      );
      final characterName = characterRows.isEmpty
          ? ''
          : characterRows.first['name']?.toString() ?? '';
      if (characterRows.isNotEmpty) {
        final avatar = characterRows.first['avatar_path'];
        if (avatar is String && avatar.isNotEmpty) files.add(avatar);
      }
      final convs = await txn.query(
        'conversations',
        columns: ['id'],
        where: 'character_id = ?',
        whereArgs: [id],
      );
      final convIds = convs.map((c) => c['id'] as String).toList();
      deletedConversationIds.addAll(convIds);

      for (final cid in convIds) {
        final voices = await txn.query(
          'saved_voices',
          columns: ['file_path'],
          where: 'source_conversation_id = ?',
          whereArgs: [cid],
        );
        files.addAll(voices.map((row) => row['file_path']).whereType<String>());
        final images = await txn.query(
          'messages',
          columns: ['id', 'image_path', 'image_paths_json'],
          where: 'conversation_id = ?',
          whereArgs: [cid],
        );
        deletedMessageIds.addAll(
          images.map((row) => row['id']).whereType<int>(),
        );
        files.addAll(images.expand(DatabaseHelper._imagePathsFromRow));
        files.addAll(await ReplyVariants._archivedMedia(txn, cid));
      }
      final voices = await txn.query(
        'saved_voices',
        columns: ['file_path'],
        where: 'character_id = ?',
        whereArgs: [id],
      );
      files.addAll(voices.map((row) => row['file_path']).whereType<String>());
      final stickers = await txn.query(
        'stickers',
        columns: ['file_path'],
        where: 'character_id = ?',
        whereArgs: [id],
      );
      files.addAll(stickers.map((row) => row['file_path']).whereType<String>());

      await txn.update(
        'user_personas',
        <String, Object?>{'red_line_character_id': ''},
        where: 'red_line_character_id = ?',
        whereArgs: <Object?>[id],
      );
      if (characterName.isNotEmpty) {
        final sameName = await txn.query(
          'characters',
          columns: const <String>['id'],
          where: 'name = ? AND id != ?',
          whereArgs: <Object?>[characterName, id],
          limit: 1,
        );
        if (sameName.isEmpty) {
          await txn.rawInsert(
            '''
            INSERT INTO backpack_items(
              owner_id, item_id, quantity, given_by, starred,
              created_at, updated_at
            )
            SELECT owner_id, item_id, SUM(quantity), '', MAX(starred),
                   MIN(created_at), MAX(updated_at)
            FROM backpack_items
            WHERE owner_id = 'user' AND given_by = ?
            GROUP BY owner_id, item_id
            ON CONFLICT(owner_id, item_id, given_by) DO UPDATE SET
              quantity = backpack_items.quantity + excluded.quantity,
              starred = MAX(backpack_items.starred, excluded.starred),
              updated_at = excluded.updated_at
            ''',
            <Object?>[characterName],
          );
          await txn.delete(
            'backpack_items',
            where: "owner_id = 'user' AND given_by = ?",
            whereArgs: <Object?>[characterName],
          );
        }
      }

      final batch = txn.batch();
      for (final cid in convIds) {
        batch.delete(
          'chat_diagnostics',
          where: 'conversation_id = ?',
          whereArgs: [cid],
        );
        batch.delete(
          'saved_voices',
          where: 'source_conversation_id = ?',
          whereArgs: [cid],
        );
        batch.delete(
          'character_signatures',
          where: 'conversation_id = ?',
          whereArgs: [cid],
        );
        batch.delete(
          'saved_messages',
          where: 'conversation_id = ?',
          whereArgs: [cid],
        );
        batch.delete(
          'message_revisions',
          where: 'conversation_id = ?',
          whereArgs: [cid],
        );
        batch.delete(
          'character_profile_revisions',
          where: 'conversation_id = ?',
          whereArgs: [cid],
        );
        batch.delete(
          'messages',
          where: 'conversation_id = ?',
          whereArgs: [cid],
        );
        batch.delete('conversations', where: 'id = ?', whereArgs: [cid]);
      }
      batch.delete('stickers', where: 'character_id = ?', whereArgs: [id]);
      batch.delete('saved_voices', where: 'character_id = ?', whereArgs: [id]);
      batch.delete(
        'saved_messages',
        where: 'character_id = ?',
        whereArgs: [id],
      );
      batch.rawDelete(
        'DELETE FROM spider_web_links '
        'WHERE character_id = ? '
        'OR memory_id_1 IN '
        '(SELECT id FROM memories WHERE character_id = ?) '
        'OR memory_id_2 IN '
        '(SELECT id FROM memories WHERE character_id = ?)',
        [id, id, id],
      );
      batch.rawDelete(
        'DELETE FROM emotion_points '
        'WHERE character_id = ? '
        // RP 故事線的情緒範圍存成「角色id#rp:故事線」（見 EmotionCoordinates.rpScopeMark），一併刪除。
        'OR character_id LIKE ? '
        'OR memory_id IN '
        '(SELECT id FROM memories WHERE character_id = ?)',
        [id, '$id#rp:%', id],
      );
      batch.rawDelete(
        'DELETE FROM grudge_seals '
        'WHERE character_id = ? '
        // RP 故事線的情緒範圍存成「角色id#rp:故事線」（見 EmotionCoordinates.rpScopeMark），一併刪除。
        'OR character_id LIKE ? '
        'OR memory_id IN '
        '(SELECT id FROM memories WHERE character_id = ?)',
        [id, '$id#rp:%', id],
      );
      batch.rawDelete(
        'DELETE FROM character_timeline '
        'WHERE character_id = ? '
        'OR source_memory_id IN '
        '(SELECT id FROM memories WHERE character_id = ?)',
        [id, id],
      );
      batch.delete(
        'rp_character_timeline',
        where: 'character_id = ?',
        whereArgs: [id],
      );
      batch.delete(
        'rp_story_relationship_events',
        where: 'character_id = ?',
        whereArgs: [id],
      );
      batch.delete(
        'rp_story_relationships',
        where: 'character_id = ?',
        whereArgs: [id],
      );
      batch.delete(
        'rp_story_projection_revisions',
        where: 'character_id = ?',
        whereArgs: [id],
      );
      batch.delete(
        'rp_story_states',
        where: 'character_id = ?',
        whereArgs: [id],
      );
      batch.delete(
        'rp_worldbook_review_items',
        where: 'character_id = ?',
        whereArgs: [id],
      );
      batch.delete(
        'rp_worldbook_sync_state',
        where: 'character_id = ?',
        whereArgs: [id],
      );
      batch.delete(
        'rp_worldbook_entries',
        where: 'character_id = ?',
        whereArgs: [id],
      );
      batch.delete(
        'rp_story_entity_aliases',
        where: 'character_id = ?',
        whereArgs: [id],
      );
      batch.delete(
        'rp_story_characters',
        where: 'character_id = ?',
        whereArgs: [id],
      );
      batch.delete('archive', where: 'character_id = ?', whereArgs: [id]);
      batch.delete('backpack_items', where: 'owner_id = ?', whereArgs: [id]);
      batch.delete('sticky_notes', where: 'character_id = ?', whereArgs: [id]);
      batch.delete(
        'character_diaries',
        where: 'character_id = ?',
        whereArgs: [id],
      );
      batch.delete('usage_logs', where: 'character_id = ?', whereArgs: [id]);
      batch.delete(
        'web_search_usage_logs',
        where: 'character_id = ?',
        whereArgs: [id],
      );
      batch.delete(
        'pending_memory_actions',
        where: 'character_id = ?',
        whereArgs: [id],
      );
      batch.delete(
        'memory_rejection_tombstones',
        where: 'character_id = ?',
        whereArgs: [id],
      );
      batch.delete('rp_storylines', where: 'character_id = ?', whereArgs: [id]);
      batch.delete(
        'group_chat_members',
        where: 'character_id = ?',
        whereArgs: [id],
      );
      // 群聊至少要兩人（建立／編輯同一條規則）：刪掉這位後不足人數的群，
      // 先清掉剩下的成員，下面「沒有成員的群」清理會把整個群一起移除。
      batch.rawDelete(
        'DELETE FROM group_chat_members WHERE group_id IN '
        '(SELECT group_id FROM group_chat_members GROUP BY group_id '
        'HAVING COUNT(*) < ${GroupChat.minMembers})',
      );
      batch.rawDelete(
        'DELETE FROM group_messages WHERE group_id NOT IN '
        '(SELECT DISTINCT group_id FROM group_chat_members)',
      );
      batch.rawDelete(
        'DELETE FROM group_memories WHERE group_id NOT IN '
        '(SELECT DISTINCT group_id FROM group_chat_members)',
      );
      batch.rawDelete(
        'DELETE FROM group_conversations WHERE group_id NOT IN '
        '(SELECT DISTINCT group_id FROM group_chat_members)',
      );
      batch.rawDelete(
        'DELETE FROM group_chats WHERE id NOT IN '
        '(SELECT DISTINCT group_id FROM group_chat_members)',
      );
      batch.delete(
        'character_persona_bindings',
        where: 'character_id = ?',
        whereArgs: [id],
      );
      batch.delete(
        'memory_embeddings',
        where: 'memory_id IN (SELECT id FROM memories WHERE character_id = ?)',
        whereArgs: [id],
      );
      batch.delete('memories', where: 'character_id = ?', whereArgs: [id]);
      batch.delete(
        'context_summaries',
        where: 'character_id = ?',
        whereArgs: [id],
      );
      batch.delete(
        'context_summary_repairs',
        where: 'character_id = ?',
        whereArgs: [id],
      );
      batch.delete(
        'context_keywords',
        where: 'character_id = ?',
        whereArgs: [id],
      );
      batch.delete(
        'character_self_notes',
        where: 'character_id = ?',
        whereArgs: [id],
      );
      batch.delete(
        'context_summary_segments',
        where: 'character_id = ?',
        whereArgs: [id],
      );
      batch.delete('characters', where: 'id = ?', whereArgs: [id]);
      await batch.commit(noResult: true);
      return files;
    });
    for (final conversationId in deletedConversationIds) {
      await _ConversationStore._clearConversationPreferences(conversationId);
    }
    await _MessageStore._clearMessagePreferences(deletedMessageIds);
    await _clearCharacterPreferences(id, filesToDelete);
    await AppFileSafety.deleteOwnedFiles(
      await DatabaseHelper.filterUnreferencedOwnedFiles(filesToDelete),
    );
  }

  static Future<void> _clearCharacterPreferences(
    String id,
    Set<String> filesToDelete,
  ) async {
    final SharedPreferences prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } on MissingPluginException {
      // Database deletion is authoritative; preference cleanup is secondary.
      return;
    }
    final encoded = Uri.encodeComponent(id);
    final exact = <String>{
      'spider_web_node_positions_v1_$id',
      'spider_web_curation_job_v1_$id',
      'scratch_coins_$id',
      'scratch_daily_grant_$id',
      'pack_seen_maxid_$id',
      'marriage_count_$id',
      'marriage_signed_$id',
      'marriage_date_$id',
      'marriage_char_proposed_$id',
      'mood_glow_character_state_v1_$id',
      'mood_calendar_days_v1:$id',
      'call_asr_vocab_v1_$id',
      'pending_character_remark_change_v1_$id',
      'context_mode_history_filter_v1:$id',
      'chat_model_snapshot_v1_$id',
      'thinking_display_v1_$id',
      'reasoning_effort_char_v1_$id',
      'handwritten_thinking_prompt_v1_$id',
      'keepalive_heartbeat_$id',
      'x_enabled_$id',
      'x_unlimited_$id',
      'x_limit_$id',
      'x_handle_$id',
    };
    for (final key in prefs.getKeys().toList(growable: false)) {
      final remove =
          exact.contains(key) ||
          key.startsWith('pending_gift_v1:$id') ||
          key.startsWith('mood_journal_v1:$id:') ||
          key.startsWith('whisper_rp_v1:$id:') ||
          key.startsWith('home_note_display_v1:$id:') ||
          key.startsWith('x_count_${id}_') ||
          key.endsWith('_$encoded') &&
              key.startsWith('user_avatar_glow_binding_color_v1_') ||
          key.startsWith('dream_curation_last_count_scope_v1:$encoded:');
      if (!remove) continue;
      if (key.startsWith('mood_journal_v1:$id:')) {
        final raw = prefs.getString(key);
        if (raw != null) {
          try {
            final decoded = jsonDecode(raw);
            if (decoded is Map) {
              for (final field in const <String>[
                'photo',
                'image_path',
                'imagePath',
              ]) {
                final path = decoded[field];
                if (path is String && path.isNotEmpty) filesToDelete.add(path);
              }
            }
          } catch (_) {}
        }
      }
      await prefs.remove(key);
    }
    final starred = prefs.getStringList('starred_character_ids_v1');
    if (starred != null) {
      await prefs.setStringList(
        'starred_character_ids_v1',
        starred.where((value) => value != id).toList(growable: false),
      );
    }
    for (final key in const <String>[
      'anniversary_entries_v1',
      'anniversary_display_settings_v1',
    ]) {
      final raw = prefs.getString(key);
      if (raw == null) continue;
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          decoded.removeWhere(
            (entry) => entry is Map && entry['character_id'] == id,
          );
          await prefs.setString(key, jsonEncode(decoded));
        } else if (decoded is Map) {
          decoded.removeWhere(
            (entryKey, _) =>
                entryKey == id || entryKey.toString().endsWith('::$encoded'),
          );
          await prefs.setString(key, jsonEncode(decoded));
        }
      } catch (_) {}
    }
    final bindingsRaw = prefs.getString('background_preset_bindings_v1');
    if (bindingsRaw != null) {
      try {
        final bindings = jsonDecode(bindingsRaw);
        if (bindings is Map) {
          bindings.remove(id);
          await prefs.setString(
            'background_preset_bindings_v1',
            jsonEncode(bindings),
          );
        }
      } catch (_) {}
    }
    await SecureStore.delete('x_access_$id');
    await SecureStore.delete('x_refresh_$id');
  }

  /// 改角色資料與寫修訂紀錄同一個交易：不會出現「改了卻沒有紀錄可撤回」。
  static Future<int> applyCharacterProfileRevision({
    required String characterId,
    required Map<String, dynamic> updates,
    required ContextMode contextMode,
    required String conversationId,
    required int messageId,
    required String beforeJson,
    required String afterJson,
    required String changedFieldsJson,
  }) async {
    final db = await DatabaseHelper.database;
    final now = DateTime.now().toIso8601String();
    final safeUpdates = sanitizeCharacterUpdates(updates);
    return db.transaction<int>((txn) async {
      await txn.update(
        'characters',
        safeUpdates,
        where: 'id = ?',
        whereArgs: <Object?>[characterId],
      );
      return txn.insert('character_profile_revisions', <String, Object?>{
        'character_id': characterId,
        'context_mode': contextMode.storageValue,
        'conversation_id': conversationId,
        'message_id': messageId,
        'before_json': beforeJson,
        'after_json': afterJson,
        'changed_fields_json': changedFieldsJson,
        'status': 'applied',
        'created_at': now,
        'updated_at': now,
      });
    });
  }

  static Future<List<Map<String, dynamic>>>
  getCharacterProfileRevisionsForConversation(String conversationId) async {
    final db = await DatabaseHelper.database;
    final rows = await db.query(
      'character_profile_revisions',
      where: 'conversation_id = ?',
      whereArgs: <Object?>[conversationId],
      orderBy: 'id ASC',
    );
    return rows.map((row) => Map<String, dynamic>.from(row)).toList();
  }

  static Future<Map<String, dynamic>?> getLatestCharacterProfileRevision(
    String characterId,
    ContextMode contextMode,
  ) async {
    final db = await DatabaseHelper.database;
    final rows = await db.query(
      'character_profile_revisions',
      where: "character_id = ? AND context_mode = ? AND status = 'applied'",
      whereArgs: <Object?>[characterId, contextMode.storageValue],
      orderBy: 'id DESC',
      limit: 1,
    );
    return rows.isEmpty ? null : Map<String, dynamic>.from(rows.first);
  }

  static Future<Map<String, dynamic>?> getCharacterProfileRevisionById(
    int id,
  ) async {
    final db = await DatabaseHelper.database;
    final rows = await db.query(
      'character_profile_revisions',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    return rows.isEmpty ? null : Map<String, dynamic>.from(rows.first);
  }

  static Future<List<Map<String, dynamic>>>
  getAppliedCharacterProfileRevisionsForMessage(int messageId) async {
    final db = await DatabaseHelper.database;
    final rows = await db.query(
      'character_profile_revisions',
      where: "message_id = ? AND status = 'applied'",
      whereArgs: <Object?>[messageId],
      orderBy: 'id DESC',
    );
    return rows.map((row) => Map<String, dynamic>.from(row)).toList();
  }

  static Future<bool> markCharacterProfileRevisionReverted(int id) async {
    final db = await DatabaseHelper.database;
    final updated = await db.update(
      'character_profile_revisions',
      <String, Object?>{
        'status': 'reverted',
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: "id = ? AND status = 'applied'",
      whereArgs: <Object?>[id],
    );
    return updated == 1;
  }
}
