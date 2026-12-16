use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct QuotaDetail {
  #[serde(default)]
  pub plan_label: String,
  #[serde(default)]
  pub plan_value: String,
  #[serde(default)]
  pub plan_subtext: Option<String>,
  #[serde(default)]
  pub plan_used_percent: Option<u8>,
  #[serde(default)]
  pub extra_label: Option<String>,
  #[serde(default)]
  pub extra_value: Option<String>,
  #[serde(default)]
  pub extra_subtext: Option<String>,
  #[serde(default)]
  pub extra_used_percent: Option<u8>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MediaAttachment {
  pub kind: String,
  pub url: String,
  #[serde(default, skip_serializing_if = "Option::is_none")]
  pub mime_type: Option<String>,
  #[serde(default, skip_serializing_if = "Option::is_none")]
  pub name: Option<String>,
  #[serde(default, skip_serializing_if = "Option::is_none")]
  pub local_path: Option<String>,
  #[serde(default, skip_serializing_if = "Option::is_none")]
  pub text_preview: Option<String>,
  #[serde(default, skip_serializing_if = "Option::is_none")]
  pub size_bytes: Option<u64>,
  #[serde(default, skip_serializing_if = "Option::is_none")]
  pub sync_blob_sha256: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DirectApprovalOption {
  pub label: String,
  pub decision: String,
  #[serde(default)]
  pub destructive: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DirectApprovalRequest {
  pub provider: String,
  pub approval_id: String,
  #[serde(default, skip_serializing_if = "Option::is_none")]
  pub conversation_id: Option<String>,
  #[serde(default, skip_serializing_if = "Option::is_none")]
  pub dispatch_id: Option<String>,
  #[serde(default, skip_serializing_if = "Option::is_none")]
  pub display_hint: Option<String>,
  #[serde(default, skip_serializing_if = "Option::is_none")]
  pub message_revision: Option<i64>,
  #[serde(default, skip_serializing_if = "Option::is_none")]
  pub allow_always_scope: Option<String>,
  #[serde(default, skip_serializing_if = "Option::is_none")]
  pub input_mode: Option<String>,
  #[serde(default, skip_serializing_if = "Option::is_none")]
  pub input_placeholder: Option<String>,
  pub summary: String,
  #[serde(default)]
  pub options: Vec<DirectApprovalOption>,
}


// Hark's private state never replaces the multi-provider account database.
use std::{collections::HashSet, fs, path::{Path, PathBuf}, sync::Mutex, time::{SystemTime, UNIX_EPOCH}};
use serde_json::{json, Value};
use uuid::Uuid;


#[derive(Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Message {
  pub role: String,
  pub content: String,
  pub created_at_ms: u64,
  #[serde(default, skip_serializing_if="Vec::is_empty")]
  pub media: Vec<MediaAttachment>,
  /// Client-generated id for user messages; also the send idempotency key.
  #[serde(default, skip_serializing_if="Option::is_none")]
  pub client_id: Option<String>,
  /// pending | sent | synced | failed | unknown. Absent on pre-state records.
  #[serde(default, skip_serializing_if="Option::is_none")]
  pub state: Option<String>,
  /// Server message id once known (assistant replies, synced user messages).
  #[serde(default, skip_serializing_if="Option::is_none")]
  pub server_id: Option<String>,
  /// Storage-only clean user text for retry. `content` carries the display
  /// form including "[附件：…]" label lines; this never crosses IPC.
  #[serde(default, skip_serializing_if="Option::is_none")]
  pub retry_text: Option<String>,
}
impl Message {
  pub fn new(role: &str, content: String, media: Vec<MediaAttachment>) -> Self {
    let now = SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default();
    Self {
      role: role.into(),
      content,
      created_at_ms: now.as_millis() as u64,
      media,
      client_id: None,
      // Assistant messages are only ever created from server payloads.
      state: (role == "assistant").then(|| "synced".to_string()),
      server_id: None,
      retry_text: None,
    }
  }
  /// A user message persisted before the network send starts.
  pub fn pending_user(client_id: String, content: String, retry_text: String) -> Self {
    let mut message = Self::new("user", content, vec![]);
    message.client_id = Some(client_id);
    message.state = Some("pending".to_string());
    message.retry_text = Some(retry_text);
    message
  }
  /// IPC projection: everything except the storage-only retry text.
  pub fn view(&self) -> Value {
    let mut out = json!({"role":self.role,"content":self.content,"createdAtMs":self.created_at_ms});
    if !self.media.is_empty() { out["media"] = json!(self.media); }
    if let Some(client_id) = &self.client_id { out["clientId"] = json!(client_id); }
    // Assistant records predating the state field also came from the server.
    let state = self.state.as_deref()
      .or_else(|| (self.role == "assistant").then_some("synced"));
    if let Some(state) = state { out["state"] = json!(state); }
    if let Some(server_id) = &self.server_id { out["serverId"] = json!(server_id); }
    out
  }
  pub fn is_user_state(&self, states: &[&str]) -> bool {
    self.role == "user" && self.state.as_deref().is_some_and(|s| states.contains(&s))
  }
}

/// One message from a server conversation snapshot, in server order.
#[derive(Debug, Clone)]
pub struct ServerChatMessage {
  pub server_id: String,
  pub role: String,
  pub content: String,
  pub media: Vec<MediaAttachment>,
}

fn same_text(a: &str, b: &str) -> bool {
  a.trim() == b.trim()
}

/// Merge a server snapshot into local history. Returns how many assistant
/// messages were appended. Never duplicates: assistant messages match by
/// serverId, falling back to adopting an unmatched local copy with identical
/// content; user messages are never appended, only marked synced when the
/// snapshot proves the server has them. Matching is one-to-one in order, so
/// repeated identical texts pair up oldest-first. A `failed` user message is
/// consumed by a content match but never resurrected to synced — it was
/// definitely not accepted, so an identical server text belongs to another
/// send (retry with the same idempotency key is the safe path).
pub fn merge_server_snapshot(messages: &mut Vec<Message>, snapshot: &[ServerChatMessage]) -> usize {
  let mut matched: HashSet<usize> = HashSet::new();
  let mut appended = 0;
  for server in snapshot {
    if server.role == "user" {
      let by_id = messages.iter().enumerate()
        .find(|(i, m)| !matched.contains(i) && m.role == "user"
          && (m.server_id.as_deref() == Some(server.server_id.as_str())
            || m.client_id.as_deref() == Some(server.server_id.as_str())))
        .map(|(i, _)| i);
      let idx = by_id.or_else(|| messages.iter().enumerate()
        .find(|(i, m)| !matched.contains(i) && m.role == "user"
          && (same_text(&m.content, &server.content)
            || m.retry_text.as_deref().is_some_and(|t| same_text(t, &server.content))))
        .map(|(i, _)| i));
      if let Some(i) = idx {
        matched.insert(i);
        let local = &mut messages[i];
        if local.is_user_state(&["pending", "unknown", "sent"]) {
          local.state = Some("synced".to_string());
        }
        if local.server_id.is_none() {
          local.server_id = Some(server.server_id.clone());
        }
      }
    } else if server.role == "assistant" {
      let by_id = messages.iter().enumerate()
        .find(|(i, m)| !matched.contains(i) && m.role == "assistant"
          && m.server_id.as_deref() == Some(server.server_id.as_str()))
        .map(|(i, _)| i);
      let idx = by_id.or_else(|| messages.iter().enumerate()
        .find(|(i, m)| !matched.contains(i) && m.role == "assistant"
          && m.server_id.is_none() && !server.content.trim().is_empty()
          && same_text(&m.content, &server.content))
        .map(|(i, _)| i));
      match idx {
        Some(i) => {
          matched.insert(i);
          messages[i].state = Some("synced".to_string());
          if messages[i].server_id.is_none() {
            messages[i].server_id = Some(server.server_id.clone());
          }
        }
        None => {
          if server.content.trim().is_empty() && server.media.is_empty() {
            continue;
          }
          let mut message = Message::new("assistant", server.content.clone(), server.media.clone());
          message.server_id = Some(server.server_id.clone());
          messages.push(message);
          matched.insert(messages.len() - 1);
          appended += 1;
        }
      }
    }
  }
  appended
}

pub fn find_retryable<'a>(messages: &'a [Message], client_id: &str) -> Result<&'a Message, String> {
  let message = messages.iter()
    .find(|m| m.client_id.as_deref() == Some(client_id))
    .ok_or("消息不存在")?;
  if !message.is_user_state(&["failed", "unknown", "pending"]) {
    return Err("这条消息不能重试".into());
  }
  Ok(message)
}

pub fn discard_message(messages: &mut Vec<Message>, client_id: &str) -> Result<(), String> {
  let idx = messages.iter()
    .position(|m| m.client_id.as_deref() == Some(client_id))
    .ok_or("消息不存在")?;
  // `sent` means an approval is (or was) in flight server-side; abandoning
  // the approval first moves it to `unknown`, after which discard is safe.
  if !messages[idx].is_user_state(&["pending", "failed", "unknown"]) {
    return Err("这条消息不能删除".into());
  }
  messages.remove(idx);
  Ok(())
}

pub fn set_message_state(messages: &mut [Message], client_id: &str, state: &str) {
  for message in messages.iter_mut() {
    if message.client_id.as_deref() == Some(client_id) {
      message.state = Some(state.to_string());
    }
  }
}

pub fn transition_user_state(messages: &mut [Message], from: &str, to: &str) {
  for message in messages.iter_mut() {
    if message.is_user_state(&[from]) {
      message.state = Some(to.to_string());
    }
  }
}

/// Remove trailing "[附件：name]" display label lines, recovering the typed
/// text for records that predate the storage-only retry text.
pub fn strip_attachment_labels(content: &str) -> String {
  let mut text = content;
  loop {
    let (head, tail) = match text.rfind('\n') {
      Some(pos) => (&text[..pos], &text[pos + 1..]),
      None => ("", text),
    };
    if tail.starts_with("[附件：") && tail.ends_with(']') {
      text = head;
    } else {
      break;
    }
  }
  text.trim_end_matches('\n').to_string()
}

#[derive(Clone, Serialize, Deserialize)]
#[serde(rename_all="camelCase")]
pub struct Account {
  pub id: String,
  pub alias: String,
  pub email: String,
  pub subject: String,
  pub expired: bool,
  pub quota: Option<QuotaDetail>,
  pub messages: Vec<Message>,
  pub thread_url: Option<String>,
  pub approval: Option<DirectApprovalRequest>,
}
impl Account {
  // Only the UI projection crosses IPC. Neither the authorization response nor
  // opaque approval values, thread bindings or the account subject go to JS.
  pub fn view(&self) -> Value {
    self.view_with_notice(None)
  }
  /// `notice` is transient: it appears only in the response that produced it
  /// and is never persisted.
  pub fn view_with_notice(&self, notice: Option<&str>) -> Value {
    let prompt = self.approval.as_ref().map(|a| json!({
      "summary":a.summary, "options":a.options.iter().map(|o| json!({
        "label":o.label, "destructive":o.destructive
      })).collect::<Vec<_>>()
    }));
    let messages: Vec<Value> = self.messages.iter().map(Message::view).collect();
    let mut out = json!({"id":self.id,"alias":self.alias,"email":self.email,"expired":self.expired,
      "quota":self.quota,"legacy":false,"messages":messages,"approval":prompt});
    if let Some(notice) = notice.filter(|n| !n.is_empty()) {
      out["notice"] = json!(notice);
    }
    out
  }
}

/// hark-v1.json predates the field (implicit version 1, read as 0). Version 2
/// adds message clientId/state/serverId. Migration is just stamping the
/// current version on save; old records load via serde defaults, so it is
/// idempotent and the legacy accounts.json archive is never rewritten.
const CURRENT_SCHEMA_VERSION: u32 = 2;

#[derive(Default,Serialize,Deserialize,Clone)]
#[serde(rename_all="camelCase")]
struct Data {
  #[serde(default)]
  schema_version: u32,
  accounts: Vec<Account>,
  // A deletion is durably marked before the Keychain operation. Retry on next launch.
  deleting: Vec<String>,
  /// Optional user proxy for Hark API traffic (http/https/socks5 URL).
  /// Absent/empty = direct connection.
  #[serde(default, skip_serializing_if = "Option::is_none")]
  proxy_url: Option<String>,
}

pub struct Store {
  file: PathBuf,
  state: Mutex<Data>,
  archive: Vec<Value>,
}

fn load_legacy(file: &Path) -> Vec<Value> {
  let Ok(bytes) = fs::read(file) else { return vec![] };
  let Ok(v) = serde_json::from_slice::<Value>(&bytes) else { return vec![] };
  let mut seen = HashSet::new();
  let mut result = vec![];
  for account in v["accounts"].as_array().into_iter().flatten() {
    if account["providerId"] != "hark" { continue; }
    let Some(id) = account["uuid"].as_str().and_then(|s| Uuid::parse_str(s).ok()) else { continue };
    if !seen.insert(id) { continue; }
    let mut messages = Vec::new();
    for chat in v["cueDirectChats"].as_array().into_iter().flatten() {
      if chat["providerId"] != "hark" || chat["accountUuid"].as_str().and_then(|s| Uuid::parse_str(s).ok()) != Some(id) { continue; }
      for msg in chat["messages"].as_array().into_iter().flatten() {
        let Some(text) = msg["content"].as_str().filter(|s| !s.is_empty()) else { continue };
        let role = match msg["role"].as_str() {
          Some("user") => "user", Some("assistant") | Some("member") => "assistant", _ => continue,
        };
        messages.push(json!({"role":role,"content":text,"createdAtMs":msg["createdAtMs"].as_u64().unwrap_or(0)}));
      }
    }
    result.push(json!({"id":format!("archive:{id}"),"alias":account["alias"].as_str().unwrap_or("Hark"),
      "legacy":true,"expired":false,"messages":messages}));
  }
  result
}

impl Store {
  pub fn open(dir: &Path) -> Result<Self, String> {
    let file = dir.join("hark-v1.json");
    let data: Data = match fs::read(&file) {
      Ok(raw) => serde_json::from_slice(&raw).map_err(|_| "本地数据损坏，未覆盖原文件")?,
      Err(e) if e.kind()==std::io::ErrorKind::NotFound => Data::default(),
      Err(_) => return Err("无法读取本地数据，请解锁后重试".into()),
    };
    let mut seen = HashSet::new();
    for id in data.accounts.iter().map(|a| &a.id).chain(data.deleting.iter()) {
      if !Uuid::parse_str(id).is_ok_and(|u| u.to_string() == *id) || !seen.insert(id) {
        return Err("账号标识损坏，未覆盖原文件".into());
      }
    }
    Ok(Self {file, state: Mutex::new(data), archive: load_legacy(&dir.join("accounts.json"))})
  }
  fn read(&self) -> Result<std::sync::MutexGuard<'_, Data>, String> {
    self.state.lock().map_err(|_| "请重启应用".to_string())
  }
  pub fn list(&self) -> Result<Vec<Value>,String> {
    Ok(self.read()?.accounts.iter().map(Account::view).chain(self.archive.iter().cloned()).collect())
  }
  pub fn get(&self,id:&str) -> Result<Account,String> {
    self.read()?.accounts.iter().find(|a| a.id==id).cloned().ok_or_else(|| "账号不存在或为只读记录".into())
  }
  pub fn pending(&self) -> Result<Vec<String>,String> { Ok(self.read()?.deleting.clone()) }

  fn change(&self, f: impl FnOnce(&mut Data)->Result<(),String>) -> Result<(),String> {
    use std::io::Write;
    let mut guard=self.read()?;
    let mut next=guard.clone();
    f(&mut next)?;
    next.schema_version = CURRENT_SCHEMA_VERSION;
    let temp=self.file.with_extension("tmp");
    let persist=|| -> std::io::Result<()> {
      fs::create_dir_all(self.file.parent().unwrap())?;
      let mut file=fs::File::create(&temp)?;
      let bytes=serde_json::to_vec(&next)?;
      file.write_all(&bytes)?;
      file.sync_all()?;
      fs::rename(&temp,&self.file)
    };
    if persist().is_err() {
      let _=fs::remove_file(&temp);
      return Err("保存失败，请检查剩余空间后重试".into());
    }
    *guard=next;
    Ok(())
  }
  pub fn insert(&self,account:Account)->Result<(),String>{
    self.change(|data| {
      if data.accounts.iter().any(|a| a.subject==account.subject || a.id==account.id) {
        return Err("这个账号已经存在，请在原账号中重新登录".into());
      }
      data.accounts.push(account);
      Ok(())
    })
  }
  pub fn update(&self,id:&str, f: impl FnOnce(&mut Account))->Result<Value,String>{
    self.update_noticed(id, |a| { f(a); None })
  }
  /// Like `update`, but the closure may return a transient notice that is
  /// included in this response's view only.
  pub fn update_noticed(&self,id:&str, f: impl FnOnce(&mut Account)->Option<String>)->Result<Value,String>{
    let mut out=Value::Null;
    self.change(|data| {
      let a=data.accounts.iter_mut().find(|a| a.id==id).ok_or("账号已经移除")?;
      let notice=f(a);
      out=a.view_with_notice(notice.as_deref());
      Ok(())
    })?;
    Ok(out)
  }
  pub fn retire(&self,id:&str) -> Result<(),String> {
    self.change(|data| {
      let i=data.accounts.iter().position(|a| a.id==id).ok_or("只能移除有效账号")?;
      data.accounts.remove(i);
      data.deleting.push(id.to_owned());
      Ok(())
    })
  }
  pub fn forget(&self,id:&str) -> Result<(),String> {
    self.change(|data| {data.deleting.retain(|v|v!=id);Ok(())})
  }
  pub fn proxy_url(&self) -> Result<Option<String>,String> {
    Ok(self.read()?.proxy_url.clone())
  }
  pub fn set_proxy_url(&self,url:Option<String>) -> Result<(),String> {
    self.change(|data| {data.proxy_url=url;Ok(())})
  }
}

#[cfg(test)]
mod tests {
  use super::*;
  #[test]
  fn archive_is_hark_only_projected_and_never_rewritten(){
    let path=std::env::temp_dir().join(Uuid::new_v4().to_string());
    fs::create_dir(&path).unwrap();
    let uuid=Uuid::new_v4().to_string();
    let old=json!({"accounts":[{"providerId":"hark","uuid":uuid,"alias":"A"},{"providerId":"other","uuid":uuid,"alias":"irrelevant"}],
      "cueDirectChats":[{"accountUuid":uuid,"providerId":"hark","messages":[{"content":"ok","role":"user"}]},
        {"accountUuid":uuid,"providerId":"other","messages":[{"content":"irrelevant","role":"user"}]}]}).to_string();
    fs::write(path.join("accounts.json"),&old).unwrap();
    let store=Store::open(&path).unwrap();
    let list=store.list().unwrap();
    assert_eq!(list.len(),1);
    assert_eq!(list[0]["messages"][0]["content"],"ok");
    assert!(!json!(list).to_string().contains("irrelevant"));
    assert!(store.retire(list[0]["id"].as_str().unwrap()).is_err());
    let acc=Account{id:uuid.clone(),alias:"B".into(),subject:"private-id".into(),email:"".into(),quota:None,thread_url:None,approval:None,expired:false,messages:vec![]};
    store.insert(acc.clone()).unwrap();
    assert!(store.insert(acc).is_err());
    assert!(!json!(store.list().unwrap()).to_string().contains("private-id"));
    store.retire(&uuid).unwrap();
    assert_eq!(Store::open(&path).unwrap().pending().unwrap(),vec![uuid]);
    assert_eq!(fs::read_to_string(path.join("accounts.json")).unwrap(),old);
    fs::write(path.join("hark-v1.json"),"{").unwrap();
    assert!(Store::open(&path).is_err());
    fs::remove_dir_all(&path).unwrap();
  }

  fn server(id:&str, role:&str, content:&str) -> ServerChatMessage {
    ServerChatMessage { server_id:id.into(), role:role.into(), content:content.into(), media:vec![] }
  }

  #[test]
  fn message_state_round_trip_and_old_records_load() {
    let pending = Message::pending_user("cid-1".into(), "你好\n[附件：a.png]".into(), "你好".into());
    let raw = serde_json::to_string(&pending).unwrap();
    let back: Message = serde_json::from_str(&raw).unwrap();
    assert_eq!(back.client_id.as_deref(), Some("cid-1"));
    assert_eq!(back.state.as_deref(), Some("pending"));
    assert_eq!(back.retry_text.as_deref(), Some("你好"));
    // The retry text is storage-only; the view carries the contract fields.
    let view = pending.view();
    assert_eq!(view["clientId"], "cid-1");
    assert_eq!(view["state"], "pending");
    assert!(view.get("retryText").is_none());
    assert!(view.get("serverId").is_none());

    // Pre-state records deserialize with the new fields absent.
    let old: Message = serde_json::from_str(
      r#"{"role":"assistant","content":"hi","createdAtMs":1}"#).unwrap();
    assert!(old.client_id.is_none() && old.state.is_none() && old.server_id.is_none());
    assert_eq!(old.view()["state"], "synced");
    let old_user: Message = serde_json::from_str(
      r#"{"role":"user","content":"hi","createdAtMs":1}"#).unwrap();
    assert!(old_user.view().get("state").is_none());
  }

  #[test]
  fn schema_version_defaults_for_old_files_and_stamps_on_save() {
    let path=std::env::temp_dir().join(Uuid::new_v4().to_string());
    fs::create_dir(&path).unwrap();
    let uuid=Uuid::new_v4().to_string();
    // Old file: no schemaVersion, message without state fields.
    let old=json!({"accounts":[{"id":uuid,"alias":"B","email":"","subject":"s","expired":false,
      "quota":null,"messages":[{"role":"user","content":"hi","createdAtMs":1}],
      "threadUrl":null,"approval":null}],"deleting":[]}).to_string();
    fs::write(path.join("hark-v1.json"),&old).unwrap();
    let store=Store::open(&path).unwrap();
    assert_eq!(store.list().unwrap()[0]["messages"][0]["content"],"hi");
    store.update(&uuid,|a|a.alias="C".into()).unwrap();
    let saved:Value=serde_json::from_str(&fs::read_to_string(path.join("hark-v1.json")).unwrap()).unwrap();
    assert_eq!(saved["schemaVersion"],CURRENT_SCHEMA_VERSION);
    // Idempotent: reopening and saving again keeps the same version.
    let store=Store::open(&path).unwrap();
    store.update(&uuid,|a|a.alias="D".into()).unwrap();
    let saved:Value=serde_json::from_str(&fs::read_to_string(path.join("hark-v1.json")).unwrap()).unwrap();
    assert_eq!(saved["schemaVersion"],CURRENT_SCHEMA_VERSION);
    fs::remove_dir_all(&path).unwrap();
  }

  #[test]
  fn retry_and_discard_selection() {
    let mut messages = vec![
      Message::pending_user("a".into(), "one".into(), "one".into()),
      Message::pending_user("b".into(), "two".into(), "two".into()),
      Message::new("assistant", "reply".into(), vec![]),
    ];
    set_message_state(&mut messages, "a", "failed");
    set_message_state(&mut messages, "b", "synced");
    assert!(find_retryable(&messages, "a").is_ok());
    assert!(find_retryable(&messages, "b").is_err());
    assert!(find_retryable(&messages, "missing").is_err());
    assert!(discard_message(&mut messages, "b").is_err());
    discard_message(&mut messages, "a").unwrap();
    assert_eq!(messages.len(), 2);
    // sent (approval in flight) can neither retry nor discard.
    set_message_state(&mut messages, "b", "sent");
    assert!(find_retryable(&messages, "b").is_err());
    assert!(discard_message(&mut messages, "b").is_err());
    transition_user_state(&mut messages, "sent", "unknown");
    assert!(find_retryable(&messages, "b").is_ok());
    assert_eq!(strip_attachment_labels("看图\n[附件：a.png]\n[附件：b.pdf]"), "看图");
    assert_eq!(strip_attachment_labels("\n[附件：a.png]"), "");
    assert_eq!(strip_attachment_labels("纯文本"), "纯文本");
  }

  #[test]
  fn snapshot_merge_appends_marks_and_never_duplicates() {
    let mut messages = vec![
      Message::new("user", "旧问题".into(), vec![]),
      Message::new("assistant", "旧回复".into(), vec![]),
      Message::pending_user("c1".into(), "新问题\n[附件：a.png]".into(), "新问题".into()),
    ];
    set_message_state(&mut messages, "c1", "unknown");
    let snapshot = vec![
      server("s1", "user", "旧问题"),
      server("s2", "assistant", "旧回复"),
      server("s3", "user", "新问题"),
      server("s4", "assistant", "新回复"),
    ];
    assert_eq!(merge_server_snapshot(&mut messages, &snapshot), 1);
    assert_eq!(messages.len(), 4);
    assert_eq!(messages[1].server_id.as_deref(), Some("s2")); // adopted by content
    assert_eq!(messages[2].state.as_deref(), Some("synced")); // matched via retry text
    assert_eq!(messages[2].server_id.as_deref(), Some("s3"));
    assert_eq!(messages[3].content, "新回复");
    assert_eq!(messages[3].state.as_deref(), Some("synced"));
    assert_eq!(messages[3].server_id.as_deref(), Some("s4"));
    // Second merge of the same snapshot is a no-op.
    assert_eq!(merge_server_snapshot(&mut messages, &snapshot), 0);
    assert_eq!(messages.len(), 4);
  }

  #[test]
  fn snapshot_merge_pairs_identical_texts_oldest_first() {
    let mut messages = vec![
      Message::new("user", "hi".into(), vec![]),
      Message::pending_user("c1".into(), "hi".into(), "hi".into()),
    ];
    // Snapshot with a single "hi" pairs with the old synced copy; the
    // pending one is not falsely marked.
    merge_server_snapshot(&mut messages, &[server("s1", "user", "hi")]);
    assert_eq!(messages[1].state.as_deref(), Some("pending"));
    // With both present, the pending one syncs.
    merge_server_snapshot(&mut messages, &[
      server("s1", "user", "hi"),
      server("s2", "user", "hi"),
    ]);
    assert_eq!(messages[1].state.as_deref(), Some("synced"));
    assert_eq!(messages[1].server_id.as_deref(), Some("s2"));
  }

  #[test]
  fn snapshot_merge_never_resurrects_failed() {
    let mut messages = vec![
      Message::pending_user("c1".into(), "hi".into(), "hi".into()),
    ];
    set_message_state(&mut messages, "c1", "failed");
    merge_server_snapshot(&mut messages, &[server("s1", "user", "hi")]);
    assert_eq!(messages[0].state.as_deref(), Some("failed"));
  }
}
