part of 'library_page.dart';

extension _LibraryScan on _LibraryPageState {
  Future<void> _scan({bool force = false}) async {
    final scanWatch = Stopwatch()..start();
    final generation = ++_scanGeneration;
    _subtitleCache.clear();
    _subtitleDirCache.clear();
    if (mounted) {
      _refresh(() {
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
          if (mounted) _refresh(() => _folders = []);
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
      final entries = <FolderEntry>[];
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
                startupMs: startupWatch.elapsedMilliseconds,
                scanMs: scanWatch.elapsedMilliseconds,
                folders: entries.length,
                files: entries.fold<int>(0, (a, e) => a + e.videos.length)));
        _refresh(() {
          _folders = entries;
          // Stay in the open folder across rescans (e.g. after deleting
          // a file); only leave when it truly has no media left or is
          // gone, never swap in another folder's list.
          // Windows folder entries are roots aggregating subfolders,
          // so a root with no direct media is not itself in
          // [entries]; check the display entries too or a
          // pull-refresh inside that root would jump back out.
          final display = Platform.isWindows
              ? aggregateFoldersByRoot(entries, _scanRoots)
              : entries;
          bool folderAlive(Directory? dir) =>
              dir != null &&
              (entries.any((e) => sameFolderPath(e.dir.path, dir.path)) ||
                  display.any((e) => sameFolderPath(e.dir.path, dir.path)));
          if (_openFolder != null && !folderAlive(_openFolder)) {
            _openFolder = null;
          }
          if (_forwardFolder != null && !folderAlive(_forwardFolder)) {
            _forwardFolder = null;
          }
          // Tree: stay at the current level across rescans; only
          // step back to the top when nothing under it remains.
          if (_treePath != null &&
              !entries.any((e) => isUnderPath(e.dir.path, _treePath!))) {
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
        _refresh(() => _scanning = false);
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

  void _sortEntries(List<FolderEntry> entries) {
    for (final e in entries) {
      e.videos.sort(_compareVideos);
    }
  }

  void _applySort() {
    _sortEntries(_folders);
    if (mounted) _refresh(() {});
  }

  Future<void> _scanDir(Directory dir, int depth, List<FolderEntry> out,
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
        out.add(FolderEntry(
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
            mediaExtSet.contains(e.path.split('.').last.toLowerCase())) {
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
      _scanCache[dir.path] = DirScanCache(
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
      out.add(FolderEntry(dir, videos, bytes, sizes));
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
    _refresh(() {
      _folders = [
        for (final f in _folders)
          if (f.videos.any((v) => v.path == path))
            if (f.videos.length > 1)
              FolderEntry(
                f.dir,
                f.videos.where((v) => v.path != path).toList(),
                f.totalBytes - (f.sizes[path] ?? 0),
                Map.of(f.sizes)..remove(path),
              )
            else
              ...const <FolderEntry>[]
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

  Future<void> _folderActions(FolderEntry f) async {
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
}
