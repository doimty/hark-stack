// Small DOM/string helpers for the Telegram-style UI.
import type { Account } from '../model';
import { avatarGradientIndex, avatarInitial } from '../format';

const glyphs = {
  back: 'M14.5 4.5L7 12l7.5 7.5',
  add: 'M12 5v14M5 12h14',
  refresh: 'M20 10a8 8 0 1 0-1 6M20 4v6h-6',
  search: 'M16.5 10.5a6 6 0 1 1-12 0 6 6 0 0 1 12 0ZM15 15l5.5 5.5',
  up: 'M12 19V6M6 11.5L12 5.5l6 6',
  down: 'M12 5v13M6 12.5l6 6 6-6',
  close: 'M6 6l12 12M18 6L6 18',
  stop: 'M7 7h10v10H7z',
  file: 'M9 13l6-6a2 2 0 1 1 3 3l-8 8a4 4 0 0 1-6-6l8-8a6 6 0 0 1 9 8l-8 8',
  edit: 'M14.5 5.5l4 4L8 20H4v-4L14.5 5.5z',
  export: 'M12 4v11M7.5 10.5L12 15l4.5-4.5M5 19h14',
  trash: 'M5 7h14M10 7V4h4v3M8 7l1 13h6l1-13',
  clock: 'M12 5a7 7 0 1 0 0 14 7 7 0 0 0 0-14ZM12 9v3.5l2.5 1.5',
  check: 'M4 12.5l5 5L20 6.5',
  checks: 'M2.5 12.5l4.5 4.5L17 7M11.5 16l1.5 1.5L21.5 9',
};
export type Glyph = keyof typeof glyphs;

export function icon(key: Glyph, cls = ''): string {
  return `<svg class="glyph ${cls}" aria-hidden="true" viewBox="0 0 24 24"><path d="${glyphs[key]}"/></svg>`;
}

export function esc(raw: string): string {
  return raw.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
}

export const disabled = (b: unknown): string => (b ? ' disabled' : '');

/** Round gradient avatar with the account initial. Size comes from CSS class. */
export function avatar(a: Account, cls: string): string {
  return `<span class="avatar av${avatarGradientIndex(a.id)} ${cls}" aria-hidden="true">${esc(avatarInitial(a))}</span>`;
}

export const logo = '<img class="mark" src="/logos/hark.svg" alt="">';

/** Linkify https URLs inside already-escaped text. */
export function linkify(escaped: string): string {
  return escaped.replace(/https:\/\/[^\s<>「」。，！？”）]+/gi,
    (u) => `<button class="link" data-cmd="url" data-link="${u}">${u}</button>`);
}

/** Wrap case-insensitive matches of `query` in <mark>, on escaped text. */
export function highlight(escaped: string, query: string): string {
  if (!query) return escaped;
  const needle = esc(query).replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  if (!needle) return escaped;
  return escaped.replace(new RegExp(needle, 'gi'), (m) => `<mark>${m}</mark>`);
}
