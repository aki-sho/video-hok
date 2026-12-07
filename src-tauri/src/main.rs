#![cfg_attr(all(windows, not(debug_assertions)), windows_subsystem = "windows")]

use serde::{Deserialize, Serialize};
use std::{
    env, fs,
    io::Read,
    path::{Path, PathBuf},
    process::ExitCode,
    sync::Mutex,
};
use tauri::{State, WebviewUrl, WebviewWindowBuilder};
mod history;
mod storage;

const DISPLAY_NAME: &str = "Video HOK";
const ENGLISH_NAME: &str = env!("CARGO_PKG_NAME");
const PORTABLE_DATA_SUFFIX: &str = "PortableData";
const PLAYBACK_RATES: [f64; 5] = [0.25, 0.5, 1.0, 1.5, 2.0];
const MAX_CONFIG_BYTES: u64 = 4096;

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(default)]
struct AppConfig {
    volume: f64,
    muted: bool,
    #[serde(rename = "playbackRate")]
    playback_rate: f64,
}

impl AppConfig {
    fn validate(&self) -> Result<(), String> {
        if !self.volume.is_finite() || !(0.0..=1.0).contains(&self.volume) {
            return Err("音量は0から1の有限値で指定してください".to_string());
        }
        if !PLAYBACK_RATES.contains(&self.playback_rate) {
            return Err("対応していない再生速度です".to_string());
        }
        Ok(())
    }
}

impl Default for AppConfig {
    fn default() -> Self {
        Self {
            volume: 0.8,
            muted: false,
            playback_rate: 1.0,
        }
    }
}

#[derive(Debug)]
struct AppPaths {
    root: PathBuf,
    portable: bool,
    config_lock: Mutex<()>,
}

impl AppPaths {
    fn detect() -> Result<Self, String> {
        if cfg!(feature = "portable") {
            let exe = env::current_exe().map_err(|error| error.to_string())?;
            let exe_dir = exe
                .parent()
                .ok_or_else(|| "実行ファイルのフォルダを取得できませんでした".to_string())?;
            return Ok(Self {
                root: exe_dir.join(format!("{ENGLISH_NAME}-{PORTABLE_DATA_SUFFIX}")),
                portable: true,
                config_lock: Mutex::new(()),
            });
        }

        if cfg!(feature = "store") {
            let local = env::var_os("LOCALAPPDATA")
                .ok_or_else(|| "LocalAppDataフォルダを取得できませんでした".to_string())?;
            return Ok(Self {
                root: PathBuf::from(local).join(format!("{ENGLISH_NAME}-Store")),
                portable: false,
                config_lock: Mutex::new(()),
            });
        }
        let app_data = env::var_os("APPDATA")
            .ok_or_else(|| "AppDataフォルダを取得できませんでした".to_string())?;
        Ok(Self {
            root: PathBuf::from(app_data).join(ENGLISH_NAME),
            portable: false,
            config_lock: Mutex::new(()),
        })
    }

    fn prepare(&self) -> Result<(), String> {
        for directory in [
            self.root.clone(),
            self.root.join("data"),
            self.root.join("logs"),
            self.root.join("cache"),
            self.root.join("temp"),
            self.root.join("WebView"),
        ] {
            fs::create_dir_all(directory).map_err(|error| error.to_string())?;
        }
        Ok(())
    }

    fn config_file(&self) -> PathBuf {
        self.root.join("config.json")
    }

    fn webview_data(&self) -> PathBuf {
        self.root.join("WebView")
    }

    fn temp_dir(&self) -> PathBuf {
        self.root.join("temp")
    }
}

fn configure_portable_environment(paths: &AppPaths) {
    if !paths.portable {
        return;
    }

    let temp_dir = paths.temp_dir();
    // This runs before Tauri starts worker threads, so changing process-local
    // temporary-directory variables cannot race with another app thread.
    unsafe {
        env::set_var("TEMP", &temp_dir);
        env::set_var("TMP", &temp_dir);
    }
}

fn write_config(path: &Path, config: &AppConfig) -> Result<(), String> {
    config.validate()?;
    let text = serde_json::to_string_pretty(config).map_err(|error| error.to_string())?;
    storage::replace_file(path, format!("{text}\n").as_bytes()).map_err(|error| error.to_string())
}

#[derive(Serialize)]
struct ConfigLoad {
    config: AppConfig,
    warning: Option<&'static str>,
}

fn config_with_recovery(path: &Path) -> Result<ConfigLoad, String> {
    match read_config(path) {
        Ok(config) => {
            return Ok(ConfigLoad {
                config,
                warning: None,
            })
        }
        Err(error) => {
            let exists = path.try_exists().map_err(|error| error.to_string())?;
            if let Ok(config) = read_config(&path.with_extension("json.bak")) {
                return Ok(ConfigLoad {
                    config,
                    warning: Some("設定を読み込めなかったため、前回のバックアップを使いました。"),
                });
            }
            if exists {
                eprintln!("video-hok settings could not be read: {error}");
                return Ok(ConfigLoad {
                    config: AppConfig::default(),
                    warning: Some(
                        "設定を読み込めません。元のファイルを保持し、既定値で起動しました。",
                    ),
                });
            }
        }
    }
    let config = AppConfig::default();
    write_config(path, &config)?;
    Ok(ConfigLoad {
        config,
        warning: None,
    })
}

#[tauri::command]
fn load_config(paths: State<'_, AppPaths>) -> Result<ConfigLoad, String> {
    let _guard = paths
        .config_lock
        .lock()
        .map_err(|error| error.to_string())?;
    config_with_recovery(&paths.config_file())
}

fn read_config(path: &Path) -> Result<AppConfig, String> {
    let mut text = String::new();
    fs::File::open(path)
        .map_err(|error| error.to_string())?
        .take(MAX_CONFIG_BYTES + 1)
        .read_to_string(&mut text)
        .map_err(|error| error.to_string())?;
    if text.len() as u64 > MAX_CONFIG_BYTES {
        return Err("設定ファイルが大きすぎます".to_string());
    }
    let config: AppConfig = serde_json::from_str(&text).map_err(|error| error.to_string())?;
    config.validate()?;
    Ok(config)
}

#[tauri::command]
fn save_config(paths: State<'_, AppPaths>, config: AppConfig) -> Result<(), String> {
    let _guard = paths
        .config_lock
        .lock()
        .map_err(|error| error.to_string())?;
    save_config_with_backup(&paths.config_file(), &config)
}

fn save_config_with_backup(path: &Path, config: &AppConfig) -> Result<(), String> {
    config.validate()?;
    if path.try_exists().map_err(|error| error.to_string())? {
        match read_config(path) {
            Ok(previous) => write_config(&path.with_extension("json.bak"), &previous)?,
            Err(_) => storage::preserve_original(path).map_err(|error| error.to_string())?,
        }
    }
    write_config(path, config)
}

fn run() -> Result<(), String> {
    let paths = AppPaths::detect()?;
    paths.prepare()?;
    let _profile_lock = storage::lock_profile(&paths.root)?;
    configure_portable_environment(&paths);
    let webview_data = paths.webview_data();
    let history_store = history::HistoryStore::new(paths.root.join("data/playback-history.json"));

    tauri::Builder::default()
        .manage(paths)
        .manage(history_store)
        .setup(move |app| {
            let mut window =
                WebviewWindowBuilder::new(app, "main", WebviewUrl::App("index.html".into()))
                    .title(DISPLAY_NAME)
                    .theme(Some(tauri::Theme::Dark))
                    .inner_size(960.0, 620.0)
                    .min_inner_size(360.0, 420.0)
                    .resizable(true)
                    .disable_drag_drop_handler()
                    .data_directory(webview_data.clone());

            if let Some(icon) = app.default_window_icon() {
                window = window.icon(icon.clone())?;
            }

            window.build()?;
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            load_config,
            save_config,
            history::load_history,
            history::save_progress,
            history::clear_history
        ])
        .run(tauri::generate_context!())
        .map_err(|error| error.to_string())
}

fn main() -> ExitCode {
    match run() {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("video-hok startup failed: {error}");
            show_startup_error(&error);
            ExitCode::FAILURE
        }
    }
}

#[cfg(windows)]
fn show_startup_error(error: &str) {
    use windows_sys::Win32::UI::WindowsAndMessaging::{
        MessageBoxW, MB_ICONERROR, MB_OK, MB_SETFOREGROUND,
    };
    let title: Vec<u16> = "Video HOK".encode_utf16().chain([0]).collect();
    let message: Vec<u16> = format!(
        "Video HOK を起動できませんでした。\n\n{}\n\n再起動しても解消しない場合は、データフォルダの書き込み権限と WebView2 Runtime を確認してください。",
        error.replace('\0', "�")
    )
    .encode_utf16()
    .chain([0])
    .collect();
    // The two buffers remain live and NUL-terminated for the synchronous call.
    unsafe {
        MessageBoxW(
            std::ptr::null_mut(),
            message.as_ptr(),
            title.as_ptr(),
            MB_OK | MB_ICONERROR | MB_SETFOREGROUND,
        );
    }
}

#[cfg(not(windows))]
fn show_startup_error(_error: &str) {}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicUsize, Ordering};
    use tauri::ipc::Origin;

    static NEXT_TEST: AtomicUsize = AtomicUsize::new(0);

    struct TestFile(PathBuf);

    impl TestFile {
        fn new() -> Self {
            let directory = env::temp_dir().join(format!(
                "video-hok-config-{}-{}",
                std::process::id(),
                NEXT_TEST.fetch_add(1, Ordering::Relaxed)
            ));
            fs::create_dir(&directory).unwrap();
            Self(directory.join("config.json"))
        }
    }

    impl Drop for TestFile {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(self.0.parent().unwrap());
        }
    }

    #[test]
    fn accepts_supported_settings_and_volume_boundaries() {
        for volume in [0.0, 0.8, 1.0] {
            for playback_rate in PLAYBACK_RATES {
                assert!(AppConfig {
                    volume,
                    playback_rate,
                    muted: true
                }
                .validate()
                .is_ok());
            }
        }
    }

    #[test]
    fn rejects_invalid_numbers_and_unsupported_playback_rates() {
        for volume in [-0.01, 1.01, f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
            assert!(AppConfig {
                volume,
                ..AppConfig::default()
            }
            .validate()
            .is_err());
        }
        for playback_rate in [0.0, -1.0, 0.75, 3.0, f64::NAN, f64::INFINITY] {
            assert!(AppConfig {
                playback_rate,
                ..AppConfig::default()
            }
            .validate()
            .is_err());
        }
    }

    #[test]
    fn invalid_save_preserves_existing_settings() {
        let file = TestFile::new();
        write_config(&file.0, &AppConfig::default()).unwrap();
        let original = fs::read(&file.0).unwrap();
        assert!(write_config(
            &file.0,
            &AppConfig {
                volume: 5.0,
                ..AppConfig::default()
            }
        )
        .is_err());
        assert_eq!(fs::read(&file.0).unwrap(), original);
    }

    #[test]
    fn rejects_invalid_or_oversized_settings_on_load() {
        let file = TestFile::new();
        for text in [
            r#"{"volume":2}"#.to_string(),
            r#"{"playbackRate":100}"#.to_string(),
            r#"{"muted":"yes"}"#.to_string(),
            "{".to_string(),
            " ".repeat(MAX_CONFIG_BYTES as usize + 1),
        ] {
            fs::write(&file.0, text).unwrap();
            assert!(read_config(&file.0).is_err());
        }
        fs::write(&file.0, "{}").unwrap();
        assert_eq!(read_config(&file.0).unwrap().volume, 0.8);
    }

    #[test]
    fn config_recovers_backup_and_keeps_damaged_original_until_a_user_save() {
        let file = TestFile::new();
        let original = AppConfig {
            volume: 0.25,
            ..AppConfig::default()
        };
        write_config(&file.0, &original).unwrap();
        save_config_with_backup(&file.0, &AppConfig::default()).unwrap();
        fs::write(&file.0, b"{").unwrap();
        let recovered = config_with_recovery(&file.0).unwrap();
        assert_eq!(recovered.config.volume, 0.25);
        assert!(recovered.warning.is_some());
        assert_eq!(fs::read(&file.0).unwrap(), b"{");

        save_config_with_backup(&file.0, &recovered.config).unwrap();
        assert_eq!(read_config(&file.0).unwrap().volume, 0.25);
        let preserved = fs::read_dir(file.0.parent().unwrap())
            .unwrap()
            .map(|entry| entry.unwrap().path())
            .find(|path| {
                path.file_name()
                    .unwrap()
                    .to_string_lossy()
                    .contains(".recovery.")
            })
            .unwrap();
        assert_eq!(fs::read(preserved).unwrap(), b"{");
    }

    #[test]
    fn a_second_instance_cannot_lock_the_same_profile() {
        let file = TestFile::new();
        let root = file.0.parent().unwrap();
        let first = storage::lock_profile(root).unwrap();
        assert!(storage::lock_profile(root).is_err());
        drop(first);
        assert!(storage::lock_profile(root).is_ok());
    }

    #[test]
    fn config_commands_are_local_and_main_window_only() {
        // Use the actual compiled ACL, rather than a separate test policy.
        let mut context: tauri::Context<tauri::Wry> = tauri::generate_context!();
        let authority = context.runtime_authority_mut();
        let remote = Origin::Remote {
            url: "https://example.com".parse().unwrap(),
        };
        for command in [
            "load_config",
            "save_config",
            "load_history",
            "save_progress",
            "clear_history",
        ] {
            assert!(authority
                .resolve_access(command, "main", "main", &Origin::Local)
                .is_some());
            assert!(authority
                .resolve_access(command, "other", "other", &Origin::Local)
                .is_none());
            assert!(authority
                .resolve_access(command, "main", "main", &remote)
                .is_none());
        }
        assert!(authority
            .resolve_access("plugin:fs|read_file", "main", "main", &Origin::Local)
            .is_none());
    }
}
