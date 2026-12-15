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

## 播放器核心修復（審查員報告驅動）
- 掉幀改讀 mpv frame-drop-count + decoder-frame-drop-count，讀不到隱藏，
  不再硬寫 0；解碼 chip 綁 hwdec-current 實測。
- 啟動競態：await 套用畫質設定後才 open；訂閱全部保存並在 dispose 取消；
  錯誤在恢復播放時清除；open 失敗有 catch。
- 續播：rememberPos 接線、5 秒節流寫入、播完清除、clamp 不 seek 到結尾、
  路徑含 | 不錯位、損壞紀錄不 crash、上限 100 筆、dispose 存最後位置。
- 音量滑桿綁 stream.volume、圖示可靜音切換；進度條拖曳本地 scrub、
  放開才 seek。
- 音軌入口補上（右側同排）；軌道選單串流更新、自動/關閉標籤、目前勾選、
  空狀態；字幕大小/優先繁體/音量正規化/passthrough 設定接線到 mpv 屬性。
- 播放佇列：同資料夾清單傳入播放器，上一部/下一部、autoNext 接線、
  標題隨佇列更新；±10 秒圖示改 replay_10/forward_10 不再冒充切集。
- 強制硬解與自動硬解行為區分（force 不含 copy 備援）。
- 驗證：flutter analyze No issues。

## 平台功能接線
- Windows 真全螢幕（window_manager 0.7 新 API WindowManager.instance）、
  永遠置頂（啟動+切換即時）、拖放開啟檔案（含多檔佇列）。
- Android PiP（floating ImmediatePiP，依影片比例）、手勢：左右滑進度
  （預覽提示、放開 seek）、左半上下滑亮度、右半音量、長按暫時 2×，
  全部受設定開關控制；全螢幕只在橫版影片轉橫向。
- 快捷鍵：空白/←→/↑↓/F/V/Q/M/Esc 實作，設定頁清單不再是假的。
- 發現：window_manager 0.7 API 全面改版，舊 windowManager 全域物件不存在，
  用新 API 寫法；floating 6.0 enable 需 ImmediatePiP 參數。
- 驗證：flutter analyze No issues。

## UI 寬度分級與打磨
- WidthClass compact<600/medium 600-839/expanded>=840 全面套用：
  導覽（compact 底部、其餘 rail）、設定（compact 單欄、其餘雙欄）、
  播放器窄版判定改 <600；內容限寬 1100 置中。
- 發現：切換底部導覽會重建媒體庫並重掃描；改 IndexedStack 保狀態。
- 媒體庫掃描中顯示進度、下拉刷新、檔案依名稱排序；紀錄過濾已刪檔案。
- 主題補齊 M3 surface container 階梯與 onSurfaceVariant/outlineVariant，
  dialog/bottomSheet 圓角、divider、listTile 密度統一。
- 驗證：flutter analyze No issues。

## 播放體驗補齊
- 外部字幕載入（srt/ass/ssa/vtt/sub）、緩衝指示、倍速持久化、
  播放時螢幕常亮（wakelock_plus）、Windows 右鍵選單、滾輪調音量。
- 移除假開關：背景播放、雙指縮放（未實作就不顯示，不造假）。
- 驗證：flutter analyze No issues。

## 測試守門
- 新增 settings_store 單元測試 6 項（續播解析/清除/預設套用/預設值），
  本機 flutter test 全過；CI 新增 check job（analyze+test）擋在打包前。
- 發現：window_manager 0.7 nativeapi hook 在 Linux 測試環境直接失敗且
  API 剛改版，退回穩定 0.5.1 正式 API，功能相同、風險低。

## 媒體庫效能與搜尋
- 發現：檔案列 build 時同步 lengthSync 做 IO；改掃描時記錄大小。
- 縮圖產生並發上限 4，避免同時擷取塞爆解碼器；cacheWidth 640。
- 媒體庫搜尋（資料夾/檔案/海報皆過濾）、空結果提示。
- 驗證：analyze No issues、test 全過。

## 無障礙與重繪隔離
- 播放器圖示鈕加 Semantics 標籤（視覺仍圖示-only、無 tooltip）。
- 覆蓋欄 RepaintBoundary 隔離，避免與影片紋理互相重繪。
- 驗證：analyze No issues。

## 佇列 UI / PiP manifest / 視窗
- 播放佇列清單（目前播放標示、點選跳播）。
- Android manifest 加 supportsPictureInPicture；自我檢查發現產生的
  manifest 已有 configChanges，重複屬性會讓建置失敗，只加 PiP 屬性並
  以 XML 解析驗證。
- Windows 視窗標題 WMP、最小尺寸 720×480。
- 驗證：analyze No issues、patch 後 manifest XML 合法。

## 章節與截圖
- 右鍵選單加下一章節（mpv chapters/chapter 屬性，無章節有提示）、
  截圖（player.screenshot 存 Pictures/Downloads，S 鍵）。
- 驗證：analyze No issues。

## 更新流程修復
- 發現：正式版同版本 remoteBuild=2^30 永遠判定有更新，會無限更新迴圈；
  改 isNewer 純函式（正式版只比版本、預覽比 build），加單元測試 4 項。
- GitHub API 20 秒逾時；下載完整性檢查（received != total 報錯）。
- 驗證：analyze No issues、test 10 項全過。

## 資料夾封面
- 資料夾列 leading 改第一支影片真縮圖（16:9），不再只有資料夾圖示。
- ui-ux-pro-max skill 倉庫過大且結構複雜，本輪不安裝；已用
  frontend-design + M3 角色色打磨。
- 驗證：analyze No issues。

## 紀錄管理
- 長按移除單筆、右上角清除全部（確認彈窗）。
- 驗證：analyze No issues、test 全過。

## 格式化
- dart format 全專案，analyze/test 仍全過。

## Android 部分存取權限
- manifest 加 READ_MEDIA_VISUAL_USER_SELECTED（Android 14+ 部分存取），
  避免相容模式反覆提示。

## 緩衝指示
- 進度條底層顯示 buffered 比例（stream buffer 真實值）。
- 驗證：analyze No issues。

## A-B 循環
- 右鍵選單 A-B 循環（設 A → 設 B → 取消，mpv ab-loop 屬性）。
- 驗證：analyze No issues。

## 字幕/音訊延遲
- 設定滑桿 ±5 秒（0.1 步進），播放時套用 sub-delay/audio-delay。
- 快捷鍵表補 M/S/Esc。
- 驗證：analyze No issues。

## 畫面比例
- 右鍵選單切換原始比例/填滿裁切/拉伸（Video fit）。
- 驗證：analyze No issues。

## CI 檢查
- 新增 ci.yml：push main / PR 跑 analyze+test，不打包不發布。

## 媒體庫排序 + 空清單防護
- 排序選單依名稱/大小/日期，持久化。
- 修：資料夾開啟中重新整理後清單變空會 crash（firstWhere orElse first）。
- 驗證：analyze No issues、test 全過。

## 睡眠定時與鎖定控制
- 右鍵選單睡眠定時 15–90 分鐘到時暫停；Android 鎖定控制
  （隱藏覆蓋欄、單擊不反應、點鎖頭解鎖）。
- 驗證：analyze No issues。
- 修正：選單 const list 含 Platform 條件導致 analyze error，已修；
  之後 commit 前必須確認 analyze 輸出為 No issues（不可只看 tail）。

## 開啟網路影片
- 媒體庫連結按鈕輸入 http/https 網址直接播放（mpv 串流）。
- 驗證：analyze No issues。

## 真實 fps / 碼率
- 資訊列加 estimated-vf-fps 與 video-bitrate 真實值，讀不到隱藏。
- 驗證：analyze No issues。

## 移除自訂資料夾
- 長按自訂加入的資料夾可移除（自動掃描的系統資料夾不提供）。
- 驗證：analyze No issues。

## 主題色點
- 主題分段選項加主題色圓角色點，一眼分辨。
- 驗證：analyze No issues。

## Widget 測試
- 新增 app widget 測試：媒體庫/紀錄圖示導覽、全應用無 Tooltip、
  設定分類存在。共 12 項測試。
- 驗證：analyze No issues、test 全過。
- 發現：PopupMenuButton 預設 tooltip "Show menu" 違反無 tooltip 定案，
  已設 tooltip:''；測試改為斷言所有 Tooltip message 為空。12 項全過。

## 設定損壞防護
- enum byName 改安全解析，舊/損壞值回退預設不 crash，加測試。
- 驗證：analyze No issues、test 13 項全過。

## 網路影片標題
- URL 標題取最後一段路徑，不再整串網址。
- 驗證：analyze No issues。

## 審查修正：延遲接線
- 發現字幕/音訊延遲設定先前未真的套用到 mpv（replace 未命中），
  已接進 _applyQualitySettings；睡眠定時 dispose 補取消。
- 驗證：analyze No issues、grep 確認 sub-delay 存在。

## 平台 patch 驗證
- READ_EXTERNAL_STORAGE 加 maxSdkVersion=32。
- 本機 scaffold 跑 patch 兩次驗證冪等：獨顯匯出只一份、權限不重複、
  manifest XML 合法、applicationId/abiFilters/compileSdk 正確。

## 倍速範圍
- 倍速選單加 0.25× 與 3.0×。
- 驗證：analyze No issues。

## 用詞一致
- 設定頁標題「設置」改「設定」，與全應用一致。
- 驗證：analyze No issues。

## 還原預設設定
- 關於頁還原預設（保留紀錄與進度，確認彈窗）。
- 驗證：analyze No issues、test 全過。

## 縮圖快取鍵
- 快取鍵含 mtime+size，同路徑換檔不會顯示舊縮圖。
- 驗證：analyze No issues。

## 拖曳預覽時間
- 拖進度條時上方顯示目標時間。
- 驗證：analyze No issues。

## 副檔名擴充
- 媒體庫/拖放/開啟檔案支援 mpg/mpeg/3gp/rmvb/vob/ogv。
- 驗證：analyze No issues。

## Windows 檔案開啟
- main 接收命令列檔案參數（檔案關聯/以 WMP 開啟），啟動直接播放。
- 安裝程式註冊 WMP.Video ProgID 與常用副檔名 OpenWithProgids，
  ChangesAssociations=yes，解除安裝清除。
- 驗證：analyze No issues、test 全過。

## Android 以 WMP 開啟（研究，未實作）
- open_file_handler 需改 MainActivity 且 copyToLocal 會複製整支影片到
  cache，大檔不合適；content:// 直接餵 libmpv 未驗證。本輪不做，
  列入待實測項目。

## 審查 P0 修復（UI）
- 滑鼠側鍵：MaterialApp.builder context 在 Navigator 之上，
  Navigator.of 必 throw；改 GlobalKey<NavigatorState> 且先判按鍵。
- forward 堆疊：新 push 清空（PageNav.forward 本身除外）、上限 10。
- VideoThumb didUpdateWidget：列表回收不再顯示別支影片縮圖。
- deband 預設改 false，與平衡預設一致。
- 驗證：analyze No issues、test 13 項全過。

## 打包審查修復
- 簽章 fail-fast：缺 keystore secret 直接失敗，絕不發 debug 簽名 release。
- Flutter 釘版 3.50.3（build + ci）。
- patch_platforms 加 verify() 逐項 assert，patch 失效大聲失敗。
- 驗證：本機 scaffold patch verified。

## 更新流程審查修復
- 查到更新先顯示版本+更新說明、按「下載更新」才下載，不自動下載。
- 失敗進度不再滿格；release 抓 50 個取版本最大者而非第一個。
- 可攜版腳本加 -ExecutionPolicy Bypass，robocopy 失敗碼檢查。
- 驗證：analyze No issues、test 全過。

## 字階與導覽高度
- 補齊 titleLarge/Medium、bodySmall、labelLarge 小巧字階；
  底部導覽高度 62。
- 驗證：analyze No issues、test 全過。

## 導覽無障礙標籤
- 導覽 destination label 給真文字（視覺隱藏），螢幕閱讀器可讀。
- 驗證：analyze No issues、test 全過。

## 海報牆對齊
- 標題固定兩行高，格子列對齊。
- 驗證：analyze No issues、test 全過。

## 繼續觀看進度條
- 續播同時存總長，紀錄頁顯示真實進度條。
- 驗證：analyze No issues、test 全過。

## 掃描去重
- 根目錄與資料夾結果依路徑去重，自訂根與自動掃描重疊不重複。
- 驗證：analyze No issues、test 全過。

## 播放錯誤重試
- 錯誤畫面加「重試」按鈕重新開啟目前影片。
- 驗證：analyze No issues、test 全過。

## 下拉選單防護
- 儲存值不在選項內時回退第一項，不 crash。
- 驗證：analyze No issues、test 全過。

## 結束前檢查清單
- analyze No issues、test 13 項、CI 綠燈、patch scaffold 驗證。
- 打包預覽後確認 Android APK / Windows setup / portable 三產物。
- 待 Chou 實測：Windows 獨顯與 Video Decode、1080p 流暢度、
  Android PiP/手勢/零拷貝硬解、圖標、檔案關聯、更新確認彈窗。

## 打包失敗修復
- Inno Setup Registry ValueData 引號跳脫錯誤導致 Windows job 失敗，
  已修正為雙引號跳脫後重打。

## 打包結果
- preview.17 Windows installer 引號錯誤失敗，修復後 preview.18
  全 job 成功（check/meta/android/windows/release）。
- 產物：WMP-0.1.0-preview.18-android-arm64.apk、
  WMP-0.1.0-preview.18-setup.exe、
  WMP-0.1.0-preview.18-windows-portable.zip。

## Android 零拷貝硬解真機驗證（2026-12-15）
- Android 零拷貝硬解（hwdec=mediacodec,mediacodec-copy）已於
  2026-12-15 在真機驗證正常播放。
- 設定開關改名「零拷貝硬解」，去掉「（實驗）」標注，預設開啟；
  mediacodec-copy 保留為零拷貝無法初始化時的備援。
- 電腦（Windows）未試零拷貝，不宣稱 Windows 已驗證；Windows
  維持 d3d11va,dxva2-copy 路徑。

## 設定解釋 UI 與播放機制（2026-12-15）
- 「解碼與畫質」改下拉列：名稱左、? 說明按鈕、選項右對齊；
  ? 彈出白話解釋（是什麼/選項差別/適合誰/效能影響），涵蓋
  畫質預設、解碼方式、縮放演算法、HDR 色調映射、零拷貝硬解
  （Android）、去色帶、補幀。圓角矩形、無 tooltip、雙主題。
- 播放機制：_applyQualitySettings 全部屬性逐項 try/catch +
  800ms timeout，open 後套用，不堵播放。新增 cache=yes、
  cache-secs=30、cache-pause-initial=no、demuxer-seekable-cache、
  hr-seek=yes（精確 seek）、vd-lavc-threads=0（軟解多執行緒）、
  deinterlace=auto、audio-pitch-correction=yes、
  stream-buffer-size=512KiB、network-timeout=10；
  音畫同步維持 video-sync=audio，補幀時 display-resample 對齊
  螢幕更新率。
- 驗證：analyze No issues、test 全過（15 項，1 skip）。
  待真機驗證：設定下拉與 ? 對話框版面、網路影片緩衝與 seek、
  精確 seek、交錯掃描影片去交錯。未打包。

## 影片卡片解析度/幀率不顯示修復（2026-12-15）
- 症狀：欄位開著，卡片只有大小 chip，解析度@幀率不出現。
- 根因：探測只讀 videoParams（dw/dh）與 estimated-vf-fps，
  兩者都需要 VO 與解出的幀；探測用的是暫停、無 VideoController
  的 Player（vo=null），拿不到。container-fps 也依賴已選的
  視訊軌。media_kit 其實已由 mpv track-list 暴露 demux-w/h/fps
  （state.tracks），開檔即有、不需解碼器，卻完全沒被使用。
- 加重因素：探測得到 duration-only 的部分結果後被寫入持久
  快取當永久 hit，重啟也不再探測，解析度/幀率永遠補不回來；
  並發 1 加每支固定等滿 3 秒、open/dispose 無 timeout，一支
  卡住後面全部排隊；失敗（null）的 future 整個 session 不重試。
- 修復：track-list 為主來源，videoParams/container-fps 為降級
  備援（track 缺失時才開 vid=auto 軟解取 videoParams）；
  探測改 demuxer-only（vo/ao=null、vid/aid/sid=no、hwdec=no，
  不搶播放解碼資源）；只持久化完整結果，快取換 V2 key 忽略
  舊毒快取；並發 2、open/dispose/getProperty 全 timeout；
  失敗 5 分鐘冷卻後重試；旋轉影片以顯示尺寸標示。
- 驗證：analyze No issues、test 25 項全過（新增 video_meta
  測試覆蓋來源合併、chip 標籤、毒快取丟棄、探測結果到 chip）。
  待真機驗證：卡片實際出現解析度@幀率、大量影片探測速度。
  未打包。
