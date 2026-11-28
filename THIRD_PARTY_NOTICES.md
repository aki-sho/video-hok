# 第三者ソフトウェアについて

Video HOK は次の第三者ソフトウェアを使用します。GitHub Releases の
`video-hok-1.1.0-third-party-notices.zip` にライセンス原文と対応する
ソースを収録しています。

## Tauri

- 対象: `tauri`, `tauri-build`, `tauri-runtime`, `tauri-utils`, `wry`
- ライセンス: Apache License 2.0 OR MIT License
- プロジェクト: https://github.com/tauri-apps/tauri

## Serde

- 対象: `serde`, `serde_derive`
- ライセンス: Apache License 2.0 OR MIT License
- プロジェクト: https://github.com/serde-rs/serde

## serde_json

- 対象: `serde_json`
- ライセンス: Apache License 2.0 OR MIT License
- プロジェクト: https://github.com/serde-rs/json

## Microsoft Edge WebView2

Video HOK は Microsoft WebView2 SDK 1.0.3650.58 のローダーを静的にリンクします。
配布資料の `distribution/` には、その SDK のライセンスと NOTICE を収録しています。
Windows 側の WebView2 Runtime を使用し、セットアップは必要に応じて
Evergreen WebView2 のブートストラッパーをダウンロードします。
[WebView2 SDK](https://www.nuget.org/packages/Microsoft.Web.WebView2/1.0.3650.58)

## NSIS

Windows x64 セットアップには NSIS 3.11 と Tauri の `nsis_tauri_utils` 0.5.3 が含まれます。
`distribution/` に NSIS の COPYING とプラグインの MIT・Apache-2.0 ライセンスを収録しています。
NSIS の LZMA モジュールは Common Public License 1.0 の対象で、対応する未変更の
NSIS 3.11 ソースは `source/nsis-3.11-src.tar.bz2` にあります。
[NSIS 3.11の公式ソース](https://sourceforge.net/projects/nsis/files/NSIS%203/3.11/nsis-3.11-src.tar.bz2/download) ·
[`nsis_tauri_utils` 0.5.3](https://github.com/tauri-apps/nsis-tauri-utils/tree/nsis_tauri_utils-v0.5.3)

## その他のRust依存パッケージ

配布資料の `rust-dependencies.tsv` に Windows x64 向けの通常依存パッケージの名前、
固定バージョン、ライセンス、入手先を記載しています。`rust/` には各パッケージの
ライセンスと著作権表示を収録しています。パッケージ外の原文は、対応する上流
リポジトリから取得しています。

次の未変更の crates.io ソースアーカイブは Mozilla Public License 2.0 に基づき、
配布資料の `source/` に収録しています。

| パッケージ | バージョン |
| --- | --- |
| cssparser | 0.36.0 |
| cssparser-macros | 0.6.1 |
| dtoa-short | 0.3.5 |
| option-ext | 0.2.0 |
| selectors | 0.36.1 |

## 配布資料を再生成する

PowerShell 7 を使用します。Windows x64 の Cargo 依存パッケージを取得し、
上記の公式 NSIS 3.11 ソースアーカイブを用意してから実行します。

```powershell
cargo fetch --locked --target x86_64-pc-windows-msvc --manifest-path src-tauri/Cargo.toml
./scripts/third-party-notices.ps1 -NsisSourceArchive <nsis-3.11-src.tar.bz2のパス>
```

出力先は `dist-unsigned/notices/` です。
