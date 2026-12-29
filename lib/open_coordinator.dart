import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'l10n.dart';
import 'open_request.dart';
import 'crash_log.dart';

/// Bridges every "open this" entry point into one stream:
/// - Android VIEW/SEND intents (cold start via getInitialOpenRequest,
///   hot start via onOpenRequest from MainActivity.onNewIntent),
/// - Windows single-instance forwarding (a second launch sends its
///   file arguments to the running instance over a loopback socket
///   and exits, so double-clicking a file never opens a 2nd window),
/// - media-session / notification / audio-focus commands (Android).
///
/// content:// items are prepared through the native resolver
/// (real path -> fd:// -> cache copy). Preparation failure surfaces
/// as an item with the original URI so the player shows a real error
/// with a retry/copy fallback instead of silently doing nothing.
class OpenCoordinator {
  OpenCoordinator._();
  static final OpenCoordinator instance = OpenCoordinator._();

  static const _channel = MethodChannel('wmp/open');
  static const _progressChannel = EventChannel('wmp/open_progress');

  final _requests = StreamController<List<OpenItem>>.broadcast();
  final _mediaControls = StreamController<String>.broadcast();
  final _copyProgress =
      StreamController<({int copied, int? total})>.broadcast();

  /// Hot open requests (already prepared for the engine).
  Stream<List<OpenItem>> get requests => _requests.stream;

  /// play / pause / next / prev / seek:ms / duck / unduck /
  /// pauseTransient from notification, media session, audio focus.
  Stream<String> get mediaControls => _mediaControls.stream;

  /// Cache-copy progress while a content:// fallback copy runs.
  Stream<({int copied, int? total})> get copyProgress => _copyProgress.stream;

  bool _started = false;

  /// Items forwarded from a second Windows launch.
  void emitExternal(List<OpenItem> items) {
    if (items.isNotEmpty) _requests.add(items);
  }

  void start() {
    if (_started) return;
    _started = true;
    if (Platform.isAndroid) {
      _channel.setMethodCallHandler((call) async {
        switch (call.method) {
          case 'onOpenRequest':
            final items = parseIntentMap(
                (call.arguments as Map?)?.cast<Object?, Object?>());
            if (items.isNotEmpty) {
              _requests.add(await prepareAll(items));
            }
          case 'mediaControl':
            final cmd = call.arguments as String?;
            if (cmd != null) _mediaControls.add(cmd);
        }
        return null;
      });
      _progressChannel.receiveBroadcastStream().listen((event) {
        if (event is Map) {
          _copyProgress.add((
            copied: (event['copied'] as num?)?.toInt() ?? 0,
            total: (event['total'] as num?)?.toInt(),
          ));
        }
      }, onError: (_) {});
    }
  }

  String? _androidStorageRoot;

  /// Primary shared-storage root for the Android user/profile this
  /// copy of WMP runs in. The primary user is /storage/emulated/0,
  /// but Samsung Secure Folder (a managed profile) has its own
  /// root such as /storage/emulated/150. Hardcoding /0 there scans
  /// the primary user's storage, which the profile cannot read —
  /// the library spun forever. Ask Android instead.
  Future<String> androidStorageRoot() async {
    if (_androidStorageRoot != null) return _androidStorageRoot!;
    var root = '/storage/emulated/0';
    if (Platform.isAndroid) {
      try {
        final native = await _channel
            .invokeMethod<String>('externalStorageRoot')
            .timeout(const Duration(seconds: 3));
        if (native != null && native.isNotEmpty) root = native;
      } catch (e, st) {
        CrashLog.recordCaught('open_coordinator.dart:99', e, st);
        // Older build without the native method: keep the fallback.
      }
    }
    return _androidStorageRoot = root;
  }

  /// Cold-start intent items (Android), [] for a normal launch.
  Future<List<OpenItem>> initialAndroidItems() async {
    if (!Platform.isAndroid) return const [];
    try {
      final raw = await _channel
          .invokeMethod<Map<Object?, Object?>>('getInitialOpenRequest')
          .timeout(const Duration(seconds: 3));
      final items = parseIntentMap(raw);
      return await prepareAll(items);
    } catch (e, st) {
      CrashLog.recordCaught('open_coordinator.dart:115', e, st);
      return const [];
    }
  }

  Future<List<OpenItem>> prepareAll(List<OpenItem> items) async {
    final prepared = <OpenItem>[];
    for (final item in items) {
      prepared.add(await prepare(item));
    }
    return prepared;
  }

  /// Resolve one item to something the engine can open. With
  /// [copy] the native side skips fd:// and copies to cache — the
  /// fallback when fd playback fails.
  Future<OpenItem> prepare(OpenItem item, {bool copy = false}) async {
    final identity = item.identity ?? item.source;
    if (!Platform.isAndroid ||
        classifySource(identity) != OpenSourceKind.contentUri) {
      return item;
    }
    try {
      final result = await _channel.invokeMethod<Map<Object?, Object?>>(
        'prepareContent',
        {'uri': identity, 'mode': copy ? 'copy' : 'auto'},
      ).timeout(
          copy ? const Duration(minutes: 10) : const Duration(seconds: 10));
      final source = result?['source'] as String?;
      if (source != null && source.isNotEmpty) {
        return item.copyWith(source: source);
      }
    } catch (e, st) {
      CrashLog.recordCaught('open_coordinator.dart:147', e, st);
      // Fall through: player shows the error with retry options.
    }
    return item;
  }

  // ---- Android media session / notification ----

  /// Last background-notification status from Android, for
  /// diagnostics (session / foreground service / permission).
  Map<dynamic, dynamic>? lastBackgroundStatus;

  Future<void> updateMediaSession({
    required String title,
    required bool playing,
    required Duration position,
    required Duration duration,
    required bool hasNext,
    required bool hasPrev,
  }) async {
    if (!Platform.isAndroid) return;
    try {
      lastBackgroundStatus = await _channel
          .invokeMapMethod<dynamic, dynamic>('updateMediaSession', {
        'title': title,
        'playing': playing,
        'positionMs': position.inMilliseconds,
        'durationMs': duration.inMilliseconds,
        'hasNext': hasNext,
        'hasPrev': hasPrev,
        'labels': {
          'channel': tr('播放控制'),
          'playing': tr('播放中'),
          'paused': tr('已暫停'),
          'prev': tr('上一部'),
          'next': tr('下一部'),
          'pause': tr('暫停'),
          'play': tr('播放'),
        },
      });
    } catch (e, st) {
      CrashLog.recordCaught('open_coordinator.dart:178', e, st);
      lastBackgroundStatus = null;
    }
  }

  Future<void> stopMediaSession() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('stopMediaSession');
    } catch (e, st) {
      CrashLog.recordCaught('open_coordinator.dart:187', e, st);
    }
  }

  /// Player-only mode exit (Android): finish the player activity
  /// and remove its task so the system returns to the source app
  /// (file manager / gallery) exactly where the user left it.
  Future<void> finishPlayer() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('finish');
    } catch (e, st) {
      CrashLog.recordCaught('open_coordinator.dart:197', e, st);
      await SystemNavigator.pop();
    }
  }

  /// Turn the screen to the video's orientation and hold that
  /// class until the device is physically turned to match with
  /// the system auto-rotate on; then the native side releases
  /// to the sensor and the user can rotate away freely. No
  /// timeout release (it snapped back to portrait).
  Future<void> nudgeOrientation({required bool landscape}) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('nudgeOrientation', {'landscape': landscape});
    } catch (e, st) {
      CrashLog.recordCaught('open_coordinator nudgeOrientation', e, st);
    }
  }

  /// Cancel any pending orientation nudge and return full
  /// sensor/user control (player exit, auto-rotate turned off).
  Future<void> releaseOrientation() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('releaseOrientation');
    } catch (e, st) {
      CrashLog.recordCaught('open_coordinator releaseOrientation', e, st);
    }
  }

  Future<void> requestNotificationPermission() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('requestNotificationPermission');
    } catch (e, st) {
      CrashLog.recordCaught('open_coordinator.dart:206', e, st);
    }
  }

  // ---- Android system media volume (STREAM_MUSIC) ----

  /// Current system media volume as 0-100 percent, or null when
  /// unavailable (non-Android / channel failure). The player falls
  /// back to app volume on null instead of faking a value.
  Future<double?> systemVolumePercent() async {
    if (!Platform.isAndroid) return null;
    try {
      final raw = await _channel
          .invokeMethod<Map<Object?, Object?>>('getSystemVolume')
          .timeout(const Duration(seconds: 2));
      final index = (raw?['index'] as num?)?.toInt();
      final max = (raw?['max'] as num?)?.toInt();
      if (index == null || max == null) return null;
      return systemVolumePercentOf(index, max);
    } catch (e, st) {
      CrashLog.recordCaught('open_coordinator.dart:224', e, st);
      return null;
    }
  }

  /// Set the system media volume from a 0-100 percent; returns the
  /// actual percent Android settled on (it quantizes to steps),
  /// or null on failure.
  Future<double?> setSystemVolumePercent(double percent) async {
    if (!Platform.isAndroid) return null;
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
        'setSystemVolume',
        {'percent': percent.clamp(0, 100)},
      ).timeout(const Duration(seconds: 2));
      final index = (raw?['index'] as num?)?.toInt();
      final max = (raw?['max'] as num?)?.toInt();
      if (index == null || max == null) return null;
      return systemVolumePercentOf(index, max);
    } catch (e, st) {
      CrashLog.recordCaught('open_coordinator.dart:243', e, st);
      return null;
    }
  }
}

/// Android volume step index -> 0-100 percent (pure, tested).
double? systemVolumePercentOf(int index, int max) {
  if (max <= 0) return null;
  return (index.clamp(0, max) / max * 100).clamp(0.0, 100.0);
}

/// 0-100 percent -> nearest Android volume step index (pure, tested).
int systemVolumeIndexOf(double percent, int max) {
  if (max <= 0) return 0;
  return (percent.clamp(0, 100) / 100 * max).round().clamp(0, max);
}

/// Windows single-instance forwarding.
///
/// First instance binds a loopback socket and publishes {port, token}
/// in the temp folder. A later launch connects, sends its open items
/// as one JSON line, waits for the ack and exits before creating a
/// window. The token (only readable by the same user) keeps other
/// local processes from injecting file paths. A stale file from a
/// crashed instance simply fails to connect and is taken over.
class SingleInstance {
  static File _stateFileFor(WindowsInstanceKind kind) => File(
      '${Directory.systemTemp.path}/${windowsInstanceStateFileName(kind)}');

  static String encodeMessage(String token, List<OpenItem> items) =>
      jsonEncode({
        'token': token,
        'items': [for (final i in items) i.toJson()],
      });

  /// Returns items when [line] carries [token], else null.
  static List<OpenItem>? decodeMessage(String line, String token) {
    try {
      final raw = jsonDecode(line);
      if (raw is! Map || raw['token'] != token) return null;
      final items = <OpenItem>[];
      final list = raw['items'];
      if (list is List) {
        for (final e in list) {
          final item = OpenItem.fromJson(e);
          if (item != null) items.add(item);
        }
      }
      return items;
    } catch (e, st) {
      CrashLog.recordCaught('open_coordinator.dart:293', e, st);
      return null;
    }
  }

  /// Try to hand [items] to a running instance. True = forwarded,
  /// this process should exit. Empty items still forwards (bring the
  /// running window to front instead of opening a second one).
  static Future<bool> forwardIfRunning(List<OpenItem> items,
      {required WindowsInstanceKind kind}) async {
    try {
      final stateFile = _stateFileFor(kind);
      if (!stateFile.existsSync()) return false;
      final state = jsonDecode(await stateFile.readAsString());
      if (state is! Map) return false;
      final port = (state['port'] as num?)?.toInt();
      final token = state['token'] as String?;
      if (port == null || token == null) return false;
      // This process was just launched by Explorer (double-click),
      // so it holds foreground rights; the running instance does
      // not and Windows would refuse its SetForegroundWindow,
      // leaving the player behind Explorer. Grant the running
      // instance our foreground right before notifying it.
      final runningPid = (state['pid'] as num?)?.toInt();
      if (runningPid != null) allowSetForegroundWindow(runningPid);
      final socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        port,
        timeout: const Duration(milliseconds: 400),
      );
      socket.writeln(encodeMessage(token, items));
      await socket.flush();
      final ack = await socket
          .cast<List<int>>()
          .transform(utf8.decoder)
          .first
          .timeout(const Duration(seconds: 2));
      await socket.close();
      return ack.trim() == 'ok';
    } catch (e, st) {
      CrashLog.recordCaught('open_coordinator.dart:330', e, st);
      return false;
    }
  }

  /// Become the running instance. [onForwarded] receives items from
  /// later launches (empty list = just bring window to front).
  static Future<void> startServer(
      void Function(List<OpenItem> items) onForwarded,
      {required WindowsInstanceKind kind}) async {
    final token = List.generate(
        24, (_) => math.Random.secure().nextInt(16).toRadixString(16)).join();
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    await _stateFileFor(kind).writeAsString(
        jsonEncode({'port': server.port, 'token': token, 'pid': pid}));
    server.listen((socket) {
      socket
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .first
          .then((line) async {
        final items = decodeMessage(line, token);
        if (items != null) {
          onForwarded(items);
          socket.writeln('ok');
          await socket.flush();
        }
        await socket.close();
      }).catchError((e, st) async {
        CrashLog.recordCaught('open_coordinator.dart:358', e, st);
        try {
          await socket.close();
        } catch (e, st) {
          CrashLog.recordCaught('open_coordinator.dart:361', e, st);
        }
      });
    });
  }
}

/// AllowSetForegroundWindow(pid) via user32: hand this process's
/// foreground-activation right to the running WMP instance.
/// Best-effort; failure just leaves the old behaviour.
void allowSetForegroundWindow(int pid) {
  if (!Platform.isWindows) return;
  try {
    final user32 = ffi.DynamicLibrary.open('user32.dll');
    final allow = user32.lookupFunction<ffi.Int32 Function(ffi.Uint32),
        int Function(int)>('AllowSetForegroundWindow');
    allow(pid);
  } catch (e, st) {
    CrashLog.recordCaught('open_coordinator.dart:377', e, st);
  }
}

/// Whether a player page is currently open. The library defers its
/// scan and metadata probing while this is true, so cold-start
/// direct-to-player never competes with library IO for the first
/// frame, and probing never fights playback for decoder resources.
class PlayerActivity {
  static int _count = 0;
  static final ValueNotifier<bool> active = ValueNotifier(false);
  static bool get isActive => _count > 0;
  static void enter() {
    _count++;
    active.value = true;
  }

  static void exit() {
    if (_count > 0) _count--;
    active.value = _count > 0;
  }
}
