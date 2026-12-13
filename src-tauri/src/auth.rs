//! Only accept the current system authorization flow. There is no paste/import path.
use crate::{protocol_hark as hark, protocol_client::ProtocolOutcome,
  session_cookies::{self, CookieSink}, storage::{Account,Store}};
use tauri::AppHandle;
use tauri_plugin_account_session::{authenticate_web_session,vault,web_login_cookies};
use serde_json::{Value,json};
use std::time::{SystemTime,UNIX_EPOCH,Duration,Instant};

/// A validated session: the Cookie header to send, plus the vault packet
/// contents needed to merge renewed cookies back after a protocol call.
pub struct Session {
  pub header: String,
  subject: String,
  raw_cookies: String,
}

pub async fn session(app:&AppHandle,store:&Store,id:&str)->Result<Session,String>{
  let a=store.get(id)?;
  if a.expired {return Err("请重新登录".into());}
  let data=vault(app,id,"load",None).await?;
  let packet=data.as_deref().and_then(|raw|serde_json::from_str::<Value>(raw).ok());
  if let Some(packet)=packet {
    if packet["subject"].as_str()==Some(a.subject.as_str()) {
      if let Some(raw)=packet["data"].as_str(){
        if let Ok(header)=session_cookies::authorized_header(raw){
          return Ok(Session{header,subject:a.subject.clone(),raw_cookies:raw.to_owned()});
        }
      }
    }
  }
  store.update(id,|a| a.expired=true)?;
  Err("登录已过期，请重新登录".into())
}

/// Merge Set-Cookie lines captured during a protocol call into the vault
/// packet. Best-effort: a failed write only loses the renewal, it must not
/// fail the operation that already succeeded (or already failed) on network.
pub async fn persist_cookies(app:&AppHandle,id:&str,session:&Session,sink:&CookieSink){
  let lines=session_cookies::drain_cookies(sink);
  if lines.is_empty() {return;}
  let now=SystemTime::now().duration_since(UNIX_EPOCH).map(|d|d.as_secs() as i64).unwrap_or(0);
  let Some(merged)=session_cookies::merge_cookies(&session.raw_cookies,&lines,now) else {return;};
  let packet=json!({"subject":session.subject,"data":merged}).to_string();
  if let Err(e)=vault(app,id,"store",Some(&packet)).await {
    eprintln!("[hark-auth] cookie renewal not persisted: {e}");
  }
}

fn subject(status:&hark::HarkAccountStatus)->Result<String,String>{
  status.subject.as_ref().map(|s|format!("id:{s}"))
    .or_else(||status.email.as_ref().map(|s|format!("mail:{s}")))
    .ok_or_else(||"未识别到账号身份，未保存登录".into())
}

pub async fn login(app:&AppHandle,store:&Store,provider:&str,id:Option<String>)->Result<Value,String>{
  if !matches!(provider,"google"|"apple"|"email"){return Err("不支持的登录方式".into());}
  let previous=id.as_ref().map(|k|store.get(k)).transpose()?;
  // Email login goes through the Hark web page in an in-app webview:
  // Hark's email API endpoints demand a CAPTCHA token from non-browser
  // clients, while the web flow passes invisibly. The captured session
  // cookies then follow the exact same storage path as OAuth logins.
  let raw=if provider=="email" {
    web_login_cookies(app).await
      .map_err(|e|format!("邮箱登录未完成：{e}"))?
  } else {
    let start=hark::start_hark_desktop_oauth(provider,None).await
      .map_err(|e|format!("无法发起 Hark 登录：{e}"))?;
    let clock=Instant::now();
    let callback_url=authenticate_web_session(app,&start.browser_url,"hark-desktop",true).await
      .map_err(|e|format!("系统登录已取消或未完成（{e}）"))?;
    if clock.elapsed()>Duration::from_secs(600) {return Err("授权已超时，请重试".into());}
    let (code,region)=session_cookies::callback(&callback_url,&start.pkce.nonce)?;
    hark::redeem_hark_desktop_code(&code,&start.pkce.verifier,region.or(start.region).as_deref()).await
      .map_err(|e|format!("Hark 未完成授权：{e}"))?
  };
  let header=session_cookies::authorized_header(&raw)?;
  let sink=session_cookies::new_cookie_sink();
  let sink_opt=Some(sink.clone());
  let status=match hark::fetch_account_status(&header,&sink_opt).await {
    ProtocolOutcome::Ok(status)=>status,
    ProtocolOutcome::NeedsAuth(m)|ProtocolOutcome::Unavailable(m)|ProtocolOutcome::Failed(m)
      |ProtocolOutcome::StaleApproval(m)=>return Err(format!("无法验证 Hark 身份，未保存登录：{m}")),
    ProtocolOutcome::NeedsApproval{..}=>return Err("无法验证 Hark 身份，未保存登录".into()),
  };
  let key=subject(&status)?;
  if previous.as_ref().is_some_and(|a|a.subject!=key){return Err("登录的不是此账号，原账号未更改".into());}
  // Fold any renewal from the status check into the packet being stored.
  let lines=session_cookies::drain_cookies(&sink);
  let now=SystemTime::now().duration_since(UNIX_EPOCH).map(|d|d.as_secs() as i64).unwrap_or(0);
  let raw=session_cookies::merge_cookies(&raw,&lines,now)
    .filter(|merged|session_cookies::authorized_header(merged).is_ok())
    .unwrap_or(raw);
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
  let session=session(app,store,id).await?;
  let original=store.get(id)?;
  let sink=session_cookies::new_cookie_sink();
  let sink_opt=Some(sink.clone());
  let outcome=hark::fetch_account_status(&session.header,&sink_opt).await;
  persist_cookies(app,id,&session,&sink).await;
  match outcome {
    ProtocolOutcome::Ok(s) if subject(&s)?==original.subject => {
      let q=s.quota_detail.ok_or("本次未获得额度，保留上次结果")?;
      store.update(id,|a|{a.quota=Some(q); if let Some(email)=s.email {a.email=email;}})
    }
    ProtocolOutcome::NeedsAuth(_) | ProtocolOutcome::Ok(_) => {
      store.update(id,|a| a.expired=true)?;
      Err("登录过期或账号不匹配，请重新登录".into())
    }
    ProtocolOutcome::Unavailable(m)|ProtocolOutcome::Failed(m)|ProtocolOutcome::StaleApproval(m)=>
      Err(format!("暂时无法更新额度：{m}")),
    ProtocolOutcome::NeedsApproval{..}=>Err("暂时无法更新额度，请稍后重试".into()),
  }
}
