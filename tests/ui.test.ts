// @vitest-environment happy-dom
import { describe, expect, it } from 'vitest';
import { mount } from '../src/ui';
import type { API, Account, View } from '../src/model';

const now = Date.now();
function accounts(): Account[] {
  return [
    {
      id: 'a1', alias: '主号', email: 'a@example.com', legacy: false, expired: false,
      quota: {
        planLabel: '每日', planValue: '42/100', planUsedPercent: 42,
        extraLabel: '每月', extraValue: '82/100', extraUsedPercent: 82,
      },
      messages: [
        { role: 'user', content: '你好 Hark', createdAtMs: now - 120000, state: 'synced', clientId: 'c0' },
        { role: 'assistant', content: '你好，有什么可以帮你？', createdAtMs: now - 110000 },
        { role: 'user', content: '这条没确认', createdAtMs: now - 60000, state: 'unknown', clientId: 'c1' },
      ],
      approval: { summary: 'rm -rf /tmp/x', options: [{ label: '允许', destructive: false }, { label: '拒绝', destructive: true }] },
    },
    {
      id: 'a2', alias: '备用', email: 'b@example.com', legacy: false, expired: true,
      quota: null, messages: [],
    },
    {
      id: 'old1', alias: '旧记录', email: null, legacy: true, expired: false,
      quota: null, messages: [{ role: 'assistant', content: '旧回复', createdAtMs: now - 86400000 }],
    },
  ];
}

function harness() {
  const calls: string[] = [];
  const record = (name: string) => async (...args: unknown[]) => {
    calls.push(name + ':' + args.map((a) => (typeof a === 'string' ? a : '')).join(','));
    return true;
  };
  const api: API = {
    select: (id) => { calls.push('select:' + id); },
    dismiss: () => { calls.push('dismiss'); },
    foreground: () => { calls.push('foreground'); },
    reload: record('reload'), login: record('login'), refresh: record('refresh'),
    remove: record('remove'), clear: record('clear'), stop: record('stop'),
    rename: record('rename'), send: record('send'), approve: record('approve'),
    open: record('open'), abandonApproval: record('abandonApproval'),
    retry: record('retry'), discard: record('discard'), sync: record('sync'),
    setProxy: record('setProxy'),
  };
  const root = document.createElement('div');
  document.body.appendChild(root);
  const render = mount(root, api);
  const view = (partial: Partial<View> = {}): View => ({
    accounts: accounts(), active: null, loading: false, error: '', notice: '',
    loadError: '', proxyUrl: '', busy: {}, progress: {}, ...partial,
  });
  const tick = () => new Promise((resolve) => setTimeout(resolve, 0));
  return { root, render, view, calls, tick };
}

describe('chat list page', () => {
  it('renders rows with quota summary, expired badge and legacy section', () => {
    const h = harness();
    h.render(h.view());
    const rows = h.root.querySelectorAll('.row');
    expect(rows).toHaveLength(3);
    // A pending approval takes over the second line.
    expect(h.root.querySelector('[data-row="a1"] .row-summary')!.textContent).toContain('待确认请求');
    const calm = accounts();
    calm[0].approval = null;
    h.render(h.view({ accounts: calm }));
    expect(h.root.textContent).toContain('每日剩 58%');
    expect(h.root.textContent).toContain('每月剩 18%');
    expect(h.root.querySelector('.badge-danger')!.textContent).toBe('!');
    expect(h.root.textContent).toContain('旧版记录 · 只读');
    // Legacy rows expose export only.
    const legacyRow = h.root.querySelector('[data-row="old1"]')!;
    expect(legacyRow.querySelectorAll('.row-action')).toHaveLength(1);
    expect(h.root.querySelector('[data-row="a1"]')!.querySelectorAll('.row-action')).toHaveLength(3);
  });

  it('filters accounts by alias/email from the search field', () => {
    const h = harness();
    h.render(h.view());
    const input = h.root.querySelector<HTMLInputElement>('#list-query')!;
    input.value = 'b@example';
    input.dispatchEvent(new Event('input', { bubbles: true }));
    expect(h.root.querySelectorAll('.row')).toHaveLength(1);
    expect(h.root.textContent).toContain('备用');
  });

  it('shows the welcome login when there are no accounts', () => {
    const h = harness();
    h.render(h.view({ accounts: [] }));
    expect(h.root.textContent).toContain('使用 Google 登录');
    expect(h.root.textContent).toContain('使用 Apple 登录');
    expect(h.root.textContent).toContain('使用邮箱登录');
    expect(h.root.textContent).toContain('网络代理');
    expect(h.root.textContent).toContain('未设置（直连）');
  });
});

describe('load failure and proxy setting', () => {
  it('shows the real load error cause, not a bare failure label', () => {
    const h = harness();
    h.render(h.view({ accounts: [], loadError: '本地数据损坏，未覆盖原文件' }));
    expect(h.root.textContent).toContain('载入失败');
    expect(h.root.textContent).toContain('本地数据损坏，未覆盖原文件');
  });

  it('keeps the welcome screen when only login failed', () => {
    const h = harness();
    h.render(h.view({ accounts: [], error: '无法发起 Hark 登录：连接超时' }));
    expect(h.root.textContent).toContain('使用 Google 登录');
    expect(h.root.textContent).not.toContain('载入失败');
  });

  it('opens the proxy sheet from the login screen and saves', async () => {
    const h = harness();
    h.render(h.view({ accounts: [], proxyUrl: 'http://127.0.0.1:7890/' }));
    expect(h.root.textContent).toContain('http://127.0.0.1:7890');
    h.root.querySelector<HTMLElement>('[data-cmd="proxy"]')!.click();
    await h.tick();
    const input = h.root.querySelector<HTMLInputElement>('#proxy-url')!;
    expect(input).not.toBeNull();
    input.value = 'socks5://127.0.0.1:1080';
    h.root.querySelector<HTMLElement>('[data-cmd="save-proxy"]')!.click();
    await h.tick();
    expect(h.calls).toContain('setProxy:socks5://127.0.0.1:1080');
  });
});

describe('chat page', () => {
  it('renders bubbles with ticks, unknown alert and the approval card', async () => {
    const h = harness();
    h.render(h.view({ active: 'a1' }));
    expect(h.root.querySelectorAll('.bubble')).toHaveLength(4); // 3 messages + approval
    expect(h.root.querySelector('.msg-alert')).not.toBeNull();
    expect(h.root.textContent).toContain('需要审批');
    expect(h.root.textContent).toContain('稍后处理 · 继续对话');
    expect(h.root.querySelector('.pinned')).not.toBeNull(); // monthly remaining 18% < 20

    const abandon = Array.from(h.root.querySelectorAll<HTMLElement>('.inline-btn'))
      .find((b) => b.textContent!.includes('稍后处理'))!;
    abandon.click();
    await h.tick();
    expect(h.calls).toContain('abandonApproval:a1');
  });

  it('opens the retry/discard sheet from the red alert', async () => {
    const h = harness();
    h.render(h.view({ active: 'a1' }));
    h.root.querySelector<HTMLElement>('.msg-alert')!.click();
    await h.tick();
    expect(h.root.textContent).toContain('重试发送');
    h.root.querySelector<HTMLElement>('[data-cmd="retry-msg"]')!.click();
    await h.tick();
    expect(h.calls).toContain('retry:a1,c1');
  });

  it('asks before sending while an approval is pending', async () => {
    const h = harness();
    h.render(h.view({ active: 'a1' }));
    const draft = h.root.querySelector<HTMLTextAreaElement>('#draft')!;
    draft.value = '新消息';
    draft.dispatchEvent(new Event('input', { bubbles: true }));
    h.root.querySelector<HTMLElement>('[data-cmd="send"]')!.click();
    await h.tick();
    expect(h.root.textContent).toContain('放弃待审批并发送');
    h.root.querySelector<HTMLElement>('[data-cmd="abandon-send-confirm"]')!.click();
    await h.tick();
    await h.tick();
    expect(h.calls).toContain('abandonApproval:a1');
    expect(h.calls.some((c) => c.startsWith('send:a1'))).toBe(true);
  });

  it('shows typing indicator then streaming text', () => {
    const h = harness();
    h.render(h.view({ active: 'a1', busy: { a1: 'send' } }));
    expect(h.root.querySelector('#stream-typing')).not.toBeNull();
    h.render(h.view({ active: 'a1', busy: { a1: 'send' }, progress: { a1: '部分回复…' } }));
    return new Promise<void>((resolve) => {
      requestAnimationFrame(() => {
        expect(h.root.querySelector('#stream-text')!.textContent).toBe('部分回复…');
        resolve();
      });
    });
  });

  it('replaces the composer with re-login for expired accounts', () => {
    const h = harness();
    h.render(h.view({ active: 'a2' }));
    expect(h.root.querySelector('#compose')!.textContent).toContain('重新登录');
    expect(h.root.querySelector('#draft')).toBeNull();
  });

  it('keeps legacy accounts read-only', () => {
    const h = harness();
    h.render(h.view({ active: 'old1' }));
    expect(h.root.querySelector('#compose')!.textContent).toContain('旧版只读记录');
    expect(h.root.querySelector('#draft')).toBeNull();
  });
});

describe('info page and finder', () => {
  it('pushes the info page with quota bars and account actions', async () => {
    const h = harness();
    h.render(h.view({ active: 'a1' }));
    h.root.querySelector<HTMLElement>('.chat-title')!.click();
    await h.tick();
    expect(h.root.querySelector('#page-info')!.classList.contains('page-top')).toBe(true);
    expect(h.root.querySelectorAll('#info .bar-fill')).toHaveLength(2);
    expect(h.root.querySelector('#info')!.textContent).toContain('同步对话');
    h.root.querySelector<HTMLElement>('#info [data-cmd="sync"]')!.click();
    await h.tick();
    expect(h.calls).toContain('sync:a1');
  });

  it('searches inside the chat with a match counter', async () => {
    const h = harness();
    h.render(h.view({ active: 'a1' }));
    h.root.querySelector<HTMLElement>('[data-cmd="finder-open"]')!.click();
    await h.tick();
    const input = h.root.querySelector<HTMLInputElement>('#finder-query')!;
    input.value = '你好';
    input.dispatchEvent(new Event('input', { bubbles: true }));
    expect(h.root.querySelector('#finder-count')!.textContent).toBe('1 / 2');
    expect(h.root.querySelectorAll('#messages mark').length).toBeGreaterThan(0);
  });

  it('surfaces error notices with a dismiss button', async () => {
    const h = harness();
    h.render(h.view({ active: 'a1', error: '网络错误' }));
    expect(h.root.querySelector('#notice')!.textContent).toContain('网络错误');
    h.root.querySelector<HTMLElement>('[data-cmd="dismiss"]')!.click();
    await h.tick();
    expect(h.calls).toContain('dismiss');
  });
});
