<div align="center">
  <img src="images/readme/app-icon.png" width="160" height="160" alt="Relay 应用图标">
  <h1>Relay</h1>
</div>

<div align="center">
  <p>把本地项目、开发服务、微信小程序命令与 Android APK 部署集中管理的原生 macOS 应用。</p>
  <p>
    <strong>简体中文</strong> ·
    <a href="README.zh-TW.md">繁體中文</a> ·
    <a href="../README.md">English</a> ·
    <a href="README.ja.md">日本語</a> ·
    <a href="README.ru.md">Русский</a>
  </p>
</div>

## Relay 能做什么

Relay 面向需要反复处理同一批本地仓库的开发者。只需手动添加一次项目，即可查看 Git 分支与工作区状态、运行仓库实际声明的脚本、关联运行中的开发服务，或打开独立浏览器实例，无需在多个终端窗口间来回翻找。

> [!IMPORTANT]
> 项目必须由用户显式添加。Relay 的端口扫描只会把监听中的开发服务关联到已管理项目；对于无法识别可执行清单的目录会直接拒绝，不会猜测命令或自动收录未知目录。

核心工作流：

- **Web 与编译型小程序**：根据项目清单、脚本和锁文件解析命令，并在启动前自动准备缺失依赖。
- **原生微信小程序**：直接通过微信开发者工具 CLI 打开、关闭与恢复文件监听，不伪造 Shell 进程。
- **Android APK 部署**：选择 APK 与已连接设备，读取包信息后通过 `adb` 安装、核对更新时间戳并启动应用。

## 应用内功能

<table>
  <tr>
    <td width="32%">
      <strong>开发服务与实例</strong><br><br>
      查看当前分支与未提交变更，工作区干净时可直接切换分支，并启动、停止或重启服务。变更对比支持并排和统一视图，同时存在已暂存与未暂存修改的文件会分段展示。Relay 会为已管理的 Node、Bun 和 Deno 项目识别本地监听服务，并配合独立浏览器实例使用。
    </td>
    <td width="68%"><img src="images/readme/development-environment.png" alt="Relay 开发服务与实例界面"></td>
  </tr>
  <tr>
    <td>
      <strong>微信小程序构建</strong><br><br>
      运行项目声明的 Taro、UniApp 或 Mpx 开发脚本，或在微信开发者工具中打开原生小程序。当新增页面未能及时被识别时，可直接在 Relay 中触发文件监听恢复。
    </td>
    <td><img src="images/readme/mini-program-build.png" alt="Relay 微信小程序构建界面"></td>
  </tr>
  <tr>
    <td>
      <strong>安卓应用部署</strong><br><br>
      选择 APK 与已连接的 Android 设备。Relay 会解析包名、通过 ADB 重新安装 APK、校验包更新时间并启动应用，同时实时输出命令日志。
    </td>
    <td><img src="images/readme/android-deployment.png" alt="Relay 安卓应用部署界面"></td>
  </tr>
</table>

## 安装

### Homebrew

```bash
brew tap slippindylan/tap
brew trust --tap slippindylan/tap
brew install --cask slippindylan/tap/relay
```

如需跟随测试版更新，可改用 `slippindylan/tap/relay@beta`。

### DMG

从 [Relay Releases 页面](https://github.com/SlippinDylan/Relay/releases) 下载 DMG，打开后将 `Relay.app` 拖入 `Applications`。已发布的 DMG 面向 Apple Silicon Mac。

> [!NOTE]
> 当前版本使用 Apple Development 证书签名，尚未经过 Apple 公证，因此 macOS 可能会拦截首次启动。如果你从官方 Releases 下载了 DMG 并已将其移入 `Applications`，可执行以下命令移除隔离属性后继续打开：
>
> ```bash
> sudo xattr -rd com.apple.quarantine /Applications/Relay.app
> ```

## 快速开始

1. 打开 Relay 并显式添加本地项目（开发服务或微信小程序）。
2. Relay 会读取项目的清单、脚本、包管理器信息与锁文件。
3. 启动项目。对于 npm、pnpm、Yarn 或 Bun 项目，缺失依赖会在识别到的 workspace 根目录自动安装，开发命令仍在你选择的项目目录中通过已配置的 zsh、Bash 或 fish 登录 shell 执行。
4. 按需停止或重启。普通停止与重启不会清理构建缓存，也不会关闭受管理的浏览器窗口。
5. Web 项目可选择已安装浏览器打开检测到的服务地址。
6. Android 部署请在**安卓应用部署**页面连接开启 USB 调试的设备，选择 APK 后部署。

关闭主窗口（`⌘W`）后，Relay 会继续在 Dock 栏后台运行，点击 Dock 图标即可重新打开主窗口。按 `⌘Q` 或通过菜单栏、Dock 退出 Relay 时，应用会先弹出确认提示，确认后安全停止受管理的 Shell 开发服务再退出，而微信开发者工具等外部应用保持打开。启动时，Relay 会按项目路径与启动命令标识重新接管仍然存活的 Shell 项目进程。

### 设置、备份与语言

打开**设置**（`⌘,`），可以配置开机自启动、切换应用语言（支持英文、简体中文和繁体中文，按提示重启后生效）、导出或合并导入项目与命令配置的 JSON 备份、管理日志记录，或在**关于**标签页检查 Sparkle 应用更新。

### 浏览器与独立 profile

Relay 会检测 Safari、Google Chrome、Chrome Beta、Chromium、Microsoft Edge、Brave 和 Arc。Safari 按常规方式打开地址；对于 Chromium 内核浏览器，Relay 会为每个受管理实例分配独立 profile 目录、新窗口以及从 `9222` 起自动分配的远程调试端口，避免与日常浏览器混用 Cookie 和站点存储。

### Web 与微信小程序项目

对于基于 Shell 的项目，Relay 只执行仓库实际声明的脚本，可识别常见 Web 开发脚本以及 Taro、UniApp、Mpx 的微信目标，并支持 npm、pnpm、Yarn 和 Bun。

根目录包含有效 `project.config.json` 的原生小程序通过已安装的微信开发者工具 CLI 执行打开、关闭与文件监听恢复；编译型小程序在生成开发者工具目录后也可使用该目录恢复文件监听。Relay 不内置 Node.js、包管理器、框架 CLI 或微信开发者工具。

### Android APK 部署

请安装 Android SDK Platform-Tools（确保 `adb` 在 `PATH` 中可用）、在 Android 设备开启 USB 调试，并安装 Android SDK Build Tools。Relay 会优先从 `PATH` 查找 `aapt2` 或 `aapt`，其次回退至 `~/Library/Android/sdk/build-tools`。

## 系统要求

| 项目 | 要求 |
|---|---|
| macOS | macOS 26 Tahoe 或更高版本 |
| 硬件 | 已发布 DMG 仅支持 Apple Silicon |
| Git 工作流 | `git` 在 `PATH` 中，用于状态、Diff 与分支操作 |
| 服务关联 | macOS `lsof`；仅扫描 3000–9999 的监听端口并关联已添加项目 |
| 浏览器启动 | 至少安装一个受支持的浏览器 |
| Web 与编译型小程序 | 登录 shell 中可用 Node.js、包管理器及框架 CLI |
| 原生微信小程序 | 已安装微信开发者工具且应用包内包含 CLI |
| Android 部署 | `adb`、Android SDK Build Tools（`aapt2` 或 `aapt`）及开启 USB 调试的设备 |

## 数据位置

项目记录与命令配置：

```bash
~/Library/Application Support/studio.slippindylan.Relay/
```

受管理 Chromium 实例的 profile 与状态文件：

```bash
~/Library/Application Support/studio.slippindylan.Relay/browsers/
```

应用日志（`relay.log`，上限 10 MB）：

```bash
~/Library/Logs/Relay/
```

## 从源码构建

需要 macOS 26 或更高版本以及 Xcode 26 或更高版本。克隆仓库后，在 Xcode 中打开 `Relay.xcodeproj` 并运行 `Relay` scheme，或在终端执行：

```bash
git clone https://github.com/SlippinDylan/Relay.git
cd Relay
xcodebuild -project Relay.xcodeproj -scheme Relay -configuration Debug build
```
