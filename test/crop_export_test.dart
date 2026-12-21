import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:wei_modern_player/crop_export.dart';

Uint8List frame(int w, int h, {required double barShare, bool dark = false}) {
  final bytes = Uint8List(w * h * 4);
  final bar = (w * barShare).round();
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final o = (y * w + x) * 4;
      final inBar = x < bar || x >= w - bar;
      final v = inBar ? 0 : (dark ? 12 : 90 + (x + y) % 120);
      bytes[o] = v;
      bytes[o + 1] = v;
      bytes[o + 2] = v;
      bytes[o + 3] = 255;
    }
  }
  return bytes;
}

void main() {
  group('black bar detection (VideoKeeper thresholds)', () {
    test('measures pillarbox bars', () {
      final measured =
          detectBordersFromRgba(384, 216, frame(384, 216, barShare: 0.35));
      expect(measured, isNotNull);
      expect(measured!.left, closeTo(0.35, 0.01));
      expect(measured.right, closeTo(0.35, 0.01));
    });

    test('full-width content has no bars', () {
      expect(detectBordersFromRgba(384, 216, frame(384, 216, barShare: 0)),
          isNull);
    });

    test('almost-black scene is rejected', () {
      expect(
          detectBordersFromRgba(
              384, 216, frame(384, 216, barShare: 0.35, dark: true)),
          isNull);
    });

    test('consistent measurements auto-select', () {
      final decision = decideCrop(
        [for (var i = 0; i < 13; i++) (left: 0.35, right: 0.35)],
        durationSec: 60,
        width: 1280,
        height: 720,
      );
      expect(decision.kind, CropKind.auto);
      expect(decision.selected, isTrue);
    });

    test('inconsistent measurements need review, not pre-selected', () {
      final decision = decideCrop(
        [
          for (var i = 0; i < 13; i++)
            (left: i.isEven ? 0.2 : 0.4, right: i.isEven ? 0.4 : 0.2),
        ],
        durationSec: 60,
        width: 1280,
        height: 720,
      );
      expect(decision.kind, CropKind.review);
      expect(decision.selected, isFalse);
    });

    test('few measurements mean no stable bars', () {
      final decision = decideCrop(
        [(left: 0.35, right: 0.35)],
        durationSec: 60,
        width: 1280,
        height: 720,
      );
      expect(decision.kind, CropKind.none);
    });

    test('portrait canvas is left alone', () {
      final decision = decideCrop(
        [for (var i = 0; i < 13; i++) (left: 0.35, right: 0.35)],
        durationSec: 60,
        width: 720,
        height: 1280,
      );
      expect(decision.kind, CropKind.none);
    });

    test('crop pixels are even-aligned portrait', () {
      final crop = cropPixels(
          const CropDecision(left: 0.35, right: 0.35), 1280);
      expect(crop.x, 448);
      expect(crop.w, 384);
      expect(crop.w % 2, 0);
      expect(crop.w, lessThan(720));
    });
  });
}
