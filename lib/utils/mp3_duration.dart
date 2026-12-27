import 'dart:typed_data';

const List<int> _mpeg1Kbps = <int>[
  0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, //
];
const List<int> _mpeg2Kbps = <int>[
  0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, //
];

/// 從 MP3 開頭讀位元率，換算整段多長；讀不出來回傳 null。
/// 各家 TTS 給的都是固定位元率，不用整檔解碼。[head] 給檔案開頭幾 KB 就夠。
Duration? mp3Duration(Uint8List head, {required int fileSize}) {
  var at = 0;
  if (head.length > 10 &&
      head[0] == 0x49 &&
      head[1] == 0x44 &&
      head[2] == 0x33) {
    // ID3 標頭的長度每個位元組只用低 7 位。
    at =
        10 +
        ((head[6] & 0x7F) << 21) +
        ((head[7] & 0x7F) << 14) +
        ((head[8] & 0x7F) << 7) +
        (head[9] & 0x7F);
  }
  final audioStart = at;
  for (; at + 3 < head.length; at++) {
    if (head[at] != 0xFF || head[at + 1] & 0xE0 != 0xE0) continue;
    final version = (head[at + 1] >> 3) & 0x03;
    final layer = (head[at + 1] >> 1) & 0x03;
    final index = head[at + 2] >> 4;
    // 只認 Layer III；保留值代表撞到的是資料不是標頭。
    if (version == 1 || layer != 1 || index == 0 || index == 15) continue;
    final kbps = (version == 3 ? _mpeg1Kbps : _mpeg2Kbps)[index];
    final milliseconds = (fileSize - audioStart) * 8 ~/ kbps;
    return milliseconds > 0 ? Duration(milliseconds: milliseconds) : null;
  }
  return null;
}
