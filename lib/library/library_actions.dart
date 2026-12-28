part of 'library_page.dart';

extension _LibraryActions on _LibraryPageState {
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
            leading: const Icon(Icons.info_outline, size: 20),
            title: Text(tr('詳細資訊'), style: const TextStyle(fontSize: 14)),
            onTap: () => Navigator.pop(context, 'info'),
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
    if (!mounted) return;
    if (action == 'info') {
      await showMediaInfoSheet(
        context,
        load: () => probeMediaInfo(v.path, title: name),
      );
    } else if (action == 'delete') {
      await _confirmDeleteFile(v);
    }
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
