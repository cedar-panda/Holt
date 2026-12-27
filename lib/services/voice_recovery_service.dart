import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../memory/database.dart';
import '../utils/app_directories.dart';
import 'locale_strings.dart';
import 'saved_voice_clip.dart';
import 'tts_service.dart';

typedef _Source = ({
  String messageId,
  String characterId,
  String? conversationId,
  String? conversationTitle,
  String name,
});

/// 找回「檔案還在、登記被刪掉」的語音。iOS 換容器後舊路徑失效，重播舊訊息時
/// 登記被當成過期清掉，音檔卻留在 voices/。只新增 saved_voices，不改也不刪。
class VoiceRecoveryService {
  VoiceRecoveryService._();

  static final RegExp _voiceFile = RegExp(r'^voice_(\d+)\.mp3$');

  /// 語音條快取：訊息 id＋台詞的 md5。收藏時是原樣複製，內容會完全相同。
  static final RegExp _stripFile = RegExp(
    r'^((?:msg|group)_\d+.*)_[0-9a-f]{32}\.mp3$',
  );

  /// 剛寫好的檔可能還在等登記，先不碰。
  static const Duration _settle = Duration(minutes: 1);

  static Future<int>? _running;

  /// [fallbackCharacterId]：連時間都對不出是誰時放這裡。回傳找回幾段。
  static Future<int> recover({required String fallbackCharacterId}) =>
      _running ??= () async {
        try {
          final documents = await getAppDocumentsDirectory();
          return await recoverIn(
            await DatabaseHelper.database,
            documents.path,
            fallbackCharacterId: fallbackCharacterId,
          );
        } finally {
          _running = null;
        }
      }();

  @visibleForTesting
  static Future<int> recoverIn(
    Database db,
    String documentsPath, {
    required String fallbackCharacterId,
  }) async {
    final dir = Directory(p.join(documentsPath, 'voices'));
    if (!await dir.exists()) return 0;
    final rows = await db.query(
      'saved_voices',
      columns: const <String>['file_path', 'message_id'],
    );
    // 比檔名不比整條路徑：路徑還沒修好的登記也算登記過。
    final known = <String>{
      for (final row in rows) p.posix.basename('${row['file_path']}'),
    };
    final savedMessages = <String>{
      for (final row in rows) ?row['message_id'] as String?,
    };
    final newest = DateTime.now().subtract(_settle);
    final orphans = <({File file, DateTime savedAt})>[];
    await for (final entity in dir.list(followLinks: false)) {
      final name = p.basename(entity.path);
      final stamp = _voiceFile.firstMatch(name)?.group(1);
      if (entity is! File || stamp == null || known.contains(name)) continue;
      final savedAt = DateTime.fromMillisecondsSinceEpoch(int.parse(stamp));
      if (savedAt.isBefore(newest)) {
        orphans.add((file: entity, savedAt: savedAt));
      }
    }
    if (orphans.isEmpty) return 0;

    final strips = await _stripsBySize(documentsPath);
    final characters = <String>{
      for (final row in await db.query('characters', columns: const ['id']))
        '${row['id']}',
    };
    final found = <Map<String, Object?>>[];
    for (final orphan in orphans) {
      final size = await orphan.file.length();
      if (size == 0) continue;
      final key = await _matchingStrip(orphan.file, strips[size]);
      // 這一句後來又收藏過，聲音庫裡已經有了。
      if (key != null && !savedMessages.add(key)) continue;
      final source = key == null ? null : await _sourceOf(db, key);
      final owner =
          source?.characterId ?? await _speakerAround(db, orphan.savedAt);
      found.add(<String, Object?>{
        'file_path': orphan.file.path,
        'name': source?.name ?? _datedName(orphan.savedAt),
        'message_id': source?.messageId,
        'source_conversation_id': source?.conversationId,
        'source_conversation_title': source?.conversationTitle,
        'character_id': characters.contains(owner)
            ? owner
            : fallbackCharacterId,
        'file_size': size,
        'created_at': orphan.savedAt.toIso8601String(),
      });
    }
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (final row in found) {
        batch.insert('saved_voices', row);
      }
      await batch.commit(noResult: true);
    });
    return found.length;
  }

  static String _datedName(DateTime at) {
    String two(int value) => '$value'.padLeft(2, '0');
    final when =
        '${at.year}-${two(at.month)}-${two(at.day)} '
        '${two(at.hour)}:${two(at.minute)}';
    return L.pick(
      en: 'Recovered voice $when',
      zhTW: '找回的語音 $when',
      zhCN: '找回的语音 $when',
    );
  }

  static Future<Map<int, List<File>>> _stripsBySize(
    String documentsPath,
  ) async {
    final dir = Directory(p.join(documentsPath, 'voice_strip_cache'));
    final result = <int, List<File>>{};
    if (!await dir.exists()) return result;
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is File && _stripFile.hasMatch(p.basename(entity.path))) {
        (result[await entity.length()] ??= <File>[]).add(entity);
      }
    }
    return result;
  }

  static Future<String?> _matchingStrip(
    File voice,
    List<File>? candidates,
  ) async {
    if (candidates == null) return null;
    final bytes = await voice.readAsBytes();
    for (final candidate in candidates) {
      if (listEquals(bytes, await candidate.readAsBytes())) {
        return _stripFile.firstMatch(p.basename(candidate.path))!.group(1);
      }
    }
    return null;
  }

  static Future<_Source?> _sourceOf(Database db, String key) async {
    final group = key.startsWith('group_');
    final id = int.parse(key.split('_')[1]);
    final rows = await db.rawQuery(
      group
          ? 'SELECT m.speaker_character_id AS owner, m.conversation_id, c.title '
                'FROM group_messages m LEFT JOIN group_conversations c '
                'ON c.id = m.conversation_id WHERE m.id = ?'
          : 'SELECT m.character_id AS owner, m.conversation_id, c.title '
                'FROM messages m LEFT JOIN conversations c '
                'ON c.id = m.conversation_id WHERE m.id = ?',
      <Object?>[id],
    );
    if (rows.isEmpty) return null;
    final text = await SavedVoiceClip.transcript(<String, dynamic>{
      'message_id': key,
    }, '');
    if (text == null) return null;
    return (
      messageId: key,
      characterId: '${rows.first['owner']}',
      conversationId: rows.first['conversation_id'] as String?,
      conversationTitle: rows.first['title'] as String?,
      name: TtsService.voiceName(text),
    );
  }

  /// 對不上訊息時用時間猜：存檔前最後開口的是誰。
  static Future<String?> _speakerAround(Database db, DateTime at) async {
    final when = at.toIso8601String();
    final rows = await db.rawQuery(
      'SELECT owner FROM ('
      'SELECT character_id AS owner, created_at FROM messages '
      'WHERE is_user = 0 AND created_at <= ? '
      'UNION ALL '
      'SELECT speaker_character_id AS owner, created_at FROM group_messages '
      "WHERE is_user = 0 AND speaker_character_id != '' AND created_at <= ?"
      ') ORDER BY created_at DESC LIMIT 1',
      <Object?>[when, when],
    );
    return rows.isEmpty ? null : rows.first['owner'] as String?;
  }
}
