part of 'player_page.dart';

extension _PlayerOpen on _PlayerPageState {
  Future<void> _start() async {
    // Open first (known-working order from preview.16). Awaiting
    // setProperty before open left both platforms on a white screen
    // in preview.18.
    await _openAt(_index, resume: true);
    _applyQualitySettings();
    await _refreshStats();
  }

  /// Open item [index]. [startAt] (auto-reconnect) resumes at an
  /// exact position instead of the saved resume point.
  /// [isReconnect] marks the single automatic retry: it must not
  /// reset the reconnect guard, or failures would loop forever.
  Future<void> _openAt(int index,
      {required bool resume,
      Duration? startAt,
      bool isReconnect = false}) async {
    final nextIndex = index.clamp(0, _items.length - 1);
    if (nextIndex != _index && !isReconnect) {
      // Another video: the manual orientation choice was for
      // the previous one; auto-rotate decides again.
      _orientationOverride = null;
      _nudgedLandscape = null;
    }
    _index = nextIndex;
    _zoomScale = 1;
    _zoomOffset = Offset.zero;
    _frameStepping = false;
    _pointers.clear();
    _panLast = null;
    _copyFallbackTried = false;
    if (!isReconnect) _reconnectGuard.reset();
    _lastAdvanceAt = DateTime.now();
    _lastAdvancePos = startAt ?? Duration.zero;
    _lastSavedSecond = -1;
    if (mounted) _refresh(() => _error = null);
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
      if (message == null) return;
      // Remote stream never started and is not even buffering:
      // the resolved URL was likely already dead. Re-resolve
      // once; a still-buffering (slow) start is left alone.
      if (!_snap.buffering && _tryReconnectRemote(at: startAt)) return;
      _refresh(() => _error = message);
    });
    _dropTracker.markSeek(DateTime.now());
    final engineLabel = _engine.kind == PlaybackEngine.native
        ? (Platform.isAndroid
            ? tr('ExoPlayer（系統）')
            : tr('Media Foundation（系統）'))
        : 'libmpv';
    try {
      // Remote streaming: follow redirects (PikPak 302s to a
      // signed CDN URL) before the engine sees the URL, so the
      // Authorization header never has to cross hosts.
      var openPath = _currentPath;
      var openHeaders = _current.httpHeaders;
      if (openHeaders.isNotEmpty && openPath.startsWith('http')) {
        final resolved = await resolveStreamUrl(openPath, openHeaders);
        openPath = resolved.url;
        openHeaders = resolved.headers;
      }
      await _engine.open(openPath, httpHeaders: openHeaders);
    } catch (e) {
      widget.settings.setStringSilent(
          diagEngineKey,
          engineDiagText(
              engineLabel: engineLabel,
              ok: false,
              error: CrashLog.scrubPaths('$e')));
      // Remote open failed: one automatic re-resolve + resume
      // before the error is shown (the reconnect re-runs the
      // redirect resolution at the top of this method).
      if (!isReconnect &&
          reconnectWorthTrying(e, source: _current.source) &&
          _tryReconnectRemote(at: startAt)) {
        return;
      }
      CrashLog.record('playback-open', e);
      if (mounted) {
        _refresh(
            () => _error = playbackErrorMessage(e, source: _current.source));
      }
      return;
    }
    widget.settings.setStringSilent(
        diagEngineKey,
        engineDiagText(
            engineLabel: engineLabel,
            ok: true,
            width: _snap.videoWidth,
            height: _snap.videoHeight,
            durationSeconds: _snap.duration.inSeconds));
    if (!mounted) return;
    // mpv zoom/pan properties persist across files on the same
    // player; the zoom state was reset above, so push the reset
    // into mpv too or the next file starts zoomed.
    _applyNativeZoom();
    await _loadSidecarSubtitle();
    // Native engine swaps its controller per file; rebuild so the
    // new video surface is inserted.
    if (mounted) _refresh(() {});
    widget.settings.addRecent(_resumeKey);
    _updateMediaSession();
    await _engine.setRate(_rate);
    if (startAt != null && startAt > Duration.zero) {
      // Auto-reconnect: back to exactly where the stream died,
      // regardless of the remember-position setting.
      await _seekTo(startAt, exact: true);
      _lastSavedSecond = startAt.inSeconds;
      _lastAdvancePos = startAt;
      _lastAdvanceAt = DateTime.now();
    } else if (resume) {
      final target = resumeTarget(
        // History off also means saved positions are not used,
        // not just not written.
        remember: widget.settings.boolOf('rememberPos', true) &&
            widget.settings.recordHistory,
        savedSeconds: widget.settings.resumePositions[_resumeKey] ?? 0,
        durationSeconds: _snap.duration.inSeconds,
      );
      if (target != null) {
        await _seekTo(target, exact: true);
        _lastSavedSecond = target.inSeconds;
      }
    }
    _wake();
  }

  /// One automatic reconnect for a failed/stalled/cut remote
  /// stream: re-open the same item, which re-resolves the
  /// redirect from the original WebDAV URL (fresh signed URL)
  /// and resumes at [at] (default: current position, or the
  /// saved resume point when playback never started). Returns
  /// false when not remote or the episode's single attempt is
  /// already spent — the caller then shows the real error.
  bool _tryReconnectRemote({Duration? at}) {
    if (!mounted || !isRemoteStream(_current.source, _current.httpHeaders)) {
      return false;
    }
    var position = at ?? _snap.position;
    if (position <= Duration.zero) {
      final saved = widget.settings.resumePositions[_resumeKey] ?? 0;
      if (saved > 0) position = Duration(seconds: saved);
    }
    if (!_reconnectGuard.tryBegin(position)) return false;
    final hint = tr('連線中斷，重新連線中…');
    _refresh(() {
      _error = null;
      _gestureHint = hint;
    });
    _lastAdvanceAt = DateTime.now();
    unawaited(() async {
      try {
        await _openAt(_index,
            resume: false, startAt: position, isReconnect: true);
      } finally {
        _reconnectGuard.endAttempt();
        if (mounted && _gestureHint == hint) {
          _refresh(() => _gestureHint = null);
        }
      }
    }());
    return true;
  }

  /// Every user seek goes through here so the dropped-frame
  /// tracker can absorb the post-seek resync transient (see
  /// [DroppedFrameTracker]).
  Future<void> _seekTo(Duration position, {bool exact = false}) {
    _dropTracker.markSeek(DateTime.now());
    var target = position.isNegative ? Duration.zero : position;
    final dur = _snap.duration;
    if (dur > Duration.zero && target > dur) target = dur;
    _pendingSeekTarget = target;
    _pendingSeekAt = DateTime.now();
    return _engine.seek(target, exact: exact);
  }

  /// ±step fast-forward/rewind (double-tap sides, arrow keys):
  /// rapid repeats accumulate from the last requested target
  /// while the snapshot position is still resyncing.
  void _seekStepBy(Duration delta) {
    _seekTo(accumulatedSeekTarget(
      current: _snap.position,
      pending: _pendingSeekTarget,
      pendingAt: _pendingSeekAt,
      now: DateTime.now(),
      delta: delta,
    ));
  }

  /// Real decoder + dropped-frame numbers from mpv; hidden when unknown.
  Future<void> _refreshStats() async {
    final platform = _player?.platform;
    if (platform is! NativePlayer || !mounted) return;
    final now = DateTime.now();
    if (_lastStatsAt != null &&
        now.difference(_lastStatsAt!) < const Duration(milliseconds: 900)) {
      return;
    }
    _lastStatsAt = now;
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
      final next = PlayerStats(
        hwdec: hw,
        dropped: _dropTracker.update(
            (vo == null && dec == null) ? null : (vo ?? 0) + (dec ?? 0),
            DateTime.now()),
        fps: formatFps(fps),
        bitrate: (br == null || br == 0)
            ? null
            : '${(br / 1000000).toStringAsFixed(1)} Mbps',
        renderer: rendererLabel(
          requested: widget.settings.rendererMode,
          currentVo: voName,
          gpuApi: gpuApi,
        ),
      );
      if (next != _stats.value) _stats.value = next;
      // Persist what actually ran (diagnostics) and, on Android,
      // say once if mpv fell back from gpu-next to gpu.
      if (widget.settings.rendererMode != RendererMode.standard &&
          voName.trim().isNotEmpty) {
        widget.settings.setStringSilent(
            'rendererDiag',
            trf('渲染器 要求 {0} · 實際 vo={1} gpu-api={2} hwdec={3}',
                [widget.settings.rendererMode.name, voName, gpuApi, hw]));
        if (voName.trim() != 'gpu-next' && !_rendererFallbackNoted) {
          _rendererFallbackNoted = true;
          if (mounted) {
            _refresh(() => _gestureHint = tr('gpu-next 未啟用，已用標準渲染器播放'));
          }
        }
      }
    } catch (e, st) {
      CrashLog.recordCaught('player_page.dart:1054', e, st);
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
      } catch (e, st) {
        CrashLog.recordCaught('player_page.dart:1089', e, st);
      }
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
    await opt('cache-pause-initial', 'no');
    await opt('demuxer-seekable-cache', 'yes');
    // Sized by device memory: fixed 64+32MiB was heavy on
    // low-memory phones, small for desktop stream seeking.
    // Back-cache also feeds frame-back-step.
    final demuxer = demuxerCacheFor(
        totalMemoryBytes: totalMemoryBytes(), isWindows: Platform.isWindows);
    await opt('cache-secs', '${demuxer.cacheSecs}');
    await opt('demuxer-max-bytes', '${demuxer.maxMiB}MiB');
    await opt('demuxer-max-back-bytes', '${demuxer.backMiB}MiB');
    // Seek precision is chosen per seek command (see
    // mpvSeekCommand): user fast-forward/scrubbing is
    // keyframe-fast, resume/reconnect is exact. hr-seek=absolute
    // (mpv's default) keeps any other absolute seek precise
    // without forcing every ±10s tap to decode from the previous
    // keyframe — that stall-then-burst was the seek stutter and
    // broken first frames. hr-seek-framedrop stays on so the
    // exact seeks that remain skip pre-target frames quickly.
    await opt('hr-seek', 'absolute');
    await opt('hr-seek-framedrop', 'yes');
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
}

extension _PlayerSidecar on _PlayerPageState {
  /// Same-name subtitle file next to the video loads by default
  /// (movie.mkv + movie.zh-TW.srt). mpv's own sub-auto is turned
  /// off so this ranking — and the settings toggle — is the only
  /// thing deciding; a manually picked file still overrides.
  /// Never blocks or breaks playback: any failure is logged and
  /// the video simply plays without the sidecar.
  Future<void> _loadSidecarSubtitle() async {
    final player = _player;
    if (player == null) return; // native engine: no subtitle files
    final index = _index;
    try {
      final platform = player.platform;
      if (platform is NativePlayer) {
        await platform
            .setProperty('sub-auto', 'no')
            .timeout(const Duration(milliseconds: 800));
      }
      if (!widget.settings.boolOf('autoLoadSidecarSubtitle', true)) return;
      // Remote (WebDAV) items arrive with the same-name subtitle
      // already resolved from the server listing; the auth header
      // set for the video applies to the subtitle fetch too.
      final remoteSubtitle = _current.subtitleSource;
      if (remoteSubtitle != null) {
        var subtitleUrl = remoteSubtitle;
        if (_current.httpHeaders.isNotEmpty && subtitleUrl.startsWith('http')) {
          subtitleUrl =
              (await resolveStreamUrl(subtitleUrl, _current.httpHeaders)).url;
        }
        await player.setSubtitleTrack(SubtitleTrack.uri(subtitleUrl));
        return;
      }
      final sidecar = await findSidecarSubtitle(
        _currentPath,
        preferZhTw: widget.settings.boolOf('preferZhTw', true),
      );
      // A newer file may have opened while the folder was listed.
      if (sidecar == null || !mounted || _index != index) return;
      await player.setSubtitleTrack(SubtitleTrack.uri(sidecar));
    } catch (e, st) {
      CrashLog.recordCaught('subtitle-sidecar', e, st);
    }
  }
}
