import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/utils/mp3_duration.dart';

void main() {
  test('reads the length from the first frame header', () {
    final bytes = File('assets/audio/ringtone_classic.mp3').readAsBytesSync();
    final duration = mp3Duration(bytes, fileSize: bytes.length)!;
    expect(duration.inMilliseconds, closeTo(3030, 120));
  });

  test('returns null when it is not an mp3', () {
    expect(mp3Duration(Uint8List(64), fileSize: 64), isNull);
  });
}
