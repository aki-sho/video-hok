fn main() {
    tauri_build::try_build(tauri_build::Attributes::new().app_manifest(
        tauri_build::AppManifest::new().commands(&[
            "load_config",
            "save_config",
            "load_history",
            "save_progress",
            "clear_history",
        ]),
    ))
    .expect("failed to build Tauri application permissions");
}
