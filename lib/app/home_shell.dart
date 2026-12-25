/// App shell: library/records tabs, external-open player-only
/// mode, launch update check. Wires pages together; pages never
/// import the shell.
library;

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../crash_log.dart';
import '../l10n.dart';
import '../library/history_page.dart';
import '../library/library_page.dart';
import '../library/scan.dart';
import '../open_coordinator.dart';
import '../open_request.dart';
import '../player/player_page.dart';
import '../remote/remote_page.dart';
import '../settings_store.dart';
import '../update/update_dialog.dart';
import '../update_service.dart';
import 'navigation.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:window_manager/window_manager.dart';

class HomeShell extends StatefulWidget {
  const HomeShell(
      {super.key, required this.settings, this.initialItems = const []});

  final SettingsStore settings;

  /// Non-empty only for external opens: player-only mode.
  final List<OpenItem> initialItems;

  @override
  State<HomeShell> createState() => _HomeShellState();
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
        // Windows Explorer open: title only, no back arrow.
        showBackButton: !Platform.isWindows,
      );
    }
    final narrow = widthClassOf(context) == WidthClass.compact;
    // Remote tab exists only while enabled in Settings > 遠端;
    // turning it off removes the destination completely.
    final remoteOn = widget.settings.remoteEnabled;
    final pages = [
      LibraryPage(settings: widget.settings),
      if (remoteOn) RemotePage(settings: widget.settings),
      HistoryPage(settings: widget.settings),
    ];
    final icons = [
      Icons.folder_outlined,
      if (remoteOn) Icons.cloud_outlined,
      Icons.history,
    ];
    final labels = [
      tr('媒體庫'),
      if (remoteOn) tr('遠端'),
      tr('紀錄'),
    ];
    // Clamp after the remote tab disappears under the selection.
    final index = _index.clamp(0, pages.length - 1);
    final shell = Scaffold(
      body: Row(
        children: [
          if (!narrow)
            NavigationRail(
              selectedIndex: index,
              onDestinationSelected: (i) => setState(() => _index = i),
              labelType: NavigationRailLabelType.none,
              destinations: [
                for (var i = 0; i < icons.length; i++)
                  NavigationRailDestination(
                      icon: Icon(icons[i], size: 20), label: Text(labels[i])),
              ],
            ),
          Expanded(child: IndexedStack(index: index, children: pages)),
        ],
      ),
      bottomNavigationBar: narrow
          ? NavigationBar(
              selectedIndex: index,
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
          if (mediaExtSet.contains(f.path.split('.').last.toLowerCase())) {
            Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => PlayerPage(
                settings: widget.settings,
                path: f.path,
                title: f.path.split(Platform.pathSeparator).last,
                queue: [
                  for (final e in details.files)
                    if (mediaExtSet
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
