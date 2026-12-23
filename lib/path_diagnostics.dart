/// Visible status for the paths that can only be verified on a
/// real device (native engines, gpu-next zoom, discrete GPU,
/// background notification). Each path records what actually
/// happened into a silent settings key; About > 診斷資訊 shows
/// them, so a device check is "read this line" instead of guess.
/// No file names or paths ever go into these strings.
library;

import 'l10n.dart';

/// Process start -> first frame stopwatch (startup perf diag).
final startupWatch = Stopwatch()..start();

const diagEngineKey = 'engineDiag';
const diagZoomKey = 'zoomDiag';
const diagGpuKey = 'gpuDiag';
const diagBackgroundKey = 'backgroundDiag';
const diagPerfKey = 'perfDiag';
const diagRendererKey = 'rendererDiag';

String engineDiagText({
  required String engineLabel,
  required bool ok,
  int? width,
  int? height,
  int? durationSeconds,
  String? error,
}) {
  if (!ok) return trf('引擎 {0} · 開啟失敗：{1}', [engineLabel, error ?? tr('未知錯誤')]);
  final size = (width != null && height != null && width > 0)
      ? '$width×$height'
      : tr('尺寸未知');
  final dur = (durationSeconds != null && durationSeconds > 0)
      ? ' · ${durationSeconds}s'
      : '';
  return trf('引擎 {0} · 已啟用 · {1}{2}', [engineLabel, size, dur]);
}

String zoomDiagText({
  required double scale,
  required double zoom,
  required double panX,
  required double panY,
  String? readbackZoom,
  bool ok = true,
}) {
  String f(double v) => v.toStringAsFixed(3);
  if (!ok) return trf('gpu-next 縮放 · 寫入失敗（scale {0}）', [f(scale)]);
  final rb = readbackZoom == null || readbackZoom.isEmpty
      ? tr('讀回未知')
      : trf('讀回 video-zoom={0}', [readbackZoom]);
  return trf('gpu-next 縮放 · scale {0} · ', [f(scale)]) +
      'video-zoom=${f(zoom)} pan=(${f(panX)},${f(panY)}) · $rb';
}

/// [adapters] are DXGI adapter descriptions from the Windows
/// runner, in enumeration order (first = default). The discrete
/// GPU exports only *request* the high-performance adapter; which
/// one mpv actually rendered on is not exposed, so this lists
/// what exists and says so instead of faking a selection.
String gpuDiagText(List<String> adapters) {
  if (adapters.isEmpty) return tr('顯示卡 · 查不到 adapter（DXGI 列舉失敗）');
  return trf('顯示卡 · {0}', [adapters.join(' / ')]) +
      tr('（已匯出獨顯偏好符號，實際渲染 adapter 系統未暴露）');
}

String backgroundDiagText(Map<dynamic, dynamic>? status) {
  if (status == null) return tr('背景通知 · 通道無回應（服務狀態未知）');
  final session = status['sessionActive'] == true
      ? tr('MediaSession 啟用')
      : tr('MediaSession 未啟用');
  final fg =
      status['foregroundService'] == true ? tr('前景服務運行中') : tr('前景服務未運行');
  final perm =
      status['notificationPermission'] == true ? tr('通知權限已允許') : tr('通知權限未允許');
  final err = status['error'];
  final errText =
      err is String && err.isNotEmpty ? trf(' · 錯誤：{0}', [err]) : '';
  return trf('背景通知 · {0} · {1} · {2}{3}', [session, fg, perm, errText]);
}

/// Automatic perf numbers (no manual benchmarking): cold-start
/// to first frame and the last library scan, measured in-app.
String perfDiagText({
  int? startupMs,
  int? scanMs,
  int? folders,
  int? files,
}) {
  final parts = <String>[
    if (startupMs != null) trf('啟動 {0}ms', [startupMs]),
    if (scanMs != null)
      trf('掃描 {0}ms{1}', [
            scanMs,
            folders != null ? trf(' · {0} 資料夾', [folders]) : ''
          ]) +
          '${files != null ? trf(' · {0} 檔案', [files]) : ''}',
  ];
  return parts.isEmpty ? tr('效能 · 尚無量測') : trf('效能 · {0}', [parts.join(' · ')]);
}

/// Assemble the diagnostics block from silent settings values.
String pathDiagnosticsText(String? Function(String key) read) {
  String line(String key, String fallback) {
    final v = read(key);
    return (v == null || v.isEmpty) ? fallback : v;
  }

  return [
    line(diagEngineKey, tr('引擎 尚未播放')),
    line(diagRendererKey, tr('渲染器 尚未播放')),
    line(diagZoomKey, tr('gpu-next 縮放 尚未使用')),
    line(diagGpuKey, tr('顯示卡 尚未查詢')),
    line(diagBackgroundKey, tr('背景通知 尚未播放')),
    line(diagPerfKey, tr('效能 尚無量測')),
  ].join('\n');
}
