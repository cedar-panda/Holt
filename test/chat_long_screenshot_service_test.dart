import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:project_yanci/services/chat_long_screenshot_service.dart';

void main() {
  test('long screenshot stitch keeps chunk order and respects height cap', () {
    final first = img.Image(width: 4, height: 2, numChannels: 4);
    final second = img.Image(width: 4, height: 2, numChannels: 4);
    img.fill(first, color: img.ColorRgba8(255, 0, 0, 255));
    img.fill(second, color: img.ColorRgba8(0, 0, 255, 255));

    final result = stitchLongScreenshotChunksForTesting(<String, Object>{
      'chunks': <Uint8List>[
        Uint8List.fromList(img.encodePng(first)),
        Uint8List.fromList(img.encodePng(second)),
      ],
      'widths': <int>[4, 4],
      'heights': <int>[2, 2],
      'maxHeight': 2,
    });

    expect(result['width'], 2);
    expect(result['height'], 2);
    expect(result['downscaled'], isTrue);
    final stitched = img.decodePng(result['bytes']! as Uint8List)!;
    expect(stitched.getPixel(0, 0).r, 255);
    expect(stitched.getPixel(0, 0).b, 0);
    expect(stitched.getPixel(0, 1).r, 0);
    expect(stitched.getPixel(0, 1).b, 255);
  });

  test('selected range under the height cap keeps native pixels', () {
    final source = img.Image(width: 6, height: 4, numChannels: 4);
    img.fill(source, color: img.ColorRgba8(32, 64, 128, 255));

    final result = stitchLongScreenshotChunksForTesting(<String, Object>{
      'chunks': <Uint8List>[Uint8List.fromList(img.encodePng(source))],
      'widths': <int>[6],
      'heights': <int>[4],
      'maxHeight': 20,
    });

    expect(result['width'], 6);
    expect(result['height'], 4);
    expect(result['downscaled'], isFalse);
    final stitched = img.decodePng(result['bytes']! as Uint8List)!;
    expect(stitched.getPixel(5, 3).r, 32);
    expect(stitched.getPixel(5, 3).g, 64);
    expect(stitched.getPixel(5, 3).b, 128);
  });

  test('transparent chunks are composed over one continuous gradient', () {
    final source = img.Image(width: 2, height: 4, numChannels: 4);
    img.fill(source, color: img.ColorRgba8(0, 0, 0, 0));

    final result = stitchLongScreenshotChunksForTesting(<String, Object>{
      'chunks': <Uint8List>[Uint8List.fromList(img.encodePng(source))],
      'widths': <int>[2],
      'heights': <int>[4],
      'maxHeight': 20,
      'backgroundGradient': <int>[0xFFFF0000, 0xFF0000FF],
    });

    final stitched = img.decodePng(result['bytes']! as Uint8List)!;
    expect(stitched.getPixel(0, 0).r, 255);
    expect(stitched.getPixel(0, 0).b, 0);
    expect(stitched.getPixel(0, 3).r, 0);
    expect(stitched.getPixel(0, 3).b, 255);
  });

  test('small selections supersample while long captures stay bounded', () {
    expect(
      resolveLongScreenshotPixelRatioForTesting(
        devicePixelRatio: 2.625,
        selectionCount: 1,
      ),
      3.5,
    );
    expect(
      resolveLongScreenshotPixelRatioForTesting(
        devicePixelRatio: 2.625,
        selectionCount: 4,
      ),
      3.5,
    );
    expect(
      resolveLongScreenshotPixelRatioForTesting(
        devicePixelRatio: 2.625,
        selectionCount: 5,
      ),
      2.625,
    );
    expect(
      resolveLongScreenshotPixelRatioForTesting(
        devicePixelRatio: 1,
        selectionCount: 5,
      ),
      2,
    );
    expect(
      resolveLongScreenshotPixelRatioForTesting(
        devicePixelRatio: 3,
        selectionCount: 1,
        requestedPixelRatio: 2,
      ),
      2,
    );
  });

  test('very tall iOS captures are split below the raster limit', () {
    final heights = splitLongScreenshotTileHeightsForTesting(
      logicalWidth: 430,
      logicalHeight: 9500,
      pixelRatio: 3,
      maxRasterDimension: 8192,
    );

    expect(heights.length, 4);
    expect(heights.reduce((a, b) => a + b), closeTo(9500, 0.001));
    expect(heights.every((height) => height * 3 <= 8192), isTrue);
  });

  test('ordinary captures remain a single raster tile', () {
    expect(
      splitLongScreenshotTileHeightsForTesting(
        logicalWidth: 430,
        logicalHeight: 1200,
        pixelRatio: 3,
      ),
      <double>[1200],
    );
  });

  test(
    'gentle pastel gradient dithers smoothly instead of flat horizontal bands',
    () {
      final source = img.Image(width: 32, height: 120, numChannels: 4);
      img.fill(source, color: img.ColorRgba8(0, 0, 0, 0));

      // Only 2 RGB levels difference across 120px height: without dithering every
      // horizontal row would have 1 single uniform RGB value across all 32 columns.
      final result = stitchLongScreenshotChunksForTesting(<String, Object>{
        'chunks': <Uint8List>[Uint8List.fromList(img.encodePng(source))],
        'widths': <int>[32],
        'heights': <int>[120],
        'maxHeight': 200,
        'backgroundGradient': <int>[0xFFFAF3F5, 0xFFF8F1F3],
      });

      final stitched = img.decodePng(result['bytes']! as Uint8List)!;
      // Midpoint row (fractional channel value ~249.0 / 242.5) must mix adjacent
      // quantization levels across X instead of forming a flat solid band.
      final midRowReds = <num>{
        for (var x = 0; x < 32; x++) stitched.getPixel(x, 30).r,
      };
      expect(midRowReds.length, greaterThan(1));
    },
  );
}
