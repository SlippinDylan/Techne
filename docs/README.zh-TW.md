<div align="center">
  <img src="images/readme/app-icon.png" width="160" height="160" alt="Relay App 圖示">
  <h1>Relay</h1>
</div>

<div align="center">
  <p>將本機專案、開發服務、微信小程式命令與 Android APK 部署集中管理的原生 macOS App。</p>
  <p>
    <a href="README.zh-CN.md">简体中文</a> ·
    <strong>繁體中文</strong> ·
    <a href="../README.md">English</a> ·
    <a href="README.ja.md">日本語</a> ·
    <a href="README.ru.md">Русский</a>
  </p>
</div>

## Relay 可以做什麼

Relay 適合需要反覆處理同一批本機倉庫的開發者。只需明確加入一次專案，就能檢視 Git 分支與工作目錄狀態、執行倉庫實際宣告的腳本、關聯執行中的開發服務，或開啟獨立瀏覽器實例，不需在多個終端機視窗間來回尋找。

> [!IMPORTANT]
> 專案必須由使用者明確加入。Relay 的連接埠掃描只會將監聽中的開發服務關聯至已管理專案；對於無法辨識可執行清單的目錄會直接拒絕，不會猜測命令或自動收錄未知目錄。

核心工作流程：

- **Web 與編譯型小程式**：根據專案清單、腳本與鎖定檔解析命令，並在啟動前自動準備缺少的相依套件。
- **原生微信小程式**：直接透過微信開發者工具 CLI 開啟、關閉與恢復檔案監聽，不偽造 Shell 程序。
- **Android APK 部署**：選取 APK 與已連線裝置，讀取套件資訊後透過 `adb` 安裝、核對更新時間戳記並啟動 App。

## App 內功能

<table>
  <tr>
    <td width="32%">
      <strong>開發服務與實例</strong><br><br>
      檢視目前分支與未提交變更，工作目錄乾淨時可直接切換分支，並啟動、停止或重新啟動服務。差異比對支援並排與統一檢視，同時存在已暫存與未暫存修改的檔案會分段顯示。Relay 會為已管理的 Node、Bun 與 Deno 專案辨識本機監聽服務，並搭配獨立瀏覽器實例使用。
    </td>
    <td width="68%"><img src="images/readme/development-environment.png" alt="Relay 開發服務與實例介面"></td>
  </tr>
  <tr>
    <td>
      <strong>微信小程式建置</strong><br><br>
      執行專案宣告的 Taro、UniApp 或 Mpx 開發腳本，或在微信開發者工具中開啟原生小程式。當新增頁面未能及時被辨識時，可直接從 Relay 觸發檔案監聽恢復。
    </td>
    <td><img src="images/readme/mini-program-build.png" alt="Relay 微信小程式建置介面"></td>
  </tr>
  <tr>
    <td>
      <strong>Android 應用部署</strong><br><br>
      選取 APK 與已連線的 Android 裝置。Relay 會解析套件名稱、透過 ADB 重新安裝 APK、核對套件更新時間並啟動 App，同時即時輸出命令日誌。
    </td>
    <td><img src="images/readme/android-deployment.png" alt="Relay Android 應用部署介面"></td>
  </tr>
</table>

## 安裝

### Homebrew

```bash
brew tap slippindylan/tap
brew trust --tap slippindylan/tap
brew install --cask slippindylan/tap/relay
```

如需跟隨測試版更新，可改用 `slippindylan/tap/relay@beta`。

### DMG

從 [Relay Releases 頁面](https://github.com/SlippinDylan/Relay/releases) 下載 DMG，開啟後將 `Relay.app` 拖入 `Applications`。已發佈的 DMG 適用於 Apple Silicon Mac。

> [!NOTE]
> 目前版本使用 Apple Development 憑證簽署，尚未經 Apple 公證，因此 macOS 可能會阻擋首次啟動。若你從官方 Releases 下載 DMG 並已將 `Relay.app` 移入 `Applications`，可執行以下指令移除隔離屬性後繼續開啟：
>
> ```bash
> sudo xattr -rd com.apple.quarantine /Applications/Relay.app
> ```

## 快速開始

1. 開啟 Relay 並明確加入本機專案（開發服務或微信小程式）。
2. Relay 會讀取專案的清單、腳本、套件管理器資訊與鎖定檔。
3. 啟動專案。對於 npm、pnpm、Yarn 或 Bun 專案，缺少的相依套件會在辨識到的 workspace 根目錄自動安裝，開發命令仍在你選擇的專案目錄中透過已設定的 zsh、Bash 或 fish 登入 shell 執行。
4. 視需要停止或重新啟動。一般停止與重新啟動不會清除建置快取，也不會關閉受管理的瀏覽器視窗。
5. Web 專案可選擇已安裝的瀏覽器開啟偵測到的服務網址。
6. Android 部署請在**安卓應用部署**頁面連線開啟 USB 偵錯的裝置，選取 APK 後部署。

關閉主視窗（`⌘W`）後，Relay 會繼續在 Dock 欄背景執行，點擊 Dock 圖示即可重新開啟主視窗。按 `⌘Q` 或透過選單列、Dock 結束 Relay 時，應用程式會先彈出確認提示，確認後安全停止受管理的 Shell 開發服務再結束，而微信開發者工具等外部應用程式會保持開啟。啟動時，Relay 會依專案路徑與啟動命令識別重新接管仍然存活的 Shell 專案程序。

### 設定、備份與語言

開啟**設定**（`⌘,`），可設定開機自動啟動、切換應用語言（支援英文、簡體中文與繁體中文，依提示重新啟動後生效）、匯出或合併匯入專案與命令設定的 JSON 備份、管理檔案日誌，或在**關於**分頁檢查 Sparkle 更新。

### 瀏覽器與獨立 profile

Relay 會偵測 Safari、Google Chrome、Chrome Beta、Chromium、Microsoft Edge、Brave 與 Arc。Safari 以一般方式開啟網址；對於 Chromium 核心瀏覽器，Relay 會為每個受管理實例分配獨立 profile 目錄、新視窗以及從 `9222` 起自動分配的遠端偵錯連接埠，避免與日常瀏覽器共用 Cookie 與網站儲存空間。

### Web 與微信小程式專案

對於以 Shell 執行的專案，Relay 只執行倉庫實際宣告的腳本，能辨識常見 Web 開發腳本以及 Taro、UniApp、Mpx 的微信目標，並支援 npm、pnpm、Yarn 與 Bun。

根目錄包含有效 `project.config.json` 的原生小程式透過已安裝的微信開發者工具 CLI 執行開啟、關閉與檔案監聽恢復；編譯型小程式在產生開發者工具目錄後亦可使用該目錄恢復檔案監聽。Relay 不內建 Node.js、套件管理器、框架 CLI 或微信開發者工具。

### Android APK 部署

請安裝 Android SDK Platform-Tools（確保 `adb` 在 `PATH` 中可用）、在 Android 裝置開啟 USB 偵錯，並安裝 Android SDK Build Tools。Relay 會優先從 `PATH` 尋找 `aapt2` 或 `aapt`，其次查看 `~/Library/Android/sdk/build-tools`。

## 系統需求

| 項目 | 需求 |
|---|---|
| macOS | macOS 26 Tahoe 或以上 |
| 硬體 | 已發佈 DMG 僅支援 Apple Silicon |
| Git 工作流程 | `git` 位於 `PATH`，供狀態、Diff 與分支操作使用 |
| 服務關聯 | macOS `lsof`；僅掃描 3000–9999 的監聽連接埠並關聯已加入專案 |
| 瀏覽器啟動 | 至少安裝一個受支援瀏覽器 |
| Web 與編譯型小程式 | 登入 shell 中可用 Node.js、套件管理器及框架 CLI |
| 原生微信小程式 | 已安裝微信開發者工具且 App 套件內含 CLI |
| Android 部署 | `adb`、Android SDK Build Tools（`aapt2` 或 `aapt`）及開啟 USB 偵錯的裝置 |

## 資料位置

專案記錄與命令設定：

```bash
~/Library/Application Support/studio.slippindylan.Relay/
```

受管理 Chromium 實例的 profile 與狀態檔案：

```bash
~/Library/Application Support/studio.slippindylan.Relay/browsers/
```

應用程式日誌（`relay.log`，上限 10 MB）：

```bash
~/Library/Logs/Relay/
```

## 從原始碼建置

需要 macOS 26 以上與 Xcode 26 以上。複製倉庫後，在 Xcode 開啟 `Relay.xcodeproj` 並執行 `Relay` scheme，或在終端機執行：

```bash
git clone https://github.com/SlippinDylan/Relay.git
cd Relay
xcodebuild -project Relay.xcodeproj -scheme Relay -configuration Debug build
```
