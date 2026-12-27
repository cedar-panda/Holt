part of 'database.dart';

class _SavedMessageStore {
  static Future<int> saveMessage({
    required String messageId,
    required String content,
    String characterId = 'default',
    String? conversationId,
  }) async {
    try {
      final db = await DatabaseHelper.database;
      final inserted = await db.insert('saved_messages', {
        'message_id': messageId,
        'content': content,
        'character_id': characterId,
        'conversation_id': conversationId,
        'created_at': DateTime.now().toIso8601String(),
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
      if (inserted > 0) return inserted;
      final existing = await db.query(
        'saved_messages',
        columns: ['id'],
        where: 'message_id = ?',
        whereArgs: [messageId],
        limit: 1,
      );
      return existing.isEmpty ? -1 : existing.first['id'] as int;
    } catch (e) {
      // 嘗試建表後重試
      try {
        final db = await DatabaseHelper.database;
        await DatabaseHelper._createSavedMessagesTable(db);
        await DatabaseHelper._createSavedMessageUniqueIndex(db);
        final inserted = await db.insert('saved_messages', {
          'message_id': messageId,
          'content': content,
          'character_id': characterId,
          'conversation_id': conversationId,
          'created_at': DateTime.now().toIso8601String(),
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        if (inserted > 0) return inserted;
        final existing = await db.query(
          'saved_messages',
          columns: ['id'],
          where: 'message_id = ?',
          whereArgs: [messageId],
          limit: 1,
        );
        return existing.isEmpty ? -1 : existing.first['id'] as int;
      } catch (_) {
        return -1;
      }
    }
  }

  static Future<void> unsaveMessage(String messageId) async {
    final db = await DatabaseHelper.database;
    await db.delete(
      'saved_messages',
      where: 'message_id = ?',
      whereArgs: [messageId],
    );
  }

  static Future<bool> isMessageSaved(String messageId) async {
    try {
      final db = await DatabaseHelper.database;
      final rows = await db.query(
        'saved_messages',
        where: 'message_id = ?',
        whereArgs: [messageId],
        limit: 1,
      );
      return rows.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  static Future<List<Map<String, dynamic>>> getSavedMessages({
    String characterId = 'default',
    int limit = 50,
  }) async {
    final db = await DatabaseHelper.database;
    return await db.query(
      'saved_messages',
      where: 'character_id = ?',
      whereArgs: [characterId],
      orderBy: 'created_at DESC',
      limit: limit,
    );
  }

  static Future<List<Map<String, dynamic>>> searchSavedMessages(
    String query, {
    String characterId = 'default',
  }) async {
    final db = await DatabaseHelper.database;
    return await db.query(
      'saved_messages',
      where:
          "character_id = ? AND "
          "(content LIKE ? ESCAPE '\\' OR created_at LIKE ? ESCAPE '\\')",
      whereArgs: [
        characterId,
        DatabaseHelper._likeContains(query),
        _createdAtPattern(query) ?? DatabaseHelper._likeContains(query),
      ],
      orderBy: 'created_at DESC',
    );
  }

  static final RegExp _slashDate = RegExp(
    r'^(?:(\d{4})[/.-])?(\d{1,2})[/.-](\d{1,2})$',
  );

  /// 「7/3」「2026/7/3」這種寫法換成存檔的日期格式（2026-07-03…）再比，
  /// 不然 7/3 跟 ISO 時間永遠對不上。不像日期就回 null，照原字串比。
  static String? _createdAtPattern(String query) {
    final match = _slashDate.firstMatch(query.trim());
    if (match == null) return null;
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    final md =
        '${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}';
    final year = match.group(1);
    return year == null ? '%-${md}T%' : '$year-$md%';
  }

  static Future<void> deleteSavedMessage(int id) async {
    final db = await DatabaseHelper.database;
    await db.delete('saved_messages', where: 'id = ?', whereArgs: [id]);
  }
}
