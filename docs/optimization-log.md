# WMP 長途優化紀錄（2026-12-15 01:25 起，約 4 小時）

迴圈：實作 → flutter analyze → 自我檢查/查詢 → 修 → commit/push。

## 01:25 獨顯 + shader 成本 + Android 零拷貝
- 做了：CI patch 在 windows/runner/main.cpp 注入 NvOptimusEnablement +
  AmdPowerXpressRequestHighPerformance 匯出符號，讓混合顯卡系統選獨顯；
  sigmoid-upscaling 只在極致開啟；framedrop=vo、demuxer 快取上限；
  Android hwdec 改 mediacodec,mediacodec-copy（零拷貝優先）。
- 發現：硬解標籤在 mpv 回報前就先顯示「硬解 · D3D11VA/MediaCodec」，
  屬未驗證宣稱；改為 hwdec-current 有值且非 no 才顯示真實解碼器。
- 發現：GraphicsPreference manifest 格式查不到權威 schema，寫錯可能
  讓建置失敗；先只用驅動匯出符號（已驗證的機制），manifest 待查證。
- 驗證：本機 flutter create 產生 windows/android scaffold 後跑 patch，
  匯出符號與 compileSdk/abiFilters/applicationId 皆正確注入；
  flutter analyze No issues。
