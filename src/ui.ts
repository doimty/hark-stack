import './ui.css';
import type { Account, API, Message, Upload, View } from './model';
import {
  accountTitle, clockTime, dateLabel, fileExt, fileSize, groupFlags,
  lastMessageMs, listTime, quotaLevel, quotaSummary, quotaSummaryText, sameDay,
} from './format';
import { avatar, disabled, esc, highlight, icon, linkify, logo } from './ui/dom';
import { edgeSwipe, pullRefresh, rowSwipe, type RowSwipe } from './ui/gestures';

type Page = 'list' | 'chat' | 'info';
type Draft = { text: string; files: Upload[]; reading: boolean };
const DEPTH: Record<Page, number> = { list: 0, chat: 1, info: 2 };
const reducedMotion = () => window.matchMedia('(prefers-reduced-motion: reduce)').matches;

function proxyLabel(s: View): string {
  return s.proxyUrl ? s.proxyUrl.replace(/\/\//, '//').replace(/\/$/, '') : '未设置（直连）';
}

function loginChoices(s: View, id: string): string {
  const busy = Object.values(s.busy).includes('login');
  return `<div class="choices">
    <button class="primary" data-cmd="google"${disabled(busy)}>使用 Google 登录</button>
    <button class="alt" data-cmd="apple"${disabled(busy)}>使用 Apple 登录</button>
    <button class="alt" data-cmd="email"${disabled(busy)}>使用邮箱登录</button>
    <button class="proxy-row" data-cmd="proxy"><span>网络代理</span><span class="proxy-value">${esc(proxyLabel(s))}</span></button>
  </div><span class="login-note">${s.busy[id] === 'login'
    ? '请在系统授权窗口完成登录…'
    : '通过 iOS 系统窗口授权，登录信息保存在本机钥匙串。连不上 Hark 时先填代理。'}</span>`;
}

function welcome(s: View): string {
  const lines = Array.from({ length: 46 }, (_, i) => {
    const x = (i - 22.5) / 22.5;
    const h = 3 + Math.pow(1 - Math.abs(x), .9) * (28 + 62 * Math.pow(Math.cos(x * 8 + 0.2), 2));
    return `<i style="height:${h.toFixed(1)}%;opacity:${(1 - .8 * Math.abs(x)).toFixed(2)}"></i>`;
  }).join('');
  return `<section class="welcome"><div class="wave" aria-hidden="true">${lines}</div>
    <h1>登录 Hark</h1><p>在账号间切换，查看每日和每月额度。<br>每个账号的对话单独保存。</p>
    ${loginChoices(s, 'new')}</section>`;
}

export function mount(root: HTMLElement, api: API) {
  const drafts = new Map<string, Draft>();
  let state: View = { accounts: [], active: null, loading: true, error: '', loadError: '', proxyUrl: '', notice: '', busy: {}, progress: {} };
  let view: Page = 'list';
  let chatFor: string | null = null;
  let infoFor: string | null = null;
  let animating = false;
  let modal = '';
  let modalTarget: string | null = null;
  let modalClientId = '';
  let modalText = '';
  let listQuery = '';
  let finder = false;
  let query = '';
  let matchIndex = 0;
  let matches: number[] = [];
  let localError = '';
  let shownNotice = '';
  let noticeTimer = 0;
  let listSig = '';
  let infoSig = '';
  let chatHeadSig = '';
  let composerSig = '';
  let sheetSig = '';
  let lastMessages: Message[] | null = null;
  let transcriptCount = 0;
  let transcriptSig = '';
  let nearBottom = true;
  let unseen = 0;
  let scrollChatBottom = false;
  let approvalExpanded = false;
  let ptrRefreshing = false;
  let streamRaf = 0;
  let longPressTimer = 0;
  let swallowClick = false;

  root.innerHTML = `<div class="app">
    <section class="page page-list" id="page-list">
      <header class="nav" id="top"></header>
      <div id="list-search"></div>
      <main class="scroll" id="list">
        <div class="ptr" id="ptr"><span class="spinner"></span>
          <span class="ptr-label">下拉刷新额度</span>
          <span class="ptr-label-ready">松开刷新额度</span>
          <span class="ptr-label-busy">更新中…</span></div>
        <div id="list-inner"></div>
      </main>
      <div class="page-shade"></div>
    </section>
    <section class="page page-chat" id="page-chat">
      <header class="nav" id="chat-nav"></header>
      <div id="pinned"></div>
      <div class="chat-main">
        <main class="scroll" id="history"><div id="messages"></div></main>
        <button class="scroll-down" id="scroll-down" data-cmd="scroll-down" aria-label="回到底部">${icon('down')}<span class="badge" id="unseen-badge" hidden></span></button>
      </div>
      <footer class="composer" id="compose"></footer>
      <div class="page-shade"></div>
    </section>
    <section class="page page-info" id="page-info">
      <header class="nav" id="info-nav"></header>
      <main class="scroll" id="info"></main>
      <div class="page-shade"></div>
    </section>
    <div id="notice" role="alert"></div>
    <div id="overlay"></div>
  </div>`;

  const el = (id: string) => root.querySelector<HTMLElement>('#' + id);
  const pageEl = (p: Page) => el('page-' + p)!;
  const current = () => state.accounts.find((a) => a.id === state.active);
  const target = () => state.accounts.find((a) => a.id === modalTarget) || current();
  const draft = (id: string): Draft => {
    if (!drafts.has(id)) drafts.set(id, { text: '', files: [], reading: false });
    return drafts.get(id)!;
  };

  /* ---------- navigation (push / pop) ---------- */

  function applyPageClasses() {
    (Object.keys(DEPTH) as Page[]).forEach((p) => {
      const node = pageEl(p);
      node.classList.remove('page-visible', 'page-top', 'page-under');
      node.style.transform = '';
      node.style.opacity = '';
      if (p === view) node.classList.add('page-visible', 'page-top');
      else if (DEPTH[p] === DEPTH[view] - 1) node.classList.add('page-visible', 'page-under');
    });
  }

  function animateNav(from: Page, to: Page) {
    if (from === to) { applyPageClasses(); return; }
    const fromEl = pageEl(from);
    const toEl = pageEl(to);
    if (reducedMotion()) {
      animating = true;
      applyPageClasses();
      toEl.style.opacity = '0';
      requestAnimationFrame(() => {
        toEl.classList.add('page-push');
        toEl.style.opacity = '1';
        window.setTimeout(() => { toEl.classList.remove('page-push'); applyPageClasses(); animating = false; render(state); }, 160);
      });
      return;
    }
    const push = DEPTH[to] > DEPTH[from];
    animating = true;
    [fromEl, toEl].forEach((n) => n.classList.add('page-visible'));
    fromEl.classList.toggle('page-under', push);
    fromEl.classList.toggle('page-top', !push);
    toEl.classList.add('page-top');
    toEl.classList.remove('page-under');
    if (push) {
      toEl.style.transform = 'translateX(100%)';
      fromEl.style.transform = 'translateX(0)';
    } else {
      toEl.style.transform = 'translateX(-25%)';
      fromEl.style.transform = 'translateX(0)';
    }
    void toEl.offsetWidth; // commit the starting transforms
    const cls = push ? 'page-push' : 'page-pop';
    fromEl.classList.add(cls);
    toEl.classList.add(cls);
    toEl.style.transform = 'translateX(0)';
    fromEl.style.transform = push ? 'translateX(-25%)' : 'translateX(100%)';
    window.setTimeout(() => {
      fromEl.classList.remove(cls);
      toEl.classList.remove(cls);
      applyPageClasses();
      animating = false;
      render(state); // reconcile if state moved on during the animation
    }, push ? 390 : 310);
  }

  function goInfo(a: Account) {
    infoFor = a.id;
    const from = view;
    view = 'info';
    infoSig = '';
    renderInfo(a);
    animateNav(from, 'info');
  }

  function popInfo() {
    const from = view;
    view = 'chat';
    animateNav(from, 'chat');
  }

  /* ---------- toast / error notice ---------- */

  function renderNotice() {
    const error = localError || state.error;
    const text = error || state.notice;
    if (text === shownNotice) return;
    shownNotice = text;
    window.clearTimeout(noticeTimer);
    const box = el('notice')!;
    if (!text) { box.innerHTML = ''; return; }
    box.innerHTML = `<div class="toast${error ? ' toast-error' : ''}">
      <span class="toast-text grow">${esc(text)}</span>
      ${error ? `<button data-cmd="dismiss" aria-label="关闭提示">${icon('close')}</button>` : ''}
    </div>`;
    if (!error) {
      noticeTimer = window.setTimeout(() => { api.dismiss(); }, 2500);
    }
  }

  /* ---------- chat list ---------- */

  function rowSummary(a: Account): string {
    if (a.approval) return '<span class="lvl-accent">待确认请求</span>';
    if (a.expired) return '<span class="lvl-danger">登录已过期</span>';
    if (a.legacy) return '旧版记录 · 只读';
    if (state.busy[a.id] === 'send') return '<span class="lvl-accent">正在回复…</span>';
    const summary = quotaSummary(a);
    if (summary) {
      return summary.segments
        .map((seg) => (seg.level && seg.level !== 'ok' ? `<span class="lvl-${seg.level}">${esc(seg.text)}</span>` : esc(seg.text)))
        .join(' · ');
    }
    const last = a.messages[a.messages.length - 1];
    return esc(last ? last.content.slice(0, 60) : '暂未获取额度');
  }

  function rowHtml(a: Account): string {
    const busy = state.busy[a.id];
    const badge = a.expired
      ? '<span class="badge badge-danger">!</span>'
      : a.approval
        ? '<span class="badge">1</span>'
        : busy === 'refresh'
          ? '<span class="row-busy"><span class="spinner"></span></span>'
          : '';
    const actions = a.legacy
      ? `<button class="row-action row-action-export" data-cmd="row-export" data-id="${esc(a.id)}">${icon('export')}导出</button>`
      : `<button class="row-action row-action-rename" data-cmd="row-rename" data-id="${esc(a.id)}">${icon('edit')}改名</button>
         <button class="row-action row-action-export" data-cmd="row-export" data-id="${esc(a.id)}">${icon('export')}导出</button>
         <button class="row-action row-action-remove" data-cmd="row-remove" data-id="${esc(a.id)}">${icon('trash')}移除</button>`;
    const time = listTime(lastMessageMs(a));
    return `<li class="row" data-row="${esc(a.id)}">
      <div class="row-actions">${actions}</div>
      <button class="row-main" data-cmd="select" data-id="${esc(a.id)}">
        ${avatar(a, 'avatar-60')}
        <span class="row-text">
          <span class="row-line1"><span class="row-name">${esc(accountTitle(a))}</span>
          ${time ? `<span class="row-time">${esc(time)}</span>` : ''}</span>
          <span class="row-line2"><span class="row-summary">${rowSummary(a)}</span>${badge}</span>
        </span>
      </button>
    </li>`;
  }

  function renderList() {
    const anyRefresh = ptrRefreshing || Object.values(state.busy).includes('refresh');
    const anyLogin = Object.values(state.busy).includes('login');
    const status = state.loading ? '读取中…' : anyRefresh ? '更新中…' : anyLogin ? '登录中…' : '';
    el('top')!.innerHTML = `<div class="nav-row">
      <span class="nav-side"><span class="nav-logo">${logo}</span></span>
      ${status
        ? `<span class="nav-status"><span class="spinner"></span>${status}</span>`
        : '<span class="nav-title">Hark Stack</span>'}
      <span class="nav-side nav-side-right">${state.accounts.length
        ? `<button class="nav-btn" data-cmd="add" aria-label="添加账号">${icon('add')}</button>` : ''}</span>
    </div>`;

    const searchBox = el('list-search')!;
    if (state.accounts.length && !searchBox.firstChild) {
      searchBox.innerHTML = `<div class="search-wrap"><label class="search-field">${icon('search')}
        <input id="list-query" type="search" placeholder="搜索" aria-label="搜索账号" enterkeyhint="search"></label>
        <button class="search-cancel" data-cmd="list-search-cancel" hidden>取消</button></div>`;
    } else if (!state.accounts.length && searchBox.firstChild) {
      searchBox.innerHTML = '';
      listQuery = '';
    }

    const sig = JSON.stringify([
      state.loading, state.accounts.length, listQuery,
      state.accounts.map((a) => [a.id, a.alias, a.email, a.legacy, a.expired,
        a.quota ? quotaSummaryText(a) : '', !!a.approval, lastMessageMs(a),
        a.messages.length, state.busy[a.id] || '']),
      state.loadError, state.proxyUrl,
    ]);
    if (sig === listSig) return;
    listSig = sig;
    swipe.closeOpen();

    const inner = el('list-inner')!;
    if (state.loading && !state.accounts.length) {
      inner.innerHTML = '<div class="empty">正在读取账号…</div>';
      return;
    }
    if (!state.accounts.length) {
      inner.innerHTML = state.loadError
        ? `<div class="empty"><p>载入失败</p><p class="empty-detail">${esc(state.loadError)}</p><button class="alt" data-cmd="reload">重新载入</button></div>`
        : welcome(state);
      return;
    }
    const q = listQuery.trim().toLowerCase();
    const match = (a: Account) => !q
      || accountTitle(a).toLowerCase().includes(q)
      || (a.email || '').toLowerCase().includes(q);
    const active = state.accounts.filter((a) => !a.legacy && match(a));
    const archive = state.accounts.filter((a) => a.legacy && match(a));
    if (!active.length && !archive.length) {
      inner.innerHTML = '<div class="empty">没有匹配的账号</div>';
      return;
    }
    inner.innerHTML =
      (active.length ? `<ul class="chatlist">${active.map(rowHtml).join('')}</ul>` : '')
      + (!state.accounts.some((a) => !a.legacy)
        ? '<div class="list-login"><button class="primary" data-cmd="add">登录 Hark</button></div>' : '')
      + (archive.length
        ? `<div class="list-section">旧版对话</div><ul class="chatlist">${archive.map(rowHtml).join('')}</ul>` : '');
  }

  /* ---------- chat page ---------- */

  function subtitle(a: Account): { text: string; cls: string } {
    const busy = state.busy[a.id];
    if (busy === 'send' || busy === 'stop') return { text: '正在输入…', cls: 'subtitle-typing' };
    if (busy === 'approval') return { text: '处理中…', cls: 'subtitle-typing' };
    if (a.expired) return { text: '登录已过期', cls: 'subtitle-danger' };
    if (a.legacy) return { text: '旧版只读', cls: '' };
    if (a.approval) return { text: '待确认请求', cls: 'subtitle-typing' };
    const quota = quotaSummaryText(a);
    return { text: quota || a.email || 'Hark', cls: '' };
  }

  function renderChatHead(a: Account) {
    const sub = subtitle(a);
    const sig = JSON.stringify([a.id, accountTitle(a), sub.text, finder]);
    if (sig === chatHeadSig) return;
    chatHeadSig = sig;
    const nav = el('chat-nav')!;
    if (finder) {
      nav.innerHTML = `<div class="nav-row">
        <label class="search-field grow">${icon('search')}
          <input id="finder-query" type="search" placeholder="搜索当前对话" aria-label="搜索当前对话" enterkeyhint="search" value="${esc(query)}"></label>
        <button class="search-cancel" data-cmd="finder-close">取消</button>
      </div>`;
      const input = el('finder-query') as HTMLInputElement | null;
      if (input && document.activeElement !== input) input.focus();
      return;
    }
    nav.innerHTML = `<div class="nav-row">
      <span class="nav-side"><button class="nav-btn nav-back" data-cmd="back" aria-label="返回账号列表">${icon('back')}</button></span>
      <button class="chat-title" data-cmd="info" aria-label="账号信息">
        <span class="name">${esc(accountTitle(a))}</span>
        <span class="subtitle ${sub.cls}">${esc(sub.text)}</span>
      </button>
      <span class="nav-side nav-side-right">
        <button class="nav-btn" data-cmd="finder-open" aria-label="搜索对话">${icon('search')}</button>
        <button class="nav-avatar" data-cmd="info" aria-label="账号信息">${avatar(a, 'avatar-37')}</button>
      </span>
    </div>`;

    const pinned = el('pinned')!;
    const summary = !a.legacy && !a.expired ? quotaSummary(a) : null;
    if (summary && summary.minRemaining !== null && summary.minRemaining < 20) {
      pinned.innerHTML = `<div class="pinned"><div class="grow">
        <div class="pinned-title">额度预警</div>
        <div class="pinned-body">${esc(quotaSummaryText(a))}</div>
      </div></div>`;
    } else {
      pinned.innerHTML = '';
    }
  }

  function ticks(m: Message, a: Account): string {
    if (m.role !== 'user') return '';
    switch (m.state) {
      case 'pending': return icon('clock', 'glyph-clock');
      case 'sent': return icon('check');
      case 'synced': return icon('checks');
      case 'failed': case 'unknown': return '';
      default: return a.legacy ? '' : icon('check');
    }
  }

  function mediaHtml(m: Message): string {
    return (m.media || []).map((item) => {
      if (/^data:image\/(png|jpe?g|gif|webp);base64,[A-Za-z0-9+/=]+$/i.test(item.url)) {
        return `<img class="bubble-photo" loading="lazy" src="${item.url}" alt="附件">`;
      }
      if (/^https:\/\//i.test(item.url)) {
        const name = item.name || '打开附件';
        return `<button class="bubble-file" data-cmd="url" data-link="${esc(item.url)}">
          <span class="file-circle">${esc(fileExt(name))}</span>
          <span class="grow"><span class="file-name">${esc(name)}</span>
          <span class="file-size">点按打开</span></span></button>`;
      }
      return '<span class="bubble-media-note">附件暂不支持预览</span>';
    }).join('');
  }

  function bubbleHtml(m: Message, a: Account, index: number, flags: { first: boolean; last: boolean }, isNew: boolean): string {
    const out = m.role === 'user';
    const failed = out && (m.state === 'failed' || m.state === 'unknown') && m.clientId;
    const text = query ? highlight(esc(m.content), query) : linkify(esc(m.content));
    const meta = `<span class="meta">${esc(clockTime(m.createdAtMs))}${ticks(m, a)}</span>`;
    return `<div class="msg-row ${out ? 'out' : 'in'}${flags.first ? ' grp-first' : ' grp'}${flags.last ? ' grp-last' : ''}" data-msg-index="${index}">
      ${failed ? `<button class="msg-alert" data-cmd="msg-alert" data-client="${esc(m.clientId!)}" aria-label="发送未确认，点按处理">!</button>` : ''}
      <div class="msg-col"><div class="bubble ${out ? 'bubble-out' : 'bubble-in'}${(m.media || []).some((item) => item.url.startsWith('data:image/')) ? ' has-photo' : ''}${isNew ? ' bubble-new' : ''}" data-copy-index="${index}">
        ${mediaHtml(m)}<span class="bubble-text">${text}</span>${meta}
      </div></div>
    </div>`;
  }

  function approvalHtml(a: Account): string {
    if (!a.approval) return '';
    const busy = state.busy[a.id];
    const options = a.approval.options;
    const rows: string[] = [];
    for (let i = 0; i < options.length; i += 2) {
      const pair = options.slice(i, i + 2).map((o, j) =>
        `<button class="inline-btn${o.destructive ? ' inline-btn-danger' : ''}" data-cmd="approve" data-index="${i + j}"${disabled(busy)}>${esc(o.label)}</button>`).join('');
      rows.push(`<div class="inline-row">${pair}</div>`);
    }
    return `<div class="msg-row in grp-first grp-last">
      <div class="msg-col">
        <div class="bubble bubble-in">
          <div class="approval-title">需要审批</div>
          <div class="approval-summary${approvalExpanded ? '' : ' clamped'}" data-cmd="approval-expand">${esc(a.approval.summary)}</div>
        </div>
        <div class="inline-btns">${rows.join('')}
          <button class="inline-btn" data-cmd="abandon"${disabled(busy)}>稍后处理 · 继续对话</button>
        </div>
      </div>
    </div>`;
  }

  function streamHtml(a: Account): string {
    const busy = state.busy[a.id];
    if (!busy || !['send', 'approval', 'stop'].includes(busy)) return '';
    const d = draft(a.id);
    const optimistic = (busy === 'send' || busy === 'stop') && (d.text.trim() || d.files.length)
      && !a.messages.some((m) => m.state === 'pending' && m.content === d.text)
      ? `<div class="msg-row out grp-first grp-last"><div class="msg-col">
           <div class="bubble bubble-out bubble-new"><span class="bubble-text">${esc(d.text || d.files.map((f) => f.name).join('、'))}</span><span class="meta">${icon('clock', 'glyph-clock')}</span></div>
         </div></div>`
      : '';
    return `${optimistic}<div class="msg-row in grp-first grp-last" id="stream-row">
      <div class="msg-col"><div class="bubble bubble-in" id="stream">
        <span class="bubble-text" id="stream-text" hidden></span>
        <span class="typing" id="stream-typing"><i></i><i></i><i></i></span>
      </div></div>
    </div>`;
  }

  function updateStream(a: Account) {
    const textEl = el('stream-text');
    const typingEl = el('stream-typing');
    if (!textEl || !typingEl) return;
    const text = state.progress[a.id] || '';
    if (streamRaf) cancelAnimationFrame(streamRaf);
    streamRaf = requestAnimationFrame(() => {
      streamRaf = 0;
      if (text) {
        if (textEl.textContent !== text) textEl.textContent = text;
        textEl.hidden = false;
        typingEl.hidden = true;
        const bubble = el('stream');
        if (bubble) bubble.classList.remove('typing');
      } else {
        textEl.hidden = true;
        typingEl.hidden = false;
      }
      if (nearBottom) scrollHistoryToBottom();
    });
  }

  function scrollHistoryToBottom() {
    const history = el('history')!;
    history.scrollTop = history.scrollHeight;
    nearBottom = true;
    unseen = 0;
    updateScrollDown();
  }

  function updateScrollDown() {
    const btn = el('scroll-down')!;
    btn.classList.toggle('show', !nearBottom);
    const badge = el('unseen-badge')!;
    badge.hidden = unseen <= 0;
    badge.textContent = unseen > 99 ? '99+' : String(unseen);
  }

  function renderTranscript(a: Account) {
    const busy = state.busy[a.id] || '';
    const sig = JSON.stringify([
      a.id, a.messages.length, busy, query, approvalExpanded,
      a.approval ? a.approval.summary + a.approval.options.length : '',
      a.messages.length ? a.messages[a.messages.length - 1].state || '' : '',
    ]);
    if (sig === transcriptSig && lastMessages === a.messages) {
      updateStream(a);
      return;
    }
    const grew = lastMessages !== null && a.messages.length > transcriptCount;
    const oldCount = transcriptCount;
    transcriptSig = sig;
    const isNewAccount = lastMessages === null;
    lastMessages = a.messages;
    transcriptCount = a.messages.length;

    matches = query
      ? a.messages.map((m, i) => (m.content.toLowerCase().includes(query.toLowerCase()) ? i : -1)).filter((i) => i >= 0)
      : [];
    if (matchIndex >= matches.length) matchIndex = Math.max(0, matches.length - 1);

    const flags = groupFlags(a.messages);
    let html = '';
    let prevDay = 0;
    a.messages.forEach((m, i) => {
      if (m.createdAtMs && (!prevDay || !sameDay(prevDay, m.createdAtMs))) {
        html += `<div class="day-sep"><span>${esc(dateLabel(m.createdAtMs))}</span></div>`;
        prevDay = m.createdAtMs;
      }
      html += bubbleHtml(m, a, i, flags[i], !isNewAccount && grew && i >= oldCount);
    });
    if (!a.messages.length && !a.approval) {
      html += `<div class="chat-empty">${a.legacy ? '没有可显示的文本' : '开始与 Hark 对话'}</div>`;
    }
    html += approvalHtml(a);
    html += streamHtml(a);
    el('messages')!.innerHTML = html;

    if (scrollChatBottom || nearBottom || isNewAccount) {
      scrollChatBottom = false;
      requestAnimationFrame(scrollHistoryToBottom);
    } else if (grew) {
      unseen += a.messages.length - oldCount;
      updateScrollDown();
    }
    updateStream(a);
    updateFinderCount();
  }

  function updateFinderCount() {
    const count = el('finder-count');
    if (count) {
      count.textContent = query
        ? (matches.length ? `${matchIndex + 1} / ${matches.length}` : '无结果')
        : '输入关键词搜索';
    }
    const prev = el('finder-prev') as HTMLButtonElement | null;
    const next = el('finder-next') as HTMLButtonElement | null;
    if (prev) prev.disabled = !matches.length;
    if (next) next.disabled = !matches.length;
  }

  function jumpToMatch(step: number) {
    if (!matches.length) return;
    matchIndex = (matchIndex + step + matches.length) % matches.length;
    updateFinderCount();
    const row = el('messages')!.querySelector<HTMLElement>(`[data-msg-index="${matches[matchIndex]}"]`);
    if (!row) return;
    row.scrollIntoView({ block: 'center' });
    row.classList.remove('msg-flash');
    void row.offsetWidth;
    row.classList.add('msg-flash');
    window.setTimeout(() => row.classList.remove('msg-flash'), 950);
  }

  /* ---------- composer ---------- */

  function autogrow(textarea: HTMLTextAreaElement) {
    textarea.style.height = 'auto';
    textarea.style.height = Math.min(132, textarea.scrollHeight) + 'px';
  }

  function renderComposer(a: Account) {
    const footer = el('compose')!;
    const busy = state.busy[a.id];
    const d = draft(a.id);
    const mode = finder ? 'finder' : a.legacy ? 'legacy' : a.expired ? 'expired' : 'normal';
    const sig = mode + ':' + a.id;
    if (sig !== composerSig) {
      composerSig = sig;
      if (mode === 'finder') {
        footer.innerHTML = `<div class="finder-bar">
          <button class="finder-btn" id="finder-prev" data-cmd="finder-prev" aria-label="上一条匹配">${icon('up')}</button>
          <span class="finder-count" id="finder-count"></span>
          <button class="finder-btn" id="finder-next" data-cmd="finder-next" aria-label="下一条匹配">${icon('down')}</button>
        </div>`;
        footer.classList.remove('composer');
      } else if (mode === 'legacy') {
        footer.classList.add('composer');
        footer.innerHTML = '<div class="composer-note">旧版只读记录。返回列表添加账号即可开始新对话。</div>';
      } else if (mode === 'expired') {
        footer.classList.add('composer');
        footer.innerHTML = '<div class="composer-reauth"><button class="primary" data-cmd="reauth">重新登录</button></div>';
      } else {
        footer.classList.add('composer');
        footer.innerHTML = `<div id="files"></div>
          <div class="composer-bar">
            <button class="attach-btn" data-cmd="attach" aria-label="添加附件">${icon('file')}</button>
            <input type="file" id="upload" hidden multiple>
            <label class="composer-field"><textarea id="draft" rows="1" enterkeyhint="send"
              aria-label="输入消息" placeholder="给 Hark 发消息"></textarea></label>
            <span id="action"></span>
          </div>`;
        const textarea = el('draft') as HTMLTextAreaElement;
        textarea.value = d.text;
        autogrow(textarea);
      }
    }
    if (mode === 'finder') { updateFinderCount(); return; }
    if (mode !== 'normal') return;

    const textarea = el('draft') as HTMLTextAreaElement | null;
    if (textarea && document.activeElement !== textarea && textarea.value !== d.text) {
      textarea.value = d.text;
      autogrow(textarea);
    }
    const attachBtn = footer.querySelector<HTMLButtonElement>('[data-cmd="attach"]');
    if (attachBtn) attachBtn.disabled = d.reading;

    const filesBox = el('files')!;
    filesBox.innerHTML = d.files.length || d.reading
      ? `<div class="attach-strip">
          <div class="attach-thumbs">${d.files.map((f, i) => `<span class="attach-thumb">
            ${f.mimeType.startsWith('image/')
              ? `<img src="data:${esc(f.mimeType)};base64,${f.dataBase64}" alt="">`
              : `<span class="file-circle">${esc(fileExt(f.name))}</span>`}
            <button class="attach-remove" data-cmd="drop" data-index="${i}" aria-label="移除附件" ${disabled(d.reading)}>${icon('close')}</button>
          </span>`).join('')}</div>
          <div class="attach-meta">
            <div class="attach-title">附件 · ${d.files.length} 个${d.reading ? ' · 读取中…' : ''}</div>
            <div class="attach-names">${esc(d.files.map((f) => `${f.name}（${fileSize(f.size)}）`).join('、'))}</div>
          </div>
          <button class="attach-clear" data-cmd="clear-files" aria-label="清空附件" ${disabled(d.reading)}>${icon('close')}</button>
        </div>`
      : '';

    const sending = busy === 'send' || busy === 'approval' || busy === 'stop';
    const hasContent = Boolean(d.text.trim() || d.files.length);
    el('action')!.innerHTML = sending
      ? `<button class="send-btn stop-btn show" data-cmd="stop" aria-label="停止等待">${icon('stop')}</button>`
      : `<button class="send-btn${hasContent && !d.reading ? ' show' : ''}" data-cmd="send" aria-label="发送" ${disabled(busy || d.reading || !hasContent)}>${icon('up')}</button>`;
  }

  function renderChat(a: Account) {
    renderChatHead(a);
    renderTranscript(a);
    renderComposer(a);
  }

  /* ---------- info page ---------- */

  function quotaCells(a: Account): string {
    const q = a.quota;
    if (!q) return '<div class="cell"><span class="cell-label">额度</span><span class="cell-value">暂未获取</span></div>';
    const cell = (label: string, value: string, used?: number | null, sub?: string | null) => {
      const pct = typeof used === 'number' && isFinite(used) ? Math.min(100, Math.max(0, used)) : null;
      const level = pct === null ? '' : quotaLevel(Math.round(100 - pct));
      return `<div class="cell quota-cell">
        <div class="quota-line"><span class="cell-label">${esc(label)}${sub ? `<span class="cell-sub">${esc(sub)}</span>` : ''}</span>
        <span class="cell-value">${esc(value)}</span></div>
        ${pct === null ? '' : `<div class="bar-track"><div class="bar-fill${level && level !== 'ok' ? ' lvl-' + level : ''}" style="width:${pct}%"></div></div>`}
      </div>`;
    };
    return cell(q.planLabel, q.planValue, q.planUsedPercent, q.planSubtext)
      + (q.extraLabel ? cell(q.extraLabel, q.extraValue || '', q.extraUsedPercent, q.extraSubtext) : '');
  }

  function renderInfo(a: Account) {
    const busy = state.busy[a.id];
    const sig = JSON.stringify([a.id, accountTitle(a), a.email, a.legacy, a.expired,
      a.quota, busy || '', a.messages.length, state.proxyUrl]);
    if (sig === infoSig) return;
    infoSig = sig;
    el('info-nav')!.innerHTML = `<div class="nav-row">
      <span class="nav-side"><button class="nav-btn nav-back" data-cmd="info-back" aria-label="返回对话">${icon('back')}</button></span>
      <span class="nav-title">账号信息</span>
      <span class="nav-side nav-side-right"></span>
    </div>`;
    const spin = (action: string) => (busy === action ? '<span class="spinner"></span>' : '');
    const network = `<div class="group"><div class="group-title">网络</div>
           <div class="group-cells">
             <button class="cell" data-cmd="proxy"><span class="cell-label">代理</span><span class="cell-value proxy-value">${esc(proxyLabel(state))}</span></button>
           </div>
           <p class="group-note">Hark 接口走此代理，留空为直连。修改立即生效，无需重启。</p></div>`;
    const actions = a.legacy
      ? `<div class="group"><div class="group-cells">
           <button class="cell" data-cmd="export"><span class="cell-label">导出对话</span></button>
         </div></div>${network}`
      : `<div class="group"><div class="group-title">额度</div>
           <div class="group-cells">${quotaCells(a)}</div></div>
         <div class="group"><div class="group-cells">
           <button class="cell" data-cmd="refresh" ${disabled(busy || a.expired)}><span class="cell-label">刷新额度</span>${spin('refresh')}</button>
           <button class="cell" data-cmd="sync" ${disabled(busy || a.expired)}><span class="cell-label">同步对话</span>${spin('refresh')}</button>
           <button class="cell" data-cmd="reauth" ${disabled(busy)}><span class="cell-label">重新登录</span>${spin('login')}</button>
           <button class="cell" data-cmd="rename" ${disabled(busy)}><span class="cell-label">修改备注</span></button>
           <button class="cell" data-cmd="export"><span class="cell-label">导出对话</span></button>
         </div></div>
         <div class="group"><div class="group-cells">
           <button class="cell cell-danger" data-cmd="clear" ${disabled(busy)}><span class="cell-label">清空本地对话</span></button>
           <button class="cell cell-danger" data-cmd="delete" ${disabled(busy)}><span class="cell-label">移除账号</span></button>
         </div></div>${network}`;
    el('info')!.innerHTML = `<div class="info-head">
        ${avatar(a, 'avatar-96')}
        <div class="info-name">${esc(accountTitle(a))}</div>
        ${a.email && a.alias !== a.email ? `<div class="info-email">${esc(a.email)}</div>` : ''}
        ${a.legacy ? '<p class="info-note">旧版记录 · 只读<br>这是旧版本保存的对话，只能查看和导出。返回列表添加账号即可开始新对话。</p>' : ''}
        ${a.expired ? '<p class="info-note info-note-danger">登录已过期，重新登录后可继续对话。</p>' : ''}
      </div>${actions}`;
  }

  /* ---------- sheets ---------- */

  function sheetHtml(): { title: string; body: string } {
    const a = target();
    if (modal === 'proxy') return {
      title: '网络代理',
      body: `<p class="sheet-body-text">Hark 接口（登录、额度、对话）走此代理。当前网络连不上 Hark 时填入你的代理地址，留空为直连。修改立即生效。</p>
        <input type="url" id="proxy-url" value="${esc(state.proxyUrl)}" placeholder="http://127.0.0.1:7890 或 socks5://127.0.0.1:1080" aria-label="代理地址" enterkeyhint="done" autocapitalize="off" autocorrect="off" spellcheck="false">
        <button class="primary" data-cmd="save-proxy">保存</button>`,
    };
    if (modal === 'add') return { title: '添加 Hark 账号', body: loginChoices(state, 'new') };
    if (!a) return { title: '', body: '' };
    switch (modal) {
      case 'reauth':
        return { title: '重新登录', body: loginChoices(state, a.id) };
      case 'rename':
        return {
          title: '修改备注',
          body: `<input type="text" id="alias" maxlength="48" value="${esc(accountTitle(a))}" aria-label="账号备注" enterkeyhint="done">
            <button class="primary" data-cmd="save-rename">保存</button>`,
        };
      case 'export': {
        const md = a.messages.map((m) => `## ${m.role === 'user' ? '我' : 'Hark'}\n\n${m.content}`).join('\n\n');
        return {
          title: '导出为 Markdown',
          body: `<textarea readonly id="export-text" class="export-text" aria-label="对话文本">${esc(md)}</textarea>
            <button class="primary" data-cmd="copy-export">复制文本</button>`,
        };
      }
      case 'delete':
      case 'clear': {
        const remove = modal === 'delete';
        return {
          title: remove ? '移除这个账号？' : '清空本地对话？',
          body: `<p class="sheet-body-text">将删除「${esc(accountTitle(a))}」在本机的${remove ? '登录信息和对话' : '对话记录'}，不可撤销。不会删除 Hark 服务器上的对话。</p>
            <div class="sheet-actions">
              <button class="sheet-action sheet-action-danger sheet-action-strong" data-cmd="confirm-destructive">确认${remove ? '移除' : '清空'}</button>
            </div>`,
        };
      }
      case 'msg':
        return {
          title: '这条消息未确认送达',
          body: `<p class="sheet-body-text">它可能已经发到服务器，也可能没有。重试可能造成重复发送；删除只删本地记录。</p>
            <div class="sheet-actions">
              <button class="sheet-action" data-cmd="retry-msg" ${disabled(state.busy[a.id])}>重试发送</button>
              <button class="sheet-action sheet-action-danger" data-cmd="discard-msg" ${disabled(state.busy[a.id])}>删除本地</button>
            </div>`,
        };
      case 'abandon-send':
        return {
          title: '有待确认的请求',
          body: `<p class="sheet-body-text">发送新消息前需要先放弃待审批的请求。</p>
            <div class="sheet-actions">
              <button class="sheet-action sheet-action-strong" data-cmd="abandon-send-confirm">放弃待审批并发送</button>
            </div>`,
        };
      case 'copy':
        return {
          title: '消息',
          body: `<div class="sheet-actions">
              <button class="sheet-action" data-cmd="copy-msg">复制文本</button>
            </div>`,
        };
      default:
        return { title: '', body: '' };
    }
  }

  function paintSheet() {
    const overlay = el('overlay')!;
    const { title, body } = sheetHtml();
    overlay.innerHTML = `<div class="shade" data-cmd="close-sheet"></div>
      <div class="sheet-wrap"><section class="sheet" role="dialog" aria-modal="true">
        <h2>${esc(title)}</h2>${body}
        <div class="sheet-actions sheet-cancel">
          <button class="sheet-action sheet-action-strong" data-cmd="close-sheet">取消</button>
        </div>
      </section></div>`;
    sheetSig = modal + ':' + (modalTarget || '') + ':' + Object.values(state.busy).join(',');
    requestAnimationFrame(() => { if (modal) overlay.classList.add('open'); });
    if (modal === 'rename' || modal === 'proxy') {
      const input = el(modal === 'rename' ? 'alias' : 'proxy-url') as HTMLInputElement | null;
      if (input) { input.focus(); input.select(); }
    }
  }

  function openSheet(name: string, targetId?: string | null, clientId = '', text = '') {
    modal = name;
    modalTarget = targetId !== undefined ? targetId : (current() ? current()!.id : null);
    modalClientId = clientId;
    modalText = text;
    paintSheet();
  }

  function closeSheet() {
    if (!modal) return;
    modal = '';
    modalTarget = null;
    const overlay = el('overlay')!;
    overlay.classList.remove('open');
    window.setTimeout(() => { if (!modal) overlay.innerHTML = ''; }, 320);
  }

  function refreshSheet() {
    if (modal !== 'add' && modal !== 'reauth') return;
    const sig = modal + ':' + (modalTarget || '') + ':' + Object.values(state.busy).join(',');
    if (sig !== sheetSig) paintSheet();
  }

  /* ---------- actions ---------- */

  async function copyText(text: string, button: HTMLElement) {
    try {
      if (navigator.clipboard && navigator.clipboard.writeText) {
        await navigator.clipboard.writeText(text);
      } else {
        const area = document.createElement('textarea');
        area.value = text;
        area.style.position = 'fixed';
        area.style.opacity = '0';
        document.body.appendChild(area);
        area.select();
        const ok = document.execCommand('copy');
        document.body.removeChild(area);
        if (!ok) throw new Error('copy failed');
      }
      button.textContent = '已复制';
    } catch {
      button.textContent = '请长按文本复制';
    }
  }

  async function sendNow(a: Account) {
    const d = draft(a.id);
    const text = d.text;
    const files = d.files;
    if (!text.trim() && !files.length) return;
    scrollChatBottom = true;
    if (await api.send(a.id, text, files)) {
      drafts.delete(a.id);
      composerSig = '';
      if (current() && current()!.id === a.id) renderComposer(current()!);
    }
  }

  async function doSend(a: Account) {
    if (state.busy[a.id]) return;
    if (a.approval) {
      openSheet('abandon-send', a.id);
      return;
    }
    await sendNow(a);
  }

  /* ---------- render ---------- */

  function render(s: View) {
    state = s;
    const a = current();
    if (a && chatFor !== a.id) {
      chatFor = a.id;
      finder = false;
      query = '';
      matchIndex = 0;
      approvalExpanded = false;
      lastMessages = null;
      transcriptSig = '';
      chatHeadSig = '';
      composerSig = '';
      infoSig = '';
      nearBottom = true;
      unseen = 0;
      scrollChatBottom = true;
    }
    if (!a) chatFor = null;
    const desired: Page = !a ? 'list' : (view === 'info' && infoFor === a.id ? 'info' : 'chat');
    if (desired !== view && !animating) {
      const from = view;
      view = desired;
      animateNav(from, desired);
    }
    renderNotice();
    renderList();
    if (a) {
      renderChat(a);
      renderInfo(a);
    }
    refreshSheet();
  }

  /* ---------- gestures & scrolling ---------- */

  const swipe: RowSwipe = rowSwipe(el('list')!);
  edgeSwipe(pageEl('chat'), {
    enabled: () => view === 'chat' && !modal && !animating,
    under: () => pageEl('list'),
    onPop: () => {
      view = 'list';
      finder = false;
      query = '';
      applyPageClasses();
      api.select(null);
    },
  });
  edgeSwipe(pageEl('info'), {
    enabled: () => view === 'info' && !modal && !animating,
    under: () => pageEl('chat'),
    onPop: () => {
      view = 'chat';
      applyPageClasses();
      render(state);
    },
  });
  pullRefresh(el('list')!, el('list-inner')!, el('ptr')!, {
    enabled: () => view === 'list' && !state.loading
      && state.accounts.some((a) => !a.legacy && !a.expired),
    onRefresh: async () => {
      ptrRefreshing = true;
      renderList();
      try {
        for (const account of state.accounts) {
          if (!account.legacy && !account.expired && !state.busy[account.id]) {
            await api.refresh(account.id);
          }
        }
      } finally {
        ptrRefreshing = false;
        listSig = '';
        renderList();
      }
    },
  });

  el('history')!.addEventListener('scroll', () => {
    const history = el('history')!;
    const distance = history.scrollHeight - history.scrollTop - history.clientHeight;
    const was = nearBottom;
    nearBottom = distance < 80;
    if (nearBottom && !was) unseen = 0;
    updateScrollDown();
  }, { passive: true });

  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState === 'visible') api.foreground();
  });

  /* ---------- input events ---------- */

  root.addEventListener('input', (e) => {
    const input = e.target as HTMLInputElement | HTMLTextAreaElement;
    if (input.id === 'list-query') {
      listQuery = input.value;
      const cancel = root.querySelector<HTMLElement>('[data-cmd="list-search-cancel"]');
      if (cancel) cancel.hidden = !listQuery;
      renderList();
      return;
    }
    const a = current();
    if (!a) return;
    if (input.id === 'finder-query') {
      query = input.value.trim();
      matchIndex = 0;
      transcriptSig = '';
      renderTranscript(a);
      if (matches.length) jumpToMatch(0);
      return;
    }
    if (input.id === 'draft') {
      draft(a.id).text = input.value;
      autogrow(input as HTMLTextAreaElement);
      renderComposer(a);
    }
  });

  root.addEventListener('keydown', (e) => {
    const input = e.target as HTMLElement;
    if (e.key !== 'Enter') return;
    if (input.id === 'alias' || input.id === 'proxy-url') {
      e.preventDefault();
      const save = root.querySelector<HTMLElement>(
        input.id === 'alias' ? '[data-cmd="save-rename"]' : '[data-cmd="save-proxy"]');
      if (save) save.click();
    } else if (input.id === 'finder-query') {
      e.preventDefault();
      jumpToMatch(1);
    }
  });

  root.addEventListener('change', async (e) => {
    const input = e.target as HTMLInputElement;
    const a = current();
    if (input.id !== 'upload' || !a || !input.files || !input.files.length) return;
    const d = draft(a.id);
    const files = Array.from(input.files);
    input.value = '';
    if (d.reading) return;
    const total = d.files.reduce((sum, f) => sum + f.size, 0) + files.reduce((sum, f) => sum + f.size, 0);
    if (d.files.length + files.length > 3 || files.some((f) => !f.size) || total > 20 * 1024 * 1024) {
      localError = '最多 3 个非空附件，合计不超过 20 MB';
      shownNotice = '';
      renderNotice();
      return;
    }
    d.reading = true;
    renderComposer(a);
    try {
      for (const file of files) {
        const dataBase64 = await new Promise<string>((resolve, reject) => {
          const reader = new FileReader();
          reader.onerror = reader.onabort = () => reject(new Error('read failed'));
          reader.onload = () => resolve(String(reader.result).split(',')[1]);
          reader.readAsDataURL(file);
        });
        d.files.push({ name: file.name, mimeType: file.type, size: file.size, dataBase64 });
      }
    } catch {
      if (state.active === a.id) {
        localError = '无法读取附件';
        shownNotice = '';
        renderNotice();
      }
    } finally {
      d.reading = false;
      if (current() && current()!.id === a.id) renderComposer(current()!);
    }
  });

  // Long-press a bubble to copy it.
  root.addEventListener('touchstart', (e) => {
    const bubble = (e.target as HTMLElement).closest<HTMLElement>('[data-copy-index]');
    const a = current();
    if (!bubble || !a || modal) return;
    const index = Number(bubble.dataset.copyIndex);
    const message = a.messages[index];
    if (!message || !message.content) return;
    window.clearTimeout(longPressTimer);
    longPressTimer = window.setTimeout(() => { swallowClick = true; openSheet('copy', a.id, '', message.content); }, 550);
  }, { passive: true });
  const cancelLongPress = () => window.clearTimeout(longPressTimer);
  root.addEventListener('touchmove', cancelLongPress, { passive: true });
  root.addEventListener('touchend', cancelLongPress);
  root.addEventListener('contextmenu', (e) => {
    if ((e.target as HTMLElement).closest('.bubble')) e.preventDefault();
  });

  /* ---------- clicks ---------- */

  root.addEventListener('click', async (e) => {
    if (swallowClick) { swallowClick = false; return; }
    const button = (e.target as HTMLElement).closest<HTMLElement>('[data-cmd]');
    if (!button || (button as HTMLButtonElement).disabled) return;
    const cmd = button.dataset.cmd || '';
    const id = button.dataset.id;
    const a = current();

    switch (cmd) {
      case 'close-sheet': closeSheet(); return;
      case 'dismiss':
        localError = '';
        shownNotice = '';
        api.dismiss();
        renderNotice();
        return;
      case 'reload': await api.reload(); return;
      case 'add': openSheet('add', null); return;
      case 'proxy': openSheet('proxy', modalTarget); return;
      case 'save-proxy': {
        const input = el('proxy-url') as HTMLInputElement | null;
        const url = input ? input.value.trim() : '';
        if (await api.setProxy(url)) {
          closeSheet();
          listSig = '';
          infoSig = '';
          render(state);
        }
        return;
      }
      case 'google':
      case 'apple':
      case 'email': {
        const loginId = modal === 'reauth' && modalTarget ? modalTarget : undefined;
        closeSheet();
        await api.login(cmd, loginId);
        return;
      }
      case 'list-search-cancel': {
        listQuery = '';
        const input = el('list-query') as HTMLInputElement | null;
        if (input) { input.value = ''; input.blur(); }
        button.hidden = true;
        renderList();
        return;
      }
      case 'select': {
        if (!id) return;
        const openRow = swipe.openRow();
        if (openRow && openRow.dataset.row === id) { swipe.closeOpen(); return; }
        swipe.closeOpen();
        api.select(id);
        return;
      }
      case 'row-rename': swipe.closeOpen(); openSheet('rename', id); return;
      case 'row-export': swipe.closeOpen(); openSheet('export', id); return;
      case 'row-remove': swipe.closeOpen(); openSheet('delete', id); return;
      case 'back':
        finder = false;
        query = '';
        api.select(null);
        return;
      case 'info': if (a) goInfo(a); return;
      case 'info-back': popInfo(); return;
      case 'finder-open':
        finder = true;
        query = '';
        matchIndex = 0;
        chatHeadSig = '';
        composerSig = '';
        transcriptSig = '';
        if (a) renderChat(a);
        return;
      case 'finder-close':
        finder = false;
        query = '';
        chatHeadSig = '';
        composerSig = '';
        transcriptSig = '';
        if (a) renderChat(a);
        return;
      case 'finder-prev': jumpToMatch(-1); return;
      case 'finder-next': jumpToMatch(1); return;
      case 'scroll-down': scrollHistoryToBottom(); return;
      case 'approval-expand':
        approvalExpanded = !approvalExpanded;
        transcriptSig = '';
        if (a) renderTranscript(a);
        return;
      case 'url': if (button.dataset.link) await api.open(button.dataset.link); return;
      case 'copy-export': {
        const area = el('export-text') as HTMLTextAreaElement | null;
        if (area) { area.select(); await copyText(area.value, button); }
        return;
      }
      case 'copy-msg': {
        await copyText(modalText, button);
        window.setTimeout(closeSheet, 450);
        return;
      }
      case 'save-rename': {
        const t = target();
        const input = el('alias') as HTMLInputElement | null;
        if (!t || !input) return;
        const alias = input.value;
        closeSheet();
        listSig = '';
        infoSig = '';
        await api.rename(t.id, alias);
        return;
      }
      case 'confirm-destructive': {
        const t = target();
        if (!t) return;
        const remove = modal === 'delete';
        closeSheet();
        if (await (remove ? api.remove(t.id) : api.clear(t.id))) {
          drafts.delete(t.id);
          listSig = '';
          infoSig = '';
          transcriptSig = '';
          composerSig = '';
          if (remove && view === 'info') popInfo();
          render(state);
        }
        return;
      }
      case 'retry-msg': {
        const t = target();
        const clientId = modalClientId;
        closeSheet();
        if (t && clientId) await api.retry(t.id, clientId);
        return;
      }
      case 'discard-msg': {
        const t = target();
        const clientId = modalClientId;
        closeSheet();
        if (t && clientId) await api.discard(t.id, clientId);
        return;
      }
      case 'abandon-send-confirm': {
        const t = target();
        closeSheet();
        if (t && await api.abandonApproval(t.id)) await sendNow(t);
        return;
      }
      default:
        break;
    }

    if (!a) return;
    const d = draft(a.id);
    switch (cmd) {
      case 'refresh': await api.refresh(a.id); break;
      case 'sync': await api.sync(a.id); break;
      case 'reauth': openSheet('reauth', a.id); break;
      case 'rename': openSheet('rename', a.id); break;
      case 'export': openSheet('export', a.id); break;
      case 'clear': openSheet('clear', a.id); break;
      case 'delete': openSheet('delete', a.id); break;
      case 'attach': {
        const upload = el('upload');
        if (upload) upload.click();
        break;
      }
      case 'drop':
        d.files.splice(Number(button.dataset.index), 1);
        renderComposer(a);
        break;
      case 'clear-files':
        d.files = [];
        renderComposer(a);
        break;
      case 'send': await doSend(a); break;
      case 'stop': await api.stop(a.id); break;
      case 'approve':
        scrollChatBottom = nearBottom;
        await api.approve(a.id, Number(button.dataset.index));
        break;
      case 'abandon': await api.abandonApproval(a.id); break;
      case 'msg-alert': openSheet('msg', a.id, button.dataset.client || ''); break;
      default: break;
    }
  });

  applyPageClasses();
  return render;
}
