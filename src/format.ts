// Pure formatting helpers shared by the list, chat and info pages.
// Kept free of DOM access so they can be unit-tested directly.
import type { Account, Message } from './model';

export function accountTitle(a: Account): string {
  return a.alias || a.email || 'Hark';
}

/** First visible character of the title, upper-cased, for the avatar circle. */
export function avatarInitial(a: Account): string {
  const chars = Array.from(accountTitle(a).trim());
  return (chars[0] || 'H').toUpperCase();
}

/** Stable 0..6 index picking one of the seven Telegram avatar gradients. */
export function avatarGradientIndex(id: string): number {
  let hash = 0;
  for (let i = 0; i < id.length; i++) {
    hash = ((hash << 5) - hash + id.charCodeAt(i)) | 0;
  }
  return Math.abs(hash) % 7;
}

export type QuotaLevel = 'ok' | 'warn' | 'danger';

/** Remaining-percent thresholds: below 20 red, 20-50 orange, above that fine. */
export function quotaLevel(remainingPercent: number): QuotaLevel {
  if (remainingPercent < 20) return 'danger';
  if (remainingPercent <= 50) return 'warn';
  return 'ok';
}

export interface QuotaSegment { text: string; level: QuotaLevel | null }
export interface QuotaSummary {
  segments: QuotaSegment[];
  /** Lowest remaining percent across plan/extra, null when unknown. */
  minRemaining: number | null;
}

function clampPercent(value: number): number {
  return Math.min(100, Math.max(0, value));
}

function segment(label: string, value: string, usedPercent?: number | null): { seg: QuotaSegment; remaining: number | null } {
  if (typeof usedPercent === 'number' && isFinite(usedPercent)) {
    const remaining = Math.round(100 - clampPercent(usedPercent));
    return { seg: { text: `${label}剩 ${remaining}%`, level: quotaLevel(remaining) }, remaining };
  }
  const text = value ? `${label} ${value}` : label;
  return { seg: { text, level: null }, remaining: null };
}

/**
 * One-line quota summary used as the chat-list "last message" and the chat
 * subtitle, e.g. "每日剩 58% · 每月剩 82%". Null when no quota is known.
 */
export function quotaSummary(a: Account): QuotaSummary | null {
  const q = a.quota;
  if (!q) return null;
  const parts = [segment(q.planLabel, q.planValue, q.planUsedPercent)];
  if (q.extraLabel) parts.push(segment(q.extraLabel, q.extraValue || '', q.extraUsedPercent));
  const remainings = parts.map((p) => p.remaining).filter((r): r is number => r !== null);
  return {
    segments: parts.map((p) => p.seg),
    minRemaining: remainings.length ? Math.min.apply(null, remainings) : null,
  };
}

/** Plain-text form of the summary, for subtitles and pinned bars. */
export function quotaSummaryText(a: Account): string {
  const summary = quotaSummary(a);
  return summary ? summary.segments.map((s) => s.text).join(' · ') : '';
}

function pad2(n: number): string {
  return n < 10 ? `0${n}` : String(n);
}

export function clockTime(ms: number): string {
  if (!ms) return '';
  const d = new Date(ms);
  return `${pad2(d.getHours())}:${pad2(d.getMinutes())}`;
}

const WEEKDAYS = ['周日', '周一', '周二', '周三', '周四', '周五', '周六'];

function startOfDay(d: Date): number {
  return new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime();
}

/** Telegram chat-list time: today HH:mm, yesterday 昨天, this week weekday, older M/d. */
export function listTime(ms: number, now: number = Date.now()): string {
  if (!ms) return '';
  const d = new Date(ms);
  const days = Math.round((startOfDay(new Date(now)) - startOfDay(d)) / 86400000);
  if (days <= 0) return clockTime(ms);
  if (days === 1) return '昨天';
  if (days < 7) return WEEKDAYS[d.getDay()];
  if (d.getFullYear() === new Date(now).getFullYear()) return `${d.getMonth() + 1}/${d.getDate()}`;
  return `${d.getFullYear()}/${d.getMonth() + 1}/${d.getDate()}`;
}

/** Date pill label inside the chat: 今天 / 昨天 / M月d日 (with year when needed). */
export function dateLabel(ms: number, now: number = Date.now()): string {
  const d = new Date(ms);
  const days = Math.round((startOfDay(new Date(now)) - startOfDay(d)) / 86400000);
  if (days <= 0) return '今天';
  if (days === 1) return '昨天';
  const base = `${d.getMonth() + 1}月${d.getDate()}日`;
  return d.getFullYear() === new Date(now).getFullYear() ? base : `${d.getFullYear()}年${base}`;
}

export function sameDay(aMs: number, bMs: number): boolean {
  return startOfDay(new Date(aMs)) === startOfDay(new Date(bMs));
}

export interface GroupFlags { first: boolean; last: boolean }

/**
 * Bubble grouping: consecutive messages from the same side within 60s form a
 * group. A day change always breaks the group. The tail goes on `last`.
 */
export function groupFlags(messages: Message[]): GroupFlags[] {
  return messages.map((m, i) => {
    const prev = messages[i - 1];
    const next = messages[i + 1];
    const joinsPrev = !!prev && prev.role === m.role
      && m.createdAtMs - prev.createdAtMs >= 0 && m.createdAtMs - prev.createdAtMs <= 60000
      && sameDay(prev.createdAtMs, m.createdAtMs);
    const joinsNext = !!next && next.role === m.role
      && next.createdAtMs - m.createdAtMs >= 0 && next.createdAtMs - m.createdAtMs <= 60000
      && sameDay(m.createdAtMs, next.createdAtMs);
    return { first: !joinsPrev, last: !joinsNext };
  });
}

/** True when the account has outgoing messages whose delivery is unconfirmed. */
export function needsSync(a: Account): boolean {
  return !a.legacy && a.messages.some((m) => m.state === 'pending' || m.state === 'unknown');
}

/** Timestamp of the newest message, 0 when the conversation is empty. */
export function lastMessageMs(a: Account): number {
  let latest = 0;
  for (const m of a.messages) if (m.createdAtMs > latest) latest = m.createdAtMs;
  return latest;
}

/** Human file size for attachment chips. */
export function fileSize(bytes: number): string {
  if (!bytes || bytes < 0) return '';
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}

/** Short extension label for the file circle, e.g. "PDF". */
export function fileExt(name: string): string {
  const dot = name.lastIndexOf('.');
  if (dot < 0 || dot === name.length - 1) return '文件';
  return name.slice(dot + 1, dot + 5).toUpperCase();
}
