export type Provider = 'apple' | 'google' | 'email';
export interface Upload { name: string; mimeType: string; dataBase64: string; size: number }

/** Delivery state of an outgoing message. Absent on historical/legacy records. */
export type MsgState = 'pending' | 'sent' | 'synced' | 'failed' | 'unknown';

export interface Message {
  role: 'user' | 'assistant'; content: string; createdAtMs: number;
  media?: { kind: string; url: string; name?: string | null }[];
  /** Local outbox id, present while the message is tracked locally. */
  clientId?: string | null;
  state?: MsgState | null;
  /** Id assigned by the server once the message is confirmed there. */
  serverId?: string | null;
}

export interface QuotaDetail {
  planLabel: string; planValue: string; planSubtext?: string | null; planUsedPercent?: number | null;
  extraLabel?: string | null; extraValue?: string | null; extraSubtext?: string | null; extraUsedPercent?: number | null;
}

export interface Account {
  id: string; alias: string; email?: string | null; legacy: boolean; expired: boolean;
  quota?: QuotaDetail | null;
  messages: Message[];
  approval?: { summary: string; options: { label: string; destructive: boolean }[] } | null;
  /** Transient human-readable note from the backend; surfaced as a toast, then dropped. */
  notice?: string | null;
}

export interface View {
  accounts: Account[]; active: string | null; loading: boolean; error: string;
  /** Cause of the last initial-load failure, '' when load succeeded. */
  loadError: string;
  /** Persisted proxy URL for Hark traffic, '' = direct. */
  proxyUrl: string;
  /** Transient toast for the active account (or the account list), '' when none. */
  notice: string;
  busy: Record<string, string>; progress: Record<string, string>;
}

export interface API {
  select(id: string | null): void; dismiss(): void; reload(): Promise<boolean>;
  login(provider: Provider, id?: string): Promise<boolean>;
  refresh(id: string): Promise<boolean>; remove(id: string): Promise<boolean>;
  clear(id: string): Promise<boolean>; stop(id: string): Promise<boolean>;
  rename(id: string, alias: string): Promise<boolean>;
  send(id: string, text: string, files: Upload[]): Promise<boolean>;
  approve(id: string, index: number): Promise<boolean>; open(url: string): Promise<boolean>;
  /** Dismiss a pending approval without answering it, freeing the conversation. */
  abandonApproval(id: string): Promise<boolean>;
  /** Re-send a failed/unknown outgoing message by its local clientId. */
  retry(id: string, clientId: string): Promise<boolean>;
  /** Delete a failed/unknown outgoing message from the local record only. */
  discard(id: string, clientId: string): Promise<boolean>;
  /** Reconcile local pending/unknown messages against the server history. */
  sync(id: string): Promise<boolean>;
  /** App returned to the foreground: sync the active account if it needs it. */
  foreground(): void;
  /** Persist + apply the proxy URL ('' clears). Takes effect immediately. */
  setProxy(url: string): Promise<boolean>;
}
