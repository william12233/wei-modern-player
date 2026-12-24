part of 'library_page.dart';

extension _LibraryViews on _LibraryPageState {
  Widget _folderList() {
    if (_folders.isEmpty) {
      return ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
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
                                      onPressed: _scan,
                                      child: Text(tr('重新掃描'))),
                                ],
                              ),
                            )
                          : Text(tr('尚未找到影片'))),
            ),
          ]);
    }
    final display = _displayFolders;
    final shownAll = _query.isEmpty
        ? display
        : display
            .where((f) =>
                _matches(f.name) || f.videos.any((v) => _matches(v.path)))
            .toList();
    if (shownAll.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.6,
            child: Center(child: Text(tr('找不到符合的影片'))),
          ),
        ],
      );
    }
    final shown = shownAll
        .take(_batched(shownAll.length, 'folders:$_query:$_layout'))
        .toList();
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
        physics: const AlwaysScrollableScrollPhysics(),
        controller: _scroll,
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
            onTap: () => _refresh(() => _openFolder = f.dir),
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
      physics: const AlwaysScrollableScrollPhysics(),
      controller: _scroll,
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
          onTap: () => _refresh(() => _openFolder = f.dir),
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
      return ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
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
        if (isUnderPath(f.dir.path, path)) {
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
        onTap: () => _refresh(() {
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
    final treeTotal = children.length + own.length;
    final treeShown = _batched(treeTotal, 'tree:$_treePath:$_layout');
    if (_layout == 'grid') {
      final items = treeShown;
      return GridView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        controller: _scroll,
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
                onTap: () => _refresh(() {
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
      physics: const AlwaysScrollableScrollPhysics(),
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      itemCount: treeShown,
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
      return ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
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
    final shownVideos = videos
        .take(_batched(
            videos.length, 'videos:${_openFolder?.path}:$_query:$_layout'))
        .toList();
    if (_layout == 'grid') {
      return GridView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        controller: _scroll,
        padding: const EdgeInsets.all(12),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 190,
          childAspectRatio: 0.94,
          crossAxisSpacing: 8,
          mainAxisSpacing: 8,
        ),
        itemCount: shownVideos.length,
        itemBuilder: (_, i) => _videoGridCard(shownVideos[i], queue),
      );
    }
    return ListView.separated(
      physics: const AlwaysScrollableScrollPhysics(),
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      itemCount: shownVideos.length,
      separatorBuilder: (_, __) => const SizedBox(height: libraryRowGap),
      itemBuilder: (_, i) => _videoListCard(shownVideos[i], queue),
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

  /// Same discovery the player auto-loads with (same name, any
  /// language suffix, every supported format), so the chip never
  /// promises a subtitle playback would not find — or hides one
  /// it would. Folder listings are cached per scan.
  bool _hasSidecarSubtitle(String path) {
    return _subtitleCache.putIfAbsent(path, () {
      final sep = path.lastIndexOf(RegExp(r'[/\\]'));
      if (sep < 0) return false;
      final dirPath = path.substring(0, sep == 0 ? 1 : sep);
      final names = _subtitleDirCache.putIfAbsent(dirPath, () {
        try {
          return Directory(dirPath)
              .listSync(followLinks: false)
              .whereType<File>()
              .map((f) => f.path)
              .toList();
        } catch (_) {
          // Unreadable folder (permission/SAF): no subtitle chip.
          // Cached per folder; logging would flood on libraries
          // with many inaccessible directories.
          return const [];
        }
      });
      return sidecarSubtitlePaths(path, names).isNotEmpty;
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
}
