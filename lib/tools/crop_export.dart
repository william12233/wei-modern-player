import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:media_kit/media_kit.dart';
import '../crash_log.dart';
import '../l10n.dart';

/// Black-bar crop to portrait, ported from Chou's VideoKeeper
/// （影片管家）: sample 13 frames across the video, measure the pure
/// black side bars, and only auto-select when the measurements are
/// consistent. Export re-encodes to H.264 MP4 in a 「裁切結果」
/// subfolder; originals are never touched.

enum CropKind { auto, review, none }

class CropDecision {
  CropDecision({
    this.left = 0,
    this.right = 0,
    this.kind = CropKind.none,
    String? note,
    this.selected = false,
  }) : _note = note;

  /// Black-bar share of the frame width, 0..1 each side.
  final double left;
  final double right;
  final CropKind kind;
  final String? _note;
  String get note => _note ?? tr('尚未分析');
  final bool selected;

  bool get cropped => left > 0.015 || right > 0.015;

  CropDecision copyWith({
    double? left,
    double? right,
    CropKind? kind,
    String? note,
    bool? selected,
  }) =>
      CropDecision(
        left: left ?? this.left,
        right: right ?? this.right,
        kind: kind ?? this.kind,
        note: note ?? this.note,
        selected: selected ?? this.selected,
      );
}

/// 13 sample times spread over 8%..92% of the duration
/// (VideoKeeper's plan).
List<double> cropSampleTimes(double durationSec) {
  if (durationSec <= 0) return const [];
  return [
    for (var i = 0; i < 13; i++) (0.08 + 0.84 * i / 12) * durationSec,
  ];
}

/// Measure left/right black-bar shares in one RGBA frame, or null
/// when ambiguous. Same thresholds as VideoKeeper's detectBorders:
/// a column counts as bar when nearly every sampled row is near
/// black; bars under 5.5% or over 80% combined are rejected, as
/// are almost-black scenes.
({double left, double right})? detectBordersFromRgba(
    int width, int height, Uint8List rgba) {
  if (width < 80 || height < 50 || width <= height) return null;
  final ys = [
    for (var i = 0; i < 21; i++) ((0.1 + 0.8 * i / 20) * (height - 1)).toInt(),
  ];
  bool darkColumn(int x) {
    var dark = 0;
    for (final y in ys) {
      final o = (y * width + x) * 4;
      final r = rgba[o], g = rgba[o + 1], b = rgba[o + 2];
      if (math.max(r, math.max(g, b)) <= 37 && (r * 3 + g * 6 + b) <= 260) {
        dark++;
      }
    }
    return dark >= 19;
  }

  final limit = (width * 0.44).toInt();
  var l = 0;
  while (l < limit && darkColumn(l)) {
    l++;
  }
  var r = 0;
  while (r < limit && darkColumn(width - 1 - r)) {
    r++;
  }
  if (l < width * 0.055 || r < width * 0.055 || l + r > width * 0.8) {
    return null;
  }
  // Reject almost-black scenes mistaken for pillarboxing.
  var brightness = 0;
  var count = 0;
  for (var i = 0; i < ys.length; i += 2) {
    final y = ys[i];
    for (var x = l + 3; x < width - r - 3; x += 7) {
      final o = (y * width + x) * 4;
      brightness += (rgba[o] + rgba[o + 1] + rgba[o + 2]) ~/ 3;
      count++;
    }
  }
  if (count == 0 || brightness / count < 25) return null;
  return (left: l / width, right: r / width);
}

/// Aggregate per-frame measurements into a decision, following
/// VideoKeeper: median bars, stability across samples, balanced
/// sides, sane proportions. Only high-consistency results are
/// pre-selected.
CropDecision decideCrop(
  List<({double left, double right})> positions, {
  required double durationSec,
  required int width,
  required int height,
}) {
  if (durationSec < 1.2) {
    return CropDecision(kind: CropKind.review, note: tr('影片太短，請手動確認'));
  }
  if (width > 0 && height > 0 && width <= height) {
    return CropDecision(note: tr('影片本身已是直式'));
  }
  if (positions.length < 5) {
    return CropDecision(note: tr('沒有找到穩定的左右純黑邊'));
  }
  double median(List<double> values) {
    final sorted = [...values]..sort();
    return sorted[sorted.length ~/ 2];
  }

  final left = median([for (final p in positions) p.left]);
  final right = median([for (final p in positions) p.right]);
  final stable = positions
      .where((p) =>
          (p.left - left).abs() < 0.035 && (p.right - right).abs() < 0.035)
      .length;
  final balanced = (left - right).abs() <= 0.065;
  final safe = left >= 0.055 &&
      left <= 0.43 &&
      right >= 0.055 &&
      right <= 0.43 &&
      left + right < 0.80;
  if (!safe) {
    return CropDecision(
        left: left,
        right: right,
        kind: CropKind.review,
        note: tr('黑邊比例異常，需人工確認'));
  }
  final auto = stable >= 8 && positions.length >= 9 && balanced;
  return CropDecision(
    left: left,
    right: right,
    kind: auto ? CropKind.auto : CropKind.review,
    note: auto ? tr('多時間點偵測一致，建議裁切') : tr('偵測到黑邊，但一致性不足，請預覽確認'),
    selected: auto,
  );
}

/// Pixel crop rectangle for [decision] in a [width]x[height] frame,
/// even-aligned for H.264.
({int x, int w}) cropPixels(CropDecision decision, int width) {
  var x = (width * decision.left).round();
  var w = width - x - (width * decision.right).round();
  x -= x % 2;
  w -= w % 2;
  if (w < 2) w = 2;
  if (x + w > width) x = math.max(0, width - w);
  return (x: x, w: w);
}

class CropExportOutcome {
  const CropExportOutcome({required this.ok, this.encoder, this.error});
  final bool ok;
  final String? encoder;
  final String? error;
}

/// Re-encode [input] cropped to portrait at [output] (H.264 + AAC
/// MP4) with the bundled libmpv — no extra ffmpeg binary to ship.
/// Hardware encoders first (NVENC / QSV / AMF), libx264 last; an
/// encoder that cannot start falls through to the next. Progress
/// is reported as 0..1 of the duration.
Future<CropExportOutcome> exportCroppedVideo({
  required String input,
  required String output,
  required CropDecision decision,
  required int width,
  required int height,
  required double durationSec,
  required bool Function() isCancelled,
  void Function(double progress, String encoder)? onProgress,
}) async {
  final crop = cropPixels(decision, width);
  const encoders = <(String, String)>[
    ('h264_nvenc', 'preset=p5,rc=vbr,cq=23'),
    ('h264_qsv', 'global_quality=23'),
    ('h264_amf', 'quality=balanced,rc=cqp,qp_i=23,qp_p=23'),
    ('libx264', 'preset=medium,crf=20'),
  ];
  String? lastError;
  for (final (encoder, ovcopts) in encoders) {
    if (isCancelled()) {
      return const CropExportOutcome(ok: false, error: 'cancelled');
    }
    final outcome = await _exportWithEncoder(
      input: input,
      output: output,
      encoder: encoder,
      ovcopts: ovcopts,
      cropX: crop.x,
      cropW: crop.w,
      height: height,
      durationSec: durationSec,
      isCancelled: isCancelled,
      onProgress: onProgress,
    );
    if (outcome.ok || outcome.error == 'cancelled') return outcome;
    lastError = outcome.error;
    // Only fall through when the encoder could not get going; a
    // failure deep into the file is a decode problem every encoder
    // would hit, and retrying burns minutes.
    if (!outcome.retryable) break;
  }
  return CropExportOutcome(ok: false, error: lastError ?? tr('轉檔失敗'));
}

class _Attempt extends CropExportOutcome {
  const _Attempt(
      {required super.ok, super.encoder, super.error, this.retryable = false});
  final bool retryable;
}

Future<_Attempt> _exportWithEncoder({
  required String input,
  required String output,
  required String encoder,
  required String ovcopts,
  required int cropX,
  required int cropW,
  required int height,
  required double durationSec,
  required bool Function() isCancelled,
  void Function(double progress, String encoder)? onProgress,
}) async {
  Player? player;
  var disposed = false;
  final partial = File(output);
  try {
    if (await partial.exists()) await partial.delete();
    player = Player(
      configuration: const PlayerConfiguration(
        bufferSize: 16 * 1024 * 1024,
      ),
    );
    final platform = player.platform;
    if (platform is! NativePlayer) {
      return _Attempt(ok: false, error: tr('播放核心不支援轉檔'));
    }
    final activePlayer = player;
    Future<void> opt(String k, String v) async {
      try {
        await platform
            .setProperty(k, v)
            .timeout(const Duration(milliseconds: 800));
      } catch (e, st) {
        CrashLog.recordCaught('crop_export.dart:265', e, st);
      }
    }

    // Encoding options must be set before the file loads.
    await opt('o', output);
    await opt('of', 'mp4');
    await opt('ovc', encoder);
    await opt('ovcopts', ovcopts);
    await opt('oac', 'aac');
    await opt('oacopts', 'b=192k');
    await opt('vf', 'crop=$cropW:$height:$cropX:0');
    await opt('hwdec', 'auto-copy');
    await opt('sid', 'no');
    await opt('sub-visibility', 'no');
    await opt('osd-level', '0');
    await opt('cache', 'no');
    await opt('keep-open', 'no');

    final done = Completer<void>();
    String? streamError;
    final subs = <StreamSubscription<dynamic>>[
      activePlayer.stream.completed.listen((completed) {
        if (completed && !done.isCompleted) done.complete();
      }),
      activePlayer.stream.error.listen((error) {
        streamError = error;
      }),
    ];
    await activePlayer.open(Media(input), play: true).timeout(
          const Duration(seconds: 15),
        );

    var lastProgress = 0.0;
    var lastAdvance = DateTime.now();
    final started = DateTime.now();
    final hardCap = Duration(seconds: math.max(600, (durationSec * 2).round()));
    while (!done.isCompleted) {
      if (isCancelled()) {
        for (final sub in subs) {
          await sub.cancel();
        }
        try {
          await activePlayer.dispose().timeout(const Duration(seconds: 2));
        } catch (e, st) {
          CrashLog.recordCaught('crop_export.dart:308', e, st);
        }
        disposed = true;
        try {
          if (await partial.exists()) await partial.delete();
        } catch (e, st) {
          CrashLog.recordCaught('crop_export.dart:312', e, st);
        }
        return const _Attempt(ok: false, error: 'cancelled');
      }
      await Future<void>.delayed(const Duration(milliseconds: 400));
      final pos = activePlayer.state.position.inMilliseconds / 1000;
      final progress =
          durationSec > 0 ? (pos / durationSec).clamp(0.0, 1.0) : 0.0;
      if (progress > lastProgress + 0.001) {
        lastProgress = progress;
        lastAdvance = DateTime.now();
        onProgress?.call(progress, encoder);
      }
      final now = DateTime.now();
      if (now.difference(started) > hardCap) {
        streamError = tr('轉檔逾時');
        break;
      }
      // No progress for 30s: encoder could not start or the
      // decoder is wedged. Fail instead of spinning forever.
      if (now.difference(lastAdvance) > const Duration(seconds: 30)) {
        streamError ??= trf('轉檔沒有進度（{0} 無法啟動或解碼卡住）', [encoder]);
        break;
      }
      // Player finished without a completed event (error exit).
      if (!activePlayer.state.playing &&
          pos <= 0 &&
          now.difference(started) > const Duration(seconds: 5) &&
          streamError != null) {
        break;
      }
    }
    for (final sub in subs) {
      await sub.cancel();
    }
    try {
      await activePlayer.dispose().timeout(const Duration(seconds: 3));
    } catch (e, st) {
      CrashLog.recordCaught('crop_export.dart:348', e, st);
    }
    disposed = true;

    final size = await partial.exists() ? await partial.length() : 0;
    if (done.isCompleted && size > 0) {
      onProgress?.call(1, encoder);
      return _Attempt(ok: true, encoder: encoder);
    }
    try {
      if (await partial.exists()) await partial.delete();
    } catch (e, st) {
      CrashLog.recordCaught('crop_export.dart:358', e, st);
    }
    return _Attempt(
      ok: false,
      encoder: encoder,
      error: streamError ?? trf('轉檔失敗（{0}）', [encoder]),
      retryable: lastProgress < 0.05,
    );
  } catch (e) {
    try {
      if (await partial.exists()) await partial.delete();
    } catch (e, st) {
      CrashLog.recordCaught('crop_export.dart:368', e, st);
    }
    return _Attempt(
        ok: false,
        encoder: encoder,
        error: trf('轉檔失敗：{0}', [e]),
        retryable: true);
  } finally {
    if (!disposed) {
      try {
        await player?.dispose().timeout(const Duration(seconds: 2));
      } catch (e, st) {
        CrashLog.recordCaught('crop_export.dart:375', e, st);
      }
    }
  }
}
