import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:wei_modern_player/tools/duplicate_check.dart';

/// Synthetic fingerprint: frame i has a distinct hash derived from i,
/// so two videos built from overlapping frame ranges behave like
/// real cuts of the same content.
VideoFingerprint fakeVideo(
  String path, {
  required double duration,
  required int firstFrame,
  double frameStep = 4,
  double timeOffset = 0,
  double timeScale = 1,
  int width = 1920,
  int height = 1080,
  int size = 100 * 1024 * 1024,
  String quickHash = '',
  int mtimeMs = 1000,
  int lastSeenMs = 1000,
  int firstSeenMs = 1000,
}) {
  final samples = <FrameSample>[];
  final count = (duration / frameStep).floor();
  for (var i = 0; i < count; i++) {
    final frame = firstFrame + i;
    // Spread frame ids across the hash so distinct frames are far
    // apart in Hamming distance, like unrelated scenes.
    var h = frame * 0x9e3779b97f4a7c15;
    h ^= h >> 29;
    h *= 0xbf58476d1ce4e5b9;
    h ^= h >> 32;
    String hex(int v) =>
        ((v >> 32) & 0xffffffff).toRadixString(16).padLeft(8, '0') +
        (v & 0xffffffff).toRadixString(16).padLeft(8, '0');
    samples.add(FrameSample(
      t: timeOffset + (i + 1) * frameStep * timeScale,
      hash: hex(h) + hex(h ^ 0x5555555555555555),
      color: hex(h).substring(0, 12),
    ));
  }
  return VideoFingerprint(
    path: path,
    name: path.split('/').last,
    size: size,
    mtimeMs: mtimeMs,
    durationSec: duration,
    width: width,
    height: height,
    lastSeenMs: lastSeenMs,
    firstSeenMs: firstSeenMs,
    quickHash: quickHash,
    samples: samples,
  );
}

Uint8List rgbaFrame(int w, int h, int Function(int x, int y) shade,
    {int barTop = 0, int barBottom = 0}) {
  final bytes = Uint8List(w * h * 4);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final o = (y * w + x) * 4;
      final v = (y < barTop || y >= h - barBottom) ? 0 : shade(x, y);
      bytes[o] = v;
      bytes[o + 1] = (v * 0.8).round();
      bytes[o + 2] = (v * 0.6).round();
      bytes[o + 3] = 255;
    }
  }
  return bytes;
}

void main() {
  group('sample plan', () {
    test('short clips are sampled densely', () {
      final times = fingerprintSampleTimes(20);
      expect(times.length, greaterThanOrEqualTo(10));
      expect(times.first, greaterThan(0));
      expect(times.last, lessThan(20));
    });

    test('long videos cap at about 90 samples on an absolute grid', () {
      final times = fingerprintSampleTimes(3600);
      expect(times.length, lessThanOrEqualTo(90));
      // Absolute grid: every time is a multiple of the interval.
      final interval = times.first;
      for (final t in times) {
        expect(t / interval, closeTo((t / interval).round(), 0.001));
      }
    });

    test('a doubled interval grid is a subset of the finer grid', () {
      final fine = fingerprintSampleTimes(300).toSet();
      final coarse = fingerprintSampleTimes(600);
      expect(coarse.where((t) => t < 300).every(fine.contains), isTrue);
    });
  });

  group('frame hash', () {
    test('same picture hashes identically, inverted is far', () {
      final a = frameSampleFromRgba(
          0, 64, 36, rgbaFrame(64, 36, (x, y) => (x * 4 + y * 2) % 256));
      final b = frameSampleFromRgba(
          0, 64, 36, rgbaFrame(64, 36, (x, y) => (x * 4 + y * 2) % 256));
      final inverted = frameSampleFromRgba(0, 64, 36,
          rgbaFrame(64, 36, (x, y) => 255 - ((x * 4 + y * 2) % 256)));
      expect(hammingHex(a.hash, b.hash), 0);
      expect(hammingHex(a.hash, inverted.hash), greaterThan(60));
      expect(a.weak, isFalse);
    });

    test('letterbox bars do not change the hash much', () {
      final plain = frameSampleFromRgba(
          0, 64, 36, rgbaFrame(64, 36, (x, y) => (x * 3 + y * 5) % 256));
      final boxed = frameSampleFromRgba(
          0,
          64,
          36,
          rgbaFrame(64, 36, (x, y) => (x * 3 + y * 5) % 256,
              barTop: 6, barBottom: 6));
      expect(hammingHex(plain.hash, boxed.hash), lessThanOrEqualTo(26));
    });

    test('blank frames are weak evidence', () {
      final black =
          frameSampleFromRgba(0, 32, 18, rgbaFrame(32, 18, (_, __) => 0));
      expect(black.weak, isTrue);
    });
  });

  group('matching', () {
    test('re-encoded same-length duplicate matches', () {
      final a = fakeVideo('/v/a.mp4', duration: 240, firstFrame: 0);
      final b = fakeVideo('/v/b.mp4',
          duration: 240, firstFrame: 0, width: 640, height: 360);
      final match = matchFingerprints(a, b);
      expect(match, isNotNull);
      expect(match!.kind, DuplicateKind.sameContent);
      expect(match.confirmed, isTrue);
      expect(match.coverage, greaterThan(0.9));
    });

    test('longer cut containing the shorter is reported with offset', () {
      // Shorter = frames 10..69 (240s). Longer = 40s intro, then the
      // same frames, then more: total 320s.
      final shorter = fakeVideo('/v/short.mp4', duration: 240, firstFrame: 10);
      final longer =
          fakeVideo('/v/long.mp4', duration: 320, firstFrame: 0, timeOffset: 0);
      // Rebuild longer so its frame sequence is intro(10 frames) +
      // shorter's frames + outro, at the same 4s grid.
      final longerSamples = <FrameSample>[
        for (var i = 0; i < 10; i++)
          FrameSample(
              t: (i + 1) * 4,
              hash: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
              color: 'aaaaaaaaaaaa'),
        for (final s in shorter.samples)
          FrameSample(t: s.t + 40, hash: s.hash, color: s.color),
        for (var i = 0; i < 10; i++)
          FrameSample(
              t: 284 + i * 4,
              hash: 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
              color: 'bbbbbbbbbbbb'),
      ];
      final longerCut = VideoFingerprint(
        path: longer.path,
        name: longer.name,
        size: longer.size,
        mtimeMs: longer.mtimeMs,
        durationSec: 320,
        width: longer.width,
        height: longer.height,
        lastSeenMs: longer.lastSeenMs,
        firstSeenMs: longer.firstSeenMs,
        quickHash: '',
        samples: longerSamples,
      );
      final match = matchFingerprints(shorter, longerCut);
      expect(match, isNotNull);
      expect(match!.kind, DuplicateKind.contained);
      expect(match.shorter.name, 'short.mp4');
      expect(match.offsetSec, closeTo(40, 3));
      expect(match.coverage, greaterThan(0.9));
    });

    test('shared opening only is not a duplicate', () {
      final a = fakeVideo('/v/ep1.mp4', duration: 1440, firstFrame: 0);
      // Episode 2 shares the first 90 seconds, then differs.
      final bSamples = <FrameSample>[
        ...a.samples.where((s) => s.t <= 90),
        for (var i = 0; i < 330; i++)
          FrameSample(
            t: 96 + i * 4,
            hash: (i * 7919).toRadixString(16).padLeft(32, 'f'),
            color: '123456789abc',
          ),
      ];
      final b = VideoFingerprint(
        path: '/v/ep2.mp4',
        name: 'ep2.mp4',
        size: a.size,
        mtimeMs: 1,
        durationSec: 1440,
        width: 1920,
        height: 1080,
        lastSeenMs: 1,
        quickHash: '',
        samples: bSamples,
      );
      expect(matchFingerprints(a, b), isNull);
    });

    test('different videos do not match', () {
      final a = fakeVideo('/v/a.mp4', duration: 240, firstFrame: 0);
      final b = fakeVideo('/v/b.mp4', duration: 240, firstFrame: 10000);
      expect(matchFingerprints(a, b), isNull);
    });

    test('exact file hash matches even with no usable frames', () {
      final a = fakeVideo('/v/a.mp4',
          duration: 240, firstFrame: 0, quickHash: 'deadbeef');
      final b = VideoFingerprint(
        path: '/v/copy.mp4',
        name: 'copy.mp4',
        size: a.size,
        mtimeMs: 2,
        durationSec: 240,
        width: 0,
        height: 0,
        lastSeenMs: 2,
        quickHash: 'deadbeef',
        samples: const [],
      );
      final match = matchFingerprints(a, b);
      expect(match!.kind, DuplicateKind.exactFile);
      expect(match.confirmed, isTrue);
    });

    test('speed variant is recognised, not called containment', () {
      final normal = fakeVideo('/v/normal.mp4', duration: 240, firstFrame: 0);
      final slow = fakeVideo('/v/slow.mp4',
          duration: 300, firstFrame: 0, timeScale: 1.25);
      final match = matchFingerprints(normal, slow);
      expect(match, isNotNull);
      expect(match!.kind, DuplicateKind.speedVariant);
    });
  });

  group('candidate verification', () {
    test('aligned samples score a real containment', () {
      final shorter = fakeVideo('/v/short.mp4', duration: 240, firstFrame: 0);
      // Aligned extraction from the longer cut at the shorter
      // video's content times returns the same pictures.
      final aligned = [
        for (final s in shorter.samples.take(16))
          FrameSample(t: s.t + 40, hash: s.hash, color: s.color),
      ];
      final score =
          scoreAlignedSamples(shorter.samples.take(16).toList(), aligned);
      expect(score.coverage, 1);
      expect(score.matched, 16);
    });

    test('aligned samples reject different content', () {
      final a = fakeVideo('/v/a.mp4', duration: 240, firstFrame: 0);
      final b = fakeVideo('/v/b.mp4', duration: 240, firstFrame: 10000);
      final score = scoreAlignedSamples(
          a.samples.take(16).toList(), b.samples.take(16).toList());
      expect(score.coverage, lessThan(0.6));
    });
  });

  group('grouping and recommendation', () {
    test('keeps the longer cut and suggests deleting the shorter', () {
      final shorter = fakeVideo('/v/short.mp4', duration: 240, firstFrame: 0);
      final longerSamples = <FrameSample>[
        for (final s in shorter.samples)
          FrameSample(t: s.t, hash: s.hash, color: s.color),
        for (var i = 0; i < 20; i++)
          FrameSample(
              t: 244 + i * 4,
              hash: 'cccccccccccccccccccccccccccccccc',
              color: 'cccccccccccc'),
      ];
      final longer = VideoFingerprint(
        path: '/v/long.mp4',
        name: 'long.mp4',
        size: shorter.size,
        mtimeMs: 1,
        durationSec: 320,
        width: 1920,
        height: 1080,
        lastSeenMs: 1,
        quickHash: '',
        samples: longerSamples,
      );
      final groups = groupDuplicates([shorter, longer]);
      expect(groups, hasLength(1));
      expect(groups.single.keepPath, '/v/long.mp4');
      expect(groups.single.suggestedDeletePaths, {'/v/short.mp4'});
    });

    test('a much higher quality short cut is not pre-selected', () {
      final shorter = fakeVideo('/v/short4k.mp4',
          duration: 240, firstFrame: 0, width: 3840, height: 2160);
      final longerSamples = <FrameSample>[
        for (final s in shorter.samples)
          FrameSample(t: s.t, hash: s.hash, color: s.color),
        for (var i = 0; i < 20; i++)
          FrameSample(
              t: 244 + i * 4,
              hash: 'dddddddddddddddddddddddddddddddd',
              color: 'dddddddddddd'),
      ];
      final longer = VideoFingerprint(
        path: '/v/long480.mp4',
        name: 'long480.mp4',
        size: shorter.size ~/ 4,
        mtimeMs: 1,
        durationSec: 320,
        width: 854,
        height: 480,
        lastSeenMs: 1,
        quickHash: '',
        samples: longerSamples,
      );
      final groups = groupDuplicates([shorter, longer]);
      expect(groups, hasLength(1));
      expect(groups.single.suggestedDeletePaths, isEmpty);
    });

    test('ignored pairs produce no group', () {
      final a = fakeVideo('/v/a.mp4', duration: 240, firstFrame: 0);
      final b = fakeVideo('/v/b.mp4', duration: 240, firstFrame: 0);
      final groups =
          groupDuplicates([a, b], ignoredPairs: {duplicatePairKey(a, b)});
      expect(groups, isEmpty);
    });
  });

  group('history store', () {
    test('codec round-trips records and ignored pairs', () {
      final history = FingerprintHistory(
        records: [fakeVideo('/v/a.mp4', duration: 240, firstFrame: 0)],
        ignored: {'x~y'},
      );
      final decoded = FingerprintHistory.decode(history.encode());
      expect(decoded.records, hasLength(1));
      expect(decoded.records.single.path, '/v/a.mp4');
      expect(decoded.records.single.samples.length,
          history.records.single.samples.length);
      expect(decoded.ignoredPairs, {'x~y'});
      // One record stays tiny.
      expect(history.encodedBytes, lessThan(8192));
    });

    test('upsert preserves first-seen and follows moved files', () async {
      final dir = await Directory.systemTemp.createTemp('wmp_fp_');
      addTearDown(() => dir.delete(recursive: true));
      final oldPath = '${dir.path}/old.mp4';
      final history = FingerprintHistory(records: [
        fakeVideo(oldPath,
            duration: 240,
            firstFrame: 0,
            quickHash: 'abc',
            firstSeenMs: 111,
            lastSeenMs: 222),
      ]);
      final moved = fakeVideo('${dir.path}/new.mp4',
          duration: 240,
          firstFrame: 0,
          quickHash: 'abc',
          firstSeenMs: 999,
          lastSeenMs: 999);
      expect(isMovedCopy(moved, history.records.single), isTrue);
      history.upsert(moved);
      expect(history.records, hasLength(1));
      expect(history.records.single.path, '${dir.path}/new.mp4');
      expect(history.records.single.effectiveFirstSeenMs, 111);
    });

    test('prune drops oldest records but protects the current scan', () {
      final history = FingerprintHistory(records: [
        for (var i = 0; i < FingerprintHistory.maxRecords + 5; i++)
          fakeVideo('/v/$i.mp4', duration: 60, firstFrame: i, lastSeenMs: i),
      ]);
      history.prune(protectPaths: {'/v/0.mp4'});
      expect(history.records.length,
          lessThanOrEqualTo(FingerprintHistory.maxRecords));
      expect(history.byPath('/v/0.mp4'), isNotNull);
    });
  });

  test('quick file hash is stable and content-sensitive', () async {
    final dir = await Directory.systemTemp.createTemp('wmp_quick_');
    addTearDown(() => dir.delete(recursive: true));
    final a = File('${dir.path}/a.bin')
      ..writeAsBytesSync(List.generate(100000, (i) => i % 251));
    final b = File('${dir.path}/b.bin')
      ..writeAsBytesSync(List.generate(100000, (i) => i % 251));
    final c = File('${dir.path}/c.bin')
      ..writeAsBytesSync(List.generate(100000, (i) => (i + 1) % 251));
    final ha = await quickFileHash(a.path, a.lengthSync());
    expect(ha, await quickFileHash(b.path, b.lengthSync()));
    expect(ha, isNot(await quickFileHash(c.path, c.lengthSync())));
  });
}
