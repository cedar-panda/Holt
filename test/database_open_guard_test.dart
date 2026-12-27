import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:project_yanci/memory/database.dart';

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('holt_open_guard_');
  });
  tearDown(() => root.delete(recursive: true));

  Future<bool> guardFor(int version) async {
    final header = Uint8List(100);
    ByteData.sublistView(header).setUint32(60, version);
    final file = File(p.join(root.path, 'v$version.db'));
    await file.writeAsBytes(header);
    return DatabaseHelper.mayHoldPlatformFtsForTesting(file.path);
  }

  test('only pre-v66 files are opened with the platform engine', () async {
    expect(await guardFor(0), isFalse);
    expect(await guardFor(1), isTrue);
    expect(await guardFor(65), isTrue);
    expect(await guardFor(66), isFalse);
    expect(await guardFor(DatabaseHelper.schemaVersionForTesting), isFalse);
  });

  test('missing and empty files are left alone', () async {
    final path = p.join(root.path, 'none.db');
    expect(await DatabaseHelper.mayHoldPlatformFtsForTesting(path), isFalse);
    await File(path).create();
    expect(await DatabaseHelper.mayHoldPlatformFtsForTesting(path), isFalse);
  });
}
