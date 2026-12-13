import './ui.css';
import type { Account, API, View, Message, Upload } from './model';

const glyphs={
  back:'M14 5l-7 7 7 7', add:'M12 5v14M5 12h14', more:'M5 12h.2M12 12h.2M19 12h.2',
  refresh:'M20 10a8 8 0 1 0-1 6M20 4v6h-6', search:'M17 10a7 7 0 1 1-14 0 7 7 0 1 1 14 0ZM15 15l6 6',
  up:'M5 11l7-7 7 7M12 4v16', next:'M9 6l6 6-6 6', close:'M6 6l12 12M18 6 6 18',
  stop:'M6 6h12v12H6z', file:'M9 13l6-6a2 2 0 1 1 3 3l-8 8a4 4 0 0 1-6-6l8-8a6 6 0 0 1 9 8l-8 8',
};
const icon=(key:keyof typeof glyphs)=>`<svg aria-hidden="true" viewBox="0 0 24 24"><path d="${glyphs[key]}"/></svg>`;
const logo='<img class="mark" src="/logos/hark.svg" alt="">';
function esc(raw:string){return raw.replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;').replace(/"/g,'&quot;');}
const disabled=(b:unknown)=>b?' disabled':'';
const ib=(cmd:string,g:keyof typeof glyphs,name:string)=>`<button class="ib" data-cmd="${cmd}" aria-label="${name}">${icon(g)}</button>`;
const title=(a:Account)=>a.alias||a.email||'Hark';
function meter(label:string,value:string,used?:number|null,reset?:string|null){
  const pct=typeof used==='number'?Math.min(100,Math.max(0,used)):null;
  return `<div class="meter"><div class="row"><span>${esc(label)}</span><b>${esc(value)}</b></div>${pct===null?'':`<div class="track"><div class="${pct>=90?'high':''}" style="width:${pct}%"></div></div>`}${reset?`<small>${esc(reset)}</small>`:''}</div>`;
}
function quota(a:Account){
  if(a.legacy)return '<small>旧版记录 · 只读</small>';
  if(a.expired)return '<small class="warn">登录已过期</small>';
  const q=a.quota;
  if(!q)return '<small>暂未获取额度</small>';
  return `<div class="meters">${meter(q.planLabel,q.planValue,q.planUsedPercent,q.planSubtext)}${q.extraLabel?meter(q.extraLabel,q.extraValue??'',q.extraUsedPercent,q.extraSubtext):''}</div>`;
}
function login(s:View,id:string){
  const busy=Object.values(s.busy).includes('login');
  return `<div class="choices"><button class="primary" data-cmd="google"${disabled(busy)}>使用 Google 登录</button><button class="alt" data-cmd="apple"${disabled(busy)}>使用 Apple 登录</button></div><small>${s.busy[id]==='login'?'请在系统授权窗口完成登录…':'通过 iOS 系统窗口授权，登录信息保存在本机钥匙串。'}</small>`;
}
function welcome(s:View){
  const lines=Array.from({length:46},(_,i)=>{
    const x=(i-22.5)/22.5;
    const h=3+Math.pow(1-Math.abs(x),.9)*(28+62*Math.pow(Math.cos(x*8+0.2),2));
    return `<i style="height:${h.toFixed(1)}%;opacity:${(1-.8*Math.abs(x)).toFixed(2)}"></i>`;
  }).join('');
  return `<section class="welcome"><div class="wave" aria-hidden="true">${lines}</div><h1>登录 Hark</h1><p>在账号间切换，查看每日和每月额度。<br>每个账号的对话单独保存。</p></section><footer>${login(s,'new')}</footer>`;
}
function card(a:Account,s:View){
  const n=a.messages.length, last=a.messages[n-1];
  const hint=a.approval?'有待确认的请求':s.busy[a.id]==='send'?'正在回复…':last?.content.slice(0,90)||'开始对话';
  return `<article><button class="card" data-cmd="select" data-id="${esc(a.id)}"><div class="row"><div class="avatar">${esc(Array.from(title(a))[0]?.toUpperCase()||'H')}</div><div class="grow"><strong>${esc(title(a))}</strong>${a.email&&a.alias!==a.email?`<small>${esc(a.email)}</small>`:''}</div>${icon('next')}</div>${quota(a)}<div class="last">${esc(hint)}</div></button>${a.legacy?'':`<button class="sync" data-id="${esc(a.id)}" data-cmd="refresh"${disabled(s.busy[a.id]||a.expired)}>${icon('refresh')}${s.busy[a.id]==='refresh'?'更新中':'刷额度'}</button>`}</article>`;
}
function message(m:Message){
  const time=m.createdAtMs?new Date(m.createdAtMs).toLocaleString('zh-CN',{month:'numeric',day:'numeric',hour:'2-digit',minute:'2-digit'}):'';
  const text=esc(m.content).replace(/https:\/\/[^\s<>「」。，！？”）]+/gi,u=>`<button class="link" data-cmd="url" data-link="${u}">${u}</button>`);
  const media=(m.media??[]).map(item=>{
    if(/^data:image\/(png|jpe?g|gif|webp);base64,[A-Za-z0-9+/=]+$/i.test(item.url))return `<img class="photo" loading="lazy" src="${item.url}" alt="附件">`;
    if(/^https:\/\//i.test(item.url))return `<button class="link" data-cmd="url" data-link="${esc(item.url)}">${icon('file')}${esc(item.name??'打开附件')}</button>`;
    return '<small>附件暂不支持预览</small>';
  }).join('');
  return `<section class="msg ${m.role==='user'?'me':''}"><small>${m.role==='user'?'我':'Hark'}　${esc(time)}</small><div class="body">${text}${media}</div></section>`;
}

type Draft={text:string;files:Upload[];reading:boolean};
export function mount(root:HTMLElement,api:API){
  const drafts=new Map<string,Draft>();
  let state:View, page='', modal='', query='', localError='', lastMessages:Message[]|null=null;
  const draft=(id:string)=>{
    if(!drafts.has(id))drafts.set(id,{text:'',files:[],reading:false});
    return drafts.get(id)!;
  };
  const el=(key:string)=>root.querySelector<HTMLElement>('#'+key)!;
  const current=()=>state.accounts.find(a=>a.id===state.active);
  function notice(){
    const text=localError||state.error;
    el('notice').innerHTML=text?`<div class="row"><span class="grow">${esc(text)}</span>${ib('dismiss','close','关闭提示')}</div>`:'';
  }
  function sheet(a?:Account){
    const wrap=el('overlay');
    if(!modal){wrap.innerHTML='';return;}
    const busy=a&&state.busy[a.id];
    let label='',body='';
    if(modal==='add'){
      label='添加 Hark 账号';body=login(state,'new');
    }else if(a){
      if(modal==='menu'){
        label=title(a);
        body=`${quota(a)}<div class="menu">${a.legacy?'':`<button data-cmd="refresh"${disabled(busy||a.expired)}>刷新额度</button><button data-cmd="reauth"${disabled(busy)}>重新登录</button><button data-cmd="rename"${disabled(busy)}>修改备注</button>`}<button data-cmd="export">导出对话文本</button>${a.legacy?'':`<button data-cmd="clear" class="danger"${disabled(busy)}>清空本地对话</button><button data-cmd="delete" class="danger"${disabled(busy)}>移除账号</button>`}</div>`;
      }else if(modal==='rename'){
        label='修改备注';body=`<input id="alias" maxlength="48" value="${esc(title(a))}" aria-label="账号备注"><button class="primary" data-cmd="save">保存</button>`;
      }else if(modal==='export'){
        label='导出为 Markdown';
        const md=a.messages.map(m=>`## ${m.role==='user'?'我':'Hark'}\n\n${m.content}`).join('\n\n');
        body=`<textarea readonly id="export" aria-label="对话文本">${esc(md)}</textarea><button class="primary" data-cmd="copy">复制文本</button>`;
      }else if(modal==='reauth'){
        label='重新登录';body=login(state,a.id);
      }else{
        const remove=modal==='delete';
        label=remove?'移除这个账号？':'清空本地对话？';
        body=`<p>将删除「${esc(title(a))}」在本机的${remove?'登录信息和对话':'对话记录'}，不可撤销。不会删除 Hark 服务器上的对话。</p><button class="primary red" data-cmd="confirm">确认${remove?'移除':'清空'}</button>`;
      }
    }
    wrap.innerHTML=`<div class="shade" data-cmd="close"></div><section class="sheet" role="dialog" aria-modal="true"><div class="row"><h2 class="grow">${esc(label)}</h2>${ib('close','close','返回')}</div>${body}</section>`;
    if(modal==='rename')el('alias').focus();
  }
  function open(name:string){modal=name;sheet(current());}
  function compose(a:Account){
    const footer=el('compose'), busy=state.busy[a.id], d=draft(a.id);
    if(a.legacy){footer.innerHTML='<small>旧版只读记录。返回列表添加账号即可开始新对话。</small>';return;}
    if(a.expired){footer.innerHTML='<button class="primary" data-cmd="reauth">重新登录</button>';return;}
    if(a.approval&&!busy){
      footer.innerHTML=`<strong>${esc(a.approval.summary)}</strong><div class="menu">${a.approval.options.map((o,i)=>`<button data-cmd="approve" data-index="${i}" class="${o.destructive?'danger':''}">${esc(o.label)}</button>`).join('')}</div>`;
      return;
    }
    if(!el('draft')){
      footer.innerHTML=`<div id="files"></div><div class="bar">${ib('attach','file','添加附件')}<input type="file" id="upload" hidden multiple><textarea id="draft" aria-label="输入消息" placeholder="给 Hark 发消息" rows="1"></textarea><div id="action"></div></div>`;
      (el('draft') as HTMLTextAreaElement).value=d.text;
    }
    (el('draft') as HTMLTextAreaElement).disabled=Boolean(busy);
    (footer.querySelector('[data-cmd="attach"]') as HTMLButtonElement).disabled=Boolean(busy||d.reading);
    el('files').innerHTML=d.files.map((f,i)=>`<button data-cmd="drop" data-index="${i}"${disabled(busy||d.reading)}>${esc(f.name)} ×</button>`).join('')+(d.reading?'读取中…':'');
    el('action').innerHTML=['send','approval','stop'].includes(busy)?ib('stop','stop','停止等待'):`<button class="ib" aria-label="发送" data-cmd="send"${disabled(busy||d.reading||(!d.text.trim()&&!d.files.length))}>${icon('up')}</button>`;
  }
  function transcript(a:Account,initial=false){
    const list=el('history');
    const follow=initial||list.scrollHeight-list.scrollTop-list.clientHeight<80;
    if(lastMessages!==a.messages){
      const visible=query?a.messages.filter(m=>m.content.toLowerCase().includes(query.toLowerCase())):a.messages;
      el('messages').innerHTML=visible.map(message).join('')||`<div class="empty">${logo}<p>${query?'没有匹配的消息':a.legacy?'没有可显示的文本':'开始与 Hark 对话'}</p></div>`;
      lastMessages=a.messages;
    }
    const busy=state.busy[a.id];
    const pending=busy==='send'||busy==='approval'||busy==='stop';
    const d=draft(a.id);
    el('stream').innerHTML=pending?`${busy==='send'?`<div class="msg me"><div class="body">${esc(d.text||d.files.map(f=>f.name).join('、'))}</div></div>`:''}<div class="body">${esc(state.progress[a.id]||'正在等待回复…')}</div>`:'';
    if(follow)list.scrollTop=list.scrollHeight;
  }
  function render(s:View){
    state=s;
    const a=current(), key=a?.id??'list', initial=key!==page;
    if(initial){
      page=key; modal='';query='';localError='';lastMessages=null;
      root.innerHTML=`<header id="top"></header><div id="notice" role="alert"></div>${a?'<div id="finder"></div><main id="history"><div id="messages"></div><div id="stream"></div></main><footer id="compose"></footer>':'<main id="list"></main>'}<div id="overlay"></div>`;
    }
    notice();
    if(a){
      if(initial||el('top').dataset.name!==title(a)){
        el('top').innerHTML=`${ib('back','back','返回账号列表')}<strong class="grow">${esc(title(a))}</strong>${ib('search','search','搜索对话')}${ib('menu','more','账号选项')}`;
        el('top').dataset.name=title(a);
      }
      compose(a);transcript(a,initial);
    }else{
      el('top').innerHTML=`<div class="brand grow">${logo} Hark</div>${s.accounts.length?ib('add','add','添加账号'):''}`;
      const active=s.accounts.filter(a=>!a.legacy), archive=s.accounts.filter(a=>a.legacy);
      el('list').innerHTML=s.loading?'<div class="empty">正在读取账号…</div>':s.error&&!s.accounts.length?'<div class="empty"><button data-cmd="reload" class="alt">重新载入</button></div>':!s.accounts.length?welcome(s):
        `<h1>我的账号</h1>${active.map(a=>card(a,s)).join('')}${!active.length?'<button class="primary" data-cmd="add">登录 Hark</button>':''}${archive.length?`<h2>旧版对话</h2>${archive.map(a=>card(a,s)).join('')}`:''}`;
    }
    if(modal==='menu'||modal==='add'||modal==='reauth')sheet(a);
  }
  root.addEventListener('input',e=>{
    const input=e.target as HTMLTextAreaElement, a=current();if(!a)return;
    if(input.id==='search'){query=input.value.trim();lastMessages=null;transcript(a,true);}
    if(input.id==='draft'){
      draft(a.id).text=input.value;input.style.height='auto';input.style.height=Math.min(124,input.scrollHeight)+'px';compose(a);
    }
  });
  root.addEventListener('change',async e=>{
    const input=e.target as HTMLInputElement, a=current();
    if(input.id!=='upload'||!a||!input.files?.length)return;
    const d=draft(a.id),files=Array.from(input.files);input.value='';
    if(d.reading||state.busy[a.id])return;
    if(d.files.length+files.length>3||files.some(f=>!f.size)||[...d.files,...files].reduce((sum,f)=>sum+f.size,0)>20*1024*1024){
      localError='最多 3 个非空附件，合计不超过 20 MB';notice();return;
    }
    d.reading=true;compose(a);
    try{
      for(const file of files){
        const dataBase64=await new Promise<string>((resolve,reject)=>{
          const reader=new FileReader();reader.onerror=reader.onabort=()=>reject();
          reader.onload=()=>resolve(String(reader.result).split(',')[1]);reader.readAsDataURL(file);
        });
        d.files.push({name:file.name,mimeType:file.type,size:file.size,dataBase64});
      }
    }catch{if(state.active===a.id){localError='无法读取附件';notice();}}
    finally{d.reading=false;if(state.active===a.id)compose(current()!);}
  });
  root.addEventListener('click',async e=>{
    const button=(e.target as HTMLElement).closest<HTMLElement>('[data-cmd]');
    if(!button)return;
    const {cmd,id,index,link}=button.dataset,a=current();
    if(cmd==='close')return open('');
    if(cmd==='dismiss'){localError='';api.dismiss();return;}
    if(cmd==='reload')return api.reload();
    if(cmd==='select'&&id)return api.select(id);
    if(cmd==='back')return api.select(null);
    if(cmd==='refresh'&&(id||a)){open('');return api.refresh(id??a!.id);}
    if(cmd==='apple'||cmd==='google'){open('');return api.login(cmd,a?.id);}
    if(cmd&&['add','menu','rename','delete','clear','export','reauth'].includes(cmd))return open(cmd);
    if(!a)return;
    const key=a.id,d=draft(key);
    switch(cmd){
      case 'url': if(link)await api.open(link); break;
      case 'attach':el('upload').click();break;
      case 'drop':d.files.splice(Number(index),1);compose(a);break;
      case 'search':{
        const finder=el('finder');query='';lastMessages=null;transcript(a,true);
        finder.innerHTML=el('search')?'':'<input id="search" type="search" placeholder="搜索当前对话" aria-label="搜索当前对话">';el('search')?.focus();break;
      }
      case 'copy':{
        const text=el('export') as HTMLTextAreaElement;text.select();
        try{if(!document.execCommand('copy'))await navigator.clipboard.writeText(text.value);button.textContent='已复制';}
        catch{button.textContent='请长按文本复制';}break;
      }
      case 'save':{const alias=(el('alias') as HTMLInputElement).value;open('');return api.rename(key,alias);}
      case 'confirm':{
        const remove=modal==='delete';open('');
        if(await (remove?api.remove(key):api.clear(key))){drafts.delete(key);if(current()?.id===key){el('compose').innerHTML='';compose(current()!);}}break;
      }
      case 'send':{
        if(await api.send(key,d.text,d.files)){
          drafts.delete(key);
          if(current()?.id===key){el('compose').innerHTML='';compose(current()!);el('history').scrollTop=el('history').scrollHeight;}
        }break;
      }
      case 'stop':return api.stop(key);
      case 'approve':return api.approve(key,Number(index));
    }
  });
  return render;
}
