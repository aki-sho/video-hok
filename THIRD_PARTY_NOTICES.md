# 第三者ソフトウェアについて

Video HOK の本体には EULA.txt と LICENSE が適用されます。第三者部品には各部品のライセンスが適用され、抵触する範囲ではその条件が優先します。

配布物と同じ版の video-hok-1.1.1-third-party-notices.zip に通知原文・対象ソース・依存関係表を収録しています。セットアップ版と Store 版では legal フォルダ、ポータブル ZIP では同梱ファイル、単体 EXE ではプレイリストの「利用条件」から入手できます。

- Tauri、Wry、Serde などのバージョンと条件は ZIP 内の rust-dependencies.tsv、著作権表示と本文は rust/ を参照してください。
- MPL-2.0 のファイルを含む Rust 依存の対応ソースは source/ にあります。依存一覧の上流リンクからも同じ版を取得できます。受領者は MPL に従って対象ソースを利用できます。
- Microsoft WebView2 SDK 1.0.3650.58 のローダーのライセンス・NOTICE は distribution/ にあります。Runtime 自体は Windows 側の Evergreen Runtime を使用します。
- Windows セットアップには NSIS 3.13 と nsis_tauri_utils 0.6.1 を使用します。distribution/ にライセンスを収録します。NSIS の CPL-1.0 対象 LZMA の対応ソースを含む 3.13 ソースは source/ にあり、[公式配布元](https://sourceforge.net/projects/nsis/files/NSIS%203/3.13/) または [公式ミラーの v313 タグ](https://github.com/nsis-dev/nsis/tree/v313) からも入手できます。プラグインの原文およびソースは [0.6.1 タグ](https://github.com/tauri-apps/nsis-tauri-utils/tree/nsis_tauri_utils-v0.6.1) を参照してください。Store 用 NSIS 非同梱版ではこの installer-only 部分は適用されません。

第三者資料の再生成方法と確認済みの NSIS ソースのハッシュは README を参照してください。旧版の資料は現行版と依存関係が異なるため、各タグの対象版に合わせて提供します。
