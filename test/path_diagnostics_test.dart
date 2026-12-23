import 'package:flutter_test/flutter_test.dart';
import 'package:wei_modern_player/path_diagnostics.dart';

void main() {
  test('engine diag shows actual engine, failure is honest', () {
    expect(
        engineDiagText(
            engineLabel: 'ExoPlayer（系統）',
            ok: true,
            width: 1920,
            height: 1080,
            durationSeconds: 60),
        contains('已啟用'));
    expect(engineDiagText(engineLabel: 'libmpv', ok: false, error: 'x'),
        contains('開啟失敗'));
  });

  test('zoom diag carries write values and readback', () {
    final t = zoomDiagText(
        scale: 2, zoom: 1, panX: 0.1, panY: -0.1, readbackZoom: '1.000000');
    expect(t, contains('video-zoom=1.000'));
    expect(t, contains('讀回'));
    expect(zoomDiagText(scale: 2, zoom: 1, panX: 0, panY: 0, ok: false),
        contains('寫入失敗'));
  });

  test('gpu diag lists adapters without faking selection', () {
    expect(gpuDiagText(['RTX (8192 MB)', 'Iris (128 MB)']),
        contains('實際渲染 adapter 系統未暴露'));
    expect(gpuDiagText(const []), contains('查不到'));
  });

  test('background diag reflects service and permission', () {
    final t = backgroundDiagText({
      'sessionActive': true,
      'foregroundService': false,
      'notificationPermission': true,
      'error': 'foreground service: denied',
    });
    expect(t, contains('MediaSession 啟用'));
    expect(t, contains('前景服務未運行'));
    expect(t, contains('denied'));
    expect(backgroundDiagText(null), contains('未知'));
  });

  test('perf diag is automatic numbers only', () {
    expect(perfDiagText(startupMs: 800, scanMs: 120, folders: 3, files: 40),
        '效能 · 啟動 800ms · 掃描 120ms · 3 資料夾 · 40 檔案');
    expect(perfDiagText(), contains('尚無量測'));
  });

  test('assembled block defaults before any playback', () {
    final t = pathDiagnosticsText((_) => '');
    expect(t, contains('引擎 尚未播放'));
    expect(t, contains('背景通知 尚未播放'));
  });
}
