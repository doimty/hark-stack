const APP_COMMANDS: &[&str] = &[
  "get_manager_state",
  "get_proxy_url",
  "set_proxy_url",
  "login_hark",
  "rename_account",
  "remove_account",
  "trigger_quota_sync",
  "send_direct_message",
  "resolve_direct_approval",
  "abandon_direct_approval",
  "retry_direct_message",
  "discard_direct_message",
  "sync_direct_chat",
  "cancel_direct_message",
  "clear_direct_chat",
  "open_external_url",
];

fn main() {
  let attributes = tauri_build::Attributes::new()
    .app_manifest(tauri_build::AppManifest::new().commands(APP_COMMANDS));
  tauri_build::try_build(attributes).expect("failed to run tauri-build");
}
