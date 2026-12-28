# 模組地圖（持續開發用）

2026-12-24 拆分：`main.dart` 5,136 行、`player_page.dart` 3,215 行拆成下列模組，行為不變。
原則：**依賴只往下、不循環**。葉模組不 import 頁面；頁面不 import `main.dart`（舊循環已消除）。

## 層次（上層可 import 下層，反之不行）

```
main.dart                入口 + MaterialApp + re-export（只接線，不放功能）
└─ app/home_shell        分頁外殼、外部開啟播放器模式、啟動檢查更新
   ├─ library/           媒體庫、紀錄、掃描、縮圖、metadata
   ├─ player/            播放頁、引擎、控制欄、選單
   ├─ settings/          設定頁（分類/關於/列元件）
   ├─ remote/            WebDAV 遠端頁、伺服器管理、安全儲存
   ├─ media_info/        MediaInfo 式詳細資訊（mpv 屬性解析/探測/資訊頁）
   └─ update/            更新彈窗（下載/驗證在 update_service）
葉模組（誰都能 import，它們不 import 頁面）：
   app/design_tokens, app/navigation, app/shared_widgets,
   app/theme, app/licenses, app/window_assoc,
   settings_store, settings_backup, l10n, crash_log,
   open_request, open_coordinator, path_diagnostics,
   perf_tuning, playback_error, video_zoom, file_delete,
   legacy_cleanup,
   update_service
```

## 各模組放什麼

| 模組 | 內容 | 新增功能放哪 |
|---|---|---|
| `lib/main.dart` | 啟動順序、WmpApp、re-export | 只接線；新功能不要放這 |
| `lib/app/` | 主題、導航、設計常數、外殼、Windows 殼整合 | 全域 UI 基礎、視窗/系統整合 |
| `lib/library/` | `library_page`（+scan/views/actions part）、`history_page`、`scan`（純邏輯）、`video_thumb`、`meta_probe` | 媒體庫/紀錄/掃描/縮圖/metadata |
| `lib/player/` | `player_page`（+session/open/input/controls/menus part）、`player_widgets`（純 helper/葉元件）、`player_engine`（libmpv/系統引擎） | 播放行為、控制欄、手勢、引擎 |
| `lib/settings/` | `settings_page`（+categories/about/rows part） | 新設定列放 categories 對應分類；新列型放 rows |
| `lib/remote/` | `remote_page`、`remote_settings`、`server_form`、`webdav_client`（PROPFIND/auth）、`webdav_store`（密碼只進系統安全儲存） | 遠端瀏覽/伺服器管理；新協定加 client+store，密碼永不進 prefs/備份/紀錄 |
| `lib/media_info/` | `media_info`（模型/解析/格式化/探測）、`media_info_sheet`（資訊頁 UI） | 封裝/編碼/軌道詳細資訊；值只來自 mpv demuxer 屬性，缺的欄位不顯示、不造假；串流來源只顯示 host |
| `lib/update/` | 更新彈窗 UI | 更新 UI；下載/驗證邏輯放 `update_service.dart` |
| 葉模組（`lib/*.dart`） | 設定儲存、l10n、日誌、開啟協調、診斷 | 無 UI 的共用邏輯；保持不 import 頁面 |

## 規則

1. **不循環**：葉模組永遠不 import 頁面；頁面之間只透過公開 widget/函式溝通
   （例：library → player 的 `PlayerPage`、library → settings 的 `openSettings`）。
   需要共用狀態時放葉模組（如 `MetaProbe`、`PlayerActivity`），不要互相 import 頁面內部。
2. **part 檔是模組內部拆分**：`library_scan.dart` 等是同一 library 的 extension，
   不是公開 API；外部只 import `library_page.dart` 這類入口檔。
   State 的 `setState` 在 part 裡用 `_refresh()`（extension 不能呼叫 protected 的 setState）。
3. **純邏輯抽葉模組**：可單元測試的計算（掃描路徑、倍速吸附、掉幀統計）放
   `scan.dart`/`player_widgets.dart` 這類無狀態檔案，測試直接 import。
4. **顯示文字全走 l10n**：新增字串加 `lib/l10n/app_zh.arb` + `app_en.arb`，
   跑 `tool/gen_l10n.py`；CI 的 `tool/check_l10n.py` 擋硬編碼。
5. **檔案大小**：單檔超過約 800 行就拆 part 或抽模組，不要再長回巨型檔案。
   例外：產生的 `l10n_strings.dart`。
6. **測試 import**：優先 import 模組入口（`player/player_page.dart`），
   `main.dart` 的 re-export 只為相容舊測試，新測試不要依賴它。
