/// Media library page: folder/tree/all-videos browsing, sort &
/// view options, search, file actions. State methods are split
/// into part files by concern (scan / views / actions); they are
/// extensions on the page state within this library only.
library;

import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import '../app/navigation.dart';
import '../crash_log.dart';
import '../tools/crop_page.dart';
import '../tools/duplicate_page.dart';
import '../file_delete.dart';
import '../l10n.dart';
import '../open_request.dart';
import '../path_diagnostics.dart';
import '../player/player_page.dart';
import '../player/subtitle_sidecar.dart';
import '../settings/settings_page.dart';
import '../settings_store.dart';
import 'meta_probe.dart';
import 'scan.dart';
import 'video_thumb.dart';
import '../open_coordinator.dart';
import '../perf_tuning.dart';

part 'library_scan.dart';
part 'library_views.dart';
part 'library_actions.dart';

class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key, required this.settings});

  final SettingsStore settings;

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  void _refresh([VoidCallback? fn]) => setState(fn ?? () {});

  List<FolderEntry> _folders = [];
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
  /// Folder-mode outer entries. On Windows these are the
  /// configured roots aggregating all videos beneath them;
  /// elsewhere one entry per folder holding media.
  List<FolderEntry> get _displayFolders => Platform.isWindows
      ? aggregateFoldersByRoot(_folders, _scanRoots)
      : _folders;

  FolderEntry? get _openFolderEntry {
    final open = _openFolder;
    if (open == null) return null;
    for (final f in _displayFolders) {
      if (sameFolderPath(f.dir.path, open.path)) return f;
    }
    for (final f in _folders) {
      if (sameFolderPath(f.dir.path, open.path)) return f;
    }
    return null;
  }

  // Progressive batch loading (see scan.dart): render one
  // screenful first, grow as the user scrolls.
  final ScrollController _scroll = ScrollController();
  int _visibleLimit = libraryBatchSize;
  String _visibleKey = '';
  int _visibleTotal = 0;

  int _batched(int total, String key) {
    if (key != _visibleKey) {
      _visibleKey = key;
      _visibleLimit = libraryBatchSize;
    }
    _visibleTotal = total;
    return batchedCount(total, _visibleLimit);
  }

  void _growBatch() {
    if (!mounted || _visibleLimit >= _visibleTotal) return;
    setState(
        () => _visibleLimit = nextBatchCount(_visibleTotal, _visibleLimit));
  }

  /// Per-directory listing cache for incremental scans: a folder
  /// whose mtime is unchanged reuses its listing instead of
  /// re-walking and re-statting every file. Pull-refresh forces.
  final Map<String, DirScanCache> _scanCache = {};
  final Map<String, int> _sizes = {};
  final Map<String, DateTime> _modified = {};
  final Map<String, bool> _subtitleCache = {};
  final Map<String, List<String>> _subtitleDirCache = {};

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
    _scroll.addListener(() {
      if (!_scroll.hasClients) return;
      final pos = _scroll.position;
      if (pos.pixels > pos.maxScrollExtent - 800) _growBatch();
    });
    _scan();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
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
}
