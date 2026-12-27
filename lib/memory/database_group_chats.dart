part of 'database.dart';

/// 多模型群聊資料操作（2～5 名 AI 角色）。
extension DatabaseGroupChatsExtension on DatabaseHelper {
  static List<GroupChatMember> _normalizeMembers(
    String groupId,
    List<GroupChatMember> members,
  ) {
    final seen = <String>{};
    final normalized = <GroupChatMember>[];
    for (final member in members) {
      final charId = member.characterId.trim();
      if (charId.isEmpty || !seen.add(charId)) continue;
      normalized.add(
        member.copyWith(
          groupId: groupId,
          characterId: charId,
          provider: member.provider.trim(),
          model: member.model.trim(),
          groupNickname: member.groupNickname.trim(),
          sortOrder: normalized.length,
        ),
      );
      if (normalized.length >= GroupChat.maxMembers) break;
    }
    return normalized;
  }

  static Future<List<GroupChat>> getGroupChats() async {
    final db = await DatabaseHelper.database;
    final groupRows = await db.query(
      'group_chats',
      orderBy: 'updated_at DESC, created_at DESC',
    );
    if (groupRows.isEmpty) return const <GroupChat>[];
    final memberRows = await db.query(
      'group_chat_members',
      orderBy: 'sort_order ASC, character_id ASC',
    );
    final membersByGroup = <String, List<GroupChatMember>>{};
    for (final row in memberRows) {
      final member = GroupChatMember.fromMap(row);
      membersByGroup
          .putIfAbsent(member.groupId, () => <GroupChatMember>[])
          .add(member);
    }
    return groupRows
        .map((row) {
          final id = row['id']?.toString() ?? '';
          return GroupChat.fromMap(
            row,
            members: membersByGroup[id] ?? const <GroupChatMember>[],
          );
        })
        .toList(growable: false);
  }

  static Future<GroupChat?> getGroupChat(String groupId) async {
    final id = groupId.trim();
    if (id.isEmpty) return null;
    final db = await DatabaseHelper.database;
    final rows = await db.query(
      'group_chats',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final memberRows = await db.query(
      'group_chat_members',
      where: 'group_id = ?',
      whereArgs: <Object?>[id],
      orderBy: 'sort_order ASC, character_id ASC',
    );
    return GroupChat.fromMap(
      rows.first,
      members: memberRows.map(GroupChatMember.fromMap).toList(growable: false),
    );
  }

  static Future<GroupChat> createGroupChat({
    String? id,
    required String name,
    String topic = '',
    required List<GroupChatMember> members,
    int maxAutoResponders = 2,
    bool sharedCacheLane = false,
    ContextMode chatMode = ContextMode.daily,
    bool showModelBadge = true,
  }) async {
    final groupId = (id ?? '').trim().isEmpty ? const Uuid().v4() : id!.trim();
    final normalizedMembers = _normalizeMembers(groupId, members);
    if (normalizedMembers.length < GroupChat.minMembers) {
      throw ArgumentError(
        'Group chat requires at least ${GroupChat.minMembers} unique characters.',
      );
    }
    final now = DateTime.now();
    final group = GroupChat(
      id: groupId,
      name: name.trim().isEmpty ? '群聊' : name.trim(),
      topic: topic.trim(),
      maxAutoResponders: maxAutoResponders.clamp(1, GroupChat.maxMembers),
      sharedCacheLane: sharedCacheLane,
      chatMode: chatMode,
      showModelBadge: showModelBadge,
      createdAt: now,
      updatedAt: now,
      members: normalizedMembers,
    );
    final db = await DatabaseHelper.database;
    await db.transaction((txn) async {
      await txn.insert('group_chats', group.toMap());
      for (final member in normalizedMembers) {
        await txn.insert('group_chat_members', member.toMap());
      }
    });
    return group;
  }

  static Future<GroupChat?> updateGroupChat({
    required String groupId,
    required String name,
    String topic = '',
    required List<GroupChatMember> members,
    int maxAutoResponders = 2,
    // null 保留原值：其他只改名單的呼叫端不會順手把開關關掉。
    bool? sharedCacheLane,
    ContextMode? chatMode,
    bool? showModelBadge,
  }) async {
    final existing = await getGroupChat(groupId);
    if (existing == null) return null;
    final normalizedMembers = _normalizeMembers(groupId, members);
    if (normalizedMembers.length < GroupChat.minMembers) {
      throw ArgumentError(
        'Group chat requires at least ${GroupChat.minMembers} unique characters.',
      );
    }
    final now = DateTime.now();
    final updated = existing.copyWith(
      name: name.trim().isEmpty ? existing.name : name.trim(),
      topic: topic.trim(),
      maxAutoResponders: maxAutoResponders.clamp(1, GroupChat.maxMembers),
      sharedCacheLane: sharedCacheLane,
      chatMode: chatMode,
      showModelBadge: showModelBadge,
      updatedAt: now,
      members: normalizedMembers,
    );
    final keptIds = <String>{for (final m in normalizedMembers) m.characterId};
    final db = await DatabaseHelper.database;
    await db.transaction((txn) async {
      await txn.update(
        'group_chats',
        <String, Object?>{
          'name': updated.name,
          'topic': updated.topic,
          'max_auto_responders': updated.maxAutoResponders,
          'shared_cache_lane': updated.sharedCacheLane ? 1 : 0,
          'chat_mode': updated.chatMode.storageValue,
          'show_model_badge': updated.showModelBadge ? 1 : 0,
          'updated_at': now.toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: <Object?>[groupId],
      );
      await txn.delete(
        'group_chat_members',
        where: 'group_id = ?',
        whereArgs: <Object?>[groupId],
      );
      for (final member in normalizedMembers) {
        await txn.insert('group_chat_members', member.toMap());
        // 加回群：拿掉「已退出」。
        await txn.delete(
          'group_member_departures',
          where: 'group_id = ? AND character_id = ?',
          whereArgs: <Object?>[groupId, member.characterId],
        );
      }
      for (final old in existing.members) {
        if (keptIds.contains(old.characterId)) continue;
        await txn.insert('group_member_departures', <String, Object?>{
          'group_id': groupId,
          'character_id': old.characterId,
          'left_at': now.toIso8601String(),
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
    return updated;
  }

  /// 群層的小設定（群摘要輪數、user 群暱稱、角色可不可以改它）；null 不動。
  static Future<GroupChat?> updateGroupChatSettings({
    required String groupId,
    int? summaryInterval,
    String? userNickname,
    bool? allowCharUserNick,
  }) async {
    final values = <String, Object?>{
      if (summaryInterval != null)
        'summary_interval': summaryInterval.clamp(0, 200),
      if (userNickname != null)
        'user_nickname': userNickname.replaceAll(RegExp(r'\s+'), ' ').trim(),
      if (allowCharUserNick != null)
        'allow_char_user_nick': allowCharUserNick ? 1 : 0,
    };
    if (values.isNotEmpty) {
      final db = await DatabaseHelper.database;
      await db.update(
        'group_chats',
        values,
        where: 'id = ?',
        whereArgs: <Object?>[groupId],
      );
    }
    return getGroupChat(groupId);
  }

  /// 僅更新群聊名稱（供角色 `<group_rename>` 或快速改名使用）。
  static Future<GroupChat?> renameGroupChat({
    required String groupId,
    required String newName,
  }) async {
    final cleaned = newName.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (cleaned.isEmpty) return getGroupChat(groupId);
    final db = await DatabaseHelper.database;
    await db.update(
      'group_chats',
      <String, Object?>{
        'name': cleaned,
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: <Object?>[groupId],
    );
    return getGroupChat(groupId);
  }

  /// 更新單一成員在此群內的專屬群暱稱（不影響 1v1 角色名與備注）。
  static Future<GroupChat?> updateMemberGroupNickname({
    required String groupId,
    required String characterId,
    required String groupNickname,
  }) async {
    final cleaned = groupNickname.replaceAll(RegExp(r'\s+'), ' ').trim();
    final db = await DatabaseHelper.database;
    await db.update(
      'group_chat_members',
      <String, Object?>{'group_nickname': cleaned},
      where: 'group_id = ? AND character_id = ?',
      whereArgs: <Object?>[groupId, characterId],
    );
    await db.update(
      'group_chats',
      <String, Object?>{'updated_at': DateTime.now().toIso8601String()},
      where: 'id = ?',
      whereArgs: <Object?>[groupId],
    );
    return getGroupChat(groupId);
  }

  /// 將群改名／改群暱稱事件寫入指定窗口（若未在窗口內改名，則寫入該群最近一個活躍窗口），
  /// 確保群內所有角色都能在時間線中得知改名內容而不破壞既有 Prompt Cache。
  static Future<GroupMessage?> appendGroupRoomEvent({
    required String groupId,
    String? conversationId,
    String actorCharacterId = '',
    String actorName = '',
    required String eventKind,
    required String text,
    String operationId = '',
    String eventPayload = '',
  }) async {
    var targetConvId = (conversationId ?? '').trim();
    if (targetConvId.isEmpty) {
      final convs = await getGroupConversations(groupId);
      if (convs.isEmpty) return null;
      targetConvId = convs.first.id;
    }
    final eventMsg = GroupMessage(
      conversationId: targetConvId,
      groupId: groupId,
      speakerCharacterId: actorCharacterId,
      speakerName: actorName,
      eventKind: eventKind,
      text: text.trim(),
      operationId: operationId,
      eventPayload: eventPayload,
      isUser: actorCharacterId.trim().isEmpty,
      createdAt: DateTime.now(),
    );
    final id = await insertGroupMessage(eventMsg);
    return eventMsg.copyWith(id: id);
  }

  static Future<void> deleteGroupChat(String groupId) async {
    final db = await DatabaseHelper.database;
    await db.transaction((txn) async {
      await txn.delete(
        'group_messages',
        where: 'group_id = ?',
        whereArgs: <Object?>[groupId],
      );
      await txn.delete(
        'group_memories',
        where: 'group_id = ?',
        whereArgs: <Object?>[groupId],
      );
      await txn.delete(
        'group_window_summaries',
        where: 'group_id = ?',
        whereArgs: <Object?>[groupId],
      );
      await txn.delete(
        'group_conversations',
        where: 'group_id = ?',
        whereArgs: <Object?>[groupId],
      );
      await txn.delete(
        'group_chat_members',
        where: 'group_id = ?',
        whereArgs: <Object?>[groupId],
      );
      await txn.delete(
        'group_member_departures',
        where: 'group_id = ?',
        whereArgs: <Object?>[groupId],
      );
      // 群世界書借 RP 世界書的表存放，擁有者是群的假角色 ID。
      for (final table in const <String>[
        'rp_worldbook_entries',
        'rp_worldbook_sync_state',
        'rp_worldbook_review_items',
      ]) {
        await txn.delete(
          table,
          where: 'character_id = ?',
          whereArgs: <Object?>[GroupChat.worldbookOwnerIdFor(groupId)],
        );
      }
      await txn.delete(
        'group_chats',
        where: 'id = ?',
        whereArgs: <Object?>[groupId],
      );
    });
  }

  /// 成員在群裡用過的名字（本名與歷次群暱稱）：取自他發言當下記下的
  /// speaker_name。比對「關於誰」時，改名前寫的記憶也對得上人。
  static Future<Map<String, Set<String>>> getMemberNameHistory({
    String? groupId,
  }) async {
    final db = await DatabaseHelper.database;
    final rows = await db.rawQuery(
      'SELECT DISTINCT speaker_character_id, speaker_name FROM group_messages '
      "WHERE speaker_character_id != '' AND trim(speaker_name) != ''"
      '${groupId == null ? '' : ' AND group_id = ?'}',
      <Object?>[?groupId],
    );
    final byId = <String, Set<String>>{};
    for (final row in rows) {
      byId
          .putIfAbsent(row['speaker_character_id'].toString(), () => <String>{})
          .add(row['speaker_name'].toString().trim());
    }
    return byId;
  }

  /// 每個群「已退出」的成員 ID。判斷誰跟誰同群過、注入時標退出都看這裡。
  static Future<Map<String, Set<String>>> getGroupDepartures() async {
    final db = await DatabaseHelper.database;
    final rows = await db.query('group_member_departures');
    final byGroup = <String, Set<String>>{};
    for (final row in rows) {
      byGroup
          .putIfAbsent(row['group_id'].toString(), () => <String>{})
          .add(row['character_id'].toString());
    }
    return byGroup;
  }

  /// 這個角色有沒有待過任何群（現在在、或已退出都算）。
  /// 單聊的「隔離群消息」只對這種角色有意義。
  static Future<bool> hasBeenInAnyGroup(String characterId) async {
    final db = await DatabaseHelper.database;
    for (final table in const <String>[
      'group_chat_members',
      'group_member_departures',
    ]) {
      final rows = await db.query(
        table,
        columns: const <String>['group_id'],
        where: 'character_id = ?',
        whereArgs: <Object?>[characterId],
        limit: 1,
      );
      if (rows.isNotEmpty) return true;
    }
    return false;
  }

  static Future<void> createGroupConversation(GroupConversation conv) async {
    final db = await DatabaseHelper.database;
    await db.insert('group_conversations', conv.toMap());
    await db.update(
      'group_chats',
      <String, Object?>{'updated_at': conv.updatedAt.toIso8601String()},
      where: 'id = ?',
      whereArgs: <Object?>[conv.groupId],
    );
  }

  static Future<List<GroupConversation>> getGroupConversations(
    String groupId,
  ) async {
    final db = await DatabaseHelper.database;
    final rows = await db.query(
      'group_conversations',
      where: 'group_id = ?',
      whereArgs: <Object?>[groupId],
      orderBy: 'is_starred DESC, updated_at DESC, created_at DESC',
    );
    return rows.map(GroupConversation.fromMap).toList(growable: false);
  }

  /// 標題或任一則訊息含關鍵字的群聊窗口，排序同 [getGroupConversations]。
  static Future<List<GroupConversation>> searchGroupConversations(
    String groupId,
    String query,
  ) async {
    final db = await DatabaseHelper.database;
    final pattern = DatabaseHelper._likeContains(query);
    final rows = await db.query(
      'group_conversations',
      where: '''
        group_id = ? AND (
          title LIKE ? ESCAPE '\\'
          OR EXISTS (
            SELECT 1 FROM group_messages
            WHERE group_messages.conversation_id = group_conversations.id
              AND group_messages.text LIKE ? ESCAPE '\\'
          )
        )
      ''',
      whereArgs: <Object?>[groupId, pattern, pattern],
      orderBy: 'is_starred DESC, updated_at DESC, created_at DESC',
    );
    return rows.map(GroupConversation.fromMap).toList(growable: false);
  }

  /// 歷史抽屜預覽：這個群每個窗口最後一則訊息，一次查完。
  /// 這個群裡有說過話（任何訊息，含純圖片與群事件）的窗口。
  static Future<Set<String>> getGroupConversationIdsWithMessages(
    String groupId,
  ) async {
    final db = await DatabaseHelper.database;
    final rows = await db.rawQuery(
      'SELECT DISTINCT conversation_id FROM group_messages WHERE group_id = ?',
      <Object?>[groupId],
    );
    return <String>{for (final row in rows) row['conversation_id'].toString()};
  }

  static Future<Map<String, GroupMessage>> getLastGroupMessages(
    String groupId,
  ) async {
    final db = await DatabaseHelper.database;
    final rows = await db.rawQuery(
      '''
      SELECT * FROM group_messages
      WHERE id IN (
        SELECT MAX(id) FROM group_messages
        WHERE group_id = ? AND trim(text) != ''
        GROUP BY conversation_id
      )
      ''',
      <Object?>[groupId],
    );
    return <String, GroupMessage>{
      for (final row in rows)
        row['conversation_id'].toString(): GroupMessage.fromMap(row),
    };
  }

  /// 星標不動 updated_at，免得只是加星就把窗口排到「今天」。
  static Future<void> setGroupConversationStarred(
    String conversationId,
    bool starred,
  ) async {
    final db = await DatabaseHelper.database;
    await db.update(
      'group_conversations',
      <String, Object?>{'is_starred': starred ? 1 : 0},
      where: 'id = ?',
      whereArgs: <Object?>[conversationId],
    );
  }

  static Future<GroupConversation?> getGroupConversation(
    String conversationId,
  ) async {
    final db = await DatabaseHelper.database;
    final rows = await db.query(
      'group_conversations',
      where: 'id = ?',
      whereArgs: <Object?>[conversationId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return GroupConversation.fromMap(rows.first);
  }

  /// 「從這裡接續」的錨點：錨點以前的訊息不再進上下文。
  static Future<void> setGroupConversationAnchor(
    String conversationId,
    int anchorMessageId,
  ) async {
    final db = await DatabaseHelper.database;
    await db.update(
      'group_conversations',
      <String, Object?>{'anchor_message_id': anchorMessageId},
      where: 'id = ?',
      whereArgs: <Object?>[conversationId],
    );
  }

  /// 就地設定（或清除）空窗口的接續來源，避免反覆開新窗造成跳轉循環。
  static Future<void> setGroupConversationContinuedFrom(
    String conversationId,
    String continuedFrom, {
    String? worldbookOwnerId,
  }) async {
    final db = await DatabaseHelper.database;
    final values = <String, Object?>{
      'continued_from': continuedFrom.trim(),
      'updated_at': DateTime.now().toIso8601String(),
    };
    if (worldbookOwnerId != null) {
      values['worldbook_owner_id'] = worldbookOwnerId.trim();
    }
    await db.update(
      'group_conversations',
      values,
      where: 'id = ?',
      whereArgs: <Object?>[conversationId],
    );
  }

  static Future<void> updateGroupConversationTitle(
    String conversationId,
    String title,
  ) async {
    final db = await DatabaseHelper.database;
    await db.update(
      'group_conversations',
      <String, Object?>{
        'title': title.trim(),
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: <Object?>[conversationId],
    );
  }

  static Future<void> deleteGroupConversation(String conversationId) async {
    final db = await DatabaseHelper.database;
    await db.transaction((txn) async {
      await txn.delete(
        'group_messages',
        where: 'conversation_id = ?',
        whereArgs: <Object?>[conversationId],
      );
      await txn.delete(
        'group_window_summaries',
        where: 'conversation_id = ?',
        whereArgs: <Object?>[conversationId],
      );
      await txn.delete(
        'group_conversations',
        where: 'id = ?',
        whereArgs: <Object?>[conversationId],
      );
    });
    try {
      await ChatComposerDraftStore.save(
        ChatComposerDraftScope.groupConversation,
        conversationId,
        '',
      );
    } catch (error, stackTrace) {
      // The database deletion already committed; optional UI draft cleanup
      // must not turn it into a reported delete failure.
      developer.log(
        'Failed to clear deleted group conversation draft',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  static Future<int> insertGroupMessage(GroupMessage message) async {
    final db = await DatabaseHelper.database;
    final nowIso = DateTime.now().toIso8601String();
    final messageId = await db.transaction((txn) async {
      final id = await txn.insert('group_messages', message.toMap());
      await txn.update(
        'group_conversations',
        <String, Object?>{'updated_at': nowIso},
        where: 'id = ?',
        whereArgs: <Object?>[message.conversationId],
      );
      await txn.update(
        'group_chats',
        <String, Object?>{'updated_at': nowIso},
        where: 'id = ?',
        whereArgs: <Object?>[message.groupId],
      );
      return id;
    });
    if (message.isUser) await _markLocalSyncChange();
    return messageId;
  }

  /// 圖片描述生成後寫回；之後歷史輪次與看不到圖的成員都讀這份。
  static Future<void> updateGroupMessageImageDescriptions(
    int messageId,
    List<String> descriptions,
  ) async {
    final db = await DatabaseHelper.database;
    await db.update(
      'group_messages',
      <String, Object?>{'image_descriptions_json': jsonEncode(descriptions)},
      where: 'id = ?',
      whereArgs: <Object?>[messageId],
    );
  }

  /// 撤回／恢復一顆氣泡時改原訊息正文，事件改成已恢復。
  static Future<void> updateGroupMessage(
    int messageId, {
    String? text,
    String? eventKind,
    String? eventPayload,
  }) async {
    final values = <String, Object?>{
      'text': ?text,
      'event_kind': ?eventKind,
      'event_payload': ?eventPayload,
    };
    if (values.isEmpty) return;
    final db = await DatabaseHelper.database;
    await db.update(
      'group_messages',
      values,
      where: 'id = ?',
      whereArgs: <Object?>[messageId],
    );
  }

  static Future<List<GroupMessage>> getGroupMessages(
    String conversationId,
  ) async {
    final db = await DatabaseHelper.database;
    final rows = await db.query(
      'group_messages',
      where: 'conversation_id = ?',
      whereArgs: <Object?>[conversationId],
      orderBy: 'id ASC',
    );
    return rows.map(GroupMessage.fromMap).toList(growable: false);
  }

  static Future<GroupMessage?> getGroupMessageByOperationId(
    String operationId,
  ) async {
    final db = await DatabaseHelper.database;
    final rows = await db.query(
      'group_messages',
      where: 'operation_id = ?',
      whereArgs: <Object?>[operationId],
      limit: 1,
    );
    return rows.isEmpty ? null : GroupMessage.fromMap(rows.first);
  }

  static Future<int> getGroupMessageCount(String conversationId) async {
    final db = await DatabaseHelper.database;
    final rows = await db.rawQuery(
      'SELECT COUNT(*) AS cnt FROM group_messages WHERE conversation_id = ?',
      <Object?>[conversationId],
    );
    return (rows.first['cnt'] as num?)?.toInt() ?? 0;
  }

  static Future<void> deleteGroupMessage(int messageId) async {
    final db = await DatabaseHelper.database;
    await db.delete(
      'group_messages',
      where: 'id = ?',
      whereArgs: <Object?>[messageId],
    );
  }

  static Future<Map<String, String>> getLatestGroupPreviews() async {
    final db = await DatabaseHelper.database;
    final rows = await db.rawQuery('''
      SELECT m.group_id, m.speaker_name, m.is_user, m.event_kind, m.text
      FROM group_messages m
      INNER JOIN (
        SELECT group_id, MAX(id) AS max_id
        FROM group_messages
        GROUP BY group_id
      ) latest ON m.group_id = latest.group_id AND m.id = latest.max_id
    ''');
    final result = <String, String>{};
    for (final row in rows) {
      final gid = row['group_id']?.toString() ?? '';
      final text = (row['text']?.toString() ?? '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (gid.isEmpty || text.isEmpty) continue;
      final eventKind = (row['event_kind']?.toString() ?? '').trim();
      if (eventKind.isNotEmpty) {
        result[gid] = text;
        continue;
      }
      final isUser = (row['is_user'] as num?)?.toInt() == 1;
      final speaker = row['speaker_name']?.toString().trim() ?? '';
      result[gid] = isUser || speaker.isEmpty ? text : '$speaker：$text';
    }
    return result;
  }

  /// 更新單一成員在群聊內對「1v1 單聊記憶」的調用權限（隔離／默契／全開）。
  static Future<GroupChat?> updateMemberSoloMemoryMode({
    required String groupId,
    required String characterId,
    required SoloMemoryAccessMode mode,
  }) async {
    final db = await DatabaseHelper.database;
    await db.update(
      'group_chat_members',
      <String, Object?>{'solo_memory_mode': mode.storageValue},
      where: 'group_id = ? AND character_id = ?',
      whereArgs: <Object?>[groupId, characterId],
    );
    await db.update(
      'group_chats',
      <String, Object?>{'updated_at': DateTime.now().toIso8601String()},
      where: 'id = ?',
      whereArgs: <Object?>[groupId],
    );
    return getGroupChat(groupId);
  }

  /// 寫入一條群聊共享記憶（內建去重，避免同輪多位角色重複寫入相同內容）。
  /// 寫入群記憶。同一件事已經有人記過就不另存，把這次的人併進「誰記得」、
  /// 「關於誰」取聯集。判斷「同一件事」故意從嚴：錯併會讓角色以為自己記得
  /// 別人的事，比多存一條嚴重。
  static Future<GroupMemory?> insertGroupMemory(GroupMemory memory) async {
    final cleaned = memory.content.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (cleaned.isEmpty) return null;
    final db = await DatabaseHelper.database;
    final existingRows = await db.query(
      'group_memories',
      where: 'group_id = ?',
      whereArgs: <Object?>[memory.groupId],
      orderBy: 'id DESC',
      limit: 25,
    );
    final normalizedNew = cleaned.toLowerCase();
    for (final row in existingRows) {
      final prev = (row['content']?.toString() ?? '').trim().toLowerCase();
      if (prev == normalizedNew ||
          (prev.length >= 12 &&
              normalizedNew.length >= 12 &&
              (prev.contains(normalizedNew) || normalizedNew.contains(prev)))) {
        final existing = GroupMemory.fromMap(row);
        final merged = existing.copyWith(
          aboutIds: <String>{...existing.aboutIds, ...memory.aboutIds}.toList(),
          rememberedBy: <String>{
            ...existing.rememberedBy,
            ...memory.rememberedBy,
            if (memory.actorCharacterId.trim().isNotEmpty)
              memory.actorCharacterId.trim(),
          }.toList(),
        );
        if (merged.rememberedBy.length != existing.rememberedBy.length ||
            merged.aboutIds.length != existing.aboutIds.length) {
          await updateGroupMemory(merged);
        }
        return merged;
      }
    }
    final sanitized = memory.copyWith(
      content: cleaned,
      rememberedBy: <String>{
        ...memory.rememberedBy,
        if (memory.actorCharacterId.trim().isNotEmpty)
          memory.actorCharacterId.trim(),
      }.toList(),
    );
    final id = await db.insert('group_memories', sanitized.toMap());
    return sanitized.copyWith(id: id);
  }

  /// 記憶卡直接改：內容、關於誰、誰記得。
  static Future<void> updateGroupMemory(GroupMemory memory) async {
    final id = memory.id;
    if (id == null) return;
    final db = await DatabaseHelper.database;
    await db.update(
      'group_memories',
      <String, Object?>{
        'content': memory.content.replaceAll(RegExp(r'\s+'), ' ').trim(),
        'about_ids': encodeGroupIdList(memory.aboutIds),
        'remembered_by': encodeGroupIdList(memory.rememberedBy),
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
  }

  /// [characterId] 記得的群記憶（跨所有群，含已退出的群），新的在前。
  static Future<List<GroupMemory>> getGroupMemoriesRememberedBy(
    String characterId,
  ) async {
    final id = characterId.trim();
    if (id.isEmpty) return const <GroupMemory>[];
    final db = await DatabaseHelper.database;
    final rows = await db.query(
      'group_memories',
      where: "remembered_by LIKE ? ESCAPE '\\'",
      whereArgs: <Object?>[DatabaseHelper._likeContains(',$id,')],
      orderBy: 'updated_at DESC, id DESC',
    );
    return rows.map(GroupMemory.fromMap).toList(growable: false);
  }

  static Future<List<GroupMemory>> getGroupMemories(
    String groupId, {
    int limit = 60,
  }) async {
    final db = await DatabaseHelper.database;
    final rows = await db.query(
      'group_memories',
      where: 'group_id = ?',
      whereArgs: <Object?>[groupId],
      orderBy: 'importance DESC, id DESC',
      limit: limit,
    );
    return rows.map(GroupMemory.fromMap).toList(growable: false);
  }

  static Future<void> deleteGroupMemory(int memoryId) async {
    final db = await DatabaseHelper.database;
    await db.delete(
      'group_memories',
      where: 'id = ?',
      whereArgs: <Object?>[memoryId],
    );
  }

  static Future<int> insertGroupWindowSummary(
    GroupWindowSummary summary,
  ) async {
    final db = await DatabaseHelper.database;
    return db.insert('group_window_summaries', summary.toMap());
  }

  /// 群摘要面板直接改正文；空字串就刪掉那段。
  static Future<void> updateGroupWindowSummaryContent(
    int id,
    String content,
  ) async {
    final db = await DatabaseHelper.database;
    if (content.trim().isEmpty) {
      await db.delete(
        'group_window_summaries',
        where: 'id = ?',
        whereArgs: <Object?>[id],
      );
      return;
    }
    await db.update(
      'group_window_summaries',
      <String, Object?>{'content': content.trim()},
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
  }

  /// 這個窗口的摘要，按蓋住的訊息先後排。
  static Future<List<GroupWindowSummary>> getGroupWindowSummaries(
    String conversationId,
  ) async {
    final db = await DatabaseHelper.database;
    final rows = await db.query(
      'group_window_summaries',
      where: 'conversation_id = ?',
      whereArgs: <Object?>[conversationId],
      orderBy: 'from_message_id ASC, id ASC',
    );
    return rows.map(GroupWindowSummary.fromMap).toList(growable: false);
  }

  /// 群裡所有窗口的摘要（群聊卡用），新寫的在前。
  static Future<List<GroupWindowSummary>> getGroupWindowSummariesForGroup(
    String groupId,
  ) async {
    final db = await DatabaseHelper.database;
    final rows = await db.query(
      'group_window_summaries',
      where: 'group_id = ?',
      whereArgs: <Object?>[groupId],
      orderBy: 'id DESC',
    );
    return rows.map(GroupWindowSummary.fromMap).toList(growable: false);
  }
}
