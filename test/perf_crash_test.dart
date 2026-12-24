import 'package:flutter_test/flutter_test.dart';
import 'package:wei_modern_player/crash_log.dart';
import 'package:wei_modern_player/perf_tuning.dart';
import 'package:wei_modern_player/player/player_engine.dart';
import 'package:wei_modern_player/settings_store.dart';

void main() {
  group('demuxer cache tiers', () {
    int gb(int n) => n * 1024 * 1024 * 1024;
    test('low memory phone gets a light cache', () {
      final c = demuxerCacheFor(totalMemoryBytes: gb(3));
      expect(c.maxMiB, 24);
      expect(c.backMiB, 12);
    });
    test('mid phone', () {
      expect(demuxerCacheFor(totalMemoryBytes: gb(6)).maxMiB, 48);
    });
    test('8-12GB keeps the previous 64+32 size', () {
      final c = demuxerCacheFor(totalMemoryBytes: gb(8));
      expect((c.maxMiB, c.backMiB, c.cacheSecs), (64, 32, 30));
    });
    test('large memory gets more stream cache', () {
      expect(demuxerCacheFor(totalMemoryBytes: gb(16)).maxMiB, 128);
    });
    test('unknown memory: windows previous size, phone lighter', () {
      expect(demuxerCacheFor(isWindows: true).maxMiB, 64);
      expect(demuxerCacheFor().maxMiB, 32);
    });
  });

  group('incremental scan cache', () {
    final t = DateTime(2026, 12, 23, 10);
    test('unchanged dir mtime hits', () {
      expect(
          scanCacheHit(
              cachedDirModified: t, currentDirModified: t, force: false),
          isTrue);
    });
    test('changed mtime, force, or missing data misses', () {
      expect(
          scanCacheHit(
              cachedDirModified: t,
              currentDirModified: t.add(const Duration(seconds: 1)),
              force: false),
          isFalse);
      expect(
          scanCacheHit(
              cachedDirModified: t, currentDirModified: t, force: true),
          isFalse);
      expect(
          scanCacheHit(
              cachedDirModified: null, currentDirModified: t, force: false),
          isFalse);
    });
  });

  group('crash log', () {
    test('scrubs media paths and uris', () {
      final out =
          CrashLog.scrubPaths('fail /storage/emulated/0/DCIM/secret.mp4 and '
              r'D:\Videos\private.mkv via content://media/123 fd://7');
      expect(out, isNot(contains('secret')));
      expect(out, isNot(contains('private')));
      expect(out, isNot(contains('content://')));
    });
    test('scrubs remote urls with signed tokens', () {
      final out = CrashLog.scrubPaths(
          'GET https://dl-1.mypikpak.com/download/secret.mkv?fid=abc&sign=tok failed');
      expect(out, isNot(contains('secret')));
      expect(out, isNot(contains('sign=tok')));
      expect(out, contains('<url>'));
    });
    test('entry carries kind and bounded stack', () {
      final entry = CrashLog.formatEntry(
          'flutter', StateError('boom'), StackTrace.current);
      expect(entry, contains('flutter:'));
      expect(entry, contains('boom'));
    });
    test('trim keeps newest half at a line boundary', () {
      final content = List.generate(100, (i) => 'line$i').join('\n');
      final trimmed = CrashLog.trimToCap(content, cap: 200);
      expect(trimmed.length, lessThanOrEqualTo(200));
      expect(trimmed, contains('line99'));
      expect(trimmed.startsWith('line'), isTrue);
    });
  });

  group('renderer default', () {
    test('windows defaults to gpu-next+Vulkan, others standard', () {
      expect(defaultRendererMode(isWindows: true), RendererMode.gpuNextVulkan);
      expect(defaultRendererMode(isWindows: false), RendererMode.standard);
    });
  });

  group('snapshot equality (repaint isolation)', () {
    test('identical snapshots compare equal', () {
      const a = EngineSnapshot(position: Duration(seconds: 3), playing: true);
      const b = EngineSnapshot(position: Duration(seconds: 3), playing: true);
      const c = EngineSnapshot(position: Duration(seconds: 4), playing: true);
      expect(a, b);
      expect(a, isNot(c));
    });
    test('native engine cannot frame-step (never faked)', () async {
      final engine = NativeEngine();
      expect(await engine.frameStep(forward: true), isFalse);
      await engine.disposeAsync();
    });
  });
}
