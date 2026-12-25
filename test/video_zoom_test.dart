import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wei_modern_player/player/player_engine.dart';
import 'package:wei_modern_player/player/player_page.dart';
import 'package:wei_modern_player/settings_store.dart';
import 'package:wei_modern_player/video_zoom.dart';

class _ZoomEngine extends PlayerEngine {
  final _snapshot = ValueNotifier(const EngineSnapshot(
    playing: true,
    duration: Duration(seconds: 600),
    position: Duration(seconds: 100),
    videoWidth: 1280,
    videoHeight: 720,
  ));
  final seeks = <Duration>[];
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
  Future<void> open(String path, {Map<String, String> httpHeaders = const {}}) async {}
  @override
  Future<void> play() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> playOrPause() async {}
  @override
  Future<void> seek(Duration position, {bool exact = false}) async => seeks.add(position);
  @override
  Future<void> setRate(double rate) async {}
  @override
  Future<void> setVolume(double volume100) async {}
  @override
  Widget buildVideo({required BoxFit fit}) =>
      const SizedBox.expand(key: Key('fakeVideo'));
  @override
  void dispose() {}
}

void main() {
  group('zoom math', () {
    const vp = Size(390, 844);
    test('clamp 1..4', () {
      expect(clampZoom(0.5), 1);
      expect(clampZoom(9), 4);
      expect(clampZoom(2), 2);
    });
    test('focal point stays pinned', () {
      const focal = Offset(100, 200);
      final off = zoomOffsetAround(
          offset: Offset.zero, oldScale: 1, newScale: 2, focal: focal);
      // Content point at focal: (focal - off) / scale == focal.
      expect((focal - off) / 2, focal);
    });
    test('pan clamped to surface edge, scale 1 pinned', () {
      expect(
          clampZoomOffset(
              offset: const Offset(50, -9999), scale: 2, viewport: vp),
          const Offset(0, -844));
      expect(
          clampZoomOffset(
              offset: const Offset(-10, -10), scale: 1, viewport: vp),
          Offset.zero);
    });
    test('pinch is linear: scale = start x distance ratio, no steps', () {
      double at(double startScale, double distance) => pinchZoom(
            startScale: startScale,
            startOffset: Offset.zero,
            startFocal: const Offset(195, 422),
            startDistance: 100,
            focal: const Offset(195, 422),
            distance: distance,
            viewport: vp,
          ).scale;
      // Intermediate values land exactly on the ratio, not on
      // fixed detents.
      expect(at(1, 110), closeTo(1.10, 1e-9));
      expect(at(1, 137), closeTo(1.37, 1e-9));
      expect(at(1, 163), closeTo(1.63, 1e-9));
      expect(at(1.3, 121), closeTo(1.573, 1e-9));
      expect(at(2.5, 83), closeTo(2.075, 1e-9));
      // Near 1x there is no snap: 1.03 stays 1.03 and counts as
      // zoomed; only the 1..4 bounds clamp.
      expect(at(1, 103), closeTo(1.03, 1e-9));
      expect(isZoomed(1.03), isTrue);
      expect(isZoomed(1), isFalse);
      expect(at(1, 90), 1);
    });
    test('wheel zoom is continuous with delta and accumulates', () {
      final small = wheelZoomScale(scale: 1, scrollDeltaY: -10);
      final mid = wheelZoomScale(scale: 1, scrollDeltaY: -50);
      final notch = wheelZoomScale(scale: 1, scrollDeltaY: -120);
      expect(small, greaterThan(1));
      expect(small, lessThan(mid));
      expect(mid, lessThan(notch));
      expect(notch, lessThan(1.15)); // one notch is a small step
      // Two half deltas equal one full delta (linear accumulation).
      final twice = wheelZoomScale(
          scale: wheelZoomScale(scale: 1, scrollDeltaY: -60),
          scrollDeltaY: -60);
      expect(twice, closeTo(notch, 1e-9));
      // Zooming back out by the same delta returns to ~1, no snap.
      expect(wheelZoomScale(scale: notch, scrollDeltaY: 120), closeTo(1, 1e-9));
      expect(zoomHintLabel(1.37), '1.37×');
    });
    test('fitted video size contain/cover, unknown falls back', () {
      const view = Size(1280, 720);
      expect(
          fittedVideoSize(
              viewport: view, video: const Size(640, 480), cover: false),
          const Size(960, 720));
      expect(
          fittedVideoSize(
              viewport: view, video: const Size(640, 480), cover: true),
          const Size(1280, 960));
      expect(fittedVideoSize(viewport: view, video: Size.zero, cover: false),
          view);
    });
    test('mpv conversion: log2 zoom, centred pan zero', () {
      const view = Size(1280, 720);
      const fitted = Size(960, 720); // 4:3 in 16:9 window
      final one = mpvZoomPan(
          scale: 1, offset: Offset.zero, viewport: view, fitted: fitted);
      expect(one.zoom, 0);
      expect(one.panX, 0);
      expect(one.panY, 0);
      final two = mpvZoomPan(
          scale: 2,
          offset: const Offset(-640, -360),
          viewport: view,
          fitted: fitted);
      expect(two.zoom, closeTo(1, 1e-9));
      expect(two.panX, closeTo(0, 1e-9));
      expect(two.panY, closeTo(0, 1e-9));
      expect(
          mpvZoomPan(
                  scale: 4,
                  offset: const Offset(-1920, -1080),
                  viewport: view,
                  fitted: fitted)
              .zoom,
          closeTo(2, 1e-9));
      expect(
          mpvZoomPan(
                  scale: 1.37,
                  offset: Offset.zero,
                  viewport: view,
                  fitted: fitted)
              .zoom,
          closeTo(0.454, 0.001));
    });
    test('mpv pan matches Flutter top-left and drag delta', () {
      const view = Size(1280, 720);
      const fitted = Size(1280, 720);
      // Zoom 2 pinned at top-left (offset 0): pan shifts right
      // by a quarter of the scaled width.
      final corner = mpvZoomPan(
          scale: 2, offset: Offset.zero, viewport: view, fitted: fitted);
      expect(corner.panX, closeTo(0.25, 1e-9));
      expect(corner.panY, closeTo(0.25, 1e-9));
      // Dragging 128px right at 2x adds 128 / (2*1280) to pan.
      final dragged = mpvZoomPan(
          scale: 2,
          offset: const Offset(-512, -360),
          viewport: view,
          fitted: fitted);
      final centred = mpvZoomPan(
          scale: 2,
          offset: const Offset(-640, -360),
          viewport: view,
          fitted: fitted);
      expect(dragged.panX - centred.panX, closeTo(128 / 2560, 1e-9));
      // Crop identity: zoom into right half (centre 0.75) gives
      // pan = 0.5 - 0.75 = -0.25.
      final crop = mpvZoomPan(
          scale: 2,
          offset: const Offset(-1280, -360),
          viewport: view,
          fitted: fitted);
      expect(crop.panX, closeTo(-0.25, 1e-9));
    });
    test('pinch scales from distance, focal pinned, clamped', () {
      final r = pinchZoom(
        startScale: 1,
        startOffset: Offset.zero,
        startFocal: const Offset(195, 422),
        startDistance: 100,
        focal: const Offset(195, 422),
        distance: 200,
        viewport: vp,
      );
      expect(r.scale, 2);
      expect((const Offset(195, 422) - r.offset) / 2, const Offset(195, 422));
      final capped = pinchZoom(
        startScale: 3,
        startOffset: const Offset(-100, -100),
        startFocal: const Offset(195, 422),
        startDistance: 100,
        focal: const Offset(195, 422),
        distance: 400,
        viewport: vp,
      );
      expect(capped.scale, 4);
    });
  });

  TestWidgetsFlutterBinding.ensureInitialized();

  Future<_ZoomEngine> pumpPlayer(WidgetTester tester,
      {Map<String, Object> prefs = const {}}) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(prefs);
    final settings = await SettingsStore.load();
    final engine = _ZoomEngine();
    await tester.pumpWidget(MaterialApp(
      home: PlayerPage(
        settings: settings,
        path: '/fake/movie.mp4',
        title: 'movie.mp4',
        engineOverride: engine,
      ),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    return engine;
  }

  List<Transform> videoTransforms(WidgetTester tester) => tester
      .widgetList<Transform>(find.ancestor(
          of: find.byKey(const Key('fakeVideo')),
          matching: find.byType(Transform)))
      .toList();

  testWidgets('double-tap centre: no fixed fill jump, resets when zoomed',
      (tester) async {
    final engine = await pumpPlayer(tester);
    Future<void> doubleTapAt(Offset at) async {
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 400));
    }

    // Centre double tap at 1x: nothing happens, no fixed fill
    // scale, no seek.
    await doubleTapAt(const Offset(195, 422));
    expect(engine.seeks, isEmpty);
    expect(videoTransforms(tester), isEmpty);
    // Pinch to a non-detent 1.37x (distance 100 -> 137).
    final g1 = await tester.createGesture(pointer: 1);
    final g2 = await tester.createGesture(pointer: 2);
    await g1.down(const Offset(145, 422));
    await g2.down(const Offset(245, 422));
    await g1.moveTo(const Offset(126.5, 422));
    await g2.moveTo(const Offset(263.5, 422));
    await tester.pump();
    expect(videoTransforms(tester).single.transform.storage[0],
        closeTo(1.37, 0.01));
    expect(find.text('1.37×'), findsOneWidget);
    await g1.up();
    await g2.up();
    await tester.pump(const Duration(milliseconds: 100));
    // No snap-back on release: still 1.37x.
    expect(videoTransforms(tester).single.transform.storage[0],
        closeTo(1.37, 0.01));
    // Centre double tap now resets to 1x.
    await doubleTapAt(const Offset(195, 422));
    expect(videoTransforms(tester), isEmpty);
    expect(engine.seeks, isEmpty);
    // Side double tap still seeks +10s, no zoom.
    await doubleTapAt(const Offset(350, 422));
    expect(engine.seeks, [const Duration(seconds: 110)]);
    expect(videoTransforms(tester), isEmpty);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('pinch zooms without seek; pan while zoomed, no seek',
      (tester) async {
    final engine = await pumpPlayer(tester);
    final g1 = await tester.createGesture(pointer: 1);
    final g2 = await tester.createGesture(pointer: 2);
    await g1.down(const Offset(145, 422));
    await g2.down(const Offset(245, 422));
    await g1.moveTo(const Offset(95, 422));
    await g2.moveTo(const Offset(295, 422));
    await tester.pump();
    expect(videoTransforms(tester), hasLength(1));
    expect(
        videoTransforms(tester).single.transform.storage[0], closeTo(2, 0.05));
    await g1.up();
    await g2.up();
    await tester.pump(const Duration(milliseconds: 100));
    expect(engine.seeks, isEmpty);
    // One-finger drag while zoomed pans (offset changes), no seek.
    final before = videoTransforms(tester).single.transform.storage[12];
    final g3 = await tester.createGesture(pointer: 3);
    await g3.down(const Offset(195, 422));
    await g3.moveBy(const Offset(-60, 0));
    await tester.pump();
    await g3.up();
    await tester.pump(const Duration(milliseconds: 100));
    final after = videoTransforms(tester).single.transform.storage[12];
    expect(after, lessThan(before));
    expect(engine.seeks, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
