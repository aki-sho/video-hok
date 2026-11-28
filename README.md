# Video HOK

> v1.1.0 プレビュー。プレイリスト、続きから再生、A–Bリピートとコンパクトな新デザインに対応。

Video HOK (`video-hok`) は、TauriとHTML/CSS/JavaScriptで作られた
Windows向けのシンプルなメディアプレイヤーです。

現在のバージョン: `1.1.0`

## ダウンロード

Windows x64向けの単体EXE、インストーラー、説明書付きのZIPを配布しています。単体EXEはダブルクリックで起動できます。v1.1.0のプレビューは未署名です。[GitHubのv1.1.0リリース](https://github.com/aki-sho/video-hok/releases/tag/v1.1.0)

Windows側にMicrosoft Edge WebView2 Runtimeが必要です。第三者ライセンス資料は同じリリースページから取得できます。

## 主な機能

- MP4、WebM、MP3、WAVファイルの再生
- ウィンドウへのドラッグ＆ドロップ、複数ファイル選択
- 最大200件のプレイリスト、前後の移動、終了後の連続再生
- 同じファイルを再び開くと前回の再生位置を復元、履歴の一括消去
- A点・B点を指定した区間リピート
- 再生、一時停止、シーク、音量、ミュート、再生速度、フルスクリーン操作
- キーボード操作
  - `Space`: 再生・一時停止
  - `右矢印`: 5秒進む
  - `左矢印`: 5秒戻る
  - `上矢印`: 音量を1上げる
  - `下矢印`: 音量を1下げる
  - `Ctrl+O`: ファイルを開く
  - `A` / `B`: 現在位置をA点・B点に設定（B点の設定でリピート開始）
  - `L`: A–Bリピートの切り替え
  - `F`: フルスクリーンの切り替え
- 元動画のアスペクト比を維持
- インストール版とポータブル版のデータ保存先を分離

## 再生リストと続きから再生

上部の「開く」やプレイヤーへのドロップでは、選択したファイルを追加して再生します。
右上のリストボタンでプレイリストを開閉でき、パネル内の「追加」やパネルへのドロップでは
現在の再生を続けながらファイルを追加します。同じファイルは重複登録しません。
各行の×で個別に外し、ごみ箱ボタンでリストを空にできます。

プレイリストは起動中のみ保持します。再生位置は約5秒ごと、一時停止・シーク・ファイル切り替え・
ウィンドウを閉じる際に保存し、次回、同じファイルを開くと復元します。
復元時の「最初から」で先頭に戻せます。再生済みの終端付近は次回先頭から再生します。
履歴ボタンで保存位置を一括消去できます（現在のファイルは、切り替えるまで再保存しません）。

履歴は最大200件で、ファイル名・サイズ・更新日時から作った識別子と再生位置を保存します。
フルパスやメディア本体は保存しません。ファイル名や更新日時が変わると別のファイルとして扱います。
履歴はデータフォルダの`data/playback-history.json`へ保存します。

## A–Bリピート

再生位置を合わせて「A」、終了位置で「B」を押すと、その区間を繰り返します。
リピートボタンで一時的に切り替え、×でA・B両方を解除します。
リピート中のシークも区間内に収まり、ファイルを切り替えると区間設定は解除されます。
B点はA点より0.25秒以上後に指定してください。

## データの保存場所

インストール版:

```text
%APPDATA%\video-hok\
├─ config.json
├─ data\
├─ logs\
├─ cache\
├─ temp\
└─ WebView\
```

ポータブル版:

```text
<ポータブルEXEのフォルダ>\video-hok-PortableData\
├─ config.json
├─ data\
├─ logs\
├─ cache\
├─ temp\
└─ WebView\
```

インストール版とポータブル版は、別々の動作モードとしてビルドされます。
ポータブル版はEXEのファイル名を変更しても、EXEと同じフォルダにデータを保存します。

## 開発

必要な環境:

- Windows 10以降
- Rust安定版とMSVCツールチェーン
- Node.jsとnpm
- Microsoft Edge WebView2 Runtime

依存パッケージをインストールして起動:

```powershell
npm install
npm run dev
```

ポータブルモードで開発起動:

```powershell
npm run portable:dev
```

## Windows向け配布ファイルの作成

正式配布では、Windows証明書ストアのコード署名証明書とWindows SDKの
SignToolが必要です。証明書の拇印を設定してからビルドしてください。
秘密鍵やパスワードはリポジトリに保存しません。

```powershell
$env:VIDEO_HOK_SIGNING_THUMBPRINT = "証明書の40桁の拇印"
npm run release:windows
```

標準は`Cert:\CurrentUser\My`を使用します。証明書が`LocalMachine`にある場合は
`VIDEO_HOK_SIGNING_STORE=LocalMachine`を指定してください。
SignToolを自動検出できない場合は`VIDEO_HOK_SIGNTOOL_PATH`を指定します。
タイムスタンプはRFC 3161 / SHA-256を使用し、サーバーは
`VIDEO_HOK_TIMESTAMP_URL`で変更できます（標準: `http://timestamp.digicert.com`）。

NSIS内のアプリ、インストーラー、ポータブルEXEに署名します。
ZIPとチェックサムは署名後に生成します。
証明書が未設定の場合は、既存の`dist`を変更する前に停止します。

既存の`dist`フォルダを検証（同じ証明書の拇印を設定）:

```powershell
npm run verify:release
```

SHA-256に加え、信頼されたAuthenticode署名、指定した署名者、タイムスタンプ、
ZIP内と単体配布のポータブルEXEが一致することを検証します。

証明書がない環境でのローカル動作確認用:

```powershell
npm run release:windows:unsigned
npm run verify:release:unsigned
```

未署名の確認用ファイルは`dist-unsigned`へ出力され、正式配布用の`dist`と分離します。
公開プレビュー用ファイルは `npm run release:windows:preview` で `dist-preview` に出力します。
`start.bat`は現在のバージョンのポータブルEXEを、`dist`、`dist-preview`、`dist-unsigned`の順に探して起動します。再ビルド時もポータブル版のデータフォルダは保持します。
`npm run build`や`npm run portable:build`による単体ビルドも、正式配布の署名検証を
実行しません。正式配布には`release:windows`を使用してください。

セキュリティ改修の検証:

```powershell
npm test
cargo test --manifest-path src-tauri/Cargo.toml --locked
npm run test:release
```

Windowsでの実アプリ検証（Node.js 24以降とWebView2が必要）:

```powershell
cargo build --manifest-path src-tauri/Cargo.toml --features portable --locked
npm run test:player
# または生成済みのポータブルEXEを指定
npm run test:player -- dist-unsigned/video-hok-Portable-1.1.0.exe
```

ドロップ、連続再生、終了・再起動後の復元、A–Bリピート、履歴消去、CSP、
360px幅からの画面配置を検証し、`artifacts`へ画面キャプチャを保存します。
テストは専用の一時データ領域で実行します。

`test:release`は`dist-unsigned`の確認用ビルドを使い、未署名の正式配布、
チェックサム不一致、ZIP内EXEの差し替え、重複エントリ、署名者やタイムスタンプの
不備を拒否することを検証します。

生成されるファイル:

```text
dist\
├─ video-hok-Setup-1.1.0.exe
├─ video-hok-Setup-1.1.0.exe.sha256
├─ video-hok-Portable-1.1.0.exe
├─ video-hok-Portable-1.1.0.exe.sha256
├─ video-hok-Portable-1.1.0.zip
└─ video-hok-Portable-1.1.0.zip.sha256
```

ポータブルZIPの内容:

```text
video-hok-Portable-1.1.0\
├─ video-hok-Portable-1.1.0.exe
└─ README.txt
```

## GitHub Release

リリースタグは`v1.1.0`です。配布ファイルはGitHub Releaseに添付し、
Gitリポジトリには直接保存していません。

プロジェクト: https://github.com/aki-sho/video-hok

## ライセンス

Copyright (c) 2026 aki-sho. All rights reserved.
詳細は[LICENSE](LICENSE)を参照してください。

使用している第三者ソフトウェアについては
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)を参照してください。
