import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../memory/database.dart';
import 'settings/user_settings.dart';
import '../utils/app_directories.dart';

/// Repairs app-owned avatar paths after iOS assigns a new data-container UUID.
///
/// Avatar files live under Documents, but older rows stored the complete iOS
/// container path. App updates can preserve the files while making that path
/// stale. Only known Holt media folders are rebased, and a stored value is
/// changed only when the corresponding file exists in the current container.
class AvatarImagePathService {
  AvatarImagePathService._();

  static const Set<String> _managedFolders = <String>{
    'avatars',
    'stickers',
    'chat_images',
    'generated_images',
    'background_images',
    'voices',
    'HoltImportedMedia',
  };

  static Future<int> repairStoredPaths() async {
    final documents = await getAppDocumentsDirectory();
    final db = await DatabaseHelper.database;
    var repaired = await repairDatabasePaths(db, documents.path);

    final userAvatar = await UserSettings.getUserAvatarPath();
    final resolvedUserAvatar = resolveInDocuments(userAvatar, documents.path);
    if (resolvedUserAvatar != userAvatar) {
      await UserSettings.saveUserAvatarPath(resolvedUserAvatar);
      repaired++;
    }

    final legacyCharacterAvatar = await UserSettings.getAvatarPath();
    final resolvedCharacterAvatar = resolveInDocuments(
      legacyCharacterAvatar,
      documents.path,
    );
    if (resolvedCharacterAvatar != legacyCharacterAvatar) {
      await UserSettings.saveAvatarPath(resolvedCharacterAvatar);
      repaired++;
    }

    return repaired;
  }

  static Future<int> repairDatabasePaths(
    Database db,
    String documentsPath,
  ) async {
    final characterRows = await db.query(
      'characters',
      columns: const <String>['id', 'avatar_path'],
    );
    final personaRows = await db.query(
      'user_personas',
      columns: const <String>['id', 'avatar_path'],
    );
    // 表情包跟頭像一樣存完整路徑：iOS 換容器後圖還在、路徑卻指向舊容器，
    // 表情清單還在但圖全是空的（還原過的在 HoltImportedMedia 下，同一個問題）。
    final stickerRows = await db.query(
      'stickers',
      columns: const <String>['id', 'file_path'],
    );
    final updates = <({String table, String column, Object id, String path})>[];

    void collect(String table, String column, List<Map<String, Object?>> rows) {
      for (final row in rows) {
        final id = row['id'];
        final stored = row[column]?.toString() ?? '';
        final resolved = resolveInDocuments(stored, documentsPath);
        if (id != null && '$id'.isNotEmpty && resolved != stored) {
          updates.add((table: table, column: column, id: id, path: resolved));
        }
      }
    }

    collect('characters', 'avatar_path', characterRows);
    collect('user_personas', 'avatar_path', personaRows);
    collect('stickers', 'file_path', stickerRows);

    // 單聊與群聊已發送的圖片、生圖結果也存完整路徑：iOS 覆蓋更新換容器 UUID 後
    // 圖片本體還在 Documents/chat_images 與 generated_images 下，啟動時一併重定向。
    Future<List<Map<String, Object?>>> safeQuery(
      String table,
      List<String> columns, {
      String? where,
    }) async {
      try {
        return await db.query(table, columns: columns, where: where);
      } catch (_) {
        return const <Map<String, Object?>>[];
      }
    }

    String repairJsonPathList(String raw) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) return raw;
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is! List) return raw;
        var changed = false;
        final next = <Object?>[];
        for (final item in decoded) {
          if (item is String) {
            final resolved = resolveInDocuments(item, documentsPath);
            if (resolved != item) changed = true;
            next.add(resolved);
          } else {
            next.add(item);
          }
        }
        return changed ? jsonEncode(next) : raw;
      } catch (_) {
        return raw;
      }
    }

    final messageRows = await safeQuery(
      'messages',
      const <String>['id', 'image_path', 'image_paths_json'],
      where:
          "(image_path IS NOT NULL AND image_path != '') OR (image_paths_json IS NOT NULL AND image_paths_json != '' AND image_paths_json != '[]')",
    );
    for (final row in messageRows) {
      final id = row['id'];
      if (id == null || '$id'.isEmpty) continue;
      final storedPath = row['image_path']?.toString() ?? '';
      if (storedPath.isNotEmpty) {
        final resolved = resolveInDocuments(storedPath, documentsPath);
        if (resolved != storedPath) {
          updates.add((
            table: 'messages',
            column: 'image_path',
            id: id,
            path: resolved,
          ));
        }
      }
      final storedJson = row['image_paths_json']?.toString() ?? '';
      if (storedJson.isNotEmpty) {
        final resolvedJson = repairJsonPathList(storedJson);
        if (resolvedJson != storedJson) {
          updates.add((
            table: 'messages',
            column: 'image_paths_json',
            id: id,
            path: resolvedJson,
          ));
        }
      }
    }

    final groupMessageRows = await safeQuery(
      'group_messages',
      const <String>['id', 'image_paths_json'],
      where:
          "image_paths_json IS NOT NULL AND image_paths_json != '' AND image_paths_json != '[]'",
    );
    for (final row in groupMessageRows) {
      final id = row['id'];
      if (id == null || '$id'.isEmpty) continue;
      final storedJson = row['image_paths_json']?.toString() ?? '';
      final resolvedJson = repairJsonPathList(storedJson);
      if (resolvedJson != storedJson) {
        updates.add((
          table: 'group_messages',
          column: 'image_paths_json',
          id: id,
          path: resolvedJson,
        ));
      }
    }

    final shopItemRows = await safeQuery('shop_items', const <String>[
      'id',
      'image_path',
    ], where: "image_path IS NOT NULL AND image_path != ''");
    collect('shop_items', 'image_path', shopItemRows);

    // 收藏的語音同理；不修的話聲音庫點了沒反應，重播舊訊息時還會被當成
    // 過期記錄刪掉。
    final voiceRows = await safeQuery('saved_voices', const <String>[
      'id',
      'file_path',
    ]);
    collect('saved_voices', 'file_path', voiceRows);

    if (updates.isEmpty) return 0;

    await db.transaction((txn) async {
      final batch = txn.batch();
      for (final update in updates) {
        batch.update(
          update.table,
          <String, Object?>{update.column: update.path},
          where: 'id = ?',
          whereArgs: <Object?>[update.id],
        );
      }
      await batch.commit(noResult: true);
    });
    return updates.length;
  }

  /// Returns [stored] untouched when it is external, unsafe, or missing.
  static String resolveInDocuments(String stored, String documentsPath) {
    final original = stored.trim();
    if (original.isEmpty || File(original).existsSync()) return stored;

    final normalized = p.normalize(original);
    String relative;
    if (p.isAbsolute(normalized)) {
      final slashPath = normalized.replaceAll('\\', '/');
      const marker = '/Documents/';
      final markerIndex = slashPath.lastIndexOf(marker);
      if (markerIndex < 0) return stored;
      relative = slashPath.substring(markerIndex + marker.length);
    } else {
      relative = normalized;
    }

    final relativeSegments = p
        .split(p.normalize(relative))
        .where((segment) => segment.isNotEmpty && segment != '.')
        .toList(growable: false);
    if (relativeSegments.isEmpty ||
        relativeSegments.any((segment) => segment == '..') ||
        !_managedFolders.contains(relativeSegments.first)) {
      return stored;
    }

    final candidate = p.normalize(
      p.joinAll(<String>[documentsPath, ...relativeSegments]),
    );
    final documentsRoot = p.normalize(documentsPath);
    if (!p.isWithin(documentsRoot, candidate) ||
        !File(candidate).existsSync()) {
      return stored;
    }
    return candidate;
  }
}
