use std::{collections::HashSet, future::Future, path::PathBuf, sync::{Arc, Mutex}};
use base64::Engine as _;
use serde_json::{json,Value};
use tauri::{AppHandle,Emitter,State};
use tokio::sync::{mpsc, oneshot};
use crate::{auth, jobs::Jobs, protocol_client::{DirectUploadAttachment,ProtocolOutcome,ProtocolReply},
    protocol_hark as hark, session_cookies,
    storage::{self, Message, Store}};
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
        // Apply the persisted proxy before any protocol call can run.
        crate::protocol_client::set_proxy_url(store.proxy_url()?);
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
pub fn get_proxy_url(state:State<'_,ManagerState>)->Result<Option<String>,String>{
    state.store()?.proxy_url()
}

/// Persist the proxy setting and apply it immediately: protocol clients
/// are built per call, so no restart is needed. Empty clears the proxy.
#[tauri::command]
pub fn set_proxy_url(state:State<'_,ManagerState>,url:String)->Result<Option<String>,String>{
    let normalized=crate::protocol_client::validate_proxy_url(&url)?;
    let store=state.store()?;
    store.set_proxy_url(normalized.clone())?;
    crate::protocol_client::set_proxy_url(normalized.clone());
    Ok(normalized)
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

/// Local abandon only: no confirmed server abort endpoint exists, so the
/// pending approval is dropped locally to unlock the composer. The server
/// may still hold it; a later sync/send surfaces whatever it decided.
#[tauri::command]
pub fn abandon_direct_approval(state:State<'_,ManagerState>,id:String,request:String)->ResultJson{
    if uuid::Uuid::parse_str(&request).is_err(){return Err("无效的消息标识".into());}
    let (_lease,_cancelled)=state.jobs.begin(&id,&request)?;
    let store=state.store()?;
    if store.get(&id)?.approval.is_none(){return Err("没有待确认的授权".into());}
    store.update(&id,|a|{
        a.approval=None;
        // The triggering message was accepted server-side; without the
        // approval it becomes actionable via sync-check retry or discard.
        storage::transition_user_state(&mut a.messages,"sent","unknown");
    })
}

#[tauri::command]
pub fn discard_direct_message(state:State<'_,ManagerState>,id:String,client_id:String)->ResultJson{
    if uuid::Uuid::parse_str(&client_id).is_err(){return Err("无效的消息标识".into());}
    let _slot=state.jobs.exclusive(&id)?;
    let store=state.store()?;
    // Validate on a probe copy so the error is precise and nothing mutates.
    let mut probe=store.get(&id)?.messages;
    storage::discard_message(&mut probe,&client_id)?;
    store.update(&id,|a|{let _=storage::discard_message(&mut a.messages,&client_id);})
}

#[tauri::command]
pub async fn sync_direct_chat(app:AppHandle,state:State<'_,ManagerState>,id:String,request:String)->ResultJson{
    if uuid::Uuid::parse_str(&request).is_err(){return Err("无效的消息标识".into());}
    let (_lease,mut cancelled)=state.jobs.begin(&id,&request)?;
    let store=state.store()?;
    let account=store.get(&id)?;
    let session=session_or_cancel(&app,&store,&id,&mut cancelled).await?;
    let sink=session_cookies::new_cookie_sink();
    let sink_opt=Some(sink.clone());
    let known:HashSet<String>=account.messages.iter().filter_map(|m|m.server_id.clone()).collect();
    let (tx,rx)=mpsc::unbounded_channel::<String>();
    drop(tx);
    let outcome=run_cancellable(&app,&id,&request,&mut cancelled,rx,
        hark::fetch_chat_snapshot(&session.header,account.thread_url.as_deref(),None,&known,&sink_opt)).await;
    auth::persist_cookies(&app,&id,&session,&sink).await;
    let snapshot=match outcome{
        Err(())=>return Err("已停止".into()),
        Ok(ProtocolOutcome::Ok(snapshot))=>snapshot,
        Ok(ProtocolOutcome::NeedsAuth(_))=>{
            store.update(&id,|a|a.expired=true)?;
            return Err("请重新登录 Hark".into());
        }
        Ok(ProtocolOutcome::Unavailable(m))|Ok(ProtocolOutcome::Failed(m))|Ok(ProtocolOutcome::StaleApproval(m))=>return Err(m),
        Ok(ProtocolOutcome::NeedsApproval{..})=>return Err("同步失败，请稍后重试".into()),
    };
    store.update_noticed(&id,|a|{
        storage::merge_server_snapshot(&mut a.messages,&snapshot.messages);
        if let Some(url)=&snapshot.thread_url{a.thread_url=Some(url.clone());}
        snapshot.notice.clone()
    })
}

#[tauri::command]
pub async fn retry_direct_message(app:AppHandle,state:State<'_,ManagerState>,id:String,request:String,client_id:String)->ResultJson{
    if uuid::Uuid::parse_str(&request).is_err() || uuid::Uuid::parse_str(&client_id).is_err(){
        return Err("无效的消息标识".into());
    }
    let (_lease,mut cancelled)=state.jobs.begin(&id,&request)?;
    let store=state.store()?;
    let account=store.get(&id)?;
    if account.approval.is_some(){return Err("请先处理授权请求".into());}
    let message=storage::find_retryable(&account.messages,&client_id)?.clone();
    // Attachments are not persisted; retry is text-only.
    let text=message.retry_text.clone()
        .unwrap_or_else(||storage::strip_attachment_labels(&message.content));
    if text.trim().is_empty(){return Err("附件消息无法重试，请重新发送".into());}
    let session=session_or_cancel(&app,&store,&id,&mut cancelled).await?;
    let sink=session_cookies::new_cookie_sink();
    let sink_opt=Some(sink.clone());

    if message.state.as_deref()==Some("unknown") {
        // The original send may have been accepted: check the server
        // snapshot first and only resend if it has no trace of the message.
        let known:HashSet<String>=account.messages.iter().filter_map(|m|m.server_id.clone()).collect();
        let (tx,rx)=mpsc::unbounded_channel::<String>();
        drop(tx);
        let outcome=run_cancellable(&app,&id,&request,&mut cancelled,rx,
            hark::fetch_chat_snapshot(&session.header,account.thread_url.as_deref(),None,&known,&sink_opt)).await;
        auth::persist_cookies(&app,&id,&session,&sink).await;
        match outcome{
            Err(())=>return Err("已停止".into()),
            Ok(ProtocolOutcome::Ok(snapshot))=>{
                let view=store.update_noticed(&id,|a|{
                    storage::merge_server_snapshot(&mut a.messages,&snapshot.messages);
                    if let Some(url)=&snapshot.thread_url{a.thread_url=Some(url.clone());}
                    snapshot.notice.clone()
                })?;
                let synced=store.get(&id)?.messages.iter().any(|m|
                    m.client_id.as_deref()==Some(client_id.as_str())
                        && m.state.as_deref()==Some("synced"));
                if synced{return Ok(view);}
            }
            Ok(ProtocolOutcome::NeedsAuth(_))=>{
                store.update(&id,|a|a.expired=true)?;
                return Err("请重新登录 Hark".into());
            }
            // Snapshot unavailable: fall through to resend. The reused
            // idempotency key is what makes this safe if it did land.
            Ok(_)=>{}
        }
    }

    store.update(&id,|a|storage::set_message_state(&mut a.messages,&client_id,"pending"))?;
    // Re-read: the sync-check may have switched the thread binding.
    let account=store.get(&id)?;
    let (tx,rx)=mpsc::unbounded_channel::<String>();
    let outcome=run_cancellable(&app,&id,&request,&mut cancelled,rx,
        hark::send_and_poll_reply(&session.header,None,&text,&[],account.thread_url.as_deref(),Some(tx),&client_id,&sink_opt)).await;
    auth::persist_cookies(&app,&id,&session,&sink).await;
    match outcome{
        Err(())=>{
            store.update(&id,|a|storage::set_message_state(&mut a.messages,&client_id,"unknown"))?;
            Err("已停止等待。消息可能已送达 Hark，请勿重复发送。".into())
        }
        Ok(outcome)=>apply_send_outcome(&store,&id,&client_id,outcome),
    }
}

enum Turn {
    Send {text:String,files:Vec<DirectUploadAttachment>,timezone:Option<String>},
    Decide(usize),
}

async fn session_or_cancel(app:&AppHandle,store:&Store,id:&str,cancelled:&mut oneshot::Receiver<()>)->Result<auth::Session,String>{
    tokio::select! {
        biased;
        _=&mut *cancelled => Err("已停止".into()),
        result=auth::session(app,store,id) => result,
    }
}

/// Run a protocol future, forwarding progress events, until it completes or
/// the user stops it. `Err(())` means cancelled; the future is dropped.
async fn run_cancellable<T,F>(app:&AppHandle,id:&str,request:&str,
    cancelled:&mut oneshot::Receiver<()>,
    mut rx:mpsc::UnboundedReceiver<String>,
    future:F)->Result<ProtocolOutcome<T>,()>
where F:Future<Output=ProtocolOutcome<T>> {
    tokio::pin!(future);
    let mut rx_open=true;
    loop {
        tokio::select! {
            biased;
            _=&mut *cancelled => return Err(()),
            result=&mut future => return Ok(result),
            msg=rx.recv(), if rx_open => {
                match msg {
                    Some(text)=>{
                        let _=app.emit_to("manager","hark-progress",json!({"id":id,"request":request,"text":text}));
                    }
                    None=>rx_open=false,
                }
            }
        }
    }
}

fn mark_user_server_id(messages:&mut [Message],client_id:&str,server_id:&Option<String>){
    if let Some(server_id)=server_id{
        for message in messages.iter_mut(){
            if message.client_id.as_deref()==Some(client_id){
                message.server_id=Some(server_id.clone());
            }
        }
    }
}

/// Persist a send/retry outcome onto the already-stored user message.
fn apply_send_outcome(store:&Store,id:&str,client_id:&str,outcome:ProtocolOutcome<ProtocolReply>)->ResultJson{
    match outcome {
        ProtocolOutcome::Ok(reply)=>store.update_noticed(id,|a|{
            storage::set_message_state(&mut a.messages,client_id,"synced");
            mark_user_server_id(&mut a.messages,client_id,&reply.user_server_id);
            if !reply.text.is_empty() || !reply.media.is_empty(){
                let mut message=Message::new("assistant",reply.text.clone(),reply.media.clone());
                message.server_id=reply.server_id.clone();
                a.messages.push(message);
            }
            if let Some(url)=&reply.thread_url{a.thread_url=Some(url.clone());}
            a.approval=None;
            reply.notice.clone()
        }),
        ProtocolOutcome::NeedsApproval{partial_text,thread_url,approval,server_id,user_server_id,notice}=>
            store.update_noticed(id,|a|{
                storage::set_message_state(&mut a.messages,client_id,"sent");
                mark_user_server_id(&mut a.messages,client_id,&user_server_id);
                if !partial_text.is_empty(){
                    let mut message=Message::new("assistant",partial_text.clone(),vec![]);
                    message.server_id=server_id.clone();
                    a.messages.push(message);
                }
                if let Some(url)=&thread_url{a.thread_url=Some(url.clone());}
                a.approval=Some(approval.clone());
                notice.clone()
            }),
        ProtocolOutcome::NeedsAuth(_)=>{
            store.update(id,|a|{
                a.expired=true;
                storage::set_message_state(&mut a.messages,client_id,"failed");
            })?;
            Err("请重新登录 Hark".into())
        }
        ProtocolOutcome::Failed(msg)=>{
            store.update(id,|a|storage::set_message_state(&mut a.messages,client_id,"failed"))?;
            Err(msg)
        }
        ProtocolOutcome::StaleApproval(_)|ProtocolOutcome::Unavailable(_)=>{
            store.update(id,|a|storage::set_message_state(&mut a.messages,client_id,"unknown"))?;
            Err("没有收到完整回复，请检查网络。消息可能已送达 Hark。".into())
        }
    }
}

fn apply_decide_outcome(store:&Store,id:&str,outcome:ProtocolOutcome<ProtocolReply>)->ResultJson{
    match outcome {
        ProtocolOutcome::Ok(reply)=>store.update_noticed(id,|a|{
            if !reply.text.is_empty() || !reply.media.is_empty(){
                let mut message=Message::new("assistant",reply.text.clone(),reply.media.clone());
                message.server_id=reply.server_id.clone();
                a.messages.push(message);
            }
            storage::transition_user_state(&mut a.messages,"sent","synced");
            if let Some(url)=&reply.thread_url{a.thread_url=Some(url.clone());}
            a.approval=None;
            reply.notice.clone()
        }),
        ProtocolOutcome::NeedsApproval{partial_text,thread_url,approval,server_id,notice,..}=>
            store.update_noticed(id,|a|{
                if !partial_text.is_empty(){
                    let mut message=Message::new("assistant",partial_text.clone(),vec![]);
                    message.server_id=server_id.clone();
                    a.messages.push(message);
                }
                if let Some(url)=&thread_url{a.thread_url=Some(url.clone());}
                a.approval=Some(approval.clone());
                notice.clone()
            }),
        ProtocolOutcome::StaleApproval(_)=>{
            store.update(id,|a|{
                a.approval=None;
                storage::transition_user_state(&mut a.messages,"sent","unknown");
            })?;
            Err("授权已过期或已在其他设备处理，请同步或重新发送".into())
        }
        ProtocolOutcome::NeedsAuth(_)=>{
            // Keep the approval: after re-login it may still be resolvable.
            store.update(id,|a|a.expired=true)?;
            Err("请重新登录 Hark".into())
        }
        ProtocolOutcome::Failed(msg)=>Err(msg),
        ProtocolOutcome::Unavailable(_)=>
            Err("没有收到完整回复，请检查网络。消息可能已送达 Hark。".into()),
    }
}

async fn turn(app:AppHandle,state:&ManagerState,id:String,request:String,action:Turn)->ResultJson {
    if uuid::Uuid::parse_str(&request).is_err(){return Err("无效的消息标识".into());}
    let (_lease,mut cancelled)=state.jobs.begin(&id,&request)?;
    let store=state.store()?;
    let account=store.get(&id)?;
    let session=session_or_cancel(&app,&store,&id,&mut cancelled).await?;
    let sink=session_cookies::new_cookie_sink();
    let sink_opt=Some(sink.clone());
    let (tx,rx)=mpsc::unbounded_channel::<String>();
    match action {
        Turn::Send{text,files,timezone}=>{
            if account.approval.is_some(){return Err("请先处理授权请求".into());}
            if account.messages.iter().any(|m|m.client_id.as_deref()==Some(request.as_str())){
                return Err("消息已存在，请勿重复发送".into());
            }
            let mut label=text.clone();
            for file in &files {label.push_str(&format!("\n[附件：{}]",file.name));}
            // Persist before the network send: the request uuid is both the
            // clientId and the idempotency key, so any later retry or sync
            // can reconcile this exact message.
            store.update(&id,|a|a.messages.push(
                Message::pending_user(request.clone(),label.clone(),text.clone())))?;
            let outcome=run_cancellable(&app,&id,&request,&mut cancelled,rx,
                hark::send_and_poll_reply(&session.header,timezone.as_deref(),&text,&files,
                    account.thread_url.as_deref(),Some(tx),&request,&sink_opt)).await;
            auth::persist_cookies(&app,&id,&session,&sink).await;
            match outcome {
                Err(())=>{
                    store.update(&id,|a|storage::set_message_state(&mut a.messages,&request,"unknown"))?;
                    Err("已停止等待。消息可能已送达 Hark，请勿重复发送。".into())
                }
                Ok(outcome)=>apply_send_outcome(&store,&id,&request,outcome),
            }
        }
        Turn::Decide(index)=>{
            let approval=account.approval.as_ref().ok_or("没有待确认的授权")?;
            let decision=approval.options.get(index).ok_or("选项已过期")?.decision.clone();
            let cid=approval.conversation_id.clone()
                .or_else(||account.thread_url.as_deref().and_then(hark::parse_hark_cid_from_thread_url))
                .ok_or("未找到授权对应的对话")?;
            let dispatch_id=approval.dispatch_id.clone().unwrap_or_default();
            let approval_id=approval.approval_id.clone();
            let outcome=run_cancellable(&app,&id,&request,&mut cancelled,rx,
                hark::resolve_approval_and_resume(&session.header,&cid,&dispatch_id,
                    &approval_id,&decision,Some(tx),&sink_opt)).await;
            auth::persist_cookies(&app,&id,&session,&sink).await;
            match outcome {
                Err(())=>Err("已停止等待。消息可能已送达 Hark，请勿重复发送。".into()),
                Ok(outcome)=>apply_decide_outcome(&store,&id,outcome),
            }
        }
    }
}
