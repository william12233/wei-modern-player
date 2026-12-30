part of 'player_page.dart';

extension _PlayerControls on _PlayerPageState {
  /// Push the current zoom state into mpv (gpu-next native
  /// surface only; standard/Android zoom at the display layer).
  /// Coalesced: a pinch fires many move events, and only the
  /// latest state matters, so at most one apply is in flight and
  /// one pending re-apply is remembered.
  void _applyNativeZoom() {
    if (!_hdrSurface) return;
    if (_nativeZoomInFlight) {
      _nativeZoomPending = true;
      return;
    }
    _nativeZoomInFlight = true;
    unawaited(_engine
        .applyNativeZoom(
      scale: _zoomScale,
      offset: _zoomOffset,
      viewport: _surfaceSize,
      videoSize: Size((_snap.videoWidth ?? 0).toDouble(),
          (_snap.videoHeight ?? 0).toDouble()),
      cover: _fit == BoxFit.cover,
    )
        .whenComplete(() {
      final zoomDiag = _engine.lastZoomDiag;
      if (zoomDiag != null) {
        widget.settings.setStringSilent(diagZoomKey, zoomDiag);
      }
      _nativeZoomInFlight = false;
      if (_nativeZoomPending) {
        _nativeZoomPending = false;
        if (mounted) _applyNativeZoom();
      }
    }));
  }

  void _showZoomHint() {
    _zoomHintTimer?.cancel();
    _refresh(() => _gestureHint = zoomHintLabel(_zoomScale));
    _zoomHintTimer = Timer(const Duration(milliseconds: 800), () {
      if (mounted && _gestureHint == zoomHintLabel(_zoomScale)) {
        _refresh(() => _gestureHint = null);
      }
    });
  }

  void _onZoomPointerDown(PointerDownEvent e) {
    if (_locked || _current.isAudio) return;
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
        _refresh(() => _gestureHint = null);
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
      _refresh(() {
        _zoomScale = r.scale;
        _zoomOffset = r.offset;
        _gestureHint = zoomHintLabel(_zoomScale);
      });
      _applyNativeZoom();
    } else if (_zoomActive && _panLast != null) {
      final delta = e.localPosition - _panLast!;
      _panLast = e.localPosition;
      _refresh(() {
        _zoomOffset = clampZoomOffset(
          offset: _zoomOffset + delta,
          scale: _zoomScale,
          viewport: _surfaceSize,
        );
      });
      _applyNativeZoom();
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
    _refresh(() {
      _zoomScale = 1;
      _zoomOffset = Offset.zero;
    });
    _applyNativeZoom();
    _showZoomHint();
  }

  /// Video surface. Zoom wraps the surface only: overlay bars
  /// and subtitles are siblings in the Stack and never scale.
  /// On the gpu-next native surface mpv itself zooms
  /// (video-zoom/video-pan), so no Transform is applied here.
  Widget _videoSurface() {
    final surface = _engine.buildVideo(fit: _fit);
    if (_hdrSurface || !_zoomActive) return surface;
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
                if (widget.showBackButton) ...[
                  _bareIcon(Icons.arrow_back_ios_new,
                      label: tr('返回'), size: 18, onTap: _exitPlayer),
                  const SizedBox(width: 10),
                ],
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
                // Stats chips rebuild alone on a stats tick.
                ValueListenableBuilder<PlayerStats>(
                  valueListenable: _stats,
                  builder: (_, stats, __) => Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (showDecoder &&
                          stats.hwdec != null &&
                          stats.hwdec!.isNotEmpty) ...[
                        // Decoder chip is the quick-adjust entry now
                        // that the bottom bar has no decode item.
                        InkWell(
                          key: const Key('decoderChip'),
                          borderRadius: BorderRadius.circular(6),
                          onTap: _native ? null : _showDecoderPanel,
                          child:
                              _chip(stats.hwdec == 'no' ? tr('軟解') : tr('硬解')),
                        ),
                        const SizedBox(width: 6),
                      ],
                      if (_show(PlayerDisplayItem.resolution) &&
                          qualityChipLabel(_videoLabel, stats.fps) != null)
                        _chip(qualityChipLabel(_videoLabel, stats.fps)!),
                    ],
                  ),
                ),
                if (showDecoder && _native)
                  ValueListenableBuilder<EngineSnapshot>(
                    valueListenable: _engine.snapshot,
                    builder: (_, snap, __) => _chip(
                        '${nativeEngineLabel(isAndroid: Platform.isAndroid, isWindows: Platform.isWindows)}'
                        '${snap.videoWidth != null && snap.videoHeight != null ? ' · ${snap.videoWidth}×${snap.videoHeight}' : ''}'),
                  ),
                if (Platform.isWindows && !_fullscreen) ...[
                  const SizedBox(width: 10),
                  WindowCaptionButtons(
                    maximized: _windowMaximized,
                    onMinimize: () => windowManager.minimize(),
                    onToggleMaximize: _toggleWindowMaximized,
                    onClose: _exitPlayer,
                  ),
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
      if (mounted) _refresh(() => _windowMaximized = false);
    } else {
      await windowManager.maximize();
      if (mounted) _refresh(() => _windowMaximized = true);
    }
    _wake();
  }

  /// Optional tool buttons (display-settings toggles; frame step
  /// defaults on so it can be found, the rest default off).
  /// Libmpv-only tools hide on the native engine, never fake.
  List<Widget> _extraTools() {
    return [
      if (_show(PlayerDisplayItem.audio) && !_native)
        _bareIcon(Icons.audiotrack_outlined,
            label: tr('音軌'), onTap: () => _showTrackMenu(subtitle: false)),
      if (_show(PlayerDisplayItem.queue) && _hasQueue)
        _bareIcon(Icons.playlist_play,
            label: tr('播放佇列'), onTap: _showQueueMenu),
      if (_show(PlayerDisplayItem.frameStep) && !_native)
        _bareIcon(Icons.slow_motion_video,
            label: tr('逐幀模式'), onTap: _enterFrameStepMode),
      if (_show(PlayerDisplayItem.abLoop) && !_native)
        _bareIcon(Icons.repeat, label: tr('A-B 循環'), onTap: _toggleAbLoop),
      if (_show(PlayerDisplayItem.screenshot) && !_native)
        _bareIcon(Icons.photo_camera_outlined,
            label: tr('截圖'), onTap: _screenshot),
      if (_show(PlayerDisplayItem.lock))
        _bareIcon(Icons.lock_outline, label: tr('鎖定控制'), onTap: () {
          _refresh(() {
            _locked = true;
            _overlayVisible = false;
          });
          _applySystemUi();
        }),
    ];
  }

  Widget _bottomBar(bool narrow) {
    // Resident row only: seek + time + prev/play/next +
    // fullscreen + expand arrow. Every other function (speed,
    // subtitles, PiP, frame step, tools, volume, skip-10) lives
    // in the expandable row above the transport row, shown by
    // the arrow and retained across overlay hide/show
    // (2026-12-23: do not cram functions into the seek bar).
    final transport = <Widget>[
      _bareIcon(Icons.skip_previous,
          label: tr('上一部'), size: 21, enabled: _index > 0, onTap: () {
        if (_index > 0) _openAt(_index - 1, resume: true);
        _wake();
      }),
      ValueListenableBuilder<EngineSnapshot>(
        valueListenable: _engine.snapshot,
        builder: (_, snap, __) => _bareIcon(
          snap.playing ? Icons.pause : Icons.play_arrow,
          label: snap.playing ? tr('暫停') : tr('播放'),
          size: 24,
          onTap: () {
            _engine.playOrPause();
            _wake();
          },
        ),
      ),
      _bareIcon(Icons.skip_next,
          label: tr('下一部'),
          size: 21,
          enabled: _index + 1 < _items.length, onTap: () {
        if (_index + 1 < _items.length) {
          _openAt(_index + 1, resume: true);
        }
        _wake();
      }),
    ];
    final functions = <Widget>[
      ..._extraTools(),
      if (_show(PlayerDisplayItem.speed)) _speedButton(),
      if (_show(PlayerDisplayItem.subtitle) && !_native)
        _bareIcon(Icons.closed_caption_outlined,
            label: tr('字幕'), onTap: () => _showTrackMenu(subtitle: true)),
      if (_show(PlayerDisplayItem.pip) && Platform.isAndroid)
        _bareIcon(Icons.picture_in_picture_alt_outlined,
            label: tr('子母畫面'), onTap: _togglePip),
      if (_show(PlayerDisplayItem.mediaInfo))
        _bareIcon(Icons.info_outline,
            label: tr('詳細資訊'), onTap: _showMediaInfo),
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
                  AnimatedSize(
                    duration: const Duration(milliseconds: 220),
                    alignment: Alignment.bottomCenter,
                    child: !_barExpanded
                        ? const SizedBox(width: double.infinity, height: 0)
                        : Row(
                            key: const Key('functionRow'),
                            children: [
                              if (!narrow && _show(PlayerDisplayItem.volume))
                                _volumeControl(),
                              Expanded(
                                child: Wrap(
                                  alignment: WrapAlignment.end,
                                  children: functions,
                                ),
                              ),
                            ],
                          ),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            if (_show(PlayerDisplayItem.time))
                              Flexible(child: _timeText(narrow)),
                          ],
                        ),
                      ),
                      Row(mainAxisSize: MainAxisSize.min, children: transport),
                      Expanded(
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            InkWell(
                              key: const Key('expandToggle'),
                              borderRadius: BorderRadius.circular(8),
                              onTap: () {
                                _refresh(() => _barExpanded = !_barExpanded);
                                widget.settings.setBoolSilent(
                                    'playerBarExpanded', _barExpanded);
                                _wake();
                              },
                              child: SizedBox(
                                width: 32,
                                height: 32,
                                child: AnimatedRotation(
                                  turns: _barExpanded ? 0.5 : 0,
                                  duration: const Duration(milliseconds: 220),
                                  child: const Icon(Icons.keyboard_arrow_up,
                                      color: Colors.white, size: 20),
                                ),
                              ),
                            ),
                            _bareIcon(
                                _isFullscreen
                                    ? Icons.fullscreen_exit
                                    : Icons.fullscreen,
                                label:
                                    _isFullscreen ? tr('離開全螢幕') : tr('全螢幕'),
                                onTap: _toggleFullscreen),
                          ],
                        ),
                      ),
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

  Widget _volumeControl() {
    return ValueListenableBuilder<EngineSnapshot>(
      valueListenable: _engine.snapshot,
      builder: (_, snap, __) {
        final vol = _displayVolume;
        // Position ticks rebuild this builder constantly; the
        // slider only changes when the volume itself does.
        if (_volumeWidget != null && _volumeWidgetValue == vol) {
          return _volumeWidget!;
        }
        _volumeWidgetValue = vol;
        return _volumeWidget = Row(mainAxisSize: MainAxisSize.min, children: [
          _bareIcon(vol <= 0 ? Icons.volume_off : Icons.volume_up,
              label: vol <= 0 ? tr('取消靜音') : tr('靜音'), onTap: () {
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
            return SizedBox(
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
    // Disabled (e.g. no previous item) stays
    // visible dimmed: prev/next are fixed elements.
    return InkWell(
      key: _buttonKeys.putIfAbsent(label, GlobalKey.new),
      borderRadius: BorderRadius.circular(8),
      onTap: enabled ? onTap : null,
      child: SizedBox(
        width: 32,
        height: 32,
        child: Icon(icon,
            color: enabled ? Colors.white : Colors.white30, size: size),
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
    return ValueListenableBuilder<PlayerStats>(
      valueListenable: _stats,
      builder: (_, stats, __) {
        final text = bottomInfoText(stats.bitrate, stats.dropped,
            droppedUnknown: _native);
        if (text == null) return const SizedBox.shrink();
        // Sit above the bottom bar; the expanded function row
        // makes the bar one row taller.
        return Positioned(
          right: narrow ? 16 : 20,
          bottom: (narrow ? 86 : 94) +
              (_barExpanded ? 32 : 0) +
              MediaQuery.viewPaddingOf(context).bottom,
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
      },
    );
  }

  // Popover menus are bottom sheets constrained to the player area;
  // they never overflow the player bounds.
  /// One frame forward/back: exactly one frame per tap, never a
  /// seek. Taps are serialised through [_frameStepQueue] so rapid
  /// clicking steps frame by frame in order — concurrent mpv
  /// commands could coalesce and skip. Pauses playback; libmpv
  /// only — the native engine cannot step frame-accurately and
  /// the control is hidden there instead of faking it.
}
