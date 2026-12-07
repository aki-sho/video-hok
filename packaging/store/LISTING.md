# Video HOK — Microsoft Store 掲載原稿

## 日本語

**アプリ名** Video HOK  
**説明** Windows 用のローカルメディアプレイヤー。MP4、WebM、MP3、WAV を開き、最大200件のプレイリストで連続再生できます。中断した場所からの再生、A–B 区間リピート、キーボード操作に対応します。再生位置と設定は端末内に保存されます。メディアの形式・コーデックによっては再生できない場合があります。

**動作環境** Windows x64、Microsoft Edge WebView2 Runtime。公開前にクリーン環境で確認した OS バージョンに合わせて記載を確定します。アプリの操作画面は日本語です。

## English

**App name** Video HOK  
**Description** Play local MP4, WebM, MP3, and WAV files on Windows. Queue up to 200 files, resume from a saved position, repeat a marked A–B range, and control playback with the keyboard. Settings and playback positions stay on your device. Playback support depends on the file and codec. The app interface is in Japanese.

**System requirements** Windows x64 and Microsoft Edge WebView2 Runtime. Finalize OS versions after clean-device testing.

## 申請情報

- プライバシーの公開 URL は発行者が確定します。原稿は `docs/PRIVACY.ja.md` と `docs/PRIVACY.en.md` です。
- [問い合わせ・サポート](https://github.com/aki-sho/video-hok/issues)
- アプリアイコンは `app/icon.png`、MSIX の画像は `packaging/store/assets/` にあります。掲載画像は公開候補の撮影結果と一致させます。
- 審査メモには、サインインが不要なこと、ローカルの素材を開く方法、プレイリスト、履歴消去、A–B リピートの確認手順を記載します。
- Win32 デスクトップアプリとして既存のウィンドウ、WebView2 の起動、システムのファイル選択を利用するため `runFullTrust` を宣言します。管理者としての起動は要求しません。
- カテゴリ、対象市場、年齢区分、価格、製品 ID・発行元の照合は開発者アカウントから確定します。
