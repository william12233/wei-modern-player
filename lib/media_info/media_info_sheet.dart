/// MediaInfo-style detail sheet, shared by the player and the
/// library long-press menu. Compact label/value rows in the app
/// style; only fields the demuxer actually reported appear.
library;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n.dart';
import 'media_info.dart';

/// One section of the info page: heading + label/value rows.
/// The sheet and the copy-to-clipboard text render the same
/// sections, so what is copied is exactly what was shown.
typedef MediaInfoSection = ({String title, List<(String, String)> rows});

List<MediaInfoSection> mediaInfoSections(MediaInfo info) {
  final sections = <MediaInfoSection>[];

  String? statusOf(MediaTrackInfo t) {
    final parts = [
      if (t.selected) tr('使用中'),
      if (t.isDefault) tr('預設'),
      if (t.forced) tr('強制'),
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  final general = <(String, String)>[
    (tr('名稱'), info.title),
    if (info.sourceLabel != null)
      (
        info.sourceLabel!.startsWith('http') ? tr('來源') : tr('路徑'),
        info.sourceLabel!
      ),
    if (info.container != null) (tr('封裝格式'), info.container!),
    if (info.fileSizeBytes != null)
      (tr('檔案大小'), formatFileSize(info.fileSizeBytes!)),
    if (info.durationSec != null)
      (tr('時長'), formatInfoDuration(info.durationSec!)),
    if (info.overallBitrate != null)
      (tr('整體位元率'), formatBitrate(info.overallBitrate!)),
    if (info.chapterCount != null) (tr('章節'), '${info.chapterCount}'),
  ];
  sections.add((title: tr('一般'), rows: general));

  final videos = info.videoTracks;
  for (var i = 0; i < videos.length; i++) {
    final t = videos[i];
    // video-params describe the selected video track; attach
    // them there (or to the only video track a probe found).
    final isParamsTrack =
        t.selected || (videos.length == 1 && !videos.any((v) => v.selected));
    final color = [
      if (isParamsTrack) ...[
        info.colorPrimaries,
        info.colorGamma,
        info.colorMatrix,
      ],
    ].whereType<String>().toList();
    final gamma = info.colorGamma?.toLowerCase();
    final rows = <(String, String)>[
      if (t.codecLabel != null) (tr('編碼'), t.codecLabel!),
      if (t.width != null && t.height != null)
        (tr('解析度'), '${t.width}×${t.height}'),
      if (isParamsTrack &&
          info.displayWidth != null &&
          info.displayHeight != null &&
          (info.displayWidth != t.width || info.displayHeight != t.height))
        (tr('顯示尺寸'), '${info.displayWidth}×${info.displayHeight}'),
      if (t.fps != null) (tr('幀率'), '${formatInfoFps(t.fps!)} fps'),
      if (t.bitrate != null) (tr('位元率'), formatBitrate(t.bitrate!)),
      if (t.rotate != null && t.rotate != 0) (tr('旋轉'), '${t.rotate}°'),
      if (isParamsTrack && info.pixelFormat != null)
        (tr('像素格式'), info.pixelFormat!),
      if (color.isNotEmpty) (tr('色彩'), color.join(' · ')),
      // HDR only when the transfer function really is PQ/HLG.
      if (isParamsTrack && (gamma == 'pq' || gamma == 'hlg'))
        (
          'HDR',
          [
            gamma!.toUpperCase(),
            if (info.sigPeak != null && info.sigPeak! > 1)
              'peak ${info.sigPeak!.toStringAsFixed(1)}',
          ].join(' · ')
        ),
      if (t.lang != null) (tr('語言'), t.lang!),
      if (t.title != null) (tr('標題'), t.title!),
      if (statusOf(t) != null) (tr('狀態'), statusOf(t)!),
    ];
    if (rows.isNotEmpty) {
      sections.add((
        title: videos.length > 1 ? '${tr('影片軌')} ${i + 1}' : tr('影片軌'),
        rows: rows,
      ));
    }
  }

  final audios = info.audioTracks;
  for (var i = 0; i < audios.length; i++) {
    final t = audios[i];
    final channels = [
      if (t.channelCount != null) '${t.channelCount}',
      if (t.channels != null) t.channels!,
    ].join(' · ');
    final rows = <(String, String)>[
      if (t.codecLabel != null) (tr('編碼'), t.codecLabel!),
      if (t.lang != null) (tr('語言'), t.lang!),
      if (t.title != null) (tr('標題'), t.title!),
      if (channels.isNotEmpty) (tr('聲道'), channels),
      if (t.sampleRate != null) (tr('取樣率'), formatSampleRate(t.sampleRate!)),
      if (t.bitrate != null) (tr('位元率'), formatBitrate(t.bitrate!)),
      if (statusOf(t) != null) (tr('狀態'), statusOf(t)!),
    ];
    if (rows.isNotEmpty) {
      sections.add((
        title: audios.length > 1 ? '${tr('音訊軌')} ${i + 1}' : tr('音訊軌'),
        rows: rows,
      ));
    }
  }

  final subs = info.subtitleTracks;
  for (var i = 0; i < subs.length; i++) {
    final t = subs[i];
    final rows = <(String, String)>[
      if (t.codecLabel != null) (tr('格式'), t.codecLabel!),
      if (t.lang != null) (tr('語言'), t.lang!),
      if (t.title != null) (tr('標題'), t.title!),
      (tr('來源'), t.external ? tr('外掛') : tr('內嵌')),
      if (statusOf(t) != null) (tr('狀態'), statusOf(t)!),
    ];
    sections.add((
      title: subs.length > 1 ? '${tr('字幕軌')} ${i + 1}' : tr('字幕軌'),
      rows: rows,
    ));
  }

  if (info.tags.isNotEmpty) {
    sections.add((
      title: tr('標籤'),
      rows: [for (final e in info.tags.entries) (e.key, e.value)],
    ));
  }
  return sections;
}

/// Plain-text report for the clipboard: same sections, same
/// sanitised source label as the sheet.
String mediaInfoText(MediaInfo info) {
  final out = StringBuffer();
  for (final section in mediaInfoSections(info)) {
    out.writeln('[${section.title}]');
    for (final (label, value) in section.rows) {
      out.writeln('$label: $value');
    }
    out.writeln();
  }
  return out.toString().trimRight();
}

/// Open the detail sheet. [load] is called on open and again on
/// retry, so a transient probe failure is recoverable in place.
Future<void> showMediaInfoSheet(
  BuildContext context, {
  required Future<MediaInfo> Function() load,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    constraints:
        BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.88),
    builder: (_) => _MediaInfoSheet(load: load),
  );
}

class _MediaInfoSheet extends StatefulWidget {
  const _MediaInfoSheet({required this.load});
  final Future<MediaInfo> Function() load;

  @override
  State<_MediaInfoSheet> createState() => _MediaInfoSheetState();
}

class _MediaInfoSheetState extends State<_MediaInfoSheet> {
  late Future<MediaInfo> _future = _start();

  /// A load that fails immediately would complete with an error
  /// before FutureBuilder subscribes on the next frame, surfacing
  /// as an unhandled zone error. ignore() marks it handled while
  /// FutureBuilder still receives the error state.
  Future<MediaInfo> _start() {
    try {
      final future = widget.load();
      future.ignore();
      return future;
    } catch (e, st) {
      final future = Future<MediaInfo>.error(e, st);
      future.ignore();
      return future;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      child: FutureBuilder<MediaInfo>(
        future: _future,
        builder: (context, snap) {
          final info = snap.data;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 8, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(tr('詳細資訊'),
                          style: const TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w700)),
                    ),
                    if (info != null)
                      IconButton(
                        key: const Key('mediaInfoCopy'),
                        icon: const Icon(Icons.content_copy_outlined, size: 18),
                        onPressed: () async {
                          await Clipboard.setData(
                              ClipboardData(text: mediaInfoText(info)));
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(tr('已複製'))));
                          }
                        },
                      ),
                  ],
                ),
              ),
              if (snap.connectionState != ConnectionState.done)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
                  child: Row(
                    children: [
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: 12),
                      Text(tr('讀取影片資訊中'),
                          style: TextStyle(
                              fontSize: 13, color: scheme.onSurfaceVariant)),
                    ],
                  ),
                )
              else if (snap.hasError || info == null || !info.hasAnything)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(tr('資訊讀取失敗'),
                          style:
                              TextStyle(fontSize: 13.5, color: scheme.error)),
                      const SizedBox(height: 10),
                      FilledButton.tonal(
                        onPressed: () {
                          setState(() {
                            _future = _start();
                          });
                        },
                        child: Text(tr('重試')),
                      ),
                    ],
                  ),
                )
              else
                Flexible(
                  child: ListView(
                    key: const Key('mediaInfoList'),
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                    children: [
                      for (final section in mediaInfoSections(info)) ...[
                        Padding(
                          padding: const EdgeInsets.only(top: 12, bottom: 6),
                          child: Text(section.title,
                              style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: scheme.primary)),
                        ),
                        for (final (label, value) in section.rows)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2.5),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SizedBox(
                                  width: 88,
                                  child: Text(label,
                                      style: TextStyle(
                                          fontSize: 12.5,
                                          color: scheme.onSurfaceVariant)),
                                ),
                                Expanded(
                                  child: SelectableText(value,
                                      style: const TextStyle(fontSize: 12.5)),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
