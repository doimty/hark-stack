use std::{path::PathBuf, sync::{Arc, Mutex}};
use base64::Engine as _;
use serde_json::{json,Value};
use tauri::{AppHandle,Emitter,State};
use crate::{auth, jobs::Jobs, protocol_client::{DirectUploadAttachment,ProtocolOutcome},
    protocol_hark as hark, storage::{Message, Store}};
use tauri_plugin_account_session as mobile;

type ResultJson = Result<Value,String>;
pub struct ManagerState {
    dir: PathBuf,
    data: Mutex<Option<Arc<Store>>>,
    jobs: Jobs,
}
impl ManagerState {
    pub fn new(dir:PathBuf)->Self {
        Self {dir,data:Mutex::new(None),jobs:Jobs::default()}
    }
    fn store(&self)->Result<Arc<Store>,String> {
        let mut slot=self.data.lock().map_err(|_|"请重启应用")?;
        if let Some(store)=slot.as_ref() {return Ok(store.clone());}
        let store=Arc::new(Store::open(&self.dir)?);
        *slot=Some(store.clone());
        Ok(store)
    }
}

#[tauri::command]
pub async fn get_manager_state(app:AppHandle,state:State<'_,ManagerState>)->Result<Vec<Value>,String>{
    let store=state.store()?;
    for id in store.pending()? {
        if mobile::vault(&app,&id,"remove",None).await.is_ok() {store.forget(&id)?;}
    }
    store.list()
}

#[tauri::command]
pub async fn login_hark(app:AppHandle,state:State<'_,ManagerState>,provider:String,id:Option<String>)->ResultJson{
    let _auth=state.jobs.exclusive("@auth")?;
    let _slot=state.jobs.exclusive(id.as_deref().unwrap_or("@new"))?;
    let store=state.store()?;
    auth::login(&app,&store,&provider,id).await
}

#[tauri::command]
pub async fn trigger_quota_sync(app:AppHandle,state:State<'_,ManagerState>,id:String)->ResultJson{
    let _slot=state.jobs.exclusive(&id)?;
    let store=state.store()?;
    auth::refresh(&app,&store,&id).await
}

#[tauri::command]
pub fn rename_account(state:State<'_,ManagerState>,id:String,alias:String)->ResultJson {
    let _slot=state.jobs.exclusive(&id)?;
    let alias=alias.trim();
    if alias.is_empty() || alias.chars().count()>48 {return Err("请输入 1 至 48 个字符".into());}
    state.store()?.update(&id,|a|a.alias=alias.to_owned())
}

#[tauri::command]
pub async fn remove_account(app:AppHandle,state:State<'_,ManagerState>,id:String)->Result<(),String>{
    let _slot=state.jobs.exclusive(&id)?;
    let store=state.store()?;
    store.retire(&id)?;
    mobile::vault(&app,&id,"remove",None).await.map_err(|_|"账号已移除，钥匙串清理将在下次打开时重试")?;
    store.forget(&id)
}

#[tauri::command]
pub fn clear_direct_chat(state:State<'_,ManagerState>,id:String)->ResultJson {
    let _slot=state.jobs.exclusive(&id)?;
    state.store()?.update(&id,|a| {a.messages.clear(); a.approval=None; a.thread_url=None;})
}

#[tauri::command]
pub async fn open_external_url(app:AppHandle,url:String)->Result<(),String>{
    if !crate::protocol_client::is_safe_public_url(&url,true) {return Err("仅能打开 HTTPS 链接".into());}
    mobile::open_external_url(&app,&url).await.map_err(|_|"无法打开链接".into())
}

#[tauri::command]
pub fn cancel_direct_message(state:State<'_,ManagerState>,id:String,request:String)->Result<(),String>{
    state.jobs.cancel(&id,&request)
}

#[tauri::command]
pub async fn send_direct_message(app:AppHandle,state:State<'_,ManagerState>,id:String,request:String,
    text:String,files:Vec<DirectUploadAttachment>,timezone:Option<String>)->ResultJson {
    if text.trim().is_empty() && files.is_empty() {return Err("消息不能为空".into());}
    if text.len()>256*1024 || files.len()>3 {return Err("消息过长或附件超过 3 个".into());}
    let mut remaining: usize=20*1024*1024;
    for file in &files {
        if file.name.trim().is_empty() || file.name.len()>512 || file.local_path.is_some() || file.size==0 ||
            file.size>remaining || file.data_base64.len()>remaining.div_ceil(3)*4 ||
            !base64::engine::general_purpose::STANDARD.decode(&file.data_base64).is_ok_and(|b| b.len()==file.size) {
            return Err("附件无效或总量超过 20 MB".into());
        }
        remaining-=file.size;
    }
    turn(app,&state,id,request,Turn::Send{text,files,timezone}).await
}

#[tauri::command]
pub async fn resolve_direct_approval(app:AppHandle,state:State<'_,ManagerState>,id:String,request:String,index:usize)->ResultJson{
    turn(app,&state,id,request,Turn::Decide(index)).await
}

enum Turn {
    Send {text:String,files:Vec<DirectUploadAttachment>,timezone:Option<String>},
    Decide(usize),
}

async fn turn(app:AppHandle,state:&ManagerState,id:String,request:String,action:Turn)->ResultJson {
    if uuid::Uuid::parse_str(&request).is_err(){return Err("无效的消息标识".into());}
    let (_lease,mut cancelled)=state.jobs.begin(&id,&request)?;
    let store=state.store()?;
    let account=store.get(&id)?;
    let header=tokio::select! {
        biased;
        _=&mut cancelled => return Err("已停止".into()),
        result=auth::session(&app,&store,&id) => result?,
    };
    let (tx,mut rx)=tokio::sync::mpsc::unbounded_channel::<String>();
    let thread=account.thread_url.as_deref();
    let mut sent=None;
    let result={
    let future=async {
        let outcome=match action {
            Turn::Send{text,files,timezone} => {
                if account.approval.is_some(){return Err("请先处理授权请求".to_string());}
                let mut label=text.clone();
                for file in &files {label.push_str(&format!("\n[附件：{}]",file.name));}
                sent=Some(Message::new("user",label,vec![]));
                hark::send_and_poll_reply(&header,timezone.as_deref(),&text,&files,thread,Some(tx)).await
            }
            Turn::Decide(index) => {
                let p=account.approval.as_ref().ok_or("没有待确认的授权")?;
                let decision=&p.options.get(index).ok_or("选项已过期")?.decision;
                let cid=p.conversation_id.clone().or_else(||thread.and_then(hark::parse_hark_cid_from_thread_url))
                    .ok_or("未找到授权对应的对话")?;
                hark::resolve_approval_and_resume(&header,&cid,p.dispatch_id.as_deref().unwrap_or(""),
                    &p.approval_id,decision,Some(tx)).await
            }
        };
        Ok(outcome)
    };
    let result={
        tokio::pin!(future);
        loop {
            tokio::select! {
                biased;
                _=&mut cancelled => return Err("已停止等待。消息可能已送达 Hark，请勿重复发送。".into()),
                result=&mut future => break result?,
                Some(text)=rx.recv() => {
                    let _=app.emit_to("manager","hark-progress",json!({"id":id,"request":request,"text":text}));
                }
            }
        }
    };
    result
    };
    let (text,media,binding,pending)=match result {
        ProtocolOutcome::Ok(reply)=>(reply.text,reply.media,reply.thread_url,None),
        ProtocolOutcome::NeedsApproval{partial_text,thread_url,approval}=>(partial_text,vec![],thread_url,Some(approval)),
        ProtocolOutcome::NeedsAuth(_)=>{
            store.update(&id,|a|a.expired=true)?;
            return Err("请重新登录 Hark".into());
        }
        ProtocolOutcome::Unavailable(_)=>return Err("没有收到完整回复，请检查网络。消息可能已送达 Hark。".into()),
    };
    store.update(&id,|a| {
        if let Some(message)=sent {a.messages.push(message);}
        if !text.is_empty() || !media.is_empty(){a.messages.push(Message::new("assistant",text,media));}
        if binding.is_some() {a.thread_url=binding;}
        a.approval=pending;
    })
}
