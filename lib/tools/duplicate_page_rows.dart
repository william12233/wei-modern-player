part of 'duplicate_page.dart';

extension _DuplicateRows on _DuplicateCheckPageState {
  Future<void> _play(VideoFingerprint record) async {
    MetaProbe.setSuspended(true);
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PlayerPage(
        settings: widget.settings,
        path: record.path,
        title: record.name,
      ),
    ));
    MetaProbe.setSuspended(false);
  }

  String _sizeLabel(int bytes) {
    if (bytes >= 1 << 30) {
      return '${(bytes / (1 << 30)).toStringAsFixed(2)} GB';
    }
    if (bytes >= 1 << 20) {
      return '${(bytes / (1 << 20)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '$bytes B';
  }

  String _durationLabel(double seconds) {
    final total = seconds.round();
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = (total % 60).toString().padLeft(2, '0');
    return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$s' : '$m:$s';
  }

  String _dateLabel(int ms) {
    if (ms <= 0) return tr('未知日期');
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')}';
  }

  String _matchLine(DuplicateMatch match) {
    final short = match.shorter;
    final long = match.longer;
    final evidence = trf('匹配 {0}/{1} 個取樣畫面，', [match.matched, match.usable]) +
        trf('覆蓋短版 {0}%', [(match.coverage * 100).round()]);
    return switch (match.kind) {
      DuplicateKind.exactFile =>
        trf('「{0}」與「{1}」檔案內容完全相同', [short.name, long.name]),
      DuplicateKind.sameContent =>
        trf('同內容重複（長度 {0} / ', [_durationLabel(short.durationSec)]) +
            '${_durationLabel(long.durationSec)}），$evidence',
      DuplicateKind.contained =>
        trf('短版「{0}」（{1}）', [short.name, _durationLabel(short.durationSec)]) +
            trf('被長版「{0}」（{1}）包含；',
                [long.name, _durationLabel(long.durationSec)]) +
            trf('短版從長版 {0} 開始，',
                [_durationLabel(match.offsetSec.clamp(0, long.durationSec))]) +
            trf('長版多出 {0}。{1}', [
              _durationLabel(long.durationSec - short.durationSec),
              evidence
            ]),
      DuplicateKind.speedVariant => trf('同內容，速度不同：短版「{0}」', [short.name]) +
          trf('（{0}）與長版「{1}」', [_durationLabel(short.durationSec), long.name]) +
          '（${_durationLabel(long.durationSec)}）。$evidence',
      DuplicateKind.suspected =>
        trf('疑似重複：短版「{0}」與「{1}」，{2}。', [short.name, long.name, evidence]) +
            tr('證據未達確認門檻，刪除前請先播放確認'),
    };
  }

  Widget _badge(String text, {bool strong = false}) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color:
            strong ? scheme.primaryContainer : scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: scheme.outlineVariant, width: 0.6),
      ),
      child: Text(text,
          style: TextStyle(
              fontSize: 10.5,
              fontWeight: strong ? FontWeight.w700 : FontWeight.w500,
              color: strong
                  ? scheme.onPrimaryContainer
                  : scheme.onSurfaceVariant)),
    );
  }

  Widget _fileRow(VideoFingerprint record, {DuplicateGroup? group}) {
    final scheme = Theme.of(context).colorScheme;
    final badges = <Widget>[];
    if (group != null) {
      if (record.path == group.keepPath) {
        badges.add(_badge(tr('建議保留'), strong: true));
      }
      if (group.suggestedDeletePaths.contains(record.path)) {
        badges.add(_badge(tr('建議刪除')));
      }
      final isShorter = group.matches.any((m) => m.shorter.path == record.path);
      final isLonger = group.matches.any((m) => m.longer.path == record.path);
      if (isShorter && !isLonger) badges.add(_badge(tr('短版')));
      if (isLonger && !isShorter) badges.add(_badge(tr('長版')));
    }
    final parent =
        record.path.split(RegExp(r'[/\\]')).reversed.skip(1).firstOrNull;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => _play(record),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Checkbox(
              value: _selected.contains(record.path),
              onChanged: (v) => _update(() {
                if (v == true) {
                  _selected.add(record.path);
                } else {
                  _selected.remove(record.path);
                }
              }),
            ),
            SizedBox(
              width: 92,
              height: 52,
              child: VideoThumb(path: record.path),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(record.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          height: 1.3)),
                  const SizedBox(height: 3),
                  Text(
                    '${_durationLabel(record.durationSec)} · '
                    '${_sizeLabel(record.size)}'
                    '${record.height > 0 ? ' · ${record.width}×${record.height}' : ''}'
                    '${parent != null ? ' · $parent' : ''}',
                    style: TextStyle(
                        fontSize: 11.5, color: scheme.onSurfaceVariant),
                  ),
                  if (badges.isNotEmpty) ...[
                    const SizedBox(height: 5),
                    Wrap(spacing: 5, runSpacing: 5, children: badges),
                  ],
                ],
              ),
            ),
            if (Platform.isWindows)
              IconButton(
                icon: const Icon(Icons.folder_open_outlined, size: 18),
                onPressed: () =>
                    Process.start('explorer.exe', ['/select,${record.path}']),
              ),
          ],
        ),
      ),
    );
  }

  Widget _sectionTitle(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(2, 16, 2, 8),
        child: Text(text,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
      );
}
