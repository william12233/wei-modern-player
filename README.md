# WMP — Wei Modern Player

Windows / Android 共用同一套 UI 的媒體播放器，目標是當兩個平台的
主力播放器：手機可被其他應用調用開啟影片、電腦可設為各格式的
預設播放程式快速開啟。播放核心是 libmpv，解碼與畫質可調；
也可切換系統引擎（Android ExoPlayer / Windows Media Foundation）。

## 功能

- **媒體庫**：資料夾檢視（預設）/ 全部影片、海報牆、真實影格縮圖、
  搜尋、排序（名稱/時長/日期/大小）、增量掃描、長按刪除檔案
- **紀錄**：繼續觀看 + 最近播放，可關閉記錄、單筆刪除（含復原）、全部刪除
- **遠端（WebDAV）**：底部導航遠端頁（設定可完全關閉）、
  設定→遠端管理伺服器（新增/編輯/刪除/測試連線）、階層瀏覽、
  串流播放、同名遠端字幕自動載入；密碼只存系統安全儲存
  （Android Keystore / Windows DPAPI），不進設定備份與紀錄。
  PikPak 位址 `https://dav.mypikpak.com/`
- **播放**：自動隱藏覆蓋控制欄（往上箭頭展開功能列，隱藏不自動縮回）、
  倍速指針圖示 + 線性滑桿（0.01 步進、檔位吸附）、逐幀模式
  （單一圖示進入、半透明左右箭頭）、A-B 循環、截圖、播放佇列、
  線性捏合縮放、雙擊暫停/快轉（秒數可調）
- **解碼與畫質**：畫質預設（省電/平衡/高畫質/極致）、硬解模式、
  縮放演算法、HDR 色調映射、去色帶、補幀；Windows 渲染器
  標準 / gpu-next (D3D11) / gpu-next + Vulkan（預設 Vulkan，
  失敗自動切回標準）
- **字幕與音訊**：字幕/音軌切換、同路徑同檔名外掛字幕自動載入
  （含語言後綴，如 `movie.zh-TW.srt`）、手動載入字幕檔、字幕大小、繁體優先、
  字幕/音訊延遲、響度正規化
- **真實資訊**：解析度、fps、HDR、硬解/軟解、碼率、掉幀都顯示
  實際值，拿不到就標未知，不造假。詳細資訊頁（播放器功能列/
  右鍵/I 鍵、媒體庫長按）顯示封裝、編碼、解析度幀率、位元率、
  音訊/字幕軌與標籤，可複製全文
- **外部開啟**：手機從檔案管理/相簿/分享開啟只進播放器，
  返回直接回來源應用；電腦雙擊直接播、單一實例交接、
  右鍵「開啟方式」可選 WMP 並設為預設
- **平台**：Android 手勢（進度/亮度/音量/長按倍速）、PiP、鎖定控制、
  背景播放通知、系統音量控制；Windows 半透明標題欄、拖放開檔、
  快捷鍵、右鍵選單、獨顯優先
- **更新**：應用內檢查/下載/安裝，通道可選正式版或正式＋預覽，
  開啟應用自動靜默檢查；下載後以 SHA-256 校驗才安裝

## 安裝

到 [Releases](https://github.com/william12233/wei-modern-player/releases)
下載對應檔案：

| 平台 | 檔案 |
| --- | --- |
| Android（arm64-v8a） | `WMP-<版本>-android-arm64.apk` |
| Windows 安裝版 | `WMP-<版本>-setup.exe` |
| Windows 可攜式 | `WMP-<版本>-windows-portable.zip` |

正式版與預覽版使用同一把正式簽章與同一個應用識別，可互相
覆蓋更新，設定與紀錄保留。

### Windows SmartScreen 警告

目前 Windows 版**尚未購買程式碼簽署憑證**，安裝時 SmartScreen
可能顯示「不明發行者」警告。這不代表檔案有問題，但請先核對
SHA-256（見下）再按「其他資訊 → 仍要執行」。
簽章的現況與補上方式見 `docs/signing-and-licenses.md`。

### 核對 SHA-256

每個 release 都附 `SHA256SUMS.txt`。下載後核對：

```powershell
# Windows PowerShell
Get-FileHash .\WMP-<版本>-setup.exe -Algorithm SHA256
```

```bash
# Android / Linux / macOS
sha256sum WMP-<版本>-android-arm64.apk
```

輸出要跟 `SHA256SUMS.txt` 裡同檔名那行完全一致。
應用內更新會自動做同樣的校驗，不符就拒絕安裝。

## 更新通道

設定 → 關於 → 更新通道：

- **正式版**：只檢查正式 release
- **正式＋預覽**：連預覽版一起檢查

每次 release 的更改內容條列在 `CHANGELOG.md`，更新視窗會
顯示同一份條列。

## 開發

Flutter 共用 UI（`lib/`），平台專案由 CI 以 `flutter create`
生成後用 `tool/patch_platforms.py` 修補。打包、簽章與發布流程
見 `docs/release-and-update.md`；設計規格見 `docs/ui-design.md`；
成熟度待辦清單見 `docs/maturity-checklist.md`。

```bash
flutter pub get
flutter analyze
flutter test
```

## 授權

本程式以 **GNU General Public License v3.0** 授權，全文見
[`LICENSE`](LICENSE)。WMP 內含的 libmpv（Windows 版為 GPLv3
建置）與其他第三方元件的授權清單、原始碼取得方式見
`docs/signing-and-licenses.md`，應用內「設定 → 關於 →
授權與第三方元件」也有同一份清單。

Windows gpu-next 渲染器引用
[media_kit_hdr](https://github.com/getmydia/media_kit_hdr)
（MIT 授權，0.1.0），原始碼已 fork 進本專案
`third_party/` 目錄，說明見 `third_party/VENDORED.md`。
