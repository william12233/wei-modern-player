import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';
import '../crash_log.dart';
import '../l10n.dart';

/// Video-fingerprint duplicate detection (Windows library tool).
///
/// A fingerprint is a sequence of perceptual frame hashes sampled
/// through the video, not a file hash: the same content re-encoded
/// at another resolution/bitrate still matches, and a longer cut
/// that contains a shorter one matches with a time offset. Records
/// are tiny (about 1-5 KB per video depending on length), so every
/// scanned video is remembered and a duplicate that shows up later
/// — even after the original was deleted — is reported against the
/// earlier scan.
///
/// Matching is deliberately evidence-based: a pair only counts when
/// enough sampled frames match at one consistent time offset (or
/// one consistent speed ratio), covering most of the shorter video.
/// Sharing an opening sequence is therefore not enough to call two
/// episodes duplicates. Anything below the confirmed bar is shown
/// as suspected and is never pre-selected for deletion.

class FrameSample {
  const FrameSample({
    required this.t,
    required this.hash,
    required this.color,
    this.weak = false,
  });

  /// Seconds from the start of the video.
  final double t;

  /// 128-bit perceptual hash (horizontal + vertical dHash), hex.
  final String hash;

  /// 48-bit coarse quadrant colour hash, hex.
  final String color;

  /// Near-blank frame (black/white/flat): stored, but never used
  /// as matching evidence.
  final bool weak;

  List<Object?> toJson() => [
        (t * 10).round(),
        hash,
        color,
        if (weak) 1,
      ];

  static FrameSample? fromJson(Object? raw) {
    if (raw is! List || raw.length < 3) return null;
    final t = (raw[0] as num?)?.toDouble();
    final hash = raw[1];
    final color = raw[2];
    if (t == null || hash is! String || color is! String) return null;
    return FrameSample(
      t: t / 10,
      hash: hash,
      color: color,
      weak: raw.length > 3 && raw[3] == 1,
    );
  }
}

class VideoFingerprint {
  const VideoFingerprint({
    required this.path,
    required this.name,
    required this.size,
    required this.mtimeMs,
    required this.durationSec,
    required this.width,
    required this.height,
    required this.lastSeenMs,
    this.firstSeenMs = 0,
    required this.quickHash,
    required this.samples,
  });

  final String path;
  final String name;
  final int size;
  final int mtimeMs;
  final double durationSec;
  final int width;
  final int height;
  final int lastSeenMs;

  /// When this file first entered the history. A duplicate warning
  /// against an old record only fires for files first seen after
  /// that record was last seen, so the copy the user deliberately
  /// kept does not warn against the copy they deleted, scan after
  /// scan. 0 in old records means "same as lastSeenMs".
  final int firstSeenMs;
  int get effectiveFirstSeenMs => firstSeenMs == 0 ? lastSeenMs : firstSeenMs;

  /// Sampled-bytes hash: identical files match even when frame
  /// extraction fails for a format.
  final String quickHash;
  final List<FrameSample> samples;

  List<FrameSample> get usable =>
      samples.where((s) => !s.weak).toList(growable: false);

  int get pixels => width * height;
  double get bitrate => durationSec > 0 ? size * 8 / durationSec : 0;

  /// Path-independent identity of the content, for ignore pairs.
  String get contentSignature {
    final hashes = usable.map((s) => s.hash).join(',');
    return '${durationSec.round()}|${_fnvHex(hashes)}|$quickHash';
  }

  /// A cached fingerprint may be reused only when it actually
  /// captured enough usable frames; a failed extraction must be
  /// retried on the next scan, never served as "unique" forever.
  bool get reusable => usable.length >= 4;

  VideoFingerprint copyWith(
          {String? path, String? name, int? lastSeenMs, int? firstSeenMs}) =>
      VideoFingerprint(
        path: path ?? this.path,
        name: name ?? this.name,
        size: size,
        mtimeMs: mtimeMs,
        durationSec: durationSec,
        width: width,
        height: height,
        lastSeenMs: lastSeenMs ?? this.lastSeenMs,
        firstSeenMs: firstSeenMs ?? this.firstSeenMs,
        quickHash: quickHash,
        samples: samples,
      );

  Map<String, Object?> toJson() => {
        'p': path,
        'n': name,
        's': size,
        'm': mtimeMs,
        'd': (durationSec * 10).round(),
        'w': width,
        'h': height,
        'seen': lastSeenMs,
        'first': effectiveFirstSeenMs,
        'q': quickHash,
        'f': [for (final s in samples) s.toJson()],
      };

  static VideoFingerprint? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final path = raw['p'];
    if (path is! String || path.isEmpty) return null;
    final samples = <FrameSample>[];
    final rawSamples = raw['f'];
    if (rawSamples is List) {
      for (final s in rawSamples) {
        final sample = FrameSample.fromJson(s);
        if (sample != null) samples.add(sample);
      }
    }
    return VideoFingerprint(
      path: path,
      name: (raw['n'] as String?) ?? path.split(RegExp(r'[/\\]')).last,
      size: (raw['s'] as num?)?.toInt() ?? 0,
      mtimeMs: (raw['m'] as num?)?.toInt() ?? 0,
      durationSec: ((raw['d'] as num?)?.toDouble() ?? 0) / 10,
      width: (raw['w'] as num?)?.toInt() ?? 0,
      height: (raw['h'] as num?)?.toInt() ?? 0,
      lastSeenMs: (raw['seen'] as num?)?.toInt() ?? 0,
      firstSeenMs: (raw['first'] as num?)?.toInt() ?? 0,
      quickHash: (raw['q'] as String?) ?? '',
      samples: samples,
    );
  }
}

/// Sample times for a video of [durationSec] seconds.
///
/// Short clips are sampled densely. Longer videos use a power-of-two
/// interval anchored to absolute time (4s, 8s, 16s, ...), capped at
/// about 90 frames: two cuts of similar length share the same grid,
/// and a grid that doubles is a subset of the finer one, so a short
/// cut still aligns with a longer cut that crossed a bucket.
List<double> fingerprintSampleTimes(double durationSec) {
  if (durationSec <= 1) return const [];
  if (durationSec < 24) {
    final n = math.max(6, math.min(12, (durationSec / 2).ceil()));
    return [for (var i = 0; i < n; i++) (i + 0.5) * durationSec / n];
  }
  var interval = 4.0;
  while (durationSec / interval > 90 && interval < 256) {
    interval *= 2;
  }
  return [
    for (var t = interval; t < durationSec - 1.5; t += interval) t,
  ];
}

String _hex64(int v) {
  final hi = (v >> 32) & 0xffffffff;
  final lo = v & 0xffffffff;
  return hi.toRadixString(16).padLeft(8, '0') +
      lo.toRadixString(16).padLeft(8, '0');
}

String _fnvHex(String input) {
  var h = 0xcbf29ce484222325;
  for (final unit in input.codeUnits) {
    h ^= unit;
    h *= 0x100000001b3;
  }
  return _hex64(h);
}

/// Hamming distance between two equal-length hex hashes.
int hammingHex(String a, String b) {
  final n = math.min(a.length, b.length);
  var dist = (a.length - b.length).abs() * 4;
  for (var i = 0; i + 4 <= n; i += 4) {
    var x = int.parse(a.substring(i, i + 4), radix: 16) ^
        int.parse(b.substring(i, i + 4), radix: 16);
    while (x != 0) {
      dist += x & 1;
      x >>= 1;
    }
  }
  return dist;
}

/// Perceptual hash of one decoded RGBA frame.
///
/// Near-black borders (letterbox/pillarbox bars baked into one cut
/// but not the other) are trimmed before hashing, as long as the
/// remaining picture is still most of the frame — a dark scene must
/// not be cropped down to its one bright object.
FrameSample frameSampleFromRgba(double t, int w, int h, Uint8List rgba) {
  final lum = Float64List(w * h);
  var sum = 0.0;
  for (var i = 0; i < w * h; i++) {
    final o = i * 4;
    final v = (rgba[o] * 299 + rgba[o + 1] * 587 + rgba[o + 2] * 114) / 1000;
    lum[i] = v;
    sum += v;
  }
  final mean = sum / (w * h);
  var varSum = 0.0;
  for (final v in lum) {
    varSum += (v - mean) * (v - mean);
  }
  final std = math.sqrt(varSum / (w * h));
  final weak = std < 5 || mean < 7 || mean > 248;

  // Trim near-black borders.
  bool rowBright(int y) {
    var bright = 0;
    for (var x = 0; x < w; x += 2) {
      if (lum[y * w + x] > 18) bright++;
    }
    return bright > (w / 2) * 0.02;
  }

  bool colBright(int x) {
    var bright = 0;
    for (var y = 0; y < h; y += 2) {
      if (lum[y * w + x] > 18) bright++;
    }
    return bright > (h / 2) * 0.02;
  }

  var top = 0, bottom = h - 1, left = 0, right = w - 1;
  while (top < bottom && !rowBright(top)) {
    top++;
  }
  while (bottom > top && !rowBright(bottom)) {
    bottom--;
  }
  while (left < right && !colBright(left)) {
    left++;
  }
  while (right > left && !colBright(right)) {
    right--;
  }
  // Only accept the trim when it keeps most of the picture.
  if (right - left + 1 < w * 0.4) {
    left = 0;
    right = w - 1;
  }
  if (bottom - top + 1 < h * 0.4) {
    top = 0;
    bottom = h - 1;
  }
  final cw = right - left + 1;
  final ch = bottom - top + 1;

  double sampleLum(double fx, double fy) {
    final x = (left + fx * (cw - 1)).clamp(0, w - 1).toDouble();
    final y = (top + fy * (ch - 1)).clamp(0, h - 1).toDouble();
    final x0 = x.floor(), y0 = y.floor();
    final x1 = math.min(x0 + 1, w - 1), y1 = math.min(y0 + 1, h - 1);
    final dx = x - x0, dy = y - y0;
    return lum[y0 * w + x0] * (1 - dx) * (1 - dy) +
        lum[y0 * w + x1] * dx * (1 - dy) +
        lum[y1 * w + x0] * (1 - dx) * dy +
        lum[y1 * w + x1] * dx * dy;
  }

  // Horizontal dHash: 9x8 grid, left brighter than right.
  var hHash = 0;
  for (var y = 0; y < 8; y++) {
    var prev = sampleLum(0, y / 7);
    for (var x = 1; x < 9; x++) {
      final v = sampleLum(x / 8, y / 7);
      hHash = (hHash << 1) | (prev > v ? 1 : 0);
      prev = v;
    }
  }
  // Vertical dHash: 8x9 grid, above brighter than below.
  var vHash = 0;
  for (var x = 0; x < 8; x++) {
    var prev = sampleLum(x / 7, 0);
    for (var y = 1; y < 9; y++) {
      final v = sampleLum(x / 7, y / 8);
      vHash = (vHash << 1) | (prev > v ? 1 : 0);
      prev = v;
    }
  }

  // Coarse quadrant colour: 4 quadrants x RGB x 4 bits.
  final color = StringBuffer();
  for (var qy = 0; qy < 2; qy++) {
    for (var qx = 0; qx < 2; qx++) {
      var r = 0, g = 0, b = 0, count = 0;
      final x0 = left + (cw * qx ~/ 2);
      final x1 = left + (cw * (qx + 1) ~/ 2);
      final y0 = top + (ch * qy ~/ 2);
      final y1 = top + (ch * (qy + 1) ~/ 2);
      for (var y = y0; y < y1; y += 2) {
        for (var x = x0; x < x1; x += 2) {
          final o = (y * w + x) * 4;
          r += rgba[o];
          g += rgba[o + 1];
          b += rgba[o + 2];
          count++;
        }
      }
      if (count == 0) count = 1;
      color
        ..write((r ~/ count >> 4).toRadixString(16))
        ..write((g ~/ count >> 4).toRadixString(16))
        ..write((b ~/ count >> 4).toRadixString(16));
    }
  }

  return FrameSample(
    t: t,
    hash: _hex64(hHash) + _hex64(vHash),
    color: color.toString(),
    weak: weak,
  );
}

enum DuplicateKind {
  /// Byte-identical content (sampled-bytes hash + size match).
  exactFile,

  /// Same content, about the same length (re-encode/resolution).
  sameContent,

  /// The longer video contains the shorter one.
  contained,

  /// Same content played at a different speed.
  speedVariant,

  /// Evidence is real but below the confirmed bar.
  suspected,
}

class DuplicateMatch {
  const DuplicateMatch({
    required this.shorter,
    required this.longer,
    required this.kind,
    required this.coverage,
    required this.matched,
    required this.usable,
    required this.span,
    required this.offsetSec,
    required this.scale,
    required this.meanDistance,
  });

  final VideoFingerprint shorter;
  final VideoFingerprint longer;
  final DuplicateKind kind;

  /// Fraction of the shorter video's usable frames that matched.
  final double coverage;
  final int matched;
  final int usable;

  /// Fraction of the shorter video's timeline the matches span.
  final double span;

  /// Where the shorter video starts inside the longer one.
  final double offsetSec;

  /// Time scale: 1 = same speed, >1 = longer is slower.
  final double scale;

  /// Mean 128-bit hash distance of matched frames (0 = identical).
  final double meanDistance;

  bool get confirmed => kind == DuplicateKind.exactFile || coverage >= 0.72;

  double get similarity => (1 - meanDistance / 128).clamp(0, 1);

  DuplicateMatch withKind(DuplicateKind kind) => DuplicateMatch(
        shorter: shorter,
        longer: longer,
        kind: kind,
        coverage: coverage,
        matched: matched,
        usable: usable,
        span: span,
        offsetSec: offsetSec,
        scale: scale,
        meanDistance: meanDistance,
      );
}

bool _framesMatch(FrameSample a, FrameSample b, int distance) {
  if (distance > 26) return false;
  if (distance <= 14) return true;
  return hammingHex(a.color, b.color) <= 22;
}

/// Best duplicate evidence between two fingerprints, even when it
/// is below the reporting bar. The sample grids of two cuts can be
/// offset by up to half a sample interval, so a real containment
/// whose scenes change fast may only match a few grid frames; that
/// weaker evidence still identifies a candidate pair worth
/// verifying with exactly-aligned frame extraction.
DuplicateMatch? bestDuplicateEvidence(VideoFingerprint a, VideoFingerprint b) {
  if (a.path == b.path) return null;
  final shorter = a.durationSec <= b.durationSec ? a : b;
  final longer = identical(shorter, a) ? b : a;
  final exact = a.size > 0 &&
      a.size == b.size &&
      a.quickHash.isNotEmpty &&
      a.quickHash == b.quickHash;
  final usableShort = shorter.usable;
  final usableLong = longer.usable;
  if (exact) {
    return DuplicateMatch(
      shorter: shorter,
      longer: longer,
      kind: DuplicateKind.exactFile,
      coverage: 1,
      matched: usableShort.length,
      usable: usableShort.length,
      span: 1,
      offsetSec: 0,
      scale: 1,
      meanDistance: 0,
    );
  }
  if (usableShort.length < 3 || usableLong.length < 3) return null;
  if (shorter.durationSec <= 0 || longer.durationSec <= 0) return null;

  final ratio = longer.durationSec / shorter.durationSec;
  final scales = <double>[1, if (ratio > 1.02) ratio];
  final interval = shorter.durationSec / math.max(1, usableShort.length);
  final tolerance = math.max(3.0, interval * 0.65);

  // All frame pairs that look like the same picture.
  final pairs = <({FrameSample s, FrameSample l, int dist})>[];
  for (final s in usableShort) {
    for (final l in usableLong) {
      final dist = hammingHex(s.hash, l.hash);
      if (_framesMatch(s, l, dist)) pairs.add((s: s, l: l, dist: dist));
    }
  }
  if (pairs.isEmpty) return null;

  ({
    double coverage,
    int matched,
    double span,
    double offset,
    double scale,
    double mean
  })? best;
  final bestByScale = <double, double>{};
  for (final scale in scales) {
    // For each candidate offset, count distinct shorter frames that
    // match a distinct longer frame at that offset.
    for (final anchor in pairs) {
      final offset = anchor.l.t - scale * anchor.s.t;
      final candidates = pairs
          .where((p) => (p.l.t - scale * p.s.t - offset).abs() <= tolerance)
          .toList()
        ..sort((x, y) => x.dist.compareTo(y.dist));
      final usedShort = <double>{};
      final usedLong = <double>{};
      final chosen = <({FrameSample s, FrameSample l, int dist})>[];
      for (final p in candidates) {
        if (usedShort.contains(p.s.t) || usedLong.contains(p.l.t)) {
          continue;
        }
        usedShort.add(p.s.t);
        usedLong.add(p.l.t);
        chosen.add(p);
      }
      if (chosen.isEmpty) continue;
      final coverage = chosen.length / usableShort.length;
      final times = chosen.map((p) => p.s.t).toList()..sort();
      final span = chosen.length > 1
          ? (times.last - times.first) / shorter.durationSec
          : 0.0;
      final mean =
          chosen.fold<int>(0, (sum, p) => sum + p.dist) / chosen.length;
      // Median offset of the chosen pairs is stabler than the anchor.
      final offsets = chosen.map((p) => p.l.t - scale * p.s.t).toList()..sort();
      final medianOffset = offsets[offsets.length ~/ 2];
      final score = (
        coverage: coverage,
        matched: chosen.length,
        span: span,
        offset: medianOffset,
        scale: scale,
        mean: mean,
      );
      if (coverage > (bestByScale[scale] ?? 0)) {
        bestByScale[scale] = coverage;
      }
      if (best == null ||
          score.coverage > best.coverage ||
          (score.coverage == best.coverage && score.mean < best.mean)) {
        best = score;
      }
    }
  }
  if (best == null) return null;

  final durationDiff = longer.durationSec - shorter.durationSec;
  final sameLength = durationDiff <= math.max(2.0, shorter.durationSec * 0.015);
  final speedLike = best.scale != 1 &&
      best.coverage >= (bestByScale[1] ?? 0) + 0.15 &&
      best.offset.abs() <= math.max(5.0, longer.durationSec * 0.03);
  final kind = best.coverage < 0.72
      ? DuplicateKind.suspected
      : speedLike
          ? DuplicateKind.speedVariant
          : sameLength
              ? DuplicateKind.sameContent
              : DuplicateKind.contained;
  return DuplicateMatch(
    shorter: shorter,
    longer: longer,
    kind: kind,
    coverage: best.coverage,
    matched: best.matched,
    usable: usableShort.length,
    span: best.span,
    offsetSec: best.offset,
    scale: best.scale,
    meanDistance: best.mean,
  );
}

/// Compare two fingerprints. Null when the evidence does not reach
/// the suspected bar. Pure: unit-tested with synthetic fingerprints
/// and validated against re-encoded / trimmed / extended variants.
DuplicateMatch? matchFingerprints(VideoFingerprint a, VideoFingerprint b) {
  final evidence = bestDuplicateEvidence(a, b);
  if (evidence == null) return null;
  if (evidence.kind == DuplicateKind.exactFile) return evidence;
  final minMatched = evidence.usable <= 6 ? 3 : 4;
  if (evidence.matched < minMatched ||
      evidence.coverage < 0.5 ||
      evidence.span < 0.45 ||
      evidence.meanDistance > 18) {
    return null;
  }
  return evidence;
}

/// A pair worth verifying with aligned extraction, or reporting as
/// suspected when verification is impossible (the earlier file is
/// gone). Weaker than [matchFingerprints], still far above chance:
/// several frames matching at one consistent offset across most of
/// the shorter video's timeline.
DuplicateMatch? duplicateCandidate(VideoFingerprint a, VideoFingerprint b) {
  final evidence = bestDuplicateEvidence(a, b);
  if (evidence == null) return null;
  if (evidence.matched < 3 ||
      evidence.coverage < 0.3 ||
      evidence.span < 0.4 ||
      evidence.meanDistance > 18) {
    return null;
  }
  return evidence.coverage < 0.72
      ? evidence.withKind(DuplicateKind.suspected)
      : evidence;
}

/// Score exactly-aligned frame pairs from verification extraction:
/// [shortSamples] and [longSamples] are index-aligned (same content
/// time in each video), nulls are failed extractions.
({int matched, int attempted, double coverage, double meanDistance})
    scoreAlignedSamples(
        List<FrameSample> shortSamples, List<FrameSample?> longSamples) {
  var matched = 0;
  var attempted = 0;
  var distSum = 0;
  for (var i = 0; i < shortSamples.length && i < longSamples.length; i++) {
    final other = longSamples[i];
    if (other == null || other.weak) continue;
    attempted++;
    final dist = hammingHex(shortSamples[i].hash, other.hash);
    if (_framesMatch(shortSamples[i], other, dist)) {
      matched++;
      distSum += dist;
    }
  }
  return (
    matched: matched,
    attempted: attempted,
    coverage: attempted == 0 ? 0 : matched / attempted,
    meanDistance: matched == 0 ? 128 : distSum / matched,
  );
}

String duplicatePairKey(VideoFingerprint a, VideoFingerprint b) {
  final keys = [a.contentSignature, b.contentSignature]..sort();
  return keys.join('~');
}

/// The same file moved/renamed: identical bytes and mtime, old path
/// gone. That is not a new duplicate to warn about; the record just
/// follows the file. A re-downloaded copy has a fresh mtime and is
/// reported as seen before.
bool isMovedCopy(VideoFingerprint current, VideoFingerprint history) =>
    current.path != history.path &&
    current.size == history.size &&
    current.size > 0 &&
    current.mtimeMs == history.mtimeMs &&
    current.quickHash.isNotEmpty &&
    current.quickHash == history.quickHash;

class DuplicateGroup {
  const DuplicateGroup({
    required this.records,
    required this.matches,
    required this.keepPath,
    required this.suggestedDeletePaths,
  });

  final List<VideoFingerprint> records;
  final List<DuplicateMatch> matches;

  /// The copy worth keeping (longest, then best quality).
  final String keepPath;

  /// Pre-selected for deletion: confirmed duplicates only, and
  /// never a copy whose quality is clearly better than the keeper.
  final Set<String> suggestedDeletePaths;

  bool get confirmed => matches.any((m) => m.confirmed);
}

/// Group current-folder records by duplicate edges (connected
/// components of two or more).
List<DuplicateGroup> groupDuplicates(
  List<VideoFingerprint> records, {
  Set<String> ignoredPairs = const {},
  List<DuplicateMatch> extraMatches = const [],
}) {
  final matches = <DuplicateMatch>[];
  for (var i = 0; i < records.length; i++) {
    for (var j = i + 1; j < records.length; j++) {
      if (ignoredPairs.contains(duplicatePairKey(records[i], records[j]))) {
        continue;
      }
      final match = matchFingerprints(records[i], records[j]);
      if (match != null) matches.add(match);
    }
  }
  // Verified candidate pairs (aligned extraction) join the grid
  // matches; a verified edge replaces a weaker grid edge.
  for (final extra in extraMatches) {
    if (ignoredPairs.contains(duplicatePairKey(extra.shorter, extra.longer))) {
      continue;
    }
    matches.removeWhere((m) => {m.shorter.path, m.longer.path}
        .containsAll([extra.shorter.path, extra.longer.path]));
    matches.add(extra);
  }
  final parent = {for (final r in records) r.path: r.path};
  String find(String p) {
    var root = p;
    while (parent[root] != root) {
      root = parent[root]!;
    }
    while (parent[p] != root) {
      final next = parent[p]!;
      parent[p] = root;
      p = next;
    }
    return root;
  }

  for (final m in matches) {
    parent[find(m.shorter.path)] = find(m.longer.path);
  }
  final byRoot = <String, List<VideoFingerprint>>{};
  for (final r in records) {
    byRoot.putIfAbsent(find(r.path), () => []).add(r);
  }
  final groups = <DuplicateGroup>[];
  for (final members in byRoot.values) {
    if (members.length < 2) continue;
    final paths = members.map((r) => r.path).toSet();
    final groupMatches = matches
        .where((m) =>
            paths.contains(m.shorter.path) && paths.contains(m.longer.path))
        .toList();
    // Keeper: longest first (a contained shorter cut is redundant),
    // then resolution, then bitrate.
    final sorted = [...members]..sort((a, b) {
        final byDuration = b.durationSec.compareTo(a.durationSec);
        if ((a.durationSec - b.durationSec).abs() >
            math.max(2.0, a.durationSec * 0.015)) {
          return byDuration;
        }
        final byPixels = b.pixels.compareTo(a.pixels);
        if (byPixels != 0) return byPixels;
        return b.bitrate.compareTo(a.bitrate);
      });
    final keep = sorted.first;
    final suggested = <String>{};
    for (final member in members) {
      if (member.path == keep.path) continue;
      final edge = groupMatches.where(
          (m) => m.shorter.path == member.path || m.longer.path == member.path);
      if (!edge.any((m) => m.confirmed)) continue;
      // Never pre-select a clearly better-quality copy: a 4K short
      // cut is not redundant next to a 480p long cut.
      final betterQuality =
          (keep.pixels > 0 && member.pixels >= keep.pixels * 1.8) ||
              (member.pixels >= keep.pixels &&
                  keep.bitrate > 0 &&
                  member.bitrate >= keep.bitrate * 2.5);
      if (!betterQuality) suggested.add(member.path);
    }
    members.sort((a, b) => b.durationSec.compareTo(a.durationSec));
    groups.add(DuplicateGroup(
      records: members,
      matches: groupMatches,
      keepPath: keep.path,
      suggestedDeletePaths: suggested,
    ));
  }
  groups.sort((a, b) => b.records.length.compareTo(a.records.length));
  return groups;
}

/// Sampled-bytes hash (head/middle/tail) for exact-file detection.
Future<String> quickFileHash(String path, int size) async {
  if (size <= 0) return '';
  final file = File(path);
  final raf = await file.open();
  try {
    const chunk = 256 * 1024;
    final starts = <int>{
      0,
      math.max(0, size ~/ 2 - chunk ~/ 2),
      math.max(0, size - chunk),
    };
    var h1 = 0xcbf29ce484222325;
    var h2 = 5381;
    for (final start in starts) {
      await raf.setPosition(start);
      final bytes = await raf.read(math.min(chunk, size - start));
      for (final byte in bytes) {
        h1 ^= byte;
        h1 *= 0x100000001b3;
        h2 = ((h2 << 5) + h2) ^ byte;
      }
    }
    return '${_hex64(h1)}${_hex64(h2)}';
  } finally {
    await raf.close();
  }
}

/// Remembered fingerprints from earlier scans.
class FingerprintHistory {
  FingerprintHistory({List<VideoFingerprint>? records, Set<String>? ignored})
      : records = records ?? [],
        ignoredPairs = ignored ?? {};

  final List<VideoFingerprint> records;
  final Set<String> ignoredPairs;

  static const maxRecords = 3000;
  static const maxBytes = 16 * 1024 * 1024;

  String encode() => jsonEncode({
        'v': 1,
        'records': [for (final r in records) r.toJson()],
        'ignored': ignoredPairs.toList(),
      });

  int get encodedBytes => utf8.encode(encode()).length;

  static FingerprintHistory decode(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return FingerprintHistory();
    final records = <VideoFingerprint>[];
    final rawRecords = decoded['records'];
    if (rawRecords is List) {
      for (final r in rawRecords) {
        final record = VideoFingerprint.fromJson(r);
        if (record != null) records.add(record);
      }
    }
    final ignored = <String>{};
    final rawIgnored = decoded['ignored'];
    if (rawIgnored is List) {
      ignored.addAll(rawIgnored.whereType<String>());
    }
    return FingerprintHistory(records: records, ignored: ignored);
  }

  VideoFingerprint? byPath(String path) {
    for (final r in records) {
      if (r.path == path) return r;
    }
    return null;
  }

  /// Insert/replace a record, following moved files so a rename
  /// does not leave a ghost record that later warns about itself.
  void upsert(VideoFingerprint record) {
    var merged = record;
    for (final r in records) {
      if (r.path == record.path ||
          (isMovedCopy(record, r) && !File(r.path).existsSync())) {
        merged = record.copyWith(firstSeenMs: r.effectiveFirstSeenMs);
        break;
      }
    }
    records.removeWhere((r) =>
        r.path == record.path ||
        (isMovedCopy(record, r) && !File(r.path).existsSync()));
    records.add(merged);
  }

  void removeRecord(String path) => records.removeWhere((r) => r.path == path);

  /// Keep the history file small: oldest-seen records go first,
  /// records from the scan in progress are never pruned.
  void prune({Set<String> protectPaths = const {}}) {
    records.sort((a, b) => a.lastSeenMs.compareTo(b.lastSeenMs));
    while (records.length > maxRecords || encodedBytes > maxBytes) {
      final index = records.indexWhere((r) => !protectPaths.contains(r.path));
      if (index < 0) break;
      records.removeAt(index);
    }
  }

  static Future<File> _file() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/wmp_fingerprints_v1.json');
  }

  /// Load history; a corrupt file is moved aside, never silently
  /// treated as "nothing was ever scanned".
  static Future<({FingerprintHistory history, String? error})> load() async {
    try {
      final file = await _file();
      if (!await file.exists()) {
        return (history: FingerprintHistory(), error: null);
      }
      return (history: decode(await file.readAsString()), error: null);
    } catch (e) {
      try {
        final file = await _file();
        await file.rename('${file.path}.bak');
      } catch (e, st) {
        CrashLog.recordCaught('duplicate_check.dart:899', e, st);
      }
      return (
        history: FingerprintHistory(),
        error: tr('之前的指紋紀錄讀取失敗，已備份為 .bak 並重新開始'),
      );
    }
  }

  Future<void> save({Set<String> protectPaths = const {}}) async {
    prune(protectPaths: protectPaths);
    final file = await _file();
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(encode(), flush: true);
    await tmp.rename(file.path);
  }
}

class FingerprintScanOutcome {
  const FingerprintScanOutcome({this.record, this.error});
  final VideoFingerprint? record;
  final String? error;
}

/// Extracts one video's fingerprint with a throwaway libmpv player:
/// seek to each sample time, screenshot-raw the decoded frame
/// (downscaled by a video filter first), hash it. The main playback
/// path is never touched.
class FingerprintScanner {
  Future<({Player player, NativePlayer platform, double duration})?> _open(
      String path, bool Function() isCancelled,
      {int scaleSize = 160}) async {
    Player? player;
    try {
      player = Player(
        configuration: const PlayerConfiguration(
          vo: 'null',
          bufferSize: 8 * 1024 * 1024,
        ),
      );
      final platform = player.platform;
      if (platform is! NativePlayer) {
        await player.dispose();
        return null;
      }
      Future<void> opt(String k, String v) async {
        try {
          await platform
              .setProperty(k, v)
              .timeout(const Duration(milliseconds: 800));
        } catch (e, st) {
          CrashLog.recordCaught('duplicate_check.dart:948', e, st);
        }
      }

      await opt('ao', 'null');
      await opt('aid', 'no');
      await opt('sid', 'no');
      await opt('sub-visibility', 'no');
      // Copy-back hardware decode: frames land in system memory so
      // screenshot-raw can read them, without full software decode.
      await opt('hwdec', 'auto-copy');
      await opt('hr-seek', 'yes');
      await opt('vd-lavc-skiploopfilter', 'all');
      await player
          .open(Media(path), play: false)
          .timeout(const Duration(seconds: 10));

      var duration = 0.0;
      for (var i = 0; i < 40; i++) {
        duration = player.state.duration.inMilliseconds / 1000;
        if (duration > 0) break;
        if (isCancelled()) break;
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      if (duration <= 0) {
        await player.dispose();
        return null;
      }
      // Downscale in the filter chain so screenshots are small even
      // for 4K sources. If the filter cannot run, full-size
      // screenshots still work (decoded with a target size below).
      await opt('vf',
          'lavfi=[scale=$scaleSize:$scaleSize:force_original_aspect_ratio=decrease]');
      return (player: player, platform: platform, duration: duration);
    } catch (e, st) {
      CrashLog.recordCaught('duplicate_check.dart:981', e, st);
      try {
        await player?.dispose().timeout(const Duration(seconds: 2));
      } catch (e, st) {
        CrashLog.recordCaught('duplicate_check.dart:984', e, st);
      }
      return null;
    }
  }

  Future<FingerprintScanOutcome> scanFile(
    String path, {
    required bool Function() isCancelled,
    void Function(int done, int total)? onSample,
  }) async {
    final file = File(path);
    final stat = await file.stat();
    final quick = await quickFileHash(path, stat.size).catchError((e, st) {
      CrashLog.recordCaught('duplicate_check.dart:996', e, st);
      return '';
    });
    final opened = await _open(path, isCancelled);
    if (opened == null) {
      return FingerprintScanOutcome(
          error: isCancelled() ? 'cancelled' : tr('讀不到影片或播放核心不支援擷取'));
    }
    final player = opened.player;
    try {
      final duration = opened.duration;
      final times = fingerprintSampleTimes(duration);
      final samples = <FrameSample>[];
      var failures = 0;
      for (var i = 0; i < times.length; i++) {
        if (isCancelled()) {
          return const FingerprintScanOutcome(error: 'cancelled');
        }
        final sample = await _sampleAt(player, opened.platform, times[i]);
        if (sample == null) {
          failures++;
          // A format the decoder cannot screenshot at all should
          // fail fast, not burn a seek timeout per sample.
          if (samples.isEmpty && failures >= 5) break;
          if (i >= 10 && failures > (i + 1) ~/ 2) break;
        } else {
          samples.add(sample);
        }
        onSample?.call(i + 1, times.length);
      }

      var width = player.state.videoParams.dw ?? 0;
      var height = player.state.videoParams.dh ?? 0;
      if (width <= 0 || height <= 0) {
        for (final track in player.state.tracks.video) {
          if ((track.h ?? 0) > 0) {
            width = track.w ?? width;
            height = track.h!;
            break;
          }
        }
      }
      final now = DateTime.now().millisecondsSinceEpoch;
      final record = VideoFingerprint(
        path: path,
        name: path.split(RegExp(r'[/\\]')).last,
        size: stat.size,
        mtimeMs: stat.modified.millisecondsSinceEpoch,
        durationSec: duration,
        width: width,
        height: height,
        lastSeenMs: now,
        firstSeenMs: now,
        quickHash: quick,
        samples: samples,
      );
      if (samples.isEmpty && quick.isEmpty) {
        return FingerprintScanOutcome(error: tr('無法擷取畫面指紋'));
      }
      return FingerprintScanOutcome(
        record: record,
        error: record.usable.length < 4 ? tr('可用畫面太少（太暗或擷取失敗）') : null,
      );
    } catch (e) {
      return FingerprintScanOutcome(error: trf('擷取失敗：{0}', [e]));
    } finally {
      try {
        await player.dispose().timeout(const Duration(seconds: 2));
      } catch (e, st) {
        CrashLog.recordCaught('duplicate_check.dart:1062', e, st);
      }
    }
  }

  /// Extract frames at exact times, for verifying a candidate pair
  /// at aligned content times. Index-aligned with [times]; null
  /// where extraction failed or the time is outside the video.
  Future<List<FrameSample?>> extractAtTimes(
    String path,
    List<double> times, {
    required bool Function() isCancelled,
  }) async {
    final opened = await _open(path, isCancelled);
    if (opened == null) return List.filled(times.length, null);
    try {
      final out = <FrameSample?>[];
      for (final t in times) {
        if (isCancelled() || t < 0 || t >= opened.duration - 0.2) {
          out.add(null);
          continue;
        }
        out.add(await _sampleAt(opened.player, opened.platform, t));
      }
      return out;
    } finally {
      try {
        await opened.player.dispose().timeout(const Duration(seconds: 2));
      } catch (e, st) {
        CrashLog.recordCaught('duplicate_check.dart:1089', e, st);
      }
    }
  }

  /// Extract frames at fractions of the duration (0..1), at a
  /// larger scale than fingerprinting, for black-bar detection and
  /// preview. Returns the video's duration/dimensions with the
  /// frames (index-aligned, null where extraction failed).
  Future<
      ({
        double duration,
        int width,
        int height,
        List<({Uint8List jpeg, int width, int height, Uint8List rgba})?> frames
      })?> extractFramesAtFractions(
    String path,
    List<double> fractions, {
    required bool Function() isCancelled,
    int scaleSize = 384,
  }) async {
    final opened = await _open(path, isCancelled, scaleSize: scaleSize);
    if (opened == null) return null;
    try {
      var width = opened.player.state.videoParams.dw ?? 0;
      var height = opened.player.state.videoParams.dh ?? 0;
      if (width <= 0 || height <= 0) {
        for (final track in opened.player.state.tracks.video) {
          if ((track.h ?? 0) > 0) {
            width = track.w ?? width;
            height = track.h!;
            break;
          }
        }
      }
      final frames =
          <({Uint8List jpeg, int width, int height, Uint8List rgba})?>[];
      for (final fraction in fractions) {
        final t = fraction * opened.duration;
        if (isCancelled() || t < 0 || t >= opened.duration - 0.2) {
          frames.add(null);
          continue;
        }
        frames
            .add(await _frameAt(opened.player, opened.platform, t, scaleSize));
      }
      return (
        duration: opened.duration,
        width: width,
        height: height,
        frames: frames
      );
    } finally {
      try {
        await opened.player.dispose().timeout(const Duration(seconds: 2));
      } catch (e, st) {
        CrashLog.recordCaught('duplicate_check.dart:1143', e, st);
      }
    }
  }

  Future<FrameSample?> _sampleAt(
      Player player, NativePlayer platform, double t) async {
    final frame = await _frameAt(player, platform, t, 160);
    if (frame == null) return null;
    return frameSampleFromRgba(t, frame.width, frame.height, frame.rgba);
  }

  Future<({Uint8List jpeg, int width, int height, Uint8List rgba})?> _frameAt(
      Player player, NativePlayer platform, double t, int scaleSize) async {
    try {
      await player
          .seek(Duration(milliseconds: (t * 1000).round()))
          .timeout(const Duration(seconds: 3));
      // Wait until the seek actually landed before screenshotting,
      // otherwise the previous frame gets measured at this time.
      for (var i = 0; i < 40; i++) {
        String seeking = 'yes';
        double pos = -1;
        try {
          seeking = await platform
              .getProperty('seeking')
              .timeout(const Duration(milliseconds: 500));
          pos = double.tryParse(await platform
                  .getProperty('time-pos')
                  .timeout(const Duration(milliseconds: 500))) ??
              -1;
        } catch (e, st) {
          CrashLog.recordCaught('duplicate_check.dart:1173', e, st);
        }
        if (seeking == 'no' && (pos - t).abs() <= 1.0) break;
        await Future<void>.delayed(const Duration(milliseconds: 75));
      }
      var bytes = await player
          .screenshot(format: 'image/jpeg')
          .timeout(const Duration(seconds: 4));
      if (bytes == null || bytes.isEmpty) {
        // Paused seek sometimes has no frame ready until playback
        // runs briefly.
        await player.play();
        await Future<void>.delayed(const Duration(milliseconds: 180));
        await player.pause();
        bytes = await player
            .screenshot(format: 'image/jpeg')
            .timeout(const Duration(seconds: 4));
      }
      if (bytes == null || bytes.isEmpty) return null;
      final codec = await ui.instantiateImageCodec(bytes,
          targetWidth: scaleSize, targetHeight: scaleSize);
      try {
        final frame = await codec.getNextFrame();
        try {
          final data =
              await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
          if (data == null) return null;
          return (
            jpeg: bytes,
            width: frame.image.width,
            height: frame.image.height,
            rgba: data.buffer.asUint8List(),
          );
        } finally {
          frame.image.dispose();
        }
      } finally {
        codec.dispose();
      }
    } catch (e, st) {
      CrashLog.recordCaught('duplicate_check.dart:1211', e, st);
      return null;
    }
  }
}
