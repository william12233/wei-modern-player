import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/gestures.dart'
    show kBackMouseButton, kForwardMouseButton;
import 'package:fc_native_video_thumbnail/fc_native_video_thumbnail.dart';
import 'package:fc_native_video_thumbnail/fc_native_video_thumbnail_platform_interface.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:window_manager/window_manager.dart';

import 'crash_log.dart';
import 'crop_page.dart';
import 'perf_tuning.dart';
import 'duplicate_page.dart';
import 'file_delete.dart';
import 'open_coordinator.dart';
import 'open_request.dart';
import 'path_diagnostics.dart';
import 'player_page.dart';
import 'settings_backup.dart';
import 'settings_store.dart';
import 'update_service.dart';
import 'l10n.dart';

/// Settings option rows: concentric corners. The card (outer)
/// radius minus the uniform inset around the inner control
/// (option chip / switch / segmented) equals the inner radius:
/// 14 - 6 = 8. Top, bottom and right gaps around the control are
/// all [settingsRowInset]; every settings row type uses these.
const double settingsCardRadius = 14;
const double settingsRowInset = 6;
const double settingsInnerRadius = settingsCardRadius - settingsRowInset;

/// About-page action rows （還原預設設定 / 診斷資訊 / 檢查更新）
/// share one header height; ListTile and ExpansionTile defaults
/// differed and the three cards looked uneven (2026-12-23).
const double aboutRowHeight = 42; // + 6+6 tile padding = 54 total

/// Third-party license notice (About page). WMP ships GPLv3 libmpv
/// on Windows, so the combined work is distributed under GPLv3;
/// the full text is in the repo LICENSE file and every component's
/// source is reachable from the links below.
String get thirdPartyLicensesText => tr(
    '\nWMP — Wei Modern Player\n本程式以 GNU General Public License v3.0 (GPLv3) 授權。\n原始碼：https://github.com/william12233/wei-modern-player\n授權全文：repo 根目錄 LICENSE\n\n第三方元件\n• libmpv / mpv（播放核心）— GPLv3（Windows 版）/ LGPLv2.1+（Android 版建置）\n  https://github.com/mpv-player/mpv\n• FFmpeg（libmpv 內含）— LGPLv2.1+ / GPLv3（依建置選項）\n  https://ffmpeg.org\n• media_kit / media_kit_video / media_kit_hdr — MIT\n  https://github.com/media-kit/media-kit\n• Flutter — BSD-3-Clause\n  https://github.com/flutter/flutter\n• ExoPlayer / AndroidX Media3（系統引擎）— Apache-2.0\n  https://github.com/androidx/media\n• 其餘 Dart/Flutter 套件（file_picker、http、crypto 等）— MIT / BSD，\n  各套件授權見 pub.dev 對應頁面。\n\nGPLv3 元件的對應原始碼可由上方連結取得；WMP 本身的完整\n原始碼即公開於 GitHub repo，release 對應的 commit 可由 tag 查得。\n');

final _startupWatch = Stopwatch()..start();

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  // Never show a blank white screen: surface build errors visibly.
  ErrorWidget.builder = (details) => Material(
        color: Colors.black,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: SingleChildScrollView(
            child: Text(trf('畫面錯誤：{0}', [details.exception]),
                style: const TextStyle(color: Colors.redAccent, fontSize: 13)),
          ),
        ),
      );
  MediaKit.ensureInitialized();
  // Persisted crash/error log + breadcrumbs (exportable in
  // Settings > About). Never blocks startup.
  unawaited(CrashLog.install());
  final settings = await SettingsStore.load();
  L10n.setLanguage(settings.language);
  OpenCoordinator.instance.start();

  // External open (Windows file association / Android VIEW-SEND) =
  // player-only mode: straight to playback, no library, back/close
  // exits to the source app. Icon launch has no items -> library.
  var initialItems = const <OpenItem>[];
  if (Platform.isWindows) {
    initialItems =
        parseCommandLineArgs(args, exists: (path) => File(path).existsSync());
    // Register file associations (HKCU, no admin) whenever the
    // exe path or registration version changes. This must start
    // BEFORE the single-instance forward below: opening a video
    // while WMP is already running used to forward and exit(0)
    // before registration ever ran, so an upgraded portable
    // build could keep serving Explorer the garbled type label
    // written by the old version indefinitely (preview.9,
    // 2026-12-23). On the forward path we await it (bounded)
    // because exit(0) would kill the unawaited future.
    final associationRegistration = autoRegisterWindowsAssociations(settings);
    if (settings.boolOf('singleInstance', true) &&
        await SingleInstance.forwardIfRunning(initialItems)) {
      // Handed to the running instance (library session plays it and
      // back returns to the library; player-only session swaps the
      // file and still exits on close). Exit before any window.
      await associationRegistration.timeout(const Duration(seconds: 5),
          onTimeout: () {});
      exit(0);
    }
    unawaited(associationRegistration);
    await windowManager.ensureInitialized();
    await Future.wait([
      windowManager.setTitle('WMP'),
      windowManager.setMinimumSize(const Size(720, 480)),
      if (settings.boolOf('alwaysOnTop', false))
        windowManager.setAlwaysOnTop(true),
    ]);
  } else if (Platform.isAndroid) {
    initialItems = await OpenCoordinator.instance.initialAndroidItems();
  }
  runApp(WmpApp(settings: settings, initialItems: initialItems));
  // Automatic perf + GPU diagnostics (About > 診斷資訊): measured
  // in-app, no manual benchmarking. First frame = startup done.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    settings.setStringSilent(diagPerfKey,
        perfDiagText(startupMs: _startupWatch.elapsedMilliseconds));
  });
  if (Platform.isWindows) {
    unawaited(() async {
      try {
        final adapters =
            await _windowChannel.invokeListMethod<String>('gpuAdapters');
        settings.setStringSilent(diagGpuKey, gpuDiagText(adapters ?? const []));
      } catch (e, st) {
        CrashLog.recordCaught('main.dart:146', e, st);
        settings.setStringSilent(diagGpuKey, gpuDiagText(const []));
      }
    }());
  }
  if (Platform.isWindows) {
    // Opened from Explorer: come to the front, never sit behind
    // the Explorer window. The runner also does this on first
    // frame; this covers the Dart-side window setup finishing
    // after that. Not always-on-top: once shown, normal z-order.
    if (initialItems.isNotEmpty) {
      unawaited(bringWmpWindowToFront());
    }
    if (settings.boolOf('singleInstance', true)) {
      await SingleInstance.startServer((items) async {
        await windowManager.show();
        await windowManager.restore();
        await bringWmpWindowToFront();
        OpenCoordinator.instance.emitExternal(items);
      });
    }
  }
}

const _windowChannel = MethodChannel('wmp/window');

/// Native foreground activation (AttachThreadInput +
/// SetForegroundWindow + BringWindowToTop in the runner).
/// windowManager.focus() alone is refused by the Windows
/// foreground lock when another app (Explorer) is foreground.
/// Falls back to focus() if the channel is unavailable.
Future<void> bringWmpWindowToFront() async {
  try {
    await _windowChannel.invokeMethod<void>('bringToFront');
  } catch (e, st) {
    CrashLog.recordCaught('main.dart:180', e, st);
    try {
      await windowManager.focus();
    } catch (e, st) {
      CrashLog.recordCaught('main.dart:183', e, st);
    }
  }
}

/// Writes the full Windows association registry set (ProgIds,
/// Capabilities, Applications folder) for this exe via one
/// reg.exe import into HKCU. Returns true only after reading the
/// ProgId label back and seeing the expected value — a silent
/// failure here left garbled type names in Explorer for days
/// (2026-12-23), so failures go to the crash log.
Future<bool> registerWindowsAssociations() async {
  try {
    final regFile = File('${Directory.systemTemp.path}\\wmp-associations.reg');
    // UTF-16LE with BOM: a UTF-8 .reg makes reg.exe garble any
    // non-ASCII value (Explorer Details showed mojibake).
    await regFile.writeAsBytes(
        windowsAssociationRegFileBytes(Platform.resolvedExecutable));
    final result = await Process.run('reg.exe', ['import', regFile.path]);
    if (result.exitCode != 0) {
      CrashLog.record('assoc-register',
          'reg import exit ${result.exitCode}: ${result.stderr}');
      return false;
    }
    final check = await Process.run('reg.exe', [
      'query',
      r'HKCU\Software\Classes\WMP.Video',
      '/ve',
    ]);
    if (check.exitCode != 0 || !'${check.stdout}'.contains('WMP Video')) {
      CrashLog.record('assoc-register',
          'readback mismatch exit ${check.exitCode}: ${check.stdout} ${check.stderr}');
      return false;
    }
    // Ask Explorer to refresh association icons/lists.
    unawaited(Process.run('ie4uinit.exe', ['-show']).catchError((e, st) {
      CrashLog.recordCaught('main.dart:219', e, st);
      return ProcessResult(0, 0, '', '');
    }));
    return true;
  } catch (e) {
    CrashLog.record('assoc-register', e);
    return false;
  }
}

/// Register associations once per exe location + registration
/// version. No portable.txt gate: the user runs the portable
/// build only, preview.9 still showed the garbled type label,
/// and a lost marker file or a forwarded launch must not strand
/// stale HKCU values. HKCU needs no admin.
Future<void> autoRegisterWindowsAssociations(SettingsStore settings) async {
  final exe = Platform.resolvedExecutable;
  if (!shouldRegisterWindowsAssociations(
      settings.stringOf('assocRegisteredExe', ''), exe)) {
    return;
  }
  if (await registerWindowsAssociations()) {
    settings.setString('assocRegisteredExe', windowsAssociationMarker(exe));
  }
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
  WmpApp({super.key, required this.settings, this.initialItems = const []});

  final _navigatorKey = GlobalKey<NavigatorState>();

  final SettingsStore settings;
  final List<OpenItem> initialItems;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: settings,
      builder: (_, __) => MaterialApp(
        navigatorKey: _navigatorKey,
        title: 'WMP',
        debugShowCheckedModeBanner: false,
        theme: wmpTheme(settings.theme),
        locale: L10n.locale,
        supportedLocales: const [Locale('zh', 'TW'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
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
        home: HomeShell(settings: settings, initialItems: initialItems),
      ),
    );
  }
}

/// App theme (both settled palettes). Top-level so the UI
/// self-check can render pages with the real theme.
ThemeData wmpTheme(AppTheme t) {
  final scheme = switch (t) {
    // 石墨柔和 (default)
    AppTheme.graphite => const ColorScheme.dark(
        primary: Color(0xFFD7E3EE),
        onPrimary: Color(0xFF14181D),
        primaryContainer: Color(0xFF46627E),
        onPrimaryContainer: Color(0xFFFFFFFF),
        secondary: Color(0xFF9FB0BE),
        secondaryContainer: Color(0xFF3A4654),
        onSecondaryContainer: Color(0xFFE8ECEF),
        surface: Color(0xFF0C0F13),
        onSurface: Color(0xFFEDF0F3),
        onSurfaceVariant: Color(0xFFB4C0CC),
        surfaceContainerLowest: Color(0xFF080A0D),
        surfaceContainerLow: Color(0xFF141920),
        surfaceContainer: Color(0xFF1D242E),
        surfaceContainerHigh: Color(0xFF28313D),
        surfaceContainerHighest: Color(0xFF333E4B),
        outline: Color(0xFF6B7A89),
        outlineVariant: Color(0xFF3D4856),
      ),
    // 影院黑金
    AppTheme.blackGold => const ColorScheme.dark(
        primary: Color(0xFFD8B36A),
        onPrimary: Color(0xFF1A1408),
        primaryContainer: Color(0xFF7A5E26),
        onPrimaryContainer: Color(0xFFFFFFFF),
        secondary: Color(0xFFC9A85C),
        secondaryContainer: Color(0xFF55431F),
        onSecondaryContainer: Color(0xFFF2EDE3),
        surface: Color(0xFF0B0A08),
        onSurface: Color(0xFFF3EEE2),
        onSurfaceVariant: Color(0xFFC6B995),
        surfaceContainerLowest: Color(0xFF080706),
        surfaceContainerLow: Color(0xFF171410),
        surfaceContainer: Color(0xFF211C14),
        surfaceContainerHigh: Color(0xFF2E2719),
        surfaceContainerHighest: Color(0xFF3D3420),
        outline: Color(0xFF8A7648),
        outlineVariant: Color(0xFF4A3F27),
      ),
  };
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    fontFamilyFallback: const ['Noto Sans TC', 'Microsoft JhengHei'],
    textTheme: TextTheme(
      titleLarge: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.2,
          color: scheme.onSurface),
      titleMedium: TextStyle(
          fontSize: 14, fontWeight: FontWeight.w600, color: scheme.onSurface),
      bodyMedium: TextStyle(fontSize: 13, color: scheme.onSurface),
      bodySmall: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
      labelLarge: TextStyle(fontSize: 13, color: scheme.onSurface),
    ),
    cardTheme: CardThemeData(
      color: scheme.surfaceContainer,
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(settingsCardRadius),
        side: BorderSide(color: scheme.outlineVariant, width: 0.7),
      ),
    ),
    iconTheme: IconThemeData(color: scheme.onSurface, size: 20),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStatePropertyAll(scheme.onSurface),
        visualDensity: VisualDensity.compact,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        ),
        textStyle: const WidgetStatePropertyAll(
            TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        ),
        textStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 13)),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: scheme.surfaceContainerHighest,
      selectedColor: scheme.primaryContainer,
      checkmarkColor: scheme.onPrimaryContainer,
      side: BorderSide(color: scheme.outlineVariant, width: 0.7),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      labelStyle: TextStyle(fontSize: 12, color: scheme.onSurface),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: scheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: scheme.outlineVariant, width: 0.7),
      ),
      textStyle: TextStyle(fontSize: 13, color: scheme.onSurface),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: scheme.primary,
      linearTrackColor: scheme.surfaceContainerHighest,
    ),
    // Big title aligns with section titles below (12 padding + 4),
    // same position on every page.
    appBarTheme: AppBarTheme(
      titleSpacing: 16,
      leadingWidth: 48,
      centerTitle: false,
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.2,
          color: scheme.onSurface),
      iconTheme: IconThemeData(color: scheme.onSurface, size: 20),
      actionsIconTheme: IconThemeData(color: scheme.onSurface, size: 20),
    ),
    // Rounded rectangles everywhere, never pills/capsules.
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(settingsInnerRadius)),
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
      height: 60,
      backgroundColor: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      indicatorColor: scheme.primaryContainer,
      indicatorShape:
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: scheme.surfaceContainerLow,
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
      backgroundColor: scheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outlineVariant, width: 0.7),
      ),
      titleTextStyle: TextStyle(
          fontSize: 16, fontWeight: FontWeight.w700, color: scheme.onSurface),
      contentTextStyle: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant),
    listTileTheme: ListTileThemeData(
      dense: true,
      visualDensity: VisualDensity.compact,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    // No tooltips anywhere in the app.
    tooltipTheme: const TooltipThemeData(
      triggerMode: TooltipTriggerMode.manual,
      showDuration: Duration.zero,
      waitDuration: Duration(days: 365),
    ),
  );
}

class HomeShell extends StatefulWidget {
  const HomeShell(
      {super.key, required this.settings, this.initialItems = const []});

  final SettingsStore settings;

  /// Non-empty only for external opens: player-only mode.
  final List<OpenItem> initialItems;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

/// Thumbnail attempt plan: 3s first (past logos), 1s for clips
/// shorter than 3s, then later points when the frame is probably
/// blank/black. Pure so the plan is unit-tested.
const List<int> thumbAttemptSeconds = [3, 1, 8, 15];

/// A 640x360 JPEG of a black/blank frame compresses to a few KB;
/// real frames are far larger. Below this, try another timestamp.
bool isProbablyBlankThumb(int bytes) => bytes < 6000;

/// Windows thumbnails must come from libmpv frame grabs, never from
/// fc_native_video_thumbnail: its Windows backend asks the Shell
/// thumbnail cache (IThumbnailCache), and because WMP is the
/// registered handler with no thumbnail provider of its own, the
/// Shell hands back the WMP app icon as the "thumbnail" — every
/// video row showed the app icon. Pure for tests.
bool thumbUsesLibmpv({required bool isWindows}) => isWindows;

/// Cache namespace per generation path. v6 on Windows: v5 entries
/// there are app-icon bitmaps saved as thumbnails and must not be
/// served again. Android v5 entries are real frames; keep them.
String thumbCachePrefix({required bool isWindows}) =>
    isWindows ? 'wmp_thumb_v6' : 'wmp_thumb_v5';

/// Folder representative candidates: first video files in the
/// folder's current order (audio never represents a folder that has
/// video), so one unsupported/black first file cannot leave the
/// whole folder without a preview.
List<String> folderThumbCandidates(List<String> paths, {int max = 5}) {
  final videos = paths.where((p) => !isAudioSource(p)).toList();
  final picked = videos.isNotEmpty ? videos : paths;
  return picked.take(max).toList();
}

/// mpvEx-density library rows (user: previous cards were too big).
/// Folder rows: square icon tile + compact text, fixed height.
/// Video/history rows: preview ~37% of a phone screen wide at a
/// true 16:9, so roughly 7-8 rows fit on one phone screen.
const double folderRowHeight = 88;
const double folderTileSize = 68;
const double libraryRowGap = 4;
const double videoRowVerticalPadding = 6;

/// Preview size for a list row of [rowWidth] (inside list padding).
/// Phone row ~328dp -> ~131x74 preview (~37% of a 360dp screen).
Size previewSizeFor(double rowWidth) {
  final width = (rowWidth * 0.40).clamp(120.0, 168.0);
  return Size(width, width * 9 / 16);
}

/// Total video/history row height at [rowWidth], excluding the
/// separator gap. Locked by tests so rows cannot balloon again.
double videoRowHeightFor(double rowWidth) =>
    previewSizeFor(rowWidth).height + videoRowVerticalPadding * 2;

/// Remaining-unwatched badge for a folder, from real watch history
/// only: shown when some (not all) of the folder has been watched,
/// so it never just duplicates the total-count chip. 0 = no badge.
int unwatchedBadgeCount(List<String> paths, Set<String> watched) {
  final seen = paths.where(watched.contains).length;
  final unseen = paths.length - seen;
  return (seen > 0 && unseen > 0) ? unseen : 0;
}

/// Short location shown under a folder name: just the parent folder,
/// never the full path (which repeats the folder name at its end and
/// reads like a debug dump). The full path stays in the long-press
/// remove dialog, where it is the thing being confirmed.
String folderLocationLabel(String dirPath) {
  final parts =
      dirPath.split(RegExp(r'[/\\]')).where((e) => e.isNotEmpty).toList();
  if (parts.length < 2) return '';
  final parent = parts[parts.length - 2];
  // Android internal storage root: /storage/emulated/<userId>/<folder>
  // (0 for the primary user, another id inside Secure Folder).
  if (int.tryParse(parent) != null && parts.contains('emulated')) {
    return tr('內部儲存空間');
  }
  return parent;
}

/// Real video thumbnail, generated natively and cached on disk.
///
/// Failure handling (preview.28 showed missing/black previews):
/// several timestamps are tried, blank frames are rejected by size,
/// partial/empty files are deleted instead of being served as cache
/// hits, failures retry after a cooldown instead of being cached
/// for the whole session, and folder previews fall through to the
/// next candidate file. Diagnostics are visible in Settings > About.
class VideoThumb extends StatefulWidget {
  const VideoThumb(
      {super.key,
      required this.path,
      this.fallbackPaths = const [],
      this.radius = 10});
  final String path;
  final List<String> fallbackPaths;
  final double radius;

  static int diagOk = 0;
  static int diagFailed = 0;
  static String lastDiagnostic = tr('尚未生成');

  @override
  State<VideoThumb> createState() => _VideoThumbState();
}

class _VideoThumbState extends State<VideoThumb> {
  static final _cache = <String, String>{};
  static final _inFlight = <String, Future<String?>>{};
  static final _retryAt = <String, DateTime>{};
  static final List<void Function(int)> _waiters = [];
  static final Set<int> _freeSlots = {0, 1};

  /// Two thumbnail slots; on Windows each slot owns a reusable
  /// libmpv player (creating one per thumbnail paid full mpv init
  /// + decoder setup for every row). Idle players are disposed
  /// after 30s so they never hold decoder/memory indefinitely.
  static final List<Player?> _thumbPlayers = [null, null];
  static Timer? _thumbIdleTimer;

  static Future<int> _acquire() async {
    _thumbIdleTimer?.cancel();
    if (_freeSlots.isNotEmpty) {
      final slot = _freeSlots.first;
      _freeSlots.remove(slot);
      return slot;
    }
    final completer = Completer<int>();
    _waiters.add(completer.complete);
    return completer.future;
  }

  static void _release(int slot) {
    if (_waiters.isNotEmpty) {
      _waiters.removeAt(0)(slot);
    } else {
      _freeSlots.add(slot);
      _thumbIdleTimer?.cancel();
      _thumbIdleTimer = Timer(const Duration(seconds: 30), () {
        for (var i = 0; i < _thumbPlayers.length; i++) {
          final player = _thumbPlayers[i];
          _thumbPlayers[i] = null;
          if (player != null) unawaited(player.dispose());
        }
      });
    }
  }

  late Future<String?> _future;

  Future<String?> _resolve() async {
    for (final path in [widget.path, ...widget.fallbackPaths]) {
      if (isAudioSource(path)) continue;
      final result = await _thumbFor(path);
      if (result != null) return result;
    }
    return null;
  }

  static Future<String?> _thumbFor(String path) {
    final cached = _cache[path];
    if (cached != null) return Future.value(cached);
    final retryAt = _retryAt[path];
    if (retryAt != null && DateTime.now().isBefore(retryAt)) {
      return Future.value(null);
    }
    final existing = _inFlight[path];
    if (existing != null) return existing;
    final future = _generate(path).then((result) {
      _inFlight.remove(path);
      if (result != null) _cache[path] = result;
      return result;
    }, onError: (Object e) {
      _inFlight.remove(path);
      VideoThumb.diagFailed++;
      VideoThumb.lastDiagnostic = trf('生成失敗：{0}', [e]);
      _retryAt[path] = DateTime.now().add(const Duration(minutes: 3));
      return null;
    });
    _inFlight[path] = future;
    return future;
  }

  @override
  void initState() {
    super.initState();
    _future = _resolve();
  }

  @override
  void didUpdateWidget(VideoThumb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path ||
        oldWidget.fallbackPaths.length != widget.fallbackPaths.length) {
      _future = _resolve();
    }
  }

  static Future<String?> _generate(String path) async {
    // Never compete with playback for decoder resources: queued
    // thumbnails wait until the player closes (library-initiated
    // playback shares this isolate, so the flag is accurate there).
    while (PlayerActivity.isActive) {
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
    final dir = await getTemporaryDirectory();
    // Key includes mtime+size so a replaced file gets a fresh thumb.
    final stat = await File(path).stat();
    final key =
        '${path.hashCode.toUnsigned(32).toRadixString(16)}_${stat.modified.millisecondsSinceEpoch}_${stat.size}';
    final prefix = thumbCachePrefix(isWindows: Platform.isWindows);
    final dest = '${dir.path}/${prefix}_$key.jpg';
    final cached = File(dest);
    if (cached.existsSync() && cached.lengthSync() > 0) return dest;
    final slot = await _acquire();
    try {
      if (thumbUsesLibmpv(isWindows: Platform.isWindows)) {
        final grabbed = await _grabFrameWithLibmpv(path, dest, slot);
        if (grabbed == null) {
          VideoThumb.diagFailed++;
          VideoThumb.lastDiagnostic = tr('生成失敗（libmpv 抓幀失敗）');
          _retryAt[path] = DateTime.now().add(const Duration(minutes: 3));
          return null;
        }
        VideoThumb.diagOk++;
        VideoThumb.lastDiagnostic = trf('成功 {0}KB（libmpv）', [grabbed ~/ 1024]);
        _retryAt.remove(path);
        return dest;
      }
      String? bestFile;
      var bestBytes = 0;
      for (final sec in thumbAttemptSeconds) {
        final attempt = '${dir.path}/${prefix}_${key}_$sec.jpg';
        bool ok;
        try {
          ok = await FcNativeVideoThumbnail()
              .saveThumbnailToFile(
                srcFile: path,
                destFile: attempt,
                width: 640,
                height: 360,
                quality: 92,
                at: FcVideoThumbnailTime(sec, FcVideoThumbnailTimeUnit.seconds),
              )
              .timeout(const Duration(seconds: 8));
        } catch (e, st) {
          CrashLog.recordCaught('main.dart:821', e, st);
          ok = false;
        }
        final file = File(attempt);
        final bytes = (ok && file.existsSync()) ? file.lengthSync() : 0;
        if (bytes <= 0) {
          // Partial/empty output must never become a cache hit.
          try {
            if (file.existsSync()) file.deleteSync();
          } catch (e, st) {
            CrashLog.recordCaught('main.dart:830', e, st);
          }
          // 3s failing may be a short clip (try 1s); failing at 1s
          // too means the retriever cannot read this format at all,
          // so later timestamps would only waste decoder time.
          if (sec == 1) break;
          continue;
        }
        if (bytes > bestBytes) {
          if (bestFile != null) {
            try {
              File(bestFile).deleteSync();
            } catch (e, st) {
              CrashLog.recordCaught('main.dart:841', e, st);
            }
          }
          bestFile = attempt;
          bestBytes = bytes;
        } else {
          try {
            file.deleteSync();
          } catch (e, st) {
            CrashLog.recordCaught('main.dart:848', e, st);
          }
        }
        if (!isProbablyBlankThumb(bestBytes)) break;
      }
      if (bestFile == null) {
        VideoThumb.diagFailed++;
        VideoThumb.lastDiagnostic = tr('生成失敗（格式不支援或無權限）');
        _retryAt[path] = DateTime.now().add(const Duration(minutes: 3));
        return null;
      }
      try {
        File(bestFile).renameSync(dest);
      } catch (e, st) {
        CrashLog.recordCaught('main.dart:860', e, st);
        return bestFile;
      }
      VideoThumb.diagOk++;
      VideoThumb.lastDiagnostic = trf('成功 {0}KB', [bestBytes ~/ 1024]);
      _retryAt.remove(path);
      return dest;
    } catch (e) {
      VideoThumb.diagFailed++;
      VideoThumb.lastDiagnostic = trf('生成失敗：{0}', [e]);
      _retryAt[path] = DateTime.now().add(const Duration(minutes: 3));
      return null;
    } finally {
      _release(slot);
    }
  }

  /// Windows real-frame thumbnail via a throwaway libmpv player
  /// (same proven pattern as the duplicate fingerprint scanner):
  /// vo/ao null, copy-back hwdec so frames are in system memory,
  /// vf downscale to fit 640x360 keeping aspect, seek + screenshot.
  /// Returns bytes written, or null. Never falls back to the Shell
  /// icon. Playback is never touched; caller holds the thumb slot
  /// and has already waited for the player to close.
  static Future<int?> _grabFrameWithLibmpv(
      String path, String dest, int slot) async {
    Player? player;
    try {
      player = _thumbPlayers[slot];
      final fresh = player == null;
      player ??= Player(
        configuration: const PlayerConfiguration(
          vo: 'null',
          bufferSize: 8 * 1024 * 1024,
        ),
      );
      _thumbPlayers[slot] = player;
      final platform = player.platform;
      if (platform is! NativePlayer) return null;
      Future<void> opt(String k, String v) async {
        try {
          await platform
              .setProperty(k, v)
              .timeout(const Duration(milliseconds: 800));
        } catch (e, st) {
          CrashLog.recordCaught('main.dart:904', e, st);
        }
      }

      if (fresh) {
        await opt('ao', 'null');
        await opt('aid', 'no');
        await opt('sid', 'no');
        await opt('sub-visibility', 'no');
        await opt('hwdec', 'auto-copy');
        await opt('hr-seek', 'yes');
      }
      await player
          .open(Media(path), play: false)
          .timeout(const Duration(seconds: 10));
      var duration = 0.0;
      for (var i = 0; i < 25; i++) {
        duration = player.state.duration.inMilliseconds / 1000;
        if (duration > 0) break;
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      if (duration <= 0) return null;
      await opt(
          'vf', 'lavfi=[scale=640:360:force_original_aspect_ratio=decrease]');
      List<int>? best;
      for (final sec in thumbAttemptSeconds) {
        if (PlayerActivity.isActive) return null;
        final t = sec < duration ? sec.toDouble() : duration / 2;
        try {
          await player
              .seek(Duration(milliseconds: (t * 1000).round()))
              .timeout(const Duration(seconds: 3));
        } catch (e, st) {
          CrashLog.recordCaught('main.dart:935', e, st);
          continue;
        }
        for (var i = 0; i < 40; i++) {
          var seeking = 'yes';
          var pos = -1.0;
          try {
            seeking = await platform
                .getProperty('seeking')
                .timeout(const Duration(milliseconds: 500));
            pos = double.tryParse(await platform
                    .getProperty('time-pos')
                    .timeout(const Duration(milliseconds: 500))) ??
                -1;
          } catch (e, st) {
            CrashLog.recordCaught('main.dart:949', e, st);
          }
          if (seeking == 'no' && (pos - t).abs() <= 1.0) break;
          await Future<void>.delayed(const Duration(milliseconds: 75));
        }
        var bytes = await player
            .screenshot(format: 'image/jpeg')
            .timeout(const Duration(seconds: 4))
            .catchError((e, st) {
          CrashLog.recordCaught('main.dart:956', e, st);
          return null;
        });
        if (bytes == null || bytes.isEmpty) {
          // Paused seek sometimes has no frame ready until playback
          // runs briefly (audio is null, nothing is heard).
          try {
            await player.play();
            await Future<void>.delayed(const Duration(milliseconds: 180));
            await player.pause();
            bytes = await player
                .screenshot(format: 'image/jpeg')
                .timeout(const Duration(seconds: 4));
          } catch (e, st) {
            CrashLog.recordCaught('main.dart:967', e, st);
          }
        }
        if (bytes == null || bytes.isEmpty) {
          if (sec == 1) break;
          continue;
        }
        if (best == null || bytes.length > best.length) best = bytes;
        if (!isProbablyBlankThumb(best.length)) break;
        if (sec == 1 && duration <= 3) break;
      }
      if (best == null || best.isEmpty) return null;
      await File(dest).writeAsBytes(best, flush: true);
      return best.length;
    } catch (e, st) {
      CrashLog.recordCaught('main.dart:980', e, st);
      // A wedged shared player must not poison later thumbnails:
      // drop it, the next grab in this slot creates a fresh one.
      _thumbPlayers[slot] = null;
      try {
        await player?.dispose().timeout(const Duration(seconds: 2));
      } catch (e, st) {
        CrashLog.recordCaught('main.dart:986', e, st);
      }
      return null;
    } finally {
      // Release the decoder between files; the player itself is
      // reused for the next thumbnail in this slot.
      try {
        await player?.stop().timeout(const Duration(seconds: 2));
      } catch (e, st) {
        CrashLog.recordCaught('main.dart:993', e, st);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget placeholder(IconData icon) => ClipRRect(
          borderRadius: BorderRadius.circular(widget.radius),
          child: Container(
            color: scheme.surfaceContainerHighest,
            child: Center(child: Icon(icon, size: 26)),
          ),
        );
    if (isAudioSource(widget.path) &&
        widget.fallbackPaths.every(isAudioSource)) {
      return placeholder(Icons.music_note_outlined);
    }
    return FutureBuilder<String?>(
      future: _future,
      builder: (_, snap) {
        final file = snap.data;
        if (file == null) return placeholder(Icons.movie_outlined);
        return ClipRRect(
          borderRadius: BorderRadius.circular(widget.radius),
          child: Image.file(
            File(file),
            fit: BoxFit.cover,
            cacheWidth: 640,
            errorBuilder: (_, __, ___) => placeholder(Icons.movie_outlined),
          ),
        );
      },
    );
  }
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;
  StreamSubscription<List<OpenItem>>? _openSub;

  /// Launch update check runs once per process, library launches
  /// only: an external-open player-only session must never get an
  /// update popup over the video.
  static bool _launchUpdateChecked = false;
  Timer? _launchUpdateTimer;

  bool get _playerOnly => widget.initialItems.isNotEmpty;

  @override
  void initState() {
    super.initState();
    if (!_playerOnly && !_launchUpdateChecked) {
      _launchUpdateChecked = true;
      // Silent check on every app open (per update channel):
      // popup only when a newer build exists, no dialog and no
      // error surface when up to date or offline. Delayed past
      // first frame so library rendering/scanning wins startup.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _launchUpdateTimer = Timer(const Duration(seconds: 2), () async {
          try {
            final update =
                await UpdateService.check(widget.settings.updateChannel);
            if (!mounted || update == null || PlayerActivity.isActive) {
              return;
            }
            await showUpdateDialog(context, widget.settings, known: update);
          } catch (e, st) {
            CrashLog.recordCaught('main.dart:1061', e, st);
            // Silent: manual check in Settings still reports.
          }
        });
      });
    }
    // Hot requests forwarded to this (library) session: play in a
    // pushed player page; back returns to the library. When a
    // player page is already open it swaps the file itself, and a
    // player-only session never reaches this listener as a push.
    _openSub = OpenCoordinator.instance.requests.listen((items) {
      if (!mounted || items.isEmpty || PlayerActivity.isActive) return;
      Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => PlayerPage(
          settings: widget.settings,
          path: items.first.source,
          title: items.first.title,
          items: items,
        ),
      ));
    });
  }

  @override
  void dispose() {
    if (_launchUpdateTimer?.isActive ?? false) {
      // Disposed before the check ran: let the next shell retry.
      _launchUpdateChecked = false;
    }
    _launchUpdateTimer?.cancel();
    _openSub?.cancel();
    super.dispose();
  }

  /// Player-only exit: Android finishes the player task (system
  /// returns to the file manager/gallery), Windows closes cleanly.
  /// Never falls through to the library.
  Future<void> _exitPlayerOnly() async {
    if (Platform.isAndroid) {
      await OpenCoordinator.instance.finishPlayer();
    } else if (Platform.isWindows) {
      await windowManager.close();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_playerOnly) {
      // Direct to playback: the library is not built at all, so
      // there is no flash of it and no scan competing for IO.
      final items = widget.initialItems;
      return PlayerPage(
        settings: widget.settings,
        path: items.first.source,
        title: items.first.title,
        items: items,
        onExit: _exitPlayerOnly,
      );
    }
    final narrow = widthClassOf(context) == WidthClass.compact;
    final pages = [
      LibraryPage(settings: widget.settings),
      HistoryPage(settings: widget.settings),
    ];
    const icons = [
      Icons.folder_outlined,
      Icons.history,
    ];
    final labels = [tr('媒體庫'), tr('紀錄')];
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

/// Update dialog geometry: one frame, buttons share one height
/// and split the width evenly, button radius concentric with
/// the 16dp dialog radius (16 - 6 inset = 10).
const double updateDialogButtonHeight = 40;
const double updateDialogButtonRadius = 10;

/// Shows the update popup. With [known] (auto check already
/// found a build) it opens straight on the version + change
/// list; without it, it checks first with live status. Never
/// auto-downloads: the user confirms on the button.
Future<void> showUpdateDialog(BuildContext context, SettingsStore settings,
    {UpdateInfo? known}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => UpdateDialog(settings: settings, known: known),
  );
}

/// Popup update window (never the bottom notification bar):
/// simple version title, scrollable bullet list of the release
/// notes in the middle, equal-size 關閉 / 下載更新 buttons.
class UpdateDialog extends StatefulWidget {
  const UpdateDialog({super.key, required this.settings, this.known});

  final SettingsStore settings;

  /// Update already found by the silent launch check.
  final UpdateInfo? known;

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

enum _UpdatePhase { checking, confirm, latest, downloading, done, failed }

class _UpdateDialogState extends State<UpdateDialog> {
  _UpdatePhase _phase = _UpdatePhase.checking;
  UpdateInfo? _update;
  double? _progress;

  @override
  void initState() {
    super.initState();
    _update = widget.known;
    if (_update != null) {
      _phase = _UpdatePhase.confirm;
    } else {
      _check();
    }
  }

  Future<void> _check() async {
    try {
      final update = await UpdateService.check(widget.settings.updateChannel);
      if (!mounted) return;
      setState(() {
        _update = update;
        _phase = update == null ? _UpdatePhase.latest : _UpdatePhase.confirm;
      });
    } catch (e, st) {
      CrashLog.recordCaught('main.dart:1250', e, st);
      if (mounted) setState(() => _phase = _UpdatePhase.failed);
    }
  }

  Future<void> _download() async {
    final update = _update;
    if (update == null) return;
    setState(() {
      _phase = _UpdatePhase.downloading;
      _progress = 0;
    });
    try {
      await UpdateService.downloadAndInstall(update, onProgress: (p) {
        if (mounted) setState(() => _progress = p);
      });
      if (mounted) {
        setState(() {
          _phase = _UpdatePhase.done;
          _progress = 1;
        });
      }
    } catch (e, st) {
      CrashLog.recordCaught('main.dart:1272', e, st);
      if (mounted) setState(() => _phase = _UpdatePhase.failed);
    }
  }

  String get _title => switch (_phase) {
        _UpdatePhase.confirm => trf('新版本 {0}{1}',
            [_update!.version, _update!.isPreview ? tr('（預覽版）') : '']),
        _UpdatePhase.downloading => trf('下載更新 {0}', [_update!.version]),
        _ => tr('更新'),
      };

  Widget _body() {
    switch (_phase) {
      case _UpdatePhase.checking:
        return Row(children: [
          SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2)),
          SizedBox(width: 12),
          Text(tr('檢查更新中…')),
        ]);
      case _UpdatePhase.latest:
        return Text(tr('已是最新版本'));
      case _UpdatePhase.failed:
        return Text(tr('更新失敗，請稍後再試'));
      case _UpdatePhase.downloading:
        final p = _progress ?? 0;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(trf('下載中… {0}%', [(p * 100).round()])),
            const SizedBox(height: 12),
            LinearProgressIndicator(value: p),
          ],
        );
      case _UpdatePhase.done:
        return Text(tr('下載完成，正在開啟安裝程式…'));
      case _UpdatePhase.confirm:
        final notes = parseReleaseNotes(_update!.notes);
        // Scrollable change list: long notes scroll inside the
        // dialog instead of stretching it off screen.
        return ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 320),
          child: SingleChildScrollView(
            key: const Key('updateNotesScroll'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (notes.isEmpty) Text(tr('（無更新說明）')),
                for (final note in notes)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('•  '),
                        Expanded(
                            child: Text(note,
                                style: const TextStyle(
                                    fontSize: 13.5, height: 1.4))),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        );
    }
  }

  Widget _button(String label, VoidCallback? onPressed,
      {bool filled = false, required Key key}) {
    final style = ButtonStyle(
      minimumSize:
          const WidgetStatePropertyAll(Size(0, updateDialogButtonHeight)),
      maximumSize: const WidgetStatePropertyAll(
          Size(double.infinity, updateDialogButtonHeight)),
      shape: WidgetStatePropertyAll(RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(updateDialogButtonRadius))),
      textStyle: const WidgetStatePropertyAll(
          TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
    );
    return SizedBox(
      height: updateDialogButtonHeight,
      child: filled
          ? FilledButton(
              key: key, style: style, onPressed: onPressed, child: Text(label))
          : OutlinedButton(
              key: key, style: style, onPressed: onPressed, child: Text(label)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final downloading = _phase == _UpdatePhase.downloading;
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
      contentPadding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      actionsPadding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      title: Text(_title),
      content: SizedBox(
        width: 420,
        child: _body(),
      ),
      actions: [
        Row(
          children: [
            Expanded(
              child: _button(
                tr('關閉'),
                downloading ? null : () => Navigator.pop(context),
                key: const Key('updateCloseButton'),
              ),
            ),
            if (_phase == _UpdatePhase.confirm) ...[
              const SizedBox(width: 8),
              Expanded(
                child: _button(tr('下載更新'), _download,
                    filled: true, key: const Key('updateDownloadButton')),
              ),
            ],
          ],
        ),
      ],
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
    icon: const Icon(Icons.settings_outlined, size: 20),
    onPressed: () => openSettings(context, settings),
  );
}

/// Video + audio: a main player scans and opens both.
final _videoExts = mediaExtensions.toSet();

/// Folder identity is the path, never the Directory object: dart:io
/// Directory has no == override, so after a rescan rebuilds entries
/// an identity comparison misses and the open folder must not fall
/// back to some other folder's videos.
bool sameFolderPath(String a, String b) {
  String norm(String p) {
    var s = p.replaceAll('\\', '/');
    while (s.length > 1 && s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    return Platform.isWindows ? s.toLowerCase() : s;
  }

  return norm(a) == norm(b);
}

/// How deep the library scan recurses below each root. The old
/// limit of 2 missed everything under Download/<a>/<b>/... — real
/// libraries nest deeper. 12 covers that; dot-folders and Android/
/// are still skipped, symlinks are not followed (no cycles), and
/// the per-directory mtime cache keeps repeat scans cheap.
const int libraryScanMaxDepth = 12;

/// ---- Hierarchical (tree) library browsing ----
/// Pure path helpers so the tree can be derived from the flat
/// scanned folder entries (only folders holding media directly)
/// plus the scan roots. Intermediate folders with no direct media
/// still appear because entries exist beneath them.

String _normPath(String p) {
  var s = p.replaceAll('\\', '/');
  while (s.length > 1 && s.endsWith('/')) {
    s = s.substring(0, s.length - 1);
  }
  return s;
}

bool _isUnder(String path, String parent) {
  final a = _normPath(path), b = _normPath(parent);
  final aa = Platform.isWindows ? a.toLowerCase() : a;
  final bb = Platform.isWindows ? b.toLowerCase() : b;
  return aa == bb || aa.startsWith('$bb/');
}

/// Immediate child folder paths of [current] that contain media
/// somewhere beneath them. [current] null = top level: the scan
/// roots' immediate children (Download, DCIM, ...), never the
/// root itself. Sorted by name.
List<String> treeChildFolders(
    List<String> entryPaths, List<String> roots, String? current) {
  final out = <String>{};
  if (current == null) {
    for (final root in roots) {
      final r = _normPath(root);
      for (final e in entryPaths) {
        final path = _normPath(e);
        if (!_isUnder(path, r) || sameFolderPath(path, r)) continue;
        final first = path.substring(r.length + 1).split('/').first;
        if (first.isNotEmpty) out.add('$r/$first');
      }
    }
  } else {
    final cur = _normPath(current);
    for (final e in entryPaths) {
      final path = _normPath(e);
      if (!_isUnder(path, cur) || sameFolderPath(path, cur)) continue;
      final rest = path.substring(cur.length + 1);
      final first = rest.split('/').first;
      if (first.isNotEmpty) out.add('$cur/$first');
    }
  }
  return out.toList()
    ..sort((a, b) => a
        .split('/')
        .last
        .toLowerCase()
        .compareTo(b.split('/').last.toLowerCase()));
}

/// Parent of [current] within the tree, or null at the top level.
/// A root's immediate child steps back to the top level, never
/// into (or above) the root itself.
String? treeParentPath(String current, List<String> roots) {
  final cur = _normPath(current);
  final i = cur.lastIndexOf('/');
  if (i <= 0) return null;
  final parent = cur.substring(0, i);
  if (roots.any((r) => sameFolderPath(r, parent) || sameFolderPath(r, cur))) {
    return null;
  }
  return parent;
}

class _DirScanCache {
  const _DirScanCache(
      {required this.depth,
      required this.dirModified,
      required this.videos,
      required this.sizes,
      required this.bytes,
      required this.subdirs});
  final int depth;
  final DateTime? dirModified;
  final List<File> videos;
  final Map<String, int> sizes;
  final int bytes;
  final List<Directory> subdirs;
}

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
///
/// The primary source is mpv's demuxer track-list (demux-w/h/fps,
/// exposed by media_kit as state.tracks): it is available as soon as
/// the file opens, with no video output, decoder, or surface.
/// videoParams / estimated-vf-fps are fallbacks only: they need a VO
/// and a decoded frame, which a paused probe player does not have.
/// Relying on them alone left resolution/fps empty on cards, and the
/// resulting duration-only result was then persisted as a permanent
/// cache hit, so the fields could never appear later either.
class VideoMeta {
  const VideoMeta({this.durationSec, this.width, this.height, this.fps});
  final int? durationSec;
  final int? width;
  final int? height;
  final double? fps;

  bool get hasAny => durationSec != null || height != null || fps != null;

  /// Only complete results may be persisted; a partial result cached
  /// as a hit would block re-probing for the missing fields forever.
  bool get isComplete =>
      durationSec != null && width != null && height != null && fps != null;

  /// Merge probe sources, track-list first. Non-positive = missing.
  factory VideoMeta.fromSources({
    int? durationSec,
    int? trackWidth,
    int? trackHeight,
    int? trackRotate,
    double? trackFps,
    int? paramsWidth,
    int? paramsHeight,
    double? containerFps,
    double? estimatedFps,
  }) {
    int? pos(int? v) => (v != null && v > 0) ? v : null;
    double? posF(double? v) => (v != null && v > 0) ? v : null;
    var w = pos(trackWidth) ?? pos(paramsWidth);
    var h = pos(trackHeight) ?? pos(paramsHeight);
    // Coded size vs display size for rotated (phone) video.
    if (w != null && h != null && (trackRotate == 90 || trackRotate == 270)) {
      final t = w;
      w = h;
      h = t;
    }
    return VideoMeta(
      durationSec: pos(durationSec),
      width: w,
      height: h,
      fps: posF(trackFps) ?? posF(containerFps) ?? posF(estimatedFps),
    );
  }
}

/// Resolution/fps chip label like `1080p@60`; null when there is
/// nothing real to show (never invent a spec).
String? resolutionFpsLabel(VideoMeta? meta,
    {required bool showResolution, required bool showFramerate}) {
  final res =
      (showResolution && meta?.height != null) ? '${meta!.height}p' : null;
  final fps = (showFramerate && meta?.fps != null) ? meta!.fps!.round() : null;
  if (res != null && fps != null) return '$res@$fps';
  if (res != null) return res;
  if (fps != null) return '${fps}fps';
  return null;
}

/// Small metadata chip shown on video/folder cards.
class MetaChip extends StatelessWidget {
  const MetaChip(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: scheme.outlineVariant, width: 0.6),
      ),
      child: Text(text,
          style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w500,
              color: scheme.onSurfaceVariant)),
    );
  }
}

class MetaProbe {
  static final _cache = <String, VideoMeta>{};
  static final _durationByPath = <String, int>{};
  static final _futures = <String, Future<VideoMeta?>>{};
  static final _failedAt = <String, DateTime>{};
  static final _retryAt = <String, DateTime>{};
  static bool _loaded = false;
  static bool _suspended = false;
  static bool get suspended => _suspended || PlayerActivity.isActive;
  static final List<void Function()> _waiters = [];

  /// Demuxer-only probing is cheap; two at a time keeps a slow file
  /// from stalling every card behind it.
  static int _active = 0;
  static const _maxConcurrent = 2;

  /// A failed probe is retried after this, not cached forever and
  /// not retried on every rebuild.
  static const _retryCooldown = Duration(minutes: 5);

  // V2: the V1 cache may hold duration-only entries persisted by the
  // old probe; ignoring it forces one clean re-probe per file.
  // V3: V2 probes ran with vid=no, which left resolution/fps empty
  // on device; ignore any V2 entries and re-probe cleanly.
  static const _cacheKey = 'videoMetaCacheV3';

  /// Visible probe diagnostics (settings > about). Never silent:
  /// the last probe outcome is always readable on device.
  static String lastDiagnostic = tr('尚未探測');
  static int diagComplete = 0;
  static int diagPartial = 0;
  static int diagFailed = 0;

  /// Decode persisted cache lines, keeping complete entries only.
  /// Partial lines are dropped so those files get re-probed.
  static Map<String, VideoMeta> decodeCache(String raw) {
    final out = <String, VideoMeta>{};
    for (final line in raw.split('\n')) {
      final f = line.split('|');
      if (f.length != 7) continue;
      final meta = VideoMeta(
        durationSec: int.tryParse(f[3]),
        width: int.tryParse(f[4]),
        height: int.tryParse(f[5]),
        fps: double.tryParse(f[6]),
      );
      if (!meta.isComplete) continue;
      out['${f[0]}|${f[1]}|${f[2]}'] = meta;
    }
    return out;
  }

  /// Encode complete entries only, capped at the newest 500.
  static String encodeCache(Map<String, VideoMeta> cache) {
    final entries = cache.entries.where((e) => e.value.isComplete).toList();
    final capped =
        entries.length > 500 ? entries.sublist(entries.length - 500) : entries;
    return capped
        .map((e) =>
            '${e.key}|${e.value.durationSec}|${e.value.width}|${e.value.height}|${e.value.fps}')
        .join('\n');
  }

  static void ensureLoaded(SettingsStore settings) {
    if (_loaded) return;
    _loaded = true;
    PlayerActivity.active.addListener(() {
      if (!PlayerActivity.isActive) _wakeWaiters();
    });
    _cache.addAll(decodeCache(settings.stringOf(_cacheKey, '')));
    for (final e in _cache.entries) {
      final path = e.key.split('|').first;
      if (e.value.durationSec != null) {
        _durationByPath[path] = e.value.durationSec!;
      }
    }
  }

  /// Cached duration for sorting; null when not probed yet.
  static int? cachedDuration(String path) => _durationByPath[path];

  static Future<void> _acquire() async {
    if (!suspended && _active < _maxConcurrent) {
      _active++;
      return;
    }
    final completer = Completer<void>();
    _waiters.add(completer.complete);
    // The slot is reserved by _wakeWaiters before completing us.
    await completer.future;
  }

  static void _wakeWaiters() {
    while (!suspended && _active < _maxConcurrent && _waiters.isNotEmpty) {
      _active++;
      _waiters.removeAt(0)();
    }
  }

  static void _release() {
    _active--;
    _wakeWaiters();
  }

  /// Pause probing while the player is open so it never competes
  /// with playback for decoder resources.
  static void setSuspended(bool value) {
    _suspended = value;
    if (!value) _wakeWaiters();
  }

  static Future<VideoMeta?> get(SettingsStore settings, String path) {
    ensureLoaded(settings);
    final existing = _futures[path];
    if (existing != null) {
      final retryAt = _retryAt[path];
      if (retryAt == null || DateTime.now().isBefore(retryAt)) {
        return existing;
      }
      // Retry time reached (failed / partial / aborted probe):
      // fall through and probe again instead of serving the stale
      // result for the whole session.
    }
    final future = _probe(settings, path);
    _futures[path] = future;
    return future;
  }

  /// Parse direct mpv track-list sub-properties
  /// (track-list/N/type, demux-w/h/fps/rotate) into meta fields.
  /// Pure and unit-tested; bypasses media_kit state parsing.
  static ({int? w, int? h, double? fps, int? rotate}) parseTrackProps(
      Map<String, String> props) {
    final count = int.tryParse(props['count'] ?? '') ?? 0;
    for (var i = 0; i < count; i++) {
      if (props['$i/type'] != 'video') continue;
      if (props['$i/image'] == 'yes') continue;
      final h = int.tryParse(props['$i/demux-h'] ?? '');
      if (h == null || h <= 0) continue;
      return (
        w: int.tryParse(props['$i/demux-w'] ?? ''),
        h: h,
        fps: double.tryParse(props['$i/demux-fps'] ?? ''),
        rotate: int.tryParse(props['$i/demux-rotate'] ?? ''),
      );
    }
    return (w: null, h: null, fps: null, rotate: null);
  }

  static Future<Map<String, String>> _readTrackProps(
      NativePlayer platform) async {
    final props = <String, String>{};
    Future<String> get(String name) async {
      try {
        return await platform
            .getProperty(name)
            .timeout(const Duration(milliseconds: 800));
      } catch (e, st) {
        CrashLog.recordCaught('main.dart:1712', e, st);
        return '';
      }
    }

    props['count'] = await get('track-list/count');
    final count = int.tryParse(props['count']!) ?? 0;
    for (var i = 0; i < count && i < 16; i++) {
      for (final field in [
        'type',
        'image',
        'demux-w',
        'demux-h',
        'demux-fps',
        'demux-rotate'
      ]) {
        props['$i/$field'] = await get('track-list/$i/$field');
      }
    }
    return props;
  }

  static VideoTrack? _videoTrack(Player player) {
    final tracks = player.state.tracks.video
        .where((t) => t.id != 'no' && t.id != 'auto' && t.image != true)
        .toList();
    for (final t in tracks) {
      if ((t.h ?? 0) > 0) return t;
    }
    return tracks.firstOrNull;
  }

  static Future<double?> _fpsProperty(
      NativePlayer platform, String name) async {
    try {
      final v = double.tryParse(await platform
          .getProperty(name)
          .timeout(const Duration(milliseconds: 800)));
      return (v != null && v > 0) ? v : null;
    } catch (e, st) {
      CrashLog.recordCaught('main.dart:1751', e, st);
      return null;
    }
  }

  static Future<void> _setProp(
      NativePlayer platform, String name, String value) async {
    try {
      await platform
          .setProperty(name, value)
          .timeout(const Duration(milliseconds: 800));
    } catch (e, st) {
      CrashLog.recordCaught('main.dart:1762', e, st);
    }
  }

  static Future<VideoMeta?> _probe(SettingsStore settings, String path) async {
    try {
      final stat = await File(path).stat();
      final key = '$path|${stat.modified.millisecondsSinceEpoch}|${stat.size}';
      final hit = _cache[key];
      if (hit != null) return hit;
      await _acquire();
      try {
        final player = Player(
          configuration: const PlayerConfiguration(
            vo: 'null',
            bufferSize: 4 * 1024 * 1024,
          ),
        );
        try {
          final platform = player.platform;
          if (platform is NativePlayer) {
            // vo/ao null + software decode only. Do NOT set vid=no:
            // with no video track selected, container-fps and
            // video-params stay empty and cards showed duration
            // only on device (preview.23).
            await _setProp(platform, 'ao', 'null');
            await _setProp(platform, 'hwdec', 'no');
          }
          final isAudio = isAudioSource(path);
          await player
              .open(Media(path), play: false)
              .timeout(const Duration(seconds: 8));
          // Poll direct track-list sub-properties (bypasses
          // media_kit state parsing) plus state as a second source.
          ({int? w, int? h, double? fps, int? rotate}) trackProps =
              (w: null, h: null, fps: null, rotate: null);
          for (var i = 0; i < 20; i++) {
            // Player opened while probing: abandon quickly so the
            // probe player never fights playback for the decoder.
            // Not a failure — retry shortly after returning.
            if (suspended && i > 1) {
              _retryAt[path] = DateTime.now().add(const Duration(seconds: 15));
              return null;
            }
            if (platform is NativePlayer && !isAudio) {
              trackProps = parseTrackProps(await _readTrackProps(platform));
            }
            // Audio has no video track: duration alone is ready.
            // Waiting for track props (preview.28, audio newly in
            // the library) burned the full 4s poll per audio file
            // and kept probe players alive into playback.
            final ready = player.state.duration.inSeconds > 0 &&
                (isAudio ||
                    (trackProps.h ?? 0) > 0 ||
                    (_videoTrack(player)?.h ?? 0) > 0 ||
                    (player.state.videoParams.dh ?? 0) > 0);
            if (ready) break;
            await Future<void>.delayed(const Duration(milliseconds: 200));
          }
          double? containerFps;
          double? estimatedFps;
          int? directW;
          int? directH;
          if (platform is NativePlayer) {
            containerFps = await _fpsProperty(platform, 'container-fps');
            if (containerFps == null) {
              estimatedFps = await _fpsProperty(platform, 'estimated-vf-fps');
            }
            directW = int.tryParse(await platform
                .getProperty('dwidth')
                .timeout(const Duration(milliseconds: 800))
                .catchError((e, st) {
              CrashLog.recordCaught('main.dart:1832', e, st);
              return '';
            }));
            directH = int.tryParse(await platform
                .getProperty('dheight')
                .timeout(const Duration(milliseconds: 800))
                .catchError((e, st) {
              CrashLog.recordCaught('main.dart:1836', e, st);
              return '';
            }));
          }
          final track = _videoTrack(player);
          final v = player.state.videoParams;
          final meta = VideoMeta.fromSources(
            durationSec: player.state.duration.inSeconds,
            trackWidth: trackProps.w ?? track?.w,
            trackHeight: trackProps.h ?? track?.h,
            trackRotate: trackProps.rotate ?? track?.rotate,
            trackFps: trackProps.fps ?? track?.fps,
            paramsWidth: v.dw ?? directW,
            paramsHeight: v.dh ?? directH,
            containerFps: containerFps,
            estimatedFps: estimatedFps,
          );
          lastDiagnostic = trf('時長={0} 解析度={1}x{2} ',
                  [meta.durationSec, meta.width, meta.height]) +
              'fps=${meta.fps} trackList=${trackProps.h} stateTrack=${track?.h} '
                  'params=${v.dh} containerFps=$containerFps';
          debugPrint('[MetaProbe] $lastDiagnostic');
          if (!meta.hasAny) {
            diagFailed++;
            _failedAt[path] = DateTime.now();
            _retryAt[path] = DateTime.now().add(_retryCooldown);
            return null;
          }
          _failedAt.remove(path);
          _retryAt.remove(path);
          if (meta.durationSec != null) {
            _durationByPath[path] = meta.durationSec!;
          }
          if (meta.isComplete) {
            diagComplete++;
            _cache[key] = meta;
            _persist(settings);
          } else {
            diagPartial++;
            if (!isAudio) {
              _retryAt[path] = DateTime.now().add(const Duration(minutes: 2));
            }
          }
          // Partial results are shown for this session but never
          // persisted, so the missing fields get re-probed next launch
          // instead of being blocked by a poisoned cache hit.
          return meta;
        } finally {
          try {
            await player.dispose().timeout(const Duration(seconds: 2));
          } catch (e, st) {
            CrashLog.recordCaught('main.dart:1884', e, st);
          }
        }
      } finally {
        _release();
      }
    } catch (e) {
      diagFailed++;
      lastDiagnostic = trf('探測失敗：{0}', [e]);
      debugPrint('[MetaProbe] $lastDiagnostic');
      _failedAt[path] = DateTime.now();
      _retryAt[path] = DateTime.now().add(_retryCooldown);
      return null;
    }
  }

  static void _persist(SettingsStore settings) {
    settings.setStringSilent(_cacheKey, encodeCache(_cache));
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
  String? _scanError;
  int _scanGeneration = 0;
  bool _searching = false;
  String _query = '';
  Directory? _openFolder;
  Directory? _forwardFolder;

  /// Hierarchical browsing: current tree folder (null = top level)
  /// and the scan roots the tree is built from.
  String? _treePath;
  String? _forwardTreePath;
  List<String> _scanRoots = [];

  /// The scanned entry for the open folder, matched by path so a
  /// rescan (delete, pull-refresh) keeps showing the same folder.
  _FolderEntry? get _openFolderEntry {
    final open = _openFolder;
    if (open == null) return null;
    for (final f in _folders) {
      if (sameFolderPath(f.dir.path, open.path)) return f;
    }
    return null;
  }

  /// Per-directory listing cache for incremental scans: a folder
  /// whose mtime is unchanged reuses its listing instead of
  /// re-walking and re-statting every file. Pull-refresh forces.
  final Map<String, _DirScanCache> _scanCache = {};
  final Map<String, int> _sizes = {};
  final Map<String, DateTime> _modified = {};
  final Map<String, bool> _subtitleCache = {};

  bool _navBack() {
    if (!mounted) return false;
    if (_viewMode == 'tree' && _treePath != null) {
      setState(() {
        _forwardTreePath = _treePath;
        _treePath = treeParentPath(_treePath!, _scanRoots);
      });
      return true;
    }
    if (_openFolder == null) return false;
    setState(() {
      _forwardFolder = _openFolder;
      _openFolder = null;
    });
    return true;
  }

  bool _navForward() {
    if (!mounted) return false;
    if (_viewMode == 'tree' && _forwardTreePath != null) {
      setState(() {
        _treePath = _forwardTreePath;
        _forwardTreePath = null;
      });
      return true;
    }
    if (_forwardFolder == null || _openFolder != null) return false;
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

  Future<void> _scan({bool force = false}) async {
    final scanWatch = Stopwatch()..start();
    final generation = ++_scanGeneration;
    if (mounted) {
      setState(() {
        _scanning = true;
        _scanError = null;
      });
    }
    try {
      // Folder mode is the default: ask for media permission, then scan
      // the phone's folders automatically. No manual adding needed.
      // Cold-start direct-to-player must not compete with scanning.
      while (PlayerActivity.isActive) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        if (!mounted || generation != _scanGeneration) return;
      }
      String? androidRoot;
      if (Platform.isAndroid) {
        // The permission request itself must never hang the library:
        // in a managed profile (Samsung Secure Folder) the dialog
        // belongs to that profile and a stuck request used to leave
        // the spinner running forever.
        final statuses = await [Permission.videos, Permission.audio]
            .request()
            .timeout(const Duration(seconds: 20),
                onTimeout: () => <Permission, PermissionStatus>{});
        if (generation != _scanGeneration) return;
        final mediaDenied = statuses.isNotEmpty &&
            statuses.values.every(
                (s) => s.isDenied || s.isPermanentlyDenied || s.isRestricted);
        // Current profile's storage root (/storage/emulated/0 for
        // the primary user, /storage/emulated/<id> inside Secure
        // Folder). Scanning another profile's root is unreadable.
        androidRoot = await OpenCoordinator.instance.androidStorageRoot();
        if (mediaDenied) {
          _scanError =
              tr('沒有影片與音訊權限，無法掃描媒體庫。') + tr('請在系統設定允許 WMP 存取影片與音訊後再試。');
          if (mounted) setState(() => _folders = []);
          return;
        }
      }
      final customRoots = widget.settings
          .stringOf('libraryRoots', '')
          .split('\n')
        ..removeWhere((e) => e.isEmpty)
        // A root under another Android profile's emulated storage
        // is unreadable from here and can stall listing; skip it.
        ..removeWhere((e) =>
            androidRoot != null &&
            e.startsWith('/storage/emulated/') &&
            !e.startsWith('$androidRoot/') &&
            e != androidRoot);
      final roots = <String>[
        if (androidRoot != null) androidRoot,
        if (Platform.isWindows)
          '${Platform.environment['USERPROFILE']}\\Videos',
        ...customRoots,
      ];
      _scanRoots = roots.toSet().toList();
      final entries = <_FolderEntry>[];
      final visited = <String>{};
      for (final root in roots.toSet()) {
        if (generation != _scanGeneration) return;
        await _scanDir(Directory(root), 0, entries,
            force: force, visited: visited);
      }
      if (generation != _scanGeneration) return;
      // Custom roots may overlap the auto-scanned root; dedupe by path.
      final seen = <String>{};
      entries.retainWhere((e) => seen.add(e.dir.path));
      MetaProbe.ensureLoaded(widget.settings);
      _sizes
        ..clear()
        ..addEntries(entries.expand((e) => e.sizes.entries));
      final livePaths = <String>{};
      for (final e in entries) {
        for (final v in e.videos) {
          livePaths.add(v.path);
          if (_modified.containsKey(v.path)) continue;
          try {
            _modified[v.path] = v.statSync().modified;
          } catch (e, st) {
            CrashLog.recordCaught('main.dart:2045', e, st);
          }
        }
      }
      _modified.removeWhere((path, _) => !livePaths.contains(path));
      _sortEntries(entries);
      entries.sort((a, b) => b.videos.length.compareTo(a.videos.length));
      if (mounted && generation == _scanGeneration) {
        widget.settings.setStringSilent(
            diagPerfKey,
            perfDiagText(
                startupMs: _startupWatch.elapsedMilliseconds,
                scanMs: scanWatch.elapsedMilliseconds,
                folders: entries.length,
                files: entries.fold<int>(0, (a, e) => a + e.videos.length)));
        setState(() {
          _folders = entries;
          // Stay in the open folder across rescans (e.g. after deleting
          // a file); only leave when it truly has no media left or is
          // gone, never swap in another folder's list.
          if (_openFolder != null &&
              !entries
                  .any((e) => sameFolderPath(e.dir.path, _openFolder!.path))) {
            _openFolder = null;
          }
          if (_forwardFolder != null &&
              !entries.any(
                  (e) => sameFolderPath(e.dir.path, _forwardFolder!.path))) {
            _forwardFolder = null;
          }
          // Tree: stay at the current level across rescans; only
          // step back to the top when nothing under it remains.
          if (_treePath != null &&
              !entries.any((e) => _isUnder(e.dir.path, _treePath!))) {
            _treePath = null;
            _forwardTreePath = null;
          }
        });
      }
    } catch (e) {
      if (generation == _scanGeneration) {
        _scanError = trf('掃描失敗：{0}', [e]);
      }
    } finally {
      // Whatever happened above, the spinner always stops.
      if (mounted && generation == _scanGeneration) {
        setState(() => _scanning = false);
      }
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
      'date' => (_modified[a.path] ?? DateTime(0))
          .compareTo(_modified[b.path] ?? DateTime(0)),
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

  Future<void> _scanDir(Directory dir, int depth, List<_FolderEntry> out,
      {bool force = false, Set<String>? visited}) async {
    // Overlapping roots (custom root inside the auto-scanned root)
    // must not re-walk the same tree.
    if (visited != null && !visited.add(dir.path)) return;
    DateTime? dirModified;
    try {
      final stat = await dir.stat().timeout(const Duration(seconds: 5));
      if (stat.type == FileSystemEntityType.notFound) return;
      dirModified = stat.modified;
    } catch (e, st) {
      CrashLog.recordCaught('main.dart:2137', e, st);
      return;
    }
    final cached = _scanCache[dir.path];
    if (cached != null &&
        cached.depth <= depth &&
        scanCacheHit(
            cachedDirModified: cached.dirModified,
            currentDirModified: dirModified,
            force: force)) {
      if (cached.videos.isNotEmpty) {
        out.add(_FolderEntry(
            dir, List.of(cached.videos), cached.bytes, Map.of(cached.sizes)));
      }
      for (final sub in cached.subdirs) {
        await _scanDir(sub, depth + 1, out, force: force, visited: visited);
      }
      return;
    }
    final videos = <File>[];
    final sizes = <String, int>{};
    var bytes = 0;
    final subdirs = <Directory>[];
    try {
      // A directory listing that stalls (unreadable profile storage,
      // a wedged FUSE mount) must time out and keep whatever was
      // found, not spin the library forever.
      await for (final e in dir
          .list(recursive: false, followLinks: false)
          .timeout(const Duration(seconds: 10))) {
        if (e is File &&
            _videoExts.contains(e.path.split('.').last.toLowerCase())) {
          videos.add(e);
          var len = 0;
          try {
            len = await e
                .length()
                .timeout(const Duration(seconds: 3), onTimeout: () => 0);
          } catch (e, st) {
            CrashLog.recordCaught('main.dart:2174', e, st);
          }
          sizes[e.path] = len;
          bytes += len;
        } else if (e is Directory && depth < libraryScanMaxDepth) {
          final name = e.path.split(Platform.pathSeparator).last;
          if (!name.startsWith('.') && name != 'Android') subdirs.add(e);
        }
      }
      _scanCache[dir.path] = _DirScanCache(
          depth: depth,
          dirModified: dirModified,
          videos: List.of(videos),
          sizes: Map.of(sizes),
          bytes: bytes,
          subdirs: List.of(subdirs));
    } catch (e, st) {
      CrashLog.recordCaught('main.dart:2189', e, st);
      // A failed listing is never cached as "empty".
      _scanCache.remove(dir.path);
      if (depth == 0 && videos.isEmpty && subdirs.isEmpty) {
        _scanError = trf('讀不到儲存空間（{0}），', [dir.path]) + tr('可能是權限不足或此資料夾無法存取。');
      }
    }
    if (videos.isNotEmpty) {
      out.add(_FolderEntry(dir, videos, bytes, sizes));
    }
    for (final sub in subdirs) {
      await _scanDir(sub, depth + 1, out, force: force, visited: visited);
    }
  }

  /// Remove one deleted file from the in-memory library instead of
  /// rescanning everything. Stays in the open folder unless it
  /// became empty (same rule as a rescan).
  void _removeFromLibrary(String path) {
    _sizes.remove(path);
    _modified.remove(path);
    _scanCache.remove(File(path).parent.path);
    if (!mounted) return;
    setState(() {
      _folders = [
        for (final f in _folders)
          if (f.videos.any((v) => v.path == path))
            if (f.videos.length > 1)
              _FolderEntry(
                f.dir,
                f.videos.where((v) => v.path != path).toList(),
                f.totalBytes - (f.sizes[path] ?? 0),
                Map.of(f.sizes)..remove(path),
              )
            else
              ...const <_FolderEntry>[]
          else
            f,
      ];
      if (_openFolder != null &&
          !_folders.any((e) => sameFolderPath(e.dir.path, _openFolder!.path))) {
        _openFolder = null;
      }
    });
  }

  /// Windows duplicate check: the open folder when inside one,
  /// otherwise pick a folder first.
  Future<void> _checkDuplicates() async {
    if (_openFolder != null) {
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => DuplicateCheckPage(
          settings: widget.settings,
          folderPath: _openFolder!.path,
          onDeleted: () => _scan(),
        ),
      ));
    } else {
      await pickFolderAndCheckDuplicates(context, widget.settings,
          onDeleted: () => _scan());
    }
  }

  /// Windows black-bar crop: the open folder when inside one,
  /// otherwise pick a folder first.
  Future<void> _cropBars() async {
    if (_openFolder != null) {
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => CropBarsPage(
          settings: widget.settings,
          folderPath: _openFolder!.path,
        ),
      ));
    } else {
      await pickFolderAndCropBars(context, widget.settings);
    }
  }

  Future<void> _folderActions(_FolderEntry f) async {
    final roots = widget.settings.stringOf('libraryRoots', '').split('\n')
      ..removeWhere((e) => e.isEmpty);
    final isCustomRoot = roots.contains(f.dir.path);
    if (!Platform.isWindows && !isCustomRoot) return;
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (_) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(f.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w600)),
            ),
          ),
          if (Platform.isWindows)
            ListTile(
              leading: const Icon(Icons.file_copy_outlined, size: 20),
              title: Text(tr('檢查重複影片'), style: TextStyle(fontSize: 14)),
              subtitle: Text(tr('用畫面指紋找重複與長短版')),
              onTap: () => Navigator.pop(context, 'duplicates'),
            ),
          if (Platform.isWindows)
            ListTile(
              leading: const Icon(Icons.crop, size: 20),
              title: Text(tr('去黑邊轉直立'), style: TextStyle(fontSize: 14)),
              subtitle: Text(tr('批次偵測左右黑邊，輸出直立影片到裁切結果')),
              onTap: () => Navigator.pop(context, 'crop'),
            ),
          if (isCustomRoot)
            ListTile(
              leading: const Icon(Icons.folder_off_outlined, size: 20),
              title: Text(tr('移除資料夾'), style: TextStyle(fontSize: 14)),
              subtitle: Text(tr('只從媒體庫移除，不刪除檔案')),
              onTap: () => Navigator.pop(context, 'remove'),
            ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (!mounted) return;
    if (action == 'duplicates') {
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => DuplicateCheckPage(
          settings: widget.settings,
          folderPath: f.dir.path,
          onDeleted: () => _scan(),
        ),
      ));
    } else if (action == 'crop') {
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => CropBarsPage(
          settings: widget.settings,
          folderPath: f.dir.path,
        ),
      ));
    } else if (action == 'remove') {
      final ok = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: Text(tr('移除資料夾')),
          content: Text(f.dir.path),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(tr('取消'))),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(tr('移除'))),
          ],
        ),
      );
      if (ok == true) {
        roots.remove(f.dir.path);
        widget.settings.setString('libraryRoots', roots.join('\n'));
        await _scan();
      }
    }
  }

  Future<void> _openFile() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: mediaExtensions,
    );
    final path = files.firstOrNull?.path;
    if (path != null && mounted) _play(path);
  }

  Future<void> _openUrl() async {
    final controller = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(tr('開啟網路影片')),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(hintText: 'https://…'),
          onSubmitted: (v) => Navigator.pop(context, v.trim()),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context), child: Text(tr('取消'))),
          FilledButton(
              onPressed: () => Navigator.pop(context, controller.text.trim()),
              child: Text(tr('播放'))),
        ],
      ),
    );
    controller.dispose();
    if (url == null || url.isEmpty || !mounted) return;
    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr('網址格式不正確'))));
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
      canPop:
          _openFolder == null && !(_viewMode == 'tree' && _treePath != null),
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
                      decoration: InputDecoration(
                        hintText: tr('搜尋影片'),
                        border: InputBorder.none,
                      ),
                      style: const TextStyle(fontSize: 14),
                      onChanged: (v) => setState(() => _query = v.trim()),
                    )
                  : Text(_viewMode == 'tree' && _treePath != null
                      ? _treePath!.split('/').last
                      : _openFolder == null
                          ? tr('媒體庫')
                          : _openFolder!.path
                              .split(Platform.pathSeparator)
                              .last),
              leading: (_viewMode == 'tree' && _treePath != null) ||
                      _openFolder != null
                  ? IconButton(
                      icon: const Icon(Icons.arrow_back_ios_new, size: 18),
                      onPressed: _navBack,
                    )
                  : null,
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
                if (Platform.isWindows)
                  IconButton(
                      icon: const Icon(Icons.file_copy_outlined, size: 20),
                      onPressed: _checkDuplicates),
                if (Platform.isWindows)
                  IconButton(
                      icon: const Icon(Icons.crop, size: 20),
                      onPressed: _cropBars),
                settingsButton(context, widget.settings),
              ],
            ),
            body: contentCap(RefreshIndicator(
              onRefresh: () => _scan(force: true),
              child: _viewMode == 'tree'
                  ? (_query.isNotEmpty
                      ? _videoCollection(
                          [for (final f in _folders) ...f.videos])
                      : _treeView())
                  : _openFolderEntry != null
                      ? _videoCollection(_openFolderEntry!.videos)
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
                  : _scanError != null
                      ? Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_scanError!,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(fontSize: 13)),
                              const SizedBox(height: 12),
                              FilledButton(
                                  onPressed: _scan, child: Text(tr('重新掃描'))),
                            ],
                          ),
                        )
                      : Text(tr('尚未找到影片'))),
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
      return Center(child: Text(tr('找不到符合的影片')));
    }
    final watched = widget.settings.recentFiles.toSet();
    final showThumb = _field('fieldThumb', true);
    final showSize = _field('fieldSize', true);
    Widget badge(int count) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text('$count',
              style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: Theme.of(context).colorScheme.onPrimaryContainer)),
        );
    if (_layout == 'grid') {
      return GridView.builder(
        padding: const EdgeInsets.all(12),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 190,
          childAspectRatio: 1.02,
          crossAxisSpacing: 8,
          mainAxisSpacing: 8,
        ),
        itemCount: shown.length,
        itemBuilder: (_, i) {
          final f = shown[i];
          final unseen =
              unwatchedBadgeCount([for (final v in f.videos) v.path], watched);
          return InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() => _openFolder = f.dir),
            onLongPress: () => _folderActions(f),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (showThumb)
                  AspectRatio(
                    aspectRatio: 16 / 9,
                    child: Stack(fit: StackFit.expand, children: [
                      f.videos.isEmpty
                          ? Container(
                              decoration: BoxDecoration(
                                color: Theme.of(context)
                                    .colorScheme
                                    .surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child:
                                  const Icon(Icons.folder_outlined, size: 26),
                            )
                          : VideoThumb(
                              path: folderThumbCandidates(
                                  [for (final v in f.videos) v.path]).first,
                              fallbackPaths: folderThumbCandidates(
                                      [for (final v in f.videos) v.path])
                                  .skip(1)
                                  .toList()),
                      if (unseen > 0)
                        Positioned(right: 4, top: 4, child: badge(unseen)),
                    ]),
                  ),
                const SizedBox(height: 5),
                Text(f.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 12.5, fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                Wrap(spacing: 5, runSpacing: 5, children: [
                  _metaChip(trf('{0} 部', [f.videos.length])),
                  if (showSize) _metaChip(_size(f.totalBytes)),
                ]),
              ],
            ),
          );
        },
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      itemCount: shown.length,
      separatorBuilder: (_, __) => const SizedBox(height: libraryRowGap),
      itemBuilder: (_, i) {
        final f = shown[i];
        final unseen =
            unwatchedBadgeCount([for (final v in f.videos) v.path], watched);
        final scheme = Theme.of(context).colorScheme;
        return InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => setState(() => _openFolder = f.dir),
          child: Padding(
            padding: EdgeInsets.symmetric(
                horizontal: 4, vertical: showThumb ? 10 : 8),
            child: Row(
              children: [
                if (showThumb) ...[
                  SizedBox(
                    width: folderTileSize,
                    height: folderTileSize,
                    child: Stack(children: [
                      Container(
                        width: folderTileSize,
                        height: folderTileSize,
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(Icons.folder,
                            size: 34, color: scheme.onSurfaceVariant),
                      ),
                      if (unseen > 0)
                        Positioned(right: 3, top: 3, child: badge(unseen)),
                    ]),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(f.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                              height: 1.25)),
                      const SizedBox(height: 2),
                      Text(folderLocationLabel(f.dir.path),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 11, color: scheme.onSurfaceVariant)),
                      const SizedBox(height: 5),
                      Wrap(spacing: 5, runSpacing: 5, children: [
                        _metaChip(trf('{0} 部', [f.videos.length])),
                        if (showSize) _metaChip(_size(f.totalBytes)),
                      ]),
                    ],
                  ),
                ),
              ],
            ),
          ),
          onLongPress: () => _folderActions(f),
        );
      },
    );
  }

  /// Hierarchical browsing: child folders of the current level
  /// (recursive counts), then this level's own videos. Tapping a
  /// folder goes one level deeper; back steps up one level.
  Widget _treeView() {
    if (_folders.isEmpty) return _folderList();
    final entryPaths = [for (final f in _folders) f.dir.path];
    final children = treeChildFolders(entryPaths, _scanRoots, _treePath);
    final own = _treePath == null
        ? [
            for (final f in _folders)
              if (_scanRoots.any((r) => sameFolderPath(f.dir.path, r)))
                ...f.videos
          ]
        : [
            for (final f in _folders)
              if (sameFolderPath(f.dir.path, _treePath!)) ...f.videos
          ]
      ..sort(_compareVideos);
    if (children.isEmpty && own.isEmpty) {
      return ListView(children: [
        SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.6,
          child: Center(child: Text(tr('尚未找到影片'))),
        ),
      ]);
    }
    final watched = widget.settings.recentFiles.toSet();
    final showThumb = _field('fieldThumb', true);
    final showSize = _field('fieldSize', true);
    final scheme = Theme.of(context).colorScheme;

    ({int count, int bytes, List<String> paths}) statsFor(String path) {
      var count = 0, bytes = 0;
      final paths = <String>[];
      for (final f in _folders) {
        if (_isUnder(f.dir.path, path)) {
          count += f.videos.length;
          bytes += f.totalBytes;
          paths.addAll([for (final v in f.videos) v.path]);
        }
      }
      return (count: count, bytes: bytes, paths: paths);
    }

    Widget folderRow(String path) {
      final st = statsFor(path);
      final unseen = unwatchedBadgeCount(st.paths, watched);
      return InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => setState(() {
          _treePath = path;
          _forwardTreePath = null;
        }),
        child: Padding(
          padding:
              EdgeInsets.symmetric(horizontal: 4, vertical: showThumb ? 10 : 8),
          child: Row(
            children: [
              if (showThumb) ...[
                SizedBox(
                  width: folderTileSize,
                  height: folderTileSize,
                  child: Stack(children: [
                    Container(
                      width: folderTileSize,
                      height: folderTileSize,
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(Icons.folder,
                          size: 34, color: scheme.onSurfaceVariant),
                    ),
                    if (unseen > 0)
                      Positioned(
                        right: 3,
                        top: 3,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 5, vertical: 1),
                          decoration: BoxDecoration(
                            color: scheme.primaryContainer,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text('$unseen',
                              style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: scheme.onPrimaryContainer)),
                        ),
                      ),
                  ]),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(path.split('/').last,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                            height: 1.25)),
                    const SizedBox(height: 5),
                    Wrap(spacing: 5, runSpacing: 5, children: [
                      _metaChip(trf('{0} 部', [st.count])),
                      if (showSize) _metaChip(_size(st.bytes)),
                    ]),
                  ],
                ),
              ),
              Icon(Icons.chevron_right,
                  size: 18, color: scheme.onSurfaceVariant),
            ],
          ),
        ),
      );
    }

    final queue = [for (final v in own) v.path];
    if (_layout == 'grid') {
      final items = children.length + own.length;
      return GridView.builder(
        padding: const EdgeInsets.all(12),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 190,
          childAspectRatio: 0.94,
          crossAxisSpacing: 8,
          mainAxisSpacing: 8,
        ),
        itemCount: items,
        itemBuilder: (_, i) => i < children.length
            ? InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => setState(() {
                  _treePath = children[i];
                  _forwardTreePath = null;
                }),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AspectRatio(
                      aspectRatio: 16 / 9,
                      child: Container(
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(Icons.folder,
                            size: 34, color: scheme.onSurfaceVariant),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(children[i].split('/').last,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 12.5, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 4),
                    _metaChip(trf('{0} 部', [statsFor(children[i]).count])),
                  ],
                ),
              )
            : _videoGridCard(own[i - children.length], queue),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      itemCount: children.length + own.length,
      separatorBuilder: (_, __) => const SizedBox(height: libraryRowGap),
      itemBuilder: (_, i) => i < children.length
          ? folderRow(children[i])
          : _videoListCard(own[i - children.length], queue),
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
                  : Text(tr('找不到符合的影片'))),
        ),
      ]);
    }
    final queue = [for (final v in videos) v.path];
    if (_layout == 'grid') {
      return GridView.builder(
        padding: const EdgeInsets.all(12),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 190,
          childAspectRatio: 0.94,
          crossAxisSpacing: 8,
          mainAxisSpacing: 8,
        ),
        itemCount: videos.length,
        itemBuilder: (_, i) => _videoGridCard(videos[i], queue),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      itemCount: videos.length,
      separatorBuilder: (_, __) => const SizedBox(height: libraryRowGap),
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
            right: 4,
            bottom: 4,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(_durationLabel(meta!.durationSec!),
                  style: const TextStyle(color: Colors.white, fontSize: 10.5)),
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
    final resFps = resolutionFpsLabel(
      meta,
      showResolution: _field('fieldResolution', true),
      showFramerate: _field('fieldFramerate', true),
    );
    if (resFps != null) chips.add(_metaChip(resFps));
    if (_field('fieldDate', false)) {
      final d = _modified[v.path] ?? DateTime.now();
      chips.add(_metaChip(
          '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}'));
    }
    if (_field('fieldSubtitle', true) && _hasSidecarSubtitle(v.path)) {
      chips.add(_metaChip(tr('字幕')));
    }
    return chips;
  }

  Future<void> _videoActions(File v) async {
    final name = v.path.split(Platform.pathSeparator).last;
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (_) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w600)),
            ),
          ),
          ListTile(
            leading: Icon(Icons.delete_outline,
                size: 20, color: Theme.of(context).colorScheme.error),
            title: Text(tr('刪除檔案'),
                style: TextStyle(
                    fontSize: 14, color: Theme.of(context).colorScheme.error)),
            onTap: () => Navigator.pop(context, 'delete'),
          ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (action == 'delete' && mounted) await _confirmDeleteFile(v);
  }

  Future<void> _confirmDeleteFile(File v) async {
    final name = v.path.split(Platform.pathSeparator).last;
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(tr('刪除檔案')),
        content: Text(trf('「{0}」會從裝置上刪除，不可復原。', [name]) +
            '${Platform.isAndroid ? tr('系統可能會再問一次確認。') : ''}'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr('取消'))),
          FilledButton(
              style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.error),
              onPressed: () => Navigator.pop(context, true),
              child: Text(tr('刪除'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final result = await deleteMediaFile(v.path);
    if (!mounted) return;
    if (result.deleted) {
      // History/resume for a gone file must not linger.
      widget.settings.removeRecent(v.path);
      _removeFromLibrary(v.path);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr('檔案已刪除'))));
    } else if (result.reason != 'cancelled') {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(result.reason ?? tr('刪除失敗'))));
    }
  }

  Widget _videoListCard(File v, List<String> queue) {
    final name = v.path.split(Platform.pathSeparator).last;
    final fullName = _field('fieldFullName', false);
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => _play(v.path, queue: queue),
      onLongPress: () => _videoActions(v),
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: 4, vertical: videoRowVerticalPadding),
        child: FutureBuilder<VideoMeta?>(
          future: MetaProbe.get(widget.settings, v.path),
          builder: (_, snap) {
            final meta = snap.data;
            final chips = _videoChips(v, meta);
            return LayoutBuilder(
              builder: (_, constraints) {
                final preview = previewSizeFor(constraints.maxWidth);
                final showThumb = _field('fieldThumb', true);
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (showThumb) ...[
                      SizedBox(
                          width: preview.width,
                          height: preview.height,
                          child: _thumbWithBadge(v.path, meta)),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: SizedBox(
                        height: showThumb ? preview.height : null,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(name,
                                maxLines: fullName ? 3 : 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w500,
                                    height: 1.3)),
                            if (chips.isNotEmpty) ...[
                              if (showThumb)
                                const Spacer()
                              else
                                const SizedBox(height: 6),
                              Wrap(spacing: 5, runSpacing: 5, children: chips),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              },
            );
          },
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
      onLongPress: () => _videoActions(v),
      child: FutureBuilder<VideoMeta?>(
        future: MetaProbe.get(widget.settings, v.path),
        builder: (_, snap) {
          final meta = snap.data;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_field('fieldThumb', true))
                AspectRatio(
                    aspectRatio: 16 / 9, child: _thumbWithBadge(v.path, meta)),
              const SizedBox(height: 5),
              Text(name,
                  maxLines: fullName ? 3 : 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, height: 1.25)),
              const SizedBox(height: 4),
              Wrap(spacing: 5, runSpacing: 5, children: _videoChips(v, meta)),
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
                padding: const EdgeInsets.only(top: 12, bottom: 8),
                child: Text(t,
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w600)),
              );
          Widget optionTile(
              IconData icon, String label, bool selected, VoidCallback onTap) {
            return Expanded(
              child: Column(
                children: [
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: onTap,
                    child: Container(
                      height: 44,
                      decoration: BoxDecoration(
                        color: selected
                            ? scheme.primaryContainer
                            : scheme.surfaceContainer,
                        border: Border.all(
                            color: selected
                                ? scheme.primary
                                : scheme.outlineVariant,
                            width: selected ? 1.4 : 1),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Center(
                          child: Icon(icon,
                              size: 20,
                              color: selected
                                  ? scheme.onPrimaryContainer
                                  : scheme.onSurfaceVariant)),
                    ),
                  ),
                  const SizedBox(height: 4),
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

          Widget directionBox(
              String label, IconData icon, bool selected, VoidCallback onTap) {
            return Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(9),
                onTap: onTap,
                child: Container(
                  height: 36,
                  decoration: BoxDecoration(
                    color:
                        selected ? scheme.primaryContainer : Colors.transparent,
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
            title: Text(tr('排序與檢視'), style: TextStyle(fontSize: 17)),
            content: SizedBox(
              width: 420,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    sectionTitle(tr('排序依據')),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        optionTile(
                            Icons.text_fields, tr('名稱'), _sortMode == 'name',
                            () {
                          settings.setString('librarySort', 'name');
                          settings.setBool('librarySortAsc', true);
                          _applySort();
                        }),
                        const SizedBox(width: 8),
                        optionTile(
                            Icons.schedule, tr('時長'), _sortMode == 'duration',
                            () {
                          settings.setString('librarySort', 'duration');
                          settings.setBool('librarySortAsc', false);
                          _applySort();
                        }),
                        const SizedBox(width: 8),
                        optionTile(Icons.calendar_month_outlined, tr('日期'),
                            _sortMode == 'date', () {
                          settings.setString('librarySort', 'date');
                          settings.setBool('librarySortAsc', false);
                          _applySort();
                        }),
                        const SizedBox(width: 8),
                        optionTile(
                            Icons.swap_vert, tr('大小'), _sortMode == 'size', () {
                          settings.setString('librarySort', 'size');
                          settings.setBool('librarySortAsc', false);
                          _applySort();
                        }),
                      ],
                    ),
                    const SizedBox(height: 8),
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
                                _sortMode == 'date' ? tr('由舊到新') : tr('升序'),
                                Icons.keyboard_arrow_up,
                                _sortAsc, () {
                              settings.setBool('librarySortAsc', true);
                              _applySort();
                            }),
                            Container(
                                width: 1,
                                height: 36,
                                color: scheme.outlineVariant),
                            directionBox(
                                _sortMode == 'date' ? tr('由新到舊') : tr('降序'),
                                Icons.keyboard_arrow_down,
                                !_sortAsc, () {
                              settings.setBool('librarySortAsc', false);
                              _applySort();
                            }),
                          ],
                        ),
                      ),
                    ),
                    sectionTitle(tr('檢視模式')),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        optionTile(Icons.folder_outlined, tr('資料夾'),
                            _viewMode == 'folder', () {
                          settings.setString('libraryViewMode', 'folder');
                        }),
                        const SizedBox(width: 8),
                        optionTile(Icons.account_tree_outlined, tr('階層'),
                            _viewMode == 'tree', () {
                          settings.setString('libraryViewMode', 'tree');
                        }),
                        const SizedBox(width: 8),
                        optionTile(Icons.movie_outlined, tr('全部影片'),
                            _viewMode == 'all', () {
                          settings.setString('libraryViewMode', 'all');
                        }),
                      ],
                    ),
                    sectionTitle(tr('版面')),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        optionTile(Icons.view_list_outlined, tr('列表'),
                            _layout == 'list', () {
                          settings.setString('libraryLayout', 'list');
                        }),
                        const SizedBox(width: 8),
                        optionTile(Icons.grid_view_outlined, tr('網格'),
                            _layout == 'grid', () {
                          settings.setString('libraryLayout', 'grid');
                        }),
                        const Spacer(),
                      ],
                    ),
                    sectionTitle(tr('顯示欄位')),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final (key, label, fallback) in [
                          ('fieldThumb', tr('預覽圖'), true),
                          ('fieldSubtitle', tr('字幕標示'), true),
                          ('fieldFullName', tr('完整檔名'), false),
                          ('fieldSize', tr('大小'), true),
                          ('fieldResolution', tr('解析度'), true),
                          ('fieldFramerate', tr('幀率'), true),
                          ('fieldDate', tr('日期'), false),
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
                  style: FilledButton.styleFrom(
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(9)),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 20, vertical: 10),
                  ),
                  onPressed: () => Navigator.pop(dialogContext),
                  child: Text(tr('完成'))),
            ],
          );
        },
      ),
    );
  }

  Widget _metaChip(String text) => MetaChip(text);
}

class HistoryPage extends StatelessWidget {
  const HistoryPage({super.key, required this.settings});

  final SettingsStore settings;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: settings,
      builder: (_, __) {
        // Local files must still exist; content:// and stream
        // identities stay (re-resolved on tap, error shown if the
        // grant is gone).
        final recent = settings.recentFiles
            .where((p) =>
                classifySource(p) != OpenSourceKind.file ||
                File(p).existsSync())
            .toList();
        final resume = settings.resumePositions;
        final continuing = recent.where((p) => (resume[p] ?? 0) > 5).toList();
        // One entry per video: continuing items are not repeated
        // again under 最近播放.
        final rest = recent.where((p) => !continuing.contains(p)).toList();
        return Scaffold(
          appBar: AppBar(
            title: Text(tr('紀錄')),
            actions: [
              if (recent.isNotEmpty)
                TextButton(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    minimumSize: const Size(0, 36),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(tr('全部刪除'), style: TextStyle(fontSize: 13)),
                  onPressed: () async {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (_) => AlertDialog(
                        title: Text(tr('清除紀錄')),
                        content: Text(tr('繼續觀看與最近播放都會清除，續播位置一併刪除。')),
                        actions: [
                          TextButton(
                              onPressed: () => Navigator.pop(context, false),
                              child: Text(tr('取消'))),
                          FilledButton(
                              onPressed: () => Navigator.pop(context, true),
                              child: Text(tr('清除'))),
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
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            children: [
              if (continuing.isNotEmpty) ...[
                _SectionTitle(tr('繼續觀看')),
                for (final p in continuing)
                  _historyTile(context, p,
                      subtitle: trf('看到 {0}:{1}', [
                        (resume[p]! ~/ 60),
                        (resume[p]! % 60).toString().padLeft(2, '0')
                      ]),
                      progress: (settings.resumeDurations[p] ?? 0) > 0
                          ? resume[p]! / settings.resumeDurations[p]!
                          : null),
                const SizedBox(height: 10),
              ],
              if (rest.isNotEmpty) _SectionTitle(tr('最近播放')),
              if (recent.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 48, 12, 12),
                  child: Column(children: [
                    Icon(Icons.history,
                        size: 36,
                        color: Theme.of(context)
                            .colorScheme
                            .onSurfaceVariant
                            .withValues(alpha: 0.5)),
                    const SizedBox(height: 12),
                    Text(tr('尚無紀錄'),
                        style: TextStyle(
                            fontSize: 13,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant)),
                  ]),
                ),
              for (final p in rest) _historyTile(context, p),
            ],
          )),
        );
      },
    );
  }

  void _deleteEntry(BuildContext context, String path) {
    final index = settings.recentFiles.indexOf(path);
    final resumeSeconds = settings.resumePositions[path];
    final durationSeconds = settings.resumeDurations[path];
    settings.removeRecent(path);
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(
      content: Text(tr('已刪除紀錄')),
      duration: const Duration(seconds: 4),
      action: SnackBarAction(
        label: tr('復原'),
        onPressed: () => settings.restoreHistoryEntry(path,
            index: index < 0 ? 0 : index,
            resumeSeconds: resumeSeconds,
            durationSeconds: durationSeconds),
      ),
    ));
  }

  Widget _historyTile(BuildContext context, String path,
      {String? subtitle, double? progress}) {
    final scheme = Theme.of(context).colorScheme;
    final showThumb = settings.boolOf('fieldThumb', true);
    return Padding(
      padding: const EdgeInsets.only(bottom: libraryRowGap),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onLongPress: () => _deleteEntry(context, path),
        onTap: () async {
          // History may hold content:// / stream identities; resolve
          // them again (persisted grant / fd / copy) before playing.
          final item = await OpenCoordinator.instance.prepare(OpenItem(
              source: path, title: titleForSource(path), identity: path));
          if (!context.mounted) return;
          Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => PlayerPage(
              settings: settings,
              path: item.source,
              title: item.title,
              items: [item],
            ),
          ));
        },
        child: LayoutBuilder(
          builder: (_, constraints) {
            final preview = previewSizeFor(constraints.maxWidth - 8);
            return Padding(
              padding: const EdgeInsets.symmetric(
                  horizontal: 4, vertical: videoRowVerticalPadding),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (showThumb) ...[
                    SizedBox(
                      width: preview.width,
                      height: preview.height,
                      child: classifySource(path) == OpenSourceKind.file &&
                              !isAudioSource(path)
                          ? VideoThumb(path: path)
                          : Container(
                              decoration: BoxDecoration(
                                color: scheme.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Center(
                                  child: Icon(
                                      isAudioSource(path)
                                          ? Icons.music_note_outlined
                                          : Icons.movie_outlined,
                                      size: 26))),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: SizedBox(
                      height: showThumb ? preview.height : null,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(titleForSource(path),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                  height: 1.3)),
                          if (showThumb)
                            const Spacer()
                          else
                            const SizedBox(height: 6),
                          if (subtitle != null)
                            Text(subtitle,
                                style: TextStyle(
                                    fontSize: 11.5,
                                    color: scheme.onSurfaceVariant)),
                          if (progress != null) ...[
                            const SizedBox(height: 5),
                            LinearProgressIndicator(
                                value: progress.clamp(0, 1), minHeight: 3),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    key: Key('historyDelete:$path'),
                    icon: Icon(Icons.delete_outline,
                        size: 18, color: scheme.onSurfaceVariant),
                    padding: EdgeInsets.zero,
                    constraints:
                        const BoxConstraints.tightFor(width: 32, height: 32),
                    onPressed: () => _deleteEntry(context, path),
                  ),
                ],
              ),
            );
          },
        ),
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
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 10),
        child: Text(text,
            style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Theme.of(context).colorScheme.onSurfaceVariant)),
      );
}

/// Settings: multi-category pages, never one long page.
/// Platform-specific items only appear on their own platform:
/// Windows shows shortcuts / drag-drop / always-on-top / D3D11VA;
/// Android shows gestures / background play / PiP / MediaCodec.
/// Test seam for the UI self-check: render the settings pages as
/// Android ('android') or Windows ('windows') on any host, so the
/// screenshot sweep sees the rows the user sees. Null in production.
@visibleForTesting
String? debugSettingsPlatformOverride;

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.settings});

  final SettingsStore settings;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool get _isAndroid =>
      debugSettingsPlatformOverride == 'android' ||
      (debugSettingsPlatformOverride == null && Platform.isAndroid);
  bool get _isWindows =>
      debugSettingsPlatformOverride == 'windows' ||
      (debugSettingsPlatformOverride == null && Platform.isWindows);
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
        ('appearance', tr('外觀')),
        ('quality', tr('解碼與畫質')),
        ('playback', tr('播放')),
        ('playerDisplay', tr('播放器顯示')),
        ('subtitle', tr('字幕與音訊')),
        ('keys', _isAndroid ? tr('手勢') : tr('快捷鍵')),
        ('about', tr('關於')),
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
              ? tr('設定')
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
              contentPadding: const EdgeInsets.fromLTRB(
                  14, settingsRowInset, settingsRowInset, settingsRowInset),
              minVerticalPadding: 0,
              title: Text(label, style: TextStyle(fontSize: 14)),
              trailing: Icon(Icons.chevron_right, size: 18),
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
        padding: EdgeInsets.all(12),
        children: switch (id) {
          'appearance' => _appearance(s),
          'quality' => _quality(s),
          'playback' => _playback(s),
          'playerDisplay' => _playerDisplay(s),
          'subtitle' => _subtitle(s),
          'keys' => _isAndroid ? _gestures(s) : _shortcuts(s),
          _ => _about(s),
        },
      )),
    );
  }

  List<Widget> _appearance(SettingsStore s) => [
        _row(
            tr('語言'),
            SegmentedButton<AppLanguage>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                    value: AppLanguage.system, label: Text(tr('跟隨系統'))),
                ButtonSegment(value: AppLanguage.zhTw, label: Text(tr('繁體中文'))),
                ButtonSegment(value: AppLanguage.en, label: Text('English')),
              ],
              selected: {s.language},
              onSelectionChanged: (v) => s.language = v.first,
            )),
        _row(
            tr('主題'),
            SegmentedButton<AppTheme>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                    value: AppTheme.graphite,
                    label: Row(mainAxisSize: MainAxisSize.min, children: [
                      _ThemeDot(Color(0xFFB8C4CE)),
                      SizedBox(width: 6),
                      Text(tr('石墨柔和')),
                    ])),
                ButtonSegment(
                    value: AppTheme.blackGold,
                    label: Row(mainAxisSize: MainAxisSize.min, children: [
                      _ThemeDot(Color(0xFFD8B36A)),
                      SizedBox(width: 6),
                      Text(tr('影院黑金')),
                    ])),
              ],
              selected: {s.theme},
              onSelectionChanged: (v) => s.theme = v.first,
            )),
        _row(
            tr('媒體庫樣式'),
            SegmentedButton<LibraryStyle>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                    value: LibraryStyle.folder, label: Text(tr('資料夾'))),
                ButtonSegment(
                    value: LibraryStyle.poster, label: Text(tr('海報'))),
              ],
              selected: {s.libraryStyle},
              onSelectionChanged: (v) => s.libraryStyle = v.first,
            )),
        _sliderRow(
          tr('控制欄自動隱藏'),
          s.autoHideSeconds > 10
              ? tr('不隱藏')
              : trf('{0} 秒', [s.autoHideSeconds.toStringAsFixed(1)]),
          s.autoHideSeconds,
          1,
          10.5,
          (v) => s.autoHideSeconds = v,
        ),
      ];

  bool _unsupported(SettingsStore s, String key) =>
      !isSettingSupportedByEngine(key, s.playbackEngine);

  // Decode & quality: dropdown rows (name left, ? help, option right).
  List<Widget> _quality(SettingsStore s) => [
        _explainDropdownRow(
          title: tr('播放引擎'),
          value: s.playbackEngine.name,
          options: [
            ('libmpv', 'libmpv'),
            (
              'native',
              nativeEngineLabel(isAndroid: _isAndroid, isWindows: _isWindows)
            ),
          ],
          onChanged: (v) => s.playbackEngine = PlaybackEngine.values.byName(v),
          what: tr('決定影片由哪個播放核心播放。libmpv是內建的播放核心，') +
              tr('功能最完整；系統播放器是裝置內建的播放器。') +
              tr('切換後要離開播放器、重新進入才會生效，播放中不會即時切換。'),
          diff: tr('libmpv：格式支援最廣（mkv、各種字幕與音軌都行），') +
              tr('縮放演算法、HDR 映射、去色帶、補幀、字幕大小與延遲等') +
              tr('本頁與字幕頁的設定都能用。') +
              tr('系統播放器：解碼走系統硬解，') +
              tr('但只支援系統認得的格式（Windows 上 mkv／HEVC 等可能播不出來，') +
              tr('要看系統裝了什麼解碼器），而且不支援縮放演算法、HDR 映射、') +
              tr('去色帶、補幀、字幕／音軌切換、字幕延遲、截圖與 A-B 循環，') +
              tr('相關設定會標示「系統播放器不支援」。') +
              tr('倍速、音量、續播、佇列與自動下一部兩邊都能用。'),
          who: tr('一般保持 libmpv就好。想試系統播放器的解碼表現、') +
              tr('或 libmpv在某支影片有問題時，再切系統播放器試試；') +
              tr('系統播放器播不出來的格式切回 libmpv即可。'),
          perf: tr('兩邊都用硬解時效能接近。系統播放器少了畫面處理，') +
              tr('理論上更省電，但畫質調整也完全交給系統；') +
              tr('實際差異要看裝置與影片格式。'),
        ),
        if (_isWindows)
          _explainDropdownRow(
            title: tr('渲染器'),
            unsupported: _unsupported(s, 'rendererMode'),
            value: s.rendererMode.name,
            options: [
              ('standard', tr('標準')),
              ('gpuNext', 'gpu-next（D3D11）'),
              ('gpuNextVulkan', 'gpu-next + Vulkan'),
            ],
            onChanged: (v) => s.rendererMode = RendererMode.values.byName(v),
            what: tr('決定 libmpv 用哪個渲染器把畫面畫出來。Windows 預設') +
                tr('gpu-next + Vulkan（實測 4K 播放與快轉最穩）；gpu-next 是') +
                tr('mpv 新一代渲染器（libplacebo），色彩管理與 HDR 色調映射') +
                tr('更完整。切換後要離開播放器、重新進入才會生效。') +
                tr('你自己選過的設定不會被預設覆蓋。'),
            diff: tr('標準：OpenGL 經 ANGLE 畫進視窗。') +
                tr('gpu-next（D3D11）：mpv 直接畫在原生視窗，HDR 能保持') +
                tr('原始範圍；快轉瞬間可能掉幾幀。') +
                tr('gpu-next + Vulkan（預設）：同上，圖形 API 換 Vulkan，') +
                tr('相容性看顯示卡驅動。三種模式都支援雙指/Ctrl+滾輪') +
                tr('縮放與拖移平移（gpu-next 由 mpv 本身縮放）。PiP 是') +
                tr('Android 功能、Windows 本來就沒有，不受影響。') +
                tr('啟用失敗會自動改回標準並提示；實際在跑的渲染器') +
                tr('看解碼面板（點右上角硬解）或診斷資訊，播放頁不') +
                tr('常駐顯示。Android 暫不提供：目前內建 libmpv ') +
                tr('未編入 libplacebo/Vulkan，做了也只會假裝切換。'),
            who: tr('保持預設 Vulkan 就好。遇到黑畫面、掉幀變多或驅動') + tr('相容問題，切標準。'),
            perf: tr('gpu-next 的色彩處理比標準重，低階裝置可能更耗電；') +
                tr('Vulkan 在支援好的裝置上通常較省電、幀率較穩，') +
                tr('驅動不好的裝置反而可能卡頓。播放頁下方掉幀數字') +
                tr('三種渲染器都是真實統計、同一算法（快轉後短暫') +
                tr('重同步掉的幀不計），可以直接對比。'),
          ),
        _explainDropdownRow(
          title: tr('畫質預設'),
          unsupported: _unsupported(s, 'qualityPreset'),
          value: s.qualityPreset.name,
          options: [
            ('saver', tr('省電')),
            ('balanced', tr('平衡')),
            ('high', tr('高畫質')),
            ('extreme', tr('極致')),
          ],
          onChanged: (v) => s.qualityPreset = QualityPreset.values.byName(v),
          what: tr('一組打包好的畫質設定，選了之後會連帶調整下面的縮放演算法、') + tr('去色帶與補幀，之後還是可以再逐項改。'),
          diff: tr('省電：縮放最簡單、不做去色帶與補幀，最省電。') +
              tr('平衡：縮放品質與耗電取中間，一般影片夠用。') +
              tr('高畫質：用更銳利的縮放並開啟去色帶。') +
              tr('極致：在高畫質之上再開補幀，畫面處理最重。'),
          who: tr('不確定就選平衡。手機發熱、掉幀或想省電選省電；') + tr('接大螢幕看高畫質影片、裝置效能夠好，再往上選。'),
          perf: tr('越往上越吃 GPU，耗電與發熱也越高；裝置不夠力時反而會掉幀變卡。'),
        ),
        _explainDropdownRow(
          title: tr('解碼方式'),
          unsupported: _unsupported(s, 'decodeMode'),
          value: s.decodeMode,
          options: [
            ('auto', tr('自動硬解')),
            ('force', tr('強制硬解')),
            ('software', tr('軟解')),
          ],
          onChanged: (v) => s.decodeMode = v,
          what: tr('決定影片由誰解碼：硬解是交給裝置的專用解碼晶片，') + tr('軟解是交給 CPU 用軟體算。'),
          diff: tr('自動硬解：優先用硬解，行不通時自動換備援方式，最不容易出問題。') +
              tr('強制硬解：只走硬解路徑，不給備援，少數格式可能播不出來或黑畫面。') +
              tr('軟解：完全不用硬解，相容性最高，但最耗電。'),
          who: tr('一般選自動硬解就好。硬解出現花屏、綠屏或播不出來時，') + tr('先改軟解確認是不是硬解的問題。'),
          perf: tr('硬解最省電、CPU 幾乎沒負擔；軟解播高解析度或高碼率影片時') + tr('CPU 會很忙，容易發熱掉幀。'),
        ),
        _explainDropdownRow(
          title: tr('縮放演算法'),
          unsupported: _unsupported(s, 'scaleAlgo'),
          value: s.scaleAlgo,
          options: const [
            ('bilinear', 'bilinear'),
            ('spline36', 'spline36'),
            ('ewa_lanczossharp', 'ewa_lanczossharp'),
            ('ewa_lanczos', 'ewa_lanczos'),
          ],
          onChanged: (v) => s.scaleAlgo = v,
          what:
              tr('影片解析度跟螢幕不一樣時，要把畫面放大或縮小，') + tr('這個選項決定用什麼方法計算，影響銳利度與邊緣乾不乾淨。'),
          diff: tr('bilinear：最快，畫面偏柔、細節少。') +
              tr('spline36：銳利與速度平衡，日常看不出明顯缺點。') +
              tr('ewa_lanczossharp：最銳利，低解析度放大時細節保留較好。') +
              tr('ewa_lanczos：同樣是高品質放大，銳利程度比 sharp 版收斂一點。'),
          who: tr('影片解析度本來就跟螢幕接近時差別很小，選 spline36 即可。') +
              tr('常把 720p／1080p 放大到大螢幕、又在意銳利度，再選 ewa 開頭的。'),
          perf: tr('bilinear 幾乎不吃效能；ewa 系列最吃 GPU，') + tr('高解析度影片在效能弱的裝置上可能掉幀。'),
        ),
        _explainDropdownRow(
          title: tr('HDR 色調映射'),
          unsupported: _unsupported(s, 'toneMapping'),
          value: s.toneMapping,
          options: const [
            ('bt.2390', 'BT.2390'),
            ('mobius', 'Mobius'),
            ('hable', 'Hable'),
          ],
          onChanged: (v) => s.toneMapping = v,
          what: tr('HDR 影片的亮度範圍比一般螢幕能顯示的還大，') +
              tr('播放時要把過亮的部分壓回螢幕能顯示的範圍，') +
              tr('這個選項決定怎麼壓。非 HDR 影片不受影響。'),
          diff: tr('BT.2390：業界標準做法，整體亮度與顏色最自然。') +
              tr('Mobius：盡量保留亮部細節，畫面通常比較亮。') +
              tr('Hable：電影感的壓法，亮部收得比較多，畫面偏暗、對比感強。'),
          who: tr('選 BT.2390 就好。覺得 HDR 影片太暗可以試 Mobius；') +
              tr('覺得亮部太刺眼、想要電影感，試 Hable。'),
          perf: tr('三種的效能差異很小，只在播 HDR 影片時才會用到。'),
        ),
        if (_isAndroid)
          _explainSwitchRow(
            title: tr('零拷貝硬解'),
            unsupported: _unsupported(s, 'zeroCopyHwdec'),
            value: s.boolOf('zeroCopyHwdec', true),
            onChanged: (v) => s.setBool('zeroCopyHwdec', v),
            what: tr('硬解解出來的每一幀畫面，直接交給顯示晶片上螢幕，') + tr('中間不經過記憶體複製，所以叫零拷貝。'),
            diff: tr('開啟：少一次複製，播放更順、更省電，') +
                tr('行不通時會自動退回一般硬解。') +
                tr('關閉：走一般硬解路徑，畫面要多複製一次，相容性最保守。'),
            who: tr('保持開啟即可。遇到特定影片黑畫面、花屏或播不出來，') + tr('可以關掉再試一次確認。'),
            perf: tr('開啟時 CPU 與記憶體負擔較低，高解析度、高碼率影片差別較明顯。'),
          ),
        _explainSwitchRow(
          title: tr('去色帶'),
          unsupported: _unsupported(s, 'deband'),
          value: s.deband,
          onChanged: (v) => s.deband = v,
          what: tr('夜空、漸層背景這類慢慢變色的畫面，有時會一圈一圈分層，') +
              tr('像等高線一樣，這叫色帶。去色帶會把這些分層抹平。'),
          diff: tr('開啟：漸層比較平順自然，代價是畫面會稍微柔一點。') + tr('關閉：完全不處理，畫面最銳利，但色帶會原樣出現。'),
          who: tr('常看動畫、夜景或低碼率影片、又在意漸層乾淨度的人適合開啟；') + tr('沒注意到色帶問題就不用開。'),
          perf: tr('會多用一點 GPU，一般裝置負擔不大；效能吃緊、已經掉幀時先關掉。'),
        ),
        _explainSwitchRow(
          title: tr('補幀'),
          unsupported: _unsupported(s, 'interpolation'),
          value: s.interpolation,
          onChanged: (v) => s.interpolation = v,
          what: tr('把影片的幀率對齊螢幕的更新率重新取樣，') +
              tr('讓鏡頭移動的畫面看起來比較順。') +
              tr('這不是 AI 生成新畫面，只是把現有的幀混合重排。'),
          diff: tr('開啟：平移鏡頭、捲動字幕比較滑順，') +
              tr('但少數畫面可能有殘影或不自然的頓挫感。') +
              tr('關閉：照影片原本的幀率播放，最忠實原作。'),
          who: tr('看 24 幀電影覺得平移畫面一格一格跳的人可以試著開啟；') + tr('不喜歡加工過的感覺就保持關閉。'),
          perf: tr('開啟後 GPU 負擔明顯增加，也比較耗電；') + tr('裝置不夠力時反而更卡。'),
        ),
      ];

  List<Widget> _playback(SettingsStore s) => [
        _switchRow(tr('記住播放進度'), s.boolOf('rememberPos', true),
            (v) => s.setBool('rememberPos', v)),
        _switchRow(tr('記錄播放歷史'), s.recordHistory, (v) => s.recordHistory = v,
            subtitleText:
                tr('關閉後不記錄最近播放與續播位置，') + tr('也不會用舊進度續播；既有紀錄保留，可在紀錄頁清除')),
        _switchRow(tr('自動播放下一部'), s.boolOf('autoNext', false),
            (v) => s.setBool('autoNext', v)),
        if (_isAndroid)
          _switchRow(tr('音量控制系統音量'), s.boolOf('systemVolume', true),
              (v) => s.setBool('systemVolume', v))
        else
          _switchRow(tr('音量控制系統音量'), false, (_) {},
              subtitleText: tr('Windows 維持應用內音量'), enabled: false),
        if (_isAndroid) ...[
          _switchRow(tr('背景播放'), s.boolOf('backgroundPlay', true), (v) {
            s.setBool('backgroundPlay', v);
            if (v) {
              OpenCoordinator.instance.requestNotificationPermission();
            }
          }),
          _switchRow(
              tr('子母畫面'), s.boolOf('pip', true), (v) => s.setBool('pip', v)),
        ],
        if (_isWindows) ...[
          _switchRow(tr('視窗永遠置頂'), s.boolOf('alwaysOnTop', false), (v) {
            s.setBool('alwaysOnTop', v);
            windowManager.setAlwaysOnTop(v);
          }),
          _switchRow(tr('拖放開啟檔案'), s.boolOf('dragDrop', true),
              (v) => s.setBool('dragDrop', v)),
          _switchRow(tr('單一實例'), s.boolOf('singleInstance', true),
              (v) => s.setBool('singleInstance', v)),
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              contentPadding: const EdgeInsets.fromLTRB(
                  14, settingsRowInset, settingsRowInset, settingsRowInset),
              minVerticalPadding: 0,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
              title: Text(tr('註冊檔案關聯'),
                  style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      height: 1.3)),
              subtitle: Text(tr('可攜版啟動時自動註冊，點此重新註冊')),
              trailing: const Icon(Icons.link_outlined, size: 20),
              onTap: () => _registerAssociations(),
            ),
          ),
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              contentPadding: const EdgeInsets.fromLTRB(
                  14, settingsRowInset, settingsRowInset, settingsRowInset),
              minVerticalPadding: 0,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
              title: Text(tr('檢查重複影片'),
                  style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      height: 1.3)),
              subtitle: Text(tr('選資料夾，用畫面指紋找重複與長短版；掃描過的會記住')),
              trailing: const Icon(Icons.file_copy_outlined, size: 20),
              onTap: () => pickFolderAndCheckDuplicates(context, s),
            ),
          ),
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              contentPadding: const EdgeInsets.fromLTRB(
                  14, settingsRowInset, settingsRowInset, settingsRowInset),
              minVerticalPadding: 0,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
              title: Text(tr('去黑邊轉直立'),
                  style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      height: 1.3)),
              subtitle: Text(tr('選資料夾，批次偵測左右黑邊並輸出直立影片')),
              trailing: const Icon(Icons.crop, size: 20),
              onTap: () => pickFolderAndCropBars(context, s),
            ),
          ),
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              contentPadding: const EdgeInsets.fromLTRB(
                  14, settingsRowInset, settingsRowInset, settingsRowInset),
              minVerticalPadding: 0,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
              title: Text(tr('開啟 Windows 預設應用程式設定'),
                  style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      height: 1.3)),
              subtitle: Text(tr('把影音格式的預設播放器選成 WMP')),
              trailing: Icon(Icons.open_in_new_outlined, size: 20),
              onTap: () =>
                  Process.start('explorer.exe', ['ms-settings:defaultapps']),
            ),
          ),
        ],
      ];

  /// Player display items: fixed elements listed locked, every
  /// other element is a switch. Turning one off removes it from
  /// the player page and the control bar closes ranks.
  List<Widget> _playerDisplay(SettingsStore s) => [
        _SectionTitle(tr('固定顯示（不可關）')),
        for (final label in fixedPlayerDisplayLabels)
          _boolRow(
            title: label,
            value: true,
            onChanged: null,
            subtitleText: tr('固定'),
          ),
        _SectionTitle(tr('可選擇顯示')),
        for (final item in PlayerDisplayItem.values)
          _switchRow(item.label, s.showPlayerItem(item),
              (v) => s.setShowPlayerItem(item, v)),
      ];

  List<Widget> _subtitle(SettingsStore s) => [
        _sliderRow(
            tr('字幕大小'),
            s.doubleOf('subtitleSize', 100).round().toString(),
            s.doubleOf('subtitleSize', 100),
            60,
            160,
            (v) => s.setDouble('subtitleSize', v),
            unsupported: _unsupported(s, 'subtitleSize')),
        _switchRow(tr('優先繁體字幕'), s.boolOf('preferZhTw', true),
            (v) => s.setBool('preferZhTw', v),
            unsupported: _unsupported(s, 'preferZhTw')),
        _sliderRow(
            tr('字幕延遲（秒）'),
            s.doubleOf('subDelay', 0).toStringAsFixed(1),
            s.doubleOf('subDelay', 0),
            -5,
            5,
            (v) => s.setDouble('subDelay', (v * 10).round() / 10),
            unsupported: _unsupported(s, 'subDelay')),
        _sliderRow(
            tr('音訊延遲（秒）'),
            s.doubleOf('audioDelay', 0).toStringAsFixed(1),
            s.doubleOf('audioDelay', 0),
            -5,
            5,
            (v) => s.setDouble('audioDelay', (v * 10).round() / 10),
            unsupported: _unsupported(s, 'audioDelay')),
        _switchRow(tr('音量正規化'), s.boolOf('loudnorm', false),
            (v) => s.setBool('loudnorm', v),
            unsupported: _unsupported(s, 'loudnorm')),
        if (_isWindows)
          _switchRow(tr('音訊直通'), s.boolOf('passthrough', false),
              (v) => s.setBool('passthrough', v),
              unsupported: _unsupported(s, 'passthrough')),
      ];

  List<Widget> _gestures(SettingsStore s) => [
        _switchRow(tr('單擊畫面升起 / 收起控制欄'), s.boolOf('gTap', true),
            (v) => s.setBool('gTap', v)),
        _switchRow(tr('雙擊左右側快退 / 快進（正中間播放 / 暫停）'), s.boolOf('gDouble', true),
            (v) => s.setBool('gDouble', v)),
        _sliderRow(
            tr('快退 / 快進秒數'),
            trf('{0} 秒', [s.doubleOf('seekStepSeconds', 10).round()]),
            s.doubleOf('seekStepSeconds', 10),
            1,
            60,
            (v) => s.setDouble('seekStepSeconds', v.roundToDouble())),
        _switchRow(tr('左右滑動調整進度'), s.boolOf('gSeek', true),
            (v) => s.setBool('gSeek', v)),
        _switchRow(tr('上下滑動亮度 / 音量'), s.boolOf('gVolume', true),
            (v) => s.setBool('gVolume', v)),
        _switchRow(tr('長按暫時倍速'), s.boolOf('gLongPress', true),
            (v) => s.setBool('gLongPress', v)),
      ];

  List<Widget> _shortcuts(SettingsStore s) => [
        _sliderRow(
            tr('方向鍵快退 / 快進秒數'),
            trf('{0} 秒', [s.doubleOf('seekStepSeconds', 10).round()]),
            s.doubleOf('seekStepSeconds', 10),
            1,
            60,
            (v) => s.setDouble('seekStepSeconds', v.roundToDouble())),
        for (final (label, key) in [
          (tr('播放 / 暫停'), tr('空白鍵')),
          (tr('快退 / 快進'), '← →'),
          (tr('音量'), '↑ ↓'),
          (tr('全螢幕'), 'F'),
          (tr('字幕開關'), 'V'),
          (tr('解碼面板'), 'Q'),
          (tr('靜音'), 'M'),
          (tr('截圖'), 'S'),
          (tr('上一部 / 下一部'), 'P / N'),
          (tr('播放速度'), '+ / -'),
          (tr('離開全螢幕'), 'Esc'),
        ])
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              contentPadding: const EdgeInsets.fromLTRB(
                  14, settingsRowInset, settingsRowInset, settingsRowInset),
              minVerticalPadding: 0,
              title: Text(label,
                  style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      height: 1.3)),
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
              contentPadding: const EdgeInsets.fromLTRB(
                  14, settingsRowInset, settingsRowInset, settingsRowInset),
              minVerticalPadding: 0,
              title: Text('WMP — Wei Modern Player'),
              subtitle: Text(trf('版本 {0}', [snap.data?.version ?? '…']) +
                  '${UpdateService.isPortable ? tr(' · 可攜式') : ''}'),
            ),
          ),
        ),
        _row(
            tr('更新通道'),
            SegmentedButton<UpdateChannel>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                    value: UpdateChannel.stable, label: Text(tr('正式版'))),
                ButtonSegment(
                    value: UpdateChannel.preview, label: Text(tr('正式＋預覽'))),
              ],
              selected: {s.updateChannel},
              onSelectionChanged: (v) => s.updateChannel = v.first,
            )),
        Card(
          key: const Key('aboutRow-restore'),
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            contentPadding: const EdgeInsets.fromLTRB(
                14, settingsRowInset, settingsRowInset, settingsRowInset),
            minVerticalPadding: 0,
            minTileHeight: aboutRowHeight,
            title: Text(tr('還原預設設定'),
                style: TextStyle(
                    fontSize: 13.5, fontWeight: FontWeight.w500, height: 1.3)),
            trailing: const Icon(Icons.restart_alt, size: 20),
            onTap: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (_) => AlertDialog(
                  title: Text(tr('還原預設設定')),
                  content: Text(tr('所有設定回到預設，紀錄與播放進度保留。')),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: Text(tr('取消'))),
                    FilledButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: Text(tr('還原'))),
                  ],
                ),
              );
              if (ok == true) await s.resetPreferences();
            },
          ),
        ),
        Card(
          key: const Key('aboutRow-exportBackup'),
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            contentPadding: const EdgeInsets.fromLTRB(
                14, settingsRowInset, settingsRowInset, settingsRowInset),
            minVerticalPadding: 0,
            minTileHeight: aboutRowHeight,
            title: Text(tr('匯出設定備份'),
                style: TextStyle(
                    fontSize: 13.5, fontWeight: FontWeight.w500, height: 1.3)),
            trailing: const Icon(Icons.upload_file_outlined, size: 20),
            onTap: () => _exportSettingsBackup(s),
          ),
        ),
        Card(
          key: const Key('aboutRow-importBackup'),
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            contentPadding: const EdgeInsets.fromLTRB(
                14, settingsRowInset, settingsRowInset, settingsRowInset),
            minVerticalPadding: 0,
            minTileHeight: aboutRowHeight,
            title: Text(tr('匯入設定備份'),
                style: TextStyle(
                    fontSize: 13.5, fontWeight: FontWeight.w500, height: 1.3)),
            trailing: const Icon(Icons.file_download_outlined, size: 20),
            onTap: () => _importSettingsBackup(s),
          ),
        ),
        Card(
          key: const Key('aboutRow-diagnostics'),
          margin: const EdgeInsets.only(bottom: 8),
          child: ExpansionTile(
            tilePadding: const EdgeInsets.fromLTRB(
                14, settingsRowInset, settingsRowInset, settingsRowInset),
            minTileHeight: aboutRowHeight,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            collapsedShape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            title: Text(tr('診斷資訊'),
                style: TextStyle(
                    fontSize: 13.5, fontWeight: FontWeight.w500, height: 1.3)),
            children: [
              ListTile(
                subtitle: Text(trf('媒體資訊 完整 {0} · 部分 {1} · 失敗 {2}\n{3}\n', [
                      MetaProbe.diagComplete,
                      MetaProbe.diagPartial,
                      MetaProbe.diagFailed,
                      MetaProbe.lastDiagnostic
                    ]) +
                    trf('預覽圖 成功 {0} · 失敗 {1} · {2}\n', [
                      VideoThumb.diagOk,
                      VideoThumb.diagFailed,
                      VideoThumb.lastDiagnostic
                    ]) +
                    '${pathDiagnosticsText((k) => s.stringOf(k, ''))}'),
              ),
              ListTile(
                leading: const Icon(Icons.copy_outlined, size: 20),
                title: Text(tr('複製診斷與崩潰日誌')),
                subtitle: Text(tr('不含檔名與路徑')),
                onTap: () async {
                  final text = await CrashLog.exportText(trf(
                          '媒體資訊 完整 {0} · 部分 {1} · 失敗 {2}\n', [
                        MetaProbe.diagComplete,
                        MetaProbe.diagPartial,
                        MetaProbe.diagFailed
                      ]) +
                      trf('預覽圖 成功 {0} · 失敗 {1}\n',
                          [VideoThumb.diagOk, VideoThumb.diagFailed]) +
                      '${pathDiagnosticsText((k) => s.stringOf(k, ''))}');
                  await Clipboard.setData(ClipboardData(text: text));
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(tr('已複製診斷與崩潰日誌'))));
                  }
                },
              ),
              ListTile(
                leading: const Icon(Icons.save_alt_outlined, size: 20),
                title: Text(tr('匯出診斷與崩潰日誌')),
                onTap: () async {
                  final text = await CrashLog.exportText(
                      pathDiagnosticsText((k) => s.stringOf(k, '')));
                  final dir = await getDownloadsDirectory() ??
                      await getApplicationDocumentsDirectory();
                  final stamp = DateTime.now()
                      .toIso8601String()
                      .replaceAll(RegExp(r'[:.]'), '-')
                      .substring(0, 19);
                  final file = File('${dir.path}/WMP-diagnostics-$stamp.txt');
                  await file.writeAsString(text);
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(trf('已匯出：{0}', [file.path]))));
                  }
                },
              ),
              ListTile(
                leading: const Icon(Icons.delete_outline, size: 20),
                title: Text(tr('清除崩潰日誌')),
                onTap: () async {
                  await CrashLog.clear();
                  if (mounted) {
                    ScaffoldMessenger.of(context)
                        .showSnackBar(SnackBar(content: Text(tr('崩潰日誌已清除'))));
                  }
                },
              ),
            ],
          ),
        ),
        Card(
          key: const Key('aboutRow-checkUpdate'),
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            contentPadding: const EdgeInsets.fromLTRB(
                14, settingsRowInset, settingsRowInset, settingsRowInset),
            minVerticalPadding: 0,
            minTileHeight: aboutRowHeight,
            title: Text(tr('檢查更新'),
                style: TextStyle(
                    fontSize: 13.5, fontWeight: FontWeight.w500, height: 1.3)),
            trailing: const Icon(Icons.system_update_outlined, size: 20),
            onTap: () => _checkUpdate(s),
          ),
        ),
        Card(
          key: const Key('aboutRow-licenses'),
          margin: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            contentPadding: const EdgeInsets.fromLTRB(
                14, settingsRowInset, settingsRowInset, settingsRowInset),
            minVerticalPadding: 0,
            minTileHeight: aboutRowHeight,
            title: Text(tr('授權與第三方元件'),
                style: TextStyle(
                    fontSize: 13.5, fontWeight: FontWeight.w500, height: 1.3)),
            trailing: const Icon(Icons.description_outlined, size: 20),
            onTap: () => showDialog<void>(
              context: context,
              builder: (_) => AlertDialog(
                title: Text(tr('授權與第三方元件')),
                content: SingleChildScrollView(
                  child: Text(thirdPartyLicensesText,
                      style: TextStyle(fontSize: 12.5, height: 1.5)),
                ),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(tr('關閉'))),
                ],
              ),
            ),
          ),
        ),
      ];

  /// Portable build has no installer to write registry keys, so
  /// register the same ProgIds/Capabilities under HKCU (no admin).
  Future<void> _registerAssociations() async {
    final ok = await registerWindowsAssociations();
    if (ok) {
      widget.settings.setString('assocRegisteredExe',
          windowsAssociationMarker(Platform.resolvedExecutable));
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content:
            Text(ok ? tr('已註冊，右鍵「開啟方式」或「預設應用程式」可選 WMP') : tr('註冊失敗，請重試'))));
  }

  Future<void> _checkUpdate(SettingsStore s) => showUpdateDialog(context, s);

  void _backupSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _exportSettingsBackup(SettingsStore s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(tr('匯出設定備份')),
        content: Text(tr('只含設定，不含紀錄與檔案路徑')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr('取消'))),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tr('匯出'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      final stamp = DateTime.now()
          .toIso8601String()
          .replaceAll(RegExp(r'[:.]'), '-')
          .substring(0, 19);
      final uri = await FilePicker.saveFile(
        fileName: 'WMP-settings-$stamp.json',
        bytes: Uint8List.fromList(utf8.encode(s.exportSettingsBackup())),
        mimeType: 'application/json',
      );
      if (uri != null) _backupSnack(tr('設定備份已匯出'));
    } catch (e, st) {
      CrashLog.recordCaught('settings backup export', e, st);
      _backupSnack(tr('匯出失敗，請重試'));
    }
  }

  Future<void> _importSettingsBackup(SettingsStore s) async {
    final List<PlatformFile> files;
    try {
      files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['json'],
      );
    } catch (e, st) {
      CrashLog.recordCaught('settings backup pick', e, st);
      _backupSnack(tr('讀不到這個檔案'));
      return;
    }
    final file = files.firstOrNull;
    if (file == null || !mounted) return;
    final ParsedSettingsBackup backup;
    try {
      backup = parseSettingsBackup(utf8.decode(await file.readAsBytes()));
    } on SettingsBackupException catch (e, st) {
      CrashLog.recordCaught('settings backup parse', e, st);
      _backupSnack(switch (e.error) {
        BackupError.notJson || BackupError.notBackup => tr('這不是 WMP 設定備份檔'),
        BackupError.versionTooNew => tr('備份版本太新，請先更新 WMP'),
        BackupError.invalidValue => tr('備份內容有誤，未套用'),
      });
      return;
    } catch (e, st) {
      CrashLog.recordCaught('settings backup read', e, st);
      _backupSnack(tr('讀不到這個檔案'));
      return;
    }
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(tr('匯入設定備份')),
        content: Text(tr('目前設定會被備份取代，紀錄與播放進度保留。')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr('取消'))),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tr('匯入'))),
        ],
      ),
    );
    if (ok != true) return;
    await s.importSettingsBackup(backup);
    _backupSnack(tr('設定已匯入，立即生效；播放引擎與渲染器下次進入播放器生效。'));
  }

  Widget _row(String title, Widget control) {
    return Card(
      key: Key('settingsSegmentedCard:$title'),
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        // Control inset settingsRowInset on left/right/bottom so
        // its radius is concentric with the card; title aligns
        // with the other rows' 14dp text inset (6 + 8).
        padding: const EdgeInsets.fromLTRB(
            settingsRowInset, 10, settingsRowInset, settingsRowInset),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Text(title,
                  style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      height: 1.3)),
            ),
            const SizedBox(height: 10),
            SizedBox(width: double.infinity, child: control),
          ],
        ),
      ),
    );
  }

  /// One switch-row layout for every bool setting, with or without
  /// (Card keys are unique per title: identical keys among
  /// ListView siblings break sliver child matching on rebuild —
  /// tapping a player-display switch threw the list back to the
  /// fixed section, 2026-12-23.)
  /// the ? button: identical padding, switch size and right edge,
  /// so switches line up down the whole settings page.
  Widget _boolRow({
    required String title,
    required bool value,
    required ValueChanged<bool>? onChanged,
    String? subtitleText,
    VoidCallback? onHelp,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      key: Key('settingsBoolCard:$title'),
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        // Left title inset 14; switch sits settingsRowInset from
        // the top, bottom and right edges (concentric corners).
        padding: const EdgeInsets.fromLTRB(
            14, settingsRowInset, settingsRowInset, settingsRowInset),
        // Single-line rows are exactly switch-height so the top
        // and bottom gaps equal the right inset; subtitle rows
        // grow and the switch centres.
        child: SizedBox(
          height: subtitleText == null ? 32 : null,
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(title,
                        style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                            height: 1.3)),
                    if (subtitleText != null)
                      Text(subtitleText,
                          style: TextStyle(
                              fontSize: 11.5, color: scheme.onSurfaceVariant)),
                  ],
                ),
              ),
              if (onHelp != null)
                IconButton(
                  icon: const Icon(Icons.help_outline, size: 16),
                  color: scheme.onSurfaceVariant,
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints.tightFor(width: 32, height: 32),
                  style: IconButton.styleFrom(
                    minimumSize: const Size(32, 32),
                    maximumSize: const Size(32, 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  visualDensity: VisualDensity.compact,
                  onPressed: onHelp,
                ),
              Switch(value: value, onChanged: onChanged),
            ],
          ),
        ),
      ),
    );
  }

  Widget _switchRow(String title, bool value, ValueChanged<bool> onChanged,
      {bool unsupported = false, String? subtitleText, bool enabled = true}) {
    return _boolRow(
      title: title,
      value: value,
      onChanged: (unsupported || !enabled) ? null : onChanged,
      subtitleText: unsupported ? tr('系統播放器不支援') : subtitleText,
    );
  }

  Widget _sliderRow(String title, String valueLabel, double value, double min,
      double max, ValueChanged<double> onChanged,
      {bool unsupported = false}) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        contentPadding: const EdgeInsets.fromLTRB(
            14, settingsRowInset, settingsRowInset, settingsRowInset),
        minVerticalPadding: 0,
        title: Text(title,
            style: const TextStyle(
                fontSize: 13.5, fontWeight: FontWeight.w500, height: 1.3)),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (unsupported)
              Text(tr('系統播放器不支援'), style: TextStyle(fontSize: 11.5)),
            Slider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              divisions: ((max - min) * 2).round(),
              onChanged: unsupported ? null : onChanged,
            ),
          ],
        ),
        trailing: Text(valueLabel),
      ),
    );
  }

  /// Dropdown row: name left, small ? help button, option right-aligned.
  /// Tapping the option expands a drawer of choices below the row
  /// (custom, not the native DropdownButton menu).
  Widget _explainDropdownRow({
    required String title,
    required String value,
    required List<(String, String)> options,
    required ValueChanged<String> onChanged,
    required String what,
    required String diff,
    required String who,
    required String perf,
    bool unsupported = false,
  }) {
    return _ExplainDropdownRow(
      title: title,
      value: value,
      options: options,
      onChanged: onChanged,
      unsupported: unsupported,
      onHelp: () => _showSettingHelp(title, what, diff, who, perf),
    );
  }

  /// Bool row: name left, ? hugging the switch, Switch right
  /// (never a menu for on/off).
  Widget _explainSwitchRow({
    required String title,
    required bool value,
    required ValueChanged<bool> onChanged,
    required String what,
    required String diff,
    required String who,
    required String perf,
    bool unsupported = false,
  }) {
    return _boolRow(
      title: title,
      value: value,
      onChanged: unsupported ? null : onChanged,
      subtitleText: unsupported ? tr('系統播放器不支援') : null,
      onHelp: () => _showSettingHelp(title, what, diff, who, perf),
    );
  }

  Future<void> _showSettingHelp(
      String title, String what, String diff, String who, String perf) {
    Widget section(String heading, String body) => Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(heading,
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text(body, style: const TextStyle(fontSize: 13, height: 1.45)),
            ],
          ),
        );
    return showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                section(tr('是什麼'), what),
                section(tr('選項差別'), diff),
                section(tr('適合誰'), who),
                section(tr('效能影響'), perf),
              ],
            ),
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(tr('知道了')),
          ),
        ],
      ),
    );
  }
}

/// Expandable drawer dropdown: header row (name left, ? , current option
/// right with chevron); tapping expands the option list full-width below.
/// Selected option = bright background + primary outline, no checkmark.
class _ExplainDropdownRow extends StatefulWidget {
  const _ExplainDropdownRow({
    required this.title,
    required this.value,
    required this.options,
    required this.onChanged,
    required this.onHelp,
    this.unsupported = false,
  });

  final String title;
  final String value;
  final List<(String, String)> options;
  final ValueChanged<String> onChanged;
  final VoidCallback onHelp;
  final bool unsupported;

  @override
  State<_ExplainDropdownRow> createState() => _ExplainDropdownRowState();
}

class _ExplainDropdownRowState extends State<_ExplainDropdownRow> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final current = widget.options.firstWhere(
      (o) => o.$1 == widget.value,
      orElse: () => widget.options.first,
    );
    return Card(
      key: Key('settingsDropdownCard:${widget.title}'),
      margin: const EdgeInsets.only(bottom: 8),
      child: Column(
        children: [
          Padding(
            // Chip inset settingsRowInset top/bottom/right,
            // concentric with the card radius.
            padding: const EdgeInsets.fromLTRB(
                14, settingsRowInset, settingsRowInset, settingsRowInset),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(widget.title,
                          style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w500,
                              height: 1.3)),
                      if (widget.unsupported)
                        Text(tr('系統播放器不支援'),
                            style: TextStyle(
                                fontSize: 11.5,
                                color: scheme.onSurfaceVariant)),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.help_outline, size: 16),
                  color: scheme.onSurfaceVariant,
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints.tightFor(width: 32, height: 32),
                  style: IconButton.styleFrom(
                    minimumSize: const Size(32, 32),
                    maximumSize: const Size(32, 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  visualDensity: VisualDensity.compact,
                  onPressed: widget.onHelp,
                ),
                InkWell(
                  borderRadius: BorderRadius.circular(settingsInnerRadius),
                  onTap: widget.unsupported
                      ? null
                      : () => setState(() => _open = !_open),
                  child: Container(
                    key: Key('settingsOptionChip:${widget.title}'),
                    // Same 32dp height as the switch / ? button so
                    // the top and bottom gaps are exactly the inset.
                    height: 32,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(settingsInnerRadius),
                      border: Border.all(
                          color: _open ? scheme.primary : scheme.outline,
                          width: _open ? 1.2 : 0.7),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(current.$2,
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: widget.unsupported
                                    ? scheme.onSurfaceVariant
                                    : scheme.onSurface)),
                        const SizedBox(width: 2),
                        AnimatedRotation(
                          turns: _open ? 0.5 : 0,
                          duration: const Duration(milliseconds: 160),
                          child: Icon(Icons.expand_more,
                              size: 18, color: scheme.onSurface),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          // AnimatedSize + conditional child: AnimatedCrossFade
          // kept the hidden options' height in the card, making
          // the chip's bottom gap larger than the top.
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            alignment: Alignment.topCenter,
            child: !_open
                ? const SizedBox(width: double.infinity, height: 0)
                : Padding(
                    padding: const EdgeInsets.fromLTRB(settingsRowInset, 0,
                        settingsRowInset, settingsRowInset),
                    child: Column(
                      children: [
                        for (final (v, label) in widget.options)
                          Padding(
                            padding:
                                const EdgeInsets.only(top: settingsRowInset),
                            child: InkWell(
                              key: Key('settingsOptionItem:${widget.title}:$v'),
                              borderRadius:
                                  BorderRadius.circular(settingsInnerRadius),
                              onTap: () {
                                widget.onChanged(v);
                                setState(() => _open = false);
                              },
                              child: Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 10),
                                decoration: BoxDecoration(
                                  color: v == current.$1
                                      ? scheme.primaryContainer
                                      : scheme.surfaceContainerHighest,
                                  borderRadius: BorderRadius.circular(
                                      settingsInnerRadius),
                                  border: Border.all(
                                    color: v == current.$1
                                        ? scheme.primary
                                        : scheme.outlineVariant,
                                    width: v == current.$1 ? 1.2 : 0.7,
                                  ),
                                ),
                                child: Text(label,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: v == current.$1
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                      color: scheme.onSurface,
                                    )),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
