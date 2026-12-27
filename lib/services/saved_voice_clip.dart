import 'dart:io';

import '../memory/database.dart';
import '../models/message_extras.dart';
import '../utils/mp3_duration.dart';
import '../widgets/voice_strip_bubble.dart';
import 'tts_service.dart';

/// 聲音庫裡的一段收藏。資料庫只存前 20 字當名稱，全文回原訊息找。
class SavedVoiceClip {
  const SavedVoiceClip({
    required this.id,
    required this.path,
    required this.name,
    required this.text,
    required this.fileSize,
    required this.createdAt,
    required this.duration,
  });

  static const int _headBytes = 64 * 1024;

  static final RegExp _messageKey = RegExp(r'^(msg|group)_(\d+)');
  static final RegExp _stripPart = RegExp(r'_v(\d+)_(-?\d+)$');

  final int id;
  final String path;
  final String name;

  /// 轉文字；原訊息找不到時只有名稱那幾個字。
  final String text;
  final int fileSize;
  final String createdAt;

  /// null＝檔案不在，或讀不出長度。
  final Duration? duration;

  /// 使用者自己取過名字（預設名就是台詞開頭，不必再顯示一次）。
  bool get renamed => !_flat(text).startsWith(_flat(_stem(name)));

  static String _stem(String name) =>
      name.endsWith('…') ? name.substring(0, name.length - 1) : name;

  static String _flat(String value) =>
      VoiceStripParser.visibleSpokenText(value).replaceAll(RegExp(r'\s+'), '');

  static Future<SavedVoiceClip> fromRow(Map<String, dynamic> row) async {
    final name = row['name'] as String? ?? '';
    final path = row['file_path'] as String? ?? '';
    var fileSize = row['file_size'] as int? ?? 0;
    final storedMs = row['duration_ms'] as int? ?? 0;
    var duration = storedMs > 0 ? Duration(milliseconds: storedMs) : null;
    final file = File(path);
    if (duration == null && await file.exists()) {
      fileSize = await file.length();
      final reader = await file.open();
      try {
        duration = mp3Duration(
          await reader.read(_headBytes),
          fileSize: fileSize,
        );
      } finally {
        await reader.close();
      }
    }
    return SavedVoiceClip(
      id: row['id'] as int,
      path: path,
      name: name,
      text: await transcript(row, name) ?? name,
      fileSize: fileSize,
      createdAt: row['created_at'] as String? ?? '',
      duration: duration,
    );
  }

  static Future<String?> transcript(
    Map<String, dynamic> row,
    String name,
  ) async {
    final key = row['message_id'] as String? ?? '';
    final match = _messageKey.firstMatch(key);
    final db = await DatabaseHelper.database;
    if (match == null) {
      // 通話錄下來的沒有訊息 id：在同一個窗口找開頭一樣的那句。
      final stem = _stem(name).trim();
      final conversationId = row['source_conversation_id'] as String? ?? '';
      if (stem.isEmpty || conversationId.isEmpty) return null;
      final rows = await db.query(
        'messages',
        columns: const <String>['text'],
        where: 'conversation_id = ? AND is_user = 0 AND instr(text, ?) > 0',
        whereArgs: <Object?>[conversationId, stem],
        orderBy: 'id DESC',
        limit: 1,
      );
      return rows.isEmpty ? null : _readable('${rows.first['text']}');
    }
    final rows = await db.query(
      match.group(1) == 'group' ? 'group_messages' : 'messages',
      columns: const <String>['text'],
      where: 'id = ?',
      whereArgs: <Object?>[int.parse(match.group(2)!)],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final raw = '${rows.first['text']}';
    final part = _stripPart.firstMatch(key);
    if (part == null) return _readable(raw);
    final spoken = <String>[
      for (final segment in VoiceStripParser.splitSegments(raw))
        if (segment.isVoice) segment.text,
    ];
    final hash = int.parse(part.group(2)!);
    final index = int.parse(part.group(1)!);
    final exact = spoken.where((text) => text.hashCode == hash).firstOrNull;
    final found = exact ?? (index < spoken.length ? spoken[index] : null);
    return found == null ? null : VoiceStripParser.visibleSpokenText(found);
  }

  static String? _readable(String raw) {
    final text = TtsService.spokenCaption(MessageStamp.strip(raw));
    return text.isEmpty ? null : text;
  }
}
