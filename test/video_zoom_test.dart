import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wei_modern_player/player_engine.dart';
import 'package:wei_modern_player/player_page.dart';
import 'package:wei_modern_player/portrait_crop.dart';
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
  Future<void> open(String path) async {}
  @override
  Future<void> play() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> playOrPause() async {}
  @override
  Future<void> seek(Duration position) async => seeks.add(position);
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
    test('fill scale: landscape video in portrait phone', () {
      // 16:9 in 390x844: cover needs (16/9)/(390/844) = 3.85x.
      expect(fillZoomScale(videoAspect: 16 / 9, viewport: vp),
          closeTo(3.85, 0.01));
      // Matching aspect: no zoom.
      expect(fillZoomScale(videoAspect: 390 / 844, viewport: vp), 1);
      // Portrait content (cropped) in portrait phone: mild fill.
      expect(fillZoomScale(videoAspect: 384 / 720, viewport: vp),
          closeTo(1.15, 0.01));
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
      expect((const Offset(195, 422) - r.offset) / 2,
          const Offset(195, 422));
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

  testWidgets('double-tap centre toggles fill, sides keep seek',
      (tester) async {
    final engine = await pumpPlayer(tester);
    // Centre double tap: fill zoom transform appears, no seek.
    await tester.tapAt(const Offset(195, 422));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(const Offset(195, 422));
    await tester.pump(const Duration(milliseconds: 400));
    expect(engine.seeks, isEmpty);
    expect(videoTransforms(tester), hasLength(1));
    expect(videoTransforms(tester).single.transform.storage[0],
        closeTo(3.85, 0.05));
    expect(find.text('3.8×'), findsOneWidget);
    // Centre again: back to fit, transform gone.
    await tester.tapAt(const Offset(195, 422));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(const Offset(195, 422));
    await tester.pump(const Duration(milliseconds: 400));
    expect(videoTransforms(tester), isEmpty);
    expect(engine.seeks, isEmpty);
    // Side double tap still seeks +10s, no zoom.
    await tester.tapAt(const Offset(350, 422));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(const Offset(350, 422));
    await tester.pump(const Duration(milliseconds: 400));
    expect(engine.seeks, [const Duration(seconds: 110)]);
    expect(videoTransforms(tester), isEmpty);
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
    expect(videoTransforms(tester).single.transform.storage[0],
        closeTo(2, 0.05));
    await g1.up();
    await g2.up();
    await tester.pump(const Duration(milliseconds: 100));
    expect(engine.seeks, isEmpty);
    // One-finger drag while zoomed pans (offset changes), no seek.
    final before =
        videoTransforms(tester).single.transform.storage[12];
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

  testWidgets('zoom composes outside portrait crop transform',
      (tester) async {
    PortraitCropDiag.reset();
    await pumpPlayer(tester, prefs: {
      'portraitCropCacheV3':
          encodeCropCache({'/fake/movie.mp4': '448,0,384,720,1280,720'}),
    });
    await tester.pump(const Duration(milliseconds: 600));
    // Crop transform only.
    expect(videoTransforms(tester), hasLength(1));
    // Double-tap centre: fill on cropped aspect adds outer zoom.
    await tester.tapAt(const Offset(195, 422));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(const Offset(195, 422));
    await tester.pump(const Duration(milliseconds: 400));
    final ts = videoTransforms(tester);
    expect(ts, hasLength(2));
    // Ancestor list is outermost-first: zoom scale ~1.15 (fill of
    // cropped portrait), inner crop scale larger.
    final scales = ts.map((t) => t.transform.storage[0]).toList();
    expect(scales, contains(closeTo(1.15, 0.05)));
    await tester.pumpWidget(const SizedBox.shrink());
    PortraitCropDiag.reset();
  });
}
