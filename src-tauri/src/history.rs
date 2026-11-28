use serde::{Deserialize, Serialize};
use std::{
    collections::BTreeMap,
    fs,
    io::{Read, Write},
    path::{Path, PathBuf},
    sync::Mutex,
    time::{SystemTime, UNIX_EPOCH},
};
use tauri::State;

const MAX_HISTORY_BYTES: u64 = 65_536;
const MAX_HISTORY_ENTRIES: usize = 200;

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Progress {
    position: f64,
    duration: f64,
    updated_at: u64,
}

type History = BTreeMap<String, Progress>;

pub struct HistoryStore {
    path: PathBuf,
    lock: Mutex<()>,
}

impl HistoryStore {
    pub fn new(path: PathBuf) -> Self {
        Self {
            path,
            lock: Mutex::new(()),
        }
    }

    fn load(&self) -> Result<History, String> {
        let _guard = self.lock.lock().map_err(|error| error.to_string())?;
        read_history(&self.path)
    }

    fn save(&self, key: String, position: f64, duration: f64) -> Result<(), String> {
        validate_progress(&key, position, duration)?;
        let _guard = self.lock.lock().map_err(|error| error.to_string())?;
        let mut history = read_history(&self.path)?;
        if position < 0.5 || duration - position <= 1.0 {
            history.remove(&key);
        } else {
            let now = SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .map_err(|error| error.to_string())?
                .as_millis() as u64;
            let previous = history
                .values()
                .map(|entry| entry.updated_at)
                .max()
                .unwrap_or(0);
            history.insert(
                key,
                Progress {
                    position,
                    duration,
                    updated_at: now.max(previous.saturating_add(1)),
                },
            );
            if history.len() > MAX_HISTORY_ENTRIES {
                let oldest = history
                    .iter()
                    .min_by_key(|(_, entry)| entry.updated_at)
                    .map(|(key, _)| key.clone())
                    .unwrap();
                history.remove(&oldest);
            }
        }
        write_history(&self.path, &history)
    }

    fn clear(&self) -> Result<(), String> {
        let _guard = self.lock.lock().map_err(|error| error.to_string())?;
        write_history(&self.path, &History::new())
    }
}

fn validate_progress(key: &str, position: f64, duration: f64) -> Result<(), String> {
    if key.len() != 64 || !key.bytes().all(|byte| byte.is_ascii_hexdigit()) {
        return Err("ファイル識別子が不正です".into());
    }
    if !duration.is_finite()
        || duration <= 0.0
        || !position.is_finite()
        || position < 0.0
        || position > duration
    {
        return Err("再生位置が不正です".into());
    }
    Ok(())
}

fn read_history(path: &Path) -> Result<History, String> {
    let file = match fs::File::open(path) {
        Ok(file) => file,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(History::new()),
        Err(error) => return Err(error.to_string()),
    };
    let mut text = String::new();
    file.take(MAX_HISTORY_BYTES + 1)
        .read_to_string(&mut text)
        .map_err(|error| error.to_string())?;
    if text.len() as u64 > MAX_HISTORY_BYTES {
        return Err("再生履歴が大きすぎます".into());
    }
    let history: History = serde_json::from_str(&text).map_err(|error| error.to_string())?;
    if history.len() > MAX_HISTORY_ENTRIES {
        return Err("再生履歴の件数が多すぎます".into());
    }
    for (key, entry) in &history {
        validate_progress(key, entry.position, entry.duration)?;
    }
    Ok(history)
}

fn write_history(path: &Path, history: &History) -> Result<(), String> {
    // The store lock serializes read/modify/write. Replace the complete file so an
    // interrupted save cannot leave half of a JSON document as the active history.
    let temporary = path.with_extension(format!("json.{}.tmp", std::process::id()));
    let result = (|| {
        let text = serde_json::to_vec_pretty(history).map_err(|error| error.to_string())?;
        let mut file = fs::File::create(&temporary).map_err(|error| error.to_string())?;
        file.write_all(&text).map_err(|error| error.to_string())?;
        file.sync_all().map_err(|error| error.to_string())?;
        drop(file);
        fs::rename(&temporary, path).map_err(|error| error.to_string())
    })();
    if result.is_err() {
        let _ = fs::remove_file(&temporary);
    }
    result
}

#[tauri::command]
pub fn load_history(store: State<'_, HistoryStore>) -> Result<History, String> {
    store.load()
}

#[tauri::command]
pub fn save_progress(
    store: State<'_, HistoryStore>,
    key: String,
    position: f64,
    duration: f64,
) -> Result<(), String> {
    store.save(key, position, duration)
}

#[tauri::command]
pub fn clear_history(store: State<'_, HistoryStore>) -> Result<(), String> {
    store.clear()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicUsize, Ordering};
    static NEXT_TEST: AtomicUsize = AtomicUsize::new(0);
    struct Fixture(PathBuf);
    impl Fixture {
        fn new() -> Self {
            let path = std::env::temp_dir().join(format!(
                "video-hok-history-{}-{}",
                std::process::id(),
                NEXT_TEST.fetch_add(1, Ordering::Relaxed)
            ));
            fs::create_dir_all(&path).unwrap();
            Self(path)
        }
        fn store(&self) -> HistoryStore {
            HistoryStore::new(self.0.join("history.json"))
        }
    }
    impl Drop for Fixture {
        fn drop(&mut self) {
            let _ = fs::remove_file(self.0.join("history.json"));
            let _ = fs::remove_file(
                self.0
                    .join(format!("history.json.{}.tmp", std::process::id())),
            );
            let _ = fs::remove_dir(&self.0);
        }
    }
    #[test]
    fn persists_between_store_instances_and_clears_completed_files() {
        let fixture = Fixture::new();
        let key = "a".repeat(64);
        fixture.store().save(key.clone(), 12.5, 60.0).unwrap();
        assert_eq!(fixture.store().load().unwrap()[&key].position, 12.5);
        fixture.store().save(key, 60.0, 60.0).unwrap();
        assert!(fixture.store().load().unwrap().is_empty());
    }
    #[test]
    fn invalid_input_does_not_overwrite_history() {
        let fixture = Fixture::new();
        let store = fixture.store();
        let key = "a".repeat(64);
        store.save(key.clone(), 10.0, 60.0).unwrap();
        for (position, duration) in [
            (f64::NAN, 60.0),
            (1.0, f64::INFINITY),
            (-1.0, 60.0),
            (61.0, 60.0),
            (0.0, 0.0),
        ] {
            assert!(store.save(key.clone(), position, duration).is_err());
        }
        assert!(store.save("../../config.json".into(), 1.0, 60.0).is_err());
        assert_eq!(store.load().unwrap()[&key].position, 10.0);
    }
    #[test]
    fn retains_the_200_most_recent_files() {
        let fixture = Fixture::new();
        let store = fixture.store();
        for index in 0..=MAX_HISTORY_ENTRIES {
            store.save(format!("{index:064x}"), 10.0, 60.0).unwrap();
        }
        let history = store.load().unwrap();
        assert_eq!(history.len(), MAX_HISTORY_ENTRIES);
        assert!(!history.contains_key(&format!("{:064x}", 0)));
        assert!(history.contains_key(&format!("{:064x}", MAX_HISTORY_ENTRIES)));
    }
    #[test]
    fn clear_recovers_a_corrupt_or_oversized_file() {
        let fixture = Fixture::new();
        let store = fixture.store();
        for text in ["{".into(), " ".repeat(MAX_HISTORY_BYTES as usize + 1)] {
            fs::write(&store.path, text).unwrap();
            assert!(store.load().is_err());
            store.clear().unwrap();
            assert!(store.load().unwrap().is_empty());
        }
    }
}
