use crate::storage::MediaAttachment;
use base64::Engine as _;
use std::net::{IpAddr, SocketAddr};
use std::sync::RwLock;
use std::time::Duration;

pub const CHROME_UA: &str = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/136.0.0.0 Safari/537.36";

#[derive(Debug, Clone, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DirectUploadAttachment {
  pub name: String,
  pub mime_type: String,
  #[serde(default)]
  pub data_base64: String,
  #[serde(default)]
  pub size: usize,
  #[serde(default, skip_serializing_if = "Option::is_none")]
  pub local_path: Option<String>,
}

#[derive(Debug)]
pub enum ProtocolOutcome<T> {
  Ok(T),
  NeedsAuth(String),
  NeedsApproval {
    partial_text: String,
    thread_url: Option<String>,
    approval: crate::storage::DirectApprovalRequest,
    /// Server id of the partial assistant message, when known.
    server_id: Option<String>,
    /// Server id of the user message that triggered the approval, when known.
    user_server_id: Option<String>,
    /// Transient user-facing notice (e.g. thread switch), view-only.
    notice: Option<String>,
  },
  /// Definitely not accepted by the server (pre-send failure or send 4xx).
  /// Safe to mark the local message failed and retry later.
  Failed(String),
  /// The approval being resolved no longer exists server-side (4xx on
  /// tool-response): expired or handled on another device.
  StaleApproval(String),
  /// Outcome unknown: the request may have been accepted.
  Unavailable(String),
}

#[derive(Debug, Clone)]
pub struct ProtocolReply {
  pub text: String,
  pub media: Vec<MediaAttachment>,
  pub thread_url: Option<String>,
  /// Server id of the assistant reply, when known.
  pub server_id: Option<String>,
  /// Server id of the user message, when observed in the poll snapshot.
  pub user_server_id: Option<String>,
  /// Transient user-facing notice (e.g. thread switch), view-only.
  pub notice: Option<String>,
}

/// User-configured proxy for all Hark API traffic, e.g.
/// `http://127.0.0.1:7890` or `socks5://127.0.0.1:1080`. reqwest's
/// system-proxy support only reads environment variables, which do not
/// exist on iOS, so without this the app always connects directly even
/// when the device network needs a proxy. Clients are built per call, so
/// changing this takes effect immediately, no restart needed.
static PROXY_URL: RwLock<Option<String>> = RwLock::new(None);

pub fn set_proxy_url(url: Option<String>) {
  if let Ok(mut slot) = PROXY_URL.write() {
    *slot = url;
  }
}

pub fn current_proxy_url() -> Option<String> {
  PROXY_URL.read().ok().and_then(|slot| slot.clone())
}

/// Validate a user-entered proxy URL. Empty means direct/system.
/// Returns the normalized URL to persist.
pub fn validate_proxy_url(raw: &str) -> Result<Option<String>, String> {
  let raw = raw.trim();
  if raw.is_empty() {
    return Ok(None);
  }
  let parsed = url::Url::parse(raw)
    .map_err(|_| "代理地址格式不正确，示例：http://127.0.0.1:7890 或 socks5://127.0.0.1:1080".to_string())?;
  if !matches!(parsed.scheme(), "http" | "https" | "socks5" | "socks5h") {
    return Err("代理仅支持 http://、https:// 或 socks5://".into());
  }
  if parsed.host_str().is_none_or(|h| h.is_empty()) {
    return Err("代理地址缺少主机，示例：http://127.0.0.1:7890".into());
  }
  // Building the reqwest Proxy is the real acceptance test.
  reqwest::Proxy::all(parsed.as_str())
    .map_err(|e| format!("代理地址不可用：{}", trim_detail(&e.to_string())))?;
  Ok(Some(parsed.to_string()))
}

fn trim_detail(detail: &str) -> String {
  let detail = detail.trim();
  if detail.chars().count() > 160 {
    let cut: String = detail.chars().take(160).collect();
    format!("{cut}…")
  } else {
    detail.to_string()
  }
}

/// User-facing description of a transport failure, distinguishing the
/// kinds a user can act on: timeout (likely needs a proxy / network
/// unreachable), connect/DNS failure, HTTP status, and everything else.
/// The underlying detail is kept (trimmed) instead of swallowed.
pub fn describe_reqwest_error(e: &reqwest::Error) -> String {
  use std::error::Error as _;
  let mut detail = e.to_string();
  let mut source = e.source();
  while let Some(cause) = source {
    let text = cause.to_string();
    if !text.is_empty() && !detail.contains(&text) {
      detail = format!("{detail}（{text}）");
    }
    source = cause.source();
  }
  let detail = trim_detail(&detail);
  if e.is_timeout() {
    format!("连接超时，Hark 无响应。当前网络可能无法直连，请检查网络或在设置中填写代理（{detail}）")
  } else if e.is_connect() {
    format!("无法连接 Hark（DNS 或连接失败）。当前网络可能无法直连，请检查网络或在设置中填写代理（{detail}）")
  } else if let Some(status) = e.status() {
    format!("Hark 返回 HTTP {}（{detail}）", status.as_u16())
  } else if e.is_decode() || e.is_body() {
    format!("Hark 响应读取失败（{detail}）")
  } else {
    format!("网络请求失败（{detail}）")
  }
}

fn apply_proxy(
  mut builder: reqwest::ClientBuilder,
) -> Result<reqwest::ClientBuilder, String> {
  if let Some(proxy_url) = current_proxy_url() {
    let proxy = reqwest::Proxy::all(proxy_url.as_str())
      .map_err(|e| format!("代理地址不可用：{}", trim_detail(&e.to_string())))?;
    // Explicit user proxy wins over any environment/system proxy.
    builder = builder.no_proxy().proxy(proxy);
  }
  Ok(builder)
}

pub fn build_protocol_http_client(timeout_secs: u64) -> Result<reqwest::Client, String> {
  apply_proxy(reqwest::Client::builder())?
    .https_only(true)
    .user_agent(CHROME_UA)
    .redirect(reqwest::redirect::Policy::none())
    .connect_timeout(Duration::from_secs(10))
    .timeout(Duration::from_secs(timeout_secs))
    .build()
    .map_err(|e| format!("网络初始化失败：{}", describe_reqwest_error(&e)))
}

pub fn is_safe_public_url(raw: &str, require_https: bool) -> bool {
  let Ok(parsed) = url::Url::parse(raw.trim()) else {
    return false;
  };
  let scheme_ok = if require_https {
    parsed.scheme() == "https"
  } else {
    matches!(parsed.scheme(), "http" | "https")
  };
  if !scheme_ok {
    return false;
  }
  match parsed.host() {
    None => false,
    Some(url::Host::Domain(dom)) => {
      let host = dom.trim_end_matches('.').to_ascii_lowercase();
      !host.is_empty() && host != "localhost" && !host.ends_with(".localhost")
    }
    Some(url::Host::Ipv4(ip)) => is_public_media_ip(ip.into()),
    Some(url::Host::Ipv6(ip)) => is_public_media_ip(ip.into()),
  }
}

fn is_public_media_ip(ip: IpAddr) -> bool {
  match ip.to_canonical() {
    IpAddr::V4(ip) => {
      let [first, second, third, _] = ip.octets();
      !ip.is_loopback()
        && !ip.is_private()
        && !ip.is_link_local()
        && !ip.is_documentation()
        && !matches!((first, second, third), (0 | 224..=255, _, _) | (100, 64..=127, _) | (192, 0, 0) | (198, 18 | 19, _))
    }
    IpAddr::V6(ip) => {
      let segments = ip.segments();
      (segments[0] & 0xe000) == 0x2000
        && !matches!((segments[0], segments[1]), (0x2001, 0 | 0x0db8) | (0x2002, _) | (0x3fff, _))
    }
  }
}

struct MediaDnsResolver;
impl reqwest::dns::Resolve for MediaDnsResolver {
  fn resolve(&self, name: reqwest::dns::Name) -> reqwest::dns::Resolving {
    Box::pin(async move {
      let addresses: Vec<SocketAddr> = tokio::net::lookup_host((name.as_str(), 0)).await?
        .filter(|addr| is_public_media_ip(addr.ip())).collect();
      if addresses.is_empty() { return Err(std::io::Error::other("not public").into()); }
      Ok(Box::new(addresses.into_iter()) as reqwest::dns::Addrs)
    })
  }
}

pub async fn fetch_media_response(
  cookie_header: &str,
  media_url: &str,
) -> Option<reqwest::Response> {
  let mut url = url::Url::parse(media_url.trim()).ok()?;
  let deadline = tokio::time::Instant::now() + Duration::from_secs(30);
  let mut send_cookie = !cookie_header.trim().is_empty();
  for _ in 0..=5 {
    if !is_safe_public_url(url.as_str(), true)
      || !url.username().is_empty()
      || url.password().is_some()
    {
      return None;
    }
    let mut builder = reqwest::Client::builder()
      .redirect(reqwest::redirect::Policy::none())
      .user_agent(CHROME_UA)
      .connect_timeout(Duration::from_secs(10))
      .timeout(deadline.checked_duration_since(tokio::time::Instant::now())?);
    builder = match current_proxy_url() {
      // With a user proxy the proxy resolves DNS; the safe-URL check
      // above still applies to every hop.
      Some(proxy_url) => builder.no_proxy().proxy(reqwest::Proxy::all(proxy_url.as_str()).ok()?),
      None => builder.no_proxy().dns_resolver(std::sync::Arc::new(MediaDnsResolver)),
    };
    let client = builder.build().ok()?;
    send_cookie &= url.origin().ascii_serialization() == "https://app.hark.com";
    let mut request = client.get(url.clone());
    if send_cookie {
      request = request.header(reqwest::header::COOKIE, cookie_header);
    }
    let response = request.send().await.ok()?;
    if response.status().is_success() {
      return Some(response);
    }
    if !matches!(response.status().as_u16(), 301 | 302 | 303 | 307 | 308) {
      return None;
    }
    let next = url.join(response.headers().get(reqwest::header::LOCATION)?.to_str().ok()?).ok()?;
    if url.scheme() == "https" && next.scheme() != "https" {
      return None;
    }
    send_cookie &= url.origin() == next.origin();
    url = next;
  }
  None
}

pub async fn read_media_bytes(response: &mut reqwest::Response, max_bytes: usize) -> Option<Vec<u8>> {
  if response.content_length().is_some_and(|length| length > max_bytes as u64) {
    return None;
  }
  let mut bytes = Vec::new();
  while let Some(chunk) = response.chunk().await.ok()? {
    if bytes.len().saturating_add(chunk.len()) > max_bytes {
      return None;
    }
    bytes.extend_from_slice(&chunk);
  }
  (!bytes.is_empty()).then_some(bytes)
}

pub async fn fetch_media_as_data_url(
  cookie_header: &str,
  media_url: &str,
  fallback_mime: &str,
  max_bytes: usize,
) -> Option<String> {
  let mut resp = fetch_media_response(cookie_header, media_url).await?;
  let content_type = resp
    .headers()
    .get(reqwest::header::CONTENT_TYPE)
    .and_then(|v| v.to_str().ok())
    .map(|s| s.split(';').next().unwrap_or(s).trim().to_string())
    .filter(|s| !s.is_empty())
    .unwrap_or_else(|| fallback_mime.to_string());
  let bytes = read_media_bytes(&mut resp, max_bytes).await?;
  let b64 = base64::engine::general_purpose::STANDARD.encode(&bytes);
  Some(format!("data:{content_type};base64,{b64}"))
}

#[cfg(test)]
mod tests {
  use super::*;

  #[test]
  fn proxy_url_validation() {
    assert_eq!(validate_proxy_url("").unwrap(), None);
    assert_eq!(validate_proxy_url("  ").unwrap(), None);
    assert_eq!(
      validate_proxy_url("http://127.0.0.1:7890").unwrap().as_deref(),
      Some("http://127.0.0.1:7890/")
    );
    assert!(validate_proxy_url("socks5://127.0.0.1:1080").unwrap().is_some());
    assert!(validate_proxy_url("socks5://user:pass@proxy.example.com:1080").unwrap().is_some());
    assert!(validate_proxy_url("https://proxy.example.com:8443").unwrap().is_some());
    assert!(validate_proxy_url("127.0.0.1:7890").is_err());
    assert!(validate_proxy_url("ftp://127.0.0.1:21").is_err());
    assert!(validate_proxy_url("http://").is_err());
    assert!(validate_proxy_url("not a url").is_err());
  }

  #[test]
  fn proxy_setting_round_trips() {
    set_proxy_url(Some("http://127.0.0.1:7890/".into()));
    assert_eq!(current_proxy_url().as_deref(), Some("http://127.0.0.1:7890/"));
    // Building a client with the proxy set must succeed.
    assert!(build_protocol_http_client(5).is_ok());
    set_proxy_url(None);
    assert_eq!(current_proxy_url(), None);
    assert!(build_protocol_http_client(5).is_ok());
  }
}
