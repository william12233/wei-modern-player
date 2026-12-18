import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:fc_native_video_thumbnail/fc_native_video_thumbnail.dart';
import 'package:fc_native_video_thumbnail/fc_native_video_thumbnail_platform_interface.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

/// Detection of portrait content baked into a landscape canvas with
/// black side bars (a vertical video re-encoded as 16:9). When the
/// user enables it, WMP crops the bars away with mpv's video-crop
/// and presents the video upright.
///
/// Detection runs on a throwaway probe player (software decode,
/// vo/ao null) so the main playback path — including Android
/// zero-copy hardware decode, which video filters cannot read —
/// is never touched. Any failure simply means "no crop".

class CropRect {
  const CropRect(this.x, this.y, this.w, this.h);
  final int x;
  final int y;
  final int w;
  final int h;

  /// mpv video-crop value: WxH+X+Y.
  String get videoCropValue => '${w}x$h+$x+$y';

  @override
  bool operator ==(Object other) =>
      other is CropRect &&
      x == other.x &&
      y == other.y &&
      w == other.w &&
      h == other.h;

  @override
  int get hashCode => Object.hash(x, y, w, h);

  @override
  String toString() => 'CropRect($x,$y ${w}x$h)';
}

/// Parse lavfi.cropdetect.x/y/w/h out of the vf-metadata string
/// mpv returns (JSON-ish map text). Null when absent/invalid.
CropRect? parseCropdetectMetadata(String meta) {
  final v = <String, int>{};
  for (final m in RegExp(r'lavfi\.cropdetect\.([xywh])\b[":=\s]*(-?\d+)')
      .allMatches(meta)) {
    v[m[1]!] = int.parse(m[2]!);
  }
  final x = v['x'], y = v['y'], w = v['w'], h = v['h'];
  if (x == null || y == null || w == null || h == null) return null;
  if (w <= 0 || h <= 0 || x < 0 || y < 0) return null;
  return CropRect(x, y, w, h);
}

/// Decide whether [rect] (the non-black content box) inside a
/// [canvasW]x[canvasH] frame is portrait content with baked-in side
/// bars. Strict on purpose — a false crop is far worse than a miss:
///
/// - canvas must be clearly landscape;
/// - content must be clearly portrait (taller than wide);
/// - both side bars must be wide (the baked-in pillarbox);
/// - content must span (nearly) the full canvas height, so movie
///   letterboxing (top/bottom bars, landscape content) and dark
///   scenes (small content box) never trigger.
CropRect? judgePortraitCrop({
  required int canvasW,
  required int canvasH,
  required CropRect? rect,
}) {
  if (rect == null || canvasW <= 0 || canvasH <= 0) return null;
  if (canvasW < canvasH * 1.2) return null; // canvas not landscape
  if (rect.h < rect.w * 1.1) return null; // content not portrait
  final leftBar = rect.x;
  final rightBar = canvasW - (rect.x + rect.w);
  if (leftBar < canvasW * 0.10 || rightBar < canvasW * 0.10) return null;
  if (rect.w > canvasW * 0.75) return null;
  if (rect.h < canvasH * 0.82) return null; // must span full height
  final topBar = rect.y;
  final bottomBar = canvasH - (rect.y + rect.h);
  if (topBar > canvasH * 0.08 || bottomBar > canvasH * 0.08) return null;
  // Clamp into the canvas; cropdetect can report 1-2px overshoot.
  final x = rect.x.clamp(0, canvasW - 2);
  final y = rect.y.clamp(0, canvasH - 2);
  final w = rect.w.clamp(2, canvasW - x);
  final h = rect.h.clamp(2, canvasH - y);
  return CropRect(x, y, w, h);
}

/// Cache codec: identity -> "x,y,w,h,canvasW,canvasH" or "none".
/// Only definitive results are cached (a judged crop, or a clean
/// probe that found no portrait content); probe failures are not.
Map<String, String> decodeCropCache(String? raw) {
  if (raw == null || raw.isEmpty) return {};
  try {
    final decoded = jsonDecode(raw);
    if (decoded is Map) {
      return {
        for (final e in decoded.entries)
          if (e.value is String) '${e.key}': e.value as String,
      };
    }
  } catch (_) {}
  return {};
}

String encodeCropCache(Map<String, String> cache) {
  final entries = cache.entries.toList();
  final capped =
      entries.length > 200 ? entries.sublist(entries.length - 200) : entries;
  return jsonEncode({for (final e in capped) e.key: e.value});
}

String cropCacheValue(CropRect? rect, int canvasW, int canvasH) => rect == null
    ? 'none'
    : '${rect.x},${rect.y},${rect.w},${rect.h},$canvasW,$canvasH';

/// Cached crop for [identity], or null when uncached / cached-none.
/// [cachedNone] distinguishes "probed, nothing to crop" (skip the
/// probe) from "never probed".
({CropRect? rect, bool cachedNone}) cropFromCache(
    Map<String, String> cache, String identity) {
  final raw = cache[identity];
  if (raw == null) return (rect: null, cachedNone: false);
  if (raw == 'none') return (rect: null, cachedNone: true);
  final parts = raw.split(',').map(int.tryParse).toList();
  if (parts.length != 6 || parts.any((p) => p == null)) {
    return (rect: null, cachedNone: false);
  }
  final rect = CropRect(parts[0]!, parts[1]!, parts[2]!, parts[3]!);
  final judged =
      judgePortraitCrop(canvasW: parts[4]!, canvasH: parts[5]!, rect: rect);
  return (rect: judged, cachedNone: judged == null);
}

/// Probe [source] for baked-in portrait content. Returns the crop
/// to apply, or null for "nothing to crop". Throws nothing: every
/// failure (timeout, unreadable, network/fd source) is a miss, and
/// [onDefinitive] reports whether the result may be cached (a clean
/// probe) versus a failure that should be retried next time.
Future<({CropRect? rect, int canvasW, int canvasH, bool definitive})>
    probePortraitCrop(String source) async {
  const miss = (rect: null, canvasW: 0, canvasH: 0, definitive: false);
  // fd:// descriptors belong to the main player; a second open
  // would steal/invalidate them. Network streams would double the
  // bandwidth. Both are safe misses.
  if (source.startsWith('fd://') ||
      source.startsWith('http://') ||
      source.startsWith('https://')) {
    return miss;
  }
  Player? player;
  try {
    player = Player(
      configuration: const PlayerConfiguration(
        vo: 'null',
        bufferSize: 4 * 1024 * 1024,
      ),
    );
    final platform = player.platform;
    if (platform is! NativePlayer) return miss;
    Future<void> opt(String k, String v) async {
      try {
        await platform
            .setProperty(k, v)
            .timeout(const Duration(milliseconds: 800));
      } catch (_) {}
    }

    await opt('ao', 'null');
    await opt('hwdec', 'no');
    await player
        .open(Media(source), play: false)
        .timeout(const Duration(seconds: 8));

    // Wait for real dimensions before judging anything.
    var canvasW = 0;
    var canvasH = 0;
    for (var i = 0; i < 25; i++) {
      canvasW = int.tryParse(await platform
              .getProperty('dwidth')
              .timeout(const Duration(milliseconds: 800))
              .catchError((_) => '')) ??
          0;
      canvasH = int.tryParse(await platform
              .getProperty('dheight')
              .timeout(const Duration(milliseconds: 800))
              .catchError((_) => '')) ??
          0;
      if (canvasW > 0 && canvasH > 0) break;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    if (canvasW <= 0 || canvasH <= 0) return miss;
    if (canvasW < canvasH * 1.2) {
      // Already portrait/square canvas: definitively nothing to do.
      return (rect: null, canvasW: canvasW, canvasH: canvasH, definitive: true);
    }

    // Sample a few seconds in (past intros/black frames), then let
    // cropdetect accumulate the union box while playing muted.
    final duration = player.state.duration;
    if (duration.inSeconds > 30) {
      await player.seek(const Duration(seconds: 8));
    } else if (duration.inSeconds > 6) {
      await player.seek(const Duration(seconds: 2));
    }
    await player.play();
    // Insert cropdetect only after playback is running, the same
    // order mpv's own autocrop script uses; setting vf before the
    // file loads produced no metadata at all in preview.31.
    // reset=0: union box, one dark frame cannot shrink it.
    await opt('vf', '@wmpcrop:lavfi=[cropdetect=limit=24:round=2:reset=0]');
    CropRect? rect;
    for (var i = 0; i < 6; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final meta = await platform
          .getProperty('vf-metadata/wmpcrop')
          .timeout(const Duration(milliseconds: 800))
          .catchError((_) => '');
      rect = parseCropdetectMetadata(meta) ?? rect;
    }
    await player.pause();
    if (rect == null) return miss; // no metadata: failure, don't cache
    // A box covering the whole canvas is indistinguishable from
    // "the filter never ran"; never cache it as a definitive
    // no-crop, or one bad probe poisons this file forever.
    final fullFrame =
        rect.x == 0 && rect.y == 0 && rect.w >= canvasW && rect.h >= canvasH;
    return (
      rect: judgePortraitCrop(canvasW: canvasW, canvasH: canvasH, rect: rect),
      canvasW: canvasW,
      canvasH: canvasH,
      definitive: !fullFrame,
    );
  } catch (_) {
    return miss;
  } finally {
    try {
      await player?.dispose().timeout(const Duration(seconds: 2));
    } catch (_) {}
  }
}

/// Diagnostics for Settings -> About (counts + last outcome, never
/// a filename): lets the user screenshot exactly where detection
/// stopped instead of guessing.
class PortraitCropDiag {
  static int attempts = 0;
  static int applied = 0;
  static int noCrop = 0;
  static int failed = 0;
  static String last = '尚未偵測';
}

/// Content box from decoded RGBA frames: a column/row counts as
/// content when more than 1% of its sampled pixels are brighter
/// than near-black (28/255, above the baked bars and JPEG noise).
/// The union across frames means one dark moment cannot shrink it.
/// Pure and unit-testable with synthetic frames.
CropRect? contentBoxFromFrames(
    List<({int w, int h, Uint8List rgba})> frames) {
  CropRect? union;
  for (final f in frames) {
    if (f.w <= 0 || f.h <= 0 || f.rgba.length < f.w * f.h * 4) continue;
    final colBright = List<int>.filled(f.w, 0);
    final rowBright = List<int>.filled(f.h, 0);
    var sampledRows = 0;
    for (var y = 0; y < f.h; y += 2) {
      sampledRows++;
      var rowBase = y * f.w * 4;
      for (var x = 0; x < f.w; x += 2) {
        final i = rowBase + x * 4;
        final lum =
            (f.rgba[i] * 299 + f.rgba[i + 1] * 587 + f.rgba[i + 2] * 114) ~/
                1000;
        if (lum > 28) {
          colBright[x]++;
          rowBright[y]++;
        }
      }
    }
    final sampledCols = (f.w + 1) ~/ 2;
    int? left, right, top, bottom;
    for (var x = 0; x < f.w; x += 2) {
      if (colBright[x] > sampledRows * 0.01) {
        left ??= x;
        right = x;
      }
    }
    for (var y = 0; y < f.h; y += 2) {
      if (rowBright[y] > sampledCols * 0.01) {
        top ??= y;
        bottom = y;
      }
    }
    if (left == null || right == null || top == null || bottom == null) {
      continue;
    }
    final box = CropRect(left, top, right - left + 2, bottom - top + 2);
    union = union == null
        ? box
        : CropRect(
            union.x < box.x ? union.x : box.x,
            union.y < box.y ? union.y : box.y,
            (union.x + union.w > box.x + box.w
                    ? union.x + union.w
                    : box.x + box.w) -
                (union.x < box.x ? union.x : box.x),
            (union.y + union.h > box.y + box.h
                    ? union.y + union.h
                    : box.y + box.h) -
                (union.y < box.y ? union.y : box.y),
          );
  }
  return union;
}

/// Map a box measured on a scaled frame onto the real canvas,
/// snapping to even coordinates (video-crop/chroma friendly).
CropRect scaleBoxToCanvas(
    CropRect box, int frameW, int frameH, int canvasW, int canvasH) {
  int even(double v) => (v / 2).round() * 2;
  final x = even(box.x * canvasW / frameW).clamp(0, canvasW - 2);
  final y = even(box.y * canvasH / frameH).clamp(0, canvasH - 2);
  final w = even(box.w * canvasW / frameW).clamp(2, canvasW - x);
  final h = even(box.h * canvasH / frameH).clamp(2, canvasH - y);
  return CropRect(x, y, w, h);
}

/// Primary detection: grab a few frames with the native thumbnail
/// retriever (the same path that already produces library
/// previews on-device) and analyse pixels directly. This does not
/// depend on libmpv's lavfi filter chain, which silently produced
/// no metadata in preview.31. Falls back to the cropdetect probe
/// when frames cannot be grabbed. Definitive only when frames
/// were actually analysed (or cropdetect returned a real box), so
/// a failure is never cached as "no black bars".
Future<({CropRect? rect, int canvasW, int canvasH, bool definitive})>
    detectPortraitCrop(String source,
        {required int canvasW,
        required int canvasH,
        required int durationSeconds}) async {
  PortraitCropDiag.attempts++;
  final local = !source.startsWith('fd://') &&
      !source.startsWith('http://') &&
      !source.startsWith('https://') &&
      !source.startsWith('content://');
  if (local && canvasW > 0 && canvasH > 0) {
    if (canvasW < canvasH * 1.15) {
      PortraitCropDiag.noCrop++;
      PortraitCropDiag.last = '畫布非橫式 ${canvasW}x$canvasH，不需去黑邊';
      return (rect: null, canvasW: canvasW, canvasH: canvasH, definitive: true);
    }
    final frames = await _grabFrames(source, durationSeconds);
    if (frames.isNotEmpty) {
      final box = contentBoxFromFrames(frames);
      if (box == null) {
        PortraitCropDiag.failed++;
        PortraitCropDiag.last = '影格全黑或無法分析（${frames.length} 張）';
        return (rect: null, canvasW: canvasW, canvasH: canvasH, definitive: false);
      }
      final scaled = scaleBoxToCanvas(
          box, frames.first.w, frames.first.h, canvasW, canvasH);
      final judged =
          judgePortraitCrop(canvasW: canvasW, canvasH: canvasH, rect: scaled);
      if (judged != null) {
        PortraitCropDiag.applied++;
        PortraitCropDiag.last =
            '去黑邊 ${judged.w}x${judged.h}+${judged.x}+${judged.y}（畫布 ${canvasW}x$canvasH）';
      } else {
        PortraitCropDiag.noCrop++;
        PortraitCropDiag.last =
            '內容框 ${scaled.w}x${scaled.h}+${scaled.x}+${scaled.y}（畫布 ${canvasW}x$canvasH），未達直立黑邊條件';
      }
      return (
        rect: judged,
        canvasW: canvasW,
        canvasH: canvasH,
        definitive: true
      );
    }
    PortraitCropDiag.last = '縮圖影格抓取失敗，改用備援偵測';
  }
  final fallback = await probePortraitCrop(source);
  if (fallback.rect != null) {
    PortraitCropDiag.applied++;
    PortraitCropDiag.last = '備援偵測去黑邊 ${fallback.rect}';
  } else if (fallback.definitive) {
    PortraitCropDiag.noCrop++;
    PortraitCropDiag.last = '備援偵測：無直立黑邊';
  } else {
    PortraitCropDiag.failed++;
    PortraitCropDiag.last = '偵測失敗（下次播放會再試）';
  }
  return fallback;
}

Future<List<({int w, int h, Uint8List rgba})>> _grabFrames(
    String source, int durationSeconds) async {
  final times = <int>{
    for (final t in [2, 5, 8])
      if (durationSeconds <= 0 || t < durationSeconds - 1) t,
    if (durationSeconds > 0 && durationSeconds <= 3) 1,
  }.toList()
    ..sort();
  final frames = <({int w, int h, Uint8List rgba})>[];
  Directory? dir;
  try {
    dir = await getTemporaryDirectory();
  } catch (_) {
    return frames;
  }
  for (final sec in times) {
    final dest =
        '${dir.path}/wmp_crop_${DateTime.now().microsecondsSinceEpoch}_$sec.jpg';
    try {
      final ok = await FcNativeVideoThumbnail()
          .saveThumbnailToFile(
            srcFile: source,
            destFile: dest,
            width: 320,
            height: 180,
            quality: 85,
            at: FcVideoThumbnailTime(sec, FcVideoThumbnailTimeUnit.seconds),
          )
          .timeout(const Duration(seconds: 6));
      final file = File(dest);
      if (!ok || !file.existsSync() || file.lengthSync() == 0) continue;
      final bytes = await file.readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final data =
          await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data != null) {
        frames.add((
          w: frame.image.width,
          h: frame.image.height,
          rgba: data.buffer.asUint8List(),
        ));
      }
      frame.image.dispose();
      codec.dispose();
    } catch (_) {
      // One bad timestamp must not kill detection.
    } finally {
      try {
        File(dest).deleteSync();
      } catch (_) {}
    }
  }
  return frames;
}
