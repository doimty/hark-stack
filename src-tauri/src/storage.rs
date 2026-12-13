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
}
impl Message {
  pub fn new(role: &str, content: String, media: Vec<MediaAttachment>) -> Self {
    let now = SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default();
    Self { role: role.into(), content, created_at_ms: now.as_millis() as u64, media }
  }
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
  // opaque approval values, thread bindings or server user IDs go to JS.
  pub fn view(&self) -> Value {
    let prompt = self.approval.as_ref().map(|a| json!({
      "summary":a.summary, "options":a.options.iter().map(|o| json!({
        "label":o.label, "destructive":o.destructive
      })).collect::<Vec<_>>()
    }));
    json!({"id":self.id,"alias":self.alias,"email":self.email,"expired":self.expired,
      "quota":self.quota,"legacy":false,"messages":self.messages,"approval":prompt})
  }
}

#[derive(Default,Serialize,Deserialize,Clone)]
struct Data {
  accounts: Vec<Account>,
  // A deletion is durably marked before the Keychain operation. Retry on next launch.
  deleting: Vec<String>,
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
    let mut out=Value::Null;
    self.change(|data| {
      let a=data.accounts.iter_mut().find(|a| a.id==id).ok_or("账号已经移除")?;
      f(a);
      out=a.view();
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
}
