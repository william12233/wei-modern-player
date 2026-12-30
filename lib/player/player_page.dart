/// Player page. Controls/menus are part-file extensions on the
/// page state, split by concern; leaf widgets live in
/// player_widgets.dart. Behaviour notes: docs/ui-design.md.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:floating/floating.dart';
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';
import 'package:screen_brightness/screen_brightness.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:window_manager/window_manager.dart';

import '../crash_log.dart';
import '../l10n.dart';
import '../media_info/media_info.dart';
import '../media_info/media_info_sheet.dart';
import '../open_coordinator.dart';
import '../open_request.dart';
import '../path_diagnostics.dart';
import '../perf_tuning.dart';
import '../playback_error.dart';
import '../remote/stream_reconnect.dart';
import '../remote/webdav_client.dart' show resolveStreamUrl;
import 'brightness_control.dart';
import 'player_engine.dart';
import 'subtitle_sidecar.dart';
import '../settings_store.dart';
import '../video_zoom.dart';
import 'player_widgets.dart';

export 'player_widgets.dart';

part 'player_session.dart';
part 'player_open.dart';
part 'player_input.dart';
part 'player_controls.dart';
part 'player_menus.dart';

class PlayerPage extends StatefulWidget {
  const PlayerPage({
    super.key,
    required this.settings,
    required this.path,
    required this.title,
    this.queue = const [],
    this.items = const [],
    this.onExit,
    this.showBackButton = true,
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

  /// Windows external open: top-left is just the title, no back
  /// arrow (there is nowhere to go back to; the window close
  /// button exits). In-app playback keeps the arrow.
  final bool showBackButton;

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
    String? renderer,
  })? debugStats;

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> with WidgetsBindingObserver {
  void _refresh([VoidCallback? fn]) => setState(fn ?? () {});
  bool _nativeZoomInFlight = false;
  bool _nativeZoomPending = false;
  bool _exiting = false;

  /// Engine is chosen once at page entry; changing it in settings
  /// applies on the next entry (stated in the settings help).
  /// Default libmpv keeps the exact previous behaviour.
  late final PlayerEngine _engine = widget.engineOverride ??
      createPlayerEngine(engineKindFor(widget.settings),
          renderer: widget.settings.rendererMode);

  /// Windows gpu-next native surface: a Flutter Transform cannot
  /// move it, so zoom/pan go through mpv's video-zoom/video-pan
  /// properties instead (same gestures, same linear feel).
  bool get _hdrSurface => _engine is LibmpvEngine && _engine.hdrSurfaceActive;
  bool get _native => _engine.kind == PlaybackEngine.native;

  /// libmpv player for advanced features; null on the native engine,
  /// whose UI hides those features instead of showing dead buttons.
  Player? get _player => _engine is LibmpvEngine ? _engine.player : null;
  EngineSnapshot get _snap => _engine.snapshot.value;

  bool _overlayVisible = true;

  /// Control-bar function row expanded (arrow toggle). Retained
  /// while the overlay auto-hides and across videos: hiding the
  /// bar never collapses it, the next wake shows it as left.
  late bool _barExpanded = widget.settings.boolOf('playerBarExpanded', false);
  Timer? _hideTimer;
  double? _abA;
  BoxFit _fit = BoxFit.contain;
  bool _locked = false;
  late double _rate = widget.settings.doubleOf('playbackRate', 1.0);
  /// Windows fullscreen toggle state. Android has no separate
  /// fullscreen state: landscape is fullscreen, portrait is
  /// not (see [_isFullscreen]).
  bool _fullscreen = false;

  /// Current Android screen orientation class (true =
  /// landscape), tracked from metrics. This IS the Android
  /// fullscreen state.
  bool _screenLandscape = false;

  /// Orientation the user explicitly chose with the
  /// fullscreen button (true = landscape/fullscreen, false =
  /// portrait). While set, auto-rotate must not fight it;
  /// cleared when the queue moves to another video.
  bool? _orientationOverride;

  bool get _isFullscreen =>
      Platform.isAndroid ? _screenLandscape : _fullscreen;

  /// Last system-bar visibility pushed to Android, so repeat
  /// wakes/ticks don't spam the platform channel. Null = not
  /// pushed yet this session.
  bool? _systemBarsHidden;

  /// Last metrics orientation, so only a real rotation
  /// re-pushes immersive mode — inset changes from the user
  /// swiping the shade down must not fight them.
  bool? _metricsLandscape;
  bool _windowMaximized = false;
  String? _error;
  String? _videoLabel;
  final ValueNotifier<PlayerStats> _stats = ValueNotifier(const PlayerStats());
  bool _rendererFallbackNoted = false;
  bool _frameStepping = false;

  /// Frame-step mode: whole control bar hidden, only two small
  /// translucent arrows (plus screenshot between them when that
  /// display item is on). Tap elsewhere / back / Esc exits.
  bool _frameStepMode = false;

  /// Serialises frame steps: rapid taps each move exactly one
  /// frame, in order, none coalesced or skipped.
  Future<void> _frameStepQueue = Future<void>.value();

  Duration get _seekStep => Duration(
      seconds:
          widget.settings.doubleOf('seekStepSeconds', 10).round().clamp(1, 60));
  DateTime? _lastStatsAt;
  double? _volumeWidgetValue;
  Widget? _volumeWidget;
  final DroppedFrameTracker _dropTracker = DroppedFrameTracker();
  double? _scrubRatio;
  Duration? _seekStartPos;
  Duration? _gestureSeekTarget;
  int? _seekPointerId;

  /// Last requested seek target + when, so rapid ±step taps
  /// accumulate instead of re-seeking from the lagging snapshot.
  Duration? _pendingSeekTarget;
  DateTime? _pendingSeekAt;

  /// Last scrub-preview seek dispatched during a seek-bar drag.
  DateTime? _scrubSeekAt;
  Duration? _scrubSeekTarget;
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

  /// Remote-stream auto-reconnect: one re-resolve + resume per
  /// failure episode (signed URL expiry), never a loop. See
  /// stream_reconnect.dart.
  final RemoteReconnectGuard _reconnectGuard = RemoteReconnectGuard();

  /// Last time the playback position advanced; feeds the
  /// stream-stall check in the stats timer.
  DateTime _lastAdvanceAt = DateTime.now();
  Duration _lastAdvancePos = Duration.zero;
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

  /// Brightness override; null = system brightness. Sliding the
  /// gesture to the bottom returns to system (latched for the
  /// rest of that drag). Remembered across entries only when
  /// the 記住影片亮度 setting is on.
  double? _brightnessOverride;
  double? _systemBrightness;
  bool _brightnessLatchedToSystem = false;
  bool _longPressSpeed = false;
  final FocusNode _focusNode = FocusNode();

  /// Orientation class auto-rotate last nudged to (true =
  /// landscape). Snapshot ticks and same-orientation queue
  /// items stay no-ops, so a direction the user rotated to
  /// manually is never fought.
  bool? _nudgedLandscape;
  final List<StreamSubscription<dynamic>> _subs = [];
  Timer? _statsTimer;

  @override
  void initState() {
    super.initState();
    final dbg = widget.debugStats;
    if (dbg != null) {
      _videoLabel = dbg.videoLabel;
      _stats.value = PlayerStats(
          hwdec: dbg.hwdec,
          fps: dbg.fps,
          bitrate: dbg.bitrate,
          dropped: dbg.droppedFrames,
          renderer: dbg.renderer);
    }
    PlayerActivity.enter();
    final viewSize =
        WidgetsBinding.instance.platformDispatcher.views.first.physicalSize;
    _screenLandscape = viewSize.width > viewSize.height;
    _metricsLandscape = _screenLandscape;
    _applySystemUi(force: true);
    // Global key handler: Focus autofocus only fires once, and
    // clicking any button/slider/menu steals focus for good,
    // after which every shortcut silently died on Windows.
    HardwareKeyboard.instance.addHandler(_hardwareKey);
    CrashLog.breadcrumb('player enter');
    WidgetsBinding.instance.addObserver(this);
    if (Platform.isWindows) {
      // No opaque native caption bar over the video: the player
      // draws its own translucent top bar (drag area + window
      // buttons) that auto-hides with the controls. Native resize
      // borders stay (hidden style keeps them).
      unawaited(windowManager.setTitleBarStyle(TitleBarStyle.hidden));
      unawaited(windowManager.isMaximized().then((v) {
        if (mounted) setState(() => _windowMaximized = v);
      }).catchError((e, st) {
        CrashLog.recordCaught('player_page.dart:559', e, st);
      }));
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
        final hdr = v.gamma == 'pq' || v.gamma == 'hlg';
        final label = '${v.dw}×${v.dh}${hdr ? ' HDR' : ''}';
        if (mounted && label != _videoLabel) {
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
    // Auto-rotate: turn to the video's orientation as soon as
    // its display size is known, and again when the queue
    // moves to a video with the other orientation.
    _engine.snapshot.addListener(_applyAutoRotate);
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
      // Remote stream failed (expired signed URL is the usual
      // cause): re-resolve and resume once before showing an
      // error. Errors from the old stream while that reconnect
      // is opening are suppressed; its outcome decides.
      if (_reconnectGuard.inFlight) return;
      if (reconnectWorthTrying(e, source: _current.source) &&
          _tryReconnectRemote()) {
        return;
      }
      CrashLog.record('playback', e);
      setState(() => _error = playbackErrorMessage(e, source: _current.source));
    }));
    _subs.add(_engine.playingStream.listen((playing) {
      if (playing) _frameStepping = false;
      WakelockPlus.toggle(enable: playing);
      if (playing && _error != null && mounted) {
        setState(() => _error = null);
      }
      _updateMediaSession();
      _armAutoPip(playing);
    }));
    _subs.add(_engine.positionStream.listen((pos) {
      _reconnectGuard.noteProgress(pos);
      if ((pos - _lastAdvancePos).abs() >= const Duration(seconds: 1)) {
        _lastAdvancePos = pos;
        _lastAdvanceAt = DateTime.now();
      }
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
      // A remote stream that "completes" far from the end was
      // cut (expired signature), not finished: reconnect once
      // instead of clearing the resume point and moving on.
      if (!_reconnectGuard.inFlight &&
          isPrematureCompletion(
              position: _snap.position, duration: _snap.duration) &&
          _tryReconnectRemote()) {
        return;
      }
      widget.settings.clearResume(_resumeKey);
      if (widget.settings.boolOf('autoNext', false) &&
          _index + 1 < _items.length) {
        await _openAt(_index + 1, resume: false);
      }
    }));
    _statsTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      // A long user pause must not read as a stall on resume.
      if (!_snap.playing) _lastAdvanceAt = DateTime.now();
      // Remote stream hung in buffering with no position advance
      // (expired signature often stalls instead of erroring):
      // one reconnect, same guard as the error path.
      if (!_reconnectGuard.inFlight &&
          isStreamStalled(
            playing: _snap.playing,
            buffering: _snap.buffering,
            position: _snap.position,
            duration: _snap.duration,
            sinceAdvance: DateTime.now().difference(_lastAdvanceAt),
          )) {
        _tryReconnectRemote();
      }
      // Stats only feed overlay chips: don't poll mpv properties
      // while the overlay is hidden. _wake refreshes on show.
      if (!_native && _overlayVisible) _refreshStats();
      // Pick up hardware volume-key changes while in system mode.
      _refreshSystemVolume();
    });
    if (_useSystemVolume) {
      _engine.setVolume(100);
      _refreshSystemVolume();
    }
    if (Platform.isAndroid) {
      _brightnessOverride = initialBrightnessOverride(
        remember: widget.settings.rememberVideoBrightness,
        saved: widget.settings.videoBrightness,
      );
      if (!widget.settings.rememberVideoBrightness) {
        widget.settings.setVideoBrightnessSilent(null);
      }
      _applyBrightnessOverride(_brightnessOverride);
      _refreshSystemBrightness();
    }
    _start();
    _wake();
  }

  Future<void> _applyBrightnessOverride(double? value) async {
    _brightnessOverride = value;
    if (widget.settings.rememberVideoBrightness) {
      widget.settings.setVideoBrightnessSilent(value);
    }
    try {
      if (value == null) {
        await ScreenBrightness().resetApplicationScreenBrightness();
      } else {
        await ScreenBrightness().setApplicationScreenBrightness(value);
      }
    } catch (e, st) {
      CrashLog.recordCaught('player_page brightness', e, st);
    }
  }

  void _refreshSystemBrightness() {
    if (!Platform.isAndroid) return;
    ScreenBrightness().system.then((v) {
      if (mounted) _systemBrightness = v;
    }).catchError((e, st) {
      CrashLog.recordCaught('player_page system brightness', e, st);
    });
  }

  @override
  void didChangeMetrics() {
    // Rotation can make the system restore the status bar
    // (seen on Samsung) while chrome is hidden; re-push
    // immersive only on an actual orientation flip.
    final size =
        WidgetsBinding.instance.platformDispatcher.views.first.physicalSize;
    final landscape = size.width > size.height;
    if (landscape != _metricsLandscape) {
      _metricsLandscape = landscape;
      // Android: the flip itself enters/leaves fullscreen, so
      // re-push system bars either way (landscape hides them,
      // portrait brings them back with the chrome) and rebuild
      // so the fullscreen button icon follows the orientation.
      if (Platform.isAndroid && mounted) {
        setState(() => _screenLandscape = landscape);
      } else {
        _screenLandscape = landscape;
      }
      _applySystemUi(force: true);
    }
    // Window resized while zoomed on the gpu-next surface: the
    // pan conversion depends on the viewport, so re-clamp the
    // offset to the new size and push the zoom into mpv again.
    if (!_hdrSurface || !_zoomActive) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_zoomActive) return;
      _zoomOffset = clampZoomOffset(
          offset: _zoomOffset, scale: _zoomScale, viewport: _surfaceSize);
      _applyNativeZoom();
    });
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
      // PiP / shade / app switch can restore system bars.
      _applySystemUi(force: true);
      _updateMediaSession();
      _refreshSystemVolume();
      _refreshSystemBrightness();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    CrashLog.breadcrumb('player exit');
    PlayerActivity.exit();
    OpenCoordinator.instance.stopMediaSession();
    if (Platform.isAndroid) {
      Floating().cancelOnLeavePiP().catchError((e, st) {
        CrashLog.recordCaught('player_page.dart:1367', e, st);
      });
    }
    _sessionTimer?.cancel();
    _pipTimer?.cancel();
    _watchdogTimer?.cancel();
    _hideTimer?.cancel();
    _statsTimer?.cancel();
    _zoomHintTimer?.cancel();
    for (final sub in _subs) {
      sub.cancel();
    }
    if (widget.settings.boolOf('rememberPos', true)) {
      widget.settings
          .saveResume(_resumeKey, _snap.position, duration: _snap.duration);
    }
    if (Platform.isAndroid) {
      // Library runs on system brightness; the saved override
      // (when remembering) is re-applied on next player entry.
      ScreenBrightness().resetApplicationScreenBrightness().catchError((e, st) {
        CrashLog.recordCaught('player_page brightness reset', e, st);
      });
    }
    HardwareKeyboard.instance.removeHandler(_hardwareKey);
    _stats.dispose();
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
    if (Platform.isAndroid) {
      // Chrome may be hidden (immersive) at exit; the library
      // must get its status bar back either way.
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge)
          .catchError((e, st) {
        CrashLog.recordCaught('player system ui restore', e, st);
      }));
    }
    _engine.snapshot.removeListener(_applyAutoRotate);
    if (Platform.isAndroid) {
      // Cancel any pending nudge; orientation is fully the
      // sensor's / user's again for the library.
      unawaited(OpenCoordinator.instance.releaseOrientation());
    }
    _engine.dispose();
    super.dispose();
  }

  /// Sync Android system bars with orientation + chrome:
  /// landscape (fullscreen) always hides status/navigation
  /// bars; portrait shows them while the chrome is up and
  /// hides them with it. [force] re-pushes the same mode
  /// after resume/rotation, where the system may have
  /// restored the bars behind our back.
  void _applySystemUi({bool force = false}) {
    if (!Platform.isAndroid) return;
    final hide = hideSystemBarsFor(
        overlayVisible: _overlayVisible, landscape: _screenLandscape);
    if (!force && hide == _systemBarsHidden) return;
    _systemBarsHidden = hide;
    unawaited(SystemChrome.setEnabledSystemUIMode(
            hide ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge)
        .catchError((e, st) {
      CrashLog.recordCaught('player system ui mode', e, st);
    }));
  }

  /// Turn the screen to the video's orientation when the
  /// auto-rotate setting is on (Android only; Windows has no
  /// orientation). Not a lock: the native side holds that
  /// orientation class until the device is physically turned
  /// to match with the system auto-rotate on, then releases
  /// to the sensor so the user can rotate away freely. No
  /// timeout release — that snapped the screen back to
  /// portrait seconds after opening a landscape video.
  /// Deduped by orientation class, so snapshot ticks and
  /// same-orientation queue items never re-nudge.
  void _applyAutoRotate() {
    if (!Platform.isAndroid || !mounted) return;
    // The user picked an orientation with the fullscreen
    // button; auto-rotate never fights that choice.
    if (_orientationOverride != null) return;
    final landscape = autoRotateLandscapeFor(
      autoRotate: widget.settings.autoRotateVideo,
      videoWidth: _snap.videoWidth,
      videoHeight: _snap.videoHeight,
    );
    if (landscape == null) {
      // Setting off / square / size unknown: if a nudge is
      // still pending from an earlier video, cancel it.
      if (_nudgedLandscape != null && !widget.settings.autoRotateVideo) {
        _nudgedLandscape = null;
        unawaited(OpenCoordinator.instance.releaseOrientation());
      }
      return;
    }
    if (landscape == _nudgedLandscape) return;
    _nudgedLandscape = landscape;
    unawaited(OpenCoordinator.instance.nudgeOrientation(landscape: landscape));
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
      canPop: widget.onExit == null && !_frameStepMode,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_frameStepMode) {
          _exitFrameStepMode();
        } else {
          _exitPlayer();
        }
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
                setState(() => _gestureHint = tr('已載入字幕'));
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
                    _applyNativeZoom();
                    _showZoomHint();
                    _wake();
                    return;
                  }
                  final vol = (_displayVolume - event.scrollDelta.dy.sign * 5)
                      .clamp(0, 100)
                      .toDouble();
                  _setVolumeUnified(vol);
                  setState(() => _gestureHint = trf('音量 {0}%', [vol.round()]));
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
                  onTap: _frameStepMode
                      ? _exitFrameStepMode
                      : _locked
                          ? () => setState(() => _gestureHint = tr('已鎖定，點鎖頭解鎖'))
                          : s.boolOf('gTap', true)
                              ? () {
                                  if (_seekSuppressed) return;
                                  _toggleOverlay();
                                }
                              : null,
                  onSecondaryTapDown: Platform.isWindows
                      ? (d) => _showContextMenu(d.globalPosition)
                      : null,
                  onDoubleTapDown: _frameStepMode
                      ? null
                      : s.boolOf('gDouble', true)
                          ? (d) {
                              if (_locked ||
                                  _pinching ||
                                  _seekPointerId != null) {
                                return;
                              }
                              switch (doubleTapAction(
                                isWindows: Platform.isWindows,
                                dx: d.localPosition.dx,
                                width: width,
                                zoomed: _zoomScale != 1,
                              )) {
                                case DoubleTapAction.playPause:
                                  _engine.playOrPause();
                                case DoubleTapAction.seekBack:
                                  _seekStepBy(-_seekStep);
                                case DoubleTapAction.seekForward:
                                  _seekStepBy(_seekStep);
                                case DoubleTapAction.resetZoom:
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
                              if (target != null) _seekTo(target);
                              setState(() => _gestureSeekTarget = null);
                              _wake();
                            }
                          : null,
                  onVerticalDragStart: (_) =>
                      _brightnessLatchedToSystem = false,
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
                            final next = nextBrightnessOverride(
                              currentOverride: _brightnessOverride,
                              systemBrightness: _systemBrightness,
                              delta: dy,
                              latchedToSystem: _brightnessLatchedToSystem,
                            );
                            _brightnessLatchedToSystem = next.latchedToSystem;
                            await _applyBrightnessOverride(next.override);
                            if (mounted) {
                              setState(() => _gestureHint =
                                  next.override == null
                                      ? tr('系統亮度')
                                      : trf('亮度 {0}%',
                                          [(next.override! * 100).round()]));
                            }
                          } else {
                            final vol = (_displayVolume + dy * 100)
                                .clamp(0, 100)
                                .toDouble();
                            _setVolumeUnified(vol);
                            setState(() =>
                                _gestureHint = trf('音量 {0}%', [vol.round()]));
                          }
                        }
                      : null,
                  onVerticalDragEnd: (_) {
                    _brightnessLatchedToSystem = false;
                    setState(() => _gestureHint = null);
                  },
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
                                      ? tr('正在複製檔案…')
                                      : trf('正在複製檔案 {0}%',
                                          [(_copyRatio! * 100).round()]),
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
                                Text(tr('播放失敗'),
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
                                      child: Text(tr('重試')),
                                    ),
                                    if (classifySource(_resumeKey) ==
                                        OpenSourceKind.contentUri) ...[
                                      const SizedBox(width: 10),
                                      FilledButton(
                                        onPressed: _retryViaCopy,
                                        child: Text(tr('複製檔案後播放')),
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
                        builder: (_, snap, __) => showBufferingSpinner(
                                buffering: snap.buffering,
                                playing: snap.playing,
                                duration: snap.duration,
                                frameStepping: _frameStepping)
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
                      if (_frameStepMode)
                        _frameStepArrows()
                      else if (!_locked) ...[
                        _topBar(),
                        _bottomBar(narrow),
                        _infoOverlay(narrow),
                      ] else
                        Positioned(
                          left: 16,
                          bottom: 16,
                          child: _bareIcon(Icons.lock_outline,
                              label: tr('解鎖'),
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
}
