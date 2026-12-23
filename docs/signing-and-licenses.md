# 簽章與授權

## Android 簽章

正式版與預覽版共用同一把正式 keystore（CI secrets：
`ANDROID_KEYSTORE_BASE64` 等），所以能互相覆蓋更新。
keystore 遺失就永遠不能覆蓋更新，必須有離線備份；
備份交付狀態見 `docs/maturity-checklist.md`。

## Windows 程式碼簽章（尚未啟用）

CI 已就緒：只要 repo secrets 有 `WINDOWS_CERT_BASE64`（pfx 的
base64）與 `WINDOWS_CERT_PASSWORD`，打包時會自動以 SHA-256 +
時間戳簽署 app exe（`wei_modern_player.exe`，安裝版與可攜式
都含）與 setup exe。

缺的是憑證本身——程式碼簽署憑證要付費向 CA 購買（OV/EV），
或用 Microsoft Azure Trusted Signing（訂閱制）。沒有憑證
不能假裝簽章；目前的狀態是：

- SmartScreen 會顯示「不明發行者」，使用者要按「其他資訊 →
  仍要執行」
- 完整性靠每個 release 的 `SHA256SUMS.txt` 核對，應用內更新
  會自動驗證 SHA-256，不符拒絕安裝

買到憑證後把 pfx 轉 base64 放進 secrets 即可，不用改程式。

## 授權

WMP 本身以 GNU General Public License v3.0 授權，全文見 repo
根目錄 `LICENSE`。原因是出貨的 Windows libmpv 是 GPLv3 建置，
組合著作依 GPLv3 散布；WMP 原始碼公開於
https://github.com/william12233/wei-modern-player ，
每個 release 對應的原始碼可由 tag 查得。

第三方元件：

| 元件 | 授權 | 原始碼 |
| --- | --- | --- |
| libmpv / mpv | GPLv3（Windows）/ LGPLv2.1+（Android 建置） | https://github.com/mpv-player/mpv |
| FFmpeg（libmpv 內含） | LGPLv2.1+ / GPLv3（依建置選項） | https://ffmpeg.org |
| media_kit / media_kit_video / media_kit_hdr | MIT | https://github.com/media-kit/media-kit |
| Flutter | BSD-3-Clause | https://github.com/flutter/flutter |
| ExoPlayer / AndroidX Media3 | Apache-2.0 | https://github.com/androidx/media |
| 其餘 Dart/Flutter 套件 | MIT / BSD | pub.dev 各套件頁面 |

同一份清單也在應用內「設定 → 關於 → 授權與第三方元件」。
