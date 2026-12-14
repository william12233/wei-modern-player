# wei-modern-player
縮寫WMP

Windows / Android 共用 UI 的現代播放器：libmpv 核心、雙平台硬解直達原生表面、
可調解碼與畫質。

## UI 原型

`ui-prototype/index.html` — 完整互動 UI（媒體庫、播放器、播放清單、設置），
單檔免建置，瀏覽器直接開啟即可預覽。設計規格見 `docs/ui-design.md`。

- 形狀：柔和圓角矩形（非膠囊），小巧精緻的控制項
- 主題：石墨柔和（預設）、影院黑金（備選）
- 播放控制全部收在影片的自動隱藏覆蓋控制欄內

## 應用實作（Flutter）

`lib/` — 共用 UI（媒體庫資料夾/海報、紀錄、設置多分類、平台專屬項目）、
libmpv 播放器（覆蓋控制欄、倍速指針、解碼/畫質可調）、應用內更新。

打包與更新見 `docs/release-and-update.md`：

- Android 只出 arm64-v8a；Windows 出安裝版 exe 與可攜式 zip
- 正式版與預覽版同一把正式簽章，可互相覆蓋更新（預覽版不使用 debug 簽章）
- 更新通道可選：只檢查正式版，或正式＋預覽
