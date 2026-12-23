import 'dart:math' as math;
import 'dart:ui' show Offset, Size;

/// Pinch / wheel zoom for the video surface.
///
/// The zoom transform wraps the video surface only, outside the
/// overlay, so controls and subtitles never scale. Scale 1 = fit
/// screen.
const double zoomMin = 1.0;
const double zoomMax = 4.0;

/// Zoom is linear/continuous: scale follows the pinch distance
/// ratio (or accumulated wheel delta) exactly, with no steps,
/// detents or snap-back. The only bounds are [zoomMin]/[zoomMax];
/// double-tap centre resets to 1 when zoomed and does nothing
/// otherwise.

double clampZoom(double scale) => scale.clamp(zoomMin, zoomMax);

bool isZoomed(double scale) => scale > zoomMin;

/// Offset after changing scale so the content point under [focal]
/// stays under [focal] (pinch midpoint / mouse cursor / centre).
Offset zoomOffsetAround({
  required Offset offset,
  required double oldScale,
  required double newScale,
  required Offset focal,
}) {
  if (oldScale <= 0) return offset;
  final ratio = newScale / oldScale;
  return focal - (focal - offset) * ratio;
}

/// Keep the scaled surface covering the viewport: offset ranges
/// [viewport * (1 - scale), 0] per axis, so panning never reveals
/// past the surface edge. At scale 1 the offset is pinned to zero.
Offset clampZoomOffset({
  required Offset offset,
  required double scale,
  required Size viewport,
}) {
  if (scale <= 1 || viewport.isEmpty) return Offset.zero;
  return Offset(
    offset.dx.clamp(viewport.width * (1 - scale), 0.0),
    offset.dy.clamp(viewport.height * (1 - scale), 0.0),
  );
}

/// One pinch update: scale is exactly startScale x distance /
/// startDistance (continuous, no steps), focal point stays
/// pinned, pan clamped to the surface edge.
({double scale, Offset offset}) pinchZoom({
  required double startScale,
  required Offset startOffset,
  required Offset startFocal,
  required double startDistance,
  required Offset focal,
  required double distance,
  required Size viewport,
}) {
  if (startDistance <= 0) return (scale: startScale, offset: startOffset);
  final scale = clampZoom(startScale * distance / startDistance);
  // Content point under the start focal lands under the current
  // focal, so pinch also pans with the fingers.
  final ratio = scale / startScale;
  var offset = focal - (startFocal - startOffset) * ratio;
  offset = clampZoomOffset(offset: offset, scale: scale, viewport: viewport);
  return (scale: scale, offset: offset);
}

/// Ctrl+wheel: scale changes continuously with the scroll delta
/// magnitude (trackpad micro-deltas zoom a little, a wheel notch
/// a bit more); successive deltas accumulate multiplicatively.
double wheelZoomScale({required double scale, required double scrollDeltaY}) =>
    clampZoom(scale * math.exp(-scrollDeltaY * 0.001));

String zoomHintLabel(double scale) => '${scale.toStringAsFixed(2)}×';

/// Size of the video rect inside [viewport] at scale 1 for a
/// [video] of the given display size: contain fits inside, cover
/// fills and overflows one axis. Unknown video size falls back to
/// the viewport (pan is then approximate until params arrive).
Size fittedVideoSize({
  required Size viewport,
  required Size video,
  required bool cover,
}) {
  if (viewport.isEmpty || video.isEmpty) return viewport;
  final scaleX = viewport.width / video.width;
  final scaleY = viewport.height / video.height;
  final k = cover ? math.max(scaleX, scaleY) : math.min(scaleX, scaleY);
  return Size(video.width * k, video.height * k);
}

/// Convert the Flutter zoom model (scale + offset of the scaled
/// viewport-sized surface) to mpv's `video-zoom` / `video-pan-x`
/// / `video-pan-y` properties, for the Windows gpu-next native
/// surface that a Flutter Transform cannot move. This is not a
/// missing mpv capability: zoom/pan are core VO properties and
/// gpu-next honours them like the standard renderer; only the
/// display-layer transform path cannot reach the native window.
///
/// mpv semantics (aspect.c, and the formulas mpv-image-viewer's
/// positioning script is built on):
/// - `video-zoom` is logarithmic: 0 = 1x, 1 = 2x, -1 = 0.5x,
///   so zoom = log2(scale).
/// - `video-pan-x/y` shift the video by that fraction of the
///   *scaled* fitted video size; 0 is centred, positive moves
///   the video right/down. Dragging by d pixels therefore adds
///   d / scaledVideoSize to the pan.
///
/// Derivation: Flutter puts the video top-left at
/// offset + scale * (viewport - fitted) / 2. mpv puts it at
/// (viewport - scale * fitted) / 2 + pan * scale * fitted.
/// Equating the two gives the pan below; centred zoom yields
/// pan 0, and it reproduces the known crop-script identity
/// pan = 0.5 - cropCentre for a crop zoom.
({double zoom, double panX, double panY}) mpvZoomPan({
  required double scale,
  required Offset offset,
  required Size viewport,
  required Size fitted,
}) {
  final s = clampZoom(scale);
  final f = fitted.isEmpty ? viewport : fitted;
  double pan(double o, double view, double fit) {
    if (fit <= 0) return 0;
    // mpv clamps pan to [-3, 3]; clamp here too so the value we
    // send is the value that takes effect.
    return ((o + view * (s - 1) / 2) / (s * fit)).clamp(-3.0, 3.0);
  }

  return (
    zoom: math.log(s) / math.ln2,
    panX: pan(offset.dx, viewport.width, f.width),
    panY: pan(offset.dy, viewport.height, f.height),
  );
}
