/// WMP entry point. This file only wires modules together:
/// startup, the MaterialApp, and re-exports for tests/tools.
/// Module map: docs/architecture.md. New feature code goes in
/// its feature module, never here.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart'
    show kBackMouseButton, kForwardMouseButton;
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:window_manager/window_manager.dart';

import 'app/home_shell.dart';
import 'app/navigation.dart';
import 'app/theme.dart';
import 'app/window_assoc.dart';
import 'crash_log.dart';
import 'legacy_cleanup.dart';
import 'l10n.dart';
import 'open_coordinator.dart';
import 'open_request.dart';
import 'path_diagnostics.dart';
import 'settings_store.dart';

export 'app/design_tokens.dart';
export 'app/home_shell.dart';
export 'app/licenses.dart';
export 'app/navigation.dart';
export 'app/shared_widgets.dart';
export 'app/theme.dart';
export 'app/window_assoc.dart';
export 'library/history_page.dart';
export 'library/library_page.dart';
export 'library/meta_probe.dart';
export 'library/scan.dart';
export 'library/video_thumb.dart';
export 'player/player_page.dart';
export 'player/player_widgets.dart';
export 'settings/settings_page.dart';
export 'update/update_dialog.dart';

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
  // Removed in 0.2.0: delete the old duplicate-check fingerprint
  // cache from the app support directory. Bounded and
  // failure-proof; touches nothing else.
  await deleteLegacyFingerprintCache()
      .timeout(const Duration(seconds: 2), onTimeout: () {});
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
    // Two single-instance domains: an Explorer open only forwards
    // to a running player-only window, never to the library, so
    // the library keeps its foreground/background state untouched
    // and closing the video does not surface it. An icon launch
    // only forwards to the library.
    final instanceKind = windowsInstanceKindForLaunch(
        hasExternalItems: initialItems.isNotEmpty);
    if (settings.boolOf('singleInstance', true) &&
        await SingleInstance.forwardIfRunning(initialItems,
            kind: instanceKind)) {
      // Handed to the same-kind running instance. Exit before
      // any window.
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
    settings.setStringSilent(
        diagPerfKey, perfDiagText(startupMs: startupWatch.elapsedMilliseconds));
  });
  if (Platform.isWindows) {
    unawaited(() async {
      try {
        final adapters = await gpuAdapters();
        settings.setStringSilent(diagGpuKey, gpuDiagText(adapters));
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
      },
          kind: windowsInstanceKindForLaunch(
              hasExternalItems: initialItems.isNotEmpty));
    }
  }
}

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
        navigatorObservers: [NavObserver()],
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
