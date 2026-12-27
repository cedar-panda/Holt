# Third-Party Notices

Holt includes third-party Dart/Flutter packages, Android Maven artifacts,
native libraries, speech models and fonts. Those components remain under their
original licenses; Holt's GNU AGPL-3.0 license does not replace or relicense
them.

The last generated dependency inventory snapshot is stored in:

- `third_party/dependencies/DART_FLUTTER_COMPONENTS.md`
- `third_party/dependencies/ANDROID_MAVEN_COMPONENTS.md`
- `third_party/dependencies/native_components.json`
- `third_party/dependencies/dependency_manifest.json`

Corresponding license texts are stored under `third_party/licenses/`. The
inventory includes versions, source references and SHA-256 hashes. It may be
older than the current source tree. Run
`ruby third_party/scripts/verify_inventory.rb` after the final Android release
build to verify that the dependency snapshot is current and that excluded
native libraries are absent from the APK.

## QR generation

- `qr` 4.0.0 renders the one-time local-device sync QR code.
- License: BSD 3-Clause.
- Text: `third_party/licenses/dart/qr-4.0.0/LICENSE`.

## QR scanning

- `mobile_scanner` 7.5.0 provides the on-device camera preview and QR decoder
  used by local-device relay sync.
- License: BSD 3-Clause.
- Text: `third_party/licenses/dart/mobile_scanner-7.5.0/LICENSE`.

## Android Maven dependencies and bundled notices

The current Android release SDK dependency report contains 167 Maven
components. The exact-version POM declarations and inherited parent POM
sources are recorded in `third_party/dependencies/android_maven_sources.json`;
the generated inventory and hashes are in `android_maven.json`. License texts
are available in `third_party/licenses/android/` and in Holt's open-source
license page. `Maven-COMPONENTS.txt` lists the resolved coordinates and
`Maven-EMBEDDED-NOTICES.txt` preserves the supplied third-party notices,
including Google SDK notice resources, with identical text consolidated.

- Google ML Kit (`com.google.mlkit` and the Play Services ML Kit barcode
  integration) — [ML Kit Terms of Service](https://developers.google.com/ml-kit/terms).
- Other Google Play Services client components and the ODML image library —
  [Android SDK License Agreement](https://developer.android.com/studio/terms).
  These Google components retain their own terms; Holt's AGPL license covers
  Holt's source files.
- CameraX includes libyuv under BSD-3-Clause. AndroidX DataStore repackages
  protobuf-lite under BSD-3-Clause. Relevant texts are bundled in
  `libyuv-BSD-3-Clause.txt` and `protobuf-26.1-LICENSE.txt`.
- Checker Framework 2.5.3 publishes MIT and GPL-2.0 with the Classpath Exception
  terms; its upstream license explains the coverage of the annotations.
  Animal Sniffer 1.17 declares MIT and includes its copyright in its POM.
  Exact texts are bundled alongside the common Apache-2.0 license.

ML Kit is used by the optional Android QR relay scanner. Its processing and
SDK diagnostic traffic are described in `PRIVACY.md`.

## Native components

- llama.cpp / ggml and llamadart-native: MIT
- LiteRT-LM: Apache License 2.0
- flutter_soloud / SoLoud and bundled audio codecs: their included MIT, zlib,
  public-domain and Xiph/BSD-style terms
- SQLite: public domain upstream; Dart bindings under MIT

## Embedded web view

- `flutter_inappwebview` and its federated platform packages: Apache License
  2.0, Copyright 2023 Lorenzo Pichilli and contributors. The shared Apache-2.0
  license text is stored at `third_party/licenses/android/Apache-2.0.txt`; the
  package attribution is indexed at
  `third_party/licenses/flutter_inappwebview/NOTICE.txt`.

Qualcomm QNN libraries from the flutter_gemma download bundle are deliberately
excluded from Holt Android release APKs because authoritative redistribution
terms were not present. qdrant-edge is also excluded because its binary bundle
did not include a complete Rust transitive-license manifest.

## Speech recognition model

### Chinese streaming Zipformer (14M)

- Files: `assets/asr_zh/encoder-epoch-99-avg-1.int8.onnx`,
  `decoder-epoch-99-avg-1.onnx`, `joiner-epoch-99-avg-1.int8.onnx`,
  and `tokens.txt`
- Upstream: `https://huggingface.co/csukuangfj/sherpa-onnx-streaming-zipformer-zh-14M-2023-02-23`
- License: Apache License 2.0
- Text: `third_party/licenses/asr_zh/Apache-2.0.txt`
- The three ONNX files' SHA-256 values match the upstream model files:
  - encoder: `1c556ea57cec304e55ec4b72e52c1cc098bb01476ed7d90f3de939fe126487b1`
  - decoder: `5ee0f03a2768ff1d5c83ef3a493243c7935d316cd41280037b14783a3467cc78`
  - joiner: `a7cf9d82757bdcf786059454495a9ca95e4bd7347f72473fc08d794475c36169`

## Fonts

### Lora

- File: `assets/fonts/Lora-Regular.ttf`
- License: SIL Open Font License 1.1
- Text: `third_party/licenses/lora/OFL.txt`
- Copyright 2011 The Lora Project Authors

### LXGW WenKai TC / 霞鶩文楷 TC

- File: `assets/fonts/LXGWWenKaiTC-Regular.ttf`
- License: SIL Open Font License 1.1
- Text: `third_party/licenses/lxgw-wenkai-tc/OFL.txt`
- Copyright 2022-2026 The LXGW WenKai Project Authors
- Font metadata also credits Copyright 2020 The Klee Project Authors

### Cormorant Garamond

- File: `assets/fonts/CormorantGaramond-Regular.ttf`
- License: SIL Open Font License 1.1
- Text: `third_party/licenses/cormorant-garamond/OFL.txt`
- Copyright 2015 the Cormorant Project Authors
- Upstream license: `https://github.com/google/fonts/blob/main/ofl/cormorantgaramond/OFL.txt`

### Dancing Script

- File: `lib/widgets/splash_glyphs.dart` (digit and symbol outlines only)
- License: SIL Open Font License 1.1
- Text: `third_party/licenses/dancing-script/OFL.txt`
- Copyright 2016 The Dancing Script Project Authors
- Upstream: `https://github.com/googlefonts/DancingScript`

### Material Icons

- File: `MaterialIcons-Regular.otf` (bundled by the Flutter toolchain via
  `uses-material-design: true`)
- License: Apache License 2.0
- Text: `third_party/licenses/asr_zh/Apache-2.0.txt` (same license text)
- Copyright Google LLC
- Upstream: `https://github.com/google/material-design-icons`

Upstream source and license URLs for the previously inventoried fonts are
recorded in the generated snapshot. This notice is an index; the stored license
texts are controlling.
