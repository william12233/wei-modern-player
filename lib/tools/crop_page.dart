import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'crop_export.dart';
import 'duplicate_check.dart' show FingerprintScanner;
import '../app/navigation.dart' show contentCap;
import '../library/meta_probe.dart' show MetaProbe;
import '../open_request.dart';
import '../settings_store.dart';
import '../crash_log.dart';
import '../l10n.dart';

/// One video in the crop list.
class CropItem {
  CropItem({
    required this.path,
    required this.name,
    required this.size,
    this.durationSec = 0,
    this.width = 0,
    this.height = 0,
    CropDecision? decision,
    this.previewJpeg,
    this.status = '',
    this.exportError,
    this.encoder,
  }) : decision = decision ?? CropDecision();

  final String path;
  final String name;
  final int size;
  double durationSec;
  int width;
  int height;
  CropDecision decision;
  Uint8List? previewJpeg;

  /// '', 'exporting', 'exported', 'failed'
  String status;
  String? exportError;
  String? encoder;
}

/// Pick a folder, then open black-bar crop for it.
Future<void> pickFolderAndCropBars(
  BuildContext context,
  SettingsStore settings,
) async {
  final folderUri = await FilePicker.pickDirectory(
    dialogTitle: tr('選擇要去黑邊的資料夾'),
  );
  if (folderUri == null || !context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute(
    builder: (_) => CropBarsPage(
      settings: settings,
      folderPath: folderUri.toFilePath(),
    ),
  ));
}

/// Windows black-bar crop to portrait, following VideoKeeper:
/// batch-detect left/right black bars from 13 sampled frames, only
/// high-consistency videos pre-selected, preview with manual
/// boundary adjustment, export re-encoded H.264 MP4 into a
/// 「裁切結果」 subfolder. Originals are never modified.
class CropBarsPage extends StatefulWidget {
  const CropBarsPage({
    super.key,
    required this.settings,
    required this.folderPath,
    this.debugItems,
  });

  final SettingsStore settings;
  final String folderPath;

  /// Test seam for the UI self-check: precomputed items, no scan.
  final List<CropItem>? debugItems;

  @override
  State<CropBarsPage> createState() => _CropBarsPageState();
}

class _CropBarsPageState extends State<CropBarsPage> {
  List<CropItem> _items = [];
  bool _scanning = false;
  bool _includeSubfolders = false;
  bool _cancelRequested = false;
  int _done = 0;
  int _total = 0;
  String _currentName = '';
  String? _notice;
  int _generation = 0;

  bool _exporting = false;
  bool _exportCancel = false;
  int _exportIndex = 0;
  int _exportTotal = 0;
  double _exportProgress = 0;
  String _exportName = '';
  String _exportEncoder = '';

  bool get _debug => widget.debugItems != null;

  @override
  void initState() {
    super.initState();
    if (_debug) {
      _items = widget.debugItems!;
      _total = _items.length;
      _done = _total;
    } else {
      _scan();
    }
  }

  @override
  void dispose() {
    _cancelRequested = true;
    _exportCancel = true;
    _generation++;
    super.dispose();
  }

  Future<void> _scan() async {
    final generation = ++_generation;
    setState(() {
      _scanning = true;
      _cancelRequested = false;
      _done = 0;
      _total = 0;
      _currentName = '';
      _items = [];
      _notice = null;
    });
    MetaProbe.setSuspended(true);
    try {
      final files = <File>[];
      try {
        await for (final entity in Directory(widget.folderPath)
            .list(recursive: _includeSubfolders, followLinks: false)) {
          if (entity is! File) continue;
          final parts = entity.path.split(RegExp(r'[/\\]'));
          final name = parts.last;
          if (name.startsWith('.')) continue;
          // Never re-scan our own output folder.
          if (parts.contains(tr('裁切結果'))) continue;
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

      final items = <CropItem>[];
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
          var size = 0;
          try {
            size = await file.length();
          } catch (e, st) {
            CrashLog.recordCaught('crop_page.dart:179', e, st);
          }
          final item = CropItem(path: file.path, name: name, size: size);
          try {
            final extracted = await scanner.extractFramesAtFractions(
              file.path,
              [for (var i = 0; i < 13; i++) 0.08 + 0.84 * i / 12],
              isCancelled: () => _cancelRequested || generation != _generation,
            );
            if (extracted == null) {
              item.decision =
                  CropDecision(kind: CropKind.review, note: tr('讀不到影片，請手動確認'));
            } else {
              item.durationSec = extracted.duration;
              item.width = extracted.width;
              item.height = extracted.height;
              final positions = <({double left, double right})>[];
              for (final frame in extracted.frames) {
                if (frame == null) continue;
                final measured = detectBordersFromRgba(
                    frame.width, frame.height, frame.rgba);
                if (measured != null) positions.add(measured);
              }
              item.decision = decideCrop(
                positions,
                durationSec: extracted.duration,
                width: extracted.width,
                height: extracted.height,
              );
              // Middle frame as the preview image.
              for (var i = 6; i < extracted.frames.length; i++) {
                if (extracted.frames[i] != null) {
                  item.previewJpeg = extracted.frames[i]!.jpeg;
                  break;
                }
              }
              item.previewJpeg ??= extracted.frames
                  .whereType<
                      ({
                        Uint8List jpeg,
                        int width,
                        int height,
                        Uint8List rgba
                      })>()
                  .firstOrNull
                  ?.jpeg;
            }
          } catch (e) {
            item.decision =
                CropDecision(kind: CropKind.review, note: trf('偵測失敗：{0}', [e]));
          }
          items.add(item);
          if (mounted && generation == _generation) {
            setState(() {
              _done++;
              _items = [...items]..sort((a, b) => a.path.compareTo(b.path));
            });
          }
        }
      }

      await Future.wait([worker(), worker()]);
      if (generation != _generation) return;
      if (_cancelRequested) {
        _notice = tr('已取消，以下是取消前偵測完的結果');
      }
    } finally {
      MetaProbe.setSuspended(false);
      if (mounted && generation == _generation) {
        setState(() => _scanning = false);
      }
    }
  }

  List<CropItem> get _selected =>
      _items.where((i) => i.decision.selected && i.decision.cropped).toList();

  Future<void> _exportSelected() async {
    final targets = _selected;
    if (targets.isEmpty || _exporting) return;
    final outDir = Directory(trf('{0}/裁切結果', [widget.folderPath]));
    try {
      await outDir.create(recursive: true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(trf('無法建立裁切結果資料夾：{0}', [e]))));
      }
      return;
    }
    setState(() {
      _exporting = true;
      _exportCancel = false;
      _exportIndex = 0;
      _exportTotal = targets.length;
      _exportProgress = 0;
    });
    MetaProbe.setSuspended(true);
    var done = 0;
    var failed = 0;
    try {
      for (var i = 0; i < targets.length; i++) {
        if (_exportCancel) break;
        final item = targets[i];
        final base = item.name.contains('.')
            ? item.name.substring(0, item.name.lastIndexOf('.'))
            : item.name;
        var output = trf('{0}/{1}_直立.mp4', [outDir.path, base]);
        var suffix = 2;
        while (await File(output).exists()) {
          output = trf('{0}/{1}_直立_{2}.mp4', [outDir.path, base, suffix]);
          suffix++;
        }
        setState(() {
          _exportIndex = i;
          _exportName = item.name;
          _exportProgress = 0;
          _exportEncoder = '';
          item.status = 'exporting';
          item.exportError = null;
        });
        final outcome = await exportCroppedVideo(
          input: item.path,
          output: output,
          decision: item.decision,
          width: item.width,
          height: item.height,
          durationSec: item.durationSec,
          isCancelled: () => _exportCancel,
          onProgress: (progress, encoder) {
            if (mounted) {
              setState(() {
                _exportProgress = progress;
                _exportEncoder = encoder;
              });
            }
          },
        );
        if (!mounted) return;
        setState(() {
          if (outcome.ok) {
            item.status = 'exported';
            item.encoder = outcome.encoder;
            item.decision = item.decision.copyWith(selected: false);
            done++;
          } else if (outcome.error == 'cancelled') {
            item.status = '';
          } else {
            item.status = 'failed';
            item.exportError = outcome.error;
            failed++;
          }
        });
        if (outcome.error == 'cancelled') break;
      }
    } finally {
      MetaProbe.setSuspended(false);
      if (mounted) {
        setState(() => _exporting = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(_exportCancel
              ? trf('已取消輸出，完成 {0} 支', [done])
              : trf('輸出完成 {0} 支{1}，', [
                    done,
                    failed > 0 ? trf('，失敗 {0} 支', [failed]) : ''
                  ]) +
                  tr('放在「裁切結果」資料夾')),
        ));
      }
    }
  }

  Future<void> _preview(CropItem item) async {
    var left = item.decision.left;
    var right = item.decision.right;
    if (!item.decision.cropped) {
      left = 0.3;
      right = 0.3;
    }
    final scheme = Theme.of(context).colorScheme;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final crop =
              cropPixels(CropDecision(left: left, right: right), item.width);
          return AlertDialog(
            title: Text(item.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14)),
            content: SizedBox(
              width: 560,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (item.previewJpeg != null)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: AspectRatio(
                        aspectRatio: item.width > 0 && item.height > 0
                            ? item.width / item.height
                            : 16 / 9,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Image.memory(item.previewJpeg!, fit: BoxFit.cover),
                            FractionallySizedBox(
                              alignment: Alignment.centerLeft,
                              widthFactor: left.clamp(0, 1),
                              child: Container(
                                  color: Colors.black.withValues(alpha: 0.72)),
                            ),
                            FractionallySizedBox(
                              alignment: Alignment.centerRight,
                              widthFactor: right.clamp(0, 1),
                              child: Container(
                                  color: Colors.black.withValues(alpha: 0.72)),
                            ),
                            FractionallySizedBox(
                              alignment: Alignment.center,
                              widthFactor: (1 - left - right).clamp(0.05, 1),
                              child: Container(
                                decoration: BoxDecoration(
                                  border: Border.all(
                                      color: scheme.primary, width: 2),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  const SizedBox(height: 12),
                  Text(trf('左黑邊 {0}%', [(left * 100).toStringAsFixed(1)]),
                      style: const TextStyle(fontSize: 12.5)),
                  Slider(
                    value: left.clamp(0, 0.45),
                    min: 0,
                    max: 0.45,
                    onChanged: (v) => setDialogState(() => left = v),
                  ),
                  Text(trf('右黑邊 {0}%', [(right * 100).toStringAsFixed(1)]),
                      style: const TextStyle(fontSize: 12.5)),
                  Slider(
                    value: right.clamp(0, 0.45),
                    min: 0,
                    max: 0.45,
                    onChanged: (v) => setDialogState(() => right = v),
                  ),
                  Text(
                    trf('裁切後 {0}×{1}', [crop.w, item.height]) +
                        '${item.height > 0 && crop.w < item.height ? tr('（直立）') : ''}' +
                        tr('，重新編碼 H.264 MP4，原檔不動'),
                    style:
                        TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: Text(tr('取消'))),
              FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  child: Text(tr('用這個範圍'))),
            ],
          );
        },
      ),
    );
    if (ok == true && mounted) {
      setState(() {
        item.decision = item.decision.copyWith(
          left: left,
          right: right,
          kind: CropKind.review,
          note: tr('已手動調整裁切範圍'),
          selected: true,
        );
        item.status = '';
        item.exportError = null;
      });
    }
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

  Widget _itemRow(CropItem item) {
    final scheme = Theme.of(context).colorScheme;
    final decision = item.decision;
    final selectable = decision.cropped && item.status != 'exported';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Checkbox(
            value: decision.selected && selectable,
            onChanged: selectable && !_exporting
                ? (v) => setState(() =>
                    item.decision = decision.copyWith(selected: v ?? false))
                : null,
            visualDensity: VisualDensity.compact,
          ),
          const SizedBox(width: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              width: 92,
              height: 52,
              child: item.previewJpeg != null
                  ? Image.memory(item.previewJpeg!, fit: BoxFit.cover)
                  : Container(color: scheme.surfaceContainerHighest),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w500)),
                const SizedBox(height: 2),
                Text(
                  [
                    if (item.durationSec > 0) _durationLabel(item.durationSec),
                    _sizeLabel(item.size),
                    if (item.width > 0) '${item.width}×${item.height}',
                    if (decision.cropped)
                      trf('左 {0}% / ', [(decision.left * 100).round()]) +
                          trf('右 {0}%', [(decision.right * 100).round()]),
                  ].join(' · '),
                  style:
                      TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: 4),
                Wrap(spacing: 6, runSpacing: 4, children: [
                  if (decision.kind == CropKind.auto)
                    _badge(tr('建議裁切'), strong: true),
                  if (decision.kind == CropKind.review) _badge(tr('需確認')),
                  if (item.status == 'exported')
                    _badge(
                        trf('已輸出{0}',
                            [item.encoder != null ? '（${item.encoder}）' : '']),
                        strong: true),
                  if (item.status == 'failed') _badge(tr('輸出失敗')),
                ]),
                const SizedBox(height: 2),
                Text(
                  item.status == 'failed' && item.exportError != null
                      ? item.exportError!
                      : decision.note,
                  style:
                      TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.crop, size: 19),
            onPressed: _exporting ? null : () => _preview(item),
          ),
        ],
      ),
    );
  }

  Widget _section(String title, List<CropItem> items) {
    if (items.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 16, 4, 6),
          child: Text(trf('{0}（{1}）', [title, items.length]),
              style:
                  const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
        ),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Column(
              children: [
                for (var i = 0; i < items.length; i++) ...[
                  if (i > 0) const Divider(height: 1),
                  _itemRow(items[i]),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final folderName = widget.folderPath
            .split(RegExp(r'[/\\]'))
            .where((e) => e.isNotEmpty)
            .lastOrNull ??
        widget.folderPath;
    final auto = _items.where((i) => i.decision.kind == CropKind.auto).toList();
    final review =
        _items.where((i) => i.decision.kind == CropKind.review).toList();
    final none = _items.where((i) => i.decision.kind == CropKind.none).toList();
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('去黑邊轉直立'), style: TextStyle(fontSize: 16)),
        actions: [
          if (_scanning)
            TextButton(
              onPressed: () => setState(() => _cancelRequested = true),
              child: Text(tr('取消')),
            )
          else
            IconButton(
              icon: const Icon(Icons.refresh, size: 20),
              onPressed: _exporting ? null : _scan,
            ),
        ],
      ),
      body: contentCap(ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(folderName,
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(widget.folderPath,
                      style: TextStyle(
                          fontSize: 11.5, color: scheme.onSurfaceVariant)),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                          child: Text(tr('包含子資料夾'),
                              style: TextStyle(fontSize: 13))),
                      Switch(
                        value: _includeSubfolders,
                        onChanged: _scanning || _exporting
                            ? null
                            : (v) {
                                setState(() => _includeSubfolders = v);
                                _scan();
                              },
                      ),
                    ],
                  ),
                  Text(
                    tr('抽 13 個時間點偵測左右純黑邊，一致性高的自動勾選；') +
                        tr('輸出重新編碼 H.264 MP4 到「裁切結果」資料夾，原檔不動。'),
                    style:
                        TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
          if (_notice != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_notice!,
                  style: TextStyle(fontSize: 12.5, color: scheme.error)),
            ),
          if (_scanning) ...[
            const SizedBox(height: 16),
            LinearProgressIndicator(value: _total > 0 ? _done / _total : null),
            const SizedBox(height: 8),
            Text(
                trf('偵測中 {0}/{1}', [_done, _total]) +
                    '${_currentName.isEmpty ? '' : ' · $_currentName'}',
                style: const TextStyle(fontSize: 12.5)),
          ] else if (_items.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              trf('檢查 {0} 支 · 建議裁切 {1} 支 · ', [_items.length, auto.length]) +
                  trf('需確認 {0} 支 · 無黑邊 {1} 支', [review.length, none.length]),
              style: const TextStyle(fontSize: 12.5),
            ),
          ],
          _section(tr('建議裁切'), auto),
          _section(tr('需確認'), review),
          _section(tr('無黑邊'), none),
          if (!_scanning && _items.isEmpty && _notice == null)
            Padding(
              padding: EdgeInsets.only(top: 48),
              child: Center(child: Text(tr('這個資料夾沒有影片'))),
            ),
        ],
      )),
      bottomNavigationBar: _exporting
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      trf('輸出 {0}/{1} · {2}',
                              [_exportIndex + 1, _exportTotal, _exportName]) +
                          '${_exportEncoder.isEmpty ? '' : ' · $_exportEncoder'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12.5),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                            child: LinearProgressIndicator(
                                value: _exportProgress)),
                        const SizedBox(width: 12),
                        Text('${(_exportProgress * 100).round()}%',
                            style: const TextStyle(fontSize: 12.5)),
                        const SizedBox(width: 8),
                        TextButton(
                          onPressed: () => setState(() => _exportCancel = true),
                          child: Text(tr('取消')),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            )
          : _selected.isEmpty
              ? null
              : SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(trf('已選 {0} 支', [_selected.length]),
                              style: const TextStyle(fontSize: 13)),
                        ),
                        FilledButton.icon(
                          onPressed: _debug ? null : _exportSelected,
                          icon: const Icon(Icons.crop, size: 18),
                          label: Text(tr('輸出勾選影片')),
                        ),
                      ],
                    ),
                  ),
                ),
    );
  }
}
