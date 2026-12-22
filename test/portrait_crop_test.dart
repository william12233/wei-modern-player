import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:wei_modern_player/open_coordinator.dart';
import 'package:wei_modern_player/portrait_crop.dart';

void main() {
  group('crop auto-apply stability (2026-12-23 sudden black bars)', () {
    test('early detection auto-applies, late detection does not jump', () {
      expect(
          shouldAutoApplyCrop(elapsedSinceOpen: const Duration(seconds: 2)),
          isTrue);
      expect(
          shouldAutoApplyCrop(elapsedSinceOpen: const Duration(seconds: 6)),
          isTrue);
      expect(
          shouldAutoApplyCrop(elapsedSinceOpen: const Duration(seconds: 20)),
          isFalse);
    });
    test('canvas aspect mismatch refuses apply, unknown actual passes', () {
      expect(
          cropCanvasMatches(
              cropCanvasW: 1920, cropCanvasH: 1080,
              actualW: 1920, actualH: 1080),
          isTrue);
      expect(
          cropCanvasMatches(
              cropCanvasW: 1920, cropCanvasH: 1080,
              actualW: 1080, actualH: 1920),
          isFalse);
      expect(
          cropCanvasMatches(
              cropCanvasW: 1920, cropCanvasH: 1080, actualW: 0, actualH: 0),
          isTrue);
    });
  });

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

  group('contentBoxFromFrames (pixel detection)', () {
    ({int w, int h, Uint8List rgba}) frame(
        int w, int h, int cx, int cy, int cw, int ch) {
      final rgba = Uint8List(w * h * 4);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final i = (y * w + x) * 4;
          final inside = x >= cx && x < cx + cw && y >= cy && y < cy + ch;
          final v = inside ? 160 : 4; // content vs near-black bars
          rgba[i] = v;
          rgba[i + 1] = v;
          rgba[i + 2] = v;
          rgba[i + 3] = 255;
        }
      }
      return (w: w, h: h, rgba: rgba);
    }

    test('portrait content in landscape frame triggers end to end', () {
      // Measured proportions of a real 1280x720 sample whose
      // content box is 386x720 centred: at 320x180 that is
      // x=112, w=96, full height.
      final box = contentBoxFromFrames([frame(320, 180, 112, 0, 96, 180)]);
      expect(box, isNotNull);
      final scaled = scaleBoxToCanvas(box!, 320, 180, 1280, 720);
      final judged =
          judgePortraitCrop(canvasW: 1280, canvasH: 720, rect: scaled);
      expect(judged, isNotNull);
      expect(judged!.x, closeTo(446, 8));
      expect(judged.w, closeTo(386, 8));
      expect(judged.h, 720);
    });

    test('full-frame landscape content does not trigger', () {
      final box = contentBoxFromFrames([frame(320, 180, 0, 0, 320, 180)]);
      final scaled = scaleBoxToCanvas(box!, 320, 180, 1280, 720);
      expect(judgePortraitCrop(canvasW: 1280, canvasH: 720, rect: scaled),
          isNull);
    });

    test('movie letterbox does not trigger', () {
      final box = contentBoxFromFrames([frame(320, 180, 0, 24, 320, 132)]);
      final scaled = scaleBoxToCanvas(box!, 320, 180, 1280, 720);
      expect(judgePortraitCrop(canvasW: 1280, canvasH: 720, rect: scaled),
          isNull);
    });

    test('all-black frame yields no box', () {
      expect(contentBoxFromFrames([frame(320, 180, 0, 0, 0, 0)]), isNull);
    });

    test('union across frames survives a dark moment', () {
      final box = contentBoxFromFrames([
        frame(320, 180, 112, 0, 96, 180),
        frame(320, 180, 140, 40, 40, 100), // dark scene, smaller box
      ]);
      expect(box!.x, lessThanOrEqualTo(114));
      expect(box.w, greaterThanOrEqualTo(94));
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

  group('cropDisplayTransform', () {
    test('portrait content fills phone viewport, bars clipped', () {
      // 1280x720 canvas, content 384x720 centred, phone 390x844.
      final t = cropDisplayTransform(
        viewportW: 390,
        viewportH: 844,
        canvasW: 1280,
        canvasH: 720,
        crop: const CropRect(448, 0, 384, 720),
      );
      // Content rect in widget coords before transform:
      // fitScale=390/1280, dispH=219.375, originY=(844-219.375)/2.
      const fit = 390 / 1280;
      const cx = 448 * fit;
      const cw = 384 * fit;
      const cy = (844 - 720 * fit) / 2;
      const ch = 720 * fit;
      // After transform content width = viewport width (contain:
      // width is the limiting side for 384x720 in 390x844? 
      // 390/cw=3.33, 844/ch=3.85 -> width limits).
      expect(cw * t.scale, closeTo(390, 0.01));
      expect(t.scale * cx + t.tx, closeTo(0, 0.01));
      expect(t.scale * (cy + ch / 2) + t.ty, closeTo(422, 0.01));
    });

    test('dark top/bottom edges still judge as portrait crop', () {
      // Measured box shorter than canvas (dark hair/clothing).
      final r = judgePortraitCrop(
        canvasW: 1280,
        canvasH: 720,
        rect: const CropRect(448, 60, 384, 600),
      );
      expect(r, isNotNull);
    });

    test('movie letterbox still never triggers', () {
      final r = judgePortraitCrop(
        canvasW: 1280,
        canvasH: 720,
        rect: const CropRect(0, 90, 1280, 540),
      );
      expect(r, isNull);
    });
  });


  group('crop trigger (preview.32 attempts stayed 0)', () {
    CropTrigger decide({
      bool enabled = true,
      bool isAudio = false,
      bool knownVideo = false,
      bool hasCachedCrop = false,
      bool cachedNone = false,
    }) =>
        decideCropTrigger(
          enabled: enabled,
          isAudio: isAudio,
          knownVideo: knownVideo,
          hasCachedCrop: hasCachedCrop,
          cachedNone: cachedNone,
        );

    test('setting on + video always detects (no engine gate)', () {
      expect(decide(), CropTrigger.detect);
    });
    test('setting off never detects', () {
      expect(decide(enabled: false), CropTrigger.disabled);
      expect(decide(enabled: false, hasCachedCrop: true),
          CropTrigger.disabled);
    });
    test('audio skipped until real video dimensions prove otherwise', () {
      expect(decide(isAudio: true), CropTrigger.audio);
      expect(decide(isAudio: true, knownVideo: true), CropTrigger.detect);
    });
    test('cache paths are explicit triggers, not silent skips', () {
      expect(decide(hasCachedCrop: true), CropTrigger.cachedCrop);
      expect(decide(cachedNone: true), CropTrigger.cachedNone);
    });

    test('attempt counted at schedule time and survives restart', () {
      PortraitCropDiag.reset();
      PortraitCropDiag.beginAttempt('已排程偵測，等待畫面尺寸');
      expect(PortraitCropDiag.attempts, 1);
      final stored = PortraitCropDiag.encode();
      PortraitCropDiag.reset(); // process restart
      expect(PortraitCropDiag.attempts, 0);
      final summary = PortraitCropDiag.summary(stored);
      expect(PortraitCropDiag.attempts, 1);
      expect(summary, contains('嘗試 1'));
      PortraitCropDiag.reset();
    });
  });
}
