import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wei_modern_player/main.dart';
import 'package:wei_modern_player/player/player_engine.dart';
import 'package:wei_modern_player/settings_store.dart';

/// Fake libmpv engine for the settings->player sequence test.
class _SeqEngine extends PlayerEngine {
  final _snapshot = ValueNotifier(const EngineSnapshot(
    playing: true,
    duration: Duration(seconds: 600),
    position: Duration(seconds: 10),
    videoWidth: 1280,
    videoHeight: 720,
  ));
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
  Future<void> seek(Duration position, {bool exact = false}) async {}
  @override
  Future<bool> frameStep({required bool forward}) async => true;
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
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('app shows library, remote and history, no tooltips', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    await tester.pumpWidget(WmpApp(settings: settings));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('媒體庫'), findsWidgets);
    expect(find.byIcon(Icons.cloud_outlined), findsWidgets);
    expect(find.byIcon(Icons.history), findsWidgets);
    // Turning remote off removes its tab completely.
    settings.remoteEnabled = false;
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byIcon(Icons.cloud_outlined), findsNothing);
    settings.remoteEnabled = true;
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byIcon(Icons.cloud_outlined), findsWidgets);
    // NavigationDestination labels become internal Tooltip messages;
    // the theme suppresses display (manual trigger, 365-day wait).
    for (final w in tester.widgetList<Tooltip>(find.byType(Tooltip))) {
      expect(w.message ?? '', isIn(['', '媒體庫', '遠端', '紀錄']));
    }
  });

  testWidgets('settings has categories, no tooltip', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    await tester
        .pumpWidget(MaterialApp(home: SettingsPage(settings: settings)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('外觀'), findsWidgets);
    for (final w in tester.widgetList<Tooltip>(find.byType(Tooltip))) {
      expect(w.message ?? '', isEmpty);
    }
  });

  testWidgets('history page pumps without layout error', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    await tester.pumpWidget(MaterialApp(home: HistoryPage(settings: settings)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('紀錄'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('history entry delete with undo, and delete-all entry',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'recentFiles': [
        'content://media/external/video/Alpha.mkv',
        'content://media/external/video/Beta.mkv',
      ],
      'resumePositions': ['content://media/external/video/Alpha.mkv|42'],
      'resumeDurations': ['content://media/external/video/Alpha.mkv|100'],
    });
    final settings = await SettingsStore.load();
    await tester.pumpWidget(MaterialApp(home: HistoryPage(settings: settings)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('全部刪除'), findsOneWidget);
    expect(find.byIcon(Icons.delete_outline), findsNWidgets(2));
    await tester.tap(find.byKey(
        const Key('historyDelete:content://media/external/video/Alpha.mkv')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(settings.recentFiles, ['content://media/external/video/Beta.mkv']);
    expect(settings.resumePositions, isEmpty);
    expect(find.text('已刪除紀錄'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text('復原'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(
        settings.recentFiles.first, 'content://media/external/video/Alpha.mkv');
    expect(settings.resumePositions.values, [42]);
    expect(tester.takeException(), isNull);
  });

  // Regression (2026-12-23): tapping an optional switch in
  // Settings > 播放器顯示 threw the user back to a page showing
  // only the fixed section; they had to go back and re-enter.
  // The toggle must stay on the same page, keep the scroll
  // position, and keep the optional list visible.
  testWidgets('player display toggle stays on page, list does not jump',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    await tester
        .pumpWidget(MaterialApp(home: SettingsPage(settings: settings)));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('播放器顯示'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('固定顯示（不可關）'), findsOneWidget);
    // Scroll the optional section into view and toggle 倍速.
    await tester.scrollUntilVisible(find.text('倍速'), 120);
    await tester.pump(const Duration(milliseconds: 300));
    final listState =
        tester.state<ScrollableState>(find.byType(Scrollable).last);
    final offsetBefore = listState.position.pixels;
    expect(offsetBefore, greaterThan(0));
    final row = find.ancestor(of: find.text('倍速'), matching: find.byType(Card));
    await tester.tap(find.descendant(of: row, matching: find.byType(Switch)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    // Still on 播放器顯示, optional rows still there, no jump.
    expect(find.text('播放器顯示'), findsWidgets);
    // Optional rows still there (the section title itself is
    // scrolled off and recycled by the lazy list).
    expect(find.text('倍速'), findsOneWidget);
    expect(find.text('字幕'), findsOneWidget);
    expect(settings.showPlayerItem(PlayerDisplayItem.speed), isFalse);
    expect(listState.position.pixels, closeTo(offsetBefore, 1));
  });

  // Regression (2026-12-23): toggle frame-step display in
  // Settings, go back, tap the first video -> screen froze
  // before the player fully opened, restart required. Same
  // source as the settings jump: duplicate sibling keys broke
  // sliver matching on the settings rebuild. The whole sequence
  // must open the player cleanly with frame-step buttons shown.
  testWidgets('toggle frame step in settings, then open player',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'showPlayer_frameStep': false});
    final settings = await SettingsStore.load();
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Column(children: [
            TextButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => SettingsPage(settings: settings))),
              child: const Text('openSettings'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => PlayerPage(
                        settings: settings,
                        path: '/fake/movie.mp4',
                        title: 'movie.mp4',
                        engineOverride: _SeqEngine(),
                      ))),
              child: const Text('openPlayer'),
            ),
          ]),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('openSettings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('播放器顯示'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('逐幀'), 120);
    await tester.pump(const Duration(milliseconds: 300));
    final row = find.ancestor(of: find.text('逐幀'), matching: find.byType(Card));
    await tester.tap(find.descendant(of: row, matching: find.byType(Switch)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    expect(settings.showPlayerItem(PlayerDisplayItem.frameStep), isTrue);
    // Back to category list, back home, open the player.
    await tester.tap(find.byIcon(Icons.arrow_back_ios_new));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('openPlayer'));
    // Player must finish opening (transition + first frames),
    // not freeze halfway.
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('expandToggle')));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    // Single frame-step icon enters frame-step mode.
    expect(find.byIcon(Icons.slow_motion_video), findsOneWidget);
    await tester.tap(find.byIcon(Icons.slow_motion_video));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('frameStepArrows')), findsOneWidget);
    expect(find.byKey(const Key('bottomBar')), findsNothing);
    await tester.tap(find.byKey(const Key('frameStep-下一幀')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });
}
