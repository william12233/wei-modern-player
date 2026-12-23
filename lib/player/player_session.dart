part of 'player_page.dart';

extension _PlayerSession on _PlayerPageState {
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
    unawaited(OpenCoordinator.instance
        .updateMediaSession(
          title: _currentTitle,
          playing: _snap.playing,
          position: _snap.position,
          duration: _snap.duration,
          hasNext: _index + 1 < _items.length,
          hasPrev: _index > 0,
        )
        .then((_) => widget.settings.setStringSilent(
            diagBackgroundKey,
            backgroundDiagText(
                OpenCoordinator.instance.lastBackgroundStatus))));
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
    } catch (e, st) {
      CrashLog.recordCaught('player_page.dart:733', e, st);
      // PiP is best-effort; never break playback for it.
    }
  }

  void _onMediaControl(String cmd) {
    if (!mounted) return;
    if (cmd.startsWith('seek:')) {
      final ms = int.tryParse(cmd.substring(5));
      if (ms != null) _seekTo(Duration(milliseconds: ms));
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

  /// content:// fd fallback: copy to cache with progress, then play
  /// the copy. Resume/history keep the original URI as identity.
  Future<void> _retryViaCopy() async {
    if (_preparingCopy) return;
    _refresh(() {
      _preparingCopy = true;
      _copyRatio = null;
      _error = null;
    });
    final prepared =
        await OpenCoordinator.instance.prepare(_current, copy: true);
    if (!mounted) return;
    _refresh(() => _preparingCopy = false);
    if (prepared.source == _current.source) {
      _refresh(() => _error = tr('無法開啟這個檔案（來源應用未授權或格式不支援）'));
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
      _refresh(() => _sysVolumeFailed = true);
      return;
    }
    if (v != _sysVolume) _refresh(() => _sysVolume = v);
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
        if (mounted) _refresh(() => _sysVolumeFailed = true);
        _engine.setVolume(target);
        return target;
      }
      if (mounted) _refresh(() => _sysVolume = actual);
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
}
