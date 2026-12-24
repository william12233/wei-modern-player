part of 'duplicate_check.dart';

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
        CrashLog.recordCaught('duplicate_scan.dart:95', e, st);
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
          CrashLog.recordCaught('duplicate_scan.dart:144', e, st);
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
      CrashLog.recordCaught('duplicate_scan.dart:177', e, st);
      try {
        await player?.dispose().timeout(const Duration(seconds: 2));
      } catch (e, st) {
        CrashLog.recordCaught('duplicate_scan.dart:180', e, st);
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
      CrashLog.recordCaught('duplicate_scan.dart:192', e, st);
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
        CrashLog.recordCaught('duplicate_scan.dart:258', e, st);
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
        CrashLog.recordCaught('duplicate_scan.dart:285', e, st);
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
        CrashLog.recordCaught('duplicate_scan.dart:339', e, st);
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
          CrashLog.recordCaught('duplicate_scan.dart:369', e, st);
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
      CrashLog.recordCaught('duplicate_scan.dart:407', e, st);
      return null;
    }
  }
}
