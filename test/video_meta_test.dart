import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wei_modern_player/main.dart';

void main() {
  thumbTests();
  group('VideoMeta.fromSources', () {
    test('track-list (demux) values win and produce 1080p@60', () {
      final meta = VideoMeta.fromSources(
        durationSec: 754,
        trackWidth: 1920,
        trackHeight: 1080,
        trackFps: 59.94,
        // Fallbacks present but must not override the demuxer values.
        paramsWidth: 1280,
        paramsHeight: 720,
        containerFps: 30,
      );
      expect(meta.isComplete, isTrue);
      expect(meta.height, 1080);
      expect(
        resolutionFpsLabel(meta, showResolution: true, showFramerate: true),
        '1080p@60',
      );
    });

    test('falls back to videoParams + container-fps without a track', () {
      final meta = VideoMeta.fromSources(
        durationSec: 60,
        paramsWidth: 3840,
        paramsHeight: 2160,
        containerFps: 23.976,
      );
      expect(
        resolutionFpsLabel(meta, showResolution: true, showFramerate: true),
        '2160p@24',
      );
    });

    test('rotated phone video swaps coded size to display size', () {
      final meta = VideoMeta.fromSources(
        durationSec: 10,
        trackWidth: 1920,
        trackHeight: 1080,
        trackRotate: 90,
        trackFps: 30,
      );
      expect(meta.width, 1080);
      expect(meta.height, 1920);
    });

    test('zero/negative probe values count as missing, never invented', () {
      final meta = VideoMeta.fromSources(
        durationSec: 0,
        trackWidth: 0,
        trackHeight: -1,
        trackFps: 0,
        containerFps: 0,
        estimatedFps: 0,
      );
      expect(meta.hasAny, isFalse);
      expect(
        resolutionFpsLabel(meta, showResolution: true, showFramerate: true),
        isNull,
      );
    });

    test('duration-only partial result is not complete', () {
      const meta = VideoMeta(durationSec: 754);
      expect(meta.hasAny, isTrue);
      expect(meta.isComplete, isFalse);
      expect(
        resolutionFpsLabel(meta, showResolution: true, showFramerate: true),
        isNull,
      );
    });
  });

  group('resolutionFpsLabel', () {
    const meta = VideoMeta(durationSec: 1, width: 1920, height: 1080, fps: 60);

    test('respects the resolution/framerate field toggles', () {
      expect(
        resolutionFpsLabel(meta, showResolution: true, showFramerate: false),
        '1080p',
      );
      expect(
        resolutionFpsLabel(meta, showResolution: false, showFramerate: true),
        '60fps',
      );
      expect(
        resolutionFpsLabel(meta, showResolution: false, showFramerate: false),
        isNull,
      );
      expect(
        resolutionFpsLabel(null, showResolution: true, showFramerate: true),
        isNull,
      );
    });
  });

  group('MetaProbe cache', () {
    test('decodeCache drops poisoned partial entries, keeps complete', () {
      final raw = [
        // Old probe persisted duration only: must be re-probed.
        '/videos/a.mp4|1000|12345|754|||',
        '/videos/b.mp4|1000|67890|754|1920|1080|59.94',
        'garbage line',
      ].join('\n');
      final decoded = MetaProbe.decodeCache(raw);
      expect(decoded.keys, ['/videos/b.mp4|1000|67890']);
      expect(decoded.values.single.height, 1080);
      expect(decoded.values.single.fps, 59.94);
    });

    test('encodeCache persists complete entries only and round-trips', () {
      final cache = <String, VideoMeta>{
        '/videos/a.mp4|1000|12345': const VideoMeta(durationSec: 754),
        '/videos/b.mp4|1000|67890': const VideoMeta(
            durationSec: 754, width: 1920, height: 1080, fps: 59.94),
      };
      final encoded = MetaProbe.encodeCache(cache);
      expect(encoded.contains('a.mp4'), isFalse);
      final decoded = MetaProbe.decodeCache(encoded);
      expect(decoded.keys, ['/videos/b.mp4|1000|67890']);
      expect(
        resolutionFpsLabel(decoded.values.single,
            showResolution: true, showFramerate: true),
        '1080p@60',
      );
    });
  });

  testWidgets('probe result reaches the card chip as 1080p@60',
      (tester) async {
    // Same path as the video cards: FutureBuilder<VideoMeta?> over the
    // probe future, label from resolutionFpsLabel, rendered by MetaChip.
    final meta = VideoMeta.fromSources(
      durationSec: 754,
      trackWidth: 1920,
      trackHeight: 1080,
      trackFps: 59.94,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FutureBuilder<VideoMeta?>(
            future: Future.value(meta),
            builder: (_, snap) {
              final label = resolutionFpsLabel(
                snap.data,
                showResolution: true,
                showFramerate: true,
              );
              return label == null ? const SizedBox() : MetaChip(label);
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('1080p@60'), findsOneWidget);
  });

  group('MetaProbe.parseTrackProps', () {
    test('finds video track among audio/subtitle, reads demux fields', () {
      final r = MetaProbe.parseTrackProps({
        'count': '3',
        '0/type': 'audio',
        '1/type': 'video',
        '1/image': 'no',
        '1/demux-w': '1920',
        '1/demux-h': '1080',
        '1/demux-fps': '59.94',
        '1/demux-rotate': '0',
        '2/type': 'sub',
      });
      expect(r.w, 1920);
      expect(r.h, 1080);
      expect(r.fps, 59.94);
    });

    test('skips cover-art image track, empty when no video', () {
      final r = MetaProbe.parseTrackProps({
        'count': '1',
        '0/type': 'video',
        '0/image': 'yes',
        '0/demux-h': '500',
      });
      expect(r.h, isNull);
      expect(MetaProbe.parseTrackProps({}).h, isNull);
    });
  });

  testWidgets('missing metadata shows no res/fps chip', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FutureBuilder<VideoMeta?>(
            future: Future.value(const VideoMeta(durationSec: 754)),
            builder: (_, snap) {
              final label = resolutionFpsLabel(
                snap.data,
                showResolution: true,
                showFramerate: true,
              );
              return label == null
                  ? const Text('only-size')
                  : MetaChip(label);
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('only-size'), findsOneWidget);
    expect(find.byType(MetaChip), findsNothing);
  });
}

void thumbTests() {
  group('thumbnail generation plan', () {
    test('attempts cover short clips and blank frames', () {
      expect(thumbAttemptSeconds.first, 3);
      expect(thumbAttemptSeconds, contains(1));
      expect(thumbAttemptSeconds.last, greaterThan(3));
    });
    test('windows thumbs use libmpv, not the shell icon cache', () {
      // Regression 2026-12-23: fc_native on Windows reads the Shell
      // thumbnail cache; with WMP as handler and no thumbnail
      // provider, the Shell returned the app icon as the thumbnail.
      expect(thumbUsesLibmpv(isWindows: true), isTrue);
      expect(thumbUsesLibmpv(isWindows: false), isFalse);
      // v5 windows cache holds app-icon bitmaps; must be bypassed.
      expect(thumbCachePrefix(isWindows: true), 'wmp_thumb_v6');
      expect(thumbCachePrefix(isWindows: false), 'wmp_thumb_v5');
    });
    test('blank/black frames detected by compressed size', () {
      expect(isProbablyBlankThumb(3000), isTrue);
      expect(isProbablyBlankThumb(40000), isFalse);
    });
    test('folder candidates skip audio when video exists', () {
      final picked = folderThumbCandidates(
          ['/a/song.flac', '/a/one.mp4', '/a/two.mkv', '/a/three.mp4']);
      expect(picked, ['/a/one.mp4', '/a/two.mkv', '/a/three.mp4']);
    });
    test('mpvEx density: preview ~37% of phone screen, true 16:9', () {
      // 360dp phone, 12dp list padding + 4dp row padding each side.
      final phone = previewSizeFor(360 - 32);
      expect(phone.width / 360, inInclusiveRange(0.35, 0.39));
      expect(phone.width / phone.height, closeTo(16 / 9, 0.001));
      // Row pitch (height + gap) fits 7-8 rows in ~660dp of list area.
      final pitch = videoRowHeightFor(360 - 32) + libraryRowGap;
      expect(660 / pitch, inInclusiveRange(7, 8.5));
      expect(videoRowHeightFor(360 - 32), lessThan(92));
      // Wide windows cap instead of ballooning.
      expect(previewSizeFor(900).width, 168);
      expect(previewSizeFor(200).width, 120);
    });
    test('folder rows stay compact: 68dp tile, 88dp row', () {
      expect(folderTileSize, inInclusiveRange(64, 72));
      expect(folderRowHeight, inInclusiveRange(84, 92));
      expect(folderTileSize + 20, folderRowHeight);
      expect(libraryRowGap, lessThanOrEqualTo(6));
    });
    test('unwatched badge only from real partial watch history', () {
      expect(unwatchedBadgeCount(['/a/1.mp4', '/a/2.mp4'], {}), 0);
      expect(
          unwatchedBadgeCount(['/a/1.mp4', '/a/2.mp4'], {'/a/1.mp4'}), 1);
      expect(unwatchedBadgeCount(['/a/1.mp4'], {'/a/1.mp4'}), 0);
    });
    test('folder location is short, never the full path', () {
      expect(folderLocationLabel('/storage/emulated/0/Download'),
          '內部儲存空間');
      expect(folderLocationLabel('/storage/emulated/0/DCIM/Camera'), 'DCIM');
      // Samsung Secure Folder profile root has a non-zero user id.
      expect(folderLocationLabel('/storage/emulated/150/Download'),
          '內部儲存空間');
      expect(folderLocationLabel('/storage/emulated/150/DCIM/Camera'),
          'DCIM');
      expect(folderLocationLabel(r'C:\Users\me\Videos\Movies'), 'Videos');
      expect(folderLocationLabel('/Download'), '');
    });
    test('all-audio folder keeps audio candidate for music icon', () {
      expect(folderThumbCandidates(['/a/song.flac']), ['/a/song.flac']);
    });
  });
}
