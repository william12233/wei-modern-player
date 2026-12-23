import 'dart:io';
import 'crash_log.dart';

/// Demuxer cache sizing by device memory (pure tiers, unit-tested).
///
/// The old fixed 64MiB + 32MiB back-cache is heavy on low-memory
/// phones (the OS kills the app sooner in the background) and small
/// for desktop stream seeking. Tiers keep the previous size at the
/// 8-12GB band so mid-range devices see no behaviour change.
typedef DemuxerCache = ({int maxMiB, int backMiB, int cacheSecs});

DemuxerCache demuxerCacheFor({int? totalMemoryBytes, bool isWindows = false}) {
  final gb =
      totalMemoryBytes == null ? null : totalMemoryBytes / (1024 * 1024 * 1024);
  if (gb == null) {
    // Unknown memory: Windows desktops keep the previous size;
    // phones get a lighter default (most are 6-8GB now).
    return isWindows
        ? (maxMiB: 64, backMiB: 32, cacheSecs: 30)
        : (maxMiB: 32, backMiB: 16, cacheSecs: 20);
  }
  if (gb < 4) return (maxMiB: 24, backMiB: 12, cacheSecs: 15);
  if (gb < 8) return (maxMiB: 48, backMiB: 24, cacheSecs: 25);
  if (gb < 12) return (maxMiB: 64, backMiB: 32, cacheSecs: 30);
  return (maxMiB: 128, backMiB: 64, cacheSecs: 60);
}

/// Total physical memory where the OS exposes it cheaply:
/// /proc/meminfo on Android/Linux. Windows returns null (no cheap
/// synchronous API from Dart) and uses the desktop tier above.
/// Cached: memory size does not change while the app runs.
int? _cachedTotalMemory;
bool _memoryRead = false;

int? totalMemoryBytes() {
  if (_memoryRead) return _cachedTotalMemory;
  _memoryRead = true;
  try {
    if (Platform.isAndroid || Platform.isLinux) {
      for (final line in File('/proc/meminfo').readAsLinesSync()) {
        if (line.startsWith('MemTotal:')) {
          final kb = int.tryParse(line.split(RegExp(r'\s+'))[1]);
          if (kb != null) _cachedTotalMemory = kb * 1024;
          break;
        }
      }
    }
  } catch (e, st) {
    CrashLog.recordCaught('perf_tuning.dart:47', e, st);
    _cachedTotalMemory = null;
  }
  return _cachedTotalMemory;
}

/// Whether a cached directory listing may be reused: only when the
/// directory mtime is unchanged (add/delete/rename bumps it on
/// ext4/FUSE/NTFS) and the user did not force a refresh. File
/// content edits that keep the same name do not bump the directory
/// mtime, so size/date can lag until a pull-refresh — the library
/// list itself (which files exist) stays correct.
bool scanCacheHit({
  required DateTime? cachedDirModified,
  required DateTime? currentDirModified,
  required bool force,
}) {
  if (force || cachedDirModified == null || currentDirModified == null) {
    return false;
  }
  return cachedDirModified.isAtSameMomentAs(currentDirModified);
}
