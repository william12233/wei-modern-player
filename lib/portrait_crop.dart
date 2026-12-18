import 'dart:async';
import 'dart:convert';

import 'package:media_kit/media_kit.dart';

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
  if (rect.h < rect.w * 1.15) return null; // content not portrait
  final leftBar = rect.x;
  final rightBar = canvasW - (rect.x + rect.w);
  if (leftBar < canvasW * 0.12 || rightBar < canvasW * 0.12) return null;
  if (rect.w > canvasW * 0.75) return null;
  if (rect.h < canvasH * 0.85) return null; // must span full height
  final topBar = rect.y;
  final bottomBar = canvasH - (rect.y + rect.h);
  if (topBar > canvasH * 0.06 || bottomBar > canvasH * 0.06) return null;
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
    // reset=0: the box is the union of every frame seen, so one
    // dark frame cannot shrink it. limit 24/255 = near-pure black.
    await opt('vf', '@wmpcrop:lavfi=[cropdetect=limit=24:round=2:reset=0]');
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
    return (
      rect: judgePortraitCrop(canvasW: canvasW, canvasH: canvasH, rect: rect),
      canvasW: canvasW,
      canvasH: canvasH,
      definitive: true,
    );
  } catch (_) {
    return miss;
  } finally {
    try {
      await player?.dispose().timeout(const Duration(seconds: 2));
    } catch (_) {}
  }
}
