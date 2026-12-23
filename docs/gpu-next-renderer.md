# gpu-next 渲染器（實驗開關）

2026-12-20 查證與實作紀錄。

## 查證：media_kit_hdr 是不是最新方案

- `media_kit_hdr` 0.1.0，2026-12-07 發布（pub.dev 唯一版本），
  publisher mydia.dev，MIT。`HdrVideo` 把 mpv gpu-next 畫到原生
  surface，HDR 保持原始範圍。
- 平台：macOS 12+ / iOS 15+ / Windows 10+ / Linux Wayland。
  **Android 永遠 `unsupportedPlatform`**，Android 繼續用
  `media_kit_libs_android_video`。
- Windows libs：`media_kit_hdr_libs_windows` 0.1.0（2026-12-07），
  shinchiro mpv-winbuild，**mpv v0.42.0-248-g97f1d5071**
  （client API 2.7，gpu-next + d3d11），取代 media_kit 內建的
  mpv 0.36（2023-09-24）。下載的 libmpv-2.dll 是 **GPLv3**
  （FFmpeg --enable-gpl --enable-version3），不是 LGPL。
- 需求：`media_kit ^1.2.6`、`media_kit_video ^2.0.1`（fallback）。
  libs 套件與 stock libs 二選一，兩個都裝 build 直接停。
- Vulkan：套件預設 Windows gpu-api=d3d11、Apple gpu-api=vulkan
  （MoltenVK）。`attachOptions` 可自訂，Windows 可換
  gpu-api=vulkan + gpu-context=winvk（本專案已做成選項，
  未經真機驗證，失敗自動 fallback）。
- 替代方案：pub.dev 上沒有更新的同類套件。其他路線都是自接：
  mpvRx/mpvlibAndroid（Android AAR，mpv master + libplacebo +
  Vulkan）、Nivio（自建 mpv 0.41 Android / 0.42 Windows）、
  flutter_mpv（media_kit fork，gpuApi 選項）。結論：
  media_kit_hdr 是目前 Windows 上最新、且唯一現成的 gpu-next
  surface 方案；但它才 0.1.0、發布兩週不到，屬實驗等級。

## 本專案實作（preview）

- 設定 → 解碼與畫質 → 「渲染器（實驗）」**只在 Windows 顯示**：
  標準（預設）/ gpu-next（D3D11）/ gpu-next + Vulkan。
  切換重進播放頁生效。
- 標準管線行為不變；注意 Windows libmpv 本體已由 0.36 換成
  0.42（libs 套件取代，標準路徑也吃新版 libmpv + ANGLE）。
- gpu-next 啟用流程：eligibility → attach → open →
  awaitVideoOutput；任一步失敗自動 fallback 標準並跳提示，
  同一 Player 續播。實際 current-vo/gpu-api 顯示在解碼面板
  與診斷資訊（要求 vs 實際）；播放頁不常駐顯示渲染器標籤
  （2026-12-23 使用者反映一直顯示 gpu-next 是噪音，頂欄只
  留硬解/軟解與解析度）。
- 字幕：Flutter overlay（sub-text）照常，疊在原生 surface 上。
  倍速、音軌、seek 照常（同一 Player）。
- 縮放（2026-12-23 補上）：先前 gpu-next 模式縮放停用是
  「沒實作」不是「不支援」——原生視窗在 Flutter 之後，
  display-layer transform 移不動它，但 mpv 本身有
  video-zoom（log2 倍率）/ video-pan-x/y（以縮放後 fitted
  尺寸為單位的位移比例）核心 VO 屬性，gpu-next 照常生效。
  現在雙指捏合、Ctrl+滾輪、拖移平移、雙擊中央重置都走
  這組屬性（換算在 lib/video_zoom.dart mpvZoomPan，含推導），
  手感與標準模式一致（線性連續）。換檔/切 fit/視窗縮放會
  重新套用或重置，避免屬性殘留到下一支。真機待驗：Vulkan
  與 D3D11 兩檔縮放平移是否即時跟手。截圖（screenshot）
  未驗證。
- 掉幀：下方「掉幀 N」三管線都是 mpv frame-drop-count +
  decoder-frame-drop-count 真實統計，同一算法，可直接對比。
  快轉/開播後 2.5 秒內的增加不計（seek 重同步瞬態，見下）。

## Android：為什麼不做假開關

- 內建 libmpv（media_kit_libs_android_video 1.3.8 →
  libmpv-android-video-build v1.1.7）實測 shipped libmpv.so
  編譯參數：`-Dlibplacebo=disabled -Dvulkan=disabled`。
  vo=gpu-next 只會靜默 fallback 到 gpu，做開關就是假實作。
- 真做需要：(1) 換含 libplacebo+Vulkan 的 Android libmpv
  （mpvlibAndroid AAR 或自建 libmpv-android），(2) Kotlin
  native surface plugin（SurfaceView + Hybrid Composition，
  wid/gpu-context=androidvk），(3) 與 media_kit 的 Player
  生命週期、字幕、PiP、背景播放重新整合。android/ 由 CI
  生成，plugin 需以 local package 進 repo。估計數天且必須
  真機迭代，本機無法驗證，故先給方案不硬做。

## Android gpu-next+Vulkan 掉幀已知問題（納入評估）

使用者實測 mpvEx 開 gpu-next+Vulkan 反而掉幀。已知因素：

- **Vulkan 驅動差異**：mpvRx 甚至出 No-Vulkan build；文件建議
  gpu-next/Vulkan 無可見好處時用經典 gpu 路徑，並逐項對比
  Vulkan vs OpenGL。
- **MediaCodec interop**：zero-copy mediacodec 走 AImageReader/
  EGLImage interop；Vulkan 路徑 frame import（direct sampling /
  compute / fragment）各裝置表現不同，copy 路徑更耗電且可能
  掉幀。gpu-next+Vulkan 與 mediacodec_embed 互斥。
- **Frame pacing**：mpv-android 有 pan 場景 jitter issue
  （#1177，各前端含 mpvEx 皆然）；video-sync 與螢幕更新率
  不匹配、display-resample 成本都會放大。
- **Shader 成本**：libplacebo 色彩管理、tone mapping、deband、
  高品質縮放全走 GPU，熱降頻後掉幀；桌面級 shader 在行動
  Vulkan 驅動上相容性差。

因此 Android 若自接：預設不開、標準/gpu-next(OpenGL)/
gpu-next+Vulkan 三檔分開、掉幀與 fps 真實顯示對比、
hwdec interop 模式可選、失敗自動 fallback 並明示。
先在 S23 Ultra 上用同一支片測三檔掉幀再決定預設。

## Windows 真機結果（2026-12-23，4K 影片）

- **gpu-next（D3D11）**：播放中不掉幀；快轉瞬間顯示掉 3–6 幀。
- **gpu-next + Vulkan**：幾乎正常（快轉也幾乎不跳數字）。
- **系統引擎（Media Foundation）**：原本沒顯示掉幀，使用者
  無從對比。

### 快轉瞬間掉幀是計數語意，不是播放卡頓

mpv 的 frame-drop-count（VO）與 decoder-frame-drop-count 統計
「太晚、趕不上音訊時鐘而被丟棄」的幀。seek 後第一批幀在
A/V 重同步期間例行趕不上時鐘，瞬間累積幾幀；之後播放不
再增加就代表穩態不掉。D3D11 路徑重同步較慢所以跳 3–6，
Vulkan 幾乎不跳，標準路徑同理程度不同——直接比累積值會
把 seek 瞬態誤讀成渲染器卡頓。

修法（`DroppedFrameTracker`，player_page.dart）：seek/開播後 2.5 秒內觀察到的增加吸收進基準、不顯示；之後
的增加照常計。三種渲染器與 Android 同一規則，顯示值 =
穩態播放掉幀。

### 系統引擎掉幀：拿不到，誠實顯示未知

- Media Foundation 本身有統計（IMFMediaEngineEx::GetStatistics
  的 MF_MEDIA_ENGINE_STATISTIC_FRAMES_DROPPED），ExoPlayer 有
  AnalyticsListener.onDroppedVideoFrames；但 video_player_win
  3.3.2 與 video_player_android 2.13.0 都沒有暴露，引擎物件
  是插件私有，外面拿不到。要真數字得 fork 插件或自接原生
  播放器，成本不成比例。
- 因此系統引擎顯示「掉幀 未知」，不假裝 0、不留空白讓人
  以為沒掉。libmpv 三檔仍是真實數字。
