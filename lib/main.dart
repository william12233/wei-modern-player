import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart'
    show kBackMouseButton, kForwardMouseButton;
import 'package:fc_native_video_thumbnail/fc_native_video_thumbnail.dart';
import 'package:fc_native_video_thumbnail/fc_native_video_thumbnail_platform_interface.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:window_manager/window_manager.dart';

import 'player_page.dart';
import 'settings_store.dart';
import 'update_service.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  // Never show a blank white screen: surface build errors visibly.
  ErrorWidget.builder = (details) => Material(
        color: Colors.black,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: SingleChildScrollView(
            child: Text('畫面錯誤：${details.exception}',
                style: const TextStyle(color: Colors.redAccent, fontSize: 13)),
          ),
        ),
      );
  MediaKit.ensureInitialized();
  final settings = await SettingsStore.load();
  if (Platform.isWindows) {
    await windowManager.ensureInitialized();
    await windowManager.setTitle('WMP');
    await windowManager.setMinimumSize(const Size(720, 480));
    if (settings.boolOf('alwaysOnTop', false)) {
      await windowManager.setAlwaysOnTop(true);
    }
  }
  // Windows file association / "open with" passes the file path.
  final initialFile = args.where((a) => File(a).existsSync()).firstOrNull;
  runApp(WmpApp(settings: settings, initialFile: initialFile));
}

/// Back/forward navigation between pages: phone system back and mouse
/// side buttons both go to the previous/next page instead of closing.
class PageNav {
  static bool Function()? onBack;
  static bool Function()? onForward;
  static final List<WidgetBuilder> _forwardRoutes = [];

  static void recordPopped(Route<dynamic> route) {
    if (route is MaterialPageRoute) {
      _forwardRoutes.add(route.builder);
      if (_forwardRoutes.length > 10) _forwardRoutes.removeAt(0);
    }
  }

  static void clearForward() => _forwardRoutes.clear();

  static Future<void> back(NavigatorState nav) async {
    if (onBack?.call() == true) return;
    await nav.maybePop();
  }

  static bool _fromForward = false;

  static void forward(NavigatorState nav) {
    if (onForward?.call() == true) return;
    if (_forwardRoutes.isEmpty) return;
    final builder = _forwardRoutes.removeLast();
    _fromForward = true;
    nav.push(MaterialPageRoute(builder: builder));
  }
}

class _NavObserver extends NavigatorObserver {
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    PageNav.recordPopped(route);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    // Fresh navigation invalidates the forward stack.
    if (PageNav._fromForward) {
      PageNav._fromForward = false;
    } else if (previousRoute != null) {
      PageNav.clearForward();
    }
  }
}

/// Window width classes: layout by width, never by platform.
enum WidthClass { compact, medium, expanded }

WidthClass widthClassOf(BuildContext context) {
  final w = MediaQuery.sizeOf(context).width;
  if (w < 600) return WidthClass.compact;
  if (w < 840) return WidthClass.medium;
  return WidthClass.expanded;
}

/// Cap content width on wide windows so lists stay readable.
Widget contentCap(Widget child) => Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1100),
        child: child,
      ),
    );

class WmpApp extends StatelessWidget {
  WmpApp({super.key, required this.settings, this.initialFile});

  final _navigatorKey = GlobalKey<NavigatorState>();

  final SettingsStore settings;
  final String? initialFile;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: settings,
      builder: (_, __) => MaterialApp(
        navigatorKey: _navigatorKey,
        title: 'WMP',
        debugShowCheckedModeBanner: false,
        theme: _theme(settings.theme),
        navigatorObservers: [_NavObserver()],
        builder: (context, child) => Listener(
          onPointerDown: (event) {
            // Check buttons first; builder context sits above Navigator,
            // so use the navigator key instead of Navigator.of(context).
            final isBack = event.buttons & kBackMouseButton != 0;
            final isForward = event.buttons & kForwardMouseButton != 0;
            if (!isBack && !isForward) return;
            final nav = _navigatorKey.currentState;
            if (nav == null) return;
            if (isBack) {
              PageNav.back(nav);
            } else {
              PageNav.forward(nav);
            }
          },
          child: child!,
        ),
        home: HomeShell(settings: settings, initialFile: initialFile),
      ),
    );
  }

  ThemeData _theme(AppTheme t) {
    final scheme = switch (t) {
      // 石墨柔和 (default)
      AppTheme.graphite => const ColorScheme.dark(
          primary: Color(0xFFB8C4CE),
          onPrimary: Color(0xFF14181D),
          primaryContainer: Color(0xFF39434D),
          onPrimaryContainer: Color(0xFFE8ECEF),
          secondary: Color(0xFF9FB0BE),
          secondaryContainer: Color(0xFF2E3740),
          onSecondaryContainer: Color(0xFFE8ECEF),
          surface: Color(0xFF171B20),
          onSurface: Color(0xFFE8ECEF),
          onSurfaceVariant: Color(0xFFA7B2BC),
          surfaceContainerLowest: Color(0xFF101317),
          surfaceContainerLow: Color(0xFF1B2026),
          surfaceContainer: Color(0xFF1F252C),
          surfaceContainerHigh: Color(0xFF232B33),
          surfaceContainerHighest: Color(0xFF262E36),
          outline: Color(0xFF4A555F),
          outlineVariant: Color(0xFF333C45),
        ),
      // 影院黑金
      AppTheme.blackGold => const ColorScheme.dark(
          primary: Color(0xFFD8B36A),
          onPrimary: Color(0xFF1A1408),
          primaryContainer: Color(0xFF4A3A1C),
          onPrimaryContainer: Color(0xFFF2EDE3),
          secondary: Color(0xFFC9A85C),
          secondaryContainer: Color(0xFF3A2E16),
          onSecondaryContainer: Color(0xFFF2EDE3),
          surface: Color(0xFF0D0C0A),
          onSurface: Color(0xFFF2EDE3),
          onSurfaceVariant: Color(0xFFB8AC93),
          surfaceContainerLowest: Color(0xFF080706),
          surfaceContainerLow: Color(0xFF14120E),
          surfaceContainer: Color(0xFF191610),
          surfaceContainerHigh: Color(0xFF201C14),
          surfaceContainerHighest: Color(0xFF26221A),
          outline: Color(0xFF5A4E33),
          outlineVariant: Color(0xFF3A3222),
        ),
    };
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: scheme.surface,
      fontFamilyFallback: const ['Noto Sans TC', 'Microsoft JhengHei'],
      textTheme: const TextTheme(
        titleLarge: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        titleMedium: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
        bodyMedium: TextStyle(fontSize: 13.5),
        bodySmall: TextStyle(fontSize: 12),
        labelLarge: TextStyle(fontSize: 13),
      ),
      cardTheme: CardThemeData(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      // Big title aligns with section titles below (12 padding + 4),
      // same position on every page.
      appBarTheme: const AppBarTheme(
        titleSpacing: 16,
        leadingWidth: 48,
        centerTitle: false,
      ),
      // Rounded rectangles everywhere, never pills/capsules.
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
          ),
          backgroundColor: WidgetStateProperty.resolveWith((states) =>
              states.contains(WidgetState.selected)
                  ? scheme.primaryContainer
                  : scheme.surfaceContainerHighest),
          foregroundColor: WidgetStatePropertyAll(scheme.onSurface),
          side: WidgetStatePropertyAll(BorderSide(color: scheme.outline)),
          visualDensity: VisualDensity.compact,
          textStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 13)),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 62,
        indicatorColor: scheme.primaryContainer,
        indicatorShape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
      ),
      navigationRailTheme: NavigationRailThemeData(
        indicatorColor: scheme.primaryContainer,
        indicatorShape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: scheme.primary,
        thumbColor: scheme.primary,
        inactiveTrackColor: scheme.surfaceContainerHighest,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected)
                ? scheme.onPrimary
                : scheme.onSurfaceVariant),
        trackColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected)
                ? scheme.primary
                : scheme.surfaceContainerHighest),
      ),
      dialogTheme: DialogThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        ),
      ),
      dividerTheme: DividerThemeData(color: scheme.outlineVariant),
      listTileTheme: const ListTileThemeData(
        dense: true,
        visualDensity: VisualDensity.compact,
      ),
      // No tooltips anywhere in the app.
      tooltipTheme: const TooltipThemeData(
        triggerMode: TooltipTriggerMode.manual,
        showDuration: Duration.zero,
        waitDuration: Duration(days: 365),
      ),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.settings, this.initialFile});

  final SettingsStore settings;
  final String? initialFile;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

/// Real video thumbnail, generated natively and cached on disk.
class VideoThumb extends StatefulWidget {
  const VideoThumb({super.key, required this.path, this.radius = 10});
  final String path;
  final double radius;

  @override
  State<VideoThumb> createState() => _VideoThumbState();
}

class _VideoThumbState extends State<VideoThumb> {
  static final _cache = <String, Future<String?>>{};
  static int _active = 0;
  static final List<void Function()> _waiters = [];

  static Future<void> _acquire() async {
    if (_active < 4) {
      _active++;
      return;
    }
    final completer = Completer<void>();
    _waiters.add(completer.complete);
    await completer.future;
    _active++;
  }

  static void _release() {
    _active--;
    if (_waiters.isNotEmpty) _waiters.removeAt(0)();
  }

  late Future<String?> _future;

  @override
  void initState() {
    super.initState();
    _future = _cache.putIfAbsent(widget.path, () => _generate(widget.path));
  }

  @override
  void didUpdateWidget(VideoThumb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path) {
      _future = _cache.putIfAbsent(widget.path, () => _generate(widget.path));
    }
  }

  static Future<String?> _generate(String path) async {
    await _acquire();
    try {
      final dir = await getTemporaryDirectory();
      // Key includes mtime+size so a replaced file gets a fresh thumb.
      final stat = await File(path).stat();
      final key =
          '${path.hashCode.toUnsigned(32).toRadixString(16)}_${stat.modified.millisecondsSinceEpoch}_${stat.size}';
      final dest = '${dir.path}/wmp_thumb_v3_$key.jpg';
      if (File(dest).existsSync()) return dest;
      final ok = await FcNativeVideoThumbnail().saveThumbnailToFile(
        srcFile: path,
        destFile: dest,
        width: 640,
        height: 640,
        quality: 92,
        at: FcVideoThumbnailTime(3, FcVideoThumbnailTimeUnit.seconds),
      );
      return ok ? dest : null;
    } catch (_) {
      return null;
    } finally {
      _release();
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FutureBuilder<String?>(
      future: _future,
      builder: (_, snap) {
        final file = snap.data;
        return ClipRRect(
          borderRadius: BorderRadius.circular(widget.radius),
          child: file != null
              ? Image.file(File(file), fit: BoxFit.cover, cacheWidth: 640)
              : Container(
                  color: scheme.surfaceContainerHighest,
                  child:
                      const Center(child: Icon(Icons.movie_outlined, size: 22)),
                ),
        );
      },
    );
  }
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  @override
  void initState() {
    super.initState();
    final file = widget.initialFile;
    if (file != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        widget.settings.addRecent(file);
        Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => PlayerPage(
            settings: widget.settings,
            path: file,
            title: file.split(Platform.pathSeparator).last,
          ),
        ));
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final narrow = widthClassOf(context) == WidthClass.compact;
    final pages = [
      LibraryPage(settings: widget.settings),
      HistoryPage(settings: widget.settings),
    ];
    const icons = [
      Icons.folder_outlined,
      Icons.history,
    ];
    const labels = ['媒體庫', '紀錄'];
    final shell = Scaffold(
      body: Row(
        children: [
          if (!narrow)
            NavigationRail(
              selectedIndex: _index,
              onDestinationSelected: (i) => setState(() => _index = i),
              labelType: NavigationRailLabelType.none,
              destinations: [
                for (var i = 0; i < icons.length; i++)
                  NavigationRailDestination(
                      icon: Icon(icons[i], size: 20), label: Text(labels[i])),
              ],
            ),
          Expanded(child: IndexedStack(index: _index, children: pages)),
        ],
      ),
      bottomNavigationBar: narrow
          ? NavigationBar(
              selectedIndex: _index,
              onDestinationSelected: (i) => setState(() => _index = i),
              labelBehavior: NavigationDestinationLabelBehavior.alwaysHide,
              destinations: [
                for (var i = 0; i < icons.length; i++)
                  NavigationDestination(
                      icon: Icon(icons[i], size: 20), label: labels[i]),
              ],
            )
          : null,
    );
    if (!Platform.isWindows || !widget.settings.boolOf('dragDrop', true)) {
      return shell;
    }
    return DropTarget(
      onDragDone: (details) {
        for (final f in details.files) {
          if (_videoExts.contains(f.path.split('.').last.toLowerCase())) {
            Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => PlayerPage(
                settings: widget.settings,
                path: f.path,
                title: f.path.split(Platform.pathSeparator).last,
                queue: [
                  for (final e in details.files)
                    if (_videoExts
                        .contains(e.path.split('.').last.toLowerCase()))
                      e.path,
                ],
              ),
            ));
            break;
          }
        }
      },
      child: shell,
    );
  }
}

void openSettings(BuildContext context, SettingsStore settings) {
  Navigator.of(context).push(MaterialPageRoute(
    builder: (_) => SettingsPage(settings: settings),
  ));
}

Widget settingsButton(BuildContext context, SettingsStore settings) {
  return IconButton(
    icon: const Icon(Icons.tune, size: 20),
    onPressed: () => openSettings(context, settings),
  );
}

const _videoExts = {
  'mp4',
  'mkv',
  'avi',
  'mov',
  'wmv',
  'flv',
  'webm',
  'm4v',
  'ts',
  'm2ts',
  'mpg',
  'mpeg',
  '3gp',
  'rmvb',
  'vob',
  'ogv',
};

class _FolderEntry {
  const _FolderEntry(this.dir, this.videos, this.totalBytes, this.sizes);
  final Directory dir;
  final List<File> videos;
  final int totalBytes;
  final Map<String, int> sizes;
  String get name => dir.path.split(Platform.pathSeparator).last;
}


/// Real per-file metadata (duration / resolution / fps), probed with a
/// paused media_kit player and cached in SharedPreferences keyed by
/// path+mtime+size. Failures show nothing; values are never invented.
class VideoMeta {
  const VideoMeta({this.durationSec, this.width, this.height, this.fps});
  final int? durationSec;
  final int? width;
  final int? height;
  final double? fps;
}

class MetaProbe {
  static final _cache = <String, VideoMeta>{};
  static final _durationByPath = <String, int>{};
  static final _futures = <String, Future<VideoMeta?>>{};
  static bool _loaded = false;
  static int _active = 0;
  static bool suspended = false;
  static final List<void Function()> _waiters = [];

  static void ensureLoaded(SettingsStore settings) {
    if (_loaded) return;
    _loaded = true;
    for (final line in settings.stringOf('videoMetaCache', '').split('\n')) {
      final f = line.split('|');
      if (f.length != 7) continue;
      final meta = VideoMeta(
        durationSec: int.tryParse(f[3]),
        width: int.tryParse(f[4]),
        height: int.tryParse(f[5]),
        fps: double.tryParse(f[6]),
      );
      _cache['${f[0]}|${f[1]}|${f[2]}'] = meta;
      if (meta.durationSec != null) _durationByPath[f[0]] = meta.durationSec!;
    }
  }

  /// Cached duration for sorting; null when not probed yet.
  static int? cachedDuration(String path) => _durationByPath[path];

  static Future<void> _acquire() async {
    if (_active < 1 && !suspended) {
      _active++;
      return;
    }
    final completer = Completer<void>();
    _waiters.add(completer.complete);
    await completer.future;
    _active++;
  }

  static void _release() {
    _active--;
    if (!suspended && _waiters.isNotEmpty) _waiters.removeAt(0)();
  }

  /// Pause probing while the player is open so it never competes
  /// with playback for decoder resources.
  static void setSuspended(bool value) {
    suspended = value;
    if (!value && _active < 1 && _waiters.isNotEmpty) {
      _waiters.removeAt(0)();
    }
  }

  static Future<VideoMeta?> get(SettingsStore settings, String path) {
    ensureLoaded(settings);
    return _futures.putIfAbsent(path, () => _probe(settings, path));
  }

  static Future<VideoMeta?> _probe(SettingsStore settings, String path) async {
    try {
      final stat = await File(path).stat();
      final key =
          '$path|${stat.modified.millisecondsSinceEpoch}|${stat.size}';
      final hit = _cache[key];
      if (hit != null) return hit;
      await _acquire();
      try {
        final player = Player();
        try {
          await player.open(Media(path), play: false);
          // Poll briefly until mpv reports duration / video params.
          for (var i = 0; i < 30; i++) {
            final d = player.state.duration;
            final v = player.state.videoParams;
            if (d.inSeconds > 0 && (v.dw ?? 0) > 0) break;
            await Future<void>.delayed(const Duration(milliseconds: 100));
          }
          double? fps;
          final platform = player.platform;
          if (platform is NativePlayer) {
            fps = double.tryParse(
                await platform.getProperty('container-fps'));
            fps ??= double.tryParse(
                await platform.getProperty('estimated-vf-fps'));
          }
          final v = player.state.videoParams;
          final meta = VideoMeta(
            durationSec: player.state.duration.inSeconds > 0
                ? player.state.duration.inSeconds
                : null,
            width: (v.dw ?? 0) > 0 ? v.dw : null,
            height: (v.dh ?? 0) > 0 ? v.dh : null,
            fps: (fps != null && fps > 0) ? fps : null,
          );
          if (meta.durationSec == null && meta.width == null) return null;
          _cache[key] = meta;
          if (meta.durationSec != null) {
            _durationByPath[path] = meta.durationSec!;
          }
          _persist(settings);
          return meta;
        } finally {
          await player.dispose();
        }
      } finally {
        _release();
      }
    } catch (_) {
      return null;
    }
  }

  static void _persist(SettingsStore settings) {
    final entries = _cache.entries.toList();
    final capped =
        entries.length > 500 ? entries.sublist(entries.length - 500) : entries;
    settings.setStringSilent(
        'videoMetaCache',
        capped
            .map((e) =>
                '${e.key}|${e.value.durationSec ?? ''}|${e.value.width ?? ''}|${e.value.height ?? ''}|${e.value.fps ?? ''}')
            .join('\n'));
  }
}

class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key, required this.settings});

  final SettingsStore settings;

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  List<_FolderEntry> _folders = [];
  bool _scanning = true;
  bool _searching = false;
  String _query = '';
  Directory? _openFolder;
  Directory? _forwardFolder;
  final Map<String, int> _sizes = {};
  final Map<String, DateTime> _modified = {};
  final Map<String, bool> _subtitleCache = {};

  bool _navBack() {
    if (!mounted || _openFolder == null) return false;
    setState(() {
      _forwardFolder = _openFolder;
      _openFolder = null;
    });
    return true;
  }

  bool _navForward() {
    if (!mounted || _forwardFolder == null || _openFolder != null) return false;
    setState(() {
      _openFolder = _forwardFolder;
      _forwardFolder = null;
    });
    return true;
  }

  @override
  void initState() {
    super.initState();
    _scan();
  }

  Future<void> _scan() async {
    if (mounted) setState(() => _scanning = true);
    // Folder mode is the default: ask for media permission, then scan
    // the phone's folders automatically. No manual adding needed.
    if (Platform.isAndroid) {
      await [Permission.videos, Permission.storage].request();
    }
    final roots = <String>[
      if (Platform.isAndroid) '/storage/emulated/0',
      if (Platform.isWindows) '${Platform.environment['USERPROFILE']}\\Videos',
      ...widget.settings.stringOf('libraryRoots', '').split('\n')
        ..removeWhere((e) => e.isEmpty),
    ];
    final entries = <_FolderEntry>[];
    for (final root in roots.toSet()) {
      await _scanDir(Directory(root), 0, entries);
    }
    // Custom roots may overlap the auto-scanned root; dedupe by path.
    final seen = <String>{};
    entries.retainWhere((e) => seen.add(e.dir.path));
    MetaProbe.ensureLoaded(widget.settings);
    _sizes
      ..clear()
      ..addEntries(entries.expand((e) => e.sizes.entries));
    _modified.clear();
    for (final e in entries) {
      for (final v in e.videos) {
        try {
          _modified[v.path] = v.statSync().modified;
        } catch (_) {}
      }
    }
    _sortEntries(entries);
    entries.sort((a, b) => b.videos.length.compareTo(a.videos.length));
    if (mounted) {
      setState(() {
        _folders = entries;
        _scanning = false;
      });
    }
  }

  String get _sortMode => widget.settings.stringOf('librarySort', 'name');
  bool get _sortAsc => widget.settings.boolOf('librarySortAsc', true);
  String get _viewMode => widget.settings.stringOf('libraryViewMode',
      widget.settings.libraryStyle == LibraryStyle.poster ? 'all' : 'folder');
  String get _layout => widget.settings.stringOf('libraryLayout',
      widget.settings.libraryStyle == LibraryStyle.poster ? 'grid' : 'list');

  int _compareVideos(File a, File b) {
    final mode = _sortMode;
    if (mode == 'duration') {
      final da = MetaProbe.cachedDuration(a.path);
      final db = MetaProbe.cachedDuration(b.path);
      // Unprobed files always go last, whichever direction.
      if (da == null && db == null) return 0;
      if (da == null) return 1;
      if (db == null) return -1;
      return _sortAsc ? da.compareTo(db) : db.compareTo(da);
    }
    final c = switch (mode) {
      'size' => (_sizes[a.path] ?? 0).compareTo(_sizes[b.path] ?? 0),
      'date' => (_modified[a.path] ?? DateTime(0)).compareTo(_modified[b.path] ?? DateTime(0)),
      _ => a.path
          .split(Platform.pathSeparator)
          .last
          .toLowerCase()
          .compareTo(b.path.split(Platform.pathSeparator).last.toLowerCase()),
    };
    return _sortAsc ? c : -c;
  }

  void _sortEntries(List<_FolderEntry> entries) {
    for (final e in entries) {
      e.videos.sort(_compareVideos);
    }
  }

  void _applySort() {
    _sortEntries(_folders);
    if (mounted) setState(() {});
  }

  Future<void> _scanDir(
      Directory dir, int depth, List<_FolderEntry> out) async {
    if (!dir.existsSync()) return;
    final videos = <File>[];
    final sizes = <String, int>{};
    var bytes = 0;
    final subdirs = <Directory>[];
    try {
      await for (final e in dir.list(recursive: false)) {
        if (e is File &&
            _videoExts.contains(e.path.split('.').last.toLowerCase())) {
          videos.add(e);
          final len = e.lengthSync();
          sizes[e.path] = len;
          bytes += len;
        } else if (e is Directory && depth < 2) {
          final name = e.path.split(Platform.pathSeparator).last;
          if (!name.startsWith('.') && name != 'Android') subdirs.add(e);
        }
      }
    } catch (_) {
      return;
    }
    if (videos.isNotEmpty) {
      out.add(_FolderEntry(dir, videos, bytes, sizes));
    }
    for (final sub in subdirs) {
      await _scanDir(sub, depth + 1, out);
    }
  }

  Future<void> _openFile() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: _videoExts.toList(),
    );
    final path = files.firstOrNull?.path;
    if (path != null && mounted) _play(path);
  }

  Future<void> _openUrl() async {
    final controller = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('開啟網路影片'),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(hintText: 'https://…'),
          onSubmitted: (v) => Navigator.pop(context, v.trim()),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(context, controller.text.trim()),
              child: const Text('播放')),
        ],
      ),
    );
    controller.dispose();
    if (url == null || url.isEmpty || !mounted) return;
    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('網址格式不正確')));
      return;
    }
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PlayerPage(
        settings: widget.settings,
        path: url,
        title: uri.pathSegments.lastOrNull ?? url,
      ),
    ));
  }

  Future<void> _play(String path, {List<String> queue = const []}) async {
    MetaProbe.setSuspended(true);
    widget.settings.addRecent(path, notify: false);
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PlayerPage(
        settings: widget.settings,
        path: path,
        title: path.split(Platform.pathSeparator).last,
        queue: queue,
      ),
    ));
    MetaProbe.setSuspended(false);
    widget.settings.refresh();
  }

  String _size(int bytes) {
    if (bytes > 1 << 30) return '${(bytes / (1 << 30)).toStringAsFixed(1)} GB';
    if (bytes > 1 << 20) return '${(bytes / (1 << 20)).toStringAsFixed(1)} MB';
    return '${(bytes / 1024).toStringAsFixed(0)} KB';
  }

  @override
  Widget build(BuildContext context) {
    PageNav.onBack = _navBack;
    PageNav.onForward = _navForward;
    return PopScope(
      canPop: _openFolder == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _navBack();
      },
      child: ListenableBuilder(
        listenable: widget.settings,
        builder: (_, __) {
          return Scaffold(
            appBar: AppBar(
              title: _searching
                  ? TextField(
                      autofocus: true,
                      decoration: const InputDecoration(
                        hintText: '搜尋影片',
                        border: InputBorder.none,
                      ),
                      style: const TextStyle(fontSize: 14),
                      onChanged: (v) => setState(() => _query = v.trim()),
                    )
                  : Text(_openFolder == null
                      ? '媒體庫'
                      : _openFolder!.path.split(Platform.pathSeparator).last),
              leading: _openFolder == null
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.arrow_back_ios_new, size: 18),
                      onPressed: () => setState(() => _openFolder = null),
                    ),
              actions: [
                IconButton(
                    icon:
                        Icon(_searching ? Icons.close : Icons.search, size: 20),
                    onPressed: () => setState(() {
                          _searching = !_searching;
                          if (!_searching) _query = '';
                        })),
                IconButton(
                    icon: const Icon(Icons.tune, size: 20),
                    onPressed: _showSortViewDialog),
                IconButton(
                    icon: const Icon(Icons.folder_open_outlined, size: 20),
                    onPressed: _openFile),
                IconButton(
                    icon: const Icon(Icons.link, size: 20),
                    onPressed: _openUrl),
                settingsButton(context, widget.settings),
              ],
            ),
            body: contentCap(RefreshIndicator(
              onRefresh: _scan,
              child: _openFolder != null && _folders.isNotEmpty
                  ? _videoCollection(_folders
                      .firstWhere((f) => f.dir == _openFolder,
                          orElse: () => _folders.first)
                      .videos)
                  : _viewMode == 'all'
                      ? _videoCollection(
                          [for (final f in _folders) ...f.videos])
                      : _folderList(),
            )),
          );
        },
      ),
    );
  }

  bool _matches(String path) =>
      _query.isEmpty || path.toLowerCase().contains(_query.toLowerCase());

  Widget _folderList() {
    if (_folders.isEmpty) {
      return ListView(children: [
        SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.6,
          child: Center(
              child: _scanning
                  ? const CircularProgressIndicator()
                  : const Text('尚未找到影片')),
        ),
      ]);
    }
    final shown = _query.isEmpty
        ? _folders
        : _folders
            .where((f) =>
                _matches(f.name) || f.videos.any((v) => _matches(v.path)))
            .toList();
    if (shown.isEmpty) {
      return const Center(child: Text('找不到符合的影片'));
    }
    if (_layout == 'grid') {
      return GridView.builder(
        padding: const EdgeInsets.all(12),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 210,
          childAspectRatio: 0.95,
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
        ),
        itemCount: shown.length,
        itemBuilder: (_, i) {
          final f = shown[i];
          return InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() => _openFolder = f.dir),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AspectRatio(
                  aspectRatio: 16 / 9,
                  child: f.videos.isEmpty
                      ? Container(
                          decoration: BoxDecoration(
                            color: Theme.of(context)
                                .colorScheme
                                .surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(Icons.folder_outlined, size: 26),
                        )
                      : VideoThumb(path: f.videos.first.path),
                ),
                const SizedBox(height: 6),
                Text(f.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5)),
                const SizedBox(height: 6),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  _metaChip('${f.videos.length} 部影片'),
                  _metaChip(_size(f.totalBytes)),
                ]),
              ],
            ),
          );
        },
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(12),
      itemCount: shown.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (_, i) {
        final f = shown[i];
        return Card(
          child: ListTile(
            leading: SizedBox(
              width: 120,
              height: 68,
              child: f.videos.isEmpty
                  ? Container(
                      decoration: BoxDecoration(
                        color: Theme.of(context)
                            .colorScheme
                            .surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.folder_outlined, size: 26),
                    )
                  : VideoThumb(path: f.videos.first.path),
            ),
            title: Text(f.name, style: const TextStyle(fontSize: 14)),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(f.dir.path,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11.5)),
                const SizedBox(height: 6),
                Wrap(spacing: 6, children: [
                  _metaChip('${f.videos.length} 部影片'),
                  _metaChip(_size(f.totalBytes)),
                ]),
              ],
            ),
            onTap: () => setState(() => _openFolder = f.dir),
            onLongPress: () async {
              final roots = widget.settings
                  .stringOf('libraryRoots', '')
                  .split('\n')
                ..removeWhere((e) => e.isEmpty);
              if (!roots.contains(f.dir.path)) return;
              final ok = await showDialog<bool>(
                context: context,
                builder: (_) => AlertDialog(
                  title: const Text('移除資料夾'),
                  content: Text(f.dir.path),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text('取消')),
                    FilledButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('移除')),
                  ],
                ),
              );
              if (ok == true) {
                roots.remove(f.dir.path);
                widget.settings.setString('libraryRoots', roots.join('\n'));
                await _scan();
              }
            },
          ),
        );
      },
    );
  }

  Widget _videoCollection(List<File> source) {
    final videos = source.where((v) => _matches(v.path)).toList()
      ..sort(_compareVideos);
    if (videos.isEmpty) {
      return ListView(children: [
        SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.6,
          child: Center(
              child: _scanning
                  ? const CircularProgressIndicator()
                  : const Text('找不到符合的影片')),
        ),
      ]);
    }
    final queue = [for (final v in videos) v.path];
    if (_layout == 'grid') {
      return GridView.builder(
        padding: const EdgeInsets.all(12),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 210,
          childAspectRatio: 0.78,
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
        ),
        itemCount: videos.length,
        itemBuilder: (_, i) => _videoGridCard(videos[i], queue),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(12),
      itemCount: videos.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (_, i) => _videoListCard(videos[i], queue),
    );
  }

  bool _field(String key, bool fallback) =>
      widget.settings.boolOf(key, fallback);

  String _durationLabel(int sec) {
    final h = sec ~/ 3600;
    final m = (sec % 3600) ~/ 60;
    final sec2 = (sec % 60).toString().padLeft(2, '0');
    return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$sec2' : '$m:$sec2';
  }

  bool _hasSidecarSubtitle(String path) {
    return _subtitleCache.putIfAbsent(path, () {
      final dot = path.lastIndexOf('.');
      if (dot <= 0) return false;
      final base = path.substring(0, dot);
      return ['.srt', '.ass', '.ssa', '.vtt']
          .any((ext) => File('$base$ext').existsSync());
    });
  }

  Widget _thumbWithBadge(String path, VideoMeta? meta) {
    return Stack(
      fit: StackFit.expand,
      children: [
        VideoThumb(path: path),
        if (meta?.durationSec != null)
          Positioned(
            right: 6,
            bottom: 6,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(_durationLabel(meta!.durationSec!),
                  style: const TextStyle(color: Colors.white, fontSize: 11)),
            ),
          ),
      ],
    );
  }

  List<Widget> _videoChips(File v, VideoMeta? meta) {
    final chips = <Widget>[];
    if (_field('fieldSize', true)) {
      chips.add(_metaChip(_size(_sizes[v.path] ?? 0)));
    }
    final showRes = _field('fieldResolution', true) && meta?.height != null;
    final showFps = _field('fieldFramerate', true) && meta?.fps != null;
    if (showRes || showFps) {
      final res = showRes ? '${meta!.height}p' : '';
      final fps = showFps ? '${meta!.fps!.round()}' : '';
      chips.add(_metaChip(
          showRes && showFps ? '$res@$fps' : (showRes ? res : '${fps}fps')));
    }
    if (_field('fieldDate', false)) {
      final d = _modified[v.path] ?? DateTime.now();
      chips.add(_metaChip(
          '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}'));
    }
    if (_field('fieldSubtitle', true) && _hasSidecarSubtitle(v.path)) {
      chips.add(_metaChip('字幕'));
    }
    return chips;
  }

  Widget _videoListCard(File v, List<String> queue) {
    final name = v.path.split(Platform.pathSeparator).last;
    final fullName = _field('fieldFullName', false);
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _play(v.path, queue: queue),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: FutureBuilder<VideoMeta?>(
            future: MetaProbe.get(widget.settings, v.path),
            builder: (_, snap) {
              final meta = snap.data;
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_field('fieldThumb', true)) ...[
                    SizedBox(
                        width: 150,
                        height: 84,
                        child: _thumbWithBadge(v.path, meta)),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(name,
                            maxLines: fullName ? null : 2,
                            overflow:
                                fullName ? null : TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13.5)),
                        const SizedBox(height: 8),
                        Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: _videoChips(v, meta)),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _videoGridCard(File v, List<String> queue) {
    final name = v.path.split(Platform.pathSeparator).last;
    final fullName = _field('fieldFullName', false);
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => _play(v.path, queue: queue),
      child: FutureBuilder<VideoMeta?>(
        future: MetaProbe.get(widget.settings, v.path),
        builder: (_, snap) {
          final meta = snap.data;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_field('fieldThumb', true))
                AspectRatio(
                    aspectRatio: 16 / 9,
                    child: _thumbWithBadge(v.path, meta)),
              const SizedBox(height: 6),
              Text(name,
                  maxLines: fullName ? 3 : 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, height: 1.25)),
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 6, children: _videoChips(v, meta)),
            ],
          );
        },
      ),
    );
  }

  // ---- Sort & View dialog (mpvEx style, our themes/shapes) ----
  Future<void> _showSortViewDialog() async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => ListenableBuilder(
        listenable: widget.settings,
        builder: (_, __) {
          final scheme = Theme.of(dialogContext).colorScheme;
          Widget sectionTitle(String t) => Padding(
                padding: const EdgeInsets.only(top: 18, bottom: 10),
                child: Text(t,
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w600)),
              );
          Widget optionTile(IconData icon, String label, bool selected,
              VoidCallback onTap) {
            return Expanded(
              child: Column(
                children: [
                  InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: onTap,
                    child: Container(
                      height: 56,
                      decoration: BoxDecoration(
                        color: selected
                            ? scheme.primaryContainer
                            : scheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Center(
                          child: Icon(icon,
                              size: 22,
                              color: selected
                                  ? scheme.onPrimaryContainer
                                  : scheme.onSurfaceVariant)),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(label,
                      style: TextStyle(
                          fontSize: 11.5,
                          fontWeight:
                              selected ? FontWeight.w600 : FontWeight.normal,
                          color: selected
                              ? scheme.primary
                              : scheme.onSurfaceVariant)),
                ],
              ),
            );
          }

          Widget directionBox(String label, IconData icon, bool selected,
              VoidCallback onTap) {
            return Expanded(
              child: InkWell(
                onTap: onTap,
                child: Container(
                  height: 40,
                  decoration: BoxDecoration(
                    color: selected
                        ? scheme.primaryContainer
                        : Colors.transparent,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(icon, size: 16),
                      const SizedBox(width: 6),
                      Text(label, style: const TextStyle(fontSize: 12.5)),
                    ],
                  ),
                ),
              ),
            );
          }

          final settings = widget.settings;
          return AlertDialog(
            title: const Text('排序與檢視', style: TextStyle(fontSize: 17)),
            content: SizedBox(
              width: 420,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    sectionTitle('排序依據'),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        optionTile(Icons.text_fields, '名稱',
                            _sortMode == 'name', () {
                          settings.setString('librarySort', 'name');
                          settings.setBool('librarySortAsc', true);
                          _applySort();
                        }),
                        const SizedBox(width: 10),
                        optionTile(Icons.schedule, '時長',
                            _sortMode == 'duration', () {
                          settings.setString('librarySort', 'duration');
                          settings.setBool('librarySortAsc', false);
                          _applySort();
                        }),
                        const SizedBox(width: 10),
                        optionTile(Icons.calendar_month_outlined, '日期',
                            _sortMode == 'date', () {
                          settings.setString('librarySort', 'date');
                          settings.setBool('librarySortAsc', false);
                          _applySort();
                        }),
                        const SizedBox(width: 10),
                        optionTile(Icons.swap_vert, '大小',
                            _sortMode == 'size', () {
                          settings.setString('librarySort', 'size');
                          settings.setBool('librarySortAsc', false);
                          _applySort();
                        }),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Container(
                      decoration: BoxDecoration(
                        border: Border.all(color: scheme.outlineVariant),
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(9),
                        child: Row(
                          children: [
                            directionBox(
                                _sortMode == 'date' ? '由舊到新' : '升序',
                                Icons.keyboard_arrow_up, _sortAsc, () {
                              settings.setBool('librarySortAsc', true);
                              _applySort();
                            }),
                            Container(
                                width: 1,
                                height: 40,
                                color: scheme.outlineVariant),
                            directionBox(
                                _sortMode == 'date' ? '由新到舊' : '降序',
                                Icons.keyboard_arrow_down, !_sortAsc, () {
                              settings.setBool('librarySortAsc', false);
                              _applySort();
                            }),
                          ],
                        ),
                      ),
                    ),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              sectionTitle('檢視模式'),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  optionTile(Icons.folder_outlined, '資料夾',
                                      _viewMode == 'folder', () {
                                    settings.setString(
                                        'libraryViewMode', 'folder');
                                  }),
                                  const SizedBox(width: 10),
                                  optionTile(Icons.movie_outlined, '全部影片',
                                      _viewMode == 'all', () {
                                    settings.setString(
                                        'libraryViewMode', 'all');
                                  }),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 18),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              sectionTitle('版面'),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  optionTile(Icons.view_list_outlined, '列表',
                                      _layout == 'list', () {
                                    settings.setString(
                                        'libraryLayout', 'list');
                                  }),
                                  const SizedBox(width: 10),
                                  optionTile(Icons.grid_view_outlined, '網格',
                                      _layout == 'grid', () {
                                    settings.setString(
                                        'libraryLayout', 'grid');
                                  }),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    sectionTitle('顯示欄位'),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final (key, label, fallback) in [
                          ('fieldThumb', '預覽圖', true),
                          ('fieldSubtitle', '字幕標示', true),
                          ('fieldFullName', '完整檔名', false),
                          ('fieldSize', '大小', true),
                          ('fieldResolution', '解析度', true),
                          ('fieldFramerate', '幀率', true),
                          ('fieldDate', '日期', false),
                        ])
                          FilterChip(
                            label: Text(label,
                                style: const TextStyle(fontSize: 12)),
                            selected: _field(key, fallback),
                            showCheckmark: false,
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8)),
                            onSelected: (v) => settings.setBool(key, v),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              FilledButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('完成')),
            ],
          );
        },
      ),
    );
  }

  Widget _metaChip(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(text, style: const TextStyle(fontSize: 11)),
    );
  }
}

class HistoryPage extends StatelessWidget {
  const HistoryPage({super.key, required this.settings});

  final SettingsStore settings;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: settings,
      builder: (_, __) {
        final recent =
            settings.recentFiles.where((p) => File(p).existsSync()).toList();
        final resume = settings.resumePositions;
        final continuing = recent.where((p) => (resume[p] ?? 0) > 5).toList();
        return Scaffold(
          appBar: AppBar(
            title: const Text('紀錄'),
            actions: [
              if (recent.isNotEmpty)
                IconButton(
                  icon: const Icon(Icons.delete_outline, size: 20),
                  onPressed: () async {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (_) => AlertDialog(
                        title: const Text('清除紀錄'),
                        content: const Text('繼續觀看與最近播放都會清除。'),
                        actions: [
                          TextButton(
                              onPressed: () => Navigator.pop(context, false),
                              child: const Text('取消')),
                          FilledButton(
                              onPressed: () => Navigator.pop(context, true),
                              child: const Text('清除')),
                        ],
                      ),
                    );
                    if (ok == true) settings.clearHistory();
                  },
                ),
              settingsButton(context, settings),
            ],
          ),
          body: contentCap(ListView(
            padding: const EdgeInsets.all(12),
            children: [
              if (continuing.isNotEmpty) ...[
                const _SectionTitle('繼續觀看'),
                for (final p in continuing)
                  _historyTile(context, p,
                      subtitle:
                          '看到 ${(resume[p]! ~/ 60)}:${(resume[p]! % 60).toString().padLeft(2, '0')}',
                      progress: (settings.resumeDurations[p] ?? 0) > 0
                          ? resume[p]! / settings.resumeDurations[p]!
                          : null),
                const SizedBox(height: 16),
              ],
              const _SectionTitle('最近播放'),
              if (recent.isEmpty)
                const Padding(padding: EdgeInsets.all(12), child: Text('尚無紀錄')),
              for (final p in recent) _historyTile(context, p),
            ],
          )),
        );
      },
    );
  }

  Widget _historyTile(BuildContext context, String path,
      {String? subtitle, double? progress}) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: SizedBox(width: 120, height: 68, child: VideoThumb(path: path)),
        title: Text(path.split(Platform.pathSeparator).last,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13.5)),
        subtitle: subtitle == null
            ? null
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(subtitle),
                  if (progress != null) ...[
                    const SizedBox(height: 6),
                    LinearProgressIndicator(
                        value: progress.clamp(0, 1), minHeight: 3),
                  ],
                ],
              ),
        onLongPress: () => settings.removeRecent(path),
        onTap: () => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => PlayerPage(
            settings: settings,
            path: path,
            title: path.split(Platform.pathSeparator).last,
          ),
        )),
      ),
    );
  }
}

class _ThemeDot extends StatelessWidget {
  const _ThemeDot(this.color);
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
        width: 12,
        height: 12,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(4),
        ),
      );
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 10),
        child: Text(text,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
      );
}

/// Settings: multi-category pages, never one long page.
/// Platform-specific items only appear on their own platform:
/// Windows shows shortcuts / drag-drop / always-on-top / D3D11VA;
/// Android shows gestures / background play / PiP / MediaCodec.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.settings});

  final SettingsStore settings;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  String? _category; // null = category list (narrow layout)
  String? _forwardCategory;

  bool _navBack() {
    if (!mounted || _category == null) return false;
    setState(() {
      _forwardCategory = _category;
      _category = null;
    });
    return true;
  }

  bool _navForward() {
    if (!mounted || _forwardCategory == null || _category != null) return false;
    setState(() {
      _category = _forwardCategory;
      _forwardCategory = null;
    });
    return true;
  }

  List<(String, String)> get _categories => [
        ('appearance', '外觀'),
        ('quality', '解碼與畫質'),
        ('playback', '播放'),
        ('subtitle', '字幕與音訊'),
        ('keys', Platform.isAndroid ? '手勢' : '快捷鍵'),
        ('about', '關於'),
      ];

  @override
  Widget build(BuildContext context) {
    PageNav.onBack = _navBack;
    PageNav.onForward = _navForward;
    final narrow = widthClassOf(context) == WidthClass.compact;
    final selected = _category ?? (narrow ? null : 'appearance');
    return PopScope(
      canPop: !(narrow && selected != null),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _navBack();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(selected == null
              ? '設定'
              : _categories.firstWhere((c) => c.$1 == selected).$2),
          leading: narrow && selected != null
              ? IconButton(
                  icon: const Icon(Icons.arrow_back_ios_new, size: 18),
                  onPressed: () => setState(() => _category = null),
                )
              : null,
        ),
        body: narrow
            ? (selected == null ? _categoryList() : _categoryBody(selected))
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 188,
                    child: _categoryList(selected: selected),
                  ),
                  const VerticalDivider(width: 1),
                  Expanded(child: _categoryBody(selected!)),
                ],
              ),
      ),
    );
  }

  Widget _categoryList({String? selected}) {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        for (final (id, label) in _categories)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            color: id == selected
                ? Theme.of(context).colorScheme.surfaceContainerHighest
                : null,
            child: ListTile(
              title: Text(label, style: const TextStyle(fontSize: 14)),
              trailing: const Icon(Icons.chevron_right, size: 18),
              onTap: () => setState(() => _category = id),
            ),
          ),
      ],
    );
  }

  Widget _categoryBody(String id) {
    final s = widget.settings;
    return ListenableBuilder(
      listenable: s,
      builder: (_, __) => contentCap(ListView(
        padding: const EdgeInsets.all(12),
        children: switch (id) {
          'appearance' => _appearance(s),
          'quality' => _quality(s),
          'playback' => _playback(s),
          'subtitle' => _subtitle(s),
          'keys' => Platform.isAndroid ? _gestures(s) : _shortcuts(),
          _ => _about(s),
        },
      )),
    );
  }

  List<Widget> _appearance(SettingsStore s) => [
        _row(
            '主題',
            SegmentedButton<AppTheme>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                    value: AppTheme.graphite,
                    label: Row(mainAxisSize: MainAxisSize.min, children: [
                      _ThemeDot(Color(0xFFB8C4CE)),
                      SizedBox(width: 6),
                      Text('石墨柔和'),
                    ])),
                ButtonSegment(
                    value: AppTheme.blackGold,
                    label: Row(mainAxisSize: MainAxisSize.min, children: [
                      _ThemeDot(Color(0xFFD8B36A)),
                      SizedBox(width: 6),
                      Text('影院黑金'),
                    ])),
              ],
              selected: {s.theme},
              onSelectionChanged: (v) => s.theme = v.first,
            )),
        _row(
            '媒體庫樣式',
            SegmentedButton<LibraryStyle>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: LibraryStyle.folder, label: Text('資料夾')),
                ButtonSegment(value: LibraryStyle.poster, label: Text('海報')),
              ],
              selected: {s.libraryStyle},
              onSelectionChanged: (v) => s.libraryStyle = v.first,
            )),
        _sliderRow(
          '控制欄自動隱藏',
          s.autoHideSeconds > 10
              ? '不隱藏'
              : '${s.autoHideSeconds.toStringAsFixed(1)} 秒',
          s.autoHideSeconds,
          1,
          10.5,
          (v) => s.autoHideSeconds = v,
        ),
      ];

  List<Widget> _quality(SettingsStore s) => [
        _row(
            '畫質預設',
            SegmentedButton<QualityPreset>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: QualityPreset.saver, label: Text('省電')),
                ButtonSegment(value: QualityPreset.balanced, label: Text('平衡')),
                ButtonSegment(value: QualityPreset.high, label: Text('高畫質')),
                ButtonSegment(value: QualityPreset.extreme, label: Text('極致')),
              ],
              selected: {s.qualityPreset},
              onSelectionChanged: (v) => s.qualityPreset = v.first,
            )),
        _choiceRow(
            '解碼方式',
            s.decodeMode,
            const [
              ('auto', '自動硬解'),
              ('force', '強制硬解'),
              ('software', '軟解'),
            ],
            (v) => s.decodeMode = v),
        _choiceRow(
            '縮放演算法',
            s.scaleAlgo,
            const [
              ('bilinear', 'bilinear'),
              ('spline36', 'spline36'),
              ('ewa_lanczossharp', 'ewa_lanczossharp'),
              ('ewa_lanczos', 'ewa_lanczos'),
            ],
            (v) => s.scaleAlgo = v),
        _choiceRow(
            'HDR 色調映射',
            s.toneMapping,
            const [
              ('bt.2390', 'BT.2390'),
              ('mobius', 'Mobius'),
              ('hable', 'Hable'),
            ],
            (v) => s.toneMapping = v),
        if (Platform.isAndroid)
          _switchRow('零拷貝硬解（實驗）', s.boolOf('zeroCopyHwdec', false),
              (v) => s.setBool('zeroCopyHwdec', v)),
        _switchRow('去色帶', s.deband, (v) => s.deband = v),
        _switchRow('補幀（display-resample）', s.interpolation,
            (v) => s.interpolation = v),
      ];

  List<Widget> _playback(SettingsStore s) => [
        _switchRow('記住播放進度', s.boolOf('rememberPos', true),
            (v) => s.setBool('rememberPos', v)),
        _switchRow('自動播放下一部', s.boolOf('autoNext', false),
            (v) => s.setBool('autoNext', v)),
        if (Platform.isAndroid)
          _switchRow('子母畫面', s.boolOf('pip', true), (v) => s.setBool('pip', v)),
        if (Platform.isWindows) ...[
          _switchRow('視窗永遠置頂', s.boolOf('alwaysOnTop', false), (v) {
            s.setBool('alwaysOnTop', v);
            windowManager.setAlwaysOnTop(v);
          }),
          _switchRow('拖放開啟檔案', s.boolOf('dragDrop', true),
              (v) => s.setBool('dragDrop', v)),
        ],
      ];

  List<Widget> _subtitle(SettingsStore s) => [
        _sliderRow(
            '字幕大小',
            s.doubleOf('subtitleSize', 100).round().toString(),
            s.doubleOf('subtitleSize', 100),
            60,
            160,
            (v) => s.setDouble('subtitleSize', v)),
        _switchRow('優先繁體字幕', s.boolOf('preferZhTw', true),
            (v) => s.setBool('preferZhTw', v)),
        _sliderRow(
            '字幕延遲（秒）',
            s.doubleOf('subDelay', 0).toStringAsFixed(1),
            s.doubleOf('subDelay', 0),
            -5,
            5,
            (v) => s.setDouble('subDelay', (v * 10).round() / 10)),
        _sliderRow(
            '音訊延遲（秒）',
            s.doubleOf('audioDelay', 0).toStringAsFixed(1),
            s.doubleOf('audioDelay', 0),
            -5,
            5,
            (v) => s.setDouble('audioDelay', (v * 10).round() / 10)),
        _switchRow('音量正規化', s.boolOf('loudnorm', false),
            (v) => s.setBool('loudnorm', v)),
        if (Platform.isWindows)
          _switchRow('音訊直通（passthrough）', s.boolOf('passthrough', false),
              (v) => s.setBool('passthrough', v)),
      ];

  List<Widget> _gestures(SettingsStore s) => [
        _switchRow('單擊畫面升起 / 收起控制欄', s.boolOf('gTap', true),
            (v) => s.setBool('gTap', v)),
        _switchRow('雙擊左右側快退 / 快進', s.boolOf('gDouble', true),
            (v) => s.setBool('gDouble', v)),
        _switchRow(
            '左右滑動調整進度', s.boolOf('gSeek', true), (v) => s.setBool('gSeek', v)),
        _switchRow('上下滑動亮度 / 音量', s.boolOf('gVolume', true),
            (v) => s.setBool('gVolume', v)),
        _switchRow('長按暫時倍速', s.boolOf('gLongPress', true),
            (v) => s.setBool('gLongPress', v)),
      ];

  List<Widget> _shortcuts() => [
        for (final (label, key) in const [
          ('播放 / 暫停', '空白鍵'),
          ('快退 / 快進', '← →'),
          ('音量', '↑ ↓'),
          ('全螢幕', 'F'),
          ('字幕開關', 'V'),
          ('畫質面板', 'Q'),
          ('靜音', 'M'),
          ('截圖', 'S'),
          ('離開全螢幕', 'Esc'),
        ])
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              title: Text(label, style: const TextStyle(fontSize: 13.5)),
              trailing: Text(key,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
          ),
      ];

  List<Widget> _about(SettingsStore s) => [
        FutureBuilder<PackageInfo>(
          future: PackageInfo.fromPlatform(),
          builder: (_, snap) => Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              title: const Text('WMP — Wei Modern Player'),
              subtitle: Text(
                  '版本 ${snap.data?.version ?? '…'}+${snap.data?.buildNumber ?? ''}'
                  ' · ${Platform.isAndroid ? 'Android arm64-v8a' : 'Windows'}'
                  '${UpdateService.isPortable ? ' · 可攜式' : ''}'),
            ),
          ),
        ),
        _row(
            '更新通道',
            SegmentedButton<UpdateChannel>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: UpdateChannel.stable, label: Text('正式版')),
                ButtonSegment(
                    value: UpdateChannel.preview, label: Text('正式＋預覽')),
              ],
              selected: {s.updateChannel},
              onSelectionChanged: (v) => s.updateChannel = v.first,
            )),
        Card(
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            title: const Text('還原預設設定'),
            trailing: const Icon(Icons.restart_alt, size: 20),
            onTap: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (_) => AlertDialog(
                  title: const Text('還原預設設定'),
                  content: const Text('所有設定回到預設，紀錄與播放進度保留。'),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text('取消')),
                    FilledButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('還原')),
                  ],
                ),
              );
              if (ok == true) await s.resetPreferences();
            },
          ),
        ),
        Card(
          child: ListTile(
            title: const Text('檢查更新'),
            trailing: const Icon(Icons.system_update_outlined, size: 20),
            onTap: () => _checkUpdate(s),
          ),
        ),
      ];

  Future<void> _checkUpdate(SettingsStore s) async {
    // Popup dialog with live status, never the bottom notification bar.
    final status = ValueNotifier<String>('檢查更新中…');
    final progress = ValueNotifier<double?>(null);
    final pending = ValueNotifier<UpdateInfo?>(null);
    Completer<bool>? confirm;
    var dialogOpen = true;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('更新'),
        content: ValueListenableBuilder<String>(
          valueListenable: status,
          builder: (_, text, __) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(text, style: const TextStyle(fontSize: 13.5)),
              const SizedBox(height: 14),
              ValueListenableBuilder<double?>(
                valueListenable: progress,
                builder: (_, p, __) => LinearProgressIndicator(value: p),
              ),
            ],
          ),
        ),
        actions: [
          ValueListenableBuilder<UpdateInfo?>(
            valueListenable: pending,
            builder: (_, update, __) => update == null
                ? const SizedBox.shrink()
                : FilledButton(
                    onPressed: () {
                      pending.value = null;
                      confirm?.complete(true);
                    },
                    child: const Text('下載更新'),
                  ),
          ),
          ValueListenableBuilder<double?>(
            valueListenable: progress,
            builder: (_, p, __) => TextButton(
              onPressed: p == null || p >= 1
                  ? () {
                      dialogOpen = false;
                      final c = confirm;
                      if (c != null && !c.isCompleted) c.complete(false);
                      Navigator.pop(dialogContext);
                    }
                  : null,
              child: const Text('關閉'),
            ),
          ),
        ],
      ),
    );
    try {
      final update = await UpdateService.check(s.updateChannel);
      if (!mounted || !dialogOpen) return;
      if (update == null) {
        status.value = '已是最新版本';
        progress.value = 1;
        return;
      }
      // Confirm first: show version and release notes, never auto-download.
      final notes = update.notes.trim();
      status.value = '有新版本 ${update.version}'
          '${update.isPreview ? '（預覽版）' : ''}'
          '${notes.isEmpty ? '' : '\n\n${notes.length > 300 ? notes.substring(0, 300) : notes}'}';
      progress.value = 1;
      final completer = Completer<bool>();
      confirm = completer;
      pending.value = update;
      final ok = await completer.future;
      if (!ok || !mounted || !dialogOpen) return;
      status.value =
          '下載 ${update.version}${update.isPreview ? '（預覽版）' : ''} 中… 0%';
      progress.value = 0;
      await UpdateService.downloadAndInstall(update, onProgress: (p) {
        progress.value = p;
        status.value =
            '下載 ${update.version}${update.isPreview ? '（預覽版）' : ''} 中… ${(p * 100).round()}%';
      });
      status.value = '下載完成，正在開啟安裝程式…';
      progress.value = 1;
    } catch (e) {
      status.value = '更新失敗：$e';
      progress.value = 0;
    }
  }

  Widget _row(String title, Widget control) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontSize: 13.5)),
            const SizedBox(height: 10),
            SizedBox(width: double.infinity, child: control),
          ],
        ),
      ),
    );
  }

  Widget _switchRow(String title, bool value, ValueChanged<bool> onChanged) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: SwitchListTile(
        title: Text(title, style: const TextStyle(fontSize: 13.5)),
        value: value,
        onChanged: onChanged,
      ),
    );
  }

  Widget _sliderRow(String title, String valueLabel, double value, double min,
      double max, ValueChanged<double> onChanged) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        title: Text(title, style: const TextStyle(fontSize: 13.5)),
        subtitle: Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          divisions: ((max - min) * 2).round(),
          onChanged: onChanged,
        ),
        trailing: Text(valueLabel),
      ),
    );
  }

  Widget _choiceRow(String title, String value, List<(String, String)> options,
      ValueChanged<String> onChanged) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        title: Text(title, style: const TextStyle(fontSize: 13.5)),
        trailing: DropdownButton<String>(
          value: options.any((o) => o.$1 == value) ? value : options.first.$1,
          alignment: Alignment.centerRight,
          underline: const SizedBox(),
          items: [
            for (final (v, label) in options)
              DropdownMenuItem(
                  value: v,
                  alignment: Alignment.centerRight,
                  child: Text(label)),
          ],
          onChanged: (v) {
            if (v != null) onChanged(v);
          },
        ),
      ),
    );
  }
}
