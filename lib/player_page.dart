import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:floating/floating.dart';
import 'package:screen_brightness/screen_brightness.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:window_manager/window_manager.dart';

import 'open_coordinator.dart';
import 'open_request.dart';
import 'player_engine.dart';
import 'portrait_crop.dart';
import 'settings_store.dart';
import 'video_zoom.dart';

/// Player page.
///
/// Behaviour locked in by the UI prototype (docs/ui-design.md):
/// - All controls live in the auto-hiding overlay bar on the video.
/// - Floating rounded-rectangle bar; seek full-width on the upper row.
/// - Time left, prev/play/next centred, right group one row of
///   equal boxes: speed (gauge needle) / subtitles / PiP /
///   fullscreen. No quality entry on the player (settings only);
///   the top-right decoder chip opens decode quick-adjust.
/// - Optional elements are user-selectable in Settings >
///   播放器顯示; title/seek/play/prev/next/fullscreen are fixed.
/// - Single tap only raises/lowers the overlay, never pauses.
/// - Bare play icon, no outer box. No tooltips anywhere.
/// - Popover menus stay inside the player bounds.
class PlayerPage extends StatefulWidget {
  const PlayerPage({
    super.key,
    required this.settings,
    required this.path,
    required this.title,
    this.queue = const [],
    this.items = const [],
    this.onExit,
    this.engineOverride,
    this.debugStats,
  });

  final SettingsStore settings;
  final String path;
  final String title;

  /// Same-folder queue for previous/next and auto-next; empty = single file.
  final List<String> queue;

  /// Rich open items (content:// identity, display name) when opened
  /// from another app / command line / single-instance forwarding.
  /// Takes precedence over [path]/[queue] when non-empty.
  final List<OpenItem> items;

  /// When embedded as the cold-start page (direct-to-player), back
  /// goes to the library through this instead of popping a route.
  final Future<void> Function()? onExit;

  /// Test seam for the UI self-check: a fake engine renders the
  /// overlay with canned state, no real video. Null in production.
  @visibleForTesting
  final PlayerEngine? engineOverride;

  /// Test seam: canned top-chip / bottom-row stats for screenshots.
  @visibleForTesting
  final ({
    String? videoLabel,
    String? fps,
    String? hwdec,
    String? bitrate,
    int? droppedFrames,
    int canvasW,
    int canvasH,
  })? debugStats;

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

/// Black-screen watchdog message, or null when playback looks
/// healthy. preview.28 could sit on a black screen with no error
/// text at all; never again — if nothing is playing and no duration
/// arrived, say so in plain language (no internal source/engine names).
String? playbackWatchdogMessage({
  required bool playing,
  required int durationSeconds,
  required int positionSeconds,
  required bool isAudio,
  required bool hasVideoParams,
}) {
  if (durationSeconds > 0 && (playing || positionSeconds > 0)) {
    if (!isAudio && !hasVideoParams && playing) {
      return '有聲音但沒有畫面';
    }
    return null;
  }
  if (!playing && durationSeconds == 0) {
    return '無法開始播放';
  }
  return null;
}

/// Real fps for the top quality chip: whole numbers stay whole
/// (30fps), fractional rates keep one decimal (23.9fps). Unknown or
/// zero fps returns null so nothing fake is shown.
String? formatFps(double? fps) {
  if (fps == null || fps <= 0 || !fps.isFinite) return null;
  final rounded = fps.round();
  if ((fps - rounded).abs() < 0.05) return '$rounded';
  return fps.toStringAsFixed(1);
}

/// Top quality chip: resolution (and HDR) with fps beside it, e.g.
/// `1280×720 · 30fps`. Either part is omitted when unknown.
String? qualityChipLabel(String? videoLabel, String? fps) {
  if (videoLabel == null && fps == null) return null;
  if (videoLabel == null) return '${fps}fps';
  if (fps == null) return videoLabel;
  return '$videoLabel · ${fps}fps';
}

/// Bottom info row: bitrate and dropped frames only. The title and
/// decoder already live in the top bar; repeating them below was
/// noise. Null when neither number is known, so the row collapses
/// instead of leaving a blank strip.
String? bottomInfoText(String? bitrate, int? droppedFrames) {
  final parts = [
    if (bitrate != null) bitrate,
    if (droppedFrames != null) '掉幀 $droppedFrames',
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

/// Speed slider detents (small tick + light snap); anywhere else
/// on the linear slider is free at 0.01 precision.
const List<double> speedDetents = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0];
const double speedMin = 0.25;
const double speedMax = 3.0;

/// Snap a raw slider rate: within 0.03 of a detent it sticks to
/// the detent, otherwise it rounds to the nearest 0.01.
double snapSpeedRate(double raw) {
  final v = raw.clamp(speedMin, speedMax);
  for (final d in speedDetents) {
    if ((v - d).abs() <= 0.03) return d;
  }
  return (v * 100).round() / 100;
}

String speedRateLabel(double rate) =>
    '${rate.toStringAsFixed(2).replaceAll(RegExp(r'\.?0+$'), '')}×';

/// Signed seek delta for the centre scrub display, e.g. +0:32.
String seekDeltaLabel(Duration delta) {
  final sign = delta.isNegative ? '-' : '+';
  final a = delta.abs();
  final h = a.inHours;
  final m = a.inMinutes.remainder(60).toString().padLeft(2, '0');
  final sec = a.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$sign$h:$m:$sec' : '$sign${a.inMinutes}:$sec';
}

/// Orientation lock for the player. An applied portrait crop always
/// holds portrait (fullscreen included — that is the whole point of
/// the upright crop); otherwise fullscreen landscape video rotates and
/// everything else is free. Pure so the decision is test-locked:
/// preview.33 applied the crop but the picture stayed landscape,
/// with no way to tell which link (transform vs orientation) broke.
List<DeviceOrientation> preferredOrientationsFor({
  required bool cropApplied,
  required bool fullscreen,
  required bool landscapeVideo,
}) {
  if (cropApplied) return const [DeviceOrientation.portraitUp];
  if (fullscreen && landscapeVideo) {
    return const [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ];
  }
  return DeviceOrientation.values;
}

class _PlayerPageState extends State<PlayerPage> with WidgetsBindingObserver {
  /// Engine is chosen once at page entry; changing it in settings
  /// applies on the next entry (stated in the settings help).
  /// Default libmpv keeps the exact previous behaviour.
  late final PlayerEngine _engine = widget.engineOverride ??
      createPlayerEngine(engineKindFor(widget.settings),
          renderer: widget.settings.rendererMode);

  /// Windows gpu-next native surface: display-layer crop/zoom
  /// cannot move it, so those stand down (stated in settings help
  /// and the fallback notice) instead of pretending to work.
  bool get _hdrSurface => _engine is LibmpvEngine && _engine.hdrSurfaceActive;
  bool get _native => _engine.kind == PlaybackEngine.native;

  /// libmpv player for advanced features; null on the native engine,
  /// whose UI hides those features instead of showing dead buttons.
  Player? get _player => _engine is LibmpvEngine ? _engine.player : null;
  EngineSnapshot get _snap => _engine.snapshot.value;

  bool _overlayVisible = true;
  Timer? _hideTimer;
  double? _abA;
  BoxFit _fit = BoxFit.contain;
  Timer? _sleepTimer;
  bool _locked = false;
  late double _rate = widget.settings.doubleOf('playbackRate', 1.0);
  bool _fullscreen = false;
  bool _windowMaximized = false;
  String? _error;
  String? _videoLabel;
  int _canvasW = 0;
  int _canvasH = 0;
  String? _hwdecCurrent;
  String? _rendererActual;
  bool _rendererFallbackNoted = false;
  int? _droppedFrames;
  String? _fps;
  String? _bitrate;
  double? _scrubRatio;
  Duration? _seekStartPos;
  Duration? _gestureSeekTarget;
  int? _seekPointerId;
  double? _seekDownRatio;
  DateTime? _seekSuppressUntil;
  final GlobalKey _seekBarKey = GlobalKey();
  final Map<String, GlobalKey> _buttonKeys = {};
  int _lastSavedSecond = -1;
  late List<OpenItem> _items = widget.items.isNotEmpty
      ? List.of(widget.items)
      : widget.queue.isNotEmpty
          ? [
              for (final q in widget.queue)
                OpenItem(source: q, title: titleForSource(q))
            ]
          : [OpenItem(source: widget.path, title: widget.title)];
  late int _index = () {
    final i = _items.indexWhere((e) => e.source == widget.path);
    return i < 0 ? 0 : i;
  }();
  OpenItem get _current => _items[_index.clamp(0, _items.length - 1)];
  String get _currentPath => _current.source;
  String get _resumeKey => _current.resumeKey;
  String get _currentTitle => _current.title;

  bool get _hasQueue => _items.length > 1;
  bool _copyFallbackTried = false;
  bool _preparingCopy = false;
  double? _copyRatio;
  bool _resumeAfterTransient = false;
  double? _preDuckVolume;
  int _lastSessionSecond = -1;
  bool _sessionActive = false;
  String? _lastSessionKey;
  String? _pipKey;
  Timer? _sessionTimer;
  Timer? _pipTimer;
  Timer? _watchdogTimer;
  Timer? _cropTimer;
  CropRect? _crop;

  /// Canvas the crop rect was measured in (cache / detection /
  /// snapshot). The display transform must use this, not only the
  /// libmpv videoParams dimensions: those may never arrive (native
  /// engine, missing dw/dh), and gating on them made preview.33
  /// count "applied" while showing the plain landscape surface.
  int _cropCanvasW = 0;
  int _cropCanvasH = 0;
  bool _cropApplied = false;
  bool _cropDismissed = false;
  int _cropGen = 0;
  String? _cropAttemptedKey;
  DateTime? _cropScheduledAt;
  bool _cropAppliedCounted = false;

  /// System-volume mode (Android, default on): volume controls set
  /// STREAM_MUSIC and the engine stays at 100, so the gesture/slider
  /// percent is the system percent. Null until first read; a failed
  /// read falls back to app volume for this session.
  double? _sysVolume;
  bool _sysVolumeFailed = false;
  double? _preMuteVolume;
  bool get _useSystemVolume =>
      Platform.isAndroid &&
      !_sysVolumeFailed &&
      widget.settings.boolOf('systemVolume', true);
  double get _displayVolume =>
      _useSystemVolume ? (_sysVolume ?? _snap.volume) : _snap.volume;

  Rational get _pipAspect {
    if (_cropApplied && _crop != null) return Rational(_crop!.w, _crop!.h);
    if (_snap.videoWidth != null &&
        _snap.videoHeight != null &&
        _snap.videoHeight! > 0) {
      return Rational(_snap.videoWidth!, _snap.videoHeight!);
    }
    return const Rational(16, 9);
  }

  String? _gestureHint;
  // Pinch/wheel zoom (video_zoom.dart). Raw pointers are tracked in
  // the Listener so two-finger pinch never enters the single-finger
  // drag arena; while pinching or zoomed, drag/long-press callbacks
  // stand down and one finger pans instead.
  double _zoomScale = 1;
  Offset _zoomOffset = Offset.zero;
  final Map<int, Offset> _pointers = {};
  double _pinchStartDist = 0;
  double _pinchStartScale = 1;
  Offset _pinchStartFocal = Offset.zero;
  Offset _pinchStartOffset = Offset.zero;
  Offset? _panLast;
  Timer? _zoomHintTimer;
  final GlobalKey _surfaceKey = GlobalKey();
  bool get _zoomActive => isZoomed(_zoomScale);
  bool get _pinching => _pointers.length >= 2;
  Size get _surfaceSize =>
      _surfaceKey.currentContext?.size ?? MediaQuery.sizeOf(context);
  double _dragStartX = 0;
  Duration _dragStartPos = Duration.zero;
  double _brightness = 0.5;
  bool _longPressSpeed = false;
  final FocusNode _focusNode = FocusNode();
  final List<StreamSubscription<dynamic>> _subs = [];
  Timer? _statsTimer;

  @override
  void initState() {
    super.initState();
    final dbg = widget.debugStats;
    if (dbg != null) {
      _videoLabel = dbg.videoLabel;
      _fps = dbg.fps;
      _hwdecCurrent = dbg.hwdec;
      _bitrate = dbg.bitrate;
      _droppedFrames = dbg.droppedFrames;
      _canvasW = dbg.canvasW;
      _canvasH = dbg.canvasH;
    }
    PlayerActivity.enter();
    WidgetsBinding.instance.addObserver(this);
    if (Platform.isWindows) {
      // No opaque native caption bar over the video: the player
      // draws its own translucent top bar (drag area + window
      // buttons) that auto-hides with the controls. Native resize
      // borders stay (hidden style keeps them).
      unawaited(windowManager.setTitleBarStyle(TitleBarStyle.hidden));
      unawaited(windowManager.isMaximized().then((v) {
        if (mounted) setState(() => _windowMaximized = v);
      }).catchError((_) {}));
    }
    // Hot open request (Android onNewIntent / Windows single-instance
    // forwarding): swap to the new file in this player instead of
    // stacking a second player page. Mode is preserved: a
    // player-only session stays player-only and still exits on back.
    _subs.add(OpenCoordinator.instance.requests.listen((items) {
      if (!mounted || items.isEmpty) return;
      setState(() => _items = List.of(items));
      _openAt(0, resume: true);
      _wake();
    }));
    _subs.add(OpenCoordinator.instance.mediaControls.listen(_onMediaControl));
    _subs.add(OpenCoordinator.instance.copyProgress.listen((p) {
      if (!mounted || !_preparingCopy) return;
      setState(() => _copyRatio =
          (p.total != null && p.total! > 0) ? p.copied / p.total! : null);
    }));
    // No notification-permission dialog here: preview.28 popped it
    // over the video on every player entry. It is requested from
    // Settings when background playback is enabled instead.
    if (_player != null) {
      _subs.add(_player!.stream.videoParams.listen((v) {
        if (v.dw == null || v.dh == null) return;
        _canvasW = v.dw!;
        _canvasH = v.dh!;
        // Real dimensions prove this is video even if the extension
        // said audio; make sure detection was scheduled for it.
        _scheduleCropDetection(knownVideo: true);
        final hdr = v.gamma == 'pq' || v.gamma == 'hlg';
        final label = '${v.dw}×${v.dh}${hdr ? ' HDR' : ''}';
        if (mounted && (label != _videoLabel || _cropApplied)) {
          // Rebuild so an already-applied crop re-renders with the
          // real canvas the moment dimensions arrive.
          setState(() => _videoLabel = label);
        }
      }));
    }
    if (_engine is LibmpvEngine) {
      final libmpv = _engine;
      void onRendererNotice() {
        final notice = libmpv.rendererNotice.value;
        if (notice == null || !mounted) return;
        setState(() => _gestureHint = notice);
        Future.delayed(const Duration(seconds: 3), () {
          if (mounted && _gestureHint == notice) {
            setState(() => _gestureHint = null);
          }
        });
      }

      libmpv.rendererNotice.addListener(onRendererNotice);
    }
    _subs.add(_engine.errorStream.listen((e) {
      if (!mounted || e.isEmpty) return;
      // fd:// playback failed (provider fd not seekable / libmpv
      // refused it): one automatic cache-copy retry before showing
      // an error. Never fake success.
      if (_current.source.startsWith('fd://') && !_copyFallbackTried) {
        _copyFallbackTried = true;
        _retryViaCopy();
        return;
      }
      setState(() => _error = e);
    }));
    _subs.add(_engine.playingStream.listen((playing) {
      WakelockPlus.toggle(enable: playing);
      if (playing && _error != null && mounted) {
        setState(() => _error = null);
      }
      _updateMediaSession();
      _armAutoPip(playing);
      if (playing) _scheduleCropDetection();
    }));
    _subs.add(_engine.positionStream.listen((pos) {
      if (!widget.settings.boolOf('rememberPos', true)) return;
      // Throttle: at most one write per 5 seconds of playback.
      if (pos.inSeconds - _lastSavedSecond >= 5) {
        _lastSavedSecond = pos.inSeconds;
        widget.settings.saveResume(_resumeKey, pos, duration: _snap.duration);
      }
      if (pos.inSeconds - _lastSessionSecond >= 15) {
        _lastSessionSecond = pos.inSeconds;
        _updateMediaSession();
      }
    }));
    _subs.add(_engine.completedStream.listen((done) async {
      if (!done) return;
      widget.settings.clearResume(_resumeKey);
      if (widget.settings.boolOf('autoNext', false) &&
          _index + 1 < _items.length) {
        await _openAt(_index + 1, resume: false);
      }
    }));
    _statsTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (!_native) _refreshStats();
      // Pick up hardware volume-key changes while in system mode.
      _refreshSystemVolume();
    });
    if (_useSystemVolume) {
      _engine.setVolume(100);
      _refreshSystemVolume();
    }
    _start();
    _wake();
  }

  bool get _backgroundPlay =>
      Platform.isAndroid && widget.settings.boolOf('backgroundPlay', true);

  void _updateMediaSession({bool immediate = false}) {
    if (!_backgroundPlay) return;
    if (!_sessionActive && !immediate) {
      // Let the first frames render before touching audio focus /
      // foreground service; those must never gate core playback.
      _sessionTimer ??= Timer(const Duration(milliseconds: 2500), () {
        _sessionTimer = null;
        if (mounted) _updateMediaSession(immediate: true);
      });
      return;
    }
    // Never spin up the media session / foreground service / audio
    // focus before playback actually starts, and never repeat an
    // identical update: preview.28 re-requested audio focus (with a
    // fresh listener each time) on every position tick, so the
    // previous listener got AUDIOFOCUS_LOSS and paused playback.
    if (!_snap.playing && !_sessionActive) return;
    final key = '$_currentTitle|${_snap.playing}|'
        '${_snap.duration.inSeconds}|${_index + 1 < _items.length}|'
        '${_index > 0}|${_snap.position.inSeconds ~/ 15}';
    if (key == _lastSessionKey) return;
    _lastSessionKey = key;
    _sessionActive = true;
    OpenCoordinator.instance.updateMediaSession(
      title: _currentTitle,
      playing: _snap.playing,
      position: _snap.position,
      duration: _snap.duration,
      hasNext: _index + 1 < _items.length,
      hasPrev: _index > 0,
    );
  }

  /// Auto PiP on leaving the app while a video plays (Android).
  Future<void> _armAutoPip(bool playing) async {
    if (!Platform.isAndroid || _current.isAudio) return;
    final pipKey = '$playing|${_snap.videoWidth}x${_snap.videoHeight}';
    if (pipKey == _pipKey) return;
    _pipKey = pipKey;
    if (playing) {
      // Arm auto-PiP only after playback is stable, not in the
      // same moment the first frame is trying to render.
      _pipTimer?.cancel();
      _pipTimer = Timer(const Duration(seconds: 2), () {
        if (mounted && _snap.playing) _armAutoPipNow();
      });
      return;
    }
    _pipTimer?.cancel();
    await _armAutoPipNow();
  }

  Future<void> _armAutoPipNow() async {
    final playing = _snap.playing;
    try {
      final floating = Floating();
      if (playing && widget.settings.boolOf('pip', true)) {
        if (await floating.isPipAvailable) {
          await floating.enable(OnLeavePiP(
            aspectRatio: _pipAspect,
          ));
        }
      } else {
        await floating.cancelOnLeavePiP();
      }
    } catch (_) {
      // PiP is best-effort; never break playback for it.
    }
  }

  void _onMediaControl(String cmd) {
    if (!mounted) return;
    if (cmd.startsWith('seek:')) {
      final ms = int.tryParse(cmd.substring(5));
      if (ms != null) _engine.seek(Duration(milliseconds: ms));
      return;
    }
    switch (cmd) {
      case 'play':
        _engine.play();
      case 'pause':
        _resumeAfterTransient = false;
        _engine.pause();
      case 'next':
        if (_index + 1 < _items.length) _openAt(_index + 1, resume: true);
      case 'prev':
        if (_index > 0) _openAt(_index - 1, resume: true);
      case 'pauseTransient':
        if (_snap.playing) {
          _resumeAfterTransient = true;
          _engine.pause();
        }
      case 'duck':
        // Idempotent: a repeated duck (duplicate focus callbacks)
        // must not multiply the volume down to silence.
        if (_preDuckVolume == null) {
          _preDuckVolume = _snap.volume;
          _engine.setVolume((_snap.volume * 0.25).clamp(0, 100));
        }
      case 'unduck':
        if (_preDuckVolume != null) {
          _engine.setVolume(_preDuckVolume!);
          _preDuckVolume = null;
        }
        if (_resumeAfterTransient) {
          _resumeAfterTransient = false;
          _engine.play();
        }
    }
    _wake();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!Platform.isAndroid) return;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      if (_backgroundPlay) {
        // Keep playing; foreground service + notification controls
        // take over (started by updateMediaSession).
        _updateMediaSession(immediate: true);
      } else if (_snap.playing) {
        _engine.pause();
      }
    } else if (state == AppLifecycleState.resumed) {
      _updateMediaSession();
      _refreshSystemVolume();
    }
  }

  /// content:// fd fallback: copy to cache with progress, then play
  /// the copy. Resume/history keep the original URI as identity.
  Future<void> _retryViaCopy() async {
    if (_preparingCopy) return;
    setState(() {
      _preparingCopy = true;
      _copyRatio = null;
      _error = null;
    });
    final prepared =
        await OpenCoordinator.instance.prepare(_current, copy: true);
    if (!mounted) return;
    setState(() => _preparingCopy = false);
    if (prepared.source == _current.source) {
      setState(() => _error = '無法開啟這個檔案（來源應用未授權或格式不支援）');
      return;
    }
    _items[_index] = prepared;
    await _openAt(_index, resume: true);
  }

  // ---- Volume: system (Android) or app ----

  Future<void> _refreshSystemVolume() async {
    if (!_useSystemVolume) return;
    final v = await OpenCoordinator.instance.systemVolumePercent();
    if (!mounted) return;
    if (v == null) {
      // Channel unavailable: fall back to app volume, never fake it.
      setState(() => _sysVolumeFailed = true);
      return;
    }
    if (v != _sysVolume) setState(() => _sysVolume = v);
  }

  /// Single entry for every volume control (gesture, slider, keys,
  /// wheel, mute). Returns the percent actually in effect.
  Future<double> _setVolumeUnified(double percent) async {
    final target = percent.clamp(0, 100).toDouble();
    if (_useSystemVolume) {
      // Engine stays at 100 so the system volume is the only gain.
      _engine.setVolume(100);
      final actual =
          await OpenCoordinator.instance.setSystemVolumePercent(target);
      if (actual == null) {
        if (mounted) setState(() => _sysVolumeFailed = true);
        _engine.setVolume(target);
        return target;
      }
      if (mounted) setState(() => _sysVolume = actual);
      return actual;
    }
    _engine.setVolume(target);
    return target;
  }

  void _toggleMute() {
    final current = _displayVolume;
    if (current <= 0) {
      _setVolumeUnified(_preMuteVolume ?? 50);
      _preMuteVolume = null;
    } else {
      _preMuteVolume = current;
      _setVolumeUnified(0);
    }
  }

  // ---- Portrait-in-landscape auto crop ----

  // No engine gate: detection reads thumbnail frames and the crop
  // is a display-layer transform, so the system player works too.
  bool get _autoCropEnabled => widget.settings.boolOf('autoCropPortrait', true);

  /// Canvas for the display transform: the one the crop was
  /// measured in first, then videoParams, then the engine snapshot.
  ({int w, int h}) get _effectiveCropCanvas {
    if (_cropCanvasW > 0 && _cropCanvasH > 0) {
      return (w: _cropCanvasW, h: _cropCanvasH);
    }
    if (_canvasW > 0 && _canvasH > 0) return (w: _canvasW, h: _canvasH);
    final w = _snap.videoWidth ?? 0;
    final h = _snap.videoHeight ?? 0;
    return (w: w, h: h);
  }

  void _persistCropDiag() => widget.settings
      .setStringSilent('portraitCropDiag', PortraitCropDiag.encode());

  /// Schedule detection for the current file. Called before
  /// engine.open() is awaited (and again, idempotently, when
  /// playback starts / video dimensions arrive): preview.32 only
  /// scheduled after the open() future completed and counted the
  /// attempt inside the probe, so a pending open or a cache hit
  /// left diagnostics at "attempts 0" and nothing ever ran.
  /// The attempt is counted here, at schedule time.
  void _scheduleCropDetection({bool knownVideo = false}) {
    if (_hdrSurface) return; // native surface: crop cannot apply
    final identity = _resumeKey;
    final cache =
        decodeCropCache(widget.settings.stringOf('portraitCropCacheV3', ''));
    final cached = cropFromCache(cache, identity);
    final trigger = decideCropTrigger(
      enabled: _autoCropEnabled,
      isAudio: _current.isAudio,
      knownVideo: knownVideo || _canvasW > 0,
      hasCachedCrop: cached.rect != null,
      cachedNone: cached.cachedNone,
    );
    if (trigger == CropTrigger.disabled || trigger == CropTrigger.audio) {
      // Not an attempt; but say why, once per file, instead of
      // leaving "尚未偵測" forever.
      if (_cropAttemptedKey != 'skip:$identity') {
        _cropAttemptedKey = 'skip:$identity';
        PortraitCropDiag.last =
            trigger == CropTrigger.disabled ? '未偵測（開關關閉）' : '未偵測（音訊）';
        _persistCropDiag();
      }
      return;
    }
    if (_cropAttemptedKey == identity) return; // already scheduled
    _cropAttemptedKey = identity;
    _cropScheduledAt = DateTime.now();
    _cropTimer?.cancel();
    _crop = null;
    _cropCanvasW = 0;
    _cropCanvasH = 0;
    _cropApplied = false;
    _cropDismissed = false;
    _cropAppliedCounted = false;
    final gen = ++_cropGen;
    _clearVideoCrop();
    PortraitCropDiag.beginAttempt('已排程偵測，等待畫面尺寸');
    _persistCropDiag();
    if (trigger == CropTrigger.cachedCrop) {
      _crop = cached.rect;
      _cropCanvasW = cached.canvasW;
      _cropCanvasH = cached.canvasH;
      PortraitCropDiag.last = '快取記錄有黑邊，直接套用';
      _persistCropDiag();
      _cropTimer = Timer(const Duration(milliseconds: 400), () {
        if (mounted && gen == _cropGen && !_cropDismissed) {
          _applyCrop(hint: false);
        }
      });
      return;
    }
    if (trigger == CropTrigger.cachedNone) {
      PortraitCropDiag.noCrop++;
      PortraitCropDiag.last = '快取記錄無黑邊，跳過偵測';
      _persistCropDiag();
      return;
    }
    // Grab frames from the identity when it is a content:// URI:
    // the playable source may be an fd:// the retriever cannot open.
    final source = identity.startsWith('content://') ? identity : _currentPath;
    _cropTimer = Timer(const Duration(milliseconds: 1500), () async {
      if (!mounted || gen != _cropGen) return;
      // Canvas size comes from the videoParams stream; give it a
      // few seconds so pixel detection is not skipped for nothing.
      // Even with no canvas, detectPortraitCrop still runs (its
      // fallback probe measures the canvas itself).
      for (var i = 0; i < 25 && _canvasW <= 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        if (!mounted || gen != _cropGen) return;
      }
      PortraitCropDiag.last = '偵測中（畫布 ${_canvasW}x$_canvasH）';
      _persistCropDiag();
      final result = await detectPortraitCrop(source,
          canvasW: _canvasW > 0 ? _canvasW : (_snap.videoWidth ?? 0),
          canvasH: _canvasH > 0 ? _canvasH : (_snap.videoHeight ?? 0),
          durationSeconds: _snap.duration.inSeconds);
      if (!mounted || gen != _cropGen) return;
      _persistCropDiag();
      if (result.definitive) {
        final updated =
            decodeCropCache(widget.settings.stringOf('portraitCropCacheV3', ''))
              ..[identity] =
                  cropCacheValue(result.rect, result.canvasW, result.canvasH);
        widget.settings
            .setStringSilent('portraitCropCacheV3', encodeCropCache(updated));
      }
      if (result.rect != null && !_cropDismissed) {
        _crop = result.rect;
        _cropCanvasW = result.canvasW;
        _cropCanvasH = result.canvasH;
        final elapsed = _cropScheduledAt == null
            ? Duration.zero
            : DateTime.now().difference(_cropScheduledAt!);
        if (shouldAutoApplyCrop(elapsedSinceOpen: elapsed)) {
          _applyCrop(hint: true);
        } else {
          // Detection finished mid-playback: transforming now is
          // the sudden black-bars jump. The result is cached, so
          // the next open applies it at the start; the manual
          // toggle can still turn it on for this viewing.
          PortraitCropDiag.last =
              '去黑邊偵測完成較晚（${elapsed.inSeconds}s），不中途套用，下次開啟自動套用';
          _persistCropDiag();
        }
      }
    });
  }

  /// Apply the crop at the display layer (see cropDisplayTransform
  /// for why video-crop alone was not visible through media_kit's
  /// texture). Also clears any video-crop a previous build set on
  /// this player so the two never stack.
  Future<void> _applyCrop({required bool hint}) async {
    final crop = _crop;
    if (crop == null) return;
    final platform = _player?.platform;
    if (platform is NativePlayer) {
      try {
        await platform
            .setProperty('video-crop', '')
            .timeout(const Duration(milliseconds: 800));
      } catch (_) {}
    }
    if (!mounted) return;
    final canvas = _effectiveCropCanvas;
    if (canvas.w <= 0 || canvas.h <= 0) {
      // Never count "applied" for a transform the surface cannot
      // render; say so in diagnostics instead (preview.33 showed
      // applied 1 over a plain landscape picture).
      PortraitCropDiag.last = '去黑邊套用失敗：畫布尺寸未知';
      _persistCropDiag();
      return;
    }
    final actualW = _canvasW > 0 ? _canvasW : (_snap.videoWidth ?? 0);
    final actualH = _canvasH > 0 ? _canvasH : (_snap.videoHeight ?? 0);
    if (!cropCanvasMatches(
        cropCanvasW: canvas.w,
        cropCanvasH: canvas.h,
        actualW: actualW,
        actualH: actualH)) {
      PortraitCropDiag.last =
          '去黑邊未套用：量測畫布 ${canvas.w}x${canvas.h} 與實際 ${actualW}x$actualH 比例不符';
      _persistCropDiag();
      return;
    }
    setState(() => _cropApplied = true);
    if (!_cropAppliedCounted) {
      _cropAppliedCounted = true;
      PortraitCropDiag.applied++;
    }
    PortraitCropDiag.last =
        '顯示層裁切 ${crop.w}x${crop.h}+${crop.x}+${crop.y}（畫布 ${canvas.w}x${canvas.h}）';
    _persistCropDiag();
    if (Platform.isAndroid) {
      // Present upright: hold portrait while the crop is active,
      // fullscreen included.
      SystemChrome.setPreferredOrientations(preferredOrientationsFor(
        cropApplied: true,
        fullscreen: _fullscreen,
        landscapeVideo: canvas.w > canvas.h,
      ));
    }
    if (hint) {
      setState(() => _gestureHint = '已去黑邊直立顯示');
      Future.delayed(const Duration(milliseconds: 1400), () {
        if (mounted && _gestureHint == '已去黑邊直立顯示') {
          setState(() => _gestureHint = null);
        }
      });
    }
  }

  Future<void> _clearVideoCrop() async {
    final platform = _player?.platform;
    if (platform is NativePlayer) {
      try {
        await platform
            .setProperty('video-crop', '')
            .timeout(const Duration(milliseconds: 800));
      } catch (_) {}
    }
    final wasApplied = _cropApplied;
    _cropApplied = false;
    if (wasApplied && Platform.isAndroid) {
      // Manual off restores the plain landscape presentation,
      // including the fullscreen rotation rule.
      SystemChrome.setPreferredOrientations(preferredOrientationsFor(
        cropApplied: false,
        fullscreen: _fullscreen,
        landscapeVideo: (_snap.videoWidth ?? 0) > (_snap.videoHeight ?? 0),
      ));
    }
  }

  /// Manual per-file toggle from the menus: off dismisses the crop
  /// for this file only; the setting and cache stay untouched.
  void _toggleCrop() {
    if (_cropApplied) {
      _cropDismissed = true;
      _clearVideoCrop();
      if (mounted) setState(() {});
    } else if (_crop != null) {
      _cropDismissed = false;
      _applyCrop(hint: false);
    }
  }

  bool _exiting = false;

  /// Back/close. Player-only mode (opened from another app) exits
  /// cleanly back to the source; library mode pops to the library.
  ///
  /// Player-only exit tears down BEFORE finishing the activity:
  /// stop the media session/foreground service and await engine
  /// disposal (libmpv handle, MediaCodec, detached fd). Finishing
  /// first left native teardown racing the next external open —
  /// reopening quickly crashed, and repeated crashes made the
  /// system suggest clearing cache.
  Future<void> _exitPlayer() async {
    if (_exiting) return;
    _exiting = true;
    if (widget.settings.boolOf('rememberPos', true)) {
      widget.settings
          .saveResume(_resumeKey, _snap.position, duration: _snap.duration);
    }
    if (widget.onExit != null) {
      _sessionTimer?.cancel();
      await OpenCoordinator.instance.stopMediaSession();
      await _engine.disposeAsync();
      await widget.onExit!();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  Future<void> _start() async {
    // Open first (known-working order from preview.16). Awaiting
    // setProperty before open left both platforms on a white screen
    // in preview.18.
    await _openAt(_index, resume: true);
    _applyQualitySettings();
    await _refreshStats();
  }

  Future<void> _openAt(int index, {required bool resume}) async {
    _index = index.clamp(0, _items.length - 1);
    _zoomScale = 1;
    _zoomOffset = Offset.zero;
    _pointers.clear();
    _panLast = null;
    _canvasW = 0;
    _canvasH = 0;
    _cropAttemptedKey = null;
    _copyFallbackTried = false;
    _lastSavedSecond = -1;
    if (mounted) setState(() => _error = null);
    _watchdogTimer?.cancel();
    final watchdogIndex = _index;
    _watchdogTimer = Timer(const Duration(seconds: 7), () {
      if (!mounted || _index != watchdogIndex || _error != null) return;
      final message = playbackWatchdogMessage(
        playing: _snap.playing,
        durationSeconds: _snap.duration.inSeconds,
        positionSeconds: _snap.position.inSeconds,
        isAudio: _current.isAudio,
        hasVideoParams: _videoLabel != null,
      );
      if (message != null) setState(() => _error = message);
    });
    // Schedule crop detection before awaiting open(): the open
    // future must never gate it (preview.32 attempts stayed 0).
    _scheduleCropDetection();
    try {
      await _engine.open(_currentPath);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
      return;
    }
    if (!mounted) return;
    // Native engine swaps its controller per file; rebuild so the
    // new video surface is inserted.
    if (mounted) setState(() {});
    widget.settings.addRecent(_resumeKey);
    _updateMediaSession();
    await _engine.setRate(_rate);
    if (resume) {
      final target = resumeTarget(
        // History off also means saved positions are not used,
        // not just not written.
        remember: widget.settings.boolOf('rememberPos', true) &&
            widget.settings.recordHistory,
        savedSeconds: widget.settings.resumePositions[_resumeKey] ?? 0,
        durationSeconds: _snap.duration.inSeconds,
      );
      if (target != null) {
        await _engine.seek(target);
        _lastSavedSecond = target.inSeconds;
      }
    }
    _wake();
  }

  /// Real decoder + dropped-frame numbers from mpv; hidden when unknown.
  Future<void> _refreshStats() async {
    final platform = _player?.platform;
    if (platform is! NativePlayer || !mounted) return;
    try {
      final hw = await platform
          .getProperty('hwdec-current')
          .timeout(const Duration(milliseconds: 800));
      final vo = int.tryParse(await platform.getProperty('frame-drop-count'));
      final dec =
          int.tryParse(await platform.getProperty('decoder-frame-drop-count'));
      final fps =
          double.tryParse(await platform.getProperty('estimated-vf-fps'));
      final br = int.tryParse(await platform.getProperty('video-bitrate'));
      final voName = await platform.getProperty('current-vo');
      final gpuApi = await platform.getProperty('gpu-api');
      if (!mounted) return;
      setState(() {
        _hwdecCurrent = hw;
        _droppedFrames =
            (vo == null && dec == null) ? null : (vo ?? 0) + (dec ?? 0);
        _fps = formatFps(fps);
        _bitrate = (br == null || br == 0)
            ? null
            : '${(br / 1000000).toStringAsFixed(1)} Mbps';
        _rendererActual = rendererChipLabel(
          requested: widget.settings.rendererMode,
          currentVo: voName,
          gpuApi: gpuApi,
        );
      });
      // Persist what actually ran (diagnostics) and, on Android,
      // say once if mpv fell back from gpu-next to gpu.
      if (widget.settings.rendererMode != RendererMode.standard &&
          voName.trim().isNotEmpty) {
        widget.settings.setStringSilent('rendererDiag',
            '渲染器 要求 ${widget.settings.rendererMode.name} · 實際 vo=$voName gpu-api=$gpuApi hwdec=$hw');
        if (voName.trim() != 'gpu-next' && !_rendererFallbackNoted) {
          _rendererFallbackNoted = true;
          if (mounted) {
            setState(() => _gestureHint = 'gpu-next 未啟用，已用標準渲染器播放');
          }
        }
      }
    } catch (_) {
      // Stats are best-effort; never break playback for them.
    }
  }

  Future<void> _applyQualitySettings() async {
    final platform = _player?.platform;
    if (platform is! NativePlayer) return;
    final s = widget.settings;
    // Windows: media_kit renders via ANGLE/OpenGL with an internal
    // dxva2-copy request; there is no gpu-next/d3d11 zero-copy path.
    // Requesting d3d11va keeps hardware decode where the interop allows
    // it, and the discrete-GPU exports in the runner keep the whole
    // pipeline off the iGPU. Shader cost is cut below instead.
    // Android: direct mediacodec zero-copy was verified on a real
    // device on 2026-12-15, so it defaults on. mediacodec-copy stays
    // as the fallback in the chain if zero-copy cannot initialize.
    final zeroCopy = Platform.isAndroid && s.boolOf('zeroCopyHwdec', true);
    final hwdec = switch (s.decodeMode) {
      'software' => 'no',
      'force' => Platform.isAndroid
          ? (zeroCopy ? 'mediacodec,mediacodec-copy' : 'mediacodec-copy')
          : 'd3d11va',
      _ => Platform.isAndroid
          ? (zeroCopy ? 'mediacodec,mediacodec-copy' : 'mediacodec-copy')
          : 'd3d11va,dxva2-copy',
    };
    // Every property goes through opt(): applied after open, each
    // individually guarded with a timeout, so one bad or hanging
    // property can never block or break playback.
    Future<void> opt(String k, String v) async {
      try {
        await platform
            .setProperty(k, v)
            .timeout(const Duration(milliseconds: 800));
      } catch (_) {}
    }

    final extreme = s.qualityPreset == QualityPreset.extreme;
    final heavy = s.qualityPreset == QualityPreset.high || extreme;
    await opt('hwdec', hwdec);
    await opt('scale', s.scaleAlgo);
    await opt('dscale', 'mitchell');
    await opt('cscale', extreme ? 'krigbilateral' : 'bilinear');
    await opt('scale-antiring', heavy ? '0.6' : '0');
    await opt('cscale-antiring', heavy ? '0.6' : '0');
    await opt('tone-mapping', s.toneMapping);
    await opt('hdr-compute-peak', extreme ? 'yes' : 'no');
    await opt('target-prim', 'auto');
    await opt('target-trc', 'auto');
    await opt('deband', s.deband ? 'yes' : 'no');
    await opt('deband-iterations', '1');
    await opt('deband-threshold', '35');
    // A/V sync + frame-rate matching: sync to the audio clock by
    // default; with interpolation, resample to the display refresh.
    await opt('video-sync', s.interpolation ? 'display-resample' : 'audio');
    await opt('interpolation', s.interpolation ? 'yes' : 'no');
    if (s.interpolation) {
      await opt('tscale', 'oversample');
    }
    await opt('sub-scale', (s.doubleOf('subtitleSize', 100) / 100).toString());
    await opt('sigmoid-upscaling', extreme ? 'yes' : 'no');
    // Playback mechanism: buffering, precise seek, sync helpers.
    // Buffer ahead without delaying the first frame, and keep the
    // cached range seekable so seeking back in a stream is instant.
    await opt('cache', 'yes');
    await opt('cache-secs', '30');
    await opt('cache-pause-initial', 'no');
    await opt('demuxer-seekable-cache', 'yes');
    await opt('demuxer-max-bytes', '64MiB');
    await opt('demuxer-max-back-bytes', '32MiB');
    // Precise (frame-accurate) seeking instead of keyframe jumps.
    await opt('hr-seek', 'yes');
    // Drop late frames at the video output rather than drifting
    // out of A/V sync.
    await opt('framedrop', 'vo');
    // Software decode uses all cores (0 = auto thread count).
    await opt('vd-lavc-threads', '0');
    // Interlaced sources (broadcast ts/m2ts) get deinterlaced;
    // progressive video is left untouched.
    await opt('deinterlace', 'auto');
    // Keep pitch natural at non-1.0 playback rates.
    await opt('audio-pitch-correction', 'yes');
    // Network streams: bigger read buffer, and give up on a dead
    // connection instead of hanging forever.
    await opt('stream-buffer-size', '512KiB');
    await opt('network-timeout', '10');
    await opt(
        'slang', s.boolOf('preferZhTw', true) ? 'zh-Hant,zh-TW,chi,zho' : '');
    await opt('sub-delay', '${s.doubleOf('subDelay', 0)}');
    await opt('audio-delay', '${s.doubleOf('audioDelay', 0)}');
    await opt('af', s.boolOf('loudnorm', false) ? 'loudnorm' : '');
    if (Platform.isWindows) {
      await opt('audio-spdif',
          s.boolOf('passthrough', false) ? 'ac3,eac3,dts,dts-hd,truehd' : '');
    }
  }

  void _wake() {
    if (!_overlayVisible) setState(() => _overlayVisible = true);
    _sessionTimer?.cancel();
    _pipTimer?.cancel();
    _watchdogTimer?.cancel();
    _hideTimer?.cancel();
    final sec = widget.settings.autoHideSeconds;
    if (sec > 10) return; // never hide
    _hideTimer = Timer(Duration(milliseconds: (sec * 1000).round()), () {
      if (mounted) setState(() => _overlayVisible = false);
    });
  }

  Rect? _globalRect(GlobalKey key) {
    final box = key.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  bool get _seekSuppressed =>
      _seekPointerId != null ||
      (_seekSuppressUntil != null &&
          DateTime.now().isBefore(_seekSuppressUntil!));

  // Slightly widened seek trigger: the layout row stays the original
  // 12dp; taps within 12dp above/below it also seek, unless they land
  // on a control button. Coordinate-based, so no layout change.
  void _onSeekPointerDown(PointerDownEvent e) {
    if (!_overlayVisible || _locked || _pinching) return;
    if (_seekPointerId != null) {
      return;
    }
    final dur = _snap.duration;
    if (dur.inMilliseconds == 0) return;
    final rect = _globalRect(_seekBarKey);
    if (rect == null) return;
    final zone =
        Rect.fromLTRB(rect.left, rect.top - 12, rect.right, rect.bottom + 12);
    if (!zone.contains(e.position)) return;
    for (final key in _buttonKeys.values) {
      final b = _globalRect(key);
      if (b != null && b.contains(e.position)) return;
    }
    _seekPointerId = e.pointer;
    _seekStartPos = _snap.position;
    final v =
        ((e.position.dx - rect.left - 6) / (rect.width - 12)).clamp(0.0, 1.0);
    _seekDownRatio = v;
    setState(() => _scrubRatio = v);
    _engine.seek(dur * v);
    _wake();
  }

  void _onSeekPointerMove(PointerMoveEvent e) {
    if (e.pointer != _seekPointerId || _pinching) return;
    final rect = _globalRect(_seekBarKey);
    if (rect == null) return;
    final v =
        ((e.position.dx - rect.left - 6) / (rect.width - 12)).clamp(0.0, 1.0);
    setState(() => _scrubRatio = v);
    _wake();
  }

  void _onSeekPointerEnd(PointerEvent e, {bool cancel = false}) {
    if (e.pointer != _seekPointerId) return;
    _seekPointerId = null;
    _seekSuppressUntil = DateTime.now().add(const Duration(milliseconds: 350));
    final v = _scrubRatio;
    if (!cancel &&
        !_pinching &&
        v != null &&
        _seekDownRatio != null &&
        (v - _seekDownRatio!).abs() > 0.001) {
      _engine.seek(_snap.duration * v);
    }
    _seekDownRatio = null;
    _seekStartPos = null;
    if (mounted) setState(() => _scrubRatio = null);
    _wake();
  }

  void _toggleOverlay() {
    if (_overlayVisible) {
      _sessionTimer?.cancel();
      _pipTimer?.cancel();
      _watchdogTimer?.cancel();
      _hideTimer?.cancel();
      setState(() => _overlayVisible = false);
    } else {
      _wake();
    }
  }

  Future<void> _toggleFullscreen() async {
    setState(() => _fullscreen = !_fullscreen);
    if (Platform.isWindows) {
      await windowManager.setFullScreen(_fullscreen);
    } else if (_fullscreen) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      // Cropped portrait content stays upright in fullscreen;
      // plain landscape video rotates; portrait video stays.
      await SystemChrome.setPreferredOrientations(preferredOrientationsFor(
        cropApplied: _cropApplied,
        fullscreen: true,
        landscapeVideo: (_snap.videoWidth ?? 0) > (_snap.videoHeight ?? 0),
      ));
    } else {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      await SystemChrome.setPreferredOrientations(preferredOrientationsFor(
        cropApplied: _cropApplied,
        fullscreen: false,
        landscapeVideo: (_snap.videoWidth ?? 0) > (_snap.videoHeight ?? 0),
      ));
    }
    _wake();
  }

  Future<void> _togglePip() async {
    if (!Platform.isAndroid || !widget.settings.boolOf('pip', true)) return;
    final floating = Floating();
    if (await floating.isPipAvailable) {
      await floating.enable(ImmediatePiP(
        aspectRatio: _pipAspect,
      ));
    }
    _wake();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.space) {
      _engine.playOrPause();
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      _engine.seek(_snap.position - const Duration(seconds: 10));
    } else if (key == LogicalKeyboardKey.arrowRight) {
      _engine.seek(_snap.position + const Duration(seconds: 10));
    } else if (key == LogicalKeyboardKey.arrowUp) {
      _setVolumeUnified(_displayVolume + 5);
    } else if (key == LogicalKeyboardKey.arrowDown) {
      _setVolumeUnified(_displayVolume - 5);
    } else if (key == LogicalKeyboardKey.keyF) {
      _toggleFullscreen();
    } else if (key == LogicalKeyboardKey.keyV && !_native) {
      final current = _player!.state.track.subtitle;
      if (current.id == 'no') {
        _player!.setSubtitleTrack(SubtitleTrack.auto());
      } else {
        _player!.setSubtitleTrack(SubtitleTrack.no());
      }
    } else if (key == LogicalKeyboardKey.keyQ && !_native) {
      _showDecoderPanel();
    } else if (key == LogicalKeyboardKey.keyS && !_native) {
      _screenshot();
    } else if (key == LogicalKeyboardKey.keyM) {
      _toggleMute();
    } else if (key == LogicalKeyboardKey.keyN) {
      if (_index + 1 < _items.length) _openAt(_index + 1, resume: true);
    } else if (key == LogicalKeyboardKey.keyP) {
      if (_index > 0) _openAt(_index - 1, resume: true);
    } else if (key == LogicalKeyboardKey.equal ||
        key == LogicalKeyboardKey.add) {
      _rate = (_rate + 0.25).clamp(0.25, 3.0);
      _engine.setRate(_rate);
      widget.settings.setDouble('playbackRate', _rate);
    } else if (key == LogicalKeyboardKey.minus) {
      _rate = (_rate - 0.25).clamp(0.25, 3.0);
      _engine.setRate(_rate);
      widget.settings.setDouble('playbackRate', _rate);
    } else if (key == LogicalKeyboardKey.escape && _fullscreen) {
      _toggleFullscreen();
    } else {
      return KeyEventResult.ignored;
    }
    _wake();
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    PlayerActivity.exit();
    OpenCoordinator.instance.stopMediaSession();
    if (Platform.isAndroid) {
      Floating().cancelOnLeavePiP().catchError((_) {});
    }
    _sessionTimer?.cancel();
    _pipTimer?.cancel();
    _watchdogTimer?.cancel();
    _cropTimer?.cancel();
    _cropGen++;
    _hideTimer?.cancel();
    _sleepTimer?.cancel();
    _statsTimer?.cancel();
    _zoomHintTimer?.cancel();
    for (final sub in _subs) {
      sub.cancel();
    }
    if (widget.settings.boolOf('rememberPos', true)) {
      widget.settings
          .saveResume(_resumeKey, _snap.position, duration: _snap.duration);
    }
    _focusNode.dispose();
    WakelockPlus.disable();
    if (_fullscreen && Platform.isWindows) {
      windowManager.setFullScreen(false);
    }
    if (Platform.isWindows && widget.onExit == null) {
      // Back to the library: bring the normal caption bar back.
      // Player-only mode closes the window, so no restore flash.
      unawaited(windowManager.setTitleBarStyle(TitleBarStyle.normal));
    }
    if (_fullscreen) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    if (_fullscreen || _cropApplied) {
      SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    }
    _engine.dispose();
    super.dispose();
  }

  String _fmt(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '${d.inMinutes}:$s';
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final narrow = width < 600;
    final s = widget.settings;
    return PopScope(
      // Player-only mode: system back exits to the source app
      // instead of landing in the library.
      canPop: widget.onExit == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _exitPlayer();
      },
      child: DropTarget(
        enable: Platform.isWindows,
        onDragDone: (details) async {
          if (!Platform.isWindows) return;
          final media = <OpenItem>[];
          for (final f in details.files) {
            final ext = extensionOf(f.path);
            if (isSubtitleExtension(ext)) {
              await _player?.setSubtitleTrack(SubtitleTrack.uri(f.path));
              if (mounted) {
                setState(() => _gestureHint = '已載入字幕');
                Future.delayed(const Duration(milliseconds: 1200), () {
                  if (mounted) setState(() => _gestureHint = null);
                });
              }
            } else if (isMediaExtension(ext)) {
              media
                  .add(OpenItem(source: f.path, title: titleForSource(f.path)));
            }
          }
          if (media.isNotEmpty && mounted) {
            setState(() => _items = media);
            _openAt(0, resume: true);
          }
          _wake();
        },
        child: Focus(
          focusNode: _focusNode,
          autofocus: true,
          onKeyEvent: _onKey,
          child: Scaffold(
            // Windows gpu-next draws behind the Flutter window: the
            // scaffold must stay transparent or it occludes the video.
            backgroundColor: _hdrSurface ? Colors.transparent : Colors.black,
            // Video fills the whole window: no reserved strips above
            // or below (the info text overlays the video instead).
            // Remaining black is only the video's own aspect ratio.
            // No SafeArea: its insets (status bar / nav / cutout)
            // left black bands on three sides on Android too.
            // Overlay bars pad themselves by viewPadding instead.
            body: Listener(
              onPointerDown: (e) {
                _onSeekPointerDown(e);
                _onZoomPointerDown(e);
              },
              onPointerMove: (e) {
                _onSeekPointerMove(e);
                _onZoomPointerMove(e);
              },
              onPointerUp: (e) {
                _onSeekPointerEnd(e);
                _onZoomPointerEnd(e);
              },
              onPointerCancel: (e) {
                _onSeekPointerEnd(e, cancel: true);
                _onZoomPointerEnd(e);
              },
              onPointerSignal: (event) {
                if (event is PointerScrollEvent && Platform.isWindows) {
                  // Ctrl+wheel zooms around the cursor; plain
                  // wheel keeps controlling volume.
                  if (HardwareKeyboard.instance.isControlPressed) {
                    if (_locked) return;
                    final old = _zoomScale;
                    final next = wheelZoomScale(
                        scale: old, scrollDeltaY: event.scrollDelta.dy);
                    setState(() {
                      _zoomOffset = clampZoomOffset(
                        offset: zoomOffsetAround(
                            offset: _zoomOffset,
                            oldScale: old,
                            newScale: next,
                            focal: event.localPosition),
                        scale: next,
                        viewport: _surfaceSize,
                      );
                      _zoomScale = next;
                      if (_zoomScale == 1) _zoomOffset = Offset.zero;
                    });
                    _showZoomHint();
                    _wake();
                    return;
                  }
                  final vol = (_displayVolume - event.scrollDelta.dy.sign * 5)
                      .clamp(0, 100)
                      .toDouble();
                  _setVolumeUnified(vol);
                  setState(() => _gestureHint = '音量 ${vol.round()}%');
                  Future.delayed(const Duration(milliseconds: 800), () {
                    if (mounted) setState(() => _gestureHint = null);
                  });
                  _wake();
                }
              },
              child: MouseRegion(
                onHover: (_) => _wake(),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _locked
                      ? () => setState(() => _gestureHint = '已鎖定，點鎖頭解鎖')
                      : s.boolOf('gTap', true)
                          ? () {
                              if (_seekSuppressed) return;
                              _toggleOverlay();
                            }
                          : null,
                  onSecondaryTapDown: Platform.isWindows
                      ? (d) => _showContextMenu(d.globalPosition)
                      : null,
                  onDoubleTapDown: s.boolOf('gDouble', true)
                      ? (d) {
                          if (_locked || _pinching || _seekPointerId != null) {
                            return;
                          }
                          final pos = _snap.position;
                          if (d.localPosition.dx < width * 0.4) {
                            _engine.seek(pos - const Duration(seconds: 10));
                          } else if (d.localPosition.dx > width * 0.6) {
                            _engine.seek(pos + const Duration(seconds: 10));
                          } else {
                            // Centre: reset zoom to 1 if zoomed,
                            // otherwise nothing (no fixed fill
                            // jump); sides keep +-10s seek.
                            _resetZoom();
                          }
                          _wake();
                        }
                      : null,
                  onHorizontalDragStart:
                      Platform.isAndroid && s.boolOf('gSeek', true)
                          ? (d) {
                              if (_pinching ||
                                  _zoomActive ||
                                  _seekPointerId != null) {
                                return;
                              }
                              _dragStartX = d.localPosition.dx;
                              _dragStartPos = _snap.position;
                            }
                          : null,
                  onHorizontalDragUpdate: Platform.isAndroid &&
                          s.boolOf('gSeek', true)
                      ? (d) {
                          if (_pinching ||
                              _zoomActive ||
                              _seekPointerId != null) {
                            return;
                          }
                          final deltaSec =
                              (d.localPosition.dx - _dragStartX) / width * 120;
                          final target = _dragStartPos +
                              Duration(seconds: deltaSec.round());
                          setState(() => _gestureSeekTarget =
                              target.isNegative ? Duration.zero : target);
                        }
                      : null,
                  onHorizontalDragEnd:
                      Platform.isAndroid && s.boolOf('gSeek', true)
                          ? (_) {
                              if (_pinching ||
                                  _zoomActive ||
                                  _seekPointerId != null) {
                                return;
                              }
                              final target = _gestureSeekTarget;
                              if (target != null) _engine.seek(target);
                              setState(() => _gestureSeekTarget = null);
                              _wake();
                            }
                          : null,
                  onVerticalDragUpdate: Platform.isAndroid &&
                          s.boolOf('gVolume', true)
                      ? (d) async {
                          if (_pinching ||
                              _zoomActive ||
                              _seekPointerId != null) {
                            return;
                          }
                          final dy = -d.delta.dy / 200;
                          if (d.localPosition.dx < width / 2) {
                            _brightness = (_brightness + dy).clamp(0.05, 1.0);
                            try {
                              await ScreenBrightness()
                                  .setApplicationScreenBrightness(_brightness);
                            } catch (_) {}
                            if (mounted) {
                              setState(() => _gestureHint =
                                  '亮度 ${(_brightness * 100).round()}%');
                            }
                          } else {
                            final vol = (_displayVolume + dy * 100)
                                .clamp(0, 100)
                                .toDouble();
                            _setVolumeUnified(vol);
                            setState(() => _gestureHint = '音量 ${vol.round()}%');
                          }
                        }
                      : null,
                  onVerticalDragEnd: (_) => setState(() => _gestureHint = null),
                  onLongPressStart:
                      Platform.isAndroid && s.boolOf('gLongPress', true)
                          ? (_) {
                              if (_pinching ||
                                  _zoomActive ||
                                  _seekPointerId != null) {
                                return;
                              }
                              _longPressSpeed = true;
                              _engine.setRate(2.0);
                              setState(() => _gestureHint = '2.0×');
                            }
                          : null,
                  onLongPressEnd: (_) {
                    if (_longPressSpeed) {
                      _longPressSpeed = false;
                      _engine.setRate(_rate);
                      setState(() => _gestureHint = null);
                    }
                  },
                  child: Stack(
                    key: _surfaceKey,
                    fit: StackFit.expand,
                    children: [
                      _videoSurface(),
                      if (_current.isAudio && _error == null)
                        Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.music_note_outlined,
                                  size: 64, color: Colors.white38),
                              const SizedBox(height: 12),
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 32),
                                child: Text(_currentTitle,
                                    textAlign: TextAlign.center,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        color: Colors.white70, fontSize: 14)),
                              ),
                            ],
                          ),
                        ),
                      if (_preparingCopy)
                        Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              CircularProgressIndicator(
                                  value: _copyRatio, color: Colors.white70),
                              const SizedBox(height: 12),
                              Text(
                                  _copyRatio == null
                                      ? '正在複製檔案…'
                                      : '正在複製檔案 ${(_copyRatio! * 100).round()}%',
                                  style: const TextStyle(
                                      color: Colors.white70, fontSize: 13)),
                            ],
                          ),
                        ),
                      if (_error != null)
                        Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Text('播放失敗',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600)),
                                const SizedBox(height: 6),
                                Text('$_error',
                                    textAlign: TextAlign.center,
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        color: Colors.white54, fontSize: 11.5)),
                                const SizedBox(height: 14),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    FilledButton(
                                      onPressed: () =>
                                          _openAt(_index, resume: true),
                                      child: const Text('重試'),
                                    ),
                                    if (classifySource(_resumeKey) ==
                                        OpenSourceKind.contentUri) ...[
                                      const SizedBox(width: 10),
                                      FilledButton(
                                        onPressed: _retryViaCopy,
                                        child: const Text('複製檔案後播放'),
                                      ),
                                    ],
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ValueListenableBuilder<EngineSnapshot>(
                        valueListenable: _engine.snapshot,
                        builder: (_, snap, __) => snap.buffering
                            ? const Center(
                                child: CircularProgressIndicator(
                                    color: Colors.white70))
                            : const SizedBox.shrink(),
                      ),
                      if (_gestureHint != null)
                        Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 8),
                            decoration: BoxDecoration(
                              color: Colors.black54,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(_gestureHint!,
                                style: const TextStyle(
                                    color: Colors.white, fontSize: 14)),
                          ),
                        ),
                      _scrubCenter(),
                      if (!_locked) ...[
                        _topBar(),
                        _bottomBar(narrow),
                        _infoOverlay(narrow),
                      ] else
                        Positioned(
                          left: 16,
                          bottom: 16,
                          child: _bareIcon(Icons.lock_outline,
                              label: '解鎖',
                              onTap: () => setState(() {
                                    _locked = false;
                                    _gestureHint = null;
                                    _wake();
                                  })),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // --- Zoom -----------------------------------------------------
  // Division of labour (user-approved): one finger keeps seek /
  // brightness / volume / tap / long-press; two fingers pinch
  // (linear: scale follows finger-distance ratio continuously);
  // while zoomed one finger pans; double-tap centre resets to
  // 1x only, double-tap sides keep +-10s. Raw pointers are
  // tracked here so pinch never enters the drag arena.

  void _showZoomHint() {
    _zoomHintTimer?.cancel();
    setState(() => _gestureHint = zoomHintLabel(_zoomScale));
    _zoomHintTimer = Timer(const Duration(milliseconds: 800), () {
      if (mounted && _gestureHint == zoomHintLabel(_zoomScale)) {
        setState(() => _gestureHint = null);
      }
    });
  }

  void _onZoomPointerDown(PointerDownEvent e) {
    if (_locked || _current.isAudio) return;
    if (_hdrSurface) {
      if (_pointers.isEmpty && mounted) {
        setState(() => _gestureHint = 'gpu-next 模式不支援縮放與去黑邊');
      }
      return;
    }
    // Mouse only pans (when zoomed); touch/stylus pinch + pan.
    _pointers[e.pointer] = e.localPosition;
    if (_pointers.length == 2) {
      final pts = _pointers.values.toList();
      _pinchStartDist = (pts[0] - pts[1]).distance;
      _pinchStartScale = _zoomScale;
      _pinchStartFocal = (pts[0] + pts[1]) / 2;
      _pinchStartOffset = _zoomOffset;
      _panLast = null;
      // A seek hint from the first finger must not land.
      if (_gestureHint != null && _gestureHint!.contains('s  ')) {
        setState(() => _gestureHint = null);
      }
    } else if (_pointers.length == 1 && _zoomActive) {
      _panLast = e.localPosition;
    }
  }

  void _onZoomPointerMove(PointerMoveEvent e) {
    if (!_pointers.containsKey(e.pointer)) return;
    _pointers[e.pointer] = e.localPosition;
    if (_pointers.length >= 2) {
      final pts = _pointers.values.take(2).toList();
      final r = pinchZoom(
        startScale: _pinchStartScale,
        startOffset: _pinchStartOffset,
        startFocal: _pinchStartFocal,
        startDistance: _pinchStartDist,
        focal: (pts[0] + pts[1]) / 2,
        distance: (pts[0] - pts[1]).distance,
        viewport: _surfaceSize,
      );
      setState(() {
        _zoomScale = r.scale;
        _zoomOffset = r.offset;
        _gestureHint = zoomHintLabel(_zoomScale);
      });
    } else if (_zoomActive && _panLast != null) {
      final delta = e.localPosition - _panLast!;
      _panLast = e.localPosition;
      setState(() {
        _zoomOffset = clampZoomOffset(
          offset: _zoomOffset + delta,
          scale: _zoomScale,
          viewport: _surfaceSize,
        );
      });
    }
  }

  void _onZoomPointerEnd(PointerEvent e) {
    final wasPinching = _pointers.length >= 2;
    _pointers.remove(e.pointer);
    if (_pointers.length < 2 && wasPinching) {
      // No snap-back: the scale stays exactly where the fingers
      // left it. Pinch back to 1x or double-tap centre to reset.
      if (_zoomScale <= 1) _zoomOffset = Offset.zero;
      _showZoomHint();
      _wake();
    }
    if (_pointers.isEmpty) _panLast = null;
    if (_pointers.length == 1 && _zoomActive) {
      _panLast = _pointers.values.first;
    }
  }

  void _resetZoom() {
    if (!_zoomActive) return;
    setState(() {
      _zoomScale = 1;
      _zoomOffset = Offset.zero;
    });
    _showZoomHint();
  }

  /// Video surface, display-cropped when portrait auto-crop is on.
  Widget _videoSurface() {
    if (_hdrSurface) return _engine.buildVideo(fit: _fit);
    final surface = _croppedSurface();
    if (!_zoomActive) return surface;
    // Zoom wraps the (possibly cropped) surface only: overlay bars
    // and subtitles are siblings in the Stack and never scale.
    return ClipRect(
      child: Transform(
        alignment: Alignment.topLeft,
        transform: Matrix4.identity()
          ..translateByDouble(_zoomOffset.dx, _zoomOffset.dy, 0, 1)
          ..scaleByDouble(_zoomScale, _zoomScale, 1, 1),
        child: surface,
      ),
    );
  }

  Widget _croppedSurface() {
    final video = _engine.buildVideo(fit: _fit);
    final crop = _crop;
    final canvas = _effectiveCropCanvas;
    if (!_cropApplied || crop == null || canvas.w <= 0 || canvas.h <= 0) {
      return video;
    }
    return LayoutBuilder(
      builder: (_, constraints) {
        final t = cropDisplayTransform(
          viewportW: constraints.maxWidth,
          viewportH: constraints.maxHeight,
          canvasW: canvas.w,
          canvasH: canvas.h,
          crop: crop,
          cover: _fit == BoxFit.cover,
        );
        return ClipRect(
          child: Transform(
            // cropDisplayTransform maps widget coordinates from the
            // top-left origin; pin the alignment so no centring
            // offset is folded into the matrix.
            alignment: Alignment.topLeft,
            transform: Matrix4.identity()
              ..translateByDouble(t.tx, t.ty, 0, 1)
              ..scaleByDouble(t.scale, t.scale, 1, 1),
            child: video,
          ),
        );
      },
    );
  }

  bool _show(PlayerDisplayItem item) => widget.settings.showPlayerItem(item);

  /// Centre scrub display: current / total on one baseline, the
  /// signed delta centred under the slash. Shown while dragging
  /// the seek bar or horizontal-drag seeking; nothing widens
  /// beside the seek bar itself.
  Widget _scrubCenter() {
    final dur = _snap.duration;
    Duration? target;
    Duration? start;
    if (_scrubRatio != null && dur.inMilliseconds > 0) {
      target = dur * _scrubRatio!;
      start = _seekStartPos;
    } else if (_gestureSeekTarget != null) {
      target = _gestureSeekTarget;
      start = _dragStartPos;
    }
    if (target == null || dur.inMilliseconds == 0) {
      return const SizedBox.shrink();
    }
    final posText = _fmt(target);
    final durText = _fmt(dur);
    // Fraction of the line where the slash sits (tabular figures
    // make character count a good proxy), so the delta can align
    // under the slash even when the two sides differ in length.
    final slashFraction =
        (posText.length + 1) / (posText.length + 3 + durText.length);
    return Center(
      child: Container(
        key: const Key('scrubCenter'),
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
        decoration: BoxDecoration(
          color: const Color(0xCC14181D),
          borderRadius: BorderRadius.circular(14),
        ),
        child: IntrinsicWidth(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '$posText / $durText',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 26,
                  fontWeight: FontWeight.w600,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              if (start != null)
                Align(
                  alignment: Alignment(slashFraction * 2 - 1, 0),
                  child: Text(
                    seekDeltaLabel(target - start),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.primary,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _topBar() {
    final showDecoder = _show(PlayerDisplayItem.decoder);
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: AnimatedOpacity(
        opacity: _overlayVisible ? 1 : 0,
        duration: const Duration(milliseconds: 220),
        child: IgnorePointer(
          ignoring: !_overlayVisible,
          child: Container(
            key: const Key('topBar'),
            padding: EdgeInsets.fromLTRB(
                12, 10 + MediaQuery.viewPaddingOf(context).top, 12, 24),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x99000000), Colors.transparent],
              ),
            ),
            child: Row(
              children: [
                _bareIcon(Icons.arrow_back_ios_new,
                    label: '返回', size: 18, onTap: _exitPlayer),
                const SizedBox(width: 10),
                Expanded(
                  child: Platform.isWindows
                      // Translucent caption: drag to move, double-tap
                      // to maximize/restore (DragToMoveArea), fused
                      // into the auto-hiding top bar.
                      ? DragToMoveArea(
                          child: Container(
                            alignment: Alignment.centerLeft,
                            height: 32,
                            child: Text(
                              _currentTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w600),
                            ),
                          ),
                        )
                      : Text(
                          _currentTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600),
                        ),
                ),
                if (showDecoder &&
                    _hwdecCurrent != null &&
                    _hwdecCurrent!.isNotEmpty) ...[
                  // Decoder chip is the quick-adjust entry now that
                  // the bottom bar carries no decode/quality item.
                  Semantics(
                    button: true,
                    label: '解碼器快速調整',
                    child: InkWell(
                      key: const Key('decoderChip'),
                      borderRadius: BorderRadius.circular(6),
                      onTap: _native ? null : _showDecoderPanel,
                      child: _chip(_hwdecCurrent == 'no' ? '軟解' : '硬解'),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                if (showDecoder && _rendererActual != null) ...[
                  _chip(_rendererActual!),
                  const SizedBox(width: 6),
                ],
                if (_show(PlayerDisplayItem.resolution) &&
                    qualityChipLabel(_videoLabel, _fps) != null)
                  _chip(qualityChipLabel(_videoLabel, _fps)!),
                if (showDecoder && _native)
                  ValueListenableBuilder<EngineSnapshot>(
                    valueListenable: _engine.snapshot,
                    builder: (_, snap, __) => _chip(
                        '${nativeEngineLabel(isAndroid: Platform.isAndroid, isWindows: Platform.isWindows)}'
                        '${snap.videoWidth != null && snap.videoHeight != null ? ' · ${snap.videoWidth}×${snap.videoHeight}' : ''}'),
                  ),
                if (Platform.isWindows && !_fullscreen) ...[
                  const SizedBox(width: 10),
                  _windowButton(
                      Icons.remove, '縮小視窗', () => windowManager.minimize()),
                  _windowButton(
                      _windowMaximized
                          ? Icons.filter_none_outlined
                          : Icons.crop_square_outlined,
                      _windowMaximized ? '還原視窗' : '最大化視窗',
                      _toggleWindowMaximized),
                  _windowButton(Icons.close, '關閉視窗', _exitPlayer, danger: true),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _toggleWindowMaximized() async {
    if (await windowManager.isMaximized()) {
      await windowManager.unmaximize();
      if (mounted) setState(() => _windowMaximized = false);
    } else {
      await windowManager.maximize();
      if (mounted) setState(() => _windowMaximized = true);
    }
    _wake();
  }

  /// Translucent window caption button fused into the top bar.
  Widget _windowButton(IconData icon, String label, VoidCallback onTap,
      {bool danger = false}) {
    return Semantics(
      button: true,
      label: label,
      child: InkWell(
        key: Key('windowBtn-$label'),
        borderRadius: BorderRadius.circular(8),
        hoverColor: danger
            ? const Color(0xCCE81123)
            : Colors.white.withValues(alpha: 0.14),
        onTap: onTap,
        child: Container(
          width: 40,
          height: 30,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.28),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, size: 15, color: Colors.white),
        ),
      ),
    );
  }

  /// Optional tool buttons (default off in display settings).
  /// Libmpv-only tools hide on the native engine, never fake.
  List<Widget> _extraTools() {
    return [
      if (_show(PlayerDisplayItem.audio) && !_native)
        _bareIcon(Icons.audiotrack_outlined,
            label: '音軌', onTap: () => _showTrackMenu(subtitle: false)),
      if (_show(PlayerDisplayItem.queue) && _hasQueue)
        _bareIcon(Icons.playlist_play, label: '播放佇列', onTap: _showQueueMenu),
      if (_show(PlayerDisplayItem.chapter) && !_native)
        _bareIcon(Icons.bookmark_outline,
            label: '下一章節', onTap: () => _skipChapter(1)),
      if (_show(PlayerDisplayItem.abLoop) && !_native)
        _bareIcon(Icons.repeat, label: 'A-B 循環', onTap: _toggleAbLoop),
      if (_show(PlayerDisplayItem.screenshot) && !_native)
        _bareIcon(Icons.photo_camera_outlined, label: '截圖', onTap: _screenshot),
      if (_show(PlayerDisplayItem.sleep))
        _bareIcon(Icons.bedtime_outlined, label: '睡眠定時', onTap: _showSleepMenu),
      if (_show(PlayerDisplayItem.lock))
        _bareIcon(Icons.lock_outline, label: '鎖定控制', onTap: () {
          setState(() {
            _locked = true;
            _overlayVisible = false;
          });
        }),
    ];
  }

  Widget _bottomBar(bool narrow) {
    final extras = _extraTools();
    // Right group: equal 32dp boxes, equal spacing (none), one row.
    final rightGroup = <Widget>[
      if (_show(PlayerDisplayItem.speed)) _speedButton(),
      if (_show(PlayerDisplayItem.subtitle) && !_native)
        _bareIcon(Icons.closed_caption_outlined,
            label: '字幕', onTap: () => _showTrackMenu(subtitle: true)),
      if (_show(PlayerDisplayItem.pip) && Platform.isAndroid)
        _bareIcon(Icons.picture_in_picture_alt_outlined,
            label: '子母畫面', onTap: _togglePip),
      _bareIcon(_fullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
          label: _fullscreen ? '離開全螢幕' : '全螢幕', onTap: _toggleFullscreen),
    ];
    final transport = <Widget>[
      _bareIcon(Icons.skip_previous,
          label: '上一部', size: 21, enabled: _index > 0, onTap: () {
        if (_index > 0) _openAt(_index - 1, resume: true);
        _wake();
      }),
      if (!narrow && _show(PlayerDisplayItem.skip10))
        _bareIcon(Icons.replay_10, label: '快退 10 秒', onTap: () {
          _engine.seek(_snap.position - const Duration(seconds: 10));
          _wake();
        }),
      ValueListenableBuilder<EngineSnapshot>(
        valueListenable: _engine.snapshot,
        builder: (_, snap, __) => _bareIcon(
          snap.playing ? Icons.pause : Icons.play_arrow,
          label: snap.playing ? '暫停' : '播放',
          size: 24,
          onTap: () {
            _engine.playOrPause();
            _wake();
          },
        ),
      ),
      if (!narrow && _show(PlayerDisplayItem.skip10))
        _bareIcon(Icons.forward_10, label: '快進 10 秒', onTap: () {
          _engine.seek(_snap.position + const Duration(seconds: 10));
          _wake();
        }),
      _bareIcon(Icons.skip_next,
          label: '下一部',
          size: 21,
          enabled: _index + 1 < _items.length, onTap: () {
        if (_index + 1 < _items.length) {
          _openAt(_index + 1, resume: true);
        }
        _wake();
      }),
    ];
    return Positioned(
      left: narrow ? 8 : 12,
      right: narrow ? 8 : 12,
      bottom: (narrow ? 8 : 12) + MediaQuery.viewPaddingOf(context).bottom,
      child: AnimatedSlide(
        offset: _overlayVisible ? Offset.zero : const Offset(0, 0.25),
        duration: const Duration(milliseconds: 220),
        child: AnimatedOpacity(
          opacity: _overlayVisible ? 1 : 0,
          duration: const Duration(milliseconds: 220),
          child: IgnorePointer(
            ignoring: !_overlayVisible,
            child: Container(
              key: const Key('bottomBar'),
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 8),
              decoration: BoxDecoration(
                color: const Color(0xD90E1116),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                    color: Colors.white.withValues(alpha: 0.14), width: 0.7),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _seekBar(),
                  Row(
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            if (_show(PlayerDisplayItem.time))
                              Flexible(child: _timeText(narrow)),
                            if (!narrow && _show(PlayerDisplayItem.volume))
                              _volumeControl(),
                            if (!narrow) ...extras,
                          ],
                        ),
                      ),
                      Row(mainAxisSize: MainAxisSize.min, children: transport),
                      Expanded(
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: rightGroup,
                        ),
                      ),
                    ],
                  ),
                  if (narrow && extras.isNotEmpty)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: extras,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _volumeControl() {
    return ValueListenableBuilder<EngineSnapshot>(
      valueListenable: _engine.snapshot,
      builder: (_, snap, __) {
        final vol = _displayVolume;
        return Row(mainAxisSize: MainAxisSize.min, children: [
          _bareIcon(vol <= 0 ? Icons.volume_off : Icons.volume_up,
              label: vol <= 0 ? '取消靜音' : '靜音', onTap: () {
            _toggleMute();
            _wake();
          }),
          // Longer track, pulled up against the speaker icon: the
          // old 62dp box with default overlay padding left a short
          // track floating far from the glyph (2026-12-23).
          SizedBox(
            key: const Key('volumeSlider'),
            width: 118,
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 8),
              ),
              child: Slider(
                value: vol.clamp(0, 100),
                max: 100,
                onChanged: (v) {
                  _setVolumeUnified(v);
                  _wake();
                },
              ),
            ),
          ),
        ]);
      },
    );
  }

  Widget _seekBar() {
    return ValueListenableBuilder<EngineSnapshot>(
      valueListenable: _engine.snapshot,
      builder: (_, snap, __) {
        final pos = snap.position;
        final dur = snap.duration;
        final ratio = dur.inMilliseconds == 0
            ? 0.0
            : pos.inMilliseconds / dur.inMilliseconds;
        final buffer = snap.buffer;
        final bufferRatio = dur.inMilliseconds == 0
            ? 0.0
            : (buffer.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0);
        final shown = (_scrubRatio ?? ratio).clamp(0.0, 1.0);
        // No seconds text beside/above the bar while scrubbing:
        // _scrubCenter shows it mid-screen instead.
        return Column(mainAxisSize: MainAxisSize.min, children: [
          // Layout unchanged: 12dp row, 4dp track, 12dp thumb.
          // The trigger is slightly widened by coordinate checks in
          // _onSeekPointerDown (12dp above/below, buttons excluded).
          LayoutBuilder(builder: (context, constraints) {
            final width = constraints.maxWidth;
            return Semantics(
              slider: true,
              label: '播放進度',
              value: '${(shown * 100).round()}%',
              increasedValue: '${((shown + 0.05).clamp(0, 1) * 100).round()}%',
              decreasedValue: '${((shown - 0.05).clamp(0, 1) * 100).round()}%',
              onIncrease: () => _engine.seek(dur * (shown + 0.05).clamp(0, 1)),
              onDecrease: () => _engine.seek(dur * (shown - 0.05).clamp(0, 1)),
              child: SizedBox(
                key: _seekBarKey,
                height: 12,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Positioned(
                      left: 6,
                      right: 6,
                      child: Container(
                        key: const Key('seekTrack'),
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.white12,
                          borderRadius: BorderRadius.circular(2),
                        ),
                        child: Stack(children: [
                          FractionallySizedBox(
                            widthFactor: bufferRatio,
                            child: Container(
                              decoration: BoxDecoration(
                                color: Colors.white24,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                          FractionallySizedBox(
                            widthFactor: shown,
                            child: Container(
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                        ]),
                      ),
                    ),
                    Positioned(
                      left: 6 + shown * (width - 12) - 6,
                      child: Container(
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),
        ]);
      },
    );
  }

  Widget _timeText(bool narrow) {
    return ValueListenableBuilder<EngineSnapshot>(
      valueListenable: _engine.snapshot,
      builder: (_, snap, __) {
        final pos = snap.position;
        final dur = snap.duration;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              '${_fmt(pos)} / ${_fmt(dur)}',
              maxLines: 1,
              softWrap: false,
              style: const TextStyle(color: Colors.white, fontSize: 12),
            ),
          ),
        );
      },
    );
  }

  /// Speed gauge: no text, needle centered at 1.0x,
  /// deflecting right (faster) / left (slower), linear with rate.
  Widget _speedButton() {
    return InkWell(
      key: _buttonKeys.putIfAbsent('speed', GlobalKey.new),
      borderRadius: BorderRadius.circular(8),
      onTap: _showSpeedSlider,
      child: SizedBox(
        key: const Key('speedGaugeIcon'),
        width: 32,
        height: 32,
        child: CustomPaint(painter: _GaugePainter(rate: _rate)),
      ),
    );
  }

  Widget _bareIcon(IconData icon,
      {double size = 19,
      required String label,
      required VoidCallback onTap,
      bool enabled = true}) {
    // Icon-only visually (no tooltip per design), but labelled for
    // screen readers. Disabled (e.g. no previous item) stays
    // visible dimmed: prev/next are fixed elements.
    return Semantics(
      button: true,
      label: label,
      child: InkWell(
        key: _buttonKeys.putIfAbsent(label, GlobalKey.new),
        borderRadius: BorderRadius.circular(8),
        onTap: enabled ? onTap : null,
        child: SizedBox(
          width: 32,
          height: 32,
          child: Icon(icon,
              color: enabled ? Colors.white : Colors.white30, size: size),
        ),
      ),
    );
  }

  Widget _chip(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.black45,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Colors.white38),
      ),
      child: Text(text,
          maxLines: 1,
          softWrap: false,
          style: const TextStyle(
              color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600)),
    );
  }

  /// Bitrate + dropped frames, overlaid on the video above the
  /// bottom bar (it used to reserve a strip under the video,
  /// which read as a black frame around the picture). Fades with
  /// the rest of the overlay; nothing known -> nothing shown.
  Widget _infoOverlay(bool narrow) {
    if (!_show(PlayerDisplayItem.info)) return const SizedBox.shrink();
    final text = bottomInfoText(_bitrate, _droppedFrames);
    if (text == null) return const SizedBox.shrink();
    return Positioned(
      right: narrow ? 16 : 20,
      bottom: narrow ? 86 : 94,
      child: AnimatedOpacity(
        opacity: _overlayVisible ? 1 : 0,
        duration: const Duration(milliseconds: 220),
        child: IgnorePointer(
          child: Text(
            key: const Key('infoOverlay'),
            text,
            maxLines: 1,
            style: const TextStyle(
                color: Colors.white70,
                fontSize: 11,
                shadows: [Shadow(color: Colors.black87, blurRadius: 6)]),
          ),
        ),
      ),
    );
  }

  // Popover menus are bottom sheets constrained to the player area;
  // they never overflow the player bounds.
  Future<void> _skipChapter(int delta) async {
    final platform = _player?.platform;
    if (platform is! NativePlayer) return;
    try {
      final count = int.tryParse(await platform.getProperty('chapters')) ?? 0;
      final current = int.tryParse(await platform.getProperty('chapter')) ?? -1;
      if (count == 0) {
        if (mounted) setState(() => _gestureHint = '沒有章節');
      } else {
        final target = (current + delta).clamp(0, count - 1);
        await platform.setProperty('chapter', '$target');
        if (mounted) {
          setState(() => _gestureHint = '章節 ${target + 1} / $count');
        }
      }
    } catch (_) {}
    Future.delayed(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _gestureHint = null);
    });
    _wake();
  }

  Future<void> _screenshot() async {
    try {
      final bytes = await _player?.screenshot(format: 'image/png');
      if (bytes == null) return;
      final dir = Platform.isAndroid
          ? Directory(
              '${await OpenCoordinator.instance.androidStorageRoot()}/Pictures')
          : await getDownloadsDirectory() ??
              await getApplicationDocumentsDirectory();
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final stamp = DateTime.now()
          .toIso8601String()
          .replaceAll(RegExp(r'[:.]'), '-')
          .substring(0, 19);
      final file = File('${dir.path}/WMP_$stamp.png');
      await file.writeAsBytes(bytes);
      if (mounted) setState(() => _gestureHint = '截圖已存');
    } catch (_) {
      if (mounted) setState(() => _gestureHint = '截圖失敗');
    }
    Future.delayed(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _gestureHint = null);
    });
    _wake();
  }

  Future<void> _toggleAbLoop() async {
    final platform = _player?.platform;
    if (platform is! NativePlayer) return;
    final pos = _snap.position.inMilliseconds / 1000;
    try {
      if (_abA == null) {
        _abA = pos;
        await platform.setProperty('ab-loop-a', '$pos');
        if (mounted) setState(() => _gestureHint = 'A 點已設，再按設 B');
      } else if (_abA! >= 0) {
        await platform.setProperty('ab-loop-b', '$pos');
        _abA = -1;
        if (mounted) setState(() => _gestureHint = 'A-B 循環中');
      } else {
        await platform.setProperty('ab-loop-a', 'no');
        await platform.setProperty('ab-loop-b', 'no');
        _abA = null;
        if (mounted) setState(() => _gestureHint = 'A-B 循環已取消');
      }
    } catch (_) {}
    Future.delayed(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _gestureHint = null);
    });
    _wake();
  }

  Future<void> _showSleepMenu() async {
    final minutes = await showModalBottomSheet<int>(
      context: context,
      builder: (_) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final m in [0, 15, 30, 45, 60, 90])
            ListTile(
              title: Text(m == 0 ? '關閉' : '$m 分鐘'),
              onTap: () => Navigator.pop(context, m),
            ),
        ]),
      ),
    );
    if (minutes == null) return;
    _sleepTimer?.cancel();
    if (minutes > 0) {
      _sleepTimer = Timer(Duration(minutes: minutes), () {
        _engine.pause();
        if (mounted) setState(() => _gestureHint = '睡眠定時：已暫停');
      });
      if (mounted) setState(() => _gestureHint = '$minutes 分鐘後暫停');
    } else if (mounted) {
      setState(() => _gestureHint = '睡眠定時已關閉');
    }
    Future.delayed(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _gestureHint = null);
    });
    _wake();
  }

  Future<void> _showQueueMenu() async {
    _wake();
    await showModalBottomSheet<void>(
      context: context,
      constraints:
          BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.6),
      builder: (_) => SafeArea(
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: _items.length,
          itemBuilder: (_, i) {
            final item = _items[i];
            return ListTile(
              leading: Icon(
                  i == _index
                      ? Icons.play_arrow
                      : item.isAudio
                          ? Icons.music_note_outlined
                          : Icons.movie_outlined,
                  size: 18),
              title: Text(item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 13.5,
                      fontWeight:
                          i == _index ? FontWeight.w700 : FontWeight.normal)),
              onTap: () {
                Navigator.pop(context);
                if (i != _index) _openAt(i, resume: true);
              },
            );
          },
        ),
      ),
    );
    _wake();
  }

  Future<void> _showContextMenu(Offset position) async {
    _wake();
    final picked = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
          position.dx, position.dy, position.dx, position.dy),
      items: [
        const PopupMenuItem(value: 'play', child: Text('播放 / 暫停')),
        if (!_native) ...[
          const PopupMenuItem(value: 'subtitle', child: Text('字幕')),
          const PopupMenuItem(value: 'audio', child: Text('音軌')),
          const PopupMenuItem(value: 'decoder', child: Text('解碼')),
          const PopupMenuItem(value: 'chapterNext', child: Text('下一章節')),
          const PopupMenuItem(value: 'screenshot', child: Text('截圖')),
          const PopupMenuItem(value: 'abLoop', child: Text('A-B 循環')),
        ],
        if (_crop != null)
          PopupMenuItem(
              value: 'crop', child: Text(_cropApplied ? '取消去黑邊' : '直立去黑邊')),
        if (_hasQueue) const PopupMenuItem(value: 'queue', child: Text('播放佇列')),
        PopupMenuItem(value: 'fit', child: Text('畫面比例')),
        PopupMenuItem(value: 'sleep', child: Text('睡眠定時')),
        if (Platform.isAndroid)
          PopupMenuItem(value: 'lock', child: Text('鎖定控制')),
        PopupMenuItem(value: 'fullscreen', child: Text('全螢幕')),
      ],
    );
    switch (picked) {
      case 'play':
        _engine.playOrPause();
      case 'subtitle':
        _showTrackMenu(subtitle: true);
      case 'audio':
        _showTrackMenu(subtitle: false);
      case 'decoder':
        _showDecoderPanel();
      case 'chapterNext':
        _skipChapter(1);
      case 'screenshot':
        _screenshot();
      case 'abLoop':
        _toggleAbLoop();
      case 'queue':
        _showQueueMenu();
      case 'sleep':
        _showSleepMenu();
      case 'lock':
        setState(() {
          _locked = true;
          _overlayVisible = false;
        });
      case 'crop':
        _toggleCrop();
      case 'fit':
        setState(() {
          _fit = switch (_fit) {
            BoxFit.contain => BoxFit.cover,
            BoxFit.cover => BoxFit.fill,
            _ => BoxFit.contain,
          };
          _gestureHint = switch (_fit) {
            BoxFit.cover => '填滿裁切',
            BoxFit.fill => '拉伸填滿',
            _ => '原始比例',
          };
        });
        Future.delayed(const Duration(milliseconds: 900), () {
          if (mounted) setState(() => _gestureHint = null);
        });
        _wake();
      case 'fullscreen':
        _toggleFullscreen();
    }
    _wake();
  }

  Future<void> _loadExternalSubtitle() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['srt', 'ass', 'ssa', 'vtt', 'sub'],
    );
    final path = files.firstOrNull?.path;
    if (path != null) {
      await _player?.setSubtitleTrack(SubtitleTrack.uri(path));
    }
  }

  /// Speed: one horizontal linear slider. Detents have small
  /// ticks and a light snap; anywhere else is free at 0.01.
  Future<void> _showSpeedSlider() async {
    _wake();
    await showModalBottomSheet<void>(
      context: context,
      constraints:
          BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.6),
      builder: (sheetContext) => StatefulBuilder(
        builder: (_, setSheetState) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Text('倍速',
                        style: TextStyle(
                            fontSize: 13.5, fontWeight: FontWeight.w600)),
                    const Spacer(),
                    Text(
                      speedRateLabel(_rate),
                      key: const Key('speedRateLabel'),
                      style: TextStyle(
                        color: Theme.of(sheetContext).colorScheme.primary,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                _SpeedSlider(
                  rate: _rate,
                  onChanged: (v) {
                    setSheetState(() {});
                    setState(() => _rate = v);
                    widget.settings.setDouble('playbackRate', v);
                    _engine.setRate(v);
                    _wake();
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
    _wake();
  }

  Future<void> _showTrackMenu({required bool subtitle}) async {
    if (_player == null) return; // native: no track selection
    _wake();
    await showModalBottomSheet<void>(
      context: context,
      constraints:
          BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.6),
      builder: (_) => SafeArea(
        child: StreamBuilder<Tracks>(
          stream: _player!.stream.tracks,
          builder: (_, snap) {
            final tracks = snap.data ?? _player!.state.tracks;
            final current = _player!.state.track;
            String label(dynamic t) {
              if (t.id == 'auto') return '自動';
              if (t.id == 'no') return '關閉';
              return t.title ?? t.language ?? t.id;
            }

            final items = subtitle ? tracks.subtitle : tracks.audio;
            final currentId = subtitle ? current.subtitle.id : current.audio.id;
            return ListView(
              shrinkWrap: true,
              children: [
                ListTile(
                  title: Text(subtitle ? '字幕' : '音軌',
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
                if (items.length <= 2) const ListTile(title: Text('沒有其他軌道')),
                if (subtitle)
                  ListTile(
                    leading: const Icon(Icons.folder_open_outlined, size: 18),
                    title: const Text('載入外部字幕'),
                    onTap: () {
                      Navigator.pop(context);
                      _loadExternalSubtitle();
                    },
                  ),
                for (final t in items)
                  ListTile(
                    selected: t.id == currentId,
                    selectedTileColor:
                        Theme.of(context).colorScheme.primaryContainer,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(9)),
                    title: Text(label(t)),
                    onTap: () async {
                      if (subtitle) {
                        await _player!.setSubtitleTrack(t as SubtitleTrack);
                      } else {
                        await _player!.setAudioTrack(t as AudioTrack);
                      }
                      if (mounted) Navigator.pop(context);
                    },
                  ),
              ],
            );
          },
        ),
      ),
    );
    _wake();
  }

  /// Decoder quick-adjust, opened from the top-right decoder
  /// chip. Decode only: quality presets live in Settings.
  Future<void> _showDecoderPanel() async {
    if (_native) return;
    _wake();
    final s = widget.settings;
    await showModalBottomSheet<void>(
      context: context,
      constraints:
          BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.6),
      builder: (sheetContext) => StatefulBuilder(
        builder: (_, setSheetState) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('解碼',
                    style:
                        TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                const SizedBox(height: 10),
                SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 'auto', label: Text('硬解')),
                    ButtonSegment(value: 'force', label: Text('強制硬解')),
                    ButtonSegment(value: 'software', label: Text('軟解')),
                  ],
                  selected: {s.decodeMode},
                  onSelectionChanged: (v) {
                    s.decodeMode = v.first;
                    _applyQualitySettings();
                    setSheetState(() {});
                    _wake();
                  },
                ),
                if (Platform.isAndroid)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(9)),
                    title:
                        const Text('零拷貝硬解', style: TextStyle(fontSize: 13.5)),
                    value: s.boolOf('zeroCopyHwdec', true),
                    onChanged: (v) {
                      s.setBool('zeroCopyHwdec', v);
                      _applyQualitySettings();
                      setSheetState(() {});
                      _wake();
                    },
                  ),
                if (_crop != null)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(9)),
                    title:
                        const Text('直立去黑邊', style: TextStyle(fontSize: 13.5)),
                    value: _cropApplied,
                    onChanged: (_) {
                      _toggleCrop();
                      setSheetState(() {});
                    },
                  ),
                const SizedBox(height: 6),
                Text('畫質調整在「設定」裡',
                    style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(sheetContext)
                            .colorScheme
                            .onSurfaceVariant)),
              ],
            ),
          ),
        ),
      ),
    );
    _wake();
  }
}

/// Linear speed slider: small detent ticks, small thumb, light
/// snap at detents, free 0.01 elsewhere (see [snapSpeedRate]).
class _SpeedSlider extends StatelessWidget {
  const _SpeedSlider({required this.rate, required this.onChanged});

  final double rate;
  final ValueChanged<double> onChanged;

  static const double _inset = 8;

  double _rateAt(double dx, double width) {
    final t = ((dx - _inset) / (width - _inset * 2)).clamp(0.0, 1.0);
    return snapSpeedRate(speedMin + t * (speedMax - speedMin));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth;
      double xFor(double v) =>
          _inset +
          (v - speedMin) / (speedMax - speedMin) * (width - _inset * 2);
      return Semantics(
        slider: true,
        label: '播放倍速',
        value: speedRateLabel(rate),
        increasedValue: speedRateLabel(snapSpeedRate(rate + 0.05)),
        decreasedValue: speedRateLabel(snapSpeedRate(rate - 0.05)),
        onIncrease: () => onChanged(snapSpeedRate(rate + 0.05)),
        onDecrease: () => onChanged(snapSpeedRate(rate - 0.05)),
        child: GestureDetector(
          key: const Key('speedSlider'),
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => onChanged(_rateAt(d.localPosition.dx, width)),
          onHorizontalDragStart: (d) =>
              onChanged(_rateAt(d.localPosition.dx, width)),
          onHorizontalDragUpdate: (d) =>
              onChanged(_rateAt(d.localPosition.dx, width)),
          child: SizedBox(
            height: 44,
            child: Stack(
              children: [
                Positioned(
                  left: _inset,
                  right: _inset,
                  top: 10,
                  child: Container(
                    height: 3,
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Positioned(
                  left: _inset,
                  top: 10,
                  width: (xFor(rate) - _inset).clamp(0, width),
                  child: Container(
                    height: 3,
                    decoration: BoxDecoration(
                      color: scheme.primary,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                for (final d in speedDetents) ...[
                  Positioned(
                    left: xFor(d) - 0.5,
                    top: 7,
                    child: Container(
                      width: 1,
                      height: 9,
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.55),
                    ),
                  ),
                  Positioned(
                    left: xFor(d) - 14,
                    top: 22,
                    width: 28,
                    child: Text(
                      speedRateLabel(d).replaceAll('×', ''),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: 10, color: scheme.onSurfaceVariant),
                    ),
                  ),
                ],
                Positioned(
                  left: xFor(rate) - 5,
                  top: 6.5,
                  child: Container(
                    key: const Key('speedThumb'),
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: scheme.primary,
                      borderRadius: BorderRadius.circular(5),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    });
  }
}

/// Drawn bounds of the speed gauge inside its box; used by the
/// UI self-check to assert it aligns with neighbouring icons.
Rect speedGaugeVisualBounds(Size size) => _GaugePainter.visualBounds(size);

/// Speed gauge: clean white thin line, arc exactly as thin as the
/// needle, no end dots/stains, small. Needle centred at 1.0x and
/// deflects linearly with rate: (rate - 1) * 55 degrees, clamped
/// to the arc ends.
///
/// The drawn bounds are centred in the box, not the arc centre:
/// the arc is a dome, so placing its centre at the box centre
/// (or lower) drops the visual weight below the neighbouring
/// icons. [visualBounds] is the single source for the geometry
/// so the UI self-check can assert centre alignment.
class _GaugePainter extends CustomPainter {
  const _GaugePainter({required this.rate});

  final double rate;

  static const double strokeWidth = 1.6;
  static const double _dotRadius = 1.5;

  /// Arc radius: drawn width (~20dp in the 32dp box) matches the
  /// 19dp glyphs beside it (subtitle / PiP / fullscreen).
  static double _radius(Size size) => size.width * 0.30;

  static Offset _center(Size size) {
    final r = _radius(size);
    // Bounds top = centre - r - stroke/2 (arc top),
    // bounds bottom = centre + dot radius (hub). Solve for the
    // centre that puts the bounds' middle at the box middle.
    final cy = size.height / 2 + (r + strokeWidth / 2 - _dotRadius) / 2;
    return Offset(size.width / 2, cy);
  }

  static Rect visualBounds(Size size) {
    final r = _radius(size);
    final c = _center(size);
    final halfW = r * math.sin(80 * math.pi / 180) + strokeWidth / 2;
    return Rect.fromLTRB(
      c.dx - halfW,
      c.dy - r - strokeWidth / 2,
      c.dx + halfW,
      c.dy + _dotRadius,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final center = _center(size);
    final radius = _radius(size);
    final linePaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    // Arc from -80° to +80° (0° = up), clean ends.
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2 - 80 * math.pi / 180,
      160 * math.pi / 180,
      false,
      linePaint,
    );
    final angle = ((rate - 1) * 55).clamp(-78.0, 78.0) * math.pi / 180;
    final len = radius * 0.66;
    canvas.drawLine(
      center,
      center + Offset(len * math.sin(angle), -len * math.cos(angle)),
      linePaint,
    );
    canvas.drawCircle(center, _dotRadius, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_GaugePainter old) => old.rate != rate;
}
