import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Adds non-Dart licenses to Flutter's standard LicensePage. Dart/Flutter
/// package licenses are registered automatically by the toolchain.
class HoltLicenseRegistry {
  HoltLicenseRegistry._();

  static bool _registered = false;

  static const _assets = <String, List<String>>{
    'LICENSE': ['Holt'],
    'third_party/licenses/lora/OFL.txt': ['Lora'],
    'third_party/licenses/lxgw-wenkai-tc/OFL.txt': ['LXGW WenKai TC'],
    'third_party/licenses/cormorant-garamond/OFL.txt': ['Cormorant Garamond'],
    'third_party/licenses/dancing-script/OFL.txt': ['Dancing Script'],
    'third_party/licenses/asr_zh/Apache-2.0.txt': [
      'Chinese ASR Zipformer 14M model',
      'Material Icons',
    ],
    'third_party/licenses/native/llamadart-native-b9829-LICENSE.txt': [
      'llamadart-native',
    ],
    'third_party/licenses/native/llama.cpp-b9829-LICENSE.txt': [
      'llama.cpp',
      'ggml',
    ],
    'third_party/licenses/native/LiteRT-LM-v0.12.0-LICENSE.txt': ['LiteRT-LM'],
    'third_party/licenses/native/flutter_soloud/flutter_soloud-4.0.12-LICENSE.txt':
        ['flutter_soloud'],
    'third_party/licenses/native/flutter_soloud/SoLoud-LICENSE.txt': ['SoLoud'],
    'third_party/licenses/native/flutter_soloud/Signalsmith-Linear-LICENSE.txt':
        ['Signalsmith Linear'],
    'third_party/licenses/native/flutter_soloud/Signalsmith-Stretch-LICENSE.txt':
        ['Signalsmith Stretch'],
    'third_party/licenses/native/flutter_soloud/PFFFT-FFTPACK-LICENSE.txt': [
      'PFFFT',
      'FFTPACK',
    ],
    'third_party/licenses/native/flutter_soloud/SoLoud-Wide-Open-License.txt': [
      'SoLoud FFT filter',
    ],
    'third_party/licenses/native/flutter_soloud/miniaudio-LICENSE.txt': [
      'miniaudio',
    ],
    'third_party/licenses/native/flutter_soloud/dr_flac-LICENSE.txt': [
      'dr_flac',
    ],
    'third_party/licenses/native/flutter_soloud/dr_mp3-LICENSE.txt': ['dr_mp3'],
    'third_party/licenses/native/flutter_soloud/dr_wav-LICENSE.txt': ['dr_wav'],
    'third_party/licenses/native/flutter_soloud/stb_vorbis-LICENSE.txt': [
      'stb_vorbis',
    ],
    'third_party/licenses/native/flutter_soloud/FLAC-COPYING.Xiph.txt': [
      'FLAC',
    ],
    'third_party/licenses/native/flutter_soloud/Ogg-COPYING.txt': ['Ogg'],
    'third_party/licenses/native/flutter_soloud/Opus-COPYING.txt': ['Opus'],
    'third_party/licenses/native/flutter_soloud/Vorbis-COPYING.txt': ['Vorbis'],
    'third_party/licenses/android/Apache-2.0.txt': [
      'Android Maven components (Apache-2.0)',
    ],
    'third_party/licenses/android/MIT.txt': ['Android Maven components (MIT)'],
    'third_party/licenses/android/Maven-COMPONENTS.txt': [
      'Android Maven component inventory',
    ],
    'third_party/licenses/android/Maven-EMBEDDED-NOTICES.txt': [
      'Android Maven bundled notices',
    ],
    'third_party/licenses/android/libyuv-BSD-3-Clause.txt': ['libyuv'],
    'third_party/licenses/android/protobuf-26.1-LICENSE.txt': ['protobuf'],
    'third_party/licenses/android/Checker-Framework-2.5.3-LICENSE.txt': [
      'Checker Framework annotations',
    ],
    'third_party/licenses/android/Animal-Sniffer-1.17-LICENSE.txt': [
      'Animal Sniffer annotations',
    ],
  };

  static void register() {
    if (_registered) return;
    _registered = true;
    LicenseRegistry.addLicense(() async* {
      for (final entry in _assets.entries) {
        if (Platform.isIOS &&
            (entry.key.startsWith('third_party/licenses/android/') ||
                entry.key.startsWith('third_party/licenses/native/llama') ||
                entry.key.startsWith('third_party/licenses/native/llamadart') ||
                entry.key.startsWith(
                  'third_party/licenses/native/LiteRT-LM',
                ))) {
          continue;
        }
        try {
          final text = await rootBundle.loadString(entry.key);
          yield LicenseEntryWithLineBreaks(entry.value, text);
        } catch (error) {
          debugPrint('Unable to load bundled license ${entry.key}: $error');
        }
      }
    });
  }
}
