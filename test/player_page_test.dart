import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wei_modern_player/player/player_engine.dart';
import 'package:wei_modern_player/player/player_page.dart';
import 'package:wei_modern_player/settings_store.dart';

/// Engine whose open() never completes.
class _HangingOpenEngine extends PlayerEngine {
  final _snapshot = ValueNotifier(const EngineSnapshot());
  final _bool = StreamController<bool>.broadcast();
  final _dur = StreamController<Duration>.broadcast();
  final _str = StreamController<String>.broadcast();

  @override
  PlaybackEngine get kind => PlaybackEngine.libmpv;
  @override
  ValueNotifier<EngineSnapshot> get snapshot => _snapshot;
  @override
  Stream<bool> get playingStream => _bool.stream;
  @override
  Stream<Duration> get positionStream => _dur.stream;
  @override
  Stream<bool> get completedStream => _bool.stream;
  @override
  Stream<String> get errorStream => _str.stream;
  @override
  Future<void> open(String path,
          {Map<String, String> httpHeaders = const {}}) =>
      Completer<void>().future;
  @override
  Future<void> play() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> playOrPause() async {}
  @override
  Future<void> seek(Duration position, {bool exact = false}) async {}
  @override
  Future<void> setRate(double rate) async {}
  @override
  Future<void> setVolume(double volume100) async {}
  @override
  Widget buildVideo({required BoxFit fit}) => const SizedBox.expand();
  @override
  void dispose() {}
}

/// Engine with known snapshot dimensions and a fake video surface.
class _FakeEngine extends _HangingOpenEngine {
  _FakeEngine()
      : _snap = ValueNotifier(const EngineSnapshot(
          playing: true,
          duration: Duration(seconds: 257),
          videoWidth: 1280,
          videoHeight: 720,
        ));
  final ValueNotifier<EngineSnapshot> _snap;
  @override
  ValueNotifier<EngineSnapshot> get snapshot => _snap;
  @override
  Future<void> open(String path,
      {Map<String, String> httpHeaders = const {}}) async {}
  @override
  Widget buildVideo({required BoxFit fit}) =>
      const SizedBox.expand(key: Key('fakeVideo'));
}

/// Engine recording seeks / play-pause for seek-bar hit-zone tests.
class _SeekEngine extends _HangingOpenEngine {
  final seeks = <Duration>[];
  final frameSteps = <bool>[];
  var playPauses = 0;
  @override
  ValueNotifier<EngineSnapshot> get snapshot => _snap;
  final _snap = ValueNotifier(const EngineSnapshot(
    playing: true,
    duration: Duration(seconds: 200),
    videoWidth: 1280,
    videoHeight: 720,
  ));
  @override
  Future<void> open(String path,
      {Map<String, String> httpHeaders = const {}}) async {}
  @override
  Future<void> seek(Duration position, {bool exact = false}) async =>
      seeks.add(position);
  @override
  Future<void> playOrPause() async => playPauses++;
  @override
  Future<bool> frameStep({required bool forward}) async {
    // Slow step: rapid taps must still each land exactly once.
    await Future<void>.delayed(const Duration(milliseconds: 30));
    frameSteps.add(forward);
    return true;
  }

  @override
  Widget buildVideo({required BoxFit fit}) =>
      const SizedBox.expand(key: Key('fakeVideo'));
}

/// Engine recording teardown order for player-only exit.
class _ExitOrderEngine extends _FakeEngine {
  _ExitOrderEngine(this.events);
  final List<String> events;
  @override
  Future<void> disposeAsync() async {
    events.add('disposeAsync');
  }
}

void main() {
  group('black-screen watchdog', () {
    test('black screen with no duration surfaces a diagnostic', () {
      final m = playbackWatchdogMessage(
        playing: false,
        durationSeconds: 0,
        positionSeconds: 0,
        isAudio: false,
        hasVideoParams: false,
      );
      expect(m, isNotNull);
      expect(m, '無法開始播放');
    });
    test('healthy playback stays silent', () {
      expect(
        playbackWatchdogMessage(
          playing: true,
          durationSeconds: 600,
          positionSeconds: 3,
          isAudio: false,
          hasVideoParams: true,
        ),
        isNull,
      );
    });
    test('user pause at start is not an error', () {
      expect(
        playbackWatchdogMessage(
          playing: false,
          durationSeconds: 600,
          positionSeconds: 0,
          isAudio: false,
          hasVideoParams: true,
        ),
        isNull,
      );
    });
  });

  group('player info de-duplication', () {
    test('fps joins the top quality chip', () {
      expect(formatFps(30.0), '30');
      expect(formatFps(23.976), '24');
      expect(formatFps(29.5), '29.5');
      expect(qualityChipLabel('1280×720', '30'), '1280×720 · 30fps');
      expect(qualityChipLabel('1920×1080 HDR', '24'), '1920×1080 HDR · 24fps');
    });
    test('unknown fps or resolution is hidden, never faked', () {
      expect(formatFps(null), isNull);
      expect(formatFps(0), isNull);
      expect(qualityChipLabel('1280×720', null), '1280×720');
      expect(qualityChipLabel(null, '30'), '30fps');
      expect(qualityChipLabel(null, null), isNull);
    });
    test('bottom row keeps only bitrate and dropped frames', () {
      expect(bottomInfoText('3.6 Mbps', 0), '3.6 Mbps · 掉幀 0');
      expect(bottomInfoText(null, 12), '掉幀 12');
      expect(bottomInfoText('3.6 Mbps', null), '3.6 Mbps');
      expect(bottomInfoText(null, null), isNull);
    });
    test('native engine dropped frames say unknown, never fake zero', () {
      expect(bottomInfoText(null, null, droppedUnknown: true), '掉幀 未知');
      expect(bottomInfoText('3.6 Mbps', null, droppedUnknown: true),
          '3.6 Mbps · 掉幀 未知');
      // A real count always wins over the unknown label.
      expect(bottomInfoText(null, 0, droppedUnknown: true), '掉幀 0');
    });
    test('seek transient drops are absorbed, steady drops count', () {
      final t = DroppedFrameTracker();
      final t0 = DateTime(2026, 12, 23, 10);
      t.markSeek(t0); // open
      expect(t.update(0, t0), 0);
      // Fast-forward: +5 lands inside the grace window (the real
      // 4K gpu-next observation), display must not move.
      t.markSeek(t0.add(const Duration(seconds: 30)));
      expect(t.update(5, t0.add(const Duration(seconds: 31))), 0);
      expect(t.seekAbsorbed, 5);
      // Steady playback drops after the grace count normally.
      expect(t.update(7, t0.add(const Duration(seconds: 40))), 2);
      expect(t.update(7, t0.add(const Duration(seconds: 42))), 2);
    });
    test('buffering spinner hidden while frame-stepping/paused', () {
      bool show(
              {bool buffering = true,
              bool playing = false,
              Duration duration = const Duration(minutes: 3),
              bool frameStepping = false}) =>
          showBufferingSpinner(
              buffering: buffering,
              playing: playing,
              duration: duration,
              frameStepping: frameStepping);
      // Frame-step: mpv paused internally, core-idle reads as
      // buffering forever; picture sits on the stepped frame.
      expect(show(frameStepping: true), isFalse);
      // Paused with known duration is not buffering.
      expect(show(), isFalse);
      // Real stall while playing still spins.
      expect(show(playing: true), isTrue);
      // Initial load (no duration yet) still spins.
      expect(show(duration: Duration.zero), isTrue);
      // Live stream frame-step (no duration) suppressed too.
      expect(show(duration: Duration.zero, frameStepping: true), isFalse);
      expect(show(buffering: false, playing: true), isFalse);
    });
    test('counter reset on new file restarts the display', () {
      final t = DroppedFrameTracker();
      final t0 = DateTime(2026, 12, 23, 10);
      expect(t.update(9, t0), 9);
      t.markSeek(t0.add(const Duration(minutes: 5))); // next file open
      expect(t.update(2, t0.add(const Duration(minutes: 5, seconds: 1))), 0);
      expect(t.update(4, t0.add(const Duration(minutes: 6))), 2);
      expect(t.update(null, t0), isNull);
    });
  });

  group('landscape is fullscreen on Android', () {
    test('landscape always hides system bars, chrome up or not', () {
      expect(hideSystemBarsFor(overlayVisible: true, landscape: true),
          isTrue);
      expect(hideSystemBarsFor(overlayVisible: false, landscape: true),
          isTrue);
    });
    test('portrait is non-fullscreen: bars follow the chrome', () {
      expect(hideSystemBarsFor(overlayVisible: true, landscape: false),
          isFalse);
      expect(hideSystemBarsFor(overlayVisible: false, landscape: false),
          isTrue);
    });
  });

  group('auto-rotate nudge', () {
    test('turns toward the video orientation, never locks', () {
      // Landscape video nudges landscape, portrait nudges
      // portrait; the native side releases to the sensor
      // right after, so neither is a lock.
      expect(
        autoRotateLandscapeFor(
            autoRotate: true, videoWidth: 1920, videoHeight: 1080),
        isTrue,
      );
      expect(
        autoRotateLandscapeFor(
            autoRotate: true, videoWidth: 1080, videoHeight: 1920),
        isFalse,
      );
      // Square and unknown size are left alone.
      expect(
        autoRotateLandscapeFor(
            autoRotate: true, videoWidth: 1080, videoHeight: 1080),
        isNull,
      );
      expect(
        autoRotateLandscapeFor(
            autoRotate: true, videoWidth: null, videoHeight: null),
        isNull,
      );
    });

    test('autoRotateVideo setting defaults on and rides in backup', () async {
      SharedPreferences.setMockInitialValues({});
      final s = await SettingsStore.load();
      expect(s.autoRotateVideo, isTrue);
      s.autoRotateVideo = false;
      expect(s.autoRotateVideo, isFalse);
      expect(s.exportSettingsBackup(), contains('"autoRotateVideo": false'));
    });

    test('auto-rotate off never turns the screen', () {
      expect(
        autoRotateLandscapeFor(
            autoRotate: false, videoWidth: 1920, videoHeight: 1080),
        isNull,
      );
      expect(
        autoRotateLandscapeFor(
            autoRotate: false, videoWidth: 1080, videoHeight: 1920),
        isNull,
      );
    });
  });

  TestWidgetsFlutterBinding.ensureInitialized();

  // Regression (preview.18-20 white/frozen player): overlay bars return
  // Positioned, which must be a direct Stack child. Wrapping them in
  // RepaintBoundary threw a ParentData error and blanked the page.
  testWidgets('Positioned overlay must be direct Stack child', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Stack(children: [
        Positioned(top: 0, left: 0, right: 0, child: Text('top')),
        Positioned(bottom: 0, left: 0, right: 0, child: Text('bottom')),
      ]),
    ));
    expect(tester.takeException(), isNull);
    expect(find.text('top'), findsOneWidget);
    expect(find.text('bottom'), findsOneWidget);
  });

  testWidgets('player page builds with controls, no layout error',
      (tester) async {
    try {
      MediaKit.ensureInitialized();
    } catch (_) {
      markTestSkipped('libmpv unavailable in this environment');
      return;
    }
    tester.view.physicalSize = const Size(800, 450);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    await tester.pumpWidget(MaterialApp(
      home: PlayerPage(
        settings: settings,
        path: '/nonexistent/test.mp4',
        title: 'test.mp4',
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    expect(find.byIcon(Icons.play_arrow), findsWidgets);
    expect(find.byType(Slider), findsWidgets);
    expect(find.text('test.mp4'), findsWidgets);
  });

  testWidgets('external open top bar: title only, no back arrow',
      (tester) async {
    tester.view.physicalSize = const Size(800, 450);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    await tester.pumpWidget(MaterialApp(
      home: PlayerPage(
        settings: settings,
        path: '/fake/movie.mp4',
        title: 'movie.mp4',
        showBackButton: false,
        engineOverride: _SeekEngine(),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byIcon(Icons.arrow_back_ios_new), findsNothing);
    expect(find.text('movie.mp4'), findsWidgets);
  });

  // Seek bar: layout row stays the original 12dp (bottom bar height
  // unchanged); only the trigger widens via an overflow layer 12dp
  // above/below. Button row and outside taps must not seek.
  testWidgets('seek hit zone extends above and below the track',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    final engine = _SeekEngine();
    await tester.pumpWidget(MaterialApp(
      home: PlayerPage(
        settings: settings,
        path: '/fake/movie.mp4',
        title: 'movie.mp4',
        engineOverride: engine,
      ),
    ));
    await tester.pump(const Duration(milliseconds: 100));

    final track = tester.getRect(find.byKey(const Key('seekTrack')));
    expect(track.height, 4);
    final zone = track; // trigger extends 12dp beyond the 12dp row
    // Resident bar height: 6+8 padding + seek row 12 + transport
    // row 32 + border = 59.4 (functions collapsed by default).
    expect(tester.getSize(find.byKey(const Key('bottomBar'))).height,
        closeTo(59.4, 0.1));
    // x for 75% of the track (6dp thumb inset each side).
    final x75 = zone.left + 0.75 * zone.width;

    // 16dp above the track centre: still seeks.
    await tester.tapAt(Offset(x75, track.center.dy - 16));
    await tester.pump();
    expect(engine.seeks, hasLength(1));
    expect(engine.seeks.last.inSeconds, closeTo(150, 2));

    // 16dp below the track (left of the transport buttons): seeks.
    await tester
        .tapAt(Offset(zone.left + 0.25 * zone.width, track.center.dy + 16));
    await tester.pump();
    expect(engine.seeks, hasLength(2));
    expect(engine.seeks.last.inSeconds, closeTo(50, 2));

    // Dragging starting below the track scrubs with throttled
    // preview seeks and lands at the release point. No seek on
    // pointer-down, so the drag adds previews + final, not a
    // start seek plus a release seek.
    await tester.dragFrom(
        Offset(zone.left + 0.25 * zone.width, track.center.dy + 14),
        Offset(0.5 * zone.width, 0));
    await tester.pump();
    expect(engine.seeks.length, greaterThan(2));
    expect(engine.seeks.last.inSeconds, closeTo(150, 3));
    final seeksAfterDrag = engine.seeks.length;

    // Button row below the zone: play/pause, no seek.
    await tester.tap(find.byIcon(Icons.pause));
    await tester.pump(const Duration(milliseconds: 400));
    expect(engine.playPauses, 1);
    expect(engine.seeks, hasLength(seeksAfterDrag));

    // Outside the bar (video area): no seek.
    await tester.tapAt(const Offset(195, 300));
    await tester.pump();
    expect(engine.seeks, hasLength(seeksAfterDrag));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  group('speed slider snapping', () {
    test('detents stick within 0.03, elsewhere free 0.01', () {
      expect(snapSpeedRate(1.0), 1.0);
      expect(snapSpeedRate(1.02), 1.0);
      expect(snapSpeedRate(0.73), 0.75);
      expect(snapSpeedRate(1.37), 1.37);
      expect(snapSpeedRate(1.374), 1.37);
      expect(snapSpeedRate(2.61), 2.61);
      expect(snapSpeedRate(0.1), speedMin);
      expect(snapSpeedRate(9), speedMax);
      expect(speedRateLabel(1.37), '1.37×');
      expect(speedRateLabel(1.0), '1×');
      expect(speedRateLabel(0.75), '0.75×');
    });
    test('seek delta label signed', () {
      expect(seekDeltaLabel(const Duration(seconds: 32)), '+0:32');
      expect(seekDeltaLabel(const Duration(seconds: -15)), '-0:15');
      expect(seekDeltaLabel(Duration.zero), '+0:00');
    });
  });

  testWidgets('scrub shows centre time and delta, bar unchanged',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    final engine = _SeekEngine();
    await tester.pumpWidget(MaterialApp(
      home: PlayerPage(
        settings: settings,
        path: '/fake/movie.mp4',
        title: 'movie.mp4',
        engineOverride: engine,
      ),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    final track = tester.getRect(find.byKey(const Key('seekTrack')));
    final gesture = await tester
        .startGesture(Offset(track.left + 0.75 * track.width, track.center.dy));
    await tester.pump();
    // Centre display: target / total same line, delta below.
    expect(find.byKey(const Key('scrubCenter')), findsOneWidget);
    expect(find.text('2:30 / 3:20'), findsOneWidget);
    expect(find.text('+2:30'), findsOneWidget);
    // Bottom bar did not grow a seconds strip.
    expect(tester.getSize(find.byKey(const Key('bottomBar'))).height,
        closeTo(59.4, 0.1));
    await gesture.up();
    await tester.pump();
    expect(find.byKey(const Key('scrubCenter')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('display items hide optional elements, fixed stay',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      'showPlayer_speed': false,
      'showPlayer_subtitle': false,
      'showPlayer_time': false,
      'showPlayer_decoder': false,
      'showPlayer_lock': true,
    });
    final settings = await SettingsStore.load();
    await tester.pumpWidget(MaterialApp(
      home: PlayerPage(
        settings: settings,
        path: '/fake/movie.mp4',
        title: 'movie.mp4',
        engineOverride: _SeekEngine(),
        debugStats: (
          videoLabel: '1280×720',
          fps: '30',
          hwdec: 'mediacodec',
          bitrate: null,
          droppedFrames: null,
          renderer: null,
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byIcon(Icons.closed_caption_outlined), findsNothing);
    expect(find.byKey(const Key('decoderChip')), findsNothing);
    await tester.tap(find.byKey(const Key('expandToggle')));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byIcon(Icons.lock_outline), findsOneWidget);
    expect(find.byIcon(Icons.closed_caption_outlined), findsNothing);
    // Fixed: title, seek, play/pause, prev/next, fullscreen.
    expect(find.text('movie.mp4'), findsOneWidget);
    expect(find.byKey(const Key('seekTrack')), findsOneWidget);
    expect(find.byIcon(Icons.pause), findsOneWidget);
    expect(find.byIcon(Icons.skip_previous), findsOneWidget);
    expect(find.byIcon(Icons.skip_next), findsOneWidget);
    expect(find.byIcon(Icons.fullscreen), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('speed gauge opens linear slider with detent ticks',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    await tester.pumpWidget(MaterialApp(
      home: PlayerPage(
        settings: settings,
        path: '/fake/movie.mp4',
        title: 'movie.mp4',
        engineOverride: _SeekEngine(),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byKey(const Key('expandToggle')));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    // Tap the gauge (function row, before subtitle icon).
    final subtitle = tester.getRect(find.byIcon(Icons.closed_caption_outlined));
    await tester.tapAt(Offset(subtitle.left - 16, subtitle.center.dy));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.byKey(const Key('speedSlider')), findsOneWidget);
    expect(find.text('1×'), findsOneWidget);
    for (final label in ['0.5', '0.75', '1', '1.25', '1.5', '2', '3']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    // Drag to about 1.37x on the linear track.
    final slider = tester.getRect(find.byKey(const Key('speedSlider')));
    final x = slider.left +
        8 +
        (1.37 - speedMin) / (speedMax - speedMin) * (slider.width - 16);
    await tester.dragFrom(Offset(slider.left + 20, slider.top + 11),
        Offset(x - slider.left - 20, 0));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('1.37×'), findsOneWidget);
    expect(settings.doubleOf('playbackRate', 1), closeTo(1.37, 0.001));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  // Regression (0.1.2-preview.2): external open -> back -> rapid
  // reopen crashed. Player-only exit finished the activity before
  // native teardown; engine disposal must complete BEFORE onExit
  // (which finishes the task) runs.
  testWidgets('player-only exit disposes engine before onExit', (tester) async {
    final events = <String>[];
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    await tester.pumpWidget(MaterialApp(
      home: PlayerPage(
        settings: settings,
        path: '/fake/movie.mp4',
        title: 'movie.mp4',
        engineOverride: _ExitOrderEngine(events),
        onExit: () async => events.add('onExit'),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 100));
    expect(events, ['disposeAsync', 'onExit']);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  // Frame step defaults on in the expandable function row
  // (2026-12-23 control-bar redesign): resident bar stays lean,
  // arrow expands, expanded state retained across overlay
  // hide/show and persisted.
  testWidgets('function row expands, retained across hide, frame step in it',
      (tester) async {
    for (final size in [const Size(390, 844), const Size(1280, 720)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      SharedPreferences.setMockInitialValues({});
      final settings = await SettingsStore.load();
      await tester.pumpWidget(MaterialApp(
        home: PlayerPage(
          settings: settings,
          path: '/fake/movie.mp4',
          title: 'movie.mp4',
          engineOverride: _SeekEngine(),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 100));
      // Resident: transport + fullscreen + arrow only.
      expect(find.byIcon(Icons.slow_motion_video), findsNothing,
          reason: 'collapsed at $size');
      expect(find.byIcon(Icons.closed_caption_outlined), findsNothing);
      expect(find.byKey(const Key('expandToggle')), findsOneWidget);
      await tester.tap(find.byKey(const Key('expandToggle')));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      // One frame-step icon only (enters frame-step mode).
      expect(find.byIcon(Icons.slow_motion_video), findsOneWidget,
          reason: 'frame step at $size');
      expect(find.byIcon(Icons.replay_10), findsNothing);
      expect(find.byIcon(Icons.forward_10), findsNothing);
      // Expand arrow left of fullscreen; fullscreen rightmost.
      final fsC = tester.getCenter(find.byIcon(Icons.fullscreen));
      final arC = tester.getCenter(find.byKey(const Key('expandToggle')));
      expect(fsC.dx - arC.dx, closeTo(32, 0.5), reason: 'arrow order $size');
      expect(settings.boolOf('playerBarExpanded', false), isTrue);
      // Hide overlay (tap video), wake it: still expanded.
      await tester.tapAt(Offset(size.width / 2, size.height / 3));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tapAt(Offset(size.width / 2, size.height / 3));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('functionRow')), findsOneWidget,
          reason: 'expanded retained at $size');
      expect(find.byIcon(Icons.slow_motion_video), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 100));
    }
    addTearDown(tester.view.reset);
  });

  test('double tap action by platform and zone', () {
    DoubleTapAction a(bool win, double dx, {bool zoomed = false}) =>
        doubleTapAction(isWindows: win, dx: dx, width: 1000, zoomed: zoomed);
    expect(a(false, 500), DoubleTapAction.playPause); // phone centre
    expect(a(false, 100), DoubleTapAction.seekBack);
    expect(a(false, 900), DoubleTapAction.seekForward);
    expect(a(true, 100), DoubleTapAction.playPause); // Windows anywhere
    expect(a(true, 900), DoubleTapAction.playPause);
    expect(a(false, 500, zoomed: true), DoubleTapAction.resetZoom);
    expect(a(false, 100, zoomed: true), DoubleTapAction.seekBack);
  });

  testWidgets('frame-step mode: bars hidden, arrows only, rapid taps',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'showPlayer_screenshot': true});
    final settings = await SettingsStore.load();
    final engine = _SeekEngine();
    await tester.pumpWidget(MaterialApp(
      home: PlayerPage(
        settings: settings,
        path: '/fake/movie.mp4',
        title: 'movie.mp4',
        engineOverride: engine,
      ),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byKey(const Key('expandToggle')));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.tap(find.byIcon(Icons.slow_motion_video));
    await tester.pump(const Duration(milliseconds: 300));
    // Whole bar/top gone; only arrows + screenshot between them.
    expect(find.byKey(const Key('bottomBar')), findsNothing);
    expect(find.byKey(const Key('seekTrack')), findsNothing);
    expect(find.byKey(const Key('frameStepArrows')), findsOneWidget);
    final prev = tester.getCenter(find.byKey(const Key('frameStep-上一幀')));
    final shot = tester.getCenter(find.byKey(const Key('frameStep-截圖')));
    final next = tester.getCenter(find.byKey(const Key('frameStep-下一幀')));
    expect(prev.dx, lessThan(shot.dx));
    expect(shot.dx, lessThan(next.dx));
    // Rapid taps: five next, two prev — each exactly one frame.
    for (var i = 0; i < 5; i++) {
      await tester.tap(find.byKey(const Key('frameStep-下一幀')));
    }
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byKey(const Key('frameStep-上一幀')));
    }
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(engine.frameSteps, [true, true, true, true, true, false, false]);
    // Arrow keys step frames in the mode (Windows), not seek.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(engine.frameSteps.sublist(7), [true, false]);
    expect(engine.seeks, isEmpty, reason: 'frame step never seeks');
    // Tap elsewhere exits, control bar returns.
    await tester.tapAt(const Offset(195, 300));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('frameStepArrows')), findsNothing);
    expect(find.byKey(const Key('bottomBar')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('arrow keys seek by configured seconds', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'seekStepSeconds': 25.0});
    final settings = await SettingsStore.load();
    final engine = _SeekEngine();
    await tester.pumpWidget(MaterialApp(
      home: PlayerPage(
        settings: settings,
        path: '/fake/movie.mp4',
        title: 'movie.mp4',
        engineOverride: engine,
      ),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    // Snapshot position stays 0 in the fake; the second step
    // accumulates from the pending target: +25 then back to 0.
    expect(engine.seeks, [const Duration(seconds: 25), Duration.zero]);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('keys work after focus is stolen by a button', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    final engine = _SeekEngine();
    await tester.pumpWidget(MaterialApp(
      home: PlayerPage(
        settings: settings,
        path: '/fake/movie.mp4',
        title: 'movie.mp4',
        engineOverride: engine,
      ),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    // Clicking a control steals focus from the player Focus node;
    // shortcuts used to die from then on (Windows report).
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(engine.playPauses, 1);
    expect(engine.seeks, [const Duration(seconds: 10)]);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
    // Handler removed on dispose: keys no longer reach the engine.
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(engine.playPauses, 1);
  });

  // Renderer name is not a permanent player chip (2026-12-23);
  // it lives in the decoder panel.
  testWidgets('gpu-next label only in decoder panel, not top bar',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    await tester.pumpWidget(MaterialApp(
      home: PlayerPage(
        settings: settings,
        path: '/fake/movie.mp4',
        title: 'movie.mp4',
        engineOverride: _SeekEngine(),
        debugStats: (
          videoLabel: '3840×2160',
          fps: '30',
          hwdec: 'd3d11va',
          bitrate: null,
          droppedFrames: 0,
          renderer: 'gpu-next · vulkan',
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('gpu-next'), findsNothing);
    expect(find.byKey(const Key('decoderChip')), findsOneWidget);
    await tester.tap(find.byKey(const Key('decoderChip')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('渲染器 gpu-next · vulkan'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });
}
