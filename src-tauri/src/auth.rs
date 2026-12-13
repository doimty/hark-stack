//! Only accept the current system authorization flow. There is no paste/import path.
use crate::{protocol_hark as hark, protocol_client::ProtocolOutcome, storage::{Account,Store}};
use tauri::AppHandle;
use tauri_plugin_account_session::{authenticate_web_session,vault};
use serde_json::{Value,json};
use std::time::{SystemTime,UNIX_EPOCH,Duration,Instant};

fn callback(raw:&str, expected:&str) -> Result<(String,Option<String>),String> {
  let err="授权回调不匹配，请重新登录";
  let uri=url::Url::parse(raw).map_err(|_|err)?;
  if uri.scheme()!="hark-desktop" || uri.host_str()!=Some("sign-in") || !matches!(uri.path(), ""|"/") ||
     !uri.username().is_empty() || uri.password().is_some() || uri.port().is_some() || uri.fragment().is_some() {
    return Err(err.into());
  }
  let (mut nonce,mut code,mut region)=(None,None,None);
  for (k,v) in uri.query_pairs() {
    let slot=match k.as_ref() {
      "nonce"=>&mut nonce,"code"=>&mut code,"region"|"hark_region"=>&mut region,
      "error"|"error_description"|"cookie"=>return Err(err.into()), _=>continue,
    };
    if v.trim().is_empty() || slot.replace(v.into_owned()).is_some() {return Err(err.into());}
  }
  if nonce.as_deref()!=Some(expected) { return Err(err.into()); }
  Ok((code.ok_or(err)?,region))
}

// Only the Hark exchange result is accepted. Filter it again when restoring:
// expiration can elapse between launches. No shared WebKit or OS cookie store.
fn authorized_header(raw:&str) -> Result<String,String> {
  let items: Vec<Value>=serde_json::from_str(raw).map_err(|_|"授权信息无效")?;
  let now=SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default().as_secs_f64();
  let mut values=std::collections::BTreeMap::new();
  for item in &items {
    let Some(name)=item["name"].as_str() else {continue};
    let Some(value)=item["value"].as_str() else {continue};
    let domain=item["domain"].as_str().unwrap_or("app.hark.com").trim_start_matches('.');
    if !matches!(domain,"app.hark.com"|"hark.com") ||
      !matches!(item["path"].as_str().unwrap_or("/"),"/"|"/api"|"/api/") ||
      item["expirationDate"].as_f64().is_some_and(|t| t<=now) || name.is_empty() || value.is_empty() ||
      !name.bytes().all(|b|b.is_ascii_alphanumeric() || b"._-".contains(&b)) ||
      !value.bytes().all(|b| b.is_ascii_graphic() && b!=b';') {continue;}
    values.insert(name,value);
  }
  if values.is_empty(){return Err("登录已过期，请重新登录".into());}
  Ok(values.iter().map(|(n,v)|format!("{n}={v}")).collect::<Vec<_>>().join("; "))
}

pub async fn session(app:&AppHandle,store:&Store,id:&str)->Result<String,String>{
  let a=store.get(id)?;
  if a.expired {return Err("请重新登录".into());}
  let data=vault(app,id,"load",None).await?;
  let packet=data.as_deref().and_then(|raw|serde_json::from_str::<Value>(raw).ok());
  if let Some(packet)=packet {
    if packet["subject"].as_str()==Some(a.subject.as_str()) {
      if let Some(raw)=packet["data"].as_str(){if let Ok(h)=authorized_header(raw){return Ok(h);}}
    }
  }
  store.update(id,|a| a.expired=true)?;
  Err("登录已过期，请重新登录".into())
}

fn subject(status:&hark::HarkAccountStatus)->Result<String,String>{
  status.subject.as_ref().map(|s|format!("id:{s}"))
    .or_else(||status.email.as_ref().map(|s|format!("mail:{s}")))
    .ok_or_else(||"未识别到账号身份，未保存登录".into())
}

pub async fn login(app:&AppHandle,store:&Store,provider:&str,id:Option<String>)->Result<Value,String>{
  if !matches!(provider,"google"|"apple"){return Err("不支持的登录方式".into());}
  let previous=id.as_ref().map(|k|store.get(k)).transpose()?;
  let start=hark::start_hark_desktop_oauth(provider,None).await.map_err(|_|"无法发起 Hark 登录，请稍后重试")?;
  let clock=Instant::now();
  let callback_url=authenticate_web_session(app,&start.browser_url,"hark-desktop",true).await
    .map_err(|_|"系统登录已取消或未完成")?;
  if clock.elapsed()>Duration::from_secs(600) {return Err("授权已超时，请重试".into());}
  let (code,region)=callback(&callback_url,&start.pkce.nonce)?;
  let raw=hark::redeem_hark_desktop_code(&code,&start.pkce.verifier,region.or(start.region).as_deref()).await
    .map_err(|_|"Hark 未完成授权，请重试")?;
  let header=authorized_header(&raw)?;
  let ProtocolOutcome::Ok(status)=hark::fetch_account_status(&header).await else {return Err("无法验证 Hark 身份，未保存登录".into());};
  let key=subject(&status)?;
  if previous.as_ref().is_some_and(|a|a.subject!=key){return Err("登录的不是此账号，原账号未更改".into());}
  let id=id.unwrap_or_else(||uuid::Uuid::new_v4().to_string());
  let packet=json!({"subject":key,"data":raw}).to_string();
  vault(app,&id,"store",Some(&packet)).await?;
  let email=status.email.unwrap_or_default();
  if previous.is_some() {
    return store.update(&id,|a|{a.expired=false; a.email=email; a.quota=status.quota_detail;});
  }
  let alias=status.name.or_else(||email.split_once('@').map(|v|v.0.to_string())).unwrap_or_else(||"Hark".into());
  let account=Account{id:id.clone(),alias,email,subject:key,expired:false,quota:status.quota_detail,messages:vec![],thread_url:None,approval:None};
  let view=account.view();
  if let Err(msg)=store.insert(account){
    vault(app,&id,"remove",None).await?;
    return Err(msg);
  }
  Ok(view)
}

pub async fn refresh(app:&AppHandle,store:&Store,id:&str)->Result<Value,String>{
  let header=session(app,store,id).await?;
  let original=store.get(id)?;
  match hark::fetch_account_status(&header).await {
    ProtocolOutcome::Ok(s) if subject(&s)?==original.subject => {
      let q=s.quota_detail.ok_or("本次未获得额度，保留上次结果")?;
      store.update(id,|a|{a.quota=Some(q); if let Some(email)=s.email {a.email=email;}})
    }
    ProtocolOutcome::NeedsAuth(_) | ProtocolOutcome::Ok(_) => {
      store.update(id,|a| a.expired=true)?;
      Err("登录过期或账号不匹配，请重新登录".into())
    }
    _=>Err("暂时无法更新额度，请检查网络后重试".into()),
  }
}

#[cfg(test)]
mod tests {
  use super::*;
  #[test]
  fn callback_is_bound_to_one_system_login() {
    let base="hark-desktop://sign-in?code=sample&nonce=test";
    assert!(callback(base,"test").is_ok());
    assert!(callback(base,"other").is_err());
    for bad in ["&nonce=test","&error=cancelled","&code=duplicate","&cookie=ignored"] {
      assert!(callback(&format!("{base}{bad}"),"test").is_err());
    }
    assert!(callback("hark-desktop://other?code=sample&nonce=test","test").is_err());
  }
}
