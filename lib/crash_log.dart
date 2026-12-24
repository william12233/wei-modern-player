import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'l10n.dart';

/// Crash/error log persisted across restarts, exportable from
/// Settings > About > 診斷資訊.
///
/// The 2026-12-21 rapid-reopen crash had to be diagnosed by
/// inference because nothing was recorded. This records:
/// - Flutter framework errors (FlutterError.onError, still shown),
/// - uncaught async errors (PlatformDispatcher + zone),
/// - breadcrumbs (app start, player enter/exit) so even a native
///   crash (libmpv/MediaCodec, which Dart cannot catch) leaves the
///   last action on disk.
/// Paths are scrubbed: the log must never carry media filenames.
class CrashLog {
  CrashLog._();

  static File? _file;
  static final List<String> _pending = [];
  static bool _installed = false;

  /// Cap: keep the newest ~256KB, drop the oldest half on overflow.
  static const int maxBytes = 256 * 1024;

  static String scrubPaths(String text) {
    return text
        // Android storage + Windows drive paths (incl. file names).
        .replaceAll(RegExp(r'/storage/emulated/\S+'), '<path>')
        .replaceAll(
            RegExp(r'[A-Za-z]:\\[^\s"'
                r"']+"),
            '<path>')
        .replaceAll(RegExp(r'content://\S+'), '<content-uri>')
        .replaceAll(RegExp(r'fd://\S+'), '<fd>')
        // Remote URLs carry file names and signed-URL tokens.
        .replaceAll(RegExp(r'https?://\S+'), '<url>');
  }

  static String formatEntry(String kind, Object error, [StackTrace? stack]) {
    final stamp = DateTime.now().toIso8601String();
    final buf = StringBuffer('[$stamp] $kind: ${scrubPaths('$error')}');
    if (stack != null) {
      final lines = scrubPaths('$stack').split('\n').take(25).join('\n');
      buf.write('\n$lines');
    }
    return buf.toString();
  }

  /// Trim [content] to the newest [maxBytes] at a line boundary.
  static String trimToCap(String content, {int cap = maxBytes}) {
    if (content.length <= cap) return content;
    final cut = content.substring(content.length - cap ~/ 2);
    final nl = cut.indexOf('\n');
    return nl < 0 ? cut : cut.substring(nl + 1);
  }

  static void _append(String entry) {
    final file = _file;
    if (file == null) {
      _pending.add(entry);
      if (_pending.length > 50) _pending.removeAt(0);
      return;
    }
    try {
      file.writeAsStringSync('$entry\n', mode: FileMode.append, flush: true);
      if (file.lengthSync() > maxBytes) {
        file.writeAsStringSync(trimToCap(file.readAsStringSync()), flush: true);
      }
    } catch (_) {
      // Logging must never crash the app it is diagnosing, and
      // recording this failure would recurse into _append itself.
    }
  }

  static String? _lastRecordKey;
  static DateTime? _lastRecordAt;
  static int _suppressed = 0;

  /// Record an error. Identical repeats within 10 seconds are
  /// collapsed (best-effort fallbacks in loops must not flood the
  /// log); the suppressed count is noted on the next entry.
  static void record(String kind, Object error, [StackTrace? stack]) {
    final key = '$kind|${scrubPaths('$error')}';
    final now = DateTime.now();
    if (key == _lastRecordKey &&
        _lastRecordAt != null &&
        now.difference(_lastRecordAt!) < const Duration(seconds: 10)) {
      _suppressed++;
      return;
    }
    _lastRecordKey = key;
    _lastRecordAt = now;
    final note =
        _suppressed > 0 ? ' (previous error repeated $_suppressed times)' : '';
    _suppressed = 0;
    _append('${formatEntry(kind, error, stack)}$note');
  }

  /// A caught, handled error: behaviour continues with the
  /// fallback, but the failure is on record instead of silent.
  static void recordCaught(String context, Object error, [StackTrace? stack]) =>
      record('caught:$context', error, stack);

  /// Last-action marker, flushed synchronously so a native crash
  /// right after still leaves it on disk. No file names, ever.
  static void breadcrumb(String action) =>
      _append('[${DateTime.now().toIso8601String()}] · $action');

  /// Install handlers and open the log file. Safe to call before
  /// runApp; entries before the file is ready are queued.
  static Future<void> install() async {
    if (_installed) return;
    _installed = true;
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      record('flutter', details.exception, details.stack);
      previous?.call(details);
    };
    ui.PlatformDispatcher.instance.onError = (error, stack) {
      record('async', error, stack);
      return true;
    };
    try {
      final dir = await getApplicationSupportDirectory();
      _file = File('${dir.path}/wmp-crash.log');
      for (final entry in _pending) {
        _append(entry);
      }
      _pending.clear();
    } catch (e, st) {
      // No support directory: keep queueing in memory only. The
      // failure itself is queued too, so a diagnostics export
      // shows why nothing was persisted.
      recordCaught('crash-log-install', e, st);
    }
    breadcrumb('app start');
  }

  static Future<String> readAll() async {
    final file = _file;
    if (file == null) return _pending.join('\n');
    try {
      return await file.exists() ? await file.readAsString() : '';
    } catch (e) {
      // Not the same as an empty log: say so in the export
      // instead of reporting "no records".
      return formatEntry('read-failed', e);
    }
  }

  static Future<void> clear() async {
    _pending.clear();
    try {
      await _file?.writeAsString('', flush: true);
    } catch (_) {
      // Best effort: a failed clear leaves the old log in place,
      // visible on the next read/export. Recording the failure
      // would write a fresh entry into the log just cleared.
    }
  }

  /// Full export text: diagnostics header supplied by the caller
  /// plus the persisted log (or an explicit empty marker).
  static Future<String> exportText(String diagnosticsHeader) async {
    final log = await readAll();
    return trf('{0}\n--- 崩潰/錯誤日誌 ---\n', [diagnosticsHeader]) +
        '${log.trim().isEmpty ? tr('（無紀錄）') : log.trim()}';
  }
}
