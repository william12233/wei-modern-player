part of 'player_page.dart';

extension _PlayerInput on _PlayerPageState {
  void _wake() {
    if (_frameStepMode) return; // arrows only; bars stay hidden
    if (!_overlayVisible) {
      _refresh(() => _overlayVisible = true);
      if (!_native) _refreshStats();
    }
    _applySystemUi();
    _sessionTimer?.cancel();
    _pipTimer?.cancel();
    _watchdogTimer?.cancel();
    _hideTimer?.cancel();
    final sec = widget.settings.autoHideSeconds;
    if (sec > 10) return; // never hide
    _hideTimer = Timer(Duration(milliseconds: (sec * 1000).round()), () {
      if (!mounted) return;
      _refresh(() => _overlayVisible = false);
      _applySystemUi();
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
    _scrubSeekAt = null;
    _scrubSeekTarget = null;
    final v =
        ((e.position.dx - rect.left - 6) / (rect.width - 12)).clamp(0.0, 1.0);
    _refresh(() => _scrubRatio = v);
    // No seek on pointer-down: a tap seeks once on release, a
    // drag previews with throttled keyframe seeks while moving.
    // Seeking here and again on release queued two full seeks
    // per scrub.
    _wake();
  }

  void _onSeekPointerMove(PointerMoveEvent e) {
    if (e.pointer != _seekPointerId || _pinching) return;
    final rect = _globalRect(_seekBarKey);
    if (rect == null) return;
    final v =
        ((e.position.dx - rect.left - 6) / (rect.width - 12)).clamp(0.0, 1.0);
    _refresh(() => _scrubRatio = v);
    // Live preview: throttled keyframe seeks so the picture
    // follows the finger with clean frames, never a seek per
    // pointer-move event.
    final target = _snap.duration * v;
    final now = DateTime.now();
    if (scrubSeekDue(
        lastAt: _scrubSeekAt,
        lastTarget: _scrubSeekTarget,
        now: now,
        target: target)) {
      _scrubSeekAt = now;
      _scrubSeekTarget = target;
      _seekTo(target);
    }
    _wake();
  }

  void _onSeekPointerEnd(PointerEvent e, {bool cancel = false}) {
    if (e.pointer != _seekPointerId) return;
    _seekPointerId = null;
    _seekSuppressUntil = DateTime.now().add(const Duration(milliseconds: 350));
    final v = _scrubRatio;
    if (!cancel && !_pinching && v != null) {
      final target = _snap.duration * v;
      // Final seek only if the release point differs from the
      // last preview seek (a tap has none, so it seeks here).
      if (_scrubSeekTarget == null ||
          (target - _scrubSeekTarget!).abs() >
              const Duration(milliseconds: 300)) {
        _seekTo(target);
      }
    }
    _seekStartPos = null;
    if (mounted) _refresh(() => _scrubRatio = null);
    _wake();
  }

  void _toggleOverlay() {
    if (_overlayVisible) {
      _sessionTimer?.cancel();
      _pipTimer?.cancel();
      _watchdogTimer?.cancel();
      _hideTimer?.cancel();
      _refresh(() => _overlayVisible = false);
      _applySystemUi();
    } else {
      _wake();
    }
  }

  Future<void> _toggleFullscreen() async {
    if (Platform.isWindows) {
      _refresh(() => _fullscreen = !_fullscreen);
      await windowManager.setFullScreen(_fullscreen);
    } else if (Platform.isAndroid) {
      // Android fullscreen is orientation: the button just
      // turns the screen to the other orientation class.
      // Portrait -> landscape enters fullscreen (system bars
      // hide with the flip); landscape -> portrait leaves it.
      // There is no landscape-but-not-fullscreen state, and
      // physically rotating the phone does the same thing.
      final targetLandscape = !_screenLandscape;
      _orientationOverride = targetLandscape;
      _nudgedLandscape = targetLandscape;
      unawaited(OpenCoordinator.instance
          .nudgeOrientation(landscape: targetLandscape));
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

  bool _hardwareKey(KeyEvent event) {
    if (!mounted) return false;
    // A dialog/menu route on top owns the keyboard (Esc closes
    // it, space activates its buttons); don't act behind it.
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    // Never steal keys from a text field.
    final focusContext = FocusManager.instance.primaryFocus?.context;
    if (focusContext?.widget is EditableText) return false;
    return _onKey(event) == KeyEventResult.handled;
  }

  KeyEventResult _onKey(KeyEvent event) {
    // Held arrow keys repeat: each repeat is another ±step, and
    // the steps accumulate (see _seekStepBy) instead of every
    // repeat seeking from the same lagging position.
    if (event is KeyRepeatEvent &&
        (event.logicalKey == LogicalKeyboardKey.arrowLeft ||
            event.logicalKey == LogicalKeyboardKey.arrowRight) &&
        !_frameStepMode) {
      _seekStepBy(event.logicalKey == LogicalKeyboardKey.arrowLeft
          ? -_seekStep
          : _seekStep);
      _wake();
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (_frameStepMode) {
      // Arrows step one frame; Esc/space leave the mode.
      if (key == LogicalKeyboardKey.arrowLeft ||
          key == LogicalKeyboardKey.comma) {
        _frameStep(false);
      } else if (key == LogicalKeyboardKey.arrowRight ||
          key == LogicalKeyboardKey.period) {
        _frameStep(true);
      } else if (key == LogicalKeyboardKey.escape) {
        _exitFrameStepMode();
      } else if (key == LogicalKeyboardKey.space) {
        _exitFrameStepMode();
        _engine.playOrPause();
      } else {
        return KeyEventResult.ignored;
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.space) {
      _engine.playOrPause();
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      _seekStepBy(-_seekStep);
    } else if (key == LogicalKeyboardKey.arrowRight) {
      _seekStepBy(_seekStep);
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
    } else if (key == LogicalKeyboardKey.comma && !_native) {
      _enterFrameStepMode();
      _frameStep(false);
    } else if (key == LogicalKeyboardKey.period && !_native) {
      _enterFrameStepMode();
      _frameStep(true);
    } else if (key == LogicalKeyboardKey.keyS && !_native) {
      _screenshot();
    } else if (key == LogicalKeyboardKey.keyI) {
      _showMediaInfo();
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
    } else if (key == LogicalKeyboardKey.escape && _isFullscreen) {
      _toggleFullscreen();
    } else {
      return KeyEventResult.ignored;
    }
    _wake();
    return KeyEventResult.handled;
  }
}
