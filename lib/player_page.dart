import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:floating/floating.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:screen_brightness/screen_brightness.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:window_manager/window_manager.dart';

import 'settings_store.dart';

/// Player page.
///
/// Behaviour locked in by the UI prototype (docs/ui-design.md):
/// - All controls live in the auto-hiding overlay bar on the video.
/// - Floating rounded-rectangle bar; seek full-width on the upper row.
/// - Left: play / skip / volume / time. Right, always one row:
///   speed (gauge needle) / subtitles / quality / PiP / fullscreen.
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
  });

  final SettingsStore settings;
  final String path;
  final String title;

  /// Same-folder queue for previous/next and auto-next; empty = single file.
  final List<String> queue;

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  late final Player _player = Player();
  late final VideoController _controller = VideoController(
    _player,
    configuration:
        const VideoControllerConfiguration(enableHardwareAcceleration: true),
  );

  bool _overlayVisible = true;
  Timer? _hideTimer;
  double? _abA;
  BoxFit _fit = BoxFit.contain;
  Timer? _sleepTimer;
  bool _locked = false;
  late double _rate = widget.settings.doubleOf('playbackRate', 1.0);
  bool _fullscreen = false;
  String? _error;
  String? _videoLabel;
  String? _hwdecCurrent;
  int? _droppedFrames;
  String? _fps;
  String? _bitrate;
  double? _scrubRatio;
  int _lastSavedSecond = -1;
  late int _index = widget.queue.indexOf(widget.path).clamp(0, 1 << 30);
  late String _currentPath = widget.path;
  String get _currentTitle {
    if (_currentPath.startsWith('http')) {
      return Uri.tryParse(_currentPath)?.pathSegments.lastOrNull ??
          _currentPath;
    }
    return _currentPath.split(Platform.pathSeparator).last;
  }

  bool get _hasQueue => widget.queue.length > 1;
  String? _gestureHint;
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
    _subs.add(_player.stream.videoParams.listen((v) {
      if (v.dw == null || v.dh == null) return;
      final hdr = v.gamma == 'pq' || v.gamma == 'hlg';
      final label = '${v.dw}×${v.dh}${hdr ? ' HDR' : ''}';
      if (mounted && label != _videoLabel) {
        setState(() => _videoLabel = label);
      }
    }));
    _subs.add(_player.stream.error.listen((e) {
      if (mounted && e.isNotEmpty) setState(() => _error = e);
    }));
    _subs.add(_player.stream.playing.listen((playing) {
      WakelockPlus.toggle(enable: playing);
      if (playing && _error != null && mounted) {
        setState(() => _error = null);
      }
    }));
    _subs.add(_player.stream.position.listen((pos) {
      if (!widget.settings.boolOf('rememberPos', true)) return;
      // Throttle: at most one write per 5 seconds of playback.
      if (pos.inSeconds - _lastSavedSecond >= 5) {
        _lastSavedSecond = pos.inSeconds;
        widget.settings
            .saveResume(_currentPath, pos, duration: _player.state.duration);
      }
    }));
    _subs.add(_player.stream.completed.listen((done) async {
      if (!done) return;
      widget.settings.clearResume(_currentPath);
      if (widget.settings.boolOf('autoNext', false) &&
          _index + 1 < widget.queue.length) {
        await _openAt(_index + 1, resume: false);
      }
    }));
    _statsTimer =
        Timer.periodic(const Duration(seconds: 2), (_) => _refreshStats());
    _start();
    _wake();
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
    if (widget.queue.isNotEmpty) {
      _index = index.clamp(0, widget.queue.length - 1);
      _currentPath = widget.queue[_index];
    }
    _lastSavedSecond = -1;
    if (mounted) setState(() => _error = null);
    try {
      await _player.open(Media(_currentPath), play: true);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
      return;
    }
    if (!mounted) return;
    widget.settings.addRecent(_currentPath);
    if (_rate != 1.0) await _player.setRate(_rate);
    if (resume && widget.settings.boolOf('rememberPos', true)) {
      final pos = widget.settings.resumePositions[_currentPath] ?? 0;
      final dur = _player.state.duration.inSeconds;
      if (pos > 5 && (dur == 0 || pos < dur - 10)) {
        await _player.seek(Duration(seconds: pos));
        _lastSavedSecond = pos;
      }
    }
    _wake();
  }

  /// Real decoder + dropped-frame numbers from mpv; hidden when unknown.
  Future<void> _refreshStats() async {
    final platform = _player.platform;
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
      if (!mounted) return;
      setState(() {
        _hwdecCurrent = hw;
        _droppedFrames =
            (vo == null && dec == null) ? null : (vo ?? 0) + (dec ?? 0);
        _fps = (fps == null || fps == 0) ? null : fps.toStringAsFixed(1);
        _bitrate = (br == null || br == 0)
            ? null
            : '${(br / 1000000).toStringAsFixed(1)} Mbps';
      });
    } catch (_) {
      // Stats are best-effort; never break playback for them.
    }
  }

  Future<void> _applyQualitySettings() async {
    final platform = _player.platform;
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
    await opt(
        'video-sync', s.interpolation ? 'display-resample' : 'audio');
    await opt('interpolation', s.interpolation ? 'yes' : 'no');
    if (s.interpolation) {
      await opt('tscale', 'oversample');
    }
    await opt(
        'sub-scale', (s.doubleOf('subtitleSize', 100) / 100).toString());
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
    await opt('slang', s.boolOf('preferZhTw', true) ? 'zh-Hant,zh-TW,chi,zho' : '');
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
    _hideTimer?.cancel();
    final sec = widget.settings.autoHideSeconds;
    if (sec > 10) return; // never hide
    _hideTimer = Timer(Duration(milliseconds: (sec * 1000).round()), () {
      if (mounted) setState(() => _overlayVisible = false);
    });
  }

  void _toggleOverlay() {
    if (_overlayVisible) {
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
      // Only rotate for landscape video; portrait stays portrait.
      final v = _player.state.videoParams;
      if ((v.dw ?? 0) > (v.dh ?? 0)) {
        await SystemChrome.setPreferredOrientations([
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight
        ]);
      }
    } else {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    }
    _wake();
  }

  Future<void> _togglePip() async {
    if (!Platform.isAndroid || !widget.settings.boolOf('pip', true)) return;
    final floating = Floating();
    if (await floating.isPipAvailable) {
      final v = _player.state.videoParams;
      await floating.enable(ImmediatePiP(
        aspectRatio: (v.dw != null && v.dh != null && v.dh! > 0)
            ? Rational(v.dw!, v.dh!)
            : const Rational(16, 9),
      ));
    }
    _wake();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.space) {
      _player.playOrPause();
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      _player.seek(_player.state.position - const Duration(seconds: 10));
    } else if (key == LogicalKeyboardKey.arrowRight) {
      _player.seek(_player.state.position + const Duration(seconds: 10));
    } else if (key == LogicalKeyboardKey.arrowUp) {
      _player.setVolume((_player.state.volume + 5).clamp(0, 100));
    } else if (key == LogicalKeyboardKey.arrowDown) {
      _player.setVolume((_player.state.volume - 5).clamp(0, 100));
    } else if (key == LogicalKeyboardKey.keyF) {
      _toggleFullscreen();
    } else if (key == LogicalKeyboardKey.keyV) {
      final current = _player.state.track.subtitle;
      if (current.id == 'no') {
        _player.setSubtitleTrack(SubtitleTrack.auto());
      } else {
        _player.setSubtitleTrack(SubtitleTrack.no());
      }
    } else if (key == LogicalKeyboardKey.keyQ) {
      _showQualityMenu();
    } else if (key == LogicalKeyboardKey.keyS) {
      _screenshot();
    } else if (key == LogicalKeyboardKey.keyM) {
      _player.setVolume(_player.state.volume <= 0 ? 100 : 0);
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
    _hideTimer?.cancel();
    _sleepTimer?.cancel();
    _statsTimer?.cancel();
    for (final sub in _subs) {
      sub.cancel();
    }
    if (widget.settings.boolOf('rememberPos', true)) {
      widget.settings.saveResume(_currentPath, _player.state.position,
          duration: _player.state.duration);
    }
    _focusNode.dispose();
    WakelockPlus.disable();
    if (_fullscreen && Platform.isWindows) {
      windowManager.setFullScreen(false);
    }
    if (_fullscreen) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    }
    _player.dispose();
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
    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _onKey,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: Listener(
                  onPointerSignal: (event) {
                    if (event is PointerScrollEvent && Platform.isWindows) {
                      final vol =
                          (_player.state.volume - event.scrollDelta.dy.sign * 5)
                              .clamp(0, 100)
                              .toDouble();
                      _player.setVolume(vol);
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
                              ? _toggleOverlay
                              : null,
                      onSecondaryTapDown: Platform.isWindows
                          ? (d) => _showContextMenu(d.globalPosition)
                          : null,
                      onDoubleTapDown: s.boolOf('gDouble', true)
                          ? (d) {
                              final pos = _player.state.position;
                              if (d.localPosition.dx < width * 0.4) {
                                _player.seek(pos - const Duration(seconds: 10));
                              } else if (d.localPosition.dx > width * 0.6) {
                                _player.seek(pos + const Duration(seconds: 10));
                              }
                              _wake();
                            }
                          : null,
                      onHorizontalDragStart:
                          Platform.isAndroid && s.boolOf('gSeek', true)
                              ? (d) {
                                  _dragStartX = d.localPosition.dx;
                                  _dragStartPos = _player.state.position;
                                }
                              : null,
                      onHorizontalDragUpdate:
                          Platform.isAndroid && s.boolOf('gSeek', true)
                              ? (d) {
                                  final deltaSec =
                                      (d.localPosition.dx - _dragStartX) /
                                          width *
                                          120;
                                  final target = _dragStartPos +
                                      Duration(seconds: deltaSec.round());
                                  setState(() => _gestureHint =
                                      '${deltaSec >= 0 ? '+' : ''}${deltaSec.round()}s  ${_fmt(target)}');
                                }
                              : null,
                      onHorizontalDragEnd: Platform.isAndroid &&
                              s.boolOf('gSeek', true)
                          ? (_) {
                              final hint = _gestureHint;
                              if (hint != null) {
                                final delta = int.tryParse(hint
                                        .split('s')
                                        .first
                                        .replaceAll('+', '')) ??
                                    0;
                                _player.seek(
                                    _dragStartPos + Duration(seconds: delta));
                              }
                              setState(() => _gestureHint = null);
                              _wake();
                            }
                          : null,
                      onVerticalDragUpdate: Platform.isAndroid &&
                              s.boolOf('gVolume', true)
                          ? (d) async {
                              final dy = -d.delta.dy / 200;
                              if (d.localPosition.dx < width / 2) {
                                _brightness =
                                    (_brightness + dy).clamp(0.05, 1.0);
                                try {
                                  await ScreenBrightness()
                                      .setApplicationScreenBrightness(
                                          _brightness);
                                } catch (_) {}
                                if (mounted) {
                                  setState(() => _gestureHint =
                                      '亮度 ${(_brightness * 100).round()}%');
                                }
                              } else {
                                final vol = (_player.state.volume + dy * 100)
                                    .clamp(0, 100)
                                    .toDouble();
                                _player.setVolume(vol);
                                setState(
                                    () => _gestureHint = '音量 ${vol.round()}%');
                              }
                            }
                          : null,
                      onVerticalDragEnd: (_) =>
                          setState(() => _gestureHint = null),
                      onLongPressStart:
                          Platform.isAndroid && s.boolOf('gLongPress', true)
                              ? (_) {
                                  _longPressSpeed = true;
                                  _player.setRate(2.0);
                                  setState(() => _gestureHint = '2.0×');
                                }
                              : null,
                      onLongPressEnd: (_) {
                        if (_longPressSpeed) {
                          _longPressSpeed = false;
                          _player.setRate(_rate);
                          setState(() => _gestureHint = null);
                        }
                      },
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Video(
                              controller: _controller,
                              fit: _fit,
                              controls: NoVideoControls),
                          if (_error != null)
                            Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text('播放失敗：$_error',
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                            color: Colors.white70,
                                            fontSize: 13)),
                                    const SizedBox(height: 14),
                                    FilledButton(
                                      onPressed: () =>
                                          _openAt(_index, resume: true),
                                      child: const Text('重試'),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          StreamBuilder<bool>(
                            stream: _player.stream.buffering,
                            builder: (_, snap) => (snap.data ?? false)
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
                          if (!_locked) ...[
                            _topBar(),
                            _bottomBar(narrow),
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
              if (!_fullscreen) _infoRow(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _topBar() {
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
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 24),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.black54, Colors.transparent],
              ),
            ),
            child: Row(
              children: [
                _bareIcon(Icons.arrow_back_ios_new,
                    label: '返回',
                    size: 18,
                    onTap: () => Navigator.of(context).maybePop()),
                const SizedBox(width: 10),
                Expanded(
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
                if (_hwdecCurrent != null &&
                    _hwdecCurrent!.isNotEmpty &&
                    _hwdecCurrent != 'no') ...[
                  _chip('硬解 · $_hwdecCurrent'),
                  const SizedBox(width: 6),
                ],
                if (_videoLabel != null) _chip(_videoLabel!),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _bottomBar(bool narrow) {
    return Positioned(
      left: narrow ? 8 : 12,
      right: narrow ? 8 : 12,
      bottom: narrow ? 8 : 12,
      child: AnimatedSlide(
        offset: _overlayVisible ? Offset.zero : const Offset(0, 0.25),
        duration: const Duration(milliseconds: 220),
        child: AnimatedOpacity(
          opacity: _overlayVisible ? 1 : 0,
          duration: const Duration(milliseconds: 220),
          child: IgnorePointer(
            ignoring: !_overlayVisible,
            child: Container(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 8),
              decoration: BoxDecoration(
                color: const Color(0xC7101216),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white24),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _seekBar(),
                  Row(
                    children: [
                      StreamBuilder<bool>(
                        stream: _player.stream.playing,
                        builder: (_, snap) => _bareIcon(
                          (snap.data ?? false) ? Icons.pause : Icons.play_arrow,
                          label: (snap.data ?? false) ? '暫停' : '播放',
                          size: 24,
                          onTap: () {
                            _player.playOrPause();
                            _wake();
                          },
                        ),
                      ),
                      if (!narrow) ...[
                        if (_hasQueue)
                          _bareIcon(Icons.skip_previous, label: '上一部',
                              onTap: () {
                            if (_index > 0) _openAt(_index - 1, resume: true);
                            _wake();
                          }),
                        _bareIcon(Icons.replay_10, label: '快退 10 秒', onTap: () {
                          _player.seek(_player.state.position -
                              const Duration(seconds: 10));
                          _wake();
                        }),
                        _bareIcon(Icons.forward_10, label: '快進 10 秒',
                            onTap: () {
                          _player.seek(_player.state.position +
                              const Duration(seconds: 10));
                          _wake();
                        }),
                        if (_hasQueue)
                          _bareIcon(Icons.skip_next, label: '下一部', onTap: () {
                            if (_index + 1 < widget.queue.length) {
                              _openAt(_index + 1, resume: true);
                            }
                            _wake();
                          }),
                        StreamBuilder<double>(
                          stream: _player.stream.volume,
                          builder: (_, snap) {
                            final vol = snap.data ?? _player.state.volume;
                            return Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _bareIcon(
                                      vol <= 0
                                          ? Icons.volume_off
                                          : Icons.volume_up,
                                      label: vol <= 0 ? '取消靜音' : '靜音',
                                      onTap: () {
                                    _player.setVolume(vol <= 0 ? 100 : 0);
                                    _wake();
                                  }),
                                  SizedBox(
                                    width: 62,
                                    child: SliderTheme(
                                      data: SliderTheme.of(context).copyWith(
                                        trackHeight: 3,
                                        thumbShape: const RoundSliderThumbShape(
                                            enabledThumbRadius: 5),
                                      ),
                                      child: Slider(
                                        value: vol.clamp(0, 100),
                                        max: 100,
                                        onChanged: (v) {
                                          _player.setVolume(v);
                                          _wake();
                                        },
                                      ),
                                    ),
                                  ),
                                ]);
                          },
                        ),
                      ],
                      _timeText(narrow),
                      const Spacer(),
                      // Right group: always pinned right, one row.
                      _speedButton(),
                      _bareIcon(Icons.closed_caption_outlined,
                          label: '字幕',
                          onTap: () => _showTrackMenu(subtitle: true)),
                      _bareIcon(Icons.audiotrack_outlined,
                          label: '音軌',
                          onTap: () => _showTrackMenu(subtitle: false)),
                      _bareIcon(Icons.image_outlined,
                          label: '畫質', onTap: _showQualityMenu),
                      if (_hasQueue)
                        _bareIcon(Icons.playlist_play,
                            label: '播放佇列', onTap: _showQueueMenu),
                      if (!narrow && Platform.isAndroid)
                        _bareIcon(Icons.picture_in_picture_alt_outlined,
                            label: '子母畫面', onTap: _togglePip),
                      _bareIcon(
                          _fullscreen
                              ? Icons.fullscreen_exit
                              : Icons.fullscreen,
                          label: _fullscreen ? '離開全螢幕' : '全螢幕',
                          onTap: _toggleFullscreen),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _seekBar() {
    return StreamBuilder<Duration>(
      stream: _player.stream.position,
      builder: (_, posSnap) {
        final pos = posSnap.data ?? Duration.zero;
        final dur = _player.state.duration;
        final ratio = dur.inMilliseconds == 0
            ? 0.0
            : pos.inMilliseconds / dur.inMilliseconds;
        final buffer = _player.state.buffer;
        final bufferRatio = dur.inMilliseconds == 0
            ? 0.0
            : (buffer.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0);
        return Column(mainAxisSize: MainAxisSize.min, children: [
          if (_scrubRatio != null)
            Text(_fmt(dur * _scrubRatio!),
                style: const TextStyle(color: Colors.white, fontSize: 12)),
          Stack(
            alignment: Alignment.center,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: LinearProgressIndicator(
                  value: bufferRatio,
                  minHeight: 4,
                  backgroundColor: Colors.white12,
                  color: Colors.white24,
                ),
              ),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 4,
                  activeTrackColor: Colors.white,
                  inactiveTrackColor: Colors.transparent,
                  thumbShape:
                      const RoundSliderThumbShape(enabledThumbRadius: 6),
                  overlayShape: SliderComponentShape.noOverlay,
                ),
                child: Slider(
                  value: (_scrubRatio ?? ratio).clamp(0, 1),
                  onChanged: (v) {
                    setState(() => _scrubRatio = v);
                    _wake();
                  },
                  onChangeEnd: (v) {
                    _player.seek(dur * v);
                    setState(() => _scrubRatio = null);
                    _wake();
                  },
                ),
              ),
            ],
          ),
        ]);
      },
    );
  }

  Widget _timeText(bool narrow) {
    return StreamBuilder<Duration>(
      stream: _player.stream.position,
      builder: (_, snap) {
        final pos = snap.data ?? Duration.zero;
        final dur = _player.state.duration;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Text(
            narrow ? _fmt(pos) : '${_fmt(pos)} / ${_fmt(dur)}',
            style: const TextStyle(color: Colors.white, fontSize: 12),
          ),
        );
      },
    );
  }

  /// Speed gauge: no text, needle centered at 1.0x,
  /// deflecting right (faster) / left (slower), linear with rate.
  Widget _speedButton() {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: _showSpeedMenu,
      child: SizedBox(
        width: 34,
        height: 32,
        child: CustomPaint(painter: _GaugePainter(rate: _rate)),
      ),
    );
  }

  Widget _bareIcon(IconData icon,
      {double size = 19, required String label, required VoidCallback onTap}) {
    // Icon-only visually (no tooltip per design), but labelled for
    // screen readers.
    return Semantics(
      button: true,
      label: label,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: SizedBox(
          width: 32,
          height: 32,
          child: Icon(icon, color: Colors.white, size: size),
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
          style: const TextStyle(
              color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600)),
    );
  }

  Widget _infoRow(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
      child: Row(
        children: [
          Expanded(
            child: Text(
              _currentTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  fontSize: 12.5),
            ),
          ),
          if (_hwdecCurrent != null && _hwdecCurrent!.isNotEmpty)
            Text('解碼 ${_hwdecCurrent == 'no' ? '軟解' : _hwdecCurrent}  ',
                style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontSize: 11)),
          if (_fps != null)
            Text('$_fps fps  ',
                style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontSize: 11)),
          if (_bitrate != null)
            Text('$_bitrate  ',
                style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontSize: 11)),
          if (_droppedFrames != null)
            Text('掉幀 $_droppedFrames',
                style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontSize: 11)),
        ],
      ),
    );
  }

  // Popover menus are bottom sheets constrained to the player area;
  // they never overflow the player bounds.
  Future<void> _skipChapter(int delta) async {
    final platform = _player.platform;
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
      final bytes = await _player.screenshot(format: 'image/png');
      if (bytes == null) return;
      final dir = Platform.isAndroid
          ? Directory('/storage/emulated/0/Pictures')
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
    final platform = _player.platform;
    if (platform is! NativePlayer) return;
    final pos = _player.state.position.inMilliseconds / 1000;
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
        _player.pause();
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
          itemCount: widget.queue.length,
          itemBuilder: (_, i) {
            final path = widget.queue[i];
            return ListTile(
              leading: Icon(
                  i == _index ? Icons.play_arrow : Icons.movie_outlined,
                  size: 18),
              title: Text(path.split(Platform.pathSeparator).last,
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
        PopupMenuItem(value: 'subtitle', child: Text('字幕')),
        PopupMenuItem(value: 'audio', child: Text('音軌')),
        PopupMenuItem(value: 'quality', child: Text('畫質')),
        PopupMenuItem(value: 'chapterNext', child: Text('下一章節')),
        PopupMenuItem(value: 'screenshot', child: Text('截圖')),
        PopupMenuItem(value: 'abLoop', child: Text('A-B 循環')),
        PopupMenuItem(value: 'fit', child: Text('畫面比例')),
        PopupMenuItem(value: 'sleep', child: Text('睡眠定時')),
        if (Platform.isAndroid)
          PopupMenuItem(value: 'lock', child: Text('鎖定控制')),
        PopupMenuItem(value: 'fullscreen', child: Text('全螢幕')),
      ],
    );
    switch (picked) {
      case 'play':
        _player.playOrPause();
      case 'subtitle':
        _showTrackMenu(subtitle: true);
      case 'audio':
        _showTrackMenu(subtitle: false);
      case 'quality':
        _showQualityMenu();
      case 'chapterNext':
        _skipChapter(1);
      case 'screenshot':
        _screenshot();
      case 'abLoop':
        _toggleAbLoop();
      case 'sleep':
        _showSleepMenu();
      case 'lock':
        setState(() {
          _locked = true;
          _overlayVisible = false;
        });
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
      await _player.setSubtitleTrack(SubtitleTrack.uri(path));
    }
  }

  Future<void> _showSpeedMenu() async {
    _wake();
    const rates = [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0];
    final picked = await showModalBottomSheet<double>(
      context: context,
      constraints:
          BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.6),
      builder: (_) => SafeArea(
        child: GridView.count(
          crossAxisCount: 3,
          shrinkWrap: true,
          childAspectRatio: 2.4,
          children: [
            for (final r in rates)
              ListTile(
                leading: Icon(Icons.check,
                    size: 16, color: r == _rate ? null : Colors.transparent),
                title: Text(
                    '${r.toStringAsFixed(2).replaceAll(RegExp(r'0$'), '')}×'),
                onTap: () => Navigator.pop(context, r),
              ),
          ],
        ),
      ),
    );
    if (picked != null) {
      setState(() => _rate = picked);
      widget.settings.setDouble('playbackRate', picked);
      await _player.setRate(picked);
    }
    _wake();
  }

  Future<void> _showTrackMenu({required bool subtitle}) async {
    _wake();
    await showModalBottomSheet<void>(
      context: context,
      constraints:
          BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.6),
      builder: (_) => SafeArea(
        child: StreamBuilder<Tracks>(
          stream: _player.stream.tracks,
          builder: (_, snap) {
            final tracks = snap.data ?? _player.state.tracks;
            final current = _player.state.track;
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
                    leading: Icon(Icons.check,
                        size: 16,
                        color: t.id == currentId ? null : Colors.transparent),
                    title: Text(label(t)),
                    onTap: () async {
                      if (subtitle) {
                        await _player.setSubtitleTrack(t as SubtitleTrack);
                      } else {
                        await _player.setAudioTrack(t as AudioTrack);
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

  Future<void> _showQualityMenu() async {
    _wake();
    final s = widget.settings;
    await showModalBottomSheet<void>(
      context: context,
      constraints:
          BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.6),
      builder: (_) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(
                title: Text('畫質預設',
                    style: TextStyle(fontWeight: FontWeight.w700))),
            for (final (preset, label) in [
              (QualityPreset.saver, '省電'),
              (QualityPreset.balanced, '平衡'),
              (QualityPreset.high, '高畫質'),
              (QualityPreset.extreme, '極致'),
            ])
              ListTile(
                leading: Icon(Icons.check,
                    size: 16,
                    color:
                        s.qualityPreset == preset ? null : Colors.transparent),
                title: Text(label),
                onTap: () {
                  s.qualityPreset = preset;
                  _applyQualitySettings();
                  Navigator.pop(context);
                },
              ),
            const ListTile(
                title:
                    Text('解碼', style: TextStyle(fontWeight: FontWeight.w700))),
            for (final (mode, label) in [
              ('auto', '自動硬解'),
              ('force', '強制硬解'),
              ('software', '軟解'),
            ])
              ListTile(
                leading: Icon(Icons.check,
                    size: 16,
                    color: s.decodeMode == mode ? null : Colors.transparent),
                title: Text(label),
                onTap: () {
                  s.decodeMode = mode;
                  _applyQualitySettings();
                  Navigator.pop(context);
                },
              ),
          ],
        ),
      ),
    );
    _wake();
  }
}

/// Minimal-arc speed gauge (variant B).
/// Needle angle is linear in rate: (rate - 1) * 55 degrees.
class _GaugePainter extends CustomPainter {
  const _GaugePainter({required this.rate});

  final double rate;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height * 0.72);
    final radius = size.width * 0.36;
    final arcPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    // Arc from -80° to +80° (0° = up).
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2 - 80 * math.pi / 180,
      160 * math.pi / 180,
      false,
      arcPaint,
    );
    final dotPaint = Paint()..color = Colors.white.withValues(alpha: 0.65);
    for (final deg in [-55.0, 0.0, 55.0]) {
      final a = deg * math.pi / 180;
      final r = radius * 0.78;
      canvas.drawCircle(
        center + Offset(r * math.sin(a), -r * math.cos(a)),
        1.1,
        dotPaint,
      );
    }
    final angle = (rate - 1) * 55 * math.pi / 180;
    final needlePaint = Paint()
      ..color = Colors.white
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round;
    final len = radius * 0.62;
    canvas.drawLine(
      center,
      center + Offset(len * math.sin(angle), -len * math.cos(angle)),
      needlePaint,
    );
    canvas.drawCircle(center, 1.6, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_GaugePainter old) => old.rate != rate;
}
