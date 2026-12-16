import { describe, expect, it } from 'vitest';
import type { Account, Message } from '../src/model';
import {
  avatarGradientIndex, avatarInitial, dateLabel, fileExt, fileSize,
  groupFlags, lastMessageMs, listTime, needsSync, quotaLevel,
  quotaSummary, quotaSummaryText,
} from '../src/format';

function account(partial: Partial<Account> = {}): Account {
  return {
    id: 'acct-1', alias: '主号', email: 'a@example.com',
    legacy: false, expired: false, quota: null, messages: [],
    ...partial,
  };
}

describe('avatar helpers', () => {
  it('picks a stable gradient index in 0..6', () => {
    for (const id of ['a', 'acct-1', 'xyz-123', '账号', '']) {
      const index = avatarGradientIndex(id);
      expect(index).toBeGreaterThanOrEqual(0);
      expect(index).toBeLessThan(7);
      expect(avatarGradientIndex(id)).toBe(index);
    }
  });

  it('uses the first title character, upper-cased', () => {
    expect(avatarInitial(account({ alias: 'bob' }))).toBe('B');
    expect(avatarInitial(account({ alias: '', email: 'zed@example.com' }))).toBe('Z');
    expect(avatarInitial(account({ alias: '主号' }))).toBe('主');
  });
});

describe('quota summary', () => {
  it('renders remaining percents with threshold levels', () => {
    const a = account({
      quota: {
        planLabel: '每日', planValue: '42/100', planUsedPercent: 42,
        extraLabel: '每月', extraValue: '18/100', extraUsedPercent: 82,
      },
    });
    const summary = quotaSummary(a)!;
    expect(summary.segments).toEqual([
      { text: '每日剩 58%', level: 'ok' },
      { text: '每月剩 18%', level: 'danger' },
    ]);
    expect(summary.minRemaining).toBe(18);
    expect(quotaSummaryText(a)).toBe('每日剩 58% · 每月剩 18%');
  });

  it('falls back to label + value without percents', () => {
    const a = account({ quota: { planLabel: '每日', planValue: '不限' } });
    expect(quotaSummary(a)!.segments).toEqual([{ text: '每日 不限', level: null }]);
    expect(quotaSummary(a)!.minRemaining).toBeNull();
  });

  it('returns null without quota', () => {
    expect(quotaSummary(account())).toBeNull();
    expect(quotaSummaryText(account())).toBe('');
  });

  it('clamps out-of-range percents', () => {
    const a = account({ quota: { planLabel: '每日', planValue: '', planUsedPercent: 140 } });
    expect(quotaSummary(a)!.segments[0]).toEqual({ text: '每日剩 0%', level: 'danger' });
  });

  it('applies the 20/50 thresholds', () => {
    expect(quotaLevel(19)).toBe('danger');
    expect(quotaLevel(20)).toBe('warn');
    expect(quotaLevel(50)).toBe('warn');
    expect(quotaLevel(51)).toBe('ok');
  });
});

describe('time formatting', () => {
  const now = new Date(2026, 11, 13, 15, 30).getTime(); // Sunday 2026-12-13

  it('formats list times the Telegram way', () => {
    expect(listTime(new Date(2026, 11, 13, 9, 5).getTime(), now)).toBe('09:05');
    expect(listTime(new Date(2026, 11, 12, 23, 59).getTime(), now)).toBe('昨天');
    expect(listTime(new Date(2026, 11, 10, 12, 0).getTime(), now)).toBe('周四');
    expect(listTime(new Date(2026, 10, 1, 12, 0).getTime(), now)).toBe('11/1');
    expect(listTime(new Date(2025, 0, 2, 12, 0).getTime(), now)).toBe('2025/1/2');
    expect(listTime(0, now)).toBe('');
  });

  it('formats date pills', () => {
    expect(dateLabel(new Date(2026, 11, 13, 8, 0).getTime(), now)).toBe('今天');
    expect(dateLabel(new Date(2026, 11, 12, 8, 0).getTime(), now)).toBe('昨天');
    expect(dateLabel(new Date(2026, 11, 1, 8, 0).getTime(), now)).toBe('12月1日');
    expect(dateLabel(new Date(2025, 11, 1, 8, 0).getTime(), now)).toBe('2025年12月1日');
  });
});

describe('message grouping', () => {
  const msg = (role: Message['role'], ms: number): Message => ({ role, content: 'x', createdAtMs: ms });
  const base = new Date(2026, 11, 13, 10, 0, 0).getTime();

  it('groups same-side messages within 60s', () => {
    const flags = groupFlags([
      msg('user', base), msg('user', base + 30000), msg('user', base + 120000),
      msg('assistant', base + 130000), msg('assistant', base + 135000),
    ]);
    expect(flags).toEqual([
      { first: true, last: false },
      { first: false, last: true },
      { first: true, last: true },
      { first: true, last: false },
      { first: false, last: true },
    ]);
  });

  it('breaks groups at a day change', () => {
    const late = new Date(2026, 11, 13, 23, 59, 40).getTime();
    const flags = groupFlags([msg('user', late), msg('user', late + 30000)]);
    expect(flags).toEqual([{ first: true, last: true }, { first: true, last: true }]);
  });
});

describe('sync detection and misc', () => {
  it('needs sync only for pending/unknown on live accounts', () => {
    const withState = (state: Message['state']) => account({
      messages: [{ role: 'user', content: 'hi', createdAtMs: 1, clientId: 'c1', state }],
    });
    expect(needsSync(withState('pending'))).toBe(true);
    expect(needsSync(withState('unknown'))).toBe(true);
    expect(needsSync(withState('failed'))).toBe(false);
    expect(needsSync(withState('synced'))).toBe(false);
    expect(needsSync(account({ legacy: true, messages: withState('unknown').messages }))).toBe(false);
  });

  it('finds the last message time', () => {
    const a = account({
      messages: [
        { role: 'user', content: 'a', createdAtMs: 100 },
        { role: 'assistant', content: 'b', createdAtMs: 300 },
        { role: 'user', content: 'c', createdAtMs: 200 },
      ],
    });
    expect(lastMessageMs(a)).toBe(300);
    expect(lastMessageMs(account())).toBe(0);
  });

  it('formats file chips', () => {
    expect(fileExt('report.PDF')).toBe('PDF');
    expect(fileExt('noext')).toBe('文件');
    expect(fileSize(512)).toBe('512 B');
    expect(fileSize(2048)).toBe('2.0 KB');
    expect(fileSize(3 * 1024 * 1024)).toBe('3.0 MB');
  });
});
