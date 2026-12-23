/// Shared layout constants (concentric corners, row heights).
/// Leaf module: imports nothing from the app.
library;

/// Settings option rows: concentric corners. The card (outer)
/// radius minus the uniform inset around the inner control
/// (option chip / switch / segmented) equals the inner radius:
/// 14 - 6 = 8. Top, bottom and right gaps around the control are
/// all [settingsRowInset]; every settings row type uses these.
const double settingsCardRadius = 14;
const double settingsRowInset = 6;
const double settingsInnerRadius = settingsCardRadius - settingsRowInset;

/// About-page action rows （還原預設設定 / 診斷資訊 / 檢查更新）
/// share one header height; ListTile and ExpansionTile defaults
/// differed and the three cards looked uneven (2026-12-23).
const double aboutRowHeight = 42; // + 6+6 tile padding = 54 total
