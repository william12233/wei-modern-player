// UI self-check: render every main surface at phone size with fake
// data, assert the user's settled UI rules programmatically, and
// write screenshots + a contact sheet for visual review.
//
// Run: tool/ui_self_check.sh   (or: flutter test test/ui_self_check_test.dart)
// Output: build/ui-self-check/ (override with WMP_UI_CHECK_DIR).
// CI runs this in the check job before packaging and uploads the
// contact sheet as an artifact.
//
// Rules asserted on every surface:
// - no layout overflow / exception
// - no tooltips (nav labels are internal only, theme suppresses)
// - no checkmark icons on selected options
// - no pill/capsule shapes (corner radius <= 16, no Stadium/Circle)
// - switches on a page share one right edge
// - settings option rows: concentric corners (inner radius =
//   card radius - inset) and uniform top/bottom/right gaps
// - "?" help icons only on allowlisted technical rows
// - video previews are true 16:9
// - library/settings row heights stay compact (mpvEx density)
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wei_modern_player/tools/crop_export.dart';
import 'package:wei_modern_player/tools/crop_page.dart';
import 'package:wei_modern_player/tools/duplicate_check.dart';
import 'package:wei_modern_player/tools/duplicate_page.dart';
import 'package:wei_modern_player/main.dart';
import 'package:wei_modern_player/player/player_engine.dart';
import 'package:wei_modern_player/remote/remote_page.dart';
import 'package:wei_modern_player/remote/webdav_store.dart';
import 'package:wei_modern_player/settings_store.dart';
import 'package:wei_modern_player/update_service.dart';

const _phone = Size(390, 844);

/// Rows allowed to carry a "?" help icon: technical choices that
/// genuinely need explaining. Obvious settings (system volume,
/// background play, ...) must never appear here.
const _helpAllowlist = {
  '播放引擎',
  '渲染器',
  '畫質預設',
  '解碼方式',
  '縮放演算法',
  'HDR 色調映射',
  '零拷貝硬解',
  '去色帶',
  '補幀',
};

final _shots = <({String label, ui.Image image})>[];
late Directory _root;
late Directory _thumbDir;
late Map<String, Object> _prefs;
late List<String> _allVideos;

Future<void> _loadFonts() async {
  Future<void> load(String family, List<String> paths) async {
    final loader = FontLoader(family);
    var any = false;
    for (final p in paths) {
      if (File(p).existsSync()) {
        loader.addFont(
            Future.value(ByteData.sublistView(File(p).readAsBytesSync())));
        any = true;
      }
    }
    if (any) {
      try {
        await loader.load();
      } catch (_) {}
    }
  }

  final root = Platform.environment['FLUTTER_ROOT'] ?? '';
  await load('MaterialIcons',
      ['$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf']);
  // Single-face TC fonts extracted by tool/ui_self_check.sh render
  // bold correctly; the raw .ttc collection only gives regular.
  final cjkDir = Platform.environment['WMP_CJK_FONT_DIR'];
  final cjk = [
    if (cjkDir != null) '$cjkDir/NotoSansTC-Regular.otf',
    if (cjkDir != null) '$cjkDir/NotoSansTC-Bold.otf',
    '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
    '/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc',
    '/usr/share/fonts/truetype/noto/NotoSansCJK-Regular.ttc',
  ];
  await load('Noto Sans TC', cjk);
  // Default family has no CJK; register CJK under it too so titles
  // (whose style carries no fallback list) render in screenshots.
  await load('Roboto', [
    '$root/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf',
    '$root/bin/cache/artifacts/material_fonts/Roboto-Bold.ttf',
    '$root/bin/cache/artifacts/material_fonts/Roboto-Medium.ttf',
    ...cjk,
  ]);
}

Future<Uint8List> _gradientPng(int seed) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  const rect = ui.Rect.fromLTWH(0, 0, 640, 360);
  final colors = [
    [const Color(0xFF2E4A62), const Color(0xFF7FA8C9)],
    [const Color(0xFF5A4632), const Color(0xFFC9A86A)],
    [const Color(0xFF33523F), const Color(0xFF8FC9A3)],
    [const Color(0xFF4A3352), const Color(0xFFB48FC9)],
    [const Color(0xFF523333), const Color(0xFFC98F8F)],
    [const Color(0xFF33424A), const Color(0xFF8FB8C9)],
  ][seed % 6];
  canvas.drawRect(
      rect,
      ui.Paint()
        ..shader = ui.Gradient.linear(rect.topLeft, rect.bottomRight, colors));
  canvas.drawCircle(const ui.Offset(480, 90), 46,
      ui.Paint()..color = const Color(0x55FFFFFF));
  canvas.drawRect(const ui.Rect.fromLTWH(0, 270, 640, 90),
      ui.Paint()..color = const Color(0x33000000));
  final image = await recorder.endRecording().toImage(640, 360);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  return bytes!.buffer.asUint8List();
}

Future<void> _makeFakeLibrary() async {
  final tmp = await Directory.systemTemp.createTemp('wmp_ui_check_');
  // Mirror the Android storage layout so folder location labels
  // read 內部儲存空間 like on device.
  _root = Directory('${tmp.path}/storage/emulated/0')
    ..createSync(recursive: true);
  _thumbDir = Directory('${_root.path}/thumbs')..createSync();
  final folders = <String, int>{
    'Movies': 12,
    'Travel': 8,
    'Downloads': 20,
    'Camera': 6,
    'Music': 5,
    'Downloads/deep/deeper': 3,
  };
  _allVideos = [];
  final metaLines = <String>[];
  var seed = 0;
  for (final entry in folders.entries) {
    final dir = Directory('${_root.path}/${entry.key}')
      ..createSync(recursive: true);
    for (var i = 1; i <= entry.value; i++) {
      final isAudio = entry.key == 'Music';
      final name = isAudio
          ? 'Sample Track ${i.toString().padLeft(2, '0')}.flac'
          : i == 1 && entry.key == 'Movies'
              ? 'A Very Long Sample Movie Title For Ellipsis Check 2026.mp4'
              : 'Sample ${entry.key.replaceAll('/', ' ')} ${i.toString().padLeft(2, '0')}.mp4';
      final file = File('${dir.path}/$name');
      final size = (3 + seed * 7 % 900) * 1024 * 1024;
      final raf = file.openSync(mode: FileMode.write);
      raf.truncateSync(size);
      raf.closeSync();
      file.setLastModifiedSync(
          DateTime(2026, 12, 1).add(Duration(days: seed % 15)));
      _allVideos.add(file.path);
      final stat = file.statSync();
      final duration = 240 + seed * 137 % 5400;
      final height = [360, 480, 720, 1080][seed % 4];
      final width = height * 16 ~/ 9;
      final fps = [24, 25, 30, 60][seed % 4];
      metaLines.add(
          '${file.path}|${stat.modified.millisecondsSinceEpoch}|${stat.size}|$duration|$width|$height|$fps.0');
      // Pre-place the thumbnail cache file VideoThumb will look for.
      final key =
          '${file.path.hashCode.toUnsigned(32).toRadixString(16)}_${stat.modified.millisecondsSinceEpoch}_${stat.size}';
      File('${_thumbDir.path}/wmp_thumb_v5_$key.jpg')
          .writeAsBytesSync(await _gradientPng(seed));
      seed++;
    }
  }
  final recent = _allVideos.take(6).toList();
  _prefs = {
    'perfProfileV2': true,
    'perfProfileV3': true,
    'libraryRoots': _root.path,
    'videoMetaCacheV3': metaLines.join('\n'),
    'recentFiles': recent,
    'resumePositions': ['${recent[0]}|754', '${recent[1]}|1830'],
    'resumeDurations': ['${recent[0]}|5420', '${recent[1]}|3600'],
  };
}

Future<SettingsStore> _settings() async {
  SharedPreferences.setMockInitialValues(_prefs);
  return SettingsStore.load();
}

void _sweep(WidgetTester tester, String page) {
  expect(tester.takeException(), isNull, reason: '$page: layout exception');

  for (final w in tester.widgetList<Tooltip>(find.byType(Tooltip))) {
    expect(w.message ?? '', isIn(['', '媒體庫', '遠端', '紀錄']),
        reason: '$page: tooltip "${w.message}"');
  }
  for (final icon in [Icons.check, Icons.check_circle, Icons.done]) {
    expect(find.byIcon(icon), findsNothing,
        reason: '$page: checkmark icon present');
  }

  // Switch right edges align.
  final switchRights = [
    for (final e in find.byType(Switch).evaluate())
      tester.getRect(find.byWidget(e.widget)).right,
  ];
  if (switchRights.length > 1) {
    final spread = switchRights.reduce((a, b) => a > b ? a : b) -
        switchRights.reduce((a, b) => a < b ? a : b);
    expect(spread, lessThanOrEqualTo(0.5),
        reason: '$page: switch right edges spread $spread');
  }

  // Settings rows concentric corners + uniform gaps: the inner
  // control (option chip / switch) sits settingsRowInset from the
  // card's top, bottom and right edges, and its radius is the
  // card radius minus that inset. Switch rows with a subtitle are
  // taller than the switch, so there top/bottom only have to match
  // each other (right gap still exact).
  Rect? ancestorCardRect(Element e) {
    Rect? rect;
    e.visitAncestorElements((a) {
      if (a.widget is Card) {
        rect = tester.getRect(find.byWidget(a.widget));
        return false;
      }
      return true;
    });
    return rect;
  }

  // Settings card keys are unique per row (duplicate sibling
  // keys broke sliver matching); match by prefix.
  bool keyHasPrefix(Widget w, String prefix) =>
      w.key is ValueKey<String> &&
      (w.key! as ValueKey<String>).value.startsWith(prefix);
  for (final e in find
      .byWidgetPredicate((w) => keyHasPrefix(w, 'settingsOptionChip:'))
      .evaluate()) {
    final chip = tester.getRect(find.byWidget(e.widget));
    final card = ancestorCardRect(e);
    expect(card, isNotNull, reason: '$page: option chip outside card');
    final gaps = [
      chip.top - card!.top,
      card.bottom - 8 - chip.bottom,
      card.right - chip.right
    ];
    for (final gap in gaps) {
      expect(gap, closeTo(settingsRowInset, 0.5),
          reason: '$page: option chip gaps $gaps not uniform inset');
    }
    final deco = (e.widget as Container).decoration as BoxDecoration;
    final radius = deco.borderRadius!.resolve(TextDirection.ltr).topRight.x;
    expect(settingsCardRadius - radius, closeTo(gaps.last, 0.5),
        reason: '$page: chip radius $radius not concentric '
            '(card $settingsCardRadius - gap ${gaps.last})');
  }
  for (final e in find.byType(Switch).evaluate()) {
    final card = ancestorCardRect(e);
    if (card == null) continue;
    // Only settings bool rows carry the key; other switches
    // (player panels) are not card rows.
    var inBoolCard = false;
    e.visitAncestorElements((a) {
      if (keyHasPrefix(a.widget, 'settingsBoolCard:')) {
        inBoolCard = true;
        return false;
      }
      return true;
    });
    if (!inBoolCard) continue;
    final sw = tester.getRect(find.byWidget(e.widget));
    expect(card.right - sw.right, closeTo(settingsRowInset, 0.5),
        reason: '$page: switch right gap ${card.right - sw.right}');
    expect(sw.top - card.top, closeTo(card.bottom - 8 - sw.bottom, 0.5),
        reason: '$page: switch top/bottom gaps differ '
            '(${sw.top - card.top} vs ${card.bottom - 8 - sw.bottom})');
  }
  for (final e in find.byType(SegmentedButton).evaluate()) {
    var inSegCard = false;
    e.visitAncestorElements((a) {
      if (keyHasPrefix(a.widget, 'settingsSegmentedCard:')) {
        inSegCard = true;
        return false;
      }
      return true;
    });
    if (!inSegCard) continue;
    final card = ancestorCardRect(e)!;
    final seg = tester.getRect(find.byWidget(e.widget));
    expect(seg.left - card.left, closeTo(settingsRowInset, 0.5),
        reason: '$page: segmented left gap ${seg.left - card.left}');
    expect(card.right - seg.right, closeTo(settingsRowInset, 0.5),
        reason: '$page: segmented right gap ${card.right - seg.right}');
    expect(card.bottom - 8 - seg.bottom, closeTo(settingsRowInset, 0.5),
        reason: '$page: segmented bottom gap ${card.bottom - 8 - seg.bottom}');
  }

  // "?" only on allowlisted rows.
  for (final e in find.byIcon(Icons.help_outline).evaluate()) {
    String? title;
    e.visitAncestorElements((ancestor) {
      if (ancestor.widget is Card) {
        final texts = <String>[];
        void collect(Element el) {
          if (el.widget is Text) {
            final t = (el.widget as Text).data;
            if (t != null) texts.add(t);
          }
          el.visitChildElements(collect);
        }

        ancestor.visitChildElements(collect);
        title = texts.firstOrNull;
        return false;
      }
      return true;
    });
    expect(title, isIn(_helpAllowlist),
        reason: '$page: "?" on non-technical row "$title"');
  }

  // No pills/capsules: corner radius cap on decorated surfaces.
  void checkRadius(BorderRadiusGeometry? r, String what) {
    if (r == null) return;
    final resolved = r.resolve(TextDirection.ltr);
    for (final corner in [
      resolved.topLeft,
      resolved.topRight,
      resolved.bottomLeft,
      resolved.bottomRight,
    ]) {
      expect(corner.x, lessThanOrEqualTo(16),
          reason: '$page: $what corner radius ${corner.x} (capsule?)');
    }
  }

  void checkShape(ShapeBorder? shape, String what) {
    if (shape == null) return;
    expect(shape, isNot(isA<StadiumBorder>()),
        reason: '$page: $what is a stadium/pill');
    expect(shape, isNot(isA<CircleBorder>()),
        reason: '$page: $what is a circle');
    if (shape is RoundedRectangleBorder) {
      checkRadius(shape.borderRadius, what);
    }
  }

  for (final w in tester.widgetList<Container>(find.byType(Container))) {
    final d = w.decoration;
    if (d is BoxDecoration) {
      expect(d.shape, isNot(BoxShape.circle),
          reason: '$page: circular container decoration');
      checkRadius(d.borderRadius, 'Container');
    }
  }
  for (final w in tester.widgetList<Card>(find.byType(Card))) {
    checkShape(w.shape, 'Card');
  }
  for (final w in tester.widgetList<FilterChip>(find.byType(FilterChip))) {
    checkShape(w.shape, 'FilterChip');
    expect(w.showCheckmark, isFalse, reason: '$page: FilterChip checkmark on');
  }
  for (final e in find.byType(InkWell).evaluate()) {
    // Framework-internal ink wells (icon button ripple, slider,
    // switch, segmented button) use stadium/circle ripples; the
    // no-capsule rule is about our controls' visible shapes.
    var internal = false;
    e.visitAncestorElements((a) {
      if (a.widget is IconButton ||
          a.widget is Slider ||
          a.widget is Switch ||
          a.widget is SegmentedButton ||
          a.widget is NavigationBar) {
        internal = true;
        return false;
      }
      return true;
    });
    if (internal) continue;
    final w = e.widget as InkWell;
    checkRadius(w.borderRadius, 'InkWell');
    checkShape(w.customBorder, 'InkWell');
  }

  // Previews are true 16:9.
  for (final e in find.byType(VideoThumb).evaluate()) {
    final size = tester.getSize(find.byWidget(e.widget));
    if (size.width < 40) continue;
    expect(size.width / size.height, closeTo(16 / 9, 0.03),
        reason: '$page: preview ${size.width}x${size.height} not 16:9');
  }
}

Future<void> _capture(WidgetTester tester, String label, GlobalKey key) async {
  await tester.pump(const Duration(milliseconds: 100));
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1);
    _shots.add((label: label, image: image));
  });
}

/// Real theme, plus explicit CJK family on styles that carry no
/// fallback list (app bar title, segmented labels). On device the
/// system font fallback covers these; in the test renderer it does
/// not, and Chinese would screenshot as tofu boxes.
ThemeData _testTheme() {
  final base = wmpTheme(AppTheme.graphite);
  const cjk = 'Noto Sans TC';
  return base.copyWith(
    textTheme: base.textTheme.apply(fontFamily: cjk),
    appBarTheme: base.appBarTheme.copyWith(
      titleTextStyle:
          base.appBarTheme.titleTextStyle?.copyWith(fontFamily: cjk),
    ),
    dialogTheme: base.dialogTheme.copyWith(
      titleTextStyle:
          base.dialogTheme.titleTextStyle?.copyWith(fontFamily: cjk),
      contentTextStyle:
          base.dialogTheme.contentTextStyle?.copyWith(fontFamily: cjk),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: base.filledButtonTheme.style?.copyWith(
        textStyle: const WidgetStatePropertyAll(TextStyle(
            fontSize: 13, fontWeight: FontWeight.w600, fontFamily: cjk)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: base.outlinedButtonTheme.style?.copyWith(
        textStyle: const WidgetStatePropertyAll(TextStyle(
            fontSize: 13, fontWeight: FontWeight.w600, fontFamily: cjk)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: base.textButtonTheme.style?.copyWith(
        textStyle: const WidgetStatePropertyAll(
            TextStyle(fontSize: 13, fontFamily: cjk)),
      ),
    ),
    popupMenuTheme: base.popupMenuTheme.copyWith(
      textStyle: base.popupMenuTheme.textStyle?.copyWith(fontFamily: cjk),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: base.segmentedButtonTheme.style?.copyWith(
        textStyle: const WidgetStatePropertyAll(
            TextStyle(fontSize: 13, fontFamily: cjk)),
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      labelStyle: base.chipTheme.labelStyle?.copyWith(fontFamily: cjk),
    ),
  );
}

Future<GlobalKey> _pumpPage(WidgetTester tester, Widget home,
    {bool realIo = false, Size? size}) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  tester.view.physicalSize = size ?? _phone;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final key = GlobalKey();
  final app = RepaintBoundary(
    key: key,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: _testTheme(),
      home: home,
    ),
  );
  if (realIo) {
    // Library scan does real file IO from initState; run it in the
    // real async zone so directory streams actually deliver.
    await tester.runAsync(() async {
      await tester.pumpWidget(app);
      await Future<void>.delayed(const Duration(milliseconds: 1800));
    });
  } else {
    await tester.pumpWidget(app);
  }
  await tester.pump(const Duration(milliseconds: 350));
  return key;
}

Future<void> _settleIo(WidgetTester tester) async {
  // Real file IO (library scan, thumbnail decode) interleaved with
  // fake-async pumps until the UI settles.
  for (var i = 0; i < 12; i++) {
    await tester.runAsync(
        () async => Future<void>.delayed(const Duration(milliseconds: 150)));
    await tester.pump(const Duration(milliseconds: 120));
  }
}

class _FakeEngine extends PlayerEngine {
  final ValueNotifier<EngineSnapshot> _snapshot = ValueNotifier(
      const EngineSnapshot(
          position: Duration(minutes: 12, seconds: 34),
          duration: Duration(minutes: 24, seconds: 10),
          buffer: Duration(minutes: 14),
          playing: true,
          volume: 60,
          videoWidth: 1920,
          videoHeight: 1080));
  final _neverBool = StreamController<bool>.broadcast();
  final _neverDur = StreamController<Duration>.broadcast();
  final _neverStr = StreamController<String>.broadcast();

  @override
  PlaybackEngine get kind => PlaybackEngine.libmpv;
  @override
  ValueNotifier<EngineSnapshot> get snapshot => _snapshot;
  @override
  Stream<bool> get playingStream => _neverBool.stream;
  @override
  Stream<Duration> get positionStream => _neverDur.stream;
  @override
  Stream<bool> get completedStream => _neverBool.stream;
  @override
  Stream<String> get errorStream => _neverStr.stream;
  @override
  Future<void> open(String path,
      {Map<String, String> httpHeaders = const {}}) async {}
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
  Widget buildVideo({required BoxFit fit}) => const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF2E4A62), Color(0xFF10161D)],
          ),
        ),
        child: SizedBox.expand(),
      );
  @override
  void dispose() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await _loadFonts();
    await _makeFakeLibrary();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => _thumbDir.path,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/package_info'),
      (call) async => {
        'appName': 'WMP',
        'packageName': 'com.wei.modernplayer',
        'version': '0.1.0',
        'buildNumber': '32',
        'buildSignature': '',
        'installerStore': '',
      },
    );
    debugSettingsPlatformOverride = 'android';
  });

  tearDownAll(() async {
    debugSettingsPlatformOverride = null;
    if (_shots.isEmpty) return;
    final outDir = Directory(
        Platform.environment['WMP_UI_CHECK_DIR'] ?? 'build/ui-self-check')
      ..createSync(recursive: true);
    for (final shot in _shots) {
      final bytes = await shot.image.toByteData(format: ui.ImageByteFormat.png);
      File('${outDir.path}/${shot.label}.png')
          .writeAsBytesSync(bytes!.buffer.asUint8List());
    }
    // Contact sheet: 3 columns, each shot scaled to 260 wide.
    const cols = 3;
    const shotW = 260.0;
    const shotH = shotW * 844 / 390;
    const labelH = 28.0;
    const gap = 12.0;
    final rows = (_shots.length + cols - 1) ~/ cols;
    final sheetW = cols * shotW + (cols + 1) * gap;
    final sheetH = rows * (shotH + labelH) + (rows + 1) * gap;
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawRect(ui.Rect.fromLTWH(0, 0, sheetW, sheetH),
        ui.Paint()..color = const Color(0xFF14181D));
    for (var i = 0; i < _shots.length; i++) {
      final x = gap + (i % cols) * (shotW + gap);
      final y = gap + (i ~/ cols) * (shotH + labelH + gap);
      final builder = ui.ParagraphBuilder(
          ui.ParagraphStyle(fontFamily: 'Noto Sans TC', fontSize: 15))
        ..pushStyle(ui.TextStyle(color: const Color(0xFFEDF0F3)))
        ..addText(_shots[i].label);
      canvas.drawParagraph(
          builder.build()..layout(const ui.ParagraphConstraints(width: shotW)),
          ui.Offset(x, y));
      canvas.drawImageRect(
        _shots[i].image,
        ui.Rect.fromLTWH(0, 0, _shots[i].image.width.toDouble(),
            _shots[i].image.height.toDouble()),
        ui.Rect.fromLTWH(x, y + labelH, shotW, shotH),
        ui.Paint()..filterQuality = ui.FilterQuality.medium,
      );
    }
    final sheet =
        await recorder.endRecording().toImage(sheetW.ceil(), sheetH.ceil());
    final bytes = await sheet.toByteData(format: ui.ImageByteFormat.png);
    File('${outDir.path}/contact-sheet.png')
        .writeAsBytesSync(bytes!.buffer.asUint8List());
    // ignore: avoid_print
    print('UI self-check: ${_shots.length} surfaces -> ${outDir.path}');
  });

  testWidgets('library folder list', (tester) async {
    final settings = await _settings();
    final key =
        await _pumpPage(tester, LibraryPage(settings: settings), realIo: true);
    await _settleIo(tester);
    expect(find.text('Movies'), findsWidgets);
    _sweep(tester, 'library-folders');
    // Folder row density.
    final row = tester.getSize(find.ancestor(
        of: find.text('Movies').first, matching: find.byType(InkWell)));
    expect(row.height, lessThanOrEqualTo(96),
        reason: 'folder row height ${row.height}');
    await _capture(tester, '01-library-folders', key);
  });

  testWidgets('library video list', (tester) async {
    final settings = await _settings();
    final key =
        await _pumpPage(tester, LibraryPage(settings: settings), realIo: true);
    await _settleIo(tester);
    await tester.tap(find.text('Movies').first);
    await tester.pump(const Duration(milliseconds: 350));
    await _settleIo(tester);
    expect(find.byType(VideoThumb), findsWidgets);
    _sweep(tester, 'library-videos');
    final row = tester.getSize(find.ancestor(
        of: find.byType(VideoThumb).first, matching: find.byType(InkWell)));
    expect(row.height, lessThanOrEqualTo(96),
        reason: 'video row height ${row.height}');
    await _capture(tester, '02-library-videos', key);
  });

  testWidgets('sort and view dialog', (tester) async {
    final settings = await _settings();
    final key =
        await _pumpPage(tester, LibraryPage(settings: settings), realIo: true);
    await _settleIo(tester);
    await tester.tap(find.byIcon(Icons.tune));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('排序與檢視'), findsOneWidget);
    _sweep(tester, 'sort-dialog');
    await _capture(tester, '03-sort-dialog', key);
  });

  testWidgets('library tree browsing', (tester) async {
    final settings = await _settings();
    settings.setString('libraryViewMode', 'tree');
    final key =
        await _pumpPage(tester, LibraryPage(settings: settings), realIo: true);
    await _settleIo(tester);
    // Top level: root children, deep nested media counted in.
    expect(find.text('Downloads'), findsWidgets);
    await tester.tap(find.text('Downloads').first);
    await tester.pump(const Duration(milliseconds: 350));
    await _settleIo(tester);
    expect(find.text('deep'), findsWidgets);
    await tester.tap(find.text('deep').first);
    await tester.pump(const Duration(milliseconds: 350));
    await _settleIo(tester);
    expect(find.text('deeper'), findsWidgets);
    _sweep(tester, 'library-tree');
    await _capture(tester, '03b-library-tree', key);
  });

  testWidgets('history page', (tester) async {
    final settings = await _settings();
    final key =
        await _pumpPage(tester, HistoryPage(settings: settings), realIo: true);
    await _settleIo(tester);
    expect(find.text('繼續觀看'), findsWidgets);
    // Per-entry delete buttons + obvious delete-all entry.
    expect(find.byIcon(Icons.delete_outline), findsWidgets);
    expect(find.text('全部刪除'), findsOneWidget);
    _sweep(tester, 'history');
    await _capture(tester, '04-history', key);
  });

  testWidgets('duplicate check page', (tester) async {
    final settings = await _settings();
    VideoFingerprint fake(String path, double duration, int extra) {
      return VideoFingerprint(
        path: path,
        name: path.split('/').last,
        size: 800 * 1024 * 1024,
        mtimeMs: 1,
        durationSec: duration,
        width: 1920,
        height: 1080,
        lastSeenMs: 1766000000000,
        firstSeenMs: 1766000000000,
        quickHash: '',
        samples: [
          for (var i = 0; i < 30 + extra; i++)
            FrameSample(
              t: (i + 1) * 4,
              hash: (i * 2654435761 % 0xffffffff)
                  .toRadixString(16)
                  .padLeft(32, 'a'),
              color: '123456789abc',
            ),
        ],
      );
    }

    final shorter = fake(_allVideos[0], 240, 0);
    final longer = fake(_allVideos[1], 320, 20);
    final current = fake(_allVideos[2], 240, 0);
    final old = fake('/old/Downloads/previously scanned.mp4', 240, 0);
    final groups = groupDuplicates([shorter, longer]);
    expect(groups, hasLength(1));
    final historyMatch = matchFingerprints(current, old);
    expect(historyMatch, isNotNull);
    final key = await _pumpPage(
      tester,
      DuplicateCheckPage(
        settings: settings,
        folderPath: '${_root.path}/Movies',
        debugGroups: groups,
        debugHistoryMatches: [
          HistoryDuplicate(
            current: current,
            history: old,
            match: historyMatch!,
            historyExists: false,
          ),
        ],
        debugFailures: const [
          (name: 'broken.mkv', error: '讀不到影片時長'),
        ],
      ),
      realIo: true,
    );
    await _settleIo(tester);
    expect(find.text('檢查重複影片'), findsOneWidget);
    expect(find.text('同一資料夾重複'), findsOneWidget);
    expect(find.text('曾經掃描過'), findsOneWidget);
    expect(find.text('建議保留'), findsOneWidget);
    expect(find.text('短版'), findsWidgets);
    expect(find.text('刪除選取'), findsOneWidget);
    _sweep(tester, 'duplicate-check');
    await _capture(tester, '13-duplicate-check', key);
  });

  testWidgets('crop bars page', (tester) async {
    final settings = await _settings();
    CropItem item(String name, CropDecision decision) => CropItem(
          path: '${_root.path}/Movies/$name',
          name: name,
          size: 500 * 1024 * 1024,
          durationSec: 240,
          width: 1280,
          height: 720,
          decision: decision,
        );
    final key = await _pumpPage(
      tester,
      CropBarsPage(
        settings: settings,
        folderPath: '${_root.path}/Movies',
        debugItems: [
          item(
              'pillarbox.mp4',
              CropDecision(
                  left: 0.34,
                  right: 0.34,
                  kind: CropKind.auto,
                  note: '多時間點偵測一致，建議裁切',
                  selected: true)),
          item(
              'uncertain.mp4',
              CropDecision(
                  left: 0.2,
                  right: 0.38,
                  kind: CropKind.review,
                  note: '偵測到黑邊，但一致性不足，請預覽確認')),
          item('landscape.mp4', CropDecision(note: '沒有找到穩定的左右純黑邊')),
        ],
      ),
      realIo: true,
    );
    await _settleIo(tester);
    expect(find.text('去黑邊轉直立'), findsOneWidget);
    expect(find.text('建議裁切（1）'), findsOneWidget);
    expect(find.text('需確認（1）'), findsOneWidget);
    expect(find.text('輸出勾選影片'), findsOneWidget);
    _sweep(tester, 'crop-bars');
    await _capture(tester, '14-crop-bars', key);
  });

  testWidgets('player wide: volume slider long and close to icon',
      (tester) async {
    final settings = await _settings();
    await _pumpPage(
      tester,
      PlayerPage(
        settings: settings,
        path: '/fake/Sample Movie.mp4',
        title: 'Sample Movie.mp4',
        engineOverride: _FakeEngine(),
      ),
      size: const Size(1280, 720),
    );
    // Volume lives in the expandable function row.
    await tester.tap(find.byKey(const Key('expandToggle')));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final slider = tester.getRect(find.byKey(const Key('volumeSlider')));
    final icon = tester.getRect(find.byIcon(Icons.volume_up));
    expect(slider.width, greaterThanOrEqualTo(110),
        reason: 'volume track must not be the old short 62dp');
    expect(slider.left - icon.right, lessThanOrEqualTo(14),
        reason: 'volume track must sit close to the speaker icon');
    expect(slider.center.dy, closeTo(icon.center.dy, 2));
    // Edge-to-edge both platforms (2026-12-23 three-side black):
    // with system insets present the video area still starts at
    // the window edge; only overlay bars pad by viewPadding.
    tester.view.viewPadding =
        const FakeViewPadding(top: 24, bottom: 16, left: 30, right: 30);
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.getRect(find.byKey(const Key('topBar'))).top, 0);
    expect(tester.getRect(find.byKey(const Key('topBar'))).left, 0);
    expect(tester.getRect(find.byKey(const Key('bottomBar'))).bottom,
        closeTo(720 - 12 - 16, 1));
  });

  testWidgets('player page overlay', (tester) async {
    final settings = await _settings();
    final key = await _pumpPage(
      tester,
      PlayerPage(
        settings: settings,
        path: '/fake/Sample Movie.mp4',
        title: 'Sample Movie.mp4',
        queue: const [
          '/fake/Sample Movie.mp4',
          '/fake/Sample Two.mp4',
          '/fake/Sample Three.mp4',
        ],
        engineOverride: _FakeEngine(),
        debugStats: (
          videoLabel: '1920×1080',
          fps: '30',
          hwdec: 'mediacodec',
          bitrate: '8.4 Mbps',
          droppedFrames: 0,
          renderer: 'gpu-next · vulkan',
        ),
      ),
    );
    expect(find.text('1920×1080 · 30fps'), findsOneWidget);
    // No permanent renderer chip on the player (2026-12-23).
    expect(find.textContaining('gpu-next'), findsNothing);
    // Resident bar only: functions hidden until the arrow
    // expands the bar (2026-12-23 control-bar redesign).
    expect(find.byKey(const Key('expandToggle')), findsOneWidget);
    expect(find.byIcon(Icons.keyboard_arrow_up), findsOneWidget);
    expect(find.byIcon(Icons.slow_motion_video), findsNothing);
    expect(find.byIcon(Icons.closed_caption_outlined), findsNothing);
    await tester.tap(find.byKey(const Key('expandToggle')));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byKey(const Key('functionRow')), findsOneWidget);
    // Single frame-step icon defaults on in the expanded row;
    // no fast-forward/rewind icons anywhere.
    expect(find.byIcon(Icons.slow_motion_video), findsOneWidget);
    expect(find.byIcon(Icons.replay_10), findsNothing);
    expect(find.byIcon(Icons.forward_10), findsNothing);
    expect(find.text('8.4 Mbps · 掉幀 0'), findsOneWidget);
    // Video fills the window (2026-12-23): bitrate/dropped info
    // overlays the picture above the bottom bar instead of
    // reserving a black strip under the video.
    final infoRect = tester.getRect(find.byKey(const Key('infoOverlay')));
    final barRect = tester.getRect(find.byKey(const Key('bottomBar')));
    expect(infoRect.bottom, lessThanOrEqualTo(barRect.top + 1),
        reason: 'info must overlay above the bottom bar, not below video');
    expect(barRect.bottom, greaterThan(844 - 24),
        reason: 'bottom bar sits at the window edge, no reserved strip');
    // No quality entry on the player; decoder chip is the entry.
    expect(find.byIcon(Icons.image_outlined), findsNothing);
    expect(find.byKey(const Key('decoderChip')), findsOneWidget);
    // Function row equal boxes; fullscreen+arrow resident right.
    final subC = tester.getCenter(find.byIcon(Icons.closed_caption_outlined));
    final fsC = tester.getCenter(find.byIcon(Icons.fullscreen));
    final arrowC = tester.getCenter(find.byKey(const Key('expandToggle')));
    expect(fsC.dx - arrowC.dx, closeTo(32, 0.5),
        reason: 'expand arrow left of fullscreen, fullscreen rightmost');
    expect(arrowC.dy, closeTo(fsC.dy, 0.5));
    // Speed gauge drawn bounds must centre on the same line as
    // the neighbouring icons and match their visual size (the
    // dome's hub used to hang below the row, 2026-12-20).
    final gaugeBox = tester.getRect(find.byKey(const Key('speedGaugeIcon')));
    final gaugeBounds =
        speedGaugeVisualBounds(gaugeBox.size).shift(gaugeBox.topLeft);
    expect(gaugeBounds.center.dy, closeTo(subC.dy, 0.5),
        reason: 'gauge visual centre must align with subtitle icon');
    expect(gaugeBounds.center.dy, closeTo(subC.dy, 0.5));
    expect(gaugeBounds.width, closeTo(19, 2),
        reason: 'gauge width must match the 19dp glyphs beside it');
    expect(subC.dx - gaugeBounds.center.dx, closeTo(32, 0.5));
    _sweep(tester, 'player');
    await _capture(tester, '05-player', key);

    // Scrub: centre time + delta, seek bar itself unchanged.
    final track = tester.getRect(find.byKey(const Key('seekTrack')));
    final gesture = await tester
        .startGesture(Offset(track.left + 0.75 * track.width, track.center.dy));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const Key('scrubCenter')), findsOneWidget);
    _sweep(tester, 'player-scrub');
    await _capture(tester, '05b-player-scrub', key);
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 500));

    // Speed slider sheet.
    final subRect = tester.getRect(find.byIcon(Icons.closed_caption_outlined));
    await tester.tapAt(Offset(subRect.left - 16, subRect.center.dy));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.byKey(const Key('speedSlider')), findsOneWidget);
    _sweep(tester, 'player-speed');
    await _capture(tester, '05c-player-speed', key);
    await tester.tapAt(const Offset(195, 120));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }

    // Decoder quick-adjust panel from the top-right chip.
    await tester.tap(find.byKey(const Key('decoderChip')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('解碼'), findsOneWidget);
    expect(find.text('畫質調整在「設定」裡'), findsOneWidget);
    _sweep(tester, 'player-decoder');
    await _capture(tester, '05d-player-decoder', key);
    await tester.tapAt(const Offset(195, 120));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpWidget(const SizedBox.shrink());
    // Flush delayed hint/watchdog timers left by the interactions.
    await tester.pump(const Duration(seconds: 8));
  });

  testWidgets('window caption buttons: boxes separated, aligned',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topRight,
          child: WindowCaptionButtons(
            maximized: false,
            onMinimize: () {},
            onToggleMaximize: () {},
            onClose: () {},
          ),
        ),
      ),
    ));
    final rects = [
      for (final label in ['縮小視窗', '最大化視窗', '關閉視窗'])
        tester.getRect(find.byKey(Key('windowBtn-$label'))),
    ];
    for (var i = 0; i < rects.length; i++) {
      expect(rects[i].width, WindowCaptionButtons.buttonWidth);
      expect(rects[i].height, WindowCaptionButtons.buttonHeight);
      expect(rects[i].top, rects.first.top,
          reason: 'caption buttons share one top edge');
      if (i > 0) {
        // Boxes must not touch/overlap, but stay close: 3dp gap.
        expect(WindowCaptionButtons.gap, 3);
        expect(rects[i].left - rects[i - 1].right, WindowCaptionButtons.gap);
      }
    }
  });

  testWidgets('update dialog: version, scrollable notes, equal buttons',
      (tester) async {
    final settings = await _settings();
    final notes = [for (var i = 1; i <= 30; i++) '- 更新項目 $i'].join('\n');
    final key = await _pumpPage(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: FilledButton(
              onPressed: () => showUpdateDialog(context, settings,
                  known: UpdateInfo(
                    version: '0.1.4',
                    isPreview: false,
                    notes: notes,
                    downloadUrl: 'https://example.invalid/WMP.apk',
                    fileName: 'WMP.apk',
                  )),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('新版本 0.1.4'), findsOneWidget);
    expect(find.byKey(const Key('updateNotesScroll')), findsOneWidget);
    expect(find.text('更新項目 1'), findsOneWidget);
    // Long notes scroll inside the dialog, dialog stays on screen.
    final scroll = tester.getRect(find.byKey(const Key('updateNotesScroll')));
    expect(scroll.height, lessThanOrEqualTo(320));
    await tester.drag(
        find.byKey(const Key('updateNotesScroll')), const Offset(0, -600));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('更新項目 30'), findsOneWidget);
    // 關閉 / 下載更新: same height, same width, one row.
    final close = tester.getRect(find.byKey(const Key('updateCloseButton')));
    final download =
        tester.getRect(find.byKey(const Key('updateDownloadButton')));
    expect(close.height, updateDialogButtonHeight);
    expect(download.height, close.height);
    expect(download.width, closeTo(close.width, 0.5));
    expect(download.top, close.top);
    expect(download.left - close.right, closeTo(8, 0.5));
    _sweep(tester, 'update-dialog');
    await _capture(tester, '15-update-dialog', key);
  });

  testWidgets('remote page server list', (tester) async {
    final settings = await _settings();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        'webdavServers',
        '[{"id":"srv1","name":"PikPak","url":"https://dav.mypikpak.com/",'
            '"username":"user@example.com"}]');
    final store = WebDavStore(prefs, vault: _FakeVault());
    final key = await _pumpPage(
        tester, RemotePage(settings: settings, storeOverride: store));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('PikPak'), findsOneWidget);
    expect(find.text('遠端'), findsOneWidget);
    _sweep(tester, 'remote-servers');
    await _capture(tester, '16-remote-servers', key);
  });

  for (final (index, category) in [
    (6, '外觀'),
    (7, '解碼與畫質'),
    (8, '播放'),
    (9, '播放器顯示'),
    (10, '字幕與音訊'),
    (11, '手勢'),
    (12, '關於'),
    (17, '遠端'),
  ]) {
    testWidgets('settings $category', (tester) async {
      final settings = await _settings();
      final key = await _pumpPage(tester, SettingsPage(settings: settings));
      await tester.tap(find.text(category).first);
      await tester.pump(const Duration(milliseconds: 400));
      await _settleIo(tester);
      if (category == '關於') {
        // 還原預設設定 / 診斷資訊 / 檢查更新: one header height
        // (card rect includes the 8dp bottom margin).
        final heights = [
          for (final k in [
            'aboutRow-restore',
            'aboutRow-exportBackup',
            'aboutRow-importBackup',
            'aboutRow-diagnostics',
            'aboutRow-checkUpdate',
          ])
            tester.getRect(find.byKey(Key(k))).height - 8,
        ];
        for (final h in heights) {
          expect(h, closeTo(aboutRowHeight + settingsRowInset * 2, 0.5),
              reason: 'about rows heights $heights must match');
        }
      }
      _sweep(tester, 'settings-$category');
      await _capture(tester,
          '${index.toString().padLeft(2, '0')}-settings-$category', key);
    });
  }
}

class _FakeVault implements PasswordVault {
  @override
  Future<String?> read(String serverId) async => 'secret';
  @override
  Future<void> write(String serverId, String password) async {}
  @override
  Future<void> delete(String serverId) async {}
}
