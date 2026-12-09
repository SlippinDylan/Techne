<div align="center">
  <img src="docs/images/readme/app-icon.png" width="160" height="160" alt="Relay app icon">
  <h1>Relay</h1>
</div>

<div align="center">
  <p>A native macOS app for managing local projects, development servers, WeChat Mini Program commands, and Android APK deployment.</p>
  <p>
    <a href="docs/README.zh-CN.md">简体中文</a> ·
    <a href="docs/README.zh-TW.md">繁體中文</a> ·
    <strong>English</strong> ·
    <a href="docs/README.ja.md">日本語</a> ·
    <a href="docs/README.ru.md">Русский</a>
  </p>
</div>

## What Relay does

Relay is built for developers who keep returning to the same local repositories. Add a project explicitly once, then inspect its Git branch and working tree, run declared repository scripts, reconcile running development servers, or open an isolated browser without hunting through terminal tabs.

> [!IMPORTANT]
> Projects must be added explicitly. Relay's port scanner associates listening development servers only with projects you already manage, and it rejects directories without a runnable manifest rather than guessing commands.

Core workflows:

- **Web and compiled Mini Programs**: Analyzed from project manifests, scripts, and lockfiles, with automatic dependency preparation before startup.
- **Native WeChat Mini Programs**: Opened, closed, and recovered directly through the WeChat DevTools CLI without faking a shell process.
- **Android APK deployment**: Selects an APK and connected device, reads package metadata, installs via `adb`, verifies update timestamps, and launches the app.

## In the app

<table>
  <tr>
    <td width="32%">
      <strong>Development services &amp; instances</strong><br><br>
      Track branches and uncommitted files, switch branches when clean, and start, stop, or restart services. Review changes side by side or in a unified diff—files with both staged and unstaged edits show each comparison separately. Relay detects local listening servers for managed Node, Bun, and Deno projects and pairs them with isolated browser instances.
    </td>
    <td width="68%"><img src="docs/images/readme/development-environment.png" alt="Relay Development Services and Instances workspace"></td>
  </tr>
  <tr>
    <td>
      <strong>WeChat Mini Program build</strong><br><br>
      Run declared Taro, UniApp, or Mpx development scripts, or open native Mini Programs in WeChat DevTools. When newly added pages stop appearing, trigger file-watching recovery directly from Relay.
    </td>
    <td><img src="docs/images/readme/mini-program-build.png" alt="Relay WeChat Mini Program Build workspace"></td>
  </tr>
  <tr>
    <td>
      <strong>Android app deployment</strong><br><br>
      Select an APK and a connected Android device. Relay extracts the package identifier, reinstalls the APK with ADB, verifies the package update timestamp, and launches the app while streaming command output.
    </td>
    <td><img src="docs/images/readme/android-deployment.png" alt="Relay Android App Deployment workspace"></td>
  </tr>
</table>

## Install

### Homebrew

```bash
brew tap slippindylan/tap
brew trust --tap slippindylan/tap
brew install --cask slippindylan/tap/relay
```

To track beta releases instead, install `slippindylan/tap/relay@beta`.

### DMG

Download a DMG from the [Relay Releases page](https://github.com/SlippinDylan/Relay/releases), open it, and drag `Relay.app` to `Applications`. Published DMGs target Apple Silicon Macs.

> [!NOTE]
> Current releases are signed with an Apple Development certificate and are not notarized by Apple, so macOS may block the first launch. If you downloaded the DMG from official Releases and moved `Relay.app` to `Applications`, remove its quarantine attribute to proceed:
>
> ```bash
> sudo xattr -rd com.apple.quarantine /Applications/Relay.app
> ```

## Quick start

1. Open Relay and explicitly add a local project (Development Services or WeChat Mini Programs).
2. Relay reads the project's manifest, scripts, package-manager metadata, and lockfiles.
3. Start the project. Missing dependencies for npm, pnpm, Yarn, or Bun are installed automatically at the detected workspace root, while the development command runs in your selected project directory through your configured zsh, Bash, or fish login shell.
4. Stop or restart when needed. Normal stop and restart do not clean build caches or close managed browser windows.
5. For a web project, launch an installed browser against the detected server URL.
6. For Android, open **Android App Deployment**, connect a USB-debugging device, pick an APK, and deploy.

Closing the main window (`⌘W`) keeps Relay running in the Dock—click the Dock icon to reopen it. Quitting Relay (`⌘Q`, menu bar, or Dock) asks for confirmation before stopping managed shell development services and exiting, while leaving external apps such as WeChat DevTools open. On launch, Relay reconciles surviving shell project processes by project path and start-command identity.

### Settings, backups, and language

Open **Settings** (`⌘,`) to configure launch at login, switch languages (English, Simplified Chinese, or Traditional Chinese; restart when prompted to apply), export or merge-import JSON backups of your projects and command configurations, manage file logging, or check for Sparkle updates under **About**.

### Browsers and isolated profiles

Relay detects Safari, Google Chrome, Chrome Beta, Chromium, Microsoft Edge, Brave, and Arc. Safari opens URLs normally. For Chromium-based browsers, Relay launches each managed instance with a dedicated profile directory, a new window, and an available remote-debugging port starting at `9222`, keeping cookies and site storage separate from your personal browser profile.

### Web and WeChat Mini Program projects

For shell-based projects, Relay only executes scripts declared by the repository. It recognizes common Web dev scripts as well as Taro, UniApp, and Mpx WeChat targets across npm, pnpm, Yarn, and Bun.

Native Mini Programs with a valid root `project.config.json` use the installed WeChat DevTools CLI for open, close, and file-watching recovery; compiled Mini Programs use their generated DevTools directory when available. Relay does not bundle Node.js, package managers, framework CLIs, or WeChat DevTools.

### Android APK deployment

Install Android SDK Platform-Tools (`adb` in `PATH`), enable USB debugging on your Android device, and install Android SDK Build Tools. Relay resolves `aapt2` or `aapt` from `PATH` first, then `~/Library/Android/sdk/build-tools`.

## Requirements

| Component | Requirement |
|---|---|
| macOS | macOS 26 Tahoe or later |
| Hardware | Apple Silicon for published DMGs |
| Git workflows | `git` available in `PATH` for status, diff, and branch operations |
| Server association | macOS `lsof`; scans listening TCP ports 3000–9999 for added projects only |
| Browser launching | At least one supported browser installed |
| Web &amp; compiled Mini Programs | Node.js, package manager, and framework CLI available in the login shell |
| Native WeChat Mini Programs | WeChat DevTools installed with CLI inside the app bundle |
| Android deployment | `adb`, Android SDK Build Tools (`aapt2` or `aapt`), and a USB-debugging device |

## Data locations

Project records and command configurations:

```bash
~/Library/Application Support/studio.slippindylan.Relay/
```

Managed Chromium instance profiles and state:

```bash
~/Library/Application Support/studio.slippindylan.Relay/browsers/
```

Application logs (`relay.log`, capped at 10 MB):

```bash
~/Library/Logs/Relay/
```

## Build from source

Requires macOS 26 or later and Xcode 26 or later. Clone the repository, open `Relay.xcodeproj` in Xcode, and run the `Relay` scheme, or build from Terminal:

```bash
git clone https://github.com/SlippinDylan/Relay.git
cd Relay
xcodebuild -project Relay.xcodeproj -scheme Relay -configuration Debug build
```
