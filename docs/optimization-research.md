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

## UI 設計知識（長途優化依據）
- 系統 skill 目錄無 UI/Flutter skill；外部已安裝 anthropics/skills 的
  frontend-design（Apache-2.0）至 ~/workspace/custom-skills/frontend-design/，
  要點：先定美學方向與設計計畫（4–6 色、字體、版面概念），避免模板化
  AI 預設外觀；每個選擇要有理由、貼合產品本身。
- Material 3：顏色用角色不用色碼（primary/onPrimary/container/surface/
  surfaceContainer*/outline 成對保證對比）；形狀圓角階梯 4/8/12/16/20/28；
  字階 Display/Headline/Title/Body/Label × S/M/L；動效 spring 物理，
  空間動效可 overshoot、顏色/透明度不可。WMP 已定案覆蓋 M3 預設：
  圓角矩形不用膠囊、石墨/黑金雙主題、小巧控件、無 tooltip、圖示不加字。
- Flutter 效能：Impeller 預設（Android Vulkan）；const、狀態下放、
  ListenableBuilder 範圍縮小、RepaintBoundary 隔離播放器覆蓋層、
  列表 lazy build、圖片 cacheWidth 限制解碼尺寸、避免 Opacity 包大子樹
  與 saveLayer；profile build + DevTools 量測，不用 debug 判斷。
- 播放器 UI 慣例：控制欄自動隱藏、單擊只升降欄位、雙擊兩側快進退、
  手勢（亮度/音量/進度）手機專屬、快捷鍵/滑鼠側鍵/右鍵桌面專屬、
  彈出選單不超出播放器邊界、真實解析度/HDR/解碼方式顯示不造假。

## 長途優化清單（待 Chou 指示執行）
1. Windows 獨顯匯出符號 + GraphicsPreference（CI patch windows runner）。
2. Windows shader 成本：sigmoid-upscaling=no、平衡 deband 關（已做未打包）、
   顯示 hwdec-current 驗證（已做未打包）。
3. Android hwdec=mediacodec 優先、mediacodec-copy 備援、AV1 退軟解。
4. UI 寬度分級 compact/medium/expanded 全面套用，內容限寬、rail 標籤。
5. Flutter rebuild 範圍縮小、縮圖 cacheWidth、RepaintBoundary。
6. 圖標透明四角（已做未打包）。
