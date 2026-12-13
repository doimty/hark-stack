#[cfg(target_os = "ios")]
use serde::{Deserialize};
#[cfg(target_os = "ios")]
use tauri::{
  plugin::{Builder, PluginHandle, TauriPlugin},
  AppHandle, Manager, Runtime,
};

#[cfg(target_os = "ios")]
tauri::ios_plugin_binding!(init_plugin_account_session);

#[cfg(target_os = "ios")]
pub struct MobileSessionBridge<R: Runtime>(pub PluginHandle<R>);
#[cfg(target_os = "ios")]
pub fn init<R: Runtime>() -> TauriPlugin<R> {
  Builder::new("account-session")
    .setup(|app, api| {
      #[cfg(target_os = "ios")]
      let handle = api.register_ios_plugin(init_plugin_account_session)?;
      app.manage(MobileSessionBridge(handle));
      Ok(())
    })
    .build()
}

#[cfg(target_os = "ios")]
pub async fn open_external_url(app: &AppHandle, url: &str) -> Result<(), String> {
  let bridge = app.state::<MobileSessionBridge<tauri::Wry>>();
  bridge
    .0
    .run_mobile_plugin_async::<serde_json::Value>(
      "openExternalUrl",
      serde_json::json!({ "url": url }),
    )
    .await
    .map(|_| ())
    .map_err(|e| e.to_string())
}

#[cfg(target_os = "ios")]
#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct MobileWebAuthResponse {
  callback_url: String,
}

#[cfg(target_os = "ios")]
pub async fn authenticate_web_session(
  app: &AppHandle,
  url: &str,
  callback_scheme: &str,
  ephemeral: bool,
) -> Result<String, String> {
  let bridge = app.state::<MobileSessionBridge<tauri::Wry>>();
  let resp: MobileWebAuthResponse = bridge
    .0
    .run_mobile_plugin_async(
      "authenticateWebSession",
      serde_json::json!({
        "url": url,
        "callbackScheme": callback_scheme,
        "ephemeral": ephemeral,
      }),
    )
    .await
    .map_err(|e| e.to_string())?;
  Ok(resp.callback_url)
}

#[cfg(target_os = "ios")]
#[derive(Deserialize)]
struct VaultResult { data: Option<String> }

#[cfg(target_os = "ios")]
pub async fn vault(app: &AppHandle, id: &str, operation: &str, data: Option<&str>) -> Result<Option<String>, String> {
  let bridge = app.state::<MobileSessionBridge<tauri::Wry>>();
  let result: VaultResult = bridge.0.run_mobile_plugin_async(
    "harkVault", serde_json::json!({"id": id, "operation": operation, "data": data}),
  ).await.map_err(|_| "无法访问钥匙串，请解锁设备后重试".to_string())?;
  Ok(result.data)
}

#[cfg(target_os = "ios")]
#[derive(Debug, Deserialize)]
struct WebLoginResponse {
  cookies: String,
}

/// Email login via in-app webview: presents hark.com/login, captures
/// the session cookies after web login, returns the serialized cookie
/// packet (same shape as the OAuth redeem result).
#[cfg(target_os = "ios")]
pub async fn web_login_cookies(app: &AppHandle) -> Result<String, String> {
  let bridge = app.state::<MobileSessionBridge<tauri::Wry>>();
  let resp: WebLoginResponse = bridge
    .0
    .run_mobile_plugin_async("harkWebLogin", serde_json::json!({}))
    .await
    .map_err(|e| e.to_string())?;
  Ok(resp.cookies)
}
