# Video HOK

Video HOK は Windows x64 向けのローカルメディアプレイヤーです。Tauri と Windows の Microsoft Edge WebView2 Runtime を使います。

## 配布状況

**1.1.2 は公開プレビューです。** GitHub では自己署名の Windows x64 ビルドを配布します。

- 最新の公開プレビューは [v1.1.2](https://github.com/aki-sho/video-hok/releases/tag/v1.1.2) です。以前の公開プレビューは [v1.1.0](https://github.com/aki-sho/video-hok/releases/tag/v1.1.0) です。
- [v1.0.1](https://github.com/aki-sho/video-hok/releases/tag/v1.0.1) と [v1.0.0](https://github.com/aki-sho/video-hok/releases/tag/v1.0.0) は旧版です。GitHub の latest が指す v1.0.1 の ZIP にはローカルテスト用という表示があります。
- 正式公開時に署名付き候補と版対応の第三者資料を公開し、正式版のリンクと latest をその版に揃えます。Source code ZIP／tar.gz はタグのソースです。アプリのダウンロードは Setup EXE、Portable EXE、Portable ZIP を選びます。

## 利用方法

- MP4・WebM・MP3・WAV。実際の再生可否はファイルのコーデックと WebView2 に依存します。
- 「開く」またはプレイヤーへのドロップで追加・再生します。プレイリストの「追加」またはリストへのドロップでは、再生を維持して追加します。最大200件、重複登録防止、前後移動、連続再生、個別削除、一括消去に対応します。プレイリストは起動中のみ保持します。
- 続きから再生は約5秒ごと、一時停止、シーク、切り替え、通常終了時に位置を保存します。履歴消去で保存位置を削除できます。旧版の識別子による候補は、同じファイルと確認してから「以前の位置を使う」を選んでください。
- A、B で区間を指定し、L で切り替えます。B は A から0.25秒以上後です。Space は再生・一時停止、左右矢印は5秒移動、上下矢印は音量、Ctrl+O は開く、F は全画面です。
- 開発・直接配布の対象は Windows x64 です。WebView2 がない環境ではセットアップが Microsoft のブートストラッパーを取得します。ポータブル版は WebView2 を同梱しません。Store の MSIX は対象 Windows 上の Evergreen Runtime を利用します。対象 OS と Runtime の確認は提出候補で行います。

| 版 | データ保存先 |
|---|---|
| インストール版 | %APPDATA%\video-hok |
| ポータブル版 | EXE と同じ場所の video-hok-PortableData |
| Store MSIX | パッケージ化されたユーザーの LocalAppData 内の video-hok-Store |

設定・履歴・WebView2 データは保存先ごとに分かれます。同じデータフォルダを使う2つ目の起動は拒否します。設定は置換前にバックアップされ、破損ファイルは次に設定を保存する際にも復旧用に退避されます。ポータブル版の更新は旧版を閉じてから EXE を入れ替え、同じ場所のデータフォルダを保持してください。

## 開発と検証

Windows x64 の Rust stable（1.96.0 で検証）、MSVC、Node.js 24、PowerShell 7、WebView2 Runtime を使用します。配布セット検証は 7-Zip、署名と MSIX は Windows SDK の対応ツールを使用します。

    npm ci
    cargo fetch --locked --target x86_64-pc-windows-msvc --manifest-path src-tauri/Cargo.toml
    npm run dev
    npm test
    cargo test --manifest-path src-tauri/Cargo.toml --locked
    cargo clippy --manifest-path src-tauri/Cargo.toml --locked --all-targets -- -D warnings

### Windows の配布セット

NSIS 3.13 の対応ソースを取得し、環境変数 VIDEO_HOK_NSIS_SOURCE に絶対パスを指定します。次のいずれかを使用できます。

- 公式 SourceForge の nsis-3.13-src.tar.bz2、SHA-256 a8ffe024602d46b6d766f9e1ce30c324ad2a24daeacd3efc2642d436a0c157ac。
- [公式 v313 タグに対応するコミットの ZIP](https://github.com/nsis-dev/nsis/archive/a4ba28e60bd9e7c271cd2bfc1558889ce3355653.zip) を nsis-3.13-v313-source.zip として保存。SHA-256 649b8c2a9c856fa8116cf0e2d6d91492acf3922d7dde10736e5742a178c8b22d。

    npm run release:windows:unsigned
    npm run test:release
    npm run test:player -- dist-unsigned/1.1.2/video-hok-Portable-1.1.2.exe

公開プレビュー用の release:windows:preview は dist-preview/1.1.2、未署名ローカルテスト用は dist-unsigned/1.1.2 に出力します。署名付き候補は dist/1.1.2 に出力します。既存の宛先を上書きせず、別の出力先は -OutputDirectory で指定できます。一時領域で一式を検証してから出力します。start.bat は当該版の署名付き候補、プレビュー、ローカルテストの順に探します。

直接配布の正式候補は Git のクリーンなチェックアウト、認証局発行の OV 署名証明書、およびアクセス可能な保護鍵が必要です。証明書の拇印を VIDEO_HOK_SIGNING_THUMBPRINT、必要に応じて証明書ストアを VIDEO_HOK_SIGNING_STORE（CurrentUser または LocalMachine）、SignTool のパスを VIDEO_HOK_SIGNTOOL_PATH に指定します。タイムスタンプは RFC 3161・SHA-256 を使用し、VIDEO_HOK_TIMESTAMP_URL でサービスを切り替えられます。秘密鍵、パスワード、認証情報はリポジトリや成果物に保存しません。

    npm run release:windows
    npm run verify:release

配布検証は、成果物一式のマニフェスト、各 SHA-256、ポータブル ZIP の内部、同梱ライセンス、セットアップの展開可能な EXE と DLL を照合します。クリーン環境にインストールした後は、インストール先への -InstalledDirectory を指定して本体とアンインストーラーの署名も検証します。SmartScreen、実インストール、旧版からの更新と削除は、正式候補で別途確認します。

### Microsoft Store（MSIX）

Partner Center の製品 ID・発行元を環境変数に指定します。

| 環境変数 | 設定する実情報 |
|---|---|
| VIDEO_HOK_STORE_IDENTITY_NAME | Product identity の Package/Identity/Name |
| VIDEO_HOK_STORE_PUBLISHER | Product identity の Package/Identity/Publisher |
| VIDEO_HOK_STORE_PUBLISHER_DISPLAY_NAME | Product identity の発行元表示名 |

    npm run release:store
    npm run verify:store -- -Package dist-store/1.1.2/video-hok-Store-1.1.2-x64.msix
    npm run test:wack -- -PackageFullName <テスト環境でインストールした実パッケージのフルネーム>

ソーススナップショットでのローカル検証は `npm run release:store -- -Candidate` を実行します。出力先は `dist-store-candidate/1.1.2` です。提出用の `npm run release:store` はクリーンな Git チェックアウトから実行します。プライバシーポリシーの公開 HTTPS URL は Partner Center の掲載情報に設定します。

Microsoft の署名前の提出用パッケージとして出力します。ローカルのインストール・WACK 検証は、開発用署名または Store が提供する検証用パッケージを使った専用環境で行います。WACK の結果に加え、WebView2、ローカル保存、インストール・更新・削除を検証します。パッケージ ID の照合、価格・市場・年齢区分、審査・公開は Partner Center で管理します。[掲載原稿](packaging/store/LISTING.md)

Windows の GitHub Actions は PR、main、タグ、手動実行で静的解析と未署名テストセットを検証します。署名鍵の使用と正式公開は Actions の対象外です。

## 利用条件・問い合わせ

プレイリストの「利用条件」から、各資料をアプリ内で読めます。第三者ライセンスの画面では、対応ソースと通知原文の ZIP も保存できます。

- [本体ライセンス](LICENSE) · [利用許諾契約](EULA.txt) · [第三者ライセンス](THIRD_PARTY_NOTICES.md) · [素材の来歴](docs/ASSETS.md)
- [プライバシー（日本語）](docs/PRIVACY.ja.md) · [Privacy Policy (English)](docs/PRIVACY.en.md) · [サポート](docs/SUPPORT.md)
