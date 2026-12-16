//! Hark iOS. All privileged work is in the app, never in a remote web page.
mod protocol_client;
mod session_cookies;
mod protocol_hark;
mod storage;
mod jobs;
#[cfg(target_os = "ios")]
mod auth;
#[cfg(target_os = "ios")]
mod commands;

#[cfg(target_os = "ios")]
#[tauri::mobile_entry_point]
pub fn run() {
    use tauri::Manager;
    tauri::Builder::default()
        .plugin(tauri_plugin_account_session::init())
        .setup(|app| {
            let dir = app.path().app_data_dir()?;
            app.manage(commands::ManagerState::new(dir));
            tauri::WebviewWindowBuilder::new(app, "manager", tauri::WebviewUrl::App("index.html".into()))
                .build()?;
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            commands::get_manager_state,
            commands::get_proxy_url,
            commands::set_proxy_url,
            commands::login_hark,
            commands::rename_account,
            commands::remove_account,
            commands::trigger_quota_sync,
            commands::send_direct_message,
            commands::resolve_direct_approval,
            commands::abandon_direct_approval,
            commands::retry_direct_message,
            commands::discard_direct_message,
            commands::sync_direct_chat,
            commands::cancel_direct_message,
            commands::clear_direct_chat,
            commands::open_external_url,
        ])
        .run(tauri::generate_context!())
        .expect("Hark iOS launch failed");
}

#[cfg(not(target_os = "ios"))]
pub fn run() {
    eprintln!("This build targets iOS. Use cargo test --lib for host tests.");
}
