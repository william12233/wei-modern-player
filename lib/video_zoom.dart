import 'dart:math' as math;
import 'dart:ui' show Offset, Size;

/// Pinch / wheel zoom for the video surface.
///
/// The zoom transform sits OUTSIDE the portrait-crop display
/// transform (crop first, then zoom), and outside the overlay, so
/// controls and subtitles never scale. Scale 1 = fit screen.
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
