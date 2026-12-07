use std::{
    fs::{self, File, OpenOptions, TryLockError},
    io::{self, Write},
    path::{Path, PathBuf},
    sync::atomic::{AtomicU64, Ordering},
    time::{SystemTime, UNIX_EPOCH},
};

pub fn lock_profile(root: &Path) -> Result<File, String> {
    // Keep the file on disk. Removing it after unlocking can race with another launch.
    let file = OpenOptions::new()
        .read(true)
        .write(true)
        .create(true)
        .truncate(false)
        .open(root.join(".instance.lock"))
        .map_err(|error| error.to_string())?;
    file.try_lock().map_err(|error| match error {
        TryLockError::WouldBlock => {
            "同じデータフォルダで Video HOK が起動しています。先に開いている画面をご利用ください。"
                .to_string()
        }
        TryLockError::Error(error) => error.to_string(),
    })?;
    Ok(file)
}

fn unique_sibling(path: &Path, kind: &str) -> PathBuf {
    static SEQUENCE: AtomicU64 = AtomicU64::new(0);
    let time = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_nanos();
    let sequence = SEQUENCE.fetch_add(1, Ordering::Relaxed);
    let mut name = path.file_name().unwrap_or_default().to_os_string();
    name.push(format!(".{kind}.{time}.{}.{sequence}", std::process::id()));
    path.with_file_name(name)
}

pub fn replace_file(path: &Path, bytes: &[u8]) -> io::Result<()> {
    let pending = unique_sibling(path, "tmp");
    let mut file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&pending)?;
    let result = file.write_all(bytes).and_then(|_| file.sync_all());
    drop(file);
    let result = result.and_then(|_| fs::rename(&pending, path));
    if result.is_err() {
        let _ = fs::remove_file(&pending);
    }
    result
}

pub fn preserve_original(path: &Path) -> io::Result<()> {
    let archive = unique_sibling(path, "recovery");
    let mut old = File::open(path)?;
    let mut copy = OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&archive)?;
    let result = io::copy(&mut old, &mut copy).and_then(|_| copy.sync_all());
    drop(copy);
    if result.is_err() {
        let _ = fs::remove_file(&archive);
    }
    result
}
