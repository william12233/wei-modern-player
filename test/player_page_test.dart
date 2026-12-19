import 'dart:async';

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
}
