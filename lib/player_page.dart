import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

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
  double _rate = 1.0;
  bool _fullscreen = false;
  String? _error;
  String? _videoLabel;
  String? _hwdecCurrent;
  int? _droppedFrames;
  double? _scrubRatio;
  int _lastSavedSecond = -1;
  late int _index =
      widget.queue.indexOf(widget.path).clamp(0, 1 << 30);
  late String _currentPath = widget.path;
  String get _currentTitle =>
      _currentPath.split(Platform.pathSeparator).last;
  bool get _hasQueue => widget.queue.length > 1;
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
      if (playing && _error != null && mounted) {
        setState(() => _error = null);
      }
    }));
    _subs.add(_player.stream.position.listen((pos) {
      if (!widget.settings.boolOf('rememberPos', true)) return;
      // Throttle: at most one write per 5 seconds of playback.
      if (pos.inSeconds - _lastSavedSecond >= 5) {
        _lastSavedSecond = pos.inSeconds;
        widget.settings.saveResume(_currentPath, pos);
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
    _statsTimer = Timer.periodic(
        const Duration(seconds: 2), (_) => _refreshStats());
    _start();
    _wake();
  }

  Future<void> _start() async {
    // Apply decode/quality before loading so hwdec is not raced/reset.
    await _applyQualitySettings();
    if (!mounted) return;
    await _openAt(_index, resume: true);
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
      final hw = await platform.getProperty('hwdec-current');
      final vo = int.tryParse(await platform.getProperty('frame-drop-count'));
      final dec =
          int.tryParse(await platform.getProperty('decoder-frame-drop-count'));
      if (!mounted) return;
      setState(() {
        _hwdecCurrent = hw;
        _droppedFrames =
            (vo == null && dec == null) ? null : (vo ?? 0) + (dec ?? 0);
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
    // Android: mediacodec zero-copy (AImageReader/EGLImage) first,
    // mediacodec-copy only as fallback (copy can leak on AV1).
    final hwdec = switch (s.decodeMode) {
      'software' => 'no',
      // Force: hardware only, no copy/software fallback in the list.
      'force' => Platform.isAndroid ? 'mediacodec' : 'd3d11va',
      _ => Platform.isAndroid
          ? 'mediacodec,mediacodec-copy'
          : 'd3d11va,dxva2-copy',
    };
    await platform.setProperty('hwdec', hwdec);
    await platform.setProperty('scale', s.scaleAlgo);
    // Sigmoid upscaling is on by default in mpv and costs real GPU time
    // on every upscaled frame; only the extreme preset pays for it.
    await platform.setProperty('sigmoid-upscaling',
        s.qualityPreset == QualityPreset.extreme ? 'yes' : 'no');
    await platform.setProperty('framedrop', 'vo');
    await platform.setProperty('demuxer-max-bytes', '64MiB');
    await platform.setProperty('demuxer-max-back-bytes', '32MiB');
    await platform.setProperty('dscale', 'mitchell');
    final extreme = s.qualityPreset == QualityPreset.extreme;
    await platform.setProperty(
        'cscale', extreme ? 'krigbilateral' : 'bilinear');
    final heavy = s.qualityPreset == QualityPreset.high || extreme;
    await platform.setProperty('scale-antiring', heavy ? '0.6' : '0');
    await platform.setProperty('cscale-antiring', heavy ? '0.6' : '0');
    await platform.setProperty('tone-mapping', s.toneMapping);
    await platform.setProperty('hdr-compute-peak', extreme ? 'yes' : 'no');
    await platform.setProperty('target-prim', 'auto');
    await platform.setProperty('target-trc', 'auto');
    await platform.setProperty('deband', s.deband ? 'yes' : 'no');
    await platform.setProperty('deband-iterations', '1');
    await platform.setProperty('deband-threshold', '35');
    await platform.setProperty(
        'video-sync', s.interpolation ? 'display-resample' : 'audio');
    await platform.setProperty(
        'interpolation', s.interpolation ? 'yes' : 'no');
    if (s.interpolation) {
      await platform.setProperty('tscale', 'oversample');
    }
    await platform.setProperty(
        'sub-scale', (s.doubleOf('subtitleSize', 100) / 100).toString());
    await platform.setProperty(
        'slang', s.boolOf('preferZhTw', true) ? 'zh-Hant,zh-TW,chi,zho' : '');
    await platform.setProperty(
        'af', s.boolOf('loudnorm', false) ? 'loudnorm' : '');
    if (Platform.isWindows) {
      await platform.setProperty('audio-spdif',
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
    if (_fullscreen) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      await SystemChrome.setPreferredOrientations(
          [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    } else {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    }
    _wake();
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _statsTimer?.cancel();
    for (final sub in _subs) {
      sub.cancel();
    }
    if (widget.settings.boolOf('rememberPos', true)) {
      widget.settings.saveResume(_currentPath, _player.state.position);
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
    final narrow = MediaQuery.sizeOf(context).width <= 820;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: MouseRegion(
                onHover: (_) => _wake(),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _toggleOverlay,
                  onDoubleTapDown: (d) {
                    final w = MediaQuery.sizeOf(context).width;
                    final pos = _player.state.position;
                    if (d.localPosition.dx < w * 0.4) {
                      _player.seek(pos - const Duration(seconds: 10));
                    } else if (d.localPosition.dx > w * 0.6) {
                      _player.seek(pos + const Duration(seconds: 10));
                    }
                    _wake();
                  },
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Video(controller: _controller, controls: NoVideoControls),
                      if (_error != null)
                        Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text('播放失敗：$_error',
                                style: const TextStyle(
                                    color: Colors.white70, fontSize: 13)),
                          ),
                        ),
                      _topBar(),
                      _bottomBar(narrow),
                    ],
                  ),
                ),
              ),
            ),
            if (!_fullscreen) _infoRow(context),
          ],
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
                _bareIcon(Icons.arrow_back_ios_new, size: 18,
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
                          size: 24,
                          onTap: () {
                            _player.playOrPause();
                            _wake();
                          },
                        ),
                      ),
                      if (!narrow) ...[
                        if (_hasQueue)
                          _bareIcon(Icons.skip_previous, onTap: () {
                            if (_index > 0) _openAt(_index - 1, resume: true);
                            _wake();
                          }),
                        _bareIcon(Icons.replay_10, onTap: () {
                          _player.seek(_player.state.position -
                              const Duration(seconds: 10));
                          _wake();
                        }),
                        _bareIcon(Icons.forward_10, onTap: () {
                          _player.seek(_player.state.position +
                              const Duration(seconds: 10));
                          _wake();
                        }),
                        if (_hasQueue)
                          _bareIcon(Icons.skip_next, onTap: () {
                            if (_index + 1 < widget.queue.length) {
                              _openAt(_index + 1, resume: true);
                            }
                            _wake();
                          }),
                        StreamBuilder<double>(
                          stream: _player.stream.volume,
                          builder: (_, snap) {
                            final vol = snap.data ?? _player.state.volume;
                            return Row(mainAxisSize: MainAxisSize.min, children: [
                              _bareIcon(
                                  vol <= 0
                                      ? Icons.volume_off
                                      : Icons.volume_up,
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
                          onTap: () => _showTrackMenu(subtitle: true)),
                      _bareIcon(Icons.audiotrack_outlined,
                          onTap: () => _showTrackMenu(subtitle: false)),
                      _bareIcon(Icons.image_outlined,
                          onTap: _showQualityMenu),
                      if (!narrow)
                        _bareIcon(Icons.picture_in_picture_alt_outlined,
                            onTap: _wake),
                      _bareIcon(Icons.fullscreen, onTap: _toggleFullscreen),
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
        return SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 4,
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
        );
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
      {double size = 19, required VoidCallback onTap}) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: SizedBox(
        width: 32,
        height: 32,
        child: Icon(icon, color: Colors.white, size: size),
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
            Text(
                '解碼 ${_hwdecCurrent == 'no' ? '軟解' : _hwdecCurrent}  ',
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
  Future<void> _showSpeedMenu() async {
    _wake();
    const rates = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];
    final picked = await showModalBottomSheet<double>(
      context: context,
      constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.6),
      builder: (_) => SafeArea(
        child: GridView.count(
          crossAxisCount: 3,
          shrinkWrap: true,
          childAspectRatio: 2.4,
          children: [
            for (final r in rates)
              ListTile(
                leading: Icon(Icons.check,
                    size: 16,
                    color: r == _rate ? null : Colors.transparent),
                title: Text('${r.toStringAsFixed(2).replaceAll(RegExp(r'0$'), '')}×'),
                onTap: () => Navigator.pop(context, r),
              ),
          ],
        ),
      ),
    );
    if (picked != null) {
      setState(() => _rate = picked);
      await _player.setRate(picked);
    }
    _wake();
  }

  Future<void> _showTrackMenu({required bool subtitle}) async {
    _wake();
    await showModalBottomSheet<void>(
      context: context,
      constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.6),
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
            final currentId =
                subtitle ? current.subtitle.id : current.audio.id;
            return ListView(
              shrinkWrap: true,
              children: [
                ListTile(
                  title: Text(subtitle ? '字幕' : '音軌',
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
                if (items.length <= 2)
                  const ListTile(title: Text('沒有其他軌道')),
                for (final t in items)
                  ListTile(
                    leading: Icon(Icons.check,
                        size: 16,
                        color: t.id == currentId
                            ? null
                            : Colors.transparent),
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
      constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.6),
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
                    color: s.qualityPreset == preset
                        ? null
                        : Colors.transparent),
                title: Text(label),
                onTap: () {
                  s.qualityPreset = preset;
                  _applyQualitySettings();
                  Navigator.pop(context);
                },
              ),
            const ListTile(
                title: Text('解碼',
                    style: TextStyle(fontWeight: FontWeight.w700))),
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
