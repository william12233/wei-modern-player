# WMP 優化研究筆記（2026-12-15）

## Windows 影片管線真相（media_kit）
- media_kit Windows 不是 mpv 的 vo=gpu-next + gpu-api=d3d11，而是
  libmpv OpenGL render API + ANGLE（OpenGL ES → D3D11 紋理）交 Flutter 合成。
- media_kit_video windows/video_output.cc 內部強制 dxva2-copy 硬解請求；
  直接 D3D11VA/DXVA2 渲染尚未實作（media-kit issue #296）。
- 因此工作管理員「內顯 3D」高用量是管線本質：解碼 copy-back + ANGLE 呈現
  + mpv GPU shader（縮放/deband）全走 3D 引擎，Video Decode 引擎用量低。
  不能用「改 hwdec=d3d11va」就變零拷貝；要降 3D 用量只能降 shader 成本：
  sigmoid-upscaling=no、deband 關（平衡預設）、cscale=bilinear、
  scale=spline36 或 bilinear、antiring 只在高畫質/極致、hdr-compute-peak 關。
- 獨立 mpv 最佳設定（vo=gpu-next, gpu-api=d3d11, hwdec=d3d11va/nvdec,
  d3d11va-zero-copy=yes, d3d11-adapter=<獨顯名稱>）在 media_kit render API
  下不可用；長期選項是評估原生 mpv 視窗嵌入，代價是 UI 一致性與維護成本。

## Windows 獨顯選擇
- exe 匯出符號讓驅動選獨顯（windows/runner/main.cpp，CI patch 注入）：
  extern "C" { __declspec(dllexport) DWORD NvOptimusEnablement = 1;
               __declspec(dllexport) DWORD AmdPowerXpressRequestHighPerformance = 1; }
- 現代 Windows 以 OS 圖形偏好為準：manifest GraphicsPreference 或
  SetProcessDefaultGpuPreference(HighPerformance)；使用者在
  設定→顯示→圖形 的逐應用設定可覆蓋一切。
- 雙顯卡注意 copy-back：獨顯渲染、內顯輸出時幀仍要拷回，無法軟體消除。

## Android 影片管線
- hwdec=mediacodec（AImageReader/EGLImage 零拷貝）優於 mediacodec-copy；
  copy 路徑在部分裝置（尤其 AV1）有記憶體洩漏與綠線問題。
  建議 hwdec=mediacodec,mediacodec-copy 依序嘗試，AV1 copy 失敗退軟解 dav1d。
- 品質基線：scale=spline36, cscale=spline36, dscale=mitchell,
  tone-mapping=bt.2390；低階裝置 profile=fast。
- video-sync=audio 最安全；display-resample+interpolation 只在極致。

## 雙平台 UI 一致
- 以視窗寬度分級，不以平台分：compact <600（底部導覽、單欄）、
  medium 600–839（側欄 rail）、expanded >=840（rail+雙欄、內容限寬）。
- 同一套元件與主題；平台差異只在外層：桌面 hover/右鍵/快捷鍵/滑鼠側鍵，
  手機手勢/系統返回。桌面視窗可任意縮放，斷點必須連續可用。

## Skill 查詢結果
- 系統 skill 目錄無 Flutter 影片/ mpv / GPU 渲染相關 skill。
- 已建立自訂 skill：~/workspace/custom-skills/wmp-video-optimization/
