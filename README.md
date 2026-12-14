# wei-modern-player
縮寫 WMP

Windows / Android 共用 UI 的現代播放器：libmpv 核心、可調解碼與畫質。

## 應用實作（Flutter）

`lib/` — 共用 UI（媒體庫資料夾/海報、紀錄、設定多分類、平台專屬項目）、
libmpv 播放器（自動隱藏覆蓋控制欄、倍速指針、解碼/畫質可調）、應用內更新。

功能：資料夾自動掃描與真縮圖、搜尋/排序、繼續觀看、播放佇列、
字幕/音軌切換與外部字幕、字幕/音訊延遲、章節跳轉、A-B 循環、截圖、
睡眠定時、畫面比例、網路影片、真實解析度/HDR/解碼/fps/碼率/掉幀顯示。
Windows：真全螢幕、永遠置頂、拖放開檔、快捷鍵、右鍵選單、獨顯優先。
Android：手勢（進度/亮度/音量/長按倍速）、PiP、鎖定控制、MediaCodec 硬解。

設計規格見 `docs/ui-design.md`，優化研究與紀錄見
`docs/optimization-research.md`、`docs/optimization-log.md`。

打包與更新見 `docs/release-and-update.md`：

- Android 只出 arm64-v8a；Windows 出安裝版 exe 與可攜式 zip
- 正式版與預覽版同一把正式簽章，可互相覆蓋更新（預覽版不使用 debug 簽章）
- 更新通道可選：只檢查正式版，或正式＋預覽
