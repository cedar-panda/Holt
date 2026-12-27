import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:project_yanci/services/body_sense_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('holt/health');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
  });

  test(
    'HealthKit change invalidates the cached snapshot immediately',
    () async {
      var heartRate = 70.0;
      var snapshotCalls = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'requestAuthorization':
            return true;
          case 'snapshot':
            snapshotCalls++;
            return <String, Object?>{
              'takenAt': DateTime.now().millisecondsSinceEpoch,
              'heartRate': heartRate,
              'heartRateAt': DateTime.now().millisecondsSinceEpoch,
            };
        }
        return null;
      });

      await BodySenseService.setEnabled(
        true,
        items: const <String>[BodySenseService.itemHeart],
      );
      expect((await BodySenseService.snapshot())!.heartRate, 70);
      expect((await BodySenseService.snapshot())!.heartRate, 70);
      expect(snapshotCalls, 1);

      heartRate = 88;
      final response = Completer<ByteData?>();
      await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('healthDataChanged', <String, String>{
            'item': 'heart',
          }),
        ),
        response.complete,
      );
      await response.future;

      expect((await BodySenseService.snapshot())!.heartRate, 88);
      expect(snapshotCalls, 2);
    },
  );
}
