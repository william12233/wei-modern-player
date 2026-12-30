/// Player leaf widgets + pure helpers: stats value, window
/// caption buttons, dropped-frame tracker, speed/double-tap math.
/// No dependency on the player page state.
library;

import 'package:material_ui/material_ui.dart';

import '../l10n.dart';

class PlayerStats {
  const PlayerStats(
      {this.hwdec, this.renderer, this.dropped, this.fps, this.bitrate});
  final String? hwdec;
  final String? renderer;
  final int? dropped;
  final String? fps;
  final String? bitrate;

  @override
  bool operator ==(Object other) =>
      other is PlayerStats &&
      other.hwdec == hwdec &&
      other.renderer == renderer &&
      other.dropped == dropped &&
      other.fps == fps &&
      other.bitrate == bitrate;

  @override
  int get hashCode => Object.hash(hwdec, renderer, dropped, fps, bitrate);
}

/// Windows caption buttons (minimize / maximize / close) fused
/// into the translucent top bar. Each button is its own rounded
/// box separated by a clear gap — adjacent boxes touching made
/// the borders look overlapped/merged.
class WindowCaptionButtons extends StatelessWidget {
  const WindowCaptionButtons({
    super.key,
    required this.maximized,
    required this.onMinimize,
    required this.onToggleMaximize,
    required this.onClose,
  });

  final bool maximized;
  final VoidCallback onMinimize;
  final VoidCallback onToggleMaximize;
  final VoidCallback onClose;

  static const double buttonWidth = 40;
  static const double buttonHeight = 30;
  static const double gap = 3;

  Widget _button(IconData icon, String label, VoidCallback onTap,
      {bool danger = false}) {
    return InkWell(
      key: Key('windowBtn-$label'),
      borderRadius: BorderRadius.circular(8),
      hoverColor: danger
          ? const Color(0xCCE81123)
          : Colors.white.withValues(alpha: 0.14),
      onTap: onTap,
      child: Container(
        width: buttonWidth,
        height: buttonHeight,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.28),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(icon, size: 15, color: Colors.white),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _button(Icons.remove, tr('縮小視窗'), onMinimize),
        const SizedBox(width: gap),
        _button(
            maximized ? Icons.filter_none_outlined : Icons.crop_square_outlined,
            maximized ? tr('還原視窗') : tr('最大化視窗'),
            onToggleMaximize),
        const SizedBox(width: gap),
        _button(Icons.close, tr('關閉視窗'), onClose, danger: true),
      ],
    );
  }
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
      return tr('有聲音但沒有畫面');
    }
    return null;
  }
  if (!playing && durationSeconds == 0) {
    return tr('無法開始播放');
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
String? bottomInfoText(String? bitrate, int? droppedFrames,
    {bool droppedUnknown = false}) {
  final parts = [
    if (bitrate != null) bitrate,
    if (droppedFrames != null)
      trf('掉幀 {0}', [droppedFrames])
    else if (droppedUnknown)
      // Native engines (ExoPlayer / Media Foundation) do track
      // dropped frames internally, but neither video_player_android
      // nor video_player_win exposes the count, and the engine
      // object is private to the plugin. Say unknown instead of
      // showing nothing (looks like zero) or faking a number.
      tr('掉幀 未知'),
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

/// Whether the centre buffering spinner shows.
///
/// media_kit derives buffering from mpv `core-idle`, which is
/// also true whenever mpv is paused internally. Frame-step
/// pauses inside mpv (not via player.pause(), so media_kit's
/// pause guard does not apply), leaving buffering stuck true
/// while the picture sits on the stepped frame — the spinner
/// spun forever over a still frame (2026-12-23). A paused
/// player with a known duration is not buffering in any sense
/// the user cares about; only show the spinner while playing
/// (a real stall) or before the duration arrives (initial
/// load). Frame-stepping suppresses it outright (live streams
/// have no duration to tell them apart).
bool showBufferingSpinner({
  required bool buffering,
  required bool playing,
  required Duration duration,
  required bool frameStepping,
}) =>
    buffering && !frameStepping && (playing || duration == Duration.zero);

/// Steady-state dropped-frame count from mpv's cumulative
/// frame-drop-count + decoder-frame-drop-count.
///
/// mpv counts frames the VO/decoder dropped because they were too
/// late for the audio clock. Right after a seek (or open) the
/// first frames routinely miss that clock while A/V resyncs, so a
/// few counts land instantly even when steady playback drops
/// nothing — verified on a real 4K file 2026-12-23: gpu-next
/// (D3D11) showed +3..6 the moment the user fast-forwarded, then
/// stayed flat during playback; Vulkan barely moved. That is a
/// seek transient, not playback stutter, and its size differs by
/// renderer, which poisons renderer comparisons.
///
/// So increases observed within [seekGrace] of a seek/open are
/// absorbed into the baseline and not displayed; everything after
/// counts. The same rule applies to standard / gpu-next / Vulkan
/// (and Android), so the displayed number means the same thing in
/// every mode: frames dropped during steady playback.
class DroppedFrameTracker {
  static const seekGrace = Duration(milliseconds: 2500);

  int? _lastRaw;
  int _offset = 0;
  DateTime? _graceUntil;

  /// Total seek-transient drops absorbed so far (diagnostics).
  int seekAbsorbed = 0;

  void markSeek(DateTime now) {
    final until = now.add(seekGrace);
    if (_graceUntil == null || until.isAfter(_graceUntil!)) {
      _graceUntil = until;
    }
  }

  /// Feed the raw cumulative count; returns the steady-state count
  /// to display, or null while the raw count is unknown.
  int? update(int? raw, DateTime now) {
    if (raw == null) return null;
    final last = _lastRaw;
    if (last == null) {
      // First reading: if it lands inside the open/seek grace it is
      // all transient; otherwise it is the count so far.
      if (_inGrace(now)) {
        _offset = raw;
        seekAbsorbed += raw;
      }
    } else if (raw < last) {
      // Counter reset (new file): start over from the new raw
      // value, still absorbing an in-grace first reading.
      _offset = _inGrace(now) ? raw : 0;
      if (_inGrace(now)) seekAbsorbed += raw;
    } else if (_inGrace(now) && raw > last) {
      _offset += raw - last;
      seekAbsorbed += raw - last;
    }
    _lastRaw = raw;
    final shown = raw - _offset;
    return shown < 0 ? 0 : shown;
  }

  bool _inGrace(DateTime now) =>
      _graceUntil != null && !now.isAfter(_graceUntil!);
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

/// What a double tap on the video does (2026-12-23 spec):
/// Windows anywhere = play/pause; phone centre = play/pause,
/// sides = seek by the configured step. While zoomed a centre
/// double tap still resets zoom first (earlier approved rule).
enum DoubleTapAction { playPause, seekBack, seekForward, resetZoom }

DoubleTapAction doubleTapAction({
  required bool isWindows,
  required double dx,
  required double width,
  required bool zoomed,
}) {
  if (zoomed && (isWindows || (dx >= width * 0.4 && dx <= width * 0.6))) {
    return DoubleTapAction.resetZoom;
  }
  if (isWindows) return DoubleTapAction.playPause;
  if (dx < width * 0.4) return DoubleTapAction.seekBack;
  if (dx > width * 0.6) return DoubleTapAction.seekForward;
  return DoubleTapAction.playPause;
}

/// Which way auto-rotate should turn the screen for this
/// video: true = landscape, false = portrait, null = leave it
/// alone (setting off, square, or size not known yet). The
/// native side holds that orientation class until the device
/// is physically turned to match (system auto-rotate on),
/// then the sensor is back in charge.
/// Width/height are the display size, so rotation metadata is
/// already accounted for. Pure so the decision is test-locked.
/// Whether Android system bars (status + navigation) hide.
/// On Android landscape IS fullscreen: bars stay hidden for
/// the whole landscape session, even while the chrome is up.
/// Portrait is the non-fullscreen state: bars follow the
/// chrome (shown while it is up, hidden when it auto-hides /
/// is tapped away / locked / frame-stepping). There is no
/// separate landscape-but-not-fullscreen state. Pure so the
/// decision is test-locked.
bool hideSystemBarsFor({
  required bool overlayVisible,
  required bool landscape,
}) =>
    landscape || !overlayVisible;

bool? autoRotateLandscapeFor({
  required bool autoRotate,
  required int? videoWidth,
  required int? videoHeight,
}) {
  if (!autoRotate || videoWidth == null || videoHeight == null) {
    return null;
  }
  if (videoWidth > videoHeight) return true;
  if (videoHeight > videoWidth) return false;
  return null;
}
