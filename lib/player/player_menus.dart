part of 'player_page.dart';

extension _PlayerMenus on _PlayerPageState {
  void _frameStep(bool forward) {
    _frameStepping = true;
    _frameStepQueue = _frameStepQueue.then((_) async {
      final ok = await _engine.frameStep(forward: forward);
      if (!ok) _frameStepping = false;
      if (!mounted) return;
      if (!ok) {
        _refresh(() => _gestureHint = tr('逐幀失敗（此格式不支援）'));
        Future.delayed(const Duration(milliseconds: 900), () {
          if (mounted && _gestureHint == tr('逐幀失敗（此格式不支援）')) {
            _refresh(() => _gestureHint = null);
          }
        });
      }
    });
  }

  void _enterFrameStepMode() {
    _hideTimer?.cancel();
    _refresh(() {
      _frameStepMode = true;
      _overlayVisible = false;
      _gestureHint = null;
    });
    _applySystemUi();
    _engine.pause();
  }

  void _exitFrameStepMode() {
    if (!_frameStepMode) return;
    _refresh(() => _frameStepMode = false);
    _wake();
  }

  /// Frame-step mode chrome: two small translucent arrows at the
  /// bottom centre, screenshot between them when that display
  /// item is enabled. Everything else (seek bar, top bar, info)
  /// is hidden; tapping anywhere else exits the mode.
  Widget _frameStepArrows() {
    Widget arrow(IconData icon, String label, VoidCallback onTap) => InkWell(
          key: Key('frameStep-$label'),
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Container(
            width: 44,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                  color: Colors.white.withValues(alpha: 0.25), width: 0.7),
            ),
            child: Icon(icon,
                size: 20, color: Colors.white.withValues(alpha: 0.85)),
          ),
        );
    return Positioned(
      left: 0,
      right: 0,
      bottom: 18 + MediaQuery.viewPaddingOf(context).bottom,
      child: Row(
        key: const Key('frameStepArrows'),
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          arrow(Icons.chevron_left, tr('上一幀'), () => _frameStep(false)),
          if (_show(PlayerDisplayItem.screenshot) && !_native) ...[
            const SizedBox(width: 10),
            arrow(Icons.photo_camera_outlined, tr('截圖'), _screenshot),
          ],
          const SizedBox(width: 10),
          arrow(Icons.chevron_right, tr('下一幀'), () => _frameStep(true)),
        ],
      ),
    );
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
      if (mounted) _refresh(() => _gestureHint = tr('截圖已存'));
    } catch (e, st) {
      CrashLog.recordCaught('player_page.dart:2650', e, st);
      if (mounted) _refresh(() => _gestureHint = tr('截圖失敗'));
    }
    Future.delayed(const Duration(milliseconds: 1200), () {
      if (mounted) _refresh(() => _gestureHint = null);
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
        if (mounted) _refresh(() => _gestureHint = tr('A 點已設，再按設 B'));
      } else if (_abA! >= 0) {
        await platform.setProperty('ab-loop-b', '$pos');
        _abA = -1;
        if (mounted) _refresh(() => _gestureHint = tr('A-B 循環中'));
      } else {
        await platform.setProperty('ab-loop-a', 'no');
        await platform.setProperty('ab-loop-b', 'no');
        _abA = null;
        if (mounted) _refresh(() => _gestureHint = tr('A-B 循環已取消'));
      }
    } catch (e, st) {
      CrashLog.recordCaught('player_page.dart:2678', e, st);
    }
    Future.delayed(const Duration(milliseconds: 1200), () {
      if (mounted) _refresh(() => _gestureHint = null);
    });
    _wake();
  }

  /// MediaInfo-style detail page for the current item. libmpv:
  /// read straight from the playing demuxer (selected tracks and
  /// loaded sidecar subtitles included). Native engine exposes
  /// no demuxer data, so probe the source demux-only instead of
  /// showing a half-empty page.
  Future<void> _showMediaInfo() async {
    _wake();
    final item = _current;
    await showMediaInfoSheet(
      context,
      load: () {
        final platform = _player?.platform;
        if (platform is NativePlayer) {
          return readMediaInfo(
            platform,
            title: item.title,
            source: item.source,
            fallbackFileSizeBytes: item.sizeBytes,
          );
        }
        return probeMediaInfo(
          item.source,
          title: item.title,
          httpHeaders: item.httpHeaders,
          fallbackFileSizeBytes: item.sizeBytes,
        );
      },
    );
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
        PopupMenuItem(value: 'play', child: Text(tr('播放 / 暫停'))),
        if (!_native) ...[
          PopupMenuItem(value: 'subtitle', child: Text(tr('字幕'))),
          PopupMenuItem(value: 'audio', child: Text(tr('音軌'))),
          PopupMenuItem(value: 'decoder', child: Text(tr('解碼'))),
          PopupMenuItem(value: 'framePrev', child: Text(tr('上一幀'))),
          PopupMenuItem(value: 'frameNext', child: Text(tr('下一幀'))),
          PopupMenuItem(value: 'screenshot', child: Text(tr('截圖'))),
          PopupMenuItem(value: 'abLoop', child: Text(tr('A-B 循環'))),
        ],
        if (_hasQueue) PopupMenuItem(value: 'queue', child: Text(tr('播放佇列'))),
        PopupMenuItem(value: 'mediaInfo', child: Text(tr('詳細資訊'))),
        PopupMenuItem(value: 'fit', child: Text(tr('畫面比例'))),
        if (Platform.isAndroid)
          PopupMenuItem(value: 'lock', child: Text(tr('鎖定控制'))),
        PopupMenuItem(value: 'fullscreen', child: Text(tr('全螢幕'))),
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
      case 'framePrev':
        _enterFrameStepMode();
        _frameStep(false);
      case 'frameNext':
        _enterFrameStepMode();
        _frameStep(true);
      case 'screenshot':
        _screenshot();
      case 'abLoop':
        _toggleAbLoop();
      case 'queue':
        _showQueueMenu();
      case 'mediaInfo':
        _showMediaInfo();
      case 'lock':
        _refresh(() {
          _locked = true;
          _overlayVisible = false;
        });
        _applySystemUi();
      case 'fit':
        _refresh(() {
          _fit = switch (_fit) {
            BoxFit.contain => BoxFit.cover,
            BoxFit.cover => BoxFit.fill,
            _ => BoxFit.contain,
          };
          _gestureHint = switch (_fit) {
            BoxFit.cover => tr('填滿裁切'),
            BoxFit.fill => tr('拉伸填滿'),
            _ => tr('原始比例'),
          };
        });
        _applyNativeZoom();
        Future.delayed(const Duration(milliseconds: 900), () {
          if (mounted) _refresh(() => _gestureHint = null);
        });
        _wake();
      case 'fullscreen':
        _toggleFullscreen();
    }
    _wake();
  }

  /// Manually pick a subtitle file (any folder, any name). The
  /// same-name file next to the video already loads by default;
  /// this is for everything else.
  Future<void> _loadExternalSubtitle() async {
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: subtitleExtensions,
      );
      final path = files.firstOrNull?.path;
      if (path == null || _player == null) return;
      await _player!.setSubtitleTrack(SubtitleTrack.uri(path));
      if (mounted) _refresh(() => _gestureHint = tr('已載入字幕'));
    } catch (e, st) {
      CrashLog.recordCaught('subtitle-picker', e, st);
      if (mounted) _refresh(() => _gestureHint = tr('字幕載入失敗'));
    }
    _wake();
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
                    Text(tr('倍速'),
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
                    _refresh(() => _rate = v);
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
              if (t.id == 'auto') return tr('自動');
              if (t.id == 'no') return tr('關閉');
              return t.title ?? t.language ?? t.id;
            }

            final items = subtitle ? tracks.subtitle : tracks.audio;
            final currentId = subtitle ? current.subtitle.id : current.audio.id;
            return ListView(
              shrinkWrap: true,
              children: [
                ListTile(
                  title: Text(subtitle ? tr('字幕') : tr('音軌'),
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
                if (items.length <= 2) ListTile(title: Text(tr('沒有其他軌道'))),
                if (subtitle)
                  ListTile(
                    leading: const Icon(Icons.folder_open_outlined, size: 18),
                    title: Text(tr('載入外部字幕')),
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
                Text(tr('解碼'),
                    style:
                        TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                // Actual renderer lives here and in diagnostics,
                // not as a permanent chip on the player.
                if (_stats.value.renderer != null) ...[
                  SizedBox(height: 4),
                  Text(trf('渲染器 {0}', [_stats.value.renderer]),
                      style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(sheetContext)
                              .colorScheme
                              .onSurfaceVariant)),
                ],
                SizedBox(height: 10),
                SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(value: 'auto', label: Text(tr('硬解'))),
                    ButtonSegment(value: 'force', label: Text(tr('強制硬解'))),
                    ButtonSegment(value: 'software', label: Text(tr('軟解'))),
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
                    title: Text(tr('零拷貝硬解'), style: TextStyle(fontSize: 13.5)),
                    value: s.boolOf('zeroCopyHwdec', true),
                    onChanged: (v) {
                      s.setBool('zeroCopyHwdec', v);
                      _applyQualitySettings();
                      setSheetState(() {});
                      _wake();
                    },
                  ),
                const SizedBox(height: 6),
                Text(tr('畫質調整在「設定」裡'),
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
      return GestureDetector(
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
                    style:
                        TextStyle(fontSize: 10, color: scheme.onSurfaceVariant),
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
