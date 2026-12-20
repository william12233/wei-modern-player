# 打包、簽章與應用內更新

## 通道

| 通道 | Tag | GitHub Release | 誰會收到 |
| --- | --- | --- | --- |
| 正式版 stable | `vX.Y.Z` | formal release | 所有人 |
| 預覽版 preview | `vX.Y.Z-preview.N` | prerelease | 設定裡選「正式＋預覽」的人 |

應用內更新（設定 → 關於 → 更新通道）：選「正式版」只檢查正式版；
選「正式＋預覽」連預覽版一起檢查。手機和電腦同一套邏輯。

## 覆蓋更新的鐵則

要讓正式版和預覽版能互相覆蓋更新，必須同時滿足：

1. **同一個 applicationId**（Android：`com.wei.modernplayer`；
   Windows 安裝版：Inno Setup 同一個 `AppId`）。
2. **同一把正式簽章**。所以預覽版**不能用 debug 簽章**，
   預覽版只是走 prerelease 通道，簽章跟正式版同一把。
   debug 簽章只給本機 `flutter run` 開發用，裝了 debug 版的裝置
   要先移除才能裝正式/預覽版。
3. **versionCode 單調遞增**：CI 用 run number 當內部 build number。
   預覽版編號 `preview.N` 每個正式版號重新從 1 數（該版號已有的
   預覽 tag 數量 +1，dispatch 可手動指定），與 build number 脫鉤；
   更新檢查同核心時靠發布時間（建置順序）判斷新舊，不靠 N。

## 打包產物

- Android：只出 **arm64-v8a** APK
  （`WMP-<version>-android-arm64.apk`）。
- Windows 安裝版：`WMP-<version>-setup.exe`（Inno Setup，
  原地升級、設定保留在 AppData）。
- Windows 可攜式：`WMP-<version>-windows-portable.zip`，
  內含 `portable.txt` 標記；程式靠它分辨可攜版，
  更新時下載 zip、等程式關閉後覆蓋檔案並自動重啟。

全部由 GitHub Actions 打包（`.github/workflows/build.yml`）：
推 tag 或手動 workflow_dispatch 選通道即可。

## 正式簽章設定（一次性）

產生 Android keystore（自己保管，遺失就再也無法覆蓋更新）：

```bash
keytool -genkeypair -v -keystore wmp-release.jks -alias wmp \
  -keyalg RSA -keysize 2048 -validity 10000
base64 -w0 wmp-release.jks
```

把結果放進 GitHub repo Secrets：

- `ANDROID_KEYSTORE_BASE64`
- `ANDROID_KEY_ALIAS`（上面範例是 `wmp`）
- `ANDROID_KEY_PASSWORD`
- `ANDROID_STORE_PASSWORD`

沒設定 secrets 時 CI 直接失敗（fail-fast），絕不發布 debug 簽章
的 release，避免破壞覆蓋更新。

Windows exe 的正式簽章需要購買程式碼簽署憑證；買了之後設定
`WINDOWS_CERT_BASE64` 與 `WINDOWS_CERT_PASSWORD`，CI 會自動簽
setup exe。沒簽不影響覆蓋更新，只是 SmartScreen 會警告
「不明發行者」。

## 發布流程

```bash
# 預覽版
git tag v0.1.0-preview.1 && git push origin v0.1.0-preview.1
# 正式版
git tag v0.1.0 && git push origin v0.1.0
```

或在 GitHub Actions 手動執行 Build & Release，選通道和版本號。
