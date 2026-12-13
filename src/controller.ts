import type { API, View, Account, Upload } from './model';
import { needsSync } from './format';

export interface Progress { id: string; request: string; text: string }
export type Call = <T>(name: string, args?: Record<string, unknown>) => Promise<T>;

export function controller(call: Call, draw: (s: View) => void) {
  const s: View = { accounts: [], active: null, loading: false, error: '', loadError: '', proxyUrl: '', notice: '', busy: {}, progress: {} };
  const jobs = new Map<string, string>();
  const errors = new Map<string, string>();
  const notices = new Map<string, string>();

  function render() {
    s.error = errors.get(s.active ?? 'new') ?? '';
    s.notice = notices.get(s.active ?? 'new') ?? '';
    draw(s);
  }
  function select(id: string | null) { s.active = id; render(); }
  function dismiss() {
    errors.delete(s.active ?? 'new');
    notices.delete(s.active ?? 'new');
    render();
  }
  function report(id: string, err: unknown) {
    errors.set(id, String(err));
    if (!s.active && id !== 'new') errors.set('new', String(err));
  }
  /** A backend `notice` is transient: keep it as a toast, never in the record. */
  function takeNotice(id: string, account: Account | null | undefined) {
    if (account && account.notice) {
      notices.set(id, account.notice);
      if (!s.active && id !== 'new') notices.set('new', account.notice);
      account.notice = null;
    }
  }

  async function reload() {
    if (s.loading || jobs.size) return false;
    s.loading = true; errors.clear(); render();
    try {
      s.accounts = await call<Account[]>('get_manager_state');
      s.loadError = '';
      try { s.proxyUrl = (await call<string | null>('get_proxy_url')) || ''; } catch { /* keep last known */ }
      for (const account of s.accounts) takeNotice(account.id, account);
      if (!s.accounts.some((a) => a.id === s.active)) s.active = null;
      return true;
    } catch (e) { s.loadError = String(e); report(s.active ?? 'new', e); return false; }
    finally { s.loading = false; render(); }
  }

  async function mutate(id: string, action: string, cmd: string, args: Record<string, unknown> = {}) {
    if (s.loading || jobs.has(id)) return false;
    if (id !== 'new' && !s.accounts.some((a) => a.id === id && !a.legacy)) return false;
    if (action === 'login' && Object.values(s.busy).includes('login')) return false;
    const request = crypto.randomUUID();
    const from = s.active;
    jobs.set(id, request); s.busy[id] = action; errors.delete(id); errors.delete('new'); render();
    try {
      const result = await call<Account | null>(cmd, { id: id === 'new' ? null : id, request, ...args });
      if (jobs.get(id) !== request) return false;
      if (action === 'delete') {
        s.accounts = s.accounts.filter((a) => a.id !== id);
        if (s.active === id) s.active = null;
      } else {
        if (!result || result.legacy || !result.id || (id !== 'new' && result.id !== id)) throw Error('账号响应不匹配');
        takeNotice(result.id, result);
        if (id === 'new') {
          s.accounts = [result, ...s.accounts];
          if (s.active === from) s.active = result.id;
        } else s.accounts = s.accounts.map((a) => (a.id === id ? result : a));
      }
      return true;
    } catch (e) {
      report(id, e);
      // An expired authorization or deferred Keychain deletion may be persisted
      // even on error. Reconcile this one record, not unrelated in-flight jobs.
      if (id !== 'new') try {
        const row = (await call<Account[]>('get_manager_state')).find((a) => a.id === id);
        if (row) { takeNotice(id, row); s.accounts = s.accounts.map((a) => (a.id === id ? row : a)); }
        else if (action === 'delete') {
          s.accounts = s.accounts.filter((a) => a.id !== id);
          if (s.active === id) { s.active = null; report('new', e); }
        }
      } catch { /* Preserve the original failure. */ }
      return false;
    } finally {
      jobs.delete(id); delete s.busy[id]; delete s.progress[id]; render();
    }
  }

  function progress(p: Progress) {
    if (jobs.get(p.id) !== p.request || !['send', 'approval'].includes(s.busy[p.id])) return;
    s.progress[p.id] = p.text;
    if (s.active === p.id) render();
  }

  /**
   * Reconcile unconfirmed outgoing messages when nothing else is running for
   * the account. Sync uses the 'refresh' busy action: it is not stoppable and
   * must not light up the stop button or accept stream progress.
   */
  function maybeSync(id: string | null) {
    if (!id || s.loading || jobs.has(id)) return;
    const account = s.accounts.find((a) => a.id === id);
    if (account && needsSync(account)) void api.sync(id);
  }

  const api: API = {
    select, dismiss, reload,
    login: (provider, id) => mutate(id ?? 'new', 'login', 'login_hark', { provider }),
    rename: (id, alias) => mutate(id, 'edit', 'rename_account', { alias }),
    refresh: (id) => mutate(id, 'refresh', 'trigger_quota_sync'),
    remove: (id) => mutate(id, 'delete', 'remove_account'),
    clear: (id) => mutate(id, 'clear', 'clear_direct_chat'),
    approve: (id, index) => mutate(id, 'approval', 'resolve_direct_approval', { index }),
    abandonApproval: (id) => mutate(id, 'approval', 'abandon_direct_approval'),
    discard: (id, clientId) => mutate(id, 'edit', 'discard_direct_message', { clientId }),
    sync: (id) => mutate(id, 'refresh', 'sync_direct_chat'),
    async send(id, text, files: Upload[]) {
      const ok = await mutate(id, 'send', 'send_direct_message', {
        text, files, timezone: Intl.DateTimeFormat().resolvedOptions().timeZone,
      });
      // A send that ended unknown/failed may still have landed server-side;
      // reconcile pending/unknown messages instead of guessing.
      maybeSync(id);
      return ok;
    },
    async retry(id, clientId) {
      const ok = await mutate(id, 'send', 'retry_direct_message', { clientId });
      maybeSync(id);
      return ok;
    },
    foreground() {
      maybeSync(s.active);
    },
    async setProxy(url) {
      try {
        s.proxyUrl = (await call<string | null>('set_proxy_url', { url })) || '';
        errors.delete(s.active ?? 'new'); errors.delete('new');
        render();
        return true;
      } catch (e) { report(s.active ?? 'new', e); render(); return false; }
    },
    async stop(id) {
      const request = jobs.get(id), was = s.busy[id];
      if (!request || !['send', 'approval'].includes(was)) return false;
      s.busy[id] = 'stop'; render();
      try { await call('cancel_direct_message', { id, request }); return true; }
      catch (e) { if (jobs.get(id) === request) { s.busy[id] = was; report(id, e); render(); } return false; }
    },
    async open(url) {
      try {
        if (!/^https:\/\//i.test(url)) throw Error('仅支持 HTTPS 链接');
        await call('open_external_url', { url }); return true;
      } catch (e) { report(s.active ?? 'new', e); render(); return false; }
    },
  };
  return { api, progress };
}
