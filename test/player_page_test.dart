import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wei_modern_player/player_engine.dart';
import 'package:wei_modern_player/player_page.dart';
import 'package:wei_modern_player/portrait_crop.dart';
import 'package:wei_modern_player/settings_store.dart';


/// Engine whose open() never completes: detection scheduling must
/// not wait for it (preview.32 diagnostics stayed at attempts 0).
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
  Future<void> open(String path) => Completer<void>().future;
  @override
  Future<void> play() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> playOrPause() async {}
  @override
  Future<void> seek(Duration position) async {}
  @override
  Future<void> setRate(double rate) async {}
  @override
  Future<void> setVolume(double volume100) async {}
  @override
  Widget buildVideo({required BoxFit fit}) => const SizedBox.expand();
  @override
  void dispose() {}
}

/// Engine with known snapshot dimensions but no libmpv videoParams
/// stream (the native-engine shape, and libmpv files whose dw/dh
/// never arrive): crop display must not depend on videoParams.
class _CropEngine extends _HangingOpenEngine {
  _CropEngine()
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
  Future<void> open(String path) async {}
  @override
  Widget buildVideo({required BoxFit fit}) =>
      const SizedBox.expand(key: Key('fakeVideo'));
}

/// Engine recording seeks / play-pause for seek-bar hit-zone tests.
class _SeekEngine extends _HangingOpenEngine {
  final seeks = <Duration>[];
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
  Future<void> open(String path) async {}
  @override
  Future<void> seek(Duration position) async => seeks.add(position);
  @override
  Future<void> playOrPause() async => playPauses++;
  @override
  Widget buildVideo({required BoxFit fit}) =>
      const SizedBox.expand(key: Key('fakeVideo'));
}

/// Engine recording teardown order for player-only exit.
class _ExitOrderEngine extends _CropEngine {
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
  });

  group('preferred orientations', () {
    test('applied crop holds portrait, fullscreen included', () {
      for (final fullscreen in [false, true]) {
        expect(
          preferredOrientationsFor(
              cropApplied: true,
              fullscreen: fullscreen,
              landscapeVideo: true),
          [DeviceOrientation.portraitUp],
        );
      }
    });
    test('plain landscape fullscreen rotates, manual off restores it', () {
      expect(
        preferredOrientationsFor(
            cropApplied: false, fullscreen: true, landscapeVideo: true),
        [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight],
      );
      expect(
        preferredOrientationsFor(
            cropApplied: false, fullscreen: false, landscapeVideo: true),
        DeviceOrientation.values,
      );
      expect(
        preferredOrientationsFor(
            cropApplied: false, fullscreen: true, landscapeVideo: false),
        DeviceOrientation.values,
      );
    });
  });

  TestWidgetsFlutterBinding.ensureInitialized();

  // Regression (preview.18-20 white/frozen player): overlay bars return
  // Positioned, which must be a direct Stack child. Wrapping them in
  // RepaintBoundary threw a ParentData error and blanked the page.
  testWidgets('Positioned overlay must be direct Stack child',
      (tester) async {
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

  testWidgets('crop attempt counted even if open() never completes',
      (tester) async {
    PortraitCropDiag.reset();
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    await tester.pumpWidget(MaterialApp(
      home: PlayerPage(
        settings: settings,
        path: '/fake/movie.mp4',
        title: 'movie.mp4',
        engineOverride: _HangingOpenEngine(),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    expect(PortraitCropDiag.attempts, 1);
    expect(PortraitCropDiag.last, contains('已排程偵測'));
    // Persisted for About after a process restart.
    expect(settings.stringOf('portraitCropDiag', ''), isNotEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
    PortraitCropDiag.reset();
  });

  // Regression (preview.33): diagnostics said attempts 1 / applied 1
  // but the picture stayed landscape. The display surface gated the
  // transform on _canvasW, which only the libmpv videoParams stream
  // sets; a cached crop (whose canvas was discarded) applied and
  // counted while the surface silently stayed plain.
  testWidgets('applied crop renders portrait transform without videoParams',
      (tester) async {
    PortraitCropDiag.reset();
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      'portraitCropCacheV3':
          encodeCropCache({'/fake/movie.mp4': '448,0,384,720,1280,720'}),
    });
    final settings = await SettingsStore.load();
    await tester.pumpWidget(MaterialApp(
      home: PlayerPage(
        settings: settings,
        path: '/fake/movie.mp4',
        title: 'movie.mp4',
        engineOverride: _CropEngine(),
        debugStats: (
          videoLabel: '1280×720',
          fps: '30',
          hwdec: 'mediacodec',
          bitrate: null,
          droppedFrames: null,
          canvasW: 1280,
          canvasH: 720,
        ),
      ),
    ));
    // Cached-crop timer (400ms) applies the crop.
    await tester.pump(const Duration(milliseconds: 600));
    expect(PortraitCropDiag.applied, 1);
    final transform = tester.widget<Transform>(
        find.ancestor(
            of: find.byKey(const Key('fakeVideo')),
            matching: find.byType(Transform))
            .first);
    // Content rect (448..832 of 1280 canvas, contain-fitted into the
    // 390-wide viewport) must map to the full viewport width, i.e.
    // portrait content fills the phone width with bars clipped.
    const fit = 390 / 1280;
    final m = transform.transform.storage;
    double mapX(double x, double y) => m[0] * x + m[4] * y + m[12];
    final left = mapX(448 * fit, 422);
    final right = mapX(832 * fit, 422);
    expect(left, closeTo(0, 1));
    expect(right, closeTo(390, 1));
    // Displayed content width ≈ screen width (not a small strip in
    // the middle), height follows the portrait content ratio.
    expect(right - left, closeTo(390, 1));
    double mapY(double x, double y) => m[1] * x + m[5] * y + m[13];
    const contentTop = (844 - 720 * fit) / 2;
    final shownH = mapY(195, contentTop + 720 * fit) - mapY(195, contentTop);
    expect(shownH, closeTo(390 * 720 / 384, 8));
    expect(shownH, greaterThan(right - left)); // upright, taller than wide
    // Manual off restores the plain landscape surface, via the
    // top-right decoder chip (no quality entry on the player).
    expect(find.byIcon(Icons.image_outlined), findsNothing);
    await tester.tap(find.byKey(const Key('decoderChip')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('解碼'), findsOneWidget);
    expect(find.text('畫質調整在「設定」裡'), findsOneWidget);
    await tester.tap(find.byType(Switch).last);
    await tester.pump(const Duration(milliseconds: 600));
    expect(
        find.ancestor(
            of: find.byKey(const Key('fakeVideo')),
            matching: find.byType(Transform)),
        findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
    PortraitCropDiag.reset();
  });

  // Seek bar: layout row stays the original 12dp (bottom bar height
  // unchanged); only the trigger widens via an overflow layer 12dp
  // above/below. Button row and outside taps must not seek.
  testWidgets('seek hit zone extends above and below the track',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'autoCropPortrait': false});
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
    // Bottom bar layout height identical to pre-widening: padding
    // 6+8 padding + seek row 12 + button row 32 + border = 59.4.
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
    await tester.tapAt(
        Offset(zone.left + 0.25 * zone.width, track.center.dy + 16));
    await tester.pump();
    expect(engine.seeks, hasLength(2));
    expect(engine.seeks.last.inSeconds, closeTo(50, 2));

    // Dragging starting below the track scrubs and seeks on release.
    await tester.dragFrom(
        Offset(zone.left + 0.25 * zone.width,
            track.center.dy + 14),
        Offset(0.5 * zone.width, 0));
    await tester.pump();
    // Pointer-down seek at drag start + release seek at drag end.
    expect(engine.seeks, hasLength(4));
    expect(engine.seeks.last.inSeconds, closeTo(150, 3));

    // Button row below the zone: play/pause, no seek.
    await tester.tap(find.byIcon(Icons.pause));
    await tester.pump(const Duration(milliseconds: 400));
    expect(engine.playPauses, 1);
    expect(engine.seeks, hasLength(4));

    // Outside the bar (video area): no seek.
    await tester.tapAt(const Offset(195, 300));
    await tester.pump();
    expect(engine.seeks, hasLength(4));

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
    SharedPreferences.setMockInitialValues({'autoCropPortrait': false});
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
    final gesture = await tester.startGesture(
        Offset(track.left + 0.75 * track.width, track.center.dy));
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
      'autoCropPortrait': false,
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
          canvasW: 1280,
          canvasH: 720,
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byIcon(Icons.closed_caption_outlined), findsNothing);
    expect(find.byKey(const Key('decoderChip')), findsNothing);
    expect(find.byIcon(Icons.lock_outline), findsOneWidget);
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
    SharedPreferences.setMockInitialValues({'autoCropPortrait': false});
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
    // Tap the gauge (right group, before subtitle icon).
    final subtitle = tester.getRect(
        find.byIcon(Icons.closed_caption_outlined));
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
    await tester.dragFrom(
        Offset(slider.left + 20, slider.top + 11),
        Offset(x - slider.left - 20, 0));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('1.37×'), findsOneWidget);
    expect(settings.doubleOf('playbackRate', 1), closeTo(1.37, 0.001));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('crop not attempted for audio or when setting off',
      (tester) async {
    for (final (path, prefs) in [
      ('/fake/song.mp3', <String, Object>{}),
      ('/fake/movie.mp4', <String, Object>{'autoCropPortrait': false}),
    ]) {
      PortraitCropDiag.reset();
      SharedPreferences.setMockInitialValues(prefs);
      final settings = await SettingsStore.load();
      await tester.pumpWidget(MaterialApp(
        home: PlayerPage(
          settings: settings,
          path: path,
          title: path,
          engineOverride: _HangingOpenEngine(),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 100));
      expect(PortraitCropDiag.attempts, 0, reason: path);
      expect(PortraitCropDiag.last, startsWith('未偵測'), reason: path);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 100));
    }
    PortraitCropDiag.reset();
  });

  // Regression (0.1.2-preview.2): external open -> back -> rapid
  // reopen crashed. Player-only exit finished the activity before
  // native teardown; engine disposal must complete BEFORE onExit
  // (which finishes the task) runs.
  testWidgets('player-only exit disposes engine before onExit',
      (tester) async {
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
}
