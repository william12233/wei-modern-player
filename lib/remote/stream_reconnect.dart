/// Automatic reconnect policy for remote (WebDAV) streaming.
///
/// PikPak hands playback a signed CDN URL with a limited lifetime;
/// when it expires mid-playback the engine errors, stalls in
/// buffering, or reports completion far from the end. The fix is
/// to re-resolve the redirect from the original WebDAV URL (fresh
/// signature) and resume at the same position — exactly once per
/// failure episode. If the reconnected stream then plays on, a
/// later expiry may reconnect again; if it fails immediately, the
/// error is shown instead of looping. Pure logic, unit-tested;
/// the player page wires it to engine events.
library;

import '../playback_error.dart';

/// True when [source] is a remote stream we can re-resolve:
/// an http(s) URL opened with auth headers (WebDAV). A bare
/// http URL without headers has no origin to re-resolve from,
/// and local files never reconnect.
bool isRemoteStream(String source, Map<String, String> httpHeaders) =>
    httpHeaders.isNotEmpty &&
    (source.startsWith('http://') || source.startsWith('https://'));

/// Whether an engine error on a remote stream is worth one
/// reconnect. Expired signatures surface as 403/404/network or a
/// generic open failure; a format/codec rejection would fail
/// identically on a fresh URL, so it is reported immediately.
/// Checked directly on the error text: classifyPlaybackError
/// calls every http-source failure "network", which would hide
/// the format case this needs to exclude.
bool reconnectWorthTrying(Object error, {required String source}) {
  final text = '$error'.toLowerCase();
  const formatNeedles = [
    'unsupported codec',
    'invalid data',
    'moov atom not found',
    'unrecognized',
    'demuxer',
    'no video',
    'no audio',
    'codec',
    'format',
  ];
  if (formatNeedles.any(text.contains)) return false;
  return classifyPlaybackError(error, source: source) !=
      PlaybackErrorKind.format;
}

/// The engine reported completion but the position is far from
/// the end: the stream was cut (expired signature / dropped
/// connection), not finished. A 30s margin keeps genuine endings
/// (and seek-to-end) on the normal completion path.
bool isPrematureCompletion({
  required Duration position,
  required Duration duration,
}) =>
    duration > Duration.zero &&
    duration - position > const Duration(seconds: 30);

/// Playback intent is on, the engine is buffering, and the
/// position has not advanced for [threshold]: a hung/expired
/// connection rather than a brief rebuffer. Paused playback and
/// the last seconds of a file never count as stalled.
bool isStreamStalled({
  required bool playing,
  required bool buffering,
  required Duration position,
  required Duration duration,
  required Duration sinceAdvance,
  Duration threshold = const Duration(seconds: 30),
}) =>
    playing &&
    buffering &&
    duration > Duration.zero &&
    duration - position > const Duration(seconds: 5) &&
    sinceAdvance >= threshold;

/// One reconnect per failure episode. [tryBegin] consumes the
/// attempt; it is only restored after playback advances
/// [progressReset] past the reconnect point (proof the fresh
/// URL works), or on [reset] (new item / manual retry).
class RemoteReconnectGuard {
  RemoteReconnectGuard({
    this.maxAttempts = 1,
    this.progressReset = const Duration(seconds: 15),
  });

  final int maxAttempts;
  final Duration progressReset;

  int _attempts = 0;
  Duration? _attemptPosition;
  bool _inFlight = false;

  /// A reconnect open is currently running; engine errors in
  /// this window belong to the old stream and are suppressed —
  /// the reconnect's own outcome decides what the user sees.
  bool get inFlight => _inFlight;

  bool get exhausted => _attempts >= maxAttempts;

  /// Consume one attempt at [position]. False when an attempt
  /// is already running or the episode's budget is spent.
  bool tryBegin(Duration position) {
    if (_inFlight || exhausted) return false;
    _attempts++;
    _inFlight = true;
    _attemptPosition = position;
    return true;
  }

  void endAttempt() => _inFlight = false;

  /// Playback position update. Advancing [progressReset] past
  /// the reconnect point proves the new stream is healthy, so
  /// a later expiry gets its own single reconnect.
  void noteProgress(Duration position) {
    final at = _attemptPosition;
    if (at != null && position >= at + progressReset) {
      _attempts = 0;
      _attemptPosition = null;
    }
  }

  void reset() {
    _attempts = 0;
    _attemptPosition = null;
    _inFlight = false;
  }
}
