import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum CustomFontFailure {
  missingFile,
  unsupportedFormat,
  emptyFile,
  tooLarge,
  invalidFont,
  loadFailed,
}

class CustomFontException implements Exception {
  final CustomFontFailure failure;

  const CustomFontException(this.failure);
}

class CustomFontInfo {
  final String family;
  final String displayName;
  final String filePath;

  const CustomFontInfo({
    required this.family,
    required this.displayName,
    required this.filePath,
  });
}

/// 自訂字體庫：可以導入好幾個字體，「我的-設置」與手帳共用同一個庫。
///
/// - 全域字體：沿用原本的單一槽（`custom_font_*` key），記的是目前 App 用的那個。
/// - 字體庫：每個字體一組 key，名字含 `path`——可攜備份只打包名字含 `path`
///   的偏好檔案路徑，這樣字體檔會跟著備份走、還原時自動改寫成新裝置的路徑。
/// - 手帳用哪個字體另外記（見 MoodCalendarService），不影響全域。
class CustomFontService {
  static const int maxFileBytes = 50 * 1024 * 1024;
  static const String _keyFamily = 'custom_font_family';
  static const String _keyDisplayName = 'custom_font_display_name';
  static const String _keyFilePath = 'custom_font_file_path';
  static const String _keyActive = 'custom_font_active';
  static const String _libraryPathPrefix = 'custom_font_library_path:';
  static const String _libraryNamePrefix = 'custom_font_library_name:';
  static final Set<String> _loadedFamilies = <String>{};

  /// 字體庫裡的全部字體，依導入先後排列。
  /// 舊版只有單一槽的字體，第一次讀時自動收進庫裡。
  static Future<List<CustomFontInfo>> listFonts() async {
    final preferences = await SharedPreferences.getInstance();
    final legacy = await getSavedFont();
    if (legacy != null &&
        !preferences.containsKey('$_libraryPathPrefix${legacy.family}')) {
      await _addToLibrary(preferences, legacy);
    }
    final fonts = <CustomFontInfo>[];
    for (final key in preferences.getKeys()) {
      if (!key.startsWith(_libraryPathPrefix)) continue;
      final family = key.substring(_libraryPathPrefix.length);
      final path = preferences.getString(key)?.trim() ?? '';
      if (family.isEmpty || path.isEmpty) continue;
      fonts.add(
        CustomFontInfo(
          family: family,
          displayName:
              preferences.getString('$_libraryNamePrefix$family') ?? family,
          filePath: path,
        ),
      );
    }
    // family 內含導入時間戳，字串排序即導入順序。
    fonts.sort((a, b) => a.family.compareTo(b.family));
    return fonts;
  }

  /// 確保庫裡某個字體已載入可用（手帳顯示前呼叫）。找不到或壞掉回傳 false。
  static Future<bool> ensureLoaded(String family) async {
    if (_loadedFamilies.contains(family)) return true;
    for (final font in await listFonts()) {
      if (font.family != family) continue;
      try {
        await _validateAndLoad(font.filePath, font.family);
        return true;
      } on CustomFontException {
        return false;
      }
    }
    return false;
  }

  /// 從庫裡移除並刪檔。若它正是全域字體，全域槽一併清掉（呼叫端負責換回內建字體）。
  static Future<void> deleteFont(CustomFontInfo info) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove('$_libraryPathPrefix${info.family}');
    await preferences.remove('$_libraryNamePrefix${info.family}');
    final global = await getSavedFont();
    if (global?.family == info.family) await _clearInvalidSavedFont();
    final support = await getApplicationSupportDirectory();
    await _deleteOwnedFile(
      info.filePath,
      Directory(p.join(support.path, 'fonts')),
    );
  }

  static Future<void> _addToLibrary(
    SharedPreferences preferences,
    CustomFontInfo info,
  ) async {
    await preferences.setString(
      '$_libraryPathPrefix${info.family}',
      info.filePath,
    );
    await preferences.setString(
      '$_libraryNamePrefix${info.family}',
      info.displayName,
    );
  }

  static Future<CustomFontInfo?> getSavedFont() async {
    final preferences = await SharedPreferences.getInstance();
    final family = preferences.getString(_keyFamily)?.trim() ?? '';
    final displayName = preferences.getString(_keyDisplayName)?.trim() ?? '';
    final filePath = preferences.getString(_keyFilePath)?.trim() ?? '';
    if (family.isEmpty || displayName.isEmpty || filePath.isEmpty) return null;
    return CustomFontInfo(
      family: family,
      displayName: displayName,
      filePath: filePath,
    );
  }

  static Future<bool> isActive() async {
    final preferences = await SharedPreferences.getInstance();
    return preferences.getBool(_keyActive) ?? false;
  }

  /// App 啟動時恢復目前啟用的自訂字體。缺檔或損壞就停用並回退內置字體。
  static Future<CustomFontInfo?> restoreActiveFont() async {
    if (!await isActive()) return null;
    final info = await getSavedFont();
    if (info == null) {
      await deactivate();
      return null;
    }
    try {
      await _validateAndLoad(info.filePath, info.family);
      return info;
    } catch (_) {
      await _clearInvalidSavedFont();
      return null;
    }
  }

  static Future<CustomFontInfo> importFont({
    required String sourcePath,
    required String originalName,
  }) async {
    final extension = p.extension(originalName).toLowerCase();
    if (extension != '.ttf' && extension != '.otf') {
      throw const CustomFontException(CustomFontFailure.unsupportedFormat);
    }

    final source = File(sourcePath);
    if (!await source.exists()) {
      throw const CustomFontException(CustomFontFailure.missingFile);
    }
    await _validateFile(source);

    final support = await getApplicationSupportDirectory();
    final fontDirectory = Directory(p.join(support.path, 'fonts'));
    await fontDirectory.create(recursive: true);

    final stamp = DateTime.now().microsecondsSinceEpoch;
    final family = 'HoltCustomFont$stamp';
    final target = File(
      p.join(fontDirectory.path, 'custom_font_$stamp$extension'),
    );

    try {
      await source.copy(target.path);
      await _loadFont(target.path, family);
      final info = CustomFontInfo(
        family: family,
        displayName: displayNameFromFilename(originalName),
        filePath: target.path,
      );
      // 只收進字體庫；要不要套用到全域或手帳由呼叫端決定。
      await _addToLibrary(await SharedPreferences.getInstance(), info);
      return info;
    } on CustomFontException {
      await _deleteIfPresent(target);
      rethrow;
    } catch (_) {
      await _deleteIfPresent(target);
      throw const CustomFontException(CustomFontFailure.loadFailed);
    }
  }

  static Future<void> activate(CustomFontInfo info) async {
    await _validateAndLoad(info.filePath, info.family);
    await _save(info, active: true);
  }

  static Future<void> deactivate() async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool(_keyActive, false);
  }

  static Future<void> _validateAndLoad(String filePath, String family) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw const CustomFontException(CustomFontFailure.missingFile);
    }
    await _validateFile(file);
    await _loadFont(filePath, family);
  }

  static Future<void> _validateFile(File file) async {
    final length = await file.length();
    if (length == 0) {
      throw const CustomFontException(CustomFontFailure.emptyFile);
    }
    if (length > maxFileBytes) {
      throw const CustomFontException(CustomFontFailure.tooLarge);
    }

    final handle = await file.open();
    try {
      final header = await handle.read(4);
      if (!hasSupportedHeader(header)) {
        throw const CustomFontException(CustomFontFailure.invalidFont);
      }
    } finally {
      await handle.close();
    }
  }

  static Future<void> _loadFont(String filePath, String family) async {
    if (_loadedFamilies.contains(family)) return;
    try {
      final loader = FontLoader(family);
      loader.addFont(File(filePath).readAsBytes().then(ByteData.sublistView));
      await loader.load();
      _loadedFamilies.add(family);
    } catch (_) {
      throw const CustomFontException(CustomFontFailure.loadFailed);
    }
  }

  static Future<void> _save(CustomFontInfo info, {required bool active}) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(_keyFamily, info.family);
    await preferences.setString(_keyDisplayName, info.displayName);
    await preferences.setString(_keyFilePath, info.filePath);
    await preferences.setBool(_keyActive, active);
  }

  static Future<void> _clearInvalidSavedFont() async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(_keyFamily);
    await preferences.remove(_keyDisplayName);
    await preferences.remove(_keyFilePath);
    await preferences.setBool(_keyActive, false);
  }

  /// 只刪 App 自己字體資料夾裡的檔案，不碰任何外部路徑。
  static Future<void> _deleteOwnedFile(
    String path,
    Directory fontDirectory,
  ) async {
    if (path.isEmpty) return;
    final normalizedRoot = p.normalize(fontDirectory.absolute.path);
    final normalizedPath = p.normalize(File(path).absolute.path);
    if (!p.isWithin(normalizedRoot, normalizedPath)) return;
    await _deleteIfPresent(File(normalizedPath));
  }

  static Future<void> _deleteIfPresent(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {
      // 字體檔清理失敗不影響使用；記錄已移除，殘檔只佔空間。
    }
  }

  /// TrueType / OpenType 的四位元組 magic number。
  static bool hasSupportedHeader(Uint8List bytes) {
    if (bytes.length < 4) return false;
    final signature = String.fromCharCodes(bytes.take(4));
    final trueTypeNumeric =
        bytes[0] == 0x00 &&
        bytes[1] == 0x01 &&
        bytes[2] == 0x00 &&
        bytes[3] == 0x00;
    return trueTypeNumeric ||
        signature == 'OTTO' ||
        signature == 'true' ||
        signature == 'typ1';
  }

  static String displayNameFromFilename(String filename) {
    final raw = p.basenameWithoutExtension(filename).trim();
    final fallback = raw.isEmpty ? 'Custom Font' : raw;
    return String.fromCharCodes(fallback.runes.take(60));
  }
}
