import { describe, expect, it } from 'vitest';
import { controller, type Call } from '../src/controller';
import type { Account, View } from '../src/model';

function account(partial: Partial<Account> = {}): Account {
  return {
    id: 'a1', alias: '主号', email: 'a@example.com',
    legacy: false, expired: false, quota: null, messages: [],
    ...partial,
  };
}

interface RecordedCall { name: string; args: Record<string, unknown> }
type Handler = (args: Record<string, unknown>) => unknown;

/** Fake invoke: records every call, answers from per-command handlers. */
function harness(handlers: Record<string, Handler>) {
  const calls: RecordedCall[] = [];
  let view: View | null = null;
  const call: Call = async <T>(name: string, args: Record<string, unknown> = {}): Promise<T> => {
    calls.push({ name, args });
    const handler = handlers[name];
    if (!handler) throw new Error(`unexpected invoke ${name}`);
    return handler(args) as T;
  };
  const session = controller(call, (s) => { view = s; });
  return { calls, session, view: () => view! };
}

async function loaded(handlers: Record<string, Handler>, accounts: Account[]) {
  const h = harness({ get_manager_state: () => accounts, ...handlers });
  await h.session.api.reload();
  return h;
}

describe('reload and notice surfacing', () => {
  it('loads accounts and surfaces a backend notice as a toast for the active account', async () => {
    const h = await loaded({}, [account({ notice: '额度已重置' })]);
    h.session.api.select('a1');
    expect(h.view().notice).toBe('额度已重置');
    // The transient notice is stripped from the stored record.
    expect(h.view().accounts[0].notice).toBeNull();
    h.session.api.dismiss();
    expect(h.view().notice).toBe('');
  });

  it('surfaces a mutate notice and keeps it off the record', async () => {
    const h = await loaded(
      { trigger_quota_sync: () => account({ notice: '已刷新' }) },
      [account()],
    );
    h.session.api.select('a1');
    await h.session.api.refresh('a1');
    expect(h.view().notice).toBe('已刷新');
    expect(h.view().accounts[0].notice).toBeNull();
  });
});

describe('proxy setting and load error', () => {
  it('loads the persisted proxy and applies changes immediately', async () => {
    const h = await loaded({
      get_proxy_url: () => 'http://127.0.0.1:7890/',
      set_proxy_url: (args) => args.url || null,
    }, [account()]);
    expect(h.view().proxyUrl).toBe('http://127.0.0.1:7890/');
    expect(await h.session.api.setProxy('socks5://127.0.0.1:1080')).toBe(true);
    expect(h.view().proxyUrl).toBe('socks5://127.0.0.1:1080');
    expect(await h.session.api.setProxy('')).toBe(true);
    expect(h.view().proxyUrl).toBe('');
  });

  it('records the load failure cause separately from action errors', async () => {
    const h = harness({
      get_manager_state: () => { throw new Error('本地数据损坏，未覆盖原文件'); },
    });
    expect(await h.session.api.reload()).toBe(false);
    expect(h.view().loadError).toContain('本地数据损坏');
  });
});

describe('mutate busy state and progress gating', () => {
  it('marks busy, rejects a second job for the same account, then clears', async () => {
    let release!: (a: Account) => void;
    const pending = new Promise<Account>((resolve) => { release = resolve; });
    const h = await loaded({ send_direct_message: () => pending }, [account()]);
    h.session.api.select('a1');

    const sending = h.session.api.send('a1', '你好', []);
    expect(h.view().busy.a1).toBe('send');

    const second = await h.session.api.refresh('a1');
    expect(second).toBe(false);
    expect(h.calls.filter((c) => c.name === 'trigger_quota_sync')).toHaveLength(0);

    release(account({ messages: [{ role: 'user', content: '你好', createdAtMs: 1, state: 'synced' }] }));
    expect(await sending).toBe(true);
    expect(h.view().busy.a1).toBeUndefined();
    expect(h.view().progress.a1).toBeUndefined();
  });

  it('accepts progress only for the running send/approval request', async () => {
    let release!: (a: Account) => void;
    const pending = new Promise<Account>((resolve) => { release = resolve; });
    const h = await loaded({ send_direct_message: () => pending }, [account()]);
    h.session.api.select('a1');
    const sending = h.session.api.send('a1', 'hi', []);
    const request = h.calls.find((c) => c.name === 'send_direct_message')!.args.request as string;

    h.session.progress({ id: 'a1', request: 'wrong', text: '不应出现' });
    expect(h.view().progress.a1).toBeUndefined();
    h.session.progress({ id: 'a1', request, text: '部分回复' });
    expect(h.view().progress.a1).toBe('部分回复');

    release(account());
    await sending;
    h.session.progress({ id: 'a1', request, text: '迟到' });
    expect(h.view().progress.a1).toBeUndefined();
  });

  it('blocks mutations on legacy accounts', async () => {
    const h = await loaded({}, [account({ legacy: true })]);
    expect(await h.session.api.refresh('a1')).toBe(false);
    expect(h.calls.filter((c) => c.name === 'trigger_quota_sync')).toHaveLength(0);
  });
});

describe('error reconcile', () => {
  it('reconciles the record from the backend after a failed mutate', async () => {
    let state = [account()];
    const h = harness({
      get_manager_state: () => state,
      send_direct_message: () => { throw new Error('网络错误'); },
    });
    await h.session.api.reload();
    h.session.api.select('a1');
    state = [account({ expired: true })]; // backend persisted the expiry
    expect(await h.session.api.send('a1', 'hi', [])).toBe(false);
    expect(h.view().accounts[0].expired).toBe(true);
    expect(h.view().error).toContain('网络错误');
    expect(h.view().busy.a1).toBeUndefined();
  });
});

describe('stop', () => {
  it('cancels the running request and refuses when idle', async () => {
    let release!: (a: Account) => void;
    const pending = new Promise<Account>((resolve) => { release = resolve; });
    const h = await loaded(
      { send_direct_message: () => pending, cancel_direct_message: () => null },
      [account()],
    );
    h.session.api.select('a1');
    expect(await h.session.api.stop('a1')).toBe(false);

    const sending = h.session.api.send('a1', 'hi', []);
    const request = h.calls.find((c) => c.name === 'send_direct_message')!.args.request;
    expect(await h.session.api.stop('a1')).toBe(true);
    expect(h.view().busy.a1).toBe('stop');
    const cancel = h.calls.find((c) => c.name === 'cancel_direct_message')!;
    expect(cancel.args).toEqual({ id: 'a1', request });

    release(account());
    await sending;
    expect(h.view().busy.a1).toBeUndefined();
  });
});

describe('approval escape hatch and message repair APIs', () => {
  it('invokes the contracted commands with clientId where required', async () => {
    const h = await loaded({
      abandon_direct_approval: () => account(),
      retry_direct_message: () => account(),
      discard_direct_message: () => account(),
      sync_direct_chat: () => account(),
    }, [account()]);
    h.session.api.select('a1');

    await h.session.api.abandonApproval('a1');
    await h.session.api.retry('a1', 'c-9');
    await h.session.api.discard('a1', 'c-9');
    await h.session.api.sync('a1');

    const byName = (name: string) => h.calls.find((c) => c.name === name)!;
    expect(byName('abandon_direct_approval').args.id).toBe('a1');
    expect(byName('retry_direct_message').args.clientId).toBe('c-9');
    expect(byName('discard_direct_message').args.clientId).toBe('c-9');
    expect(byName('sync_direct_chat').args.id).toBe('a1');
    for (const name of ['abandon_direct_approval', 'retry_direct_message', 'discard_direct_message', 'sync_direct_chat']) {
      expect(typeof byName(name).args.request).toBe('string');
    }
  });

  it('uses approval busy for abandon and refresh busy for sync', async () => {
    const seen: string[] = [];
    let h: ReturnType<typeof harness>;
    const probe = () => { seen.push(h.view().busy.a1); return account(); };
    h = await loaded({
      abandon_direct_approval: probe,
      sync_direct_chat: probe,
      retry_direct_message: probe,
    }, [account()]);
    h.session.api.select('a1');
    await h.session.api.abandonApproval('a1');
    await h.session.api.sync('a1');
    await h.session.api.retry('a1', 'c1');
    expect(seen).toEqual(['approval', 'refresh', 'send']);
  });
});

describe('sync triggers', () => {
  const unknownMsg = { role: 'user' as const, content: 'hi', createdAtMs: 1, clientId: 'c1', state: 'unknown' as const };

  it('syncs the active account on foreground when messages are unconfirmed', async () => {
    const h = await loaded(
      { sync_direct_chat: () => account({ messages: [{ ...unknownMsg, state: 'synced' as const }] }) },
      [account({ messages: [unknownMsg] })],
    );
    h.session.api.select('a1');
    h.session.api.foreground();
    await Promise.resolve();
    expect(h.calls.filter((c) => c.name === 'sync_direct_chat')).toHaveLength(1);
  });

  it('does not sync on foreground when everything is confirmed', async () => {
    const h = await loaded(
      { sync_direct_chat: () => account() },
      [account({ messages: [{ ...unknownMsg, state: 'synced' as const }] })],
    );
    h.session.api.select('a1');
    h.session.api.foreground();
    await Promise.resolve();
    expect(h.calls.filter((c) => c.name === 'sync_direct_chat')).toHaveLength(0);
  });

  it('syncs after a send ends unknown, but not after a confirmed send', async () => {
    const h = await loaded({
      send_direct_message: () => account({ messages: [unknownMsg] }),
      sync_direct_chat: () => account({ messages: [{ ...unknownMsg, state: 'synced' as const }] }),
    }, [account()]);
    h.session.api.select('a1');
    await h.session.api.send('a1', 'hi', []);
    await Promise.resolve();
    expect(h.calls.filter((c) => c.name === 'sync_direct_chat')).toHaveLength(1);

    const h2 = await loaded({
      send_direct_message: () => account({ messages: [{ ...unknownMsg, state: 'sent' as const }] }),
      sync_direct_chat: () => account(),
    }, [account()]);
    h2.session.api.select('a1');
    await h2.session.api.send('a1', 'hi', []);
    await Promise.resolve();
    expect(h2.calls.filter((c) => c.name === 'sync_direct_chat')).toHaveLength(0);
  });

  it('does not start a sync while another job is running', async () => {
    let release!: (a: Account) => void;
    const pending = new Promise<Account>((resolve) => { release = resolve; });
    const h = await loaded(
      { send_direct_message: () => pending, sync_direct_chat: () => account() },
      [account({ messages: [unknownMsg] })],
    );
    h.session.api.select('a1');
    const sending = h.session.api.send('a1', 'hi', []);
    h.session.api.foreground();
    await Promise.resolve();
    expect(h.calls.filter((c) => c.name === 'sync_direct_chat')).toHaveLength(0);
    release(account({ messages: [{ ...unknownMsg, state: 'synced' as const }] }));
    await sending;
  });
});
