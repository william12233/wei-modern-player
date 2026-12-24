import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'duplicate_check.dart';
import '../file_delete.dart';
import '../app/navigation.dart' show contentCap;
import '../library/meta_probe.dart' show MetaProbe;
import '../library/video_thumb.dart' show VideoThumb;
import '../open_request.dart';
import '../player/player_page.dart';
import '../settings_store.dart';
import '../l10n.dart';

part 'duplicate_page_verify.dart';
part 'duplicate_page_rows.dart';

/// One current file that duplicates a record from an earlier scan.
class HistoryDuplicate {
  const HistoryDuplicate({
    required this.current,
    required this.history,
    required this.match,
    required this.historyExists,
  });

  final VideoFingerprint current;
  final VideoFingerprint history;
  final DuplicateMatch match;
  final bool historyExists;
}

/// Pick a folder, then open the duplicate check for it.
Future<void> pickFolderAndCheckDuplicates(
  BuildContext context,
  SettingsStore settings, {
  VoidCallback? onDeleted,
}) async {
  final folderUri = await FilePicker.pickDirectory(
    dialogTitle: tr('選擇要檢查重複的資料夾'),
  );
  if (folderUri == null || !context.mounted) return;
  final folder = folderUri.toFilePath();
  await Navigator.of(context).push(MaterialPageRoute(
    builder: (_) => DuplicateCheckPage(
      settings: settings,
      folderPath: folder,
      onDeleted: onDeleted,
    ),
  ));
}

/// Windows duplicate check for one folder: fingerprints every video
/// in it, groups duplicates (including a longer cut containing a
/// shorter one), and warns about duplicates of videos scanned in
/// earlier sessions. Nothing is deleted without an explicit
/// selection and confirmation.
class DuplicateCheckPage extends StatefulWidget {
  const DuplicateCheckPage({
    super.key,
    required this.settings,
    required this.folderPath,
    this.onDeleted,
    this.debugGroups,
    this.debugHistoryMatches,
    this.debugFailures,
  });

  final SettingsStore settings;
  final String folderPath;
  final VoidCallback? onDeleted;

  /// Test seams for the UI self-check: precomputed results, no scan.
  final List<DuplicateGroup>? debugGroups;
  final List<HistoryDuplicate>? debugHistoryMatches;
  final List<({String name, String error})>? debugFailures;

  @override
  State<DuplicateCheckPage> createState() => _DuplicateCheckPageState();
}

class _DuplicateCheckPageState extends State<DuplicateCheckPage> {
  FingerprintHistory _history = FingerprintHistory();
  List<VideoFingerprint> _records = [];
  List<DuplicateGroup> _groups = [];
  List<DuplicateMatch> _verifiedMatches = [];
  List<HistoryDuplicate> _historyMatches = [];
  List<({String name, String error})> _failures = [];
  final Set<String> _selected = {};
  final Set<String> _deletedThisSession = {};

  bool _scanning = false;
  bool _cancelRequested = false;
  bool _includeSubfolders = false;
  bool _scanCompleted = false;
  int _done = 0;
  int _total = 0;
  int _fromCache = 0;
  String _currentName = '';
  String? _notice;
  int _generation = 0;

  bool get _debug => widget.debugGroups != null;

  @override
  void initState() {
    super.initState();
    if (_debug) {
      _groups = widget.debugGroups!;
      _historyMatches = widget.debugHistoryMatches ?? [];
      _failures = widget.debugFailures ?? [];
      _records = [for (final g in _groups) ...g.records];
      _history = FingerprintHistory(records: [
        ..._records,
        for (final h in _historyMatches) h.history,
      ]);
      _total = _records.length + _failures.length;
      _done = _total;
      _scanCompleted = true;
      _selected.addAll([
        for (final g in _groups) ...g.suggestedDeletePaths,
      ]);
    } else {
      _scan();
    }
  }

  @override
  void dispose() {
    _cancelRequested = true;
    _generation++;
    super.dispose();
  }

  Future<void> _scan() async {
    final generation = ++_generation;
    setState(() {
      _scanning = true;
      _cancelRequested = false;
      _scanCompleted = false;
      _done = 0;
      _total = 0;
      _fromCache = 0;
      _currentName = '';
      _records = [];
      _groups = [];
      _verifiedMatches = [];
      _historyMatches = [];
      _failures = [];
      _selected.clear();
    });
    MetaProbe.setSuspended(true);
    try {
      final loaded = await FingerprintHistory.load();
      _history = loaded.history;
      _notice = loaded.error;
      // Snapshot before this scan updates anything: history warnings
      // compare against what earlier scans saw.
      final snapshot = [..._history.records];
      final snapshotByPath = {for (final r in snapshot) r.path: r};

      final files = <File>[];
      try {
        await for (final entity in Directory(widget.folderPath)
            .list(recursive: _includeSubfolders, followLinks: false)) {
          if (entity is! File) continue;
          final name = entity.path.split(RegExp(r'[/\\]')).last;
          if (name.startsWith('.')) continue;
          if (!isVideoExtension(extensionOf(entity.path))) continue;
          files.add(entity);
        }
      } catch (e) {
        if (mounted && generation == _generation) {
          setState(() => _notice = trf('讀不到這個資料夾：{0}', [e]));
        }
        return;
      }
      files.sort((a, b) => a.path.compareTo(b.path));
      if (mounted && generation == _generation) {
        setState(() => _total = files.length);
      }

      final records = <VideoFingerprint>[];
      final failures = <({String name, String error})>[];
      var nextIndex = 0;
      final scanner = FingerprintScanner();

      Future<void> worker() async {
        while (true) {
          if (_cancelRequested || generation != _generation) return;
          final index = nextIndex++;
          if (index >= files.length) return;
          final file = files[index];
          final name = file.path.split(RegExp(r'[/\\]')).last;
          if (mounted && generation == _generation) {
            setState(() => _currentName = name);
          }
          VideoFingerprint? record;
          String? error;
          try {
            final stat = await file.stat();
            final cached = snapshotByPath[file.path];
            if (cached != null &&
                cached.size == stat.size &&
                cached.mtimeMs == stat.modified.millisecondsSinceEpoch &&
                cached.reusable) {
              record = cached.copyWith(
                  lastSeenMs: DateTime.now().millisecondsSinceEpoch);
              _fromCache++;
            } else {
              final outcome = await scanner.scanFile(
                file.path,
                isCancelled: () =>
                    _cancelRequested || generation != _generation,
              );
              record = outcome.record;
              error = outcome.error;
              if (record != null && cached != null) {
                record =
                    record.copyWith(firstSeenMs: cached.effectiveFirstSeenMs);
              }
            }
          } catch (e) {
            error = trf('讀取失敗：{0}', [e]);
          }
          if (error == 'cancelled') return;
          if (record != null) {
            records.add(record);
            _history.upsert(record);
          }
          if (error != null) {
            failures.add((name: name, error: error));
          }
          if (mounted && generation == _generation) {
            setState(() => _done++);
          }
        }
      }

      // Two decoder workers: enough to keep a desktop busy without
      // turning the scan into a resource fight with playback.
      await Future.wait([worker(), worker()]);
      if (generation != _generation) return;

      final cancelled = _cancelRequested;
      _records = records;
      _failures = failures;
      _historyMatches = _findHistoryMatches(
        records,
        snapshot,
        scannedPaths: files.map((f) => f.path).toSet(),
      );
      if (!cancelled) {
        // Grid matching can miss a real long-contains-short pair
        // when the two sample grids are offset; verify candidate
        // pairs with exactly-aligned frame extraction.
        _verifiedMatches = await _verifyCurrentCandidates(records, generation);
        _historyMatches =
            await _verifyHistoryCandidates(_historyMatches, generation);
        if (generation != _generation) return;
      }
      _groups = groupDuplicates(records,
          ignoredPairs: _history.ignoredPairs, extraMatches: _verifiedMatches);
      _selected
        ..clear()
        ..addAll([for (final g in _groups) ...g.suggestedDeletePaths]);
      _scanCompleted = !cancelled;
      if (cancelled) {
        _notice = tr('已取消，以下是取消前檢查完的結果；') + tr('已完成的指紋都已記錄，下次會直接沿用');
      }
      try {
        await _history.save(protectPaths: records.map((r) => r.path).toSet());
      } catch (e) {
        _notice = trf('指紋紀錄存檔失敗：{0}', [e]);
      }
    } finally {
      MetaProbe.setSuspended(false);
      if (mounted && generation == _generation) {
        setState(() => _scanning = false);
      }
    }
  }

  void _recomputeGroups() {
    _groups = groupDuplicates(_records,
        ignoredPairs: _history.ignoredPairs, extraMatches: _verifiedMatches);
    _selected.removeWhere((path) => !_records.any((r) => r.path == path));
  }

  Future<void> _deleteSelected() async {
    final targets = _records.where((r) => _selected.contains(r.path)).toList();
    if (targets.isEmpty) return;
    final totalBytes = targets.fold<int>(0, (sum, r) => sum + r.size);
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(trf('刪除 {0} 支影片', [targets.length])),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final r in targets.take(12))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text('・${r.name}',
                        style: const TextStyle(fontSize: 12.5)),
                  ),
                if (targets.length > 12)
                  Text(trf('…還有 {0} 支', [targets.length - 12]),
                      style: const TextStyle(fontSize: 12.5)),
                const SizedBox(height: 10),
                Text(
                  trf('共 {0}，刪除後不可復原。', [_sizeLabel(totalBytes)]) +
                      tr('指紋紀錄會保留，之後又出現相同影片時會提醒你。'),
                  style: const TextStyle(fontSize: 12.5),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(tr('取消'))),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(tr('刪除')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    var deleted = 0;
    final failed = <String>[];
    for (final target in targets) {
      final result = await deleteMediaFile(target.path);
      if (result.deleted) {
        deleted++;
        _deletedThisSession.add(target.path);
        _records.removeWhere((r) => r.path == target.path);
        _selected.remove(target.path);
        widget.settings.removeRecent(target.path);
        // The fingerprint record stays: if this content comes back,
        // the next scan should say it was seen (and deleted) before.
      } else if (result.reason != 'cancelled') {
        failed.add('${target.name}：${result.reason ?? tr('刪除失敗')}');
      }
    }
    if (!mounted) return;
    setState(() {
      _recomputeGroups();
      _historyMatches
          .removeWhere((h) => !_records.any((r) => r.path == h.current.path));
    });
    if (deleted > 0) widget.onDeleted?.call();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(failed.isEmpty
          ? trf('已刪除 {0} 支影片', [deleted])
          : trf(
              '已刪除 {0} 支，{1} 支失敗：{2}', [deleted, failed.length, failed.first])),
    ));
  }

  Future<void> _ignoreGroup(DuplicateGroup group) async {
    for (final match in group.matches) {
      _history.ignoredPairs.add(duplicatePairKey(match.shorter, match.longer));
    }
    setState(() {
      _selected.removeAll(group.records.map((r) => r.path));
      _recomputeGroups();
    });
    if (!_debug) await _history.save();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(tr('已忽略這組，之後不再提醒'))));
  }

  Future<void> _ignoreHistory(HistoryDuplicate item) async {
    _history.ignoredPairs.add(duplicatePairKey(item.current, item.history));
    setState(() => _historyMatches.remove(item));
    if (!_debug) await _history.save();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(tr('已忽略這組，之後不再提醒'))));
  }

  Future<void> _clearHistory() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tr('清除指紋紀錄')),
        content: Text(tr('之後掃描過的影片不會再被記住，') + tr('新出現的相同影片也不會提醒。影片檔案本身不受影響。')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(tr('取消'))),
          FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(tr('清除'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    _history.records.clear();
    _history.ignoredPairs.clear();
    if (!_debug) await _history.save();
    if (!mounted) return;
    setState(() => _historyMatches = []);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(tr('指紋紀錄已清除'))));
  }

  /// setState for the extension parts (duplicate_page_verify.dart,
  /// duplicate_page_rows.dart), which cannot call the protected
  /// State.setState directly.
  void _update(VoidCallback fn) => setState(fn);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final folderName = widget.folderPath.split(RegExp(r'[/\\]')).last;
    final selectedBytes = _records
        .where((r) => _selected.contains(r.path))
        .fold<int>(0, (sum, r) => sum + r.size);
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('檢查重複影片')),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh, size: 20),
            onPressed: _scanning || _debug ? null : _scan,
          ),
        ],
      ),
      body: contentCap(ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(folderName,
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(widget.folderPath,
                      style: TextStyle(
                          fontSize: 11.5, color: scheme.onSurfaceVariant)),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child:
                            Text(tr('包含子資料夾'), style: TextStyle(fontSize: 13)),
                      ),
                      Switch(
                        value: _includeSubfolders,
                        onChanged: _scanning || _debug
                            ? null
                            : (v) {
                                setState(() => _includeSubfolders = v);
                                _scan();
                              },
                      ),
                    ],
                  ),
                  Text(
                    tr('用影片畫面指紋比對：重新壓縮、不同解析度也認得出來；') +
                        tr('長版包含短版時會標出短版檔名。') +
                        tr('掃描過的影片會記住指紋（每支約 1–5 KB），') +
                        tr('之後又出現相同影片會提醒。'),
                    style: TextStyle(
                        fontSize: 11.5,
                        height: 1.45,
                        color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
          if (_scanning) ...[
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LinearProgressIndicator(
                      value: _total > 0 ? _done / _total : null,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      _total > 0
                          ? trf('已檢查 {0} / {1} 支', [_done, _total]) +
                              '${_fromCache > 0 ? trf('（{0} 支沿用指紋紀錄）', [
                                      _fromCache
                                    ]) : ''}'
                          : tr('正在列出影片…'),
                      style: const TextStyle(fontSize: 13),
                    ),
                    if (_currentName.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(_currentName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 11.5, color: scheme.onSurfaceVariant)),
                    ],
                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: _cancelRequested
                            ? null
                            : () => setState(() => _cancelRequested = true),
                        child: Text(_cancelRequested ? tr('取消中…') : tr('取消')),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (_notice != null) ...[
            const SizedBox(height: 12),
            Text(_notice!,
                style: TextStyle(fontSize: 12.5, color: scheme.error)),
          ],
          if (!_scanning && _scanCompleted) ...[
            const SizedBox(height: 12),
            Text(
              trf('檢查 {0} 支 · 重複 {1} 組 · ', [_total, _groups.length]) +
                  trf('曾掃描重複 {0} 支 · ', [_historyMatches.length]) +
                  trf('無法完整檢查 {0} 支\n', [_failures.length]) +
                  trf('指紋紀錄 {0} 支，', [_history.records.length]) +
                  trf('約 {0}', [_sizeLabel(_history.encodedBytes)]),
              style: TextStyle(
                  fontSize: 12.5, height: 1.5, color: scheme.onSurfaceVariant),
            ),
          ],
          if (_groups.isNotEmpty) _sectionTitle(tr('同一資料夾重複')),
          for (final group in _groups)
            Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final match in group.matches)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 5),
                        child: Text(_matchLine(match),
                            style:
                                const TextStyle(fontSize: 12.5, height: 1.45)),
                      ),
                    for (final record in group.records)
                      _fileRow(record, group: group),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: () => _ignoreGroup(group),
                        child: Text(tr('不是重複，忽略這組')),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (_historyMatches.isNotEmpty) _sectionTitle(tr('曾經掃描過')),
          for (final item in _historyMatches)
            Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.historyExists
                          ? tr('這支與之前掃描過的影片重複，舊檔還在：')
                          : tr('這支之前掃描過，舊檔已不在原位置：'),
                      style: const TextStyle(
                          fontSize: 12.5, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 4),
                    Text(_matchLine(item.match),
                        style: const TextStyle(fontSize: 12.5, height: 1.45)),
                    _fileRow(item.current),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 4, 8, 2),
                      child: Text(
                        trf('舊紀錄：{0} · ', [item.history.name]) +
                            '${_durationLabel(item.history.durationSec)} · '
                                '${_sizeLabel(item.history.size)}\n'
                                '${item.history.path}\n' +
                            trf('上次掃描 {0}',
                                [_dateLabel(item.history.lastSeenMs)]),
                        style: TextStyle(
                            fontSize: 11.5,
                            height: 1.45,
                            color: scheme.onSurfaceVariant),
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: () => _ignoreHistory(item),
                        child: Text(tr('不再提醒這組')),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (!_scanning &&
              _scanCompleted &&
              _groups.isEmpty &&
              _historyMatches.isEmpty)
            Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
              child: Center(child: Text(tr('沒有發現重複影片'))),
            ),
          if (_failures.isNotEmpty) ...[
            _sectionTitle(tr('無法完整檢查')),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('以下影片指紋不完整，不會被當成「確定不重複」；') + tr('下次檢查會再試。'),
                      style: TextStyle(
                          fontSize: 11.5, color: scheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: 8),
                    for (final failure in _failures)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 5),
                        child: Text(
                            trf('{0}（{1}）', [failure.name, failure.error]),
                            style: const TextStyle(fontSize: 12.5)),
                      ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 18),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: _scanning ? null : _clearHistory,
              child: Text(tr('清除指紋紀錄')),
            ),
          ),
          const SizedBox(height: 24),
        ],
      )),
      bottomNavigationBar: _selected.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        trf('已選 {0} 支 · ', [_selected.length]) +
                            '${_sizeLabel(selectedBytes)}',
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                    FilledButton(
                      style:
                          FilledButton.styleFrom(backgroundColor: scheme.error),
                      onPressed: _deleteSelected,
                      child: Text(tr('刪除選取')),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
