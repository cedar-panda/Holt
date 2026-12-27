import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/memory/database.dart';
import 'package:project_yanci/services/backup_service.dart';
import 'package:project_yanci/services/local_device_sync_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('pairing codes are fresh, valid and human-readable', () {
    final first = LocalDeviceSyncService.createPairingCode();
    final second = LocalDeviceSyncService.createPairingCode();
    expect(first, isNot(second));
    expect(first.split('-').map((part) => part.length), [5, 5, 5, 5]);
    expect(LocalDeviceSyncService.isValidCode(first), isTrue);
    expect(LocalDeviceSyncService.isValidCode(first.toLowerCase()), isTrue);
    expect(LocalDeviceSyncService.normalizeCode(first).length, 20);
    expect(LocalDeviceSyncService.isValidCode('1234'), isFalse);
  });

  test('only literal private IPv4 targets are accepted', () {
    for (final address in [
      '192.168.1.10',
      '10.0.0.2',
      '172.20.0.3',
      '169.254.1.1',
    ]) {
      expect(LocalDeviceSyncService.isPrivateIpv4(address), isTrue);
      expect(LocalDeviceSyncService.parseTarget('$address:43567').port, 43567);
    }
    for (final target in [
      'localhost:8080',
      '127.0.0.1:8080',
      '8.8.8.8:8080',
      '192.168.1.4:0',
      '192.168.1.4:65536',
      '192.168.1.4/path:8000',
      '192.168.1.4:8000@elsewhere',
    ]) {
      expect(
        () => LocalDeviceSyncService.parseTarget(target),
        throwsFormatException,
        reason: target,
      );
    }
  });

  test(
    'QR links round-trip multiple private targets and reject public hosts',
    () {
      final code = LocalDeviceSyncService.createPairingCode();
      final link = LocalDeviceSyncService.buildSyncLink(
        addresses: const ['192.168.1.2', '10.0.0.2'],
        port: 43210,
        code: code,
      );
      final parsed = LocalDeviceSyncService.parseSyncUri(Uri.parse(link));
      expect(parsed.targets, ['192.168.1.2:43210', '10.0.0.2:43210']);
      expect(parsed.code, code);
      expect(
        () => LocalDeviceSyncService.parseSyncUri(
          Uri.parse('holt://sync?h=8.8.8.8&p=43210&c=$code&v=1'),
        ),
        throwsFormatException,
      );
    },
  );

  test(
    'sync generation travels but local seen marker stays on device',
    () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(syncGenerationPreferenceKey, 7);
      await prefs.setString(syncLastWriterPreferenceKey, 'Phone');
      await prefs.setInt(syncLocalGenerationSeenPreferenceKey, 6);

      final exported = BackupService.exportablePreferencesForTesting(prefs);
      expect(exported[syncGenerationPreferenceKey], 7);
      expect(exported[syncLastWriterPreferenceKey], 'Phone');
      expect(exported, isNot(contains(syncLocalGenerationSeenPreferenceKey)));
    },
  );

  test(
    'prioritizeTargets puts same /24 and /16 Wi-Fi subnets before VPN/link-local IPs',
    () {
      final ordered = LocalDeviceSyncService.prioritizeTargets(
        const [
          '169.254.12.3:43210',
          '10.8.0.2:43210',
          '192.168.50.9:43210',
          '192.168.1.42:43210',
          '192.168.1.42:43210',
        ],
        const ['192.168.1.18'],
      );
      expect(ordered, [
        '192.168.1.42:43210',
        '192.168.50.9:43210',
        '10.8.0.2:43210',
        '169.254.12.3:43210',
      ]);
    },
  );

  test('matchingLocalSourceIp picks the closest physical LAN subnet', () {
    expect(
      LocalDeviceSyncService.matchingLocalSourceIp('192.168.1.42', const [
        '10.0.0.5',
        '192.168.1.18',
      ]),
      '192.168.1.18',
    );
    expect(
      LocalDeviceSyncService.matchingLocalSourceIp('192.168.50.9', const [
        '10.0.0.5',
        '192.168.1.18',
      ]),
      '192.168.1.18',
    );
    expect(
      LocalDeviceSyncService.matchingLocalSourceIp('169.254.1.2', const [
        '192.168.1.18',
      ]),
      isNull,
    );
  });

  test('applied and declined reports are signed differently', () {
    final nonce = 'a' * 64;
    String proof({required bool applied}) =>
        LocalDeviceSyncService.resultProof('CODE', nonce, applied: applied);
    expect(proof(applied: true), isNot(proof(applied: false)));
    expect(proof(applied: true), proof(applied: true));
  });

  test('the relay time is the moment the content was packed', () async {
    final packedAt = DateTime(2026, 12, 24, 20);
    await LocalDeviceSyncService.markSynchronized(at: packedAt);
    expect((await LocalDeviceSyncService.status()).lastAt, packedAt);

    final prefs = await SharedPreferences.getInstance();
    expect(
      BackupService.exportablePreferencesForTesting(prefs),
      isNot(contains(syncLastAtPreferenceKey)),
    );
  });
}
