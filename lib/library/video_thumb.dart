/// Video/folder thumbnails: cache, multi-timestamp attempts,
/// black-frame rejection, libmpv frame grab pool (Windows local
/// files and remote streams on both platforms; Android local
/// files use the native retriever). Used by
/// library/history/duplicate/remote.
library;

import 'dart:async';
import 'dart:io';

import 'package:fc_native_video_thumbnail/fc_native_video_thumbnail.dart';
import 'package:fc_native_video_thumbnail/fc_native_video_thumbnail_platform_interface.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

import '../crash_log.dart';
import '../l10n.dart';
import '../open_coordinator.dart';
import '../open_request.dart';
import '../remote/webdav_client.dart' show resolveStreamUrl;

/// Thumbnail attempt plan: 3s first (past logos), 1s for clips
/// shorter than 3s, then later points when the frame is probably
/// blank/black. Pure so the plan is unit-tested.
const List<int> thumbAttemptSeconds = [3, 1, 8, 15];

/// A 640x360 JPEG of a black/blank frame compresses to a few KB;
/// real frames are far larger. Below this, try another timestamp.
bool isProbablyBlankThumb(int bytes) => bytes < 6000;

/// Windows thumbnails must come from libmpv frame grabs, never from
/// fc_native_video_thumbnail: its Windows backend asks the Shell
/// thumbnail cache (IThumbnailCache), and because WMP is the
/// registered handler with no thumbnail provider of its own, the
/// Shell hands back the WMP app icon as the "thumbnail" — every
/// video row showed the app icon. Pure for tests.
bool thumbUsesLibmpv({required bool isWindows}) => isWindows;

/// Cache namespace per generation path. v6 on Windows: v5 entries
/// there are app-icon bitmaps saved as thumbnails and must not be
/// served again. Android v5 entries are real frames; keep them.
String thumbCachePrefix({required bool isWindows}) =>
    isWindows ? 'wmp_thumb_v6' : 'wmp_thumb_v5';

/// Folder representative candidates: first video files in the
/// folder's current order (audio never represents a folder that has
/// video), so one unsupported/black first file cannot leave the
/// whole folder without a preview.
List<String> folderThumbCandidates(List<String> paths, {int max = 5}) {
  final videos = paths.where((p) => !isAudioSource(p)).toList();
  final picked = videos.isNotEmpty ? videos : paths;
  return picked.take(max).toList();
}

/// mpvEx-density library rows (user: previous cards were too big).
/// Folder rows: square icon tile + compact text, fixed height.
/// Video/history rows: preview ~37% of a phone screen wide at a
/// true 16:9, so roughly 7-8 rows fit on one phone screen.
const double folderRowHeight = 88;
const double folderTileSize = 68;
const double libraryRowGap = 4;
const double videoRowVerticalPadding = 6;

/// Preview size for a list row of [rowWidth] (inside list padding).
/// Phone row ~328dp -> ~131x74 preview (~37% of a 360dp screen).
Size previewSizeFor(double rowWidth) {
  final width = (rowWidth * 0.40).clamp(120.0, 168.0);
  return Size(width, width * 9 / 16);
}

/// Total video/history row height at [rowWidth], excluding the
/// separator gap. Locked by tests so rows cannot balloon again.
double videoRowHeightFor(double rowWidth) =>
    previewSizeFor(rowWidth).height + videoRowVerticalPadding * 2;

/// Remaining-unwatched badge for a folder, from real watch history
/// only: shown when some (not all) of the folder has been watched,
/// so it never just duplicates the total-count chip. 0 = no badge.
int unwatchedBadgeCount(List<String> paths, Set<String> watched) {
  final seen = paths.where(watched.contains).length;
  final unseen = paths.length - seen;
  return (seen > 0 && unseen > 0) ? unseen : 0;
}

/// Short location shown under a folder name: just the parent folder,
/// never the full path (which repeats the folder name at its end and
/// reads like a debug dump). The full path stays in the long-press
/// remove dialog, where it is the thing being confirmed.
String folderLocationLabel(String dirPath) {
  final parts =
      dirPath.split(RegExp(r'[/\\]')).where((e) => e.isNotEmpty).toList();
  if (parts.length < 2) return '';
  final parent = parts[parts.length - 2];
  // Android internal storage root: /storage/emulated/<userId>/<folder>
  // (0 for the primary user, another id inside Secure Folder).
  if (int.tryParse(parent) != null && parts.contains('emulated')) {
    return tr('內部儲存空間');
  }
  return parent;
}

/// Real video thumbnail, generated natively and cached on disk.
///
/// Failure handling (preview.28 showed missing/black previews):
/// several timestamps are tried, blank frames are rejected by size,
/// partial/empty files are deleted instead of being served as cache
/// hits, failures retry after a cooldown instead of being cached
/// for the whole session, and folder previews fall through to the
/// next candidate file. Diagnostics are visible in Settings > About.
class VideoThumb extends StatefulWidget {
  const VideoThumb(
      {super.key,
      required this.path,
      this.fallbackPaths = const [],
      this.radius = 10,
      this.httpHeaders = const {},
      this.cacheKey});
  final String path;
  final List<String> fallbackPaths;
  final double radius;

  /// Remote stream (http/https [path]): auth headers for the
  /// origin URL, in memory only. The redirect to a signed CDN
  /// URL is resolved at grab time, not when the row is built,
  /// so queued thumbnails never grab through an expired URL.
  final Map<String, String> httpHeaders;

  /// Stable cache identity for remote streams (hashed by the
  /// caller; the signed URL must never become a filename).
  /// Null for local files, whose key derives from path+stat.
  final String? cacheKey;

  static int diagOk = 0;
  static int diagFailed = 0;
  static String lastDiagnostic = tr('尚未生成');

  @override
  State<VideoThumb> createState() => _VideoThumbState();
}

class _VideoThumbState extends State<VideoThumb> {
  static final _cache = <String, String>{};
  static final _inFlight = <String, Future<String?>>{};
  static final _retryAt = <String, DateTime>{};
  static final List<void Function(int)> _waiters = [];
  static final Set<int> _freeSlots = {0, 1};

  /// Two thumbnail slots; on Windows each slot owns a reusable
  /// libmpv player (creating one per thumbnail paid full mpv init
  /// + decoder setup for every row). Idle players are disposed
  /// after 30s so they never hold decoder/memory indefinitely.
  static final List<Player?> _thumbPlayers = [null, null];
  static Timer? _thumbIdleTimer;

  static Future<int> _acquire() async {
    _thumbIdleTimer?.cancel();
    if (_freeSlots.isNotEmpty) {
      final slot = _freeSlots.first;
      _freeSlots.remove(slot);
      return slot;
    }
    final completer = Completer<int>();
    _waiters.add(completer.complete);
    return completer.future;
  }

  static void _release(int slot) {
    if (_waiters.isNotEmpty) {
      _waiters.removeAt(0)(slot);
    } else {
      _freeSlots.add(slot);
      _thumbIdleTimer?.cancel();
      _thumbIdleTimer = Timer(const Duration(seconds: 30), () {
        for (var i = 0; i < _thumbPlayers.length; i++) {
          final player = _thumbPlayers[i];
          _thumbPlayers[i] = null;
          if (player != null) unawaited(player.dispose());
        }
      });
    }
  }

  late Future<String?> _future;

  Future<String?> _resolve() async {
    if (!isAudioSource(widget.path)) {
      final result = await _thumbFor(
        widget.cacheKey ?? widget.path,
        widget.path,
        httpHeaders: widget.httpHeaders,
        cacheKey: widget.cacheKey,
      );
      if (result != null) return result;
    }
    for (final path in widget.fallbackPaths) {
      if (isAudioSource(path)) continue;
      final result = await _thumbFor(path, path);
      if (result != null) return result;
    }
    return null;
  }

  static Future<String?> _thumbFor(String key, String path,
      {Map<String, String> httpHeaders = const {}, String? cacheKey}) {
    final cached = _cache[key];
    if (cached != null) return Future.value(cached);
    final retryAt = _retryAt[key];
    if (retryAt != null && DateTime.now().isBefore(retryAt)) {
      return Future.value(null);
    }
    final existing = _inFlight[key];
    if (existing != null) return existing;
    final future = _generate(path, httpHeaders: httpHeaders, cacheKey: cacheKey)
        .then((result) {
      _inFlight.remove(key);
      if (result != null) _cache[key] = result;
      return result;
    }, onError: (Object e) {
      _inFlight.remove(key);
      VideoThumb.diagFailed++;
      VideoThumb.lastDiagnostic = trf('生成失敗：{0}', [e]);
      _retryAt[key] = DateTime.now().add(const Duration(minutes: 3));
      return null;
    });
    _inFlight[key] = future;
    return future;
  }

  @override
  void initState() {
    super.initState();
    _future = _resolve();
  }

  @override
  void didUpdateWidget(VideoThumb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path ||
        oldWidget.cacheKey != widget.cacheKey ||
        oldWidget.fallbackPaths.length != widget.fallbackPaths.length) {
      _future = _resolve();
    }
  }

  /// Never compete with playback for decoder resources: queued
  /// thumbnails wait until the player closes (library-initiated
  /// playback shares this isolate, so the flag is accurate there).
  /// Cache hits return before this, so already-generated previews
  /// still show instantly.
  static Future<void> _waitForPlayerIdle() async {
    while (PlayerActivity.isActive) {
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
  }

  static Future<String?> _generate(String path,
      {Map<String, String> httpHeaders = const {}, String? cacheKey}) async {
    final retryKey = cacheKey ?? path;
    final dir = await getTemporaryDirectory();
    final isRemote = path.startsWith('http://') || path.startsWith('https://');
    if (isRemote) {
      // Remote stream: libmpv frame grab on both platforms (the
      // native retriever cannot take auth headers / redirects).
      // Resolve the redirect now, inside the slot, so the signed
      // URL is fresh even if this thumbnail queued for a while.
      final fileKey =
          cacheKey ?? path.hashCode.toUnsigned(32).toRadixString(16);
      final dest = '${dir.path}/wmp_remote_thumb_v1_$fileKey.jpg';
      final cached = File(dest);
      if (cached.existsSync() && cached.lengthSync() > 0) return dest;
      await _waitForPlayerIdle();
      final slot = await _acquire();
      try {
        final resolved = await resolveStreamUrl(path, httpHeaders);
        final grabbed = await _grabFrameWithLibmpv(resolved.url, dest, slot,
            httpHeaders: resolved.headers, remote: true);
        if (grabbed == null) {
          VideoThumb.diagFailed++;
          VideoThumb.lastDiagnostic = tr('生成失敗（libmpv 抓幀失敗）');
          _retryAt[retryKey] = DateTime.now().add(const Duration(minutes: 3));
          return null;
        }
        VideoThumb.diagOk++;
        VideoThumb.lastDiagnostic = trf('成功 {0}KB（libmpv）', [grabbed ~/ 1024]);
        _retryAt.remove(retryKey);
        return dest;
      } catch (e) {
        VideoThumb.diagFailed++;
        VideoThumb.lastDiagnostic = trf('生成失敗：{0}', [e]);
        _retryAt[retryKey] = DateTime.now().add(const Duration(minutes: 3));
        return null;
      } finally {
        _release(slot);
      }
    }
    // Key includes mtime+size so a replaced file gets a fresh thumb.
    final stat = await File(path).stat();
    final key =
        '${path.hashCode.toUnsigned(32).toRadixString(16)}_${stat.modified.millisecondsSinceEpoch}_${stat.size}';
    final prefix = thumbCachePrefix(isWindows: Platform.isWindows);
    final dest = '${dir.path}/${prefix}_$key.jpg';
    final cached = File(dest);
    if (cached.existsSync() && cached.lengthSync() > 0) return dest;
    await _waitForPlayerIdle();
    final slot = await _acquire();
    try {
      if (thumbUsesLibmpv(isWindows: Platform.isWindows)) {
        final grabbed = await _grabFrameWithLibmpv(path, dest, slot);
        if (grabbed == null) {
          VideoThumb.diagFailed++;
          VideoThumb.lastDiagnostic = tr('生成失敗（libmpv 抓幀失敗）');
          _retryAt[path] = DateTime.now().add(const Duration(minutes: 3));
          return null;
        }
        VideoThumb.diagOk++;
        VideoThumb.lastDiagnostic = trf('成功 {0}KB（libmpv）', [grabbed ~/ 1024]);
        _retryAt.remove(path);
        return dest;
      }
      String? bestFile;
      var bestBytes = 0;
      for (final sec in thumbAttemptSeconds) {
        final attempt = '${dir.path}/${prefix}_${key}_$sec.jpg';
        bool ok;
        try {
          ok = await FcNativeVideoThumbnail()
              .saveThumbnailToFile(
                srcFile: path,
                destFile: attempt,
                width: 640,
                height: 360,
                quality: 92,
                at: FcVideoThumbnailTime(sec, FcVideoThumbnailTimeUnit.seconds),
              )
              .timeout(const Duration(seconds: 8));
        } catch (e, st) {
          CrashLog.recordCaught('main.dart:821', e, st);
          ok = false;
        }
        final file = File(attempt);
        final bytes = (ok && file.existsSync()) ? file.lengthSync() : 0;
        if (bytes <= 0) {
          // Partial/empty output must never become a cache hit.
          try {
            if (file.existsSync()) file.deleteSync();
          } catch (e, st) {
            CrashLog.recordCaught('main.dart:830', e, st);
          }
          // 3s failing may be a short clip (try 1s); failing at 1s
          // too means the retriever cannot read this format at all,
          // so later timestamps would only waste decoder time.
          if (sec == 1) break;
          continue;
        }
        if (bytes > bestBytes) {
          if (bestFile != null) {
            try {
              File(bestFile).deleteSync();
            } catch (e, st) {
              CrashLog.recordCaught('main.dart:841', e, st);
            }
          }
          bestFile = attempt;
          bestBytes = bytes;
        } else {
          try {
            file.deleteSync();
          } catch (e, st) {
            CrashLog.recordCaught('main.dart:848', e, st);
          }
        }
        if (!isProbablyBlankThumb(bestBytes)) break;
      }
      if (bestFile == null) {
        VideoThumb.diagFailed++;
        VideoThumb.lastDiagnostic = tr('生成失敗（格式不支援或無權限）');
        _retryAt[path] = DateTime.now().add(const Duration(minutes: 3));
        return null;
      }
      try {
        File(bestFile).renameSync(dest);
      } catch (e, st) {
        CrashLog.recordCaught('main.dart:860', e, st);
        return bestFile;
      }
      VideoThumb.diagOk++;
      VideoThumb.lastDiagnostic = trf('成功 {0}KB', [bestBytes ~/ 1024]);
      _retryAt.remove(path);
      return dest;
    } catch (e) {
      VideoThumb.diagFailed++;
      VideoThumb.lastDiagnostic = trf('生成失敗：{0}', [e]);
      _retryAt[path] = DateTime.now().add(const Duration(minutes: 3));
      return null;
    } finally {
      _release(slot);
    }
  }

  /// Real-frame thumbnail via a throwaway libmpv player (same
  /// proven pattern as the duplicate fingerprint scanner):
  /// vo/ao null, copy-back hwdec so frames are in system memory,
  /// vf downscale to fit 640x360 keeping aspect, seek + screenshot.
  /// Windows local files and remote streams (both platforms,
  /// [remote] widens timeouts for network latency and enables
  /// the seekable cache so multi-timestamp attempts do not
  /// re-download). Returns bytes written, or null. Never falls
  /// back to the Shell icon. Playback is never touched; caller
  /// holds the thumb slot and has already waited for the player
  /// to close.
  static Future<int?> _grabFrameWithLibmpv(String path, String dest, int slot,
      {Map<String, String> httpHeaders = const {}, bool remote = false}) async {
    Player? player;
    try {
      player = _thumbPlayers[slot];
      final fresh = player == null;
      player ??= Player(
        configuration: const PlayerConfiguration(
          vo: 'null',
          bufferSize: 8 * 1024 * 1024,
        ),
      );
      _thumbPlayers[slot] = player;
      final platform = player.platform;
      if (platform is! NativePlayer) return null;
      Future<void> opt(String k, String v) async {
        try {
          await platform
              .setProperty(k, v)
              .timeout(const Duration(milliseconds: 800));
        } catch (e, st) {
          CrashLog.recordCaught('main.dart:904', e, st);
        }
      }

      if (fresh) {
        await opt('ao', 'null');
        await opt('aid', 'no');
        await opt('sid', 'no');
        await opt('sub-visibility', 'no');
        await opt('hwdec', 'auto-copy');
        await opt('hr-seek', 'yes');
      }
      if (remote) {
        // Seekable cache: attempts at 3s/8s/15s reuse downloaded
        // ranges instead of refetching through the CDN each time.
        await opt('cache', 'yes');
        await opt('demuxer-seekable-cache', 'yes');
        await opt('network-timeout', '15');
      }
      await player
          .open(
              Media(path,
                  httpHeaders: httpHeaders.isEmpty ? null : httpHeaders),
              play: false)
          .timeout(Duration(seconds: remote ? 20 : 10));
      var duration = 0.0;
      for (var i = 0; i < (remote ? 50 : 25); i++) {
        duration = player.state.duration.inMilliseconds / 1000;
        if (duration > 0) break;
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      if (duration <= 0) return null;
      await opt(
          'vf', 'lavfi=[scale=640:360:force_original_aspect_ratio=decrease]');
      List<int>? best;
      for (final sec in thumbAttemptSeconds) {
        if (PlayerActivity.isActive) return null;
        final t = sec < duration ? sec.toDouble() : duration / 2;
        try {
          await player
              .seek(Duration(milliseconds: (t * 1000).round()))
              .timeout(Duration(seconds: remote ? 6 : 3));
        } catch (e, st) {
          CrashLog.recordCaught('main.dart:935', e, st);
          continue;
        }
        for (var i = 0; i < 40; i++) {
          var seeking = 'yes';
          var pos = -1.0;
          try {
            seeking = await platform
                .getProperty('seeking')
                .timeout(const Duration(milliseconds: 500));
            pos = double.tryParse(await platform
                    .getProperty('time-pos')
                    .timeout(const Duration(milliseconds: 500))) ??
                -1;
          } catch (e, st) {
            CrashLog.recordCaught('main.dart:949', e, st);
          }
          if (seeking == 'no' && (pos - t).abs() <= 1.0) break;
          await Future<void>.delayed(const Duration(milliseconds: 75));
        }
        var bytes = await player
            .screenshot(format: 'image/jpeg')
            .timeout(Duration(seconds: remote ? 6 : 4))
            .catchError((e, st) {
          CrashLog.recordCaught('main.dart:956', e, st);
          return null;
        });
        if (bytes == null || bytes.isEmpty) {
          // Paused seek sometimes has no frame ready until playback
          // runs briefly (audio is null, nothing is heard).
          try {
            await player.play();
            await Future<void>.delayed(const Duration(milliseconds: 180));
            await player.pause();
            bytes = await player
                .screenshot(format: 'image/jpeg')
                .timeout(Duration(seconds: remote ? 6 : 4));
          } catch (e, st) {
            CrashLog.recordCaught('main.dart:967', e, st);
          }
        }
        if (bytes == null || bytes.isEmpty) {
          if (sec == 1) break;
          continue;
        }
        if (best == null || bytes.length > best.length) best = bytes;
        if (!isProbablyBlankThumb(best.length)) break;
        if (sec == 1 && duration <= 3) break;
      }
      if (best == null || best.isEmpty) return null;
      await File(dest).writeAsBytes(best, flush: true);
      return best.length;
    } catch (e, st) {
      CrashLog.recordCaught('main.dart:980', e, st);
      // A wedged shared player must not poison later thumbnails:
      // drop it, the next grab in this slot creates a fresh one.
      _thumbPlayers[slot] = null;
      try {
        await player?.dispose().timeout(const Duration(seconds: 2));
      } catch (e, st) {
        CrashLog.recordCaught('main.dart:986', e, st);
      }
      return null;
    } finally {
      // Release the decoder between files; the player itself is
      // reused for the next thumbnail in this slot.
      try {
        await player?.stop().timeout(const Duration(seconds: 2));
      } catch (e, st) {
        CrashLog.recordCaught('main.dart:993', e, st);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget placeholder(IconData icon) => ClipRRect(
          borderRadius: BorderRadius.circular(widget.radius),
          child: Container(
            color: scheme.surfaceContainerHighest,
            child: Center(child: Icon(icon, size: 26)),
          ),
        );
    if (isAudioSource(widget.path) &&
        widget.fallbackPaths.every(isAudioSource)) {
      return placeholder(Icons.music_note_outlined);
    }
    return FutureBuilder<String?>(
      future: _future,
      builder: (_, snap) {
        final file = snap.data;
        if (file == null) return placeholder(Icons.movie_outlined);
        return ClipRRect(
          borderRadius: BorderRadius.circular(widget.radius),
          child: Image.file(
            File(file),
            fit: BoxFit.cover,
            cacheWidth: 640,
            errorBuilder: (_, __, ___) => placeholder(Icons.movie_outlined),
          ),
        );
      },
    );
  }
}
