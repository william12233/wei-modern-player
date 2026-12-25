import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wei_modern_player/player/player_engine.dart';
import 'package:wei_modern_player/settings_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<SettingsStore> store(Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues(values);
    return SettingsStore.load();
  }

  group('engine selection', () {
    test('default is libmpv (core path unchanged)', () async {
      final s = await store({});
      expect(s.playbackEngine, PlaybackEngine.libmpv);
      expect(engineKindFor(s), PlaybackEngine.libmpv);
    });

    test('native is opt-in and persists', () async {
      final s = await store({});
      s.playbackEngine = PlaybackEngine.native;
      expect(engineKindFor(s), PlaybackEngine.native);
    });

    test('corrupt stored engine falls back to libmpv', () async {
      final s = await store({'playbackEngine': 'vlc'});
      expect(s.playbackEngine, PlaybackEngine.libmpv);
    });

    test('advanced features only on libmpv', () {
      expect(supportsAdvancedFeatures(PlaybackEngine.libmpv), isTrue);
      expect(supportsAdvancedFeatures(PlaybackEngine.native), isFalse);
    });

    test('native label names the platform player', () {
      expect(nativeEngineLabel(isAndroid: true, isWindows: false),
          'ExoPlayer（系統）');
      expect(nativeEngineLabel(isAndroid: false, isWindows: true),
          'Media Foundation（系統）');
    });
  });

  group('settings bridge mapping', () {
    test('volume 0-100 <-> native 0.0-1.0', () {
      expect(nativeVolumeFrom100(0), 0);
      expect(nativeVolumeFrom100(50), 0.5);
      expect(nativeVolumeFrom100(100), 1);
      expect(nativeVolumeFrom100(150), 1);
      expect(nativeVolumeFrom100(-10), 0);
      expect(volume100FromNative(0.25), 25);
      expect(volume100FromNative(2), 100);
    });

    test('rate clamped to the speed-menu range', () {
      expect(nativeRate(1.0), 1.0);
      expect(nativeRate(2.0), 2.0);
      expect(nativeRate(0.1), 0.25);
      expect(nativeRate(8.0), 3.0);
    });

    test('resume target shared by both engines', () {
      expect(
          resumeTarget(remember: true, savedSeconds: 120, durationSeconds: 600),
          const Duration(seconds: 120));
      expect(
          resumeTarget(
              remember: false, savedSeconds: 120, durationSeconds: 600),
          isNull);
      expect(
          resumeTarget(remember: true, savedSeconds: 3, durationSeconds: 600),
          isNull);
      // Near the end: start over instead of resuming into credits.
      expect(
          resumeTarget(remember: true, savedSeconds: 595, durationSeconds: 600),
          isNull);
      // Unknown duration (libmpv before metadata) still resumes.
      expect(
          resumeTarget(remember: true, savedSeconds: 120, durationSeconds: 0),
          const Duration(seconds: 120));
    });

    test('seek clamped for native players', () {
      expect(
          clampSeek(const Duration(seconds: -10), const Duration(seconds: 600)),
          Duration.zero);
      expect(
          clampSeek(const Duration(seconds: 700), const Duration(seconds: 600)),
          const Duration(seconds: 600));
      expect(clampSeek(const Duration(seconds: 60), Duration.zero),
          const Duration(seconds: 60));
    });

    test('libmpv-only settings marked unsupported on native', () {
      for (final key in [
        'qualityPreset',
        'decodeMode',
        'scaleAlgo',
        'toneMapping',
        'zeroCopyHwdec',
        'deband',
        'interpolation',
        'subtitleSize',
        'subDelay',
        'audioDelay',
        'loudnorm',
        'passthrough',
      ]) {
        expect(isSettingSupportedByEngine(key, PlaybackEngine.native), isFalse,
            reason: key);
        expect(isSettingSupportedByEngine(key, PlaybackEngine.libmpv), isTrue,
            reason: key);
      }
      // Shared settings stay supported on native.
      for (final key in ['rememberPos', 'autoNext', 'pip', 'playbackRate']) {
        expect(isSettingSupportedByEngine(key, PlaybackEngine.native), isTrue,
            reason: key);
      }
    });
  });

  group('renderer selection', () {
    test('unset uses platform default (host: standard)', () async {
      final s = await store({});
      expect(s.rendererMode, defaultRendererMode(isWindows: false));
    });

    test('stored choice is never overridden by the new default', () async {
      final std = await store({'rendererMode': 'standard'});
      expect(std.rendererMode, RendererMode.standard);
      final vk = await store({'rendererMode': 'gpuNextVulkan'});
      expect(vk.rendererMode, RendererMode.gpuNextVulkan);
      final bad = await store({'rendererMode': 'metal'});
      expect(bad.rendererMode, defaultRendererMode(isWindows: false));
    });

    test('windows hdr options: d3d11 default, vulkan swaps api/context', () {
      expect(windowsHdrAttachOptions(RendererMode.gpuNext), isNull);
      final vk = windowsHdrAttachOptions(RendererMode.gpuNextVulkan)!;
      expect(vk, contains(('vo', 'gpu-next')));
      expect(vk, contains(('gpu-api', 'vulkan')));
      expect(vk, contains(('gpu-context', 'winvk')));
      expect(vk.where((o) => o.$1 == 'gpu-api').length, 1);
    });

    test('label shows actual renderer and exposes fallback', () {
      expect(
          rendererLabel(
              requested: RendererMode.standard,
              currentVo: 'gpu',
              gpuApi: 'opengl'),
          isNull);
      expect(
          rendererLabel(
              requested: RendererMode.gpuNextVulkan,
              currentVo: 'gpu-next',
              gpuApi: 'vulkan'),
          'gpu-next · vulkan');
      expect(
          rendererLabel(
              requested: RendererMode.gpuNext,
              currentVo: 'gpu',
              gpuApi: 'opengl'),
          'gpu（gpu-next 未啟用）');
      expect(
          rendererLabel(
              requested: RendererMode.gpuNext, currentVo: '', gpuApi: ''),
          isNull);
    });

    test('renderer is libmpv-only in settings', () {
      expect(isSettingSupportedByEngine('rendererMode', PlaybackEngine.native),
          isFalse);
      expect(isSettingSupportedByEngine('rendererMode', PlaybackEngine.libmpv),
          isTrue);
    });
  });

  group('seek smoothness', () {
    test('user seek is keyframe-fast, exact only when asked', () {
      expect(mpvSeekCommand(const Duration(seconds: 90), exact: false),
          ['seek', '90.0000', 'absolute+keyframes']);
      expect(mpvSeekCommand(const Duration(milliseconds: 1500), exact: true),
          ['seek', '1.5000', 'absolute+exact']);
    });

    test('rapid steps accumulate from pending target, then expire', () {
      final t0 = DateTime(2026, 12, 25, 15);
      // Snapshot still at 100 while the +10 seek resyncs: the
      // next +10 must land at 120, not seek to 110 again.
      expect(
          accumulatedSeekTarget(
              current: const Duration(seconds: 100),
              pending: const Duration(seconds: 110),
              pendingAt: t0,
              now: t0.add(const Duration(milliseconds: 300)),
              delta: const Duration(seconds: 10)),
          const Duration(seconds: 120));
      // Stale pending target no longer overrides the snapshot.
      expect(
          accumulatedSeekTarget(
              current: const Duration(seconds: 115),
              pending: const Duration(seconds: 110),
              pendingAt: t0,
              now: t0.add(const Duration(seconds: 5)),
              delta: const Duration(seconds: 10)),
          const Duration(seconds: 125));
    });

    test('scrub preview seeks are throttled by time and distance', () {
      final t0 = DateTime(2026, 12, 25, 15);
      expect(
          scrubSeekDue(
              lastAt: null,
              lastTarget: null,
              now: t0,
              target: const Duration(seconds: 60)),
          isTrue);
      // Too soon after the last preview seek.
      expect(
          scrubSeekDue(
              lastAt: t0,
              lastTarget: const Duration(seconds: 60),
              now: t0.add(const Duration(milliseconds: 50)),
              target: const Duration(seconds: 80)),
          isFalse);
      // Barely moved: same frame, no seek.
      expect(
          scrubSeekDue(
              lastAt: t0,
              lastTarget: const Duration(seconds: 60),
              now: t0.add(const Duration(milliseconds: 500)),
              target: const Duration(milliseconds: 60500)),
          isFalse);
      expect(
          scrubSeekDue(
              lastAt: t0,
              lastTarget: const Duration(seconds: 60),
              now: t0.add(const Duration(milliseconds: 500)),
              target: const Duration(seconds: 80)),
          isTrue);
    });
  });
}
