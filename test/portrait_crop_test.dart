import 'package:flutter_test/flutter_test.dart';
import 'package:wei_modern_player/open_coordinator.dart';
import 'package:wei_modern_player/portrait_crop.dart';

void main() {
  group('judgePortraitCrop', () {
    test('portrait content baked into 16:9 canvas triggers', () {
      // 608x1080 content centred in 1920x1080.
      final r = judgePortraitCrop(
          canvasW: 1920, canvasH: 1080, rect: const CropRect(656, 0, 608, 1080));
      expect(r, const CropRect(656, 0, 608, 1080));
      expect(r!.videoCropValue, '608x1080+656+0');
    });

    test('normal landscape full frame does not trigger', () {
      expect(
          judgePortraitCrop(
              canvasW: 1920,
              canvasH: 1080,
              rect: const CropRect(0, 0, 1920, 1080)),
          isNull);
    });

    test('movie letterbox (top/bottom bars) does not trigger', () {
      expect(
          judgePortraitCrop(
              canvasW: 1920,
              canvasH: 1080,
              rect: const CropRect(0, 140, 1920, 800)),
          isNull);
    });

    test('pillarboxed 4:3 landscape content does not trigger', () {
      expect(
          judgePortraitCrop(
              canvasW: 1920,
              canvasH: 1080,
              rect: const CropRect(240, 0, 1440, 1080)),
          isNull);
    });

    test('dark scene small box does not trigger', () {
      expect(
          judgePortraitCrop(
              canvasW: 1920,
              canvasH: 1080,
              rect: const CropRect(760, 240, 400, 600)),
          isNull);
    });

    test('portrait canvas never triggers', () {
      expect(
          judgePortraitCrop(
              canvasW: 1080,
              canvasH: 1920,
              rect: const CropRect(0, 0, 1080, 1920)),
          isNull);
    });

    test('thin side bars do not trigger', () {
      // Content almost full width, only slightly portrait-ish bars.
      expect(
          judgePortraitCrop(
              canvasW: 1920,
              canvasH: 1080,
              rect: const CropRect(100, 0, 900, 1080)),
          isNull); // right bar huge, left bar < 12%
    });

    test('near-boundary portrait content triggers', () {
      // 810x1080 (3:4) in 1920x1080: bars 555 each side.
      expect(
          judgePortraitCrop(
              canvasW: 1920,
              canvasH: 1080,
              rect: const CropRect(555, 0, 810, 1080)),
          isNotNull);
    });

    test('null rect is a miss', () {
      expect(
          judgePortraitCrop(canvasW: 1920, canvasH: 1080, rect: null), isNull);
    });
  });

  group('parseCropdetectMetadata', () {
    test('parses mpv vf-metadata text', () {
      const meta = '{"lavfi.cropdetect.x1": "656", '
          '"lavfi.cropdetect.x2": "1263", "lavfi.cropdetect.y1": "0", '
          '"lavfi.cropdetect.y2": "1079", "lavfi.cropdetect.w": "608", '
          '"lavfi.cropdetect.h": "1080", "lavfi.cropdetect.x": "656", '
          '"lavfi.cropdetect.y": "0"}';
      expect(parseCropdetectMetadata(meta), const CropRect(656, 0, 608, 1080));
    });

    test('empty/garbage is null', () {
      expect(parseCropdetectMetadata(''), isNull);
      expect(parseCropdetectMetadata('{}'), isNull);
    });
  });

  group('crop cache', () {
    test('round trip crop and none', () {
      final cache = <String, String>{
        'a': cropCacheValue(const CropRect(656, 0, 608, 1080), 1920, 1080),
        'b': cropCacheValue(null, 1920, 1080),
      };
      final decoded = decodeCropCache(encodeCropCache(cache));
      expect(cropFromCache(decoded, 'a').rect,
          const CropRect(656, 0, 608, 1080));
      expect(cropFromCache(decoded, 'b').cachedNone, isTrue);
      expect(cropFromCache(decoded, 'missing').cachedNone, isFalse);
    });

    test('corrupt cache decodes empty', () {
      expect(decodeCropCache('not json'), isEmpty);
      expect(decodeCropCache(null), isEmpty);
    });
  });

  group('system volume conversion', () {
    test('index to percent', () {
      expect(systemVolumePercentOf(0, 25), 0);
      expect(systemVolumePercentOf(25, 25), 100);
      expect(systemVolumePercentOf(10, 25), 40);
      expect(systemVolumePercentOf(5, 0), isNull);
    });

    test('percent to index quantizes and clamps', () {
      expect(systemVolumeIndexOf(0, 25), 0);
      expect(systemVolumeIndexOf(100, 25), 25);
      expect(systemVolumeIndexOf(50, 25), 13); // 12.5 rounds up
      expect(systemVolumeIndexOf(150, 25), 25);
      expect(systemVolumeIndexOf(-10, 25), 0);
    });
  });
}
