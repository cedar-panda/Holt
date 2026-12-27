import 'dart:io';

import 'package:flutter/material.dart';

import '../services/sticker_service.dart';
import '../theme/app_theme.dart';
import 'sticker_preview_quality.dart';

/// 訊息裡 `[sticker:N]` 的圖。聊天氣泡與收藏頁共用。
class StickerImage extends StatelessWidget {
  final int stickerId;
  final String? characterId;
  const StickerImage({super.key, required this.stickerId, this.characterId});

  @override
  Widget build(BuildContext context) {
    const displaySize = 112.0;
    final cacheDimension = StickerPreviewQuality.cacheDimension(
      context,
      logicalSize: displaySize,
      previousMinimum: 128,
    );
    return FutureBuilder<List<StickerInfo>>(
      future: _findSticker(),
      builder: (ctx, snap) {
        if (!snap.hasData) return const SizedBox(width: 80, height: 80);
        final match = snap.data!;
        if (match.isEmpty) {
          return Text(
            '[sticker:$stickerId]',
            style: TextStyle(
              fontSize: 11,
              color: YanciTheme.textSecondary.withValues(alpha: 0.4),
            ),
          );
        }
        final path = match.first.filePath;
        final isGif = path.toLowerCase().endsWith('.gif');
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: File(path).existsSync()
                ? Image.file(
                    File(path),
                    width: displaySize,
                    height: displaySize,
                    cacheWidth: isGif ? null : cacheDimension,
                    cacheHeight: isGif ? null : cacheDimension,
                    fit: BoxFit.cover,
                    filterQuality: FilterQuality.medium,
                  )
                : Container(
                    width: displaySize,
                    height: displaySize,
                    color: YanciTheme.glassInputBg,
                    child: const Icon(Icons.broken_image),
                  ),
          ),
        );
      },
    );
  }

  Future<List<StickerInfo>> _findSticker() async {
    final sticker = await StickerService.getStickerById(stickerId);
    return sticker == null ? const [] : <StickerInfo>[sticker];
  }
}
