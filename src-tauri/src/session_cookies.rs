//! Session cookie handling shared by the iOS auth flow and host tests.
//!
//! The vault packet is `{subject, data}` where `data` is a JSON array of
//! cookie objects (`name`/`value`/`domain`/`path`/`secure`/`httpOnly`/
//! optional `sameSite`/`expirationDate`), as produced at redeem time.
//! Renewal merges raw `Set-Cookie` lines captured from later app.hark.com
//! responses into that array; `authorized_header` re-filters it at use time.
use serde_json::Value;
use std::sync::{Arc, Mutex};
use std::time::{SystemTime, UNIX_EPOCH};

/// Raw `Set-Cookie` lines captured from app.hark.com responses during one
/// protocol call. The caller merges them into the vault packet afterwards.
pub type CookieSink = Arc<Mutex<Vec<String>>>;

pub fn new_cookie_sink() -> CookieSink {
  Arc::new(Mutex::new(Vec::new()))
}

pub fn capture_cookies(resp: &reqwest::Response, sink: &Option<CookieSink>) {
  let Some(sink) = sink else { return };
  let lines: Vec<String> = resp
    .headers()
    .get_all(reqwest::header::SET_COOKIE)
    .iter()
    .filter_map(|v| v.to_str().ok().map(ToString::to_string))
    .collect();
  if lines.is_empty() {
    return;
  }
  if let Ok(mut slot) = sink.lock() {
    slot.extend(lines);
  }
}

pub fn drain_cookies(sink: &CookieSink) -> Vec<String> {
  sink
    .lock()
    .map(|mut slot| std::mem::take(&mut *slot))
    .unwrap_or_default()
}

fn now_secs() -> i64 {
  SystemTime::now()
    .duration_since(UNIX_EPOCH)
    .map(|d| d.as_secs() as i64)
    .unwrap_or(0)
}

/// Only accept the current system authorization flow. There is no paste/import path.
pub fn callback(raw: &str, expected: &str) -> Result<(String, Option<String>), String> {
  let err = "授权回调不匹配，请重新登录";
  let uri = url::Url::parse(raw).map_err(|_| err)?;
  if uri.scheme() != "hark-desktop"
    || uri.host_str() != Some("sign-in")
    || !matches!(uri.path(), "" | "/")
    || !uri.username().is_empty()
    || uri.password().is_some()
    || uri.port().is_some()
    || uri.fragment().is_some()
  {
    return Err(err.into());
  }
  let (mut nonce, mut code, mut region) = (None, None, None);
  for (k, v) in uri.query_pairs() {
    let slot = match k.as_ref() {
      "nonce" => &mut nonce,
      "code" => &mut code,
      "region" | "hark_region" => &mut region,
      "error" | "error_description" | "cookie" => return Err(err.into()),
      _ => continue,
    };
    if v.trim().is_empty() || slot.replace(v.into_owned()).is_some() {
      return Err(err.into());
    }
  }
  if nonce.as_deref() != Some(expected) {
    return Err(err.into());
  }
  Ok((code.ok_or(err)?, region))
}

// Only the Hark exchange result is accepted. Filter it again when restoring:
// expiration can elapse between launches. No shared WebKit or OS cookie store.
pub fn authorized_header(raw: &str) -> Result<String, String> {
  authorized_header_at(raw, now_secs() as f64)
}

pub fn authorized_header_at(raw: &str, now: f64) -> Result<String, String> {
  let items: Vec<Value> = serde_json::from_str(raw).map_err(|_| "授权信息无效")?;
  let mut values = std::collections::BTreeMap::new();
  for item in &items {
    let Some(name) = item["name"].as_str() else { continue };
    let Some(value) = item["value"].as_str() else { continue };
    let domain = item["domain"].as_str().unwrap_or("app.hark.com").trim_start_matches('.');
    if !(domain == "hark.com" || domain.ends_with(".hark.com"))
      || !matches!(item["path"].as_str().unwrap_or("/"), "/" | "/api" | "/api/")
      || item["expirationDate"].as_f64().is_some_and(|t| t <= now)
      || name.is_empty()
      || value.is_empty()
      || !name.bytes().all(|b| b.is_ascii_alphanumeric() || b"._-".contains(&b))
      || !value.bytes().all(|b| b.is_ascii_graphic() && b != b';')
    {
      continue;
    }
    values.insert(name, value);
  }
  if values.is_empty() {
    return Err("登录已过期，请重新登录".into());
  }
  Ok(values
    .iter()
    .map(|(n, v)| format!("{n}={v}"))
    .collect::<Vec<_>>()
    .join("; "))
}

fn days_from_civil(y: i64, m: i64, d: i64) -> i64 {
  let y = y - if m <= 2 { 1 } else { 0 };
  let era = if y >= 0 { y } else { y - 399 } / 400;
  let yoe = y - era * 400;
  let doy = (153 * (m + if m > 2 { -3 } else { 9 }) + 2) / 5 + d - 1;
  let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
  era * 146097 + doe - 719468
}

/// Parse an HTTP date (IMF-fixdate, RFC 850, or asctime) to epoch seconds.
/// Used for cookie `Expires` and `Retry-After` date forms.
pub fn parse_http_date_secs(raw: &str) -> Option<i64> {
  const MONTHS: [&str; 12] = [
    "jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec",
  ];
  let mut month: Option<i64> = None;
  let mut time: Option<(i64, i64, i64)> = None;
  let mut numbers: Vec<i64> = Vec::new();
  for token in raw.split(|c: char| c.is_whitespace() || c == ',' || c == '-') {
    let token = token.trim();
    if token.is_empty() {
      continue;
    }
    if token.contains(':') {
      let mut parts = token.split(':');
      let hh: i64 = parts.next()?.parse().ok()?;
      let mm: i64 = parts.next()?.parse().ok()?;
      let ss: i64 = parts.next().and_then(|s| s.parse().ok()).unwrap_or(0);
      if hh > 23 || mm > 59 || ss > 60 {
        return None;
      }
      time = Some((hh, mm, ss));
      continue;
    }
    if let Ok(n) = token.parse::<i64>() {
      numbers.push(n);
      continue;
    }
    let lower = token.to_ascii_lowercase();
    if month.is_none() && lower.len() >= 3 {
      if let Some(idx) = MONTHS.iter().position(|m| lower.starts_with(m)) {
        month = Some(idx as i64 + 1);
      }
    }
  }
  let month = month?;
  let (hh, mm, ss) = time?;
  // All three formats put day before year among the bare numbers.
  let (day, mut year) = (*numbers.first()?, *numbers.get(1)?);
  if !(1..=31).contains(&day) {
    return None;
  }
  if year < 100 {
    year += if year < 70 { 2000 } else { 1900 };
  }
  Some(days_from_civil(year, month, day) * 86400 + hh * 3600 + mm * 60 + ss)
}

/// One parsed `Set-Cookie` line. Syntactic only: domain/path/charset policy
/// is applied by `merge_cookies` and `authorized_header`, not here, so the
/// redeem path keeps its original accept-then-filter behaviour.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ParsedSetCookie {
  pub name: String,
  pub value: String,
  pub domain: String,
  pub path: String,
  pub secure: bool,
  pub http_only: bool,
  pub same_site: Option<String>,
  pub expiration_date: Option<i64>,
  /// `Max-Age<=0`, or `Expires` in the past (when no `Max-Age` is present).
  pub delete: bool,
}

impl ParsedSetCookie {
  pub fn to_value(&self) -> Value {
    let mut obj = serde_json::json!({
      "name": self.name,
      "value": self.value,
      "domain": self.domain,
      "path": self.path,
      "secure": self.secure,
      "httpOnly": self.http_only,
    });
    if let Some(ss) = &self.same_site {
      obj["sameSite"] = Value::String(ss.clone());
    }
    if let Some(exp) = self.expiration_date {
      obj["expirationDate"] = Value::Number(exp.into());
    }
    obj
  }

  fn key(&self) -> (String, String, String) {
    (
      self.name.clone(),
      normalize_domain(&self.domain),
      self.path.clone(),
    )
  }
}

fn normalize_domain(domain: &str) -> String {
  domain.trim().trim_start_matches('.').to_ascii_lowercase()
}

pub fn parse_set_cookie(raw_line: &str, now_secs: i64) -> Option<ParsedSetCookie> {
  let trimmed = raw_line.trim();
  if trimmed.is_empty() {
    return None;
  }
  let mut parts = trimmed.split(';');
  let kv = parts.next().map(str::trim).filter(|s| !s.is_empty())?;
  let (name, value) = kv.split_once('=')?;
  let name = name.trim();
  if name.is_empty() {
    return None;
  }

  let mut domain = "app.hark.com".to_string();
  let mut path = "/".to_string();
  let mut secure = name.starts_with("__Secure-") || name.starts_with("__Host-");
  let mut http_only = false;
  let mut same_site: Option<String> = None;
  let mut max_age: Option<i64> = None;
  let mut expires: Option<i64> = None;

  for attr in parts {
    let attr = attr.trim();
    if attr.is_empty() {
      continue;
    }
    if attr.eq_ignore_ascii_case("secure") {
      secure = true;
      continue;
    }
    if attr.eq_ignore_ascii_case("httponly") {
      http_only = true;
      continue;
    }
    let Some((k, v)) = attr.split_once('=') else {
      continue;
    };
    let k = k.trim();
    let v = v.trim();
    if k.eq_ignore_ascii_case("domain") && !v.is_empty() {
      let clean = v.trim_start_matches('.');
      if !clean.is_empty() {
        domain = if name.starts_with("__Host-") {
          clean.to_string()
        } else {
          format!(".{clean}")
        };
      }
    } else if k.eq_ignore_ascii_case("path") && !v.is_empty() {
      path = v.to_string();
    } else if k.eq_ignore_ascii_case("samesite") && !v.is_empty() {
      same_site = Some(v.to_ascii_lowercase());
    } else if k.eq_ignore_ascii_case("max-age") {
      if let Ok(secs) = v.parse::<i64>() {
        max_age = Some(secs);
      }
    } else if k.eq_ignore_ascii_case("expires") {
      expires = parse_http_date_secs(v);
    }
  }

  // Max-Age takes precedence over Expires (RFC 6265 §5.3).
  let (expiration_date, delete) = match max_age {
    Some(secs) if secs <= 0 => (None, true),
    Some(secs) => (Some(now_secs + secs), false),
    None => match expires {
      Some(exp) if exp <= now_secs => (None, true),
      other => (other, false),
    },
  };

  Some(ParsedSetCookie {
    name: name.to_string(),
    value: value.trim().to_string(),
    domain,
    path,
    secure,
    http_only,
    same_site,
    expiration_date,
    delete,
  })
}

fn stored_key(item: &Value) -> Option<(String, String, String)> {
  let name = item["name"].as_str()?;
  let domain = normalize_domain(item["domain"].as_str().unwrap_or("app.hark.com"));
  let path = item["path"].as_str().unwrap_or("/").to_string();
  Some((name.to_string(), domain, path))
}

/// Merge captured `Set-Cookie` lines into the stored cookie JSON array.
/// Returns the new JSON only when something actually changed, so callers do
/// not rewrite the vault on every poll response. Renewal replaces by
/// name+domain+path; deletion directives remove the matching entry; cookies
/// `authorized_header` would reject (foreign domain, odd path, bad charset)
/// are never stored. Already-expired stored entries are pruned.
pub fn merge_cookies(existing_raw: &str, set_cookie_lines: &[String], now_secs: i64) -> Option<String> {
  let mut items: Vec<Value> = serde_json::from_str(existing_raw).ok()?;
  let mut changed = false;

  let before = items.len();
  items.retain(|item| {
    !item["expirationDate"]
      .as_f64()
      .is_some_and(|t| t <= now_secs as f64)
  });
  changed |= items.len() != before;

  for line in set_cookie_lines {
    let Some(cookie) = parse_set_cookie(line, now_secs) else {
      continue;
    };
    let domain = normalize_domain(&cookie.domain);
    if !(domain == "hark.com" || domain.ends_with(".hark.com"))
      || !matches!(cookie.path.as_str(), "/" | "/api" | "/api/")
      || !cookie
        .name
        .bytes()
        .all(|b| b.is_ascii_alphanumeric() || b"._-".contains(&b))
      || (!cookie.delete
        && (cookie.value.is_empty()
          || !cookie
            .value
            .bytes()
            .all(|b| b.is_ascii_graphic() && b != b';')))
    {
      continue;
    }
    let key = cookie.key();
    let existing_idx = items
      .iter()
      .position(|item| stored_key(item).as_ref() == Some(&key));
    if cookie.delete {
      if let Some(idx) = existing_idx {
        items.remove(idx);
        changed = true;
      }
      continue;
    }
    let value = cookie.to_value();
    match existing_idx {
      Some(idx) => {
        if items[idx] != value {
          items[idx] = value;
          changed = true;
        }
      }
      None => {
        items.push(value);
        changed = true;
      }
    }
  }

  if !changed {
    return None;
  }
  serde_json::to_string(&items).ok()
}

#[cfg(test)]
mod tests {
  use super::*;

  const NOW: i64 = 1_700_000_000;

  fn stored() -> String {
    serde_json::json!([
      {"name":"__Secure-better-auth.session_token","value":"old.sig","domain":".app.hark.com",
       "path":"/","secure":true,"httpOnly":true,"sameSite":"lax","expirationDate":NOW+1000},
      {"name":"other","value":"keep","domain":"app.hark.com","path":"/","secure":true,"httpOnly":false}
    ])
    .to_string()
  }

  #[test]
  fn callback_is_bound_to_one_system_login() {
    let base = "hark-desktop://sign-in?code=sample&nonce=test";
    assert!(callback(base, "test").is_ok());
    assert!(callback(base, "other").is_err());
    for bad in ["&nonce=test", "&error=cancelled", "&code=duplicate", "&cookie=ignored"] {
      assert!(callback(&format!("{base}{bad}"), "test").is_err());
    }
    assert!(callback("hark-desktop://other?code=sample&nonce=test", "test").is_err());
  }

  #[test]
  fn renewal_replaces_value_and_expiry_by_name_domain_path() {
    let merged = merge_cookies(
      &stored(),
      &["__Secure-better-auth.session_token=new.sig; Max-Age=2592000; Domain=app.hark.com; Path=/; HttpOnly; Secure; SameSite=Lax".into()],
      NOW,
    )
    .expect("renewal changes the packet");
    let items: Vec<Value> = serde_json::from_str(&merged).unwrap();
    assert_eq!(items.len(), 2);
    assert_eq!(items[0]["value"], "new.sig");
    assert_eq!(items[0]["expirationDate"], NOW + 2592000);
    assert_eq!(items[1]["value"], "keep");
    let header = authorized_header_at(&merged, NOW as f64).unwrap();
    assert!(header.contains("__Secure-better-auth.session_token=new.sig"));
    assert!(header.contains("other=keep"));
  }

  #[test]
  fn identical_renewal_is_not_a_change() {
    // Same value/attrs as stored, Max-Age landing on the same expiry.
    let line = "__Secure-better-auth.session_token=old.sig; Max-Age=1000; Domain=app.hark.com; Path=/; HttpOnly; Secure; SameSite=Lax";
    assert!(merge_cookies(&stored(), &[line.into()], NOW).is_none());
    assert!(merge_cookies(&stored(), &[], NOW).is_none());
  }

  #[test]
  fn max_age_zero_and_past_expires_delete() {
    let merged = merge_cookies(
      &stored(),
      &["__Secure-better-auth.session_token=; Max-Age=0; Domain=app.hark.com; Path=/".into()],
      NOW,
    )
    .unwrap();
    let items: Vec<Value> = serde_json::from_str(&merged).unwrap();
    assert_eq!(items.len(), 1);
    assert_eq!(items[0]["name"], "other");

    // Thu, 01 Jan 1970 00:00:00 GMT is long past.
    let merged = merge_cookies(
      &stored(),
      &["other=; Expires=Thu, 01 Jan 1970 00:00:00 GMT; Path=/".into()],
      NOW,
    )
    .unwrap();
    let items: Vec<Value> = serde_json::from_str(&merged).unwrap();
    assert_eq!(items.len(), 1);
    assert_eq!(items[0]["name"], "__Secure-better-auth.session_token");
  }

  #[test]
  fn future_expires_sets_expiration_and_max_age_wins() {
    // NOW = 2023-11-14T22:13:20Z; this Expires is 2030-01-01.
    let cookie = parse_set_cookie(
      "a=b; Expires=Tue, 01 Jan 2030 00:00:00 GMT; Path=/",
      NOW,
    )
    .unwrap();
    assert!(!cookie.delete);
    assert_eq!(cookie.expiration_date, Some(1_893_456_000));

    // Past Expires but positive Max-Age: Max-Age wins, cookie lives.
    let cookie = parse_set_cookie(
      "a=b; Expires=Thu, 01 Jan 1970 00:00:00 GMT; Max-Age=60; Path=/",
      NOW,
    )
    .unwrap();
    assert!(!cookie.delete);
    assert_eq!(cookie.expiration_date, Some(NOW + 60));
  }

  #[test]
  fn foreign_domain_and_odd_path_are_never_stored() {
    assert!(merge_cookies(
      &stored(),
      &[
        "evil=1; Domain=example.com; Path=/".into(),
        "evil2=1; Domain=app.hark.com; Path=/admin".into(),
        "bad name=1; Domain=app.hark.com; Path=/".into(),
      ],
      NOW,
    )
    .is_none());
  }

  #[test]
  fn same_name_different_path_is_a_distinct_cookie() {
    let merged = merge_cookies(
      &stored(),
      &["other=api; Domain=app.hark.com; Path=/api".into()],
      NOW,
    )
    .unwrap();
    let items: Vec<Value> = serde_json::from_str(&merged).unwrap();
    assert_eq!(items.len(), 3);
  }

  #[test]
  fn expired_stored_entries_are_pruned_on_merge() {
    let raw = serde_json::json!([
      {"name":"dead","value":"x","domain":".app.hark.com","path":"/","expirationDate":NOW-1},
      {"name":"alive","value":"y","domain":".app.hark.com","path":"/","expirationDate":NOW+100}
    ])
    .to_string();
    let merged = merge_cookies(&raw, &[], NOW).unwrap();
    let items: Vec<Value> = serde_json::from_str(&merged).unwrap();
    assert_eq!(items.len(), 1);
    assert_eq!(items[0]["name"], "alive");
  }

  #[test]
  fn authorized_header_filters_expired_and_foreign() {
    let raw = serde_json::json!([
      {"name":"expired","value":"x","domain":".app.hark.com","path":"/","expirationDate":NOW-1},
      {"name":"foreign","value":"x","domain":".example.com","path":"/"},
      {"name":"oddpath","value":"x","domain":".app.hark.com","path":"/admin"},
      {"name":"good","value":"y","domain":"app.hark.com","path":"/api","expirationDate":NOW+100}
    ])
    .to_string();
    assert_eq!(authorized_header_at(&raw, NOW as f64).unwrap(), "good=y");
    assert!(authorized_header_at("[]", NOW as f64).is_err());
    assert!(authorized_header_at("not json", NOW as f64).is_err());
  }

  #[test]
  fn http_date_formats_parse() {
    // 2015-10-21T07:28:00Z
    assert_eq!(
      parse_http_date_secs("Wed, 21 Oct 2015 07:28:00 GMT"),
      Some(1_445_412_480)
    );
    assert_eq!(
      parse_http_date_secs("Wednesday, 21-Oct-15 07:28:00 GMT"),
      Some(1_445_412_480)
    );
    assert_eq!(
      parse_http_date_secs("Wed Oct 21 07:28:00 2015"),
      Some(1_445_412_480)
    );
    assert_eq!(parse_http_date_secs("garbage"), None);
  }
}
