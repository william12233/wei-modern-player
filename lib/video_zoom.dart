import 'dart:math' as math;
import 'dart:ui' show Offset, Size;

/// Pinch / wheel zoom for the video surface.
///
/// The zoom transform sits OUTSIDE the portrait-crop display
/// transform (crop first, then zoom), and outside the overlay, so
/// controls and subtitles never scale. Scale 1 = fit screen.
const double zoomMin = 1.0;
const double zoomMax = 4.0;

/// Below this the zoom snaps back to exactly 1 (fit) and single
/// finger gestures own the surface again.
const double zoomSnap = 1.05;

double clampZoom(double scale) => scale.clamp(zoomMin, zoomMax);

bool isZoomed(double scale) => scale > 1.01;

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

/// Scale that turns contain-fit into cover-fill for [videoAspect]
/// inside [viewport]: the double-tap-centre target. 1 when the
/// aspects already match; capped at [zoomMax].
double fillZoomScale({required double videoAspect, required Size viewport}) {
  if (videoAspect <= 0 || viewport.isEmpty) return 1;
  final screenAspect = viewport.width / viewport.height;
  final ratio = videoAspect / screenAspect;
  return clampZoom(math.max(ratio, 1 / ratio));
}

/// One pinch update: scale from finger distance, focal point stays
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

String zoomHintLabel(double scale) => '${scale.toStringAsFixed(1)}×';
