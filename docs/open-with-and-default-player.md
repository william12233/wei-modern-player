# 外部開啟與預設播放器（主力播放器行為）

目標：Windows + Android 都能當主力播放器。從檔案管理點影片就是
「只打開播放器」，從圖標開啟才進媒體庫。

## 行為矩陣（使用者定案 2026-12-18）

| 情境 | 行為 | 返回 / 關閉 |
| --- | --- | --- |
| Android 第三方檔案應用 / 相簿點 mp4（VIEW content://） | PlayerActivity 直接播放，不顯示媒體庫 | 返回/叉叉 finish 播放器 task，回到來源應用原頁面 |
| Android 分享影片/串流連結到 WMP（SEND / SEND_MULTIPLE） | 同上，多檔成佇列 | 同上 |
| Android WMP 媒體庫在背景，再從檔案應用點影片 | 播放器開在獨立 task，媒體庫工作階段原封不動留在背景 | 返回回到來源應用；媒體庫還在，不被吃掉 |
| Android 播放器模式中再點另一個影片 | 同一 PlayerActivity onNewIntent 換片 | 返回仍回來源應用 |
| Android 點圖標 | 媒體庫（唯一入口） | 一般返回 |
| Windows 檔案總管雙擊影片（WMP 未開） | 直接播放，不閃媒體庫、不先掃描 | 關閉視窗乾淨退出，不落入媒體庫 |
| Windows WMP 已開（媒體庫模式）再雙擊影片 | 獨立播放器視窗播放，不劫持媒體庫視窗（2026-12-25 使用者定案） | 左上只有名稱、無返回；關閉播放器不把媒體庫帶到前景，媒體庫維持原本前景/背景 |
| Windows 播放器模式中再雙擊影片 | 轉交換片，仍是播放器模式 | 關閉乾淨退出 |
| Windows 多選多檔開啟 | 成播放佇列依序播 | 同上依模式 |

決策邏輯是純函式 `resolveOpenMode` / `backActionFor`
（lib/open_request.dart），有單元測試。

## Android 實作與取捨

- **PlayerActivity 獨立 task**：`launchMode=singleTop`、
  `taskAffinity=com.wei.modernplayer.player`、
  `excludeFromRecents=true`、`autoRemoveFromRecents=true`。
  VIEW/SEND/SEND_MULTIPLE intent-filter 全掛在它身上；
  MainActivity 只留 MAIN/LAUNCHER。返回呼叫
  `finishAndRemoveTask()`，系統回到來源應用。
  取捨：播放器 task 不出現在「最近使用」；背景播放時靠通知回來。
  好處：媒體庫在背景也不受影響，關閉播放必回來源。
- **intent-filter**：content/file 的 video/*、audio/*、
  application/x-matroska；http/https 的 video/*、audio/* 與常見
  串流副檔名 pathPattern（mp4/mkv/webm/mov/m3u8/mpd/ts/mp3/flac/
  m4a/aac/ogg/opus）；SEND video/audio/text（文字中抽串流連結，
  無連結不動作）、SEND_MULTIPLE video/audio。
- **content:// 解析順序**（MainActivity.prepareContent）：
  1. MediaStore `_data` 真實路徑（可讀才用）；
  2. `openFileDescriptor` detach 後 `fd://` 餵 libmpv（不複製、
     可 seek）；
  3. 播放失敗自動改複製到 cache 再播（有進度），錯誤畫面也有
     「複製檔案後播放」手動鈕。不可假裝成功。
  授權可持久化時 `takePersistableUriPermission`，續播/紀錄以原始
  content:// 為 identity，fd/cache 路徑不進紀錄。
- **背景播放**：MediaSession + 前景服務（mediaPlayback 型別）+
  通知控制（上一部/播放暫停/下一部）、音訊焦點（失去暫停、
  duck 降音量）、離開自動 PiP。設定「背景播放」可關，關了切背景
  就暫停。

## Windows 實作

- **安裝版**：Inno Setup 註冊 27 個影片 + 23 個音訊副檔名：
  每副檔名一個 ProgId（WMP.mp4 =「MP4 Video」，檔案總管類型欄顯示
  封裝類型；舊 WMP.Video/WMP.Audio 只留開啟 shim 讓既有預設不斷，
  舊 OpenWithProgids 註冊清除，重新選 WMP 為預設即換新 ProgId；
  v5 另寫 legacy 副檔名→ProgId 對應並 SHCNE_ASSOCCHANGED 通知
  Explorer 清類型名快取。注意此改動在 0.2.0 之後、尚未打包：
  0.2.0 的 Capabilities 仍把所有副檔名對到 WMP.Video，在該版
  重新選預設仍顯示「WMP Video」是預期結果；含改動的版本先
  開一次完成自動註冊，再重新選 WMP，若已是預設且點了沒反應，
  先選別的應用再選回 WMP，強制 Windows 重寫 UserChoice）、
  OpenWithProgids、
  OpenWithList、`Software\WMP\Capabilities\FileAssociations` +
  `RegisteredApplications`、以及
  `Software\Classes\Applications\<exe>`（FriendlyAppName、
  SupportedTypes）。右鍵「開啟方式 → 更多應用」與設定「預設應用
  程式」都直接出現 WMP，不必自己瀏覽目錄找 exe（2026-12-23 修：
  先前缺 Applications/FriendlyAppName，可攜版右鍵選不到）。
- **可攜版**：啟動時自動把同一組鍵寫到 HKCU（免管理員，exe 路徑
  變更時自動更新註冊），不必先去設定手動點；設定 →「註冊檔案
  關聯」可重新註冊，「開啟 Windows 預設應用程式設定」直達選預設。
  注意：Windows 不允許程式自己設成預設，最後一步必須使用者在
  系統設定選，這是系統限制不是未實作。
- **註冊編碼（2026-12-23 修）**：可攜版 .reg 必須 UTF-16LE+BOM
  寫入，UTF-8 會被 reg.exe 當 ANSI 解讀、中文類型名（WMP 影片）
  在檔案總管詳細資料模式變亂碼；註冊版本號進 marker，舊亂碼
  值會在升級後自動重新註冊覆蓋。安裝版 wmp.iss 保持 UTF-8 BOM。
  詳細資料/清單/小圖示模式本來就只顯示 ProgId 圖示不顯示縮圖
  （Windows 系統行為，所有播放器相同）；中/大圖示模式的影格
  縮圖走已註冊的內建媒體縮圖處理器。
- **單一實例**：loopback socket + 同使用者 token 檔案轉交參數，
  第二次啟動在開視窗前退出；含空格路徑、多檔佇列、串流 URL。
  設定可關。殘留狀態檔（當機）連不上會自動接管。
- **冷啟動直達播放**：參數在 runApp 前解析，媒體庫不建立、
  掃描與探測在播放器開啟期間暫停，不搶首幀 IO。

## 效能

- 冷啟動：設定載入後才分流；Windows 視窗設定並行 await；
  外部開啟不建媒體庫、不掃描、不探測。
- 列表：GridView/ListView.builder 懶建構；縮圖併發 4、探測併發 2
  且播放中暫停（既有機制，現由 PlayerActivity 統一觸發）。
- 開片：維持 open-first 順序與 Android 零拷貝預設，不動已確認路徑。

## 需真機驗證（未驗證前不宣稱完成）

Android（S23 Ultra）：
1. 第三方檔案應用點 mp4 → 直接播放（無媒體庫閃現）→ 返回 →
   回到該檔案應用原資料夾頁面。
2. 相簿點影片、瀏覽器分享串流連結、聊天分享影片到 WMP 各一次。
3. WMP 先開媒體庫切背景 → 檔案應用點影片 → 返回回檔案應用 →
   再點 WMP 圖標，媒體庫還在原頁。
4. 播放中按 Home：背景續播 + 通知可暫停/下一部；點通知回播放器。
5. content:// 大檔（>2GB）播放與 seek（fd 路徑）；若失敗應自動
   複製後播放並顯示進度。
6. 點圖標正常進媒體庫；媒體庫內播放返回回媒體庫。

Windows：
1. 安裝版：設定 → 預設應用程式能選 WMP；設好後雙擊 mkv/mp4/flac
   直接播放，關閉乾淨退出、不出現媒體庫。
2. WMP 媒體庫開著（前景或背景）再雙擊影片：獨立播放器視窗、左上只有名稱；關閉後媒體庫維持原位、不被帶到前景。
3. 播放器模式中再雙擊另一檔：換片不開新視窗，關閉退出。
4. 多選 3 個檔案開啟：佇列依序、上一部/下一部可用。
5. 含空格與中文路徑雙擊開啟。
6. 可攜版：設定註冊關聯後「開啟方式」出現 WMP。
