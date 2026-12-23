/// Video brightness gesture state (Android).
///
/// A null override means "system brightness": the application
/// brightness override is reset and the system value applies.
/// Sliding the brightness gesture all the way down returns to
/// system brightness instead of locking at a minimum override
/// (user decision 2026-12-24); the bottom of the drag range is
/// therefore the system, not 5%.
library;

/// Dragging at or below this value hands brightness back to the
/// system. Overrides therefore live in (threshold, 1.0].
const double brightnessSystemThreshold = 0.05;

/// Next brightness state for one vertical-drag increment [delta]
/// (positive = brighter). [currentOverride] is null while on
/// system brightness; [systemBrightness] is the last known system
/// value (null if unreadable, falls back to 0.5 as drag base).
///
/// [latchedToSystem] is true after this drag already hit the
/// bottom: continuing to drag down stays on system brightness
/// instead of immediately re-overriding just below the system
/// value; dragging back up releases the latch.
({double? override, bool latchedToSystem}) nextBrightnessOverride({
  required double? currentOverride,
  required double? systemBrightness,
  required double delta,
  bool latchedToSystem = false,
}) {
  if (latchedToSystem && delta <= 0) {
    return (override: null, latchedToSystem: true);
  }
  var base = currentOverride ?? systemBrightness ?? 0.5;
  // Dragging up from a very dark system value: each increment is
  // computed from the system base, so without this the raw value
  // could stay under the threshold forever and never brighten.
  if (currentOverride == null &&
      delta > 0 &&
      base < brightnessSystemThreshold) {
    base = brightnessSystemThreshold;
  }
  final raw = base + delta;
  if (raw <= brightnessSystemThreshold) {
    return (override: null, latchedToSystem: true);
  }
  return (
    override: raw.clamp(brightnessSystemThreshold, 1.0),
    latchedToSystem: false
  );
}

/// Brightness override to apply when entering the player: the
/// saved value only when remembering is on and it is a valid
/// override; otherwise null = system brightness.
double? initialBrightnessOverride({
  required bool remember,
  required double? saved,
}) {
  if (!remember || saved == null) return null;
  if (saved <= brightnessSystemThreshold || saved > 1.0) return null;
  return saved;
}
