/// Real per-file metadata probing + cache (see VideoMeta doc).
/// Depends on crash log + l10n; used by library/history/settings/
/// crop/duplicate. Never imports pages (breaks the old main.dart
/// import cycle).
library;

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../crash_log.dart';
import '../l10n.dart';
import '../open_coordinator.dart';
import '../open_request.dart';
import '../settings_store.dart';

/// paused media_kit player and cached in SharedPreferences keyed by
/// path+mtime+size. Failures show nothing; values are never invented.
///
/// The primary source is mpv's demuxer track-list (demux-w/h/fps,
/// exposed by media_kit as state.tracks): it is available as soon as
/// the file opens, with no video output, decoder, or surface.
/// videoParams / estimated-vf-fps are fallbacks only: they need a VO
/// and a decoded frame, which a paused probe player does not have.
/// Relying on them alone left resolution/fps empty on cards, and the
/// resulting duration-only result was then persisted as a permanent
/// cache hit, so the fields could never appear later either.
class VideoMeta {
  const VideoMeta({this.durationSec, this.width, this.height, this.fps});
  final int? durationSec;
  final int? width;
  final int? height;
  final double? fps;

  bool get hasAny => durationSec != null || height != null || fps != null;

  /// Only complete results may be persisted; a partial result cached
  /// as a hit would block re-probing for the missing fields forever.
  bool get isComplete =>
      durationSec != null && width != null && height != null && fps != null;

  /// Merge probe sources, track-list first. Non-positive = missing.
  factory VideoMeta.fromSources({
    int? durationSec,
    int? trackWidth,
    int? trackHeight,
    int? trackRotate,
    double? trackFps,
    int? paramsWidth,
    int? paramsHeight,
    double? containerFps,
    double? estimatedFps,
  }) {
    int? pos(int? v) => (v != null && v > 0) ? v : null;
    double? posF(double? v) => (v != null && v > 0) ? v : null;
    var w = pos(trackWidth) ?? pos(paramsWidth);
    var h = pos(trackHeight) ?? pos(paramsHeight);
    // Coded size vs display size for rotated (phone) video.
    if (w != null && h != null && (trackRotate == 90 || trackRotate == 270)) {
      final t = w;
      w = h;
      h = t;
    }
    return VideoMeta(
      durationSec: pos(durationSec),
      width: w,
      height: h,
      fps: posF(trackFps) ?? posF(containerFps) ?? posF(estimatedFps),
    );
  }
}

/// Resolution/fps chip label like `1080p@60`; null when there is
/// nothing real to show (never invent a spec).
String? resolutionFpsLabel(VideoMeta? meta,
    {required bool showResolution, required bool showFramerate}) {
  final res =
      (showResolution && meta?.height != null) ? '${meta!.height}p' : null;
  final fps = (showFramerate && meta?.fps != null) ? meta!.fps!.round() : null;
  if (res != null && fps != null) return '$res@$fps';
  if (res != null) return res;
  if (fps != null) return '${fps}fps';
  return null;
}

/// Small metadata chip shown on video/folder cards.
class MetaChip extends StatelessWidget {
  const MetaChip(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: scheme.outlineVariant, width: 0.6),
      ),
      child: Text(text,
          style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w500,
              color: scheme.onSurfaceVariant)),
    );
  }
}

class MetaProbe {
  static final _cache = <String, VideoMeta>{};
  static final _durationByPath = <String, int>{};
  static final _futures = <String, Future<VideoMeta?>>{};
  static final _failedAt = <String, DateTime>{};
  static final _retryAt = <String, DateTime>{};
  static bool _loaded = false;
  static bool _suspended = false;
  static bool get suspended => _suspended || PlayerActivity.isActive;
  static final List<void Function()> _waiters = [];

  /// Demuxer-only probing is cheap; two at a time keeps a slow file
  /// from stalling every card behind it.
  static int _active = 0;
  static const _maxConcurrent = 2;

  /// A failed probe is retried after this, not cached forever and
  /// not retried on every rebuild.
  static const _retryCooldown = Duration(minutes: 5);

  // V2: the V1 cache may hold duration-only entries persisted by the
  // old probe; ignoring it forces one clean re-probe per file.
  // V3: V2 probes ran with vid=no, which left resolution/fps empty
  // on device; ignore any V2 entries and re-probe cleanly.
  static const _cacheKey = 'videoMetaCacheV3';

  /// Visible probe diagnostics (settings > about). Never silent:
  /// the last probe outcome is always readable on device.
  static String lastDiagnostic = tr('尚未探測');
  static int diagComplete = 0;
  static int diagPartial = 0;
  static int diagFailed = 0;

  /// Decode persisted cache lines, keeping complete entries only.
  /// Partial lines are dropped so those files get re-probed.
  static Map<String, VideoMeta> decodeCache(String raw) {
    final out = <String, VideoMeta>{};
    for (final line in raw.split('\n')) {
      final f = line.split('|');
      if (f.length != 7) continue;
      final meta = VideoMeta(
        durationSec: int.tryParse(f[3]),
        width: int.tryParse(f[4]),
        height: int.tryParse(f[5]),
        fps: double.tryParse(f[6]),
      );
      if (!meta.isComplete) continue;
      out['${f[0]}|${f[1]}|${f[2]}'] = meta;
    }
    return out;
  }

  /// Encode complete entries only, capped at the newest 500.
  static String encodeCache(Map<String, VideoMeta> cache) {
    final entries = cache.entries.where((e) => e.value.isComplete).toList();
    final capped =
        entries.length > 500 ? entries.sublist(entries.length - 500) : entries;
    return capped
        .map((e) =>
            '${e.key}|${e.value.durationSec}|${e.value.width}|${e.value.height}|${e.value.fps}')
        .join('\n');
  }

  static void ensureLoaded(SettingsStore settings) {
    if (_loaded) return;
    _loaded = true;
    PlayerActivity.active.addListener(() {
      if (!PlayerActivity.isActive) _wakeWaiters();
    });
    _cache.addAll(decodeCache(settings.stringOf(_cacheKey, '')));
    for (final e in _cache.entries) {
      final path = e.key.split('|').first;
      if (e.value.durationSec != null) {
        _durationByPath[path] = e.value.durationSec!;
      }
    }
  }

  /// Cached duration for sorting; null when not probed yet.
  static int? cachedDuration(String path) => _durationByPath[path];

  static Future<void> _acquire() async {
    if (!suspended && _active < _maxConcurrent) {
      _active++;
      return;
    }
    final completer = Completer<void>();
    _waiters.add(completer.complete);
    // The slot is reserved by _wakeWaiters before completing us.
    await completer.future;
  }

  static void _wakeWaiters() {
    while (!suspended && _active < _maxConcurrent && _waiters.isNotEmpty) {
      _active++;
      _waiters.removeAt(0)();
    }
  }

  static void _release() {
    _active--;
    _wakeWaiters();
  }

  /// Pause probing while the player is open so it never competes
  /// with playback for decoder resources.
  static void setSuspended(bool value) {
    _suspended = value;
    if (!value) _wakeWaiters();
  }

  static Future<VideoMeta?> get(SettingsStore settings, String path) {
    ensureLoaded(settings);
    final existing = _futures[path];
    if (existing != null) {
      final retryAt = _retryAt[path];
      if (retryAt == null || DateTime.now().isBefore(retryAt)) {
        return existing;
      }
      // Retry time reached (failed / partial / aborted probe):
      // fall through and probe again instead of serving the stale
      // result for the whole session.
    }
    final future = _probe(settings, path);
    _futures[path] = future;
    return future;
  }

  /// Parse direct mpv track-list sub-properties
  /// (track-list/N/type, demux-w/h/fps/rotate) into meta fields.
  /// Pure and unit-tested; bypasses media_kit state parsing.
  static ({int? w, int? h, double? fps, int? rotate}) parseTrackProps(
      Map<String, String> props) {
    final count = int.tryParse(props['count'] ?? '') ?? 0;
    for (var i = 0; i < count; i++) {
      if (props['$i/type'] != 'video') continue;
      if (props['$i/image'] == 'yes') continue;
      final h = int.tryParse(props['$i/demux-h'] ?? '');
      if (h == null || h <= 0) continue;
      return (
        w: int.tryParse(props['$i/demux-w'] ?? ''),
        h: h,
        fps: double.tryParse(props['$i/demux-fps'] ?? ''),
        rotate: int.tryParse(props['$i/demux-rotate'] ?? ''),
      );
    }
    return (w: null, h: null, fps: null, rotate: null);
  }

  static Future<Map<String, String>> _readTrackProps(
      NativePlayer platform) async {
    final props = <String, String>{};
    Future<String> get(String name) async {
      try {
        return await platform
            .getProperty(name)
            .timeout(const Duration(milliseconds: 800));
      } catch (e, st) {
        CrashLog.recordCaught('main.dart:1712', e, st);
        return '';
      }
    }

    props['count'] = await get('track-list/count');
    final count = int.tryParse(props['count']!) ?? 0;
    for (var i = 0; i < count && i < 16; i++) {
      for (final field in [
        'type',
        'image',
        'demux-w',
        'demux-h',
        'demux-fps',
        'demux-rotate'
      ]) {
        props['$i/$field'] = await get('track-list/$i/$field');
      }
    }
    return props;
  }

  static VideoTrack? _videoTrack(Player player) {
    final tracks = player.state.tracks.video
        .where((t) => t.id != 'no' && t.id != 'auto' && t.image != true)
        .toList();
    for (final t in tracks) {
      if ((t.h ?? 0) > 0) return t;
    }
    return tracks.firstOrNull;
  }

  static Future<double?> _fpsProperty(
      NativePlayer platform, String name) async {
    try {
      final v = double.tryParse(await platform
          .getProperty(name)
          .timeout(const Duration(milliseconds: 800)));
      return (v != null && v > 0) ? v : null;
    } catch (e, st) {
      CrashLog.recordCaught('main.dart:1751', e, st);
      return null;
    }
  }

  static Future<void> _setProp(
      NativePlayer platform, String name, String value) async {
    try {
      await platform
          .setProperty(name, value)
          .timeout(const Duration(milliseconds: 800));
    } catch (e, st) {
      CrashLog.recordCaught('main.dart:1762', e, st);
    }
  }

  static Future<VideoMeta?> _probe(SettingsStore settings, String path) async {
    try {
      final stat = await File(path).stat();
      final key = '$path|${stat.modified.millisecondsSinceEpoch}|${stat.size}';
      final hit = _cache[key];
      if (hit != null) return hit;
      await _acquire();
      try {
        final player = Player(
          configuration: const PlayerConfiguration(
            vo: 'null',
            bufferSize: 4 * 1024 * 1024,
          ),
        );
        try {
          final platform = player.platform;
          if (platform is NativePlayer) {
            // vo/ao null + software decode only. Do NOT set vid=no:
            // with no video track selected, container-fps and
            // video-params stay empty and cards showed duration
            // only on device (preview.23).
            await _setProp(platform, 'ao', 'null');
            await _setProp(platform, 'hwdec', 'no');
          }
          final isAudio = isAudioSource(path);
          await player
              .open(Media(path), play: false)
              .timeout(const Duration(seconds: 8));
          // Poll direct track-list sub-properties (bypasses
          // media_kit state parsing) plus state as a second source.
          ({int? w, int? h, double? fps, int? rotate}) trackProps =
              (w: null, h: null, fps: null, rotate: null);
          for (var i = 0; i < 20; i++) {
            // Player opened while probing: abandon quickly so the
            // probe player never fights playback for the decoder.
            // Not a failure — retry shortly after returning.
            if (suspended && i > 1) {
              _retryAt[path] = DateTime.now().add(const Duration(seconds: 15));
              return null;
            }
            if (platform is NativePlayer && !isAudio) {
              trackProps = parseTrackProps(await _readTrackProps(platform));
            }
            // Audio has no video track: duration alone is ready.
            // Waiting for track props (preview.28, audio newly in
            // the library) burned the full 4s poll per audio file
            // and kept probe players alive into playback.
            final ready = player.state.duration.inSeconds > 0 &&
                (isAudio ||
                    (trackProps.h ?? 0) > 0 ||
                    (_videoTrack(player)?.h ?? 0) > 0 ||
                    (player.state.videoParams.dh ?? 0) > 0);
            if (ready) break;
            await Future<void>.delayed(const Duration(milliseconds: 200));
          }
          double? containerFps;
          double? estimatedFps;
          int? directW;
          int? directH;
          if (platform is NativePlayer) {
            containerFps = await _fpsProperty(platform, 'container-fps');
            if (containerFps == null) {
              estimatedFps = await _fpsProperty(platform, 'estimated-vf-fps');
            }
            directW = int.tryParse(await platform
                .getProperty('dwidth')
                .timeout(const Duration(milliseconds: 800))
                .catchError((e, st) {
              CrashLog.recordCaught('main.dart:1832', e, st);
              return '';
            }));
            directH = int.tryParse(await platform
                .getProperty('dheight')
                .timeout(const Duration(milliseconds: 800))
                .catchError((e, st) {
              CrashLog.recordCaught('main.dart:1836', e, st);
              return '';
            }));
          }
          final track = _videoTrack(player);
          final v = player.state.videoParams;
          final meta = VideoMeta.fromSources(
            durationSec: player.state.duration.inSeconds,
            trackWidth: trackProps.w ?? track?.w,
            trackHeight: trackProps.h ?? track?.h,
            trackRotate: trackProps.rotate ?? track?.rotate,
            trackFps: trackProps.fps ?? track?.fps,
            paramsWidth: v.dw ?? directW,
            paramsHeight: v.dh ?? directH,
            containerFps: containerFps,
            estimatedFps: estimatedFps,
          );
          lastDiagnostic = trf('時長={0} 解析度={1}x{2} ',
                  [meta.durationSec, meta.width, meta.height]) +
              'fps=${meta.fps} trackList=${trackProps.h} stateTrack=${track?.h} '
                  'params=${v.dh} containerFps=$containerFps';
          debugPrint('[MetaProbe] $lastDiagnostic');
          if (!meta.hasAny) {
            diagFailed++;
            _failedAt[path] = DateTime.now();
            _retryAt[path] = DateTime.now().add(_retryCooldown);
            return null;
          }
          _failedAt.remove(path);
          _retryAt.remove(path);
          if (meta.durationSec != null) {
            _durationByPath[path] = meta.durationSec!;
          }
          if (meta.isComplete) {
            diagComplete++;
            _cache[key] = meta;
            _persist(settings);
          } else {
            diagPartial++;
            if (!isAudio) {
              _retryAt[path] = DateTime.now().add(const Duration(minutes: 2));
            }
          }
          // Partial results are shown for this session but never
          // persisted, so the missing fields get re-probed next launch
          // instead of being blocked by a poisoned cache hit.
          return meta;
        } finally {
          try {
            await player.dispose().timeout(const Duration(seconds: 2));
          } catch (e, st) {
            CrashLog.recordCaught('main.dart:1884', e, st);
          }
        }
      } finally {
        _release();
      }
    } catch (e) {
      diagFailed++;
      lastDiagnostic = trf('探測失敗：{0}', [e]);
      debugPrint('[MetaProbe] $lastDiagnostic');
      _failedAt[path] = DateTime.now();
      _retryAt[path] = DateTime.now().add(_retryCooldown);
      return null;
    }
  }

  static void _persist(SettingsStore settings) {
    settings.setStringSilent(_cacheKey, encodeCache(_cache));
  }
}
