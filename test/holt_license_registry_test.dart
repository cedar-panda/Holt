import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_yanci/services/holt_license_registry.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'bundled licenses and notices cover the ASR model and Cormorant',
    () async {
      final asr = await rootBundle.loadString(
        'third_party/licenses/asr_zh/Apache-2.0.txt',
      );
      final font = await rootBundle.loadString(
        'third_party/licenses/cormorant-garamond/OFL.txt',
      );
      final notices = await rootBundle.loadString('THIRD_PARTY_NOTICES.md');

      expect(asr, contains('Apache License'));
      expect(asr, contains('Version 2.0'));
      expect(font, contains('the Cormorant Project Authors'));
      expect(font, contains('SIL OPEN FONT LICENSE Version 1.1'));
      expect(notices, contains('Chinese streaming Zipformer (14M)'));
      expect(notices, contains('### Cormorant Garamond'));
    },
  );

  test(
    'Android Maven license inventory and QR privacy disclosures are bundled',
    () async {
      final inventory = await rootBundle.loadString(
        'third_party/licenses/android/Maven-COMPONENTS.txt',
      );
      final notices = await rootBundle.loadString('THIRD_PARTY_NOTICES.md');
      final privacy = await rootBundle.loadString('PRIVACY.md');
      final embedded = await rootBundle.loadString(
        'third_party/licenses/android/Maven-EMBEDDED-NOTICES.txt',
      );

      expect(inventory, contains('com.google.mlkit:barcode-scanning:17.3.0'));
      expect(inventory, contains('ML Kit Terms of Service'));
      expect(inventory, contains('Android Software Development Kit License'));
      expect(embedded, contains('third_party_licenses'));
      expect(notices, contains('Maven-EMBEDDED-NOTICES.txt'));
      expect(privacy, contains('ML Kit'));
      expect(privacy, contains('usage and diagnostic information'));
      for (final locale in ['zh-TW', 'zh-CN']) {
        expect(
          await rootBundle.loadString('PRIVACY.$locale.md'),
          contains('ML Kit'),
        );
      }
    },
  );

  test('pubspec is bundled so the license page can show the version', () async {
    expect(
      await rootBundle.loadString('pubspec.yaml'),
      matches(RegExp(r'^version:\s*\d+\.\d+\.\d+', multiLine: true)),
    );
  });

  test('open-source license page registers both assets', () async {
    HoltLicenseRegistry.register();
    final matching = await LicenseRegistry.licenses
        .where(
          (entry) =>
              entry.packages.contains('Cormorant Garamond') ||
              entry.packages.contains('Chinese ASR Zipformer 14M model'),
        )
        .take(2)
        .toList();

    expect(matching, hasLength(2));
  });
}
