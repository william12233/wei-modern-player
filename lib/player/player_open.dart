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

  Future<void> _openAt(int index, {required bool resume}) async {
    _index = index.clamp(0, _items.length - 1);
    _zoomScale = 1;
    _zoomOffset = Offset.zero;
    _frameStepping = false;
    _pointers.clear();
    _panLast = null;
    _copyFallbackTried = false;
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
      if (message != null) _refresh(() => _error = message);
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
        await _seekTo(target);
        _lastSavedSecond = target.inSeconds;
      }
    }
    _wake();
  }

  /// Every user seek goes through here so the dropped-frame
  /// tracker can absorb the post-seek resync transient (see
  /// [DroppedFrameTracker]).
  Future<void> _seekTo(Duration position) {
    _dropTracker.markSeek(DateTime.now());
    var target = position.isNegative ? Duration.zero : position;
    final dur = _snap.duration;
    if (dur > Duration.zero && target > dur) target = dur;
    return _engine.seek(target);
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
