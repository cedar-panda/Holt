import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/screens/local_device_sync_screen.dart';
import 'package:project_yanci/services/local_device_sync_service.dart';
import 'package:project_yanci/widgets/qr_code_painter.dart';

void main() {
  testWidgets('offers send and receive, with manual address and code fields', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: LocalDeviceSyncScreen()));
    expect(find.byIcon(Icons.qr_code_2_rounded), findsOneWidget);
    expect(find.byIcon(Icons.download_rounded), findsOneWidget);

    await tester.tap(find.byIcon(Icons.download_rounded));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNWidgets(2));
    expect(find.text('192.168.1.2:12345'), findsOneWidget);
    expect(find.byKey(const ValueKey('sync-scan-qr')), findsOneWidget);
    expect(find.text('Scan QR code'), findsOneWidget);
    expect(find.text('Review incoming data'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('mobile manifests declare QR camera access', () async {
    final androidManifest = await File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsString();
    final iosInfo = await File('ios/Runner/Info.plist').readAsString();

    expect(androidManifest, contains('android.permission.CAMERA'));
    expect(iosInfo, contains('NSCameraUsageDescription'));
    expect(iosInfo, contains('Holt 接力 QR 碼'));
  });

  testWidgets('reflows on a narrow phone with larger text', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.4)),
          child: const LocalDeviceSyncScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.byIcon(Icons.download_rounded));
    await tester.tap(find.byIcon(Icons.download_rounded));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('deep link stops at review and never downloads automatically', (
    tester,
  ) async {
    final code = LocalDeviceSyncService.createPairingCode();
    final link = Uri.parse(
      LocalDeviceSyncService.buildSyncLink(
        addresses: const ['192.168.1.2'],
        port: 43210,
        code: code,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(home: LocalDeviceSyncScreen(initialLink: link)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Review incoming data'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('renders HoltQrCode without throwing', (tester) async {
    final code = LocalDeviceSyncService.createPairingCode();
    final link = LocalDeviceSyncService.buildSyncLink(
      addresses: const ['192.168.1.2'],
      port: 43210,
      code: code,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(child: HoltQrCode(data: link)),
        ),
      ),
    );
    expect(find.byType(HoltQrCode), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
