import 'package:flutter/material.dart';

import '../services/image_service.dart';
import '../services/locale_strings.dart';
import 'themed_notice.dart';

/// 選到超過上限的背景圖時提示並回傳 false；目前的背景保持不變。
Future<bool> checkBackgroundSize(BuildContext context, String path) async {
  if (!await ImageService.isBackgroundTooLarge(path)) return true;
  if (context.mounted) {
    const limit = ImageService.maxBackgroundMegabytes;
    showThemedPillNotice(
      context,
      L.pick(
        en: 'Backgrounds can be up to $limit MB. Pick a smaller image.',
        zhTW: '背景圖最大 $limit MB，換一張小一點的',
        zhCN: '背景图最大 $limit MB，换一张小一点的',
      ),
    );
  }
  return false;
}
