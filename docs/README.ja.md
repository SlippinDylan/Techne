<div align="center">
  <img src="images/readme/app-icon.png" width="160" height="160" alt="Relay アプリアイコン">
  <h1>Relay</h1>
</div>

<div align="center">
  <p>ローカルプロジェクト、開発サーバー、WeChat ミニプログラムのコマンド、Android APK の配布をまとめて管理するネイティブ macOS アプリ。</p>
  <p>
    <a href="README.zh-CN.md">简体中文</a> ·
    <a href="README.zh-TW.md">繁體中文</a> ·
    <a href="../README.md">English</a> ·
    <strong>日本語</strong> ·
    <a href="README.ru.md">Русский</a>
  </p>
</div>

## Relay でできること

Relay は、同じローカルリポジトリへ何度も戻ってくる開発者向けのアプリです。プロジェクトを明示的に一度追加すれば、Git のブランチと作業ツリーの確認、リポジトリで宣言されたスクリプトの実行、稼働中開発サーバーの関連付け、独立ブラウザでの表示を、ターミナルタブを探し回ることなく行えます。

> [!IMPORTANT]
> プロジェクトは明示的に追加する必要があります。Relay のポート走査は既に追加済みのプロジェクトのみに待受サーバーを関連付け、実行可能なマニフェストを持たないディレクトリはコマンドを推測せず追加を拒否します。

主なワークフロー：

- **Web とビルド型ミニプログラム**：マニフェスト、スクリプト、ロックファイルから解析し、起動前に不足している依存関係を自動準備します。
- **ネイティブ WeChat ミニプログラム**：Shell プロセスを偽装せず、WeChat DevTools CLI で直接開閉・ファイル監視復旧を行います。
- **Android APK 配布**：APK と接続済みデバイスを選択してパッケージ情報を読み取り、`adb` で再インストール、更新時刻を検証したうえでアプリを起動します。

## 主な画面

<table>
  <tr>
    <td width="32%">
      <strong>開発サービスとインスタンス</strong><br><br>
      現在のブランチと未コミットの変更を確認し、作業ツリーがクリーンならブランチを切り替えられます。サービスの開始・停止・再起動にも対応。差分は並列または統合表示で確認でき、ステージ済みと未ステージの変更が混在する場合はそれぞれ分けて表示します。管理済みの Node、Bun、Deno プロジェクトのローカル待受サーバーを検出し、独立ブラウザインスタンスと組み合わせて使えます。
    </td>
    <td width="68%"><img src="images/readme/development-environment.png" alt="Relay 開発サービスとインスタンス画面"></td>
  </tr>
  <tr>
    <td>
      <strong>WeChat ミニプログラムビルド</strong><br><br>
      リポジトリで宣言された Taro、UniApp、Mpx の開発スクリプトを実行するほか、ネイティブミニプログラムを WeChat DevTools で開けます。追加したページが認識されない場合は、Relay から直接ファイル監視の再構築を実行できます。
    </td>
    <td><img src="images/readme/mini-program-build.png" alt="Relay WeChat ミニプログラムビルド画面"></td>
  </tr>
  <tr>
    <td>
      <strong>Android アプリ配布</strong><br><br>
      APK と接続済み Android デバイスを選択します。Relay はパッケージ識別子を読み取り、ADB で APK を再インストールし、パッケージ更新時刻を確認したうえでアプリを起動しながらコマンド出力を表示します。
    </td>
    <td><img src="images/readme/android-deployment.png" alt="Relay Android アプリ配布画面"></td>
  </tr>
</table>

## インストール

### Homebrew

```bash
brew tap slippindylan/tap
brew trust --tap slippindylan/tap
brew install --cask slippindylan/tap/relay
```

ベータ版を追跡したい場合は `slippindylan/tap/relay@beta` をインストールしてください。

### DMG

[Relay Releases ページ](https://github.com/SlippinDylan/Relay/releases) から DMG をダウンロードして開き、`Relay.app` を `Applications` にドラッグします。公開 DMG は Apple Silicon Mac 向けです。

> [!NOTE]
> 現在のリリースは Apple Development 証明書で署名されていますが Apple の公証は受けていないため、初回起動時に macOS がブロックする場合があります。公式 Releases から取得し `Applications` へ移動したうえで起動する場合は、検疫属性を削除してください：
>
> ```bash
> sudo xattr -rd com.apple.quarantine /Applications/Relay.app
> ```

## クイックスタート

1. Relay を開き、ローカルプロジェクト（開発サービスまたは WeChat ミニプログラム）を明示的に追加します。
2. Relay はプロジェクトのマニフェスト、スクリプト、パッケージマネージャー情報、ロックファイルを読み取ります。
3. プロジェクトを起動します。npm、pnpm、Yarn、Bun で不足している依存関係は検出された workspace ルートで自動導入され、開発コマンドは選択したプロジェクトディレクトリにて設定済みの zsh、Bash、fish の login shell で実行されます。
4. 必要に応じて停止または再起動します。通常の停止と再起動ではビルドキャッシュを削除せず、管理対象ブラウザも閉じません。
5. Web プロジェクトでは、検出されたサーバー URL をインストール済みブラウザで開けます。
6. Android の場合は **Android App Deployment** を開き、USB デバッグ有効なデバイスを接続して APK を選択・配布します。

メインウインドウを閉じても（`⌘W`）、Relay は Dock に常駐して稼働を続け、Dock アイコンをクリックすると再びウインドウを開けます。`⌘Q` やメニューバー、Dock から Relay を終了すると確認ダイアログが表示され、承諾後に管理対象の Shell 開発サービスを安全に停止してから終了し、WeChat DevTools などの外部アプリは開いたままにします。起動時にはプロジェクトパスと起動コマンドの識別子に基づいて存続中の Shell プロジェクトプロセスを再関連付けします。

### 設定・バックアップ・言語

**設定**（`⌘,`）では、ログイン時起動、表示言語（英語・簡体字中国語・繁体字中国語、案内に従って再起動で反映）、プロジェクトとコマンド設定の JSON バックアップ書き出し／マージ読み込み、ファイルログ管理、**About** からの Sparkle アップデート確認を行えます。

### ブラウザと独立プロファイル

Relay は Safari、Google Chrome、Chrome Beta、Chromium、Microsoft Edge、Brave、Arc を検出します。Safari は通常どおり URL を開きます。Chromium ベースブラウザでは、各管理対象インスタンスに独立したプロファイルディレクトリ、新しいウインドウ、`9222` から割り当てられるリモートデバッグポートを用意し、Cookie やサイトデータを普段使いのブラウザと分離します。

### Web と WeChat ミニプログラム

Shell ベースのプロジェクトでは、Relay はリポジトリに実際に宣言されたスクリプトのみを実行します。npm、pnpm、Yarn、Bun における一般的な Web 開発スクリプトおよび Taro、UniApp、Mpx の WeChat ターゲットを認識します。

ルートに有効な `project.config.json` があるネイティブミニプログラムは、インストール済み WeChat DevTools CLI で開閉とファイル監視復旧を行います。ビルド型ミニプログラムも DevTools 用ディレクトリが生成されていればそれを利用します。Relay には Node.js、パッケージマネージャー、フレームワーク CLI、WeChat DevTools は同梱されません。

### Android APK 配布

Android SDK Platform-Tools（`PATH` 上の `adb`）を導入し、Android デバイスの USB デバッグを有効にし、Android SDK Build Tools をインストールしてください。Relay は `aapt2` または `aapt` をまず `PATH` から、次に `~/Library/Android/sdk/build-tools` から探索します。

## 動作条件

| 項目 | 条件 |
|---|---|
| macOS | macOS 26 Tahoe 以降 |
| ハードウェア | 公開 DMG は Apple Silicon のみ |
| Git ワークフロー | 状態・差分・ブランチ操作のため `git` が `PATH` にあること |
| サーバー関連付け | macOS の `lsof`。追加済みプロジェクトのみを対象に TCP ポート 3000–9999 を走査 |
| ブラウザ起動 | 対応ブラウザが 1 つ以上インストール済み |
| Web とビルド型ミニプログラム | Node.js、パッケージマネージャー、フレームワーク CLI が login shell から利用可能 |
| ネイティブ WeChat ミニプログラム | WeChat DevTools がインストール済みでアプリバンドル内に CLI を含むこと |
| Android 配布 | `adb`、Android SDK Build Tools（`aapt2` または `aapt`）、USB デバッグ有効デバイス |

## データの保存先

プロジェクト記録とコマンド設定：

```bash
~/Library/Application Support/studio.slippindylan.Relay/
```

管理対象 Chromium インスタンスのプロファイルと状態：

```bash
~/Library/Application Support/studio.slippindylan.Relay/browsers/
```

アプリケーションログ（`relay.log`、上限 10 MB）：

```bash
~/Library/Logs/Relay/
```

## ソースからビルド

macOS 26 以降と Xcode 26 以降が必要です。リポジトリを clone し、Xcode で `Relay.xcodeproj` を開いて `Relay` scheme を実行するか、Terminal からビルドしてください：

```bash
git clone https://github.com/SlippinDylan/Relay.git
cd Relay
xcodebuild -project Relay.xcodeproj -scheme Relay -configuration Debug build
```
