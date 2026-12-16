# Hark Stack — SwiftUI UI/Design Specification

Extracted from the Telegram-style web frontend on branch `feat/tg-ui-optimize`:
`index.html`, `src/ui.ts`, `src/ui/dom.ts`, `src/ui/gestures.ts`,
`src/ui/keyboard.ts`, `src/model.ts`, `src/controller.ts`, `src/format.ts`,
`src/main.ts`, `src/ui.css` and `src/styles/00-tokens.css` …
`src/styles/90-motion.css`. No source was modified for this extraction.

Conventions used below:

- All CSS `px` values are to be read as SwiftUI points (pt), 1:1.
- Strings in `「…」` or code spans are exact, character-for-character,
  including `…`, `·`, full-width punctuation and spaces.
- "Dynamic" means the text comes from the backend/model and is not a literal
  in the frontend.
- Where the web code defines a style that no screen currently uses, it is
  flagged **(defined, unused)** so the port does not invent a use for it.

App shell facts from `index.html`: `<html lang="zh-CN">`,
`viewport-fit=cover`, title `Hark Stack`, favicon `/logos/hark.svg`.
The logo image (`.mark`) is 29×26 pt in the list nav bar, inverted
(`filter: invert(1)`) in dark mode. A 49×44 pt, 50%-opacity variant for
empty states is **(defined, unused)**.

---

## 1. Screen inventory + navigation flow

There are exactly three stacked full-screen pages (`type Page = 'list' |
'chat' | 'info'`, depths 0/1/2), one modal sheet layer, and one toast layer.
Login is **not** a separate page: the login choices appear inline on the
list page (welcome state) and inside two sheets.

### 1.1 Inventory

| # | Screen / layer | Variants (states) | Entry | Exit |
|---|---|---|---|---|
| 1 | **Chat list** (`page-list`, depth 0) | (a) loading, (b) load-error, (c) welcome/login (no accounts), (d) account list, (e) list + search filter, (f) legacy-only list, (g) pull-to-refresh | App launch; back/edge-swipe from chat; account removed | Tap row → chat; `+` → add sheet; swipe row → actions |
| 2 | **Chat** (`page-chat`, depth 1) | (a) normal, (b) expired (reauth composer), (c) legacy read-only, (d) in-chat finder mode, (e) approval pending, (f) streaming/typing, (g) low-quota pinned bar, (h) empty transcript | Tap account row; successful new login (auto-selects) | Back chevron / edge-swipe → list; title or avatar → info; search icon → finder mode |
| 3 | **Account info / quota** (`page-info`, depth 2) | (a) normal, (b) expired, (c) legacy | Tap chat title block or nav avatar | Back chevron / edge-swipe → chat |
| 4 | **Modal sheet** (overlay, z 50) | 10 sheets, see §1.3 | Buttons listed per sheet | Shade tap, `取消`, or action completion |
| 5 | **Toast** (notice layer, z 40) | error (persistent, closable) / notice (auto-dismiss 2500 ms) | Backend `error`/`notice`, local validation errors | Close button (error) / timeout (notice) |
| 6 | External: iOS system authorization window | Google / Apple / email login | Login buttons | Returns via backend; frontend only shows busy state |
| 7 | External: file picker | multi-select attachments | Paperclip button | Selection → attachment strip |
| 8 | External: browser | `https://` links, https attachments | Tap link/file bubble | — |

Only the top page and the page directly beneath it are visible
(`page-visible` + `page-top` / `page-under`); the under-page is shifted
`translateX(-25%)` and dimmed by a shade (`--page-shade`, opacity transition
300 ms). The top page carries `box-shadow: -8px 0 16px var(--page-shadow)`.

### 1.2 Navigation flow

```
launch ──reload()──▶ LIST ──tap row──▶ CHAT ──tap title/avatar──▶ INFO
                      ▲                  │  ▲                        │
                      └── back / edge ───┘  └── back / edge ─────────┘
LIST (no accounts) = WELCOME (inline login choices)
LIST + ─▶ sheet:add ─▶ (login) ─▶ new account prepended + auto-selected ─▶ CHAT
CHAT (expired) 重新登录 ─▶ sheet:reauth ─▶ login choices for that account
INFO 重新登录 ─▶ sheet:reauth        INFO 代理 ─▶ sheet:proxy
any login block 网络代理 row ─▶ sheet:proxy (replaces current sheet;
                                cancelling it does NOT return to add/reauth)
```

Rules that drive navigation from state (not from explicit push calls):

- Desired page = `list` when no account is active; else `info` only if the
  current view is info **and** it was opened for the active account;
  otherwise `chat`. Removing the active account therefore pops to list.
- Switching the active account resets per-chat UI state: finder off, finder
  query cleared, approval summary collapsed, transcript signatures cleared,
  `nearBottom = true`, unseen count 0, scroll-to-bottom on open. Drafts are
  kept per account (see §4.6).
- Push animation 380 ms, pop 300 ms, both
  `cubic-bezier(.2,.9,.3,1)`; incoming page starts at `translateX(100%)`
  (push) or `translateX(-25%)` (pop), under-page ends at `-25%` (push) /
  top page exits to `100%` (pop). Reconciliation render runs at 390/310 ms.
- Reduced motion: pages cross-fade, opacity 150 ms transition, settled at
  160 ms (see §3.10).

### 1.3 Sheets (all share the chrome in §3.9; every sheet ends with a
separate `取消` button)

| Sheet id | Title (exact) | Opened from |
|---|---|---|
| `add` | `添加 Hark 账号` | List nav `+` (only when ≥1 account), or `登录 Hark` button in legacy-only list |
| `reauth` | `重新登录` | Expired chat composer `重新登录`; info `重新登录` cell |
| `proxy` | `网络代理` | Login-block `网络代理` row; info `代理` cell |
| `rename` | `修改备注` | Row swipe `改名`; info `修改备注` cell |
| `export` | `导出为 Markdown` | Row swipe `导出`; info `导出对话` cell |
| `delete` | `移除这个账号？` | Row swipe `移除`; info `移除账号` cell |
| `clear` | `清空本地对话？` | Info `清空本地对话` cell |
| `msg` | `这条消息未确认送达` | Red `!` beside a failed/unknown outgoing bubble |
| `abandon-send` | `有待确认的请求` | Pressing send while an approval is pending |
| `copy` | `消息` | Long-press (550 ms) on a message bubble with text |

### 1.4 Finder mode (chat sub-mode, not a page)

Tapping the chat nav search icon replaces **both** the nav bar (search field
+ `取消`) and the composer (prev / count / next bar). `取消`, back, or
edge-swipe exits it and clears the query. See §2.4 and §4.7.

---

## 2. Exact strings per screen/element

Dynamic text (account title/email, quota labels/values, message content,
approval summary/option labels, backend error/notice text, proxy URL) is
marked *(dynamic)*. The only frontend-authored error literals thrown by the
controller are `账号响应不匹配` and `仅支持 HTTPS 链接`; all other error
toast text is the backend error stringified *(dynamic)*.

### 2.1 Shared: login choices block

Used verbatim in welcome, `add` sheet and `reauth` sheet, in this order:

| Element | Exact text | Style |
|---|---|---|
| Button 1 | `使用 Google 登录` | primary (accent) |
| Button 2 | `使用 Apple 登录` | alt (field bg, accent text) |
| Button 3 | `使用邮箱登录` | alt |
| Row | `网络代理` + right-aligned value: proxy URL *(dynamic)* or `未设置（直连）` | proxy-row |
| Note (idle) | `通过 iOS 系统窗口授权，登录信息保存在本机钥匙串。连不上 Hark 时先填代理。` | 13 pt, text-2, centered |
| Note (this login busy) | `请在系统授权窗口完成登录…` | same |

All three provider buttons are disabled while **any** login is in flight.
The proxy row is never disabled. Proxy value display: the stored URL with a
single trailing `/` stripped; empty → `未设置（直连）`.

### 2.2 Chat list page

Nav bar: logo (left, 64 pt side), centered title or status, right `+`
button (aria `添加账号`, only when ≥1 account exists).

- Title: `Hark Stack`
- Status (replaces title, spinner + text, priority order):
  loading → `读取中…`; else any account refreshing (incl. pull-to-refresh)
  → `更新中…`; else any login in flight → `登录中…`.
- Search field (only when ≥1 account): placeholder `搜索`,
  aria `搜索账号`; cancel button `取消` appears only while query non-empty.

Body states:

| State | Exact content |
|---|---|
| Loading, no accounts yet | `正在读取账号…` (centered empty style) |
| Load failed, no accounts | `载入失败` / load-error detail *(dynamic, danger color)* / alt button `重新载入` |
| No accounts, no error | Welcome (below) |
| Search with no matches | `没有匹配的账号` |
| Legacy-only (no active accounts) | Primary button `登录 Hark` above the archive section |
| Archive section header | `旧版对话` |

Welcome block: decorative wave (46 accent bars, §3.8), heading `登录 Hark`,
paragraph `在账号间切换，查看每日和每月额度。` + line break +
`每个账号的对话单独保存。`, then the login choices block (§2.1).

Account row (76 pt): avatar-60, name *(dynamic: alias, else email, else
`Hark`)*, right-aligned list time (§3.7), second line summary + badge.

Row summary, strict priority order:

1. Approval pending → `待确认请求` (accent, weight 500)
2. Expired → `登录已过期` (danger)
3. Legacy → `旧版记录 · 只读`
4. Busy `send` → `正在回复…` (accent, weight 500)
5. Quota summary (§3.6), warn/danger segments colored
6. Last message content, first 60 characters *(dynamic)*
7. `暂未获取额度`

Row badge, strict priority order: expired → danger badge `!`;
else approval → accent badge `1`; else busy `refresh` → 16 pt spinner;
else nothing. (A muted badge style is **(defined, unused)**.)

Swipe actions (left swipe reveals, §3.8/§4.3): normal account —
`改名` (edit icon, warn bg), `导出` (export icon, accent bg),
`移除` (trash icon, danger bg); legacy account — only `导出`.

Pull-to-refresh labels: `下拉刷新额度` → past threshold `松开刷新额度` →
while refreshing `更新中…`.

### 2.3 Chat page

Nav bar: back chevron (aria `返回账号列表`), centered tappable title block
(aria `账号信息`), search icon (aria `搜索对话`), avatar-37 button
(aria `账号信息`).

- Title: account title *(dynamic)*.
- Subtitle, strict priority order:

| Condition | Text | Color |
|---|---|---|
| busy `send` or `stop` | `正在输入…` | accent |
| busy `approval` | `处理中…` | accent |
| expired | `登录已过期` | danger |
| legacy | `旧版只读` | text-2 |
| approval pending | `待确认请求` | accent |
| otherwise | quota summary text (§3.6), else email, else `Hark` | text-2 |

- Pinned low-quota bar (only when not legacy/expired and lowest remaining
  quota < 20%): title `额度预警` (accent), body = quota summary text.
- Date pills: `今天` / `昨天` / `M月d日` / `YYYY年M月d日` (§3.7).
- Empty transcript: normal account `开始与 Hark 对话`;
  legacy `没有可显示的文本`. (Suppressed entirely if an approval card shows.)
- Bubble meta: `HH:mm` clock + ticks (§3.5). No date inside bubbles.
- Failed/unknown outgoing: red `!` button, aria `发送未确认，点按处理`.
- Attachment bubble: image alt `附件`; https file name *(dynamic)* or
  `打开附件`, sublabel `点按打开`; unsupported media `附件暂不支持预览`;
  file-circle label = extension or `文件` (§3.7).
- Approval card: title `需要审批`, summary *(dynamic, monospace, tap to
  expand/collapse)*, option buttons *(dynamic labels)*, final full-width
  button `稍后处理 · 继续对话`.
- Scroll-down button aria `回到底部`; unseen badge count, capped `99+`.

Composer variants:

| Variant | Exact content |
|---|---|
| Normal | Paperclip (aria `添加附件`), text field placeholder `给 Hark 发消息` (aria `输入消息`), send button (aria `发送`) / stop button (aria `停止等待`) |
| Attachment strip | Title `附件 · N 个`, plus ` · 读取中…` appended while reading; names line `name（size）` joined by `、`; per-thumb remove aria `移除附件`; clear-all aria `清空附件` |
| Expired | Primary button `重新登录` (no text field) |
| Legacy | Note `旧版只读记录。返回列表添加账号即可开始新对话。` |
| Finder | See §2.4 |

Local validation toasts (exact): `最多 3 个非空附件，合计不超过 20 MB`;
`无法读取附件`.

### 2.4 Finder mode

- Nav search field placeholder `搜索当前对话` (aria same), cancel `取消`.
- Bottom bar: prev button (aria `上一条匹配`), center count, next button
  (aria `下一条匹配`).
- Count text: empty query → `输入关键词搜索`; no matches → `无结果`;
  else `i / n` (1-based, e.g. `2 / 5`).

### 2.5 Info page

Nav: back chevron (aria `返回对话`), title `账号信息`, empty right side.

Header: avatar-96, name *(dynamic title)*, email line only when email
exists and differs from alias *(dynamic)*, then at most one note:

- Legacy: `旧版记录 · 只读` + line break +
  `这是旧版本保存的对话，只能查看和导出。返回列表添加账号即可开始新对话。`
- Expired (danger color): `登录已过期，重新登录后可继续对话。`

Groups (normal account, in order):

1. Group title `额度`; quota cells (§3.6). No quota known → single cell
   label `额度`, value `暂未获取`.
2. Action cells: `刷新额度`, `同步对话`, `重新登录`, `修改备注`,
   `导出对话`.
3. Danger cells: `清空本地对话`, `移除账号`.
4. Group title `网络`; cell `代理` + value (proxy URL or `未设置（直连）`);
   footnote `Hark 接口走此代理，留空为直连。修改立即生效，无需重启。`

Legacy account: only `导出对话` cell, then the same `网络` group.
(No quota group, no danger group.)

Cell busy/disabled rules: `刷新额度` and `同步对话` disabled when busy or
expired, and **both** show a spinner while busy action is `refresh` (sync
shares the `refresh` busy action); `重新登录` disabled when busy, spinner
while busy is `login`; `修改备注`, `清空本地对话`, `移除账号` disabled
when busy; `导出对话` and `代理` never disabled.

### 2.6 Sheets (exact title / body / actions; all end with `取消`)

- **`add`** — title `添加 Hark 账号`; body = login choices (§2.1).
- **`reauth`** — title `重新登录`; body = login choices (§2.1), login
  targeted at that account.
- **`proxy`** — title `网络代理`; body text
  `Hark 接口（登录、额度、对话）走此代理。当前网络连不上 Hark 时填入你的代理地址，留空为直连。修改立即生效。`;
  URL field prefilled with current proxy, placeholder
  `http://127.0.0.1:7890 或 socks5://127.0.0.1:1080`, aria `代理地址`,
  no autocapitalize/autocorrect/spellcheck; primary button `保存`.
- **`rename`** — title `修改备注`; text field prefilled with the account
  **title** (alias, else email, else `Hark`), `maxlength=48`,
  aria `账号备注`; primary button `保存`.
- **`export`** — title `导出为 Markdown`; read-only text area (aria
  `对话文本`) containing, per message, `## 我` (user) or `## Hark`
  (assistant), blank line, content; messages joined by a blank line;
  primary button `复制文本`, which relabels to `已复制` on success or
  `请长按文本复制` on failure. Sheet stays open.
- **`delete`** — title `移除这个账号？`; body
  `将删除「{title}」在本机的登录信息和对话，不可撤销。不会删除 Hark 服务器上的对话。`;
  danger strong action `确认移除`.
- **`clear`** — title `清空本地对话？`; body
  `将删除「{title}」在本机的对话记录，不可撤销。不会删除 Hark 服务器上的对话。`;
  danger strong action `确认清空`.
- **`msg`** — title `这条消息未确认送达`; body
  `它可能已经发到服务器，也可能没有。重试可能造成重复发送；删除只删本地记录。`;
  actions `重试发送`, danger `删除本地` (both disabled while account busy).
- **`abandon-send`** — title `有待确认的请求`; body
  `发送新消息前需要先放弃待审批的请求。`;
  strong action `放弃待审批并发送`.
- **`copy`** — title `消息`; action `复制文本`; after tap the label becomes
  `已复制` or `请长按文本复制` and the sheet closes 450 ms later either way.

Rename/proxy fields autofocus with text selected; Return key triggers
`保存`. Tapping a provider button, `保存` (rename), `确认移除/确认清空`,
`重试发送`, `删除本地`, or `放弃待审批并发送` closes the sheet **before**
the async operation runs; proxy `保存` closes only on success (on failure
the sheet stays open and the error toast appears).

### 2.7 Toast

- Text: local error if set, else controller error, else backend notice
  *(all dynamic except §2.3 validation strings and the two controller
  literals in §2 intro)*.
- Error toast: close (×) button, aria `关闭提示`; stays until dismissed.
- Notice toast: no button; auto-dismiss after 2500 ms.

---

## 3. Design tokens

Raw colors exist only in `src/styles/00-tokens.css`; palettes are the
Telegram iOS light/dark sets. Dark mode is `prefers-color-scheme: dark`
(UIKit: follow system `colorScheme`). Tokens not overridden in dark keep
their light value in both schemes — noted as "same" below.

### 3.1 Colors

| Token | Light | Dark | Used for |
|---|---|---|---|
| accent | `#007AFF` | `#3E88F7` | links, buttons, badges, typing subtitle, pinned bar |
| accent-press | `#0062CC` (or `color-mix(accent 80%, #000)` where supported) | `#2F6FD0` | primary/send pressed |
| bg | `#FFFFFF` | `#000000` | page, cells, composer field |
| bg-grouped | `#EFEFF4` | `#000000` | info page background |
| bg-chat | `#DBE4EC` | `#000000` | chat page background |
| cell-press | `#D9D9D9` | `#2C2C2E` | row/cell/sheet-action pressed |
| text | `#000000` | `#FFFFFF` | primary text |
| text-2 | `#8E8E93` | `#8D8E93` | secondary text, placeholders |
| text-3 | `#C7C7CC` | `#48484A` | spinner track |
| sep | `#C8C7CC` | `#3D3D40` | hairlines (0.5 pt), composer field border |
| nav-bg | `rgba(247,247,247,.86)` | `rgba(29,29,29,.88)` | nav/search/pinned bars, blur 20 + saturate 1.6 |
| field | `#E9E9EB` | `#1C1C1E` | search field, alt buttons, proxy row |
| bubble-in | `#FFFFFF` | `#262628` | incoming bubble |
| bubble-out | `#E1FFC7` | `#2B5278` | outgoing bubble |
| meta-in | `#8E8E93` | `#8D8E93` | time/ticks in incoming bubble |
| meta-out | `#4FAE4E` | `#7DA8D3` | time/ticks in outgoing bubble |
| inline-btn | `rgba(0,0,0,.18)` | `rgba(255,255,255,.10)` | approval buttons bg (blur 10) |
| inline-btn-text | `#FFFFFF` | `#FFFFFF` token, but buttons actually use `text` color in dark | approval button label |
| date-pill | `rgba(0,0,0,.20)` | `rgba(255,255,255,.12)` | date separator pill (blur 8, white text) |
| ok | `#34C759` | same | quota bar fill (healthy) |
| warn | `#FF9500` | same | quota warn, rename swipe action |
| danger | `#FF3B30` | same | errors, expired, delete, stop, alert `!` |
| badge-muted | `#B6B6BB` | same | **(defined, unused)** |
| bar-track | `rgba(120,120,128,.20)` | `rgba(120,120,128,.32)` | quota bar track |
| on-accent | `#FFFFFF` | same | text on accent/danger/avatar/date pill |
| shade | `rgba(0,0,0,.40)` | same | sheet dimming |
| page-shade | `rgba(0,0,0,.12)` | same | under-page dimming |
| page-shadow | `rgba(0,0,0,.08)` | same | page/toast/scroll-btn shadows |
| sheet-bg | `#F2F2F7` | `#1C1C1E` | sheet background |
| toast-bg | `rgba(40,40,42,.92)` | `rgba(58,58,60,.95)` | toast, attachment remove button |
| toast-text | `#FFFFFF` | same | toast text |
| mark-bg | `rgba(255,204,0,.55)` | `rgba(255,204,0,.40)` | finder match highlight |
| photo-meta-bg | `rgba(0,0,0,.45)` | same | time pill over photos |
| photo-meta-text | `#FFFFFF` | same | time over photos |
| scroll-btn-bg | `rgba(255,255,255,.92)` | `rgba(44,44,46,.92)` | scroll-to-bottom button |
| composer-bg | `rgba(247,247,247,.92)` | `rgba(29,29,29,.92)` | composer/finder bar, blur 20 + saturate 1.6 |

Derived aliases: search-cancel = accent; swipe rename/export/remove =
warn/accent/danger; file-circle bg = accent; typing dot = text-2.

Pressed/disabled conventions: nav buttons, search cancel, finder buttons,
attach button fade to opacity 0.55; alt/proxy rows and inline buttons 0.65–
0.7; swipe actions 0.75; nav avatar and scroll-down 0.6–0.7; **any disabled
button: opacity 0.4**. Rows/cells/sheet actions swap bg to cell-press.
Primary/send swap bg to accent-press. Stop button stays danger at
opacity 0.75. A danger primary variant (`primary-danger`) is
**(defined, unused)**; an accent cell variant is **(defined, unused)**.

### 3.2 Typography

Base: system font stack `-apple-system, BlinkMacSystemFont, "PingFang SC",
"Helvetica Neue", sans-serif` (SwiftUI: `.system`), 17 pt / line-height
1.35, antialiased. Inputs/textareas are 17 pt (web: prevents iOS focus
zoom). Approval summary: monospace `ui-monospace, "SF Mono", Menlo`,
14/19 pt.

| Element | Size / line-height | Weight |
|---|---|---|
| Nav title, nav status, nav buttons | 17/22 | 600 (title/status) |
| Chat title name / subtitle | 16/20 / 13/16 | 600 / regular |
| Search input, search cancel | 17 | regular |
| List section header, info group title | 13/18 (section) | 600, uppercase, letter-spacing 0.4 |
| Row name / time / summary | 16/20 / 14/18 / 15/20 | 600 / regular / regular (accent summary 500) |
| Badge | 14/20 (scroll badge 12/18) | 500 (danger badge 700) |
| Swipe action label | 13/16 | regular |
| Pull-to-refresh label | 14 | regular |
| Welcome h1 / paragraph | 32/1.2, letter-spacing −0.5 / 16/1.7 | default bold / regular |
| Primary/alt/proxy-row | 17 | 600 (proxy label regular, value 15) |
| Login note | 13 | regular |
| Empty state / load-error detail | 17 base / 15/1.5 | regular |
| Pinned title / body | 14/18 | 600 / regular |
| Date pill | 13/16 | 600 |
| Chat empty | 15 | regular |
| Bubble text | 17/22 | regular |
| Bubble meta (time/ticks) | 12/14 | regular |
| Alert `!` | 13/20 | 700 |
| Approval title / summary / buttons | 15/20 / 14/19 mono / 15/20 | 600 / regular / 500 |
| File name / size-or-note | 16/20 / 14/18 | 600 / regular at opacity 0.65 |
| File circle label | 11 (thumb 10) | 600 |
| Composer textarea | 17/22 | regular |
| Attachment title / names | 15/19 / 14/18 | 500 accent / regular text-2 |
| Composer legacy note | 14/19 | regular |
| Finder count | 15 | regular |
| Info name / email / note | 22/27 / 15/20 / 14/19 | 700 / regular / regular |
| Info cell label / value / sub | 17/22 / 16 / 13/17 | regular |
| Group footnote | 13/1.5 | regular |
| Sheet title / body / actions | 17/22 / 14/19 / 17/22 | 600 / regular / regular (strong 600) |
| Sheet inputs | 17 (export area 14/19) | regular |
| Toast | 14/1.35 | regular |

Single-line truncation with ellipsis: nav title, chat name/subtitle, row
name, pinned body, file name (max-width 220), attachment names, proxy
value, inline buttons. Row summary clamps to 2 lines. Bubble text wraps
with `pre-wrap`, selectable; long words break anywhere.

### 3.3 Layout constants (spacing / radii / sizes)

- Nav bar: height 44 + safe-area top; horizontal padding 8; side zones
  64 wide (right min 64); nav button min-width 40, height 44, padding 0 6,
  glyph 26 (back glyph 28, stroke 2.2, left padding 2). Bottom hairline:
  0.5 sep shadow. Blur 20, saturate 1.6.
- Search wrap padding 6/16/8; field height 36, radius 10, padding
  0 10 0 8, gap 5; search glyph 17 (stroke 2.2, text-2); cancel padding
  4 0 4 4. Gap wrap→cancel 8.
- List: row height 76; row padding 0 16 0 10; avatar–text gap 10;
  separator inset left 80, 0.5 sep, hidden on last row of each list;
  list bottom padding 16 + safe-area bottom. Section header padding
  18/16/6. Legacy-only login block padding 20/16.
- Badge: height 20, min-width 20, padding 0 6, radius 10.
- Welcome: padding 24/28/(24 + safe bottom); wave height 110, margin
  6vh 0 30; choices max-width 420 centered, gap 10; primary/alt/proxy-row
  min-height 52, radius 14, padding 14; login note margin-top 16.
- Chat: messages padding 8 0 12; message row padding 0 8, margin-top 8
  (2 within a group), gap 6; bubble column max-width `min(80%, 480)`.
- Pinned bar: min-height 44, padding 7/16/7/14, gap 10, left accent bar
  width 2 radius 1; nav-bg blur; bottom hairline.
- Date pill: sticky top 8, margin 10 0 8, padding 3 8, radius 11.
- Chat empty: margin 16vh 32 0, centered. List empty: margin 18vh auto,
  padding 0 32.
- Scroll-down: 40×40 circle, right 12, bottom 12, shadow 0 2 10
  page-shadow; badge centered above at top −8, height/min-width 18.
- Composer: bar padding 6 8 0, gap 6, align bottom; container bottom
  padding 6 + safe-area bottom (6 only when keyboard open); top hairline;
  blur. Attach button 36×36, margin-bottom 1, glyph 26. Field radius 18,
  border 0.5 sep, bg = bg, padding 7 12; textarea max-height 132
  (6 lines × 22). Send/stop 32×32 circle, margin-bottom 3; send glyph 18
  (stroke 2.4), stop glyph 14 (stroke 2.6).
- Expired composer padding 8 16 2; legacy note padding 12 16 6.
- Finder bar: padding 6 12 (6 + safe bottom), gap 4; buttons 44×40,
  glyph 22.
- Info: scroll bottom padding 28 + safe bottom; head padding 26 24 8;
  avatar margin-bottom 12; email margin-top 2; note margin 10 8 0.
  Groups margin 22 16 0; group title padding 0 16 6; cells container
  radius 12; cell min-height 48, padding 11 16, gap 10; separator inset
  left 16. Quota cell padding 12 16, internal gap 7; bar track height 4,
  radius 2.
- Toast: container left/right 16, top = safe-area top + 54, centered;
  toast padding 9 14, radius 18, gap 8, shadow 0 6 20 page-shadow;
  close glyph 16.
- Spinner: 14×14 default (nav status, cells 16, row-busy 16,
  pull-to-refresh 20), border 2 text-3 with text-2 top segment,
  rotate 0.8 s linear infinite. Pull-to-refresh spinner top segment turns
  accent when ready/busy.

### 3.4 Avatars

Circle, white semibold initial, vertical linear gradient (180°) chosen by
hash of account id. Sizes: list 60 (font 24), chat nav 37 (font 15),
info 96 (font 38).

Initial: first character (by Unicode code point) of the trimmed account
title, uppercased; fallback `H`. Title = alias, else email, else `Hark`.

Gradient index: Java-style string hash over UTF-16 code units with signed
32-bit overflow — `hash = ((hash << 5) - hash + charCode) | 0` — then
`abs(hash) % 7`. (Swift port must emulate UTF-16 iteration and `Int32`
wrapping; note JS `Math.abs(-2147483648)` is 2147483648, so compute the
absolute value in 64-bit.)

| Index | Gradient (top → bottom) |
|---|---|
| 0 | `#FF885E → #FF516A` |
| 1 | `#FFCD6A → #FFA85C` |
| 2 | `#82B1FF → #665FFF` |
| 3 | `#A0DE7E → #54CB68` |
| 4 | `#53EDD6 → #28C9B7` |
| 5 | `#72D5FD → #2A9EF1` |
| 6 | `#E0A2F3 → #D669ED` |

### 3.5 Bubbles, grouping, tails, ticks, typing

Bubble: padding 6 12 7, radius 17, min-width 44, 17/22 text.
Incoming: bg bubble-in, left-aligned, meta color meta-in.
Outgoing: bg bubble-out, right-aligned, meta color meta-out.
Text color is `text` on both.

Grouping (`groupFlags`): consecutive messages from the same role join one
group when the gap is 0–60000 ms inclusive **and** same calendar day.
Each message gets `first`/`last` flags for its group.

- Row margin-top: 8 for group-first, 2 for grouped followers.
- Inner corners tighten to radius 6: outgoing non-first → top-right 6,
  outgoing non-last → bottom-right 6; incoming mirrored on the left.
- Tail on group-**last** only: outer bottom corner radius 0 plus a
  9×17 wedge in bubble color offset −8 beyond the bubble edge (right for
  outgoing, left mirrored for incoming). Wedge mask path (viewBox 9×17):
  `M0 0C0 9 3 14 9 17H0Z`.
- Newly arrived bubbles animate in (§3.10); transform origin bottom-right
  (outgoing) / bottom-left (incoming).

Meta (time + ticks) floats into the last text line, Telegram-style:
float right, margin 7 −4 −4 8, gap 3, 12/14, non-selectable.
Over a photo it becomes an overlay pill: absolute right 10 bottom 10,
padding 2 6, radius 9, photo-meta colors.

Ticks (outgoing only; incoming never shows ticks), glyph box 15×10,
stroke 2.4, meta-out color:

| Message `state` | Icon |
|---|---|
| `pending` | clock (12×12, stroke 2) |
| `sent` | single check |
| `synced` | double check |
| `failed` / `unknown` | none — red `!` alert beside bubble instead |
| absent (historical) | single check; **none** if account is legacy |

Alert button: 20×20 danger circle, white `!` 13/20 weight 700,
margin-bottom 4, sits left of the outgoing bubble (row gap 6). Shown only
when state is `failed`/`unknown` **and** `clientId` exists.

Typing indicator: incoming bubble sized 56×34, centered row of three
7×7 dots, gap 5, color text-2; animation 1.2 s ease-in-out infinite,
delays 0 / 0.2 / 0.4 s; keyframes: 0%/60%/100% opacity 0.35, translateY 0;
30% opacity 1, translateY −2. Reduced motion: duration 2.4 s.

Links inside bubble text: `https://…` runs (terminated by whitespace or
`<>「」。，！？”）`) render accent + underline, tappable. While finder query
is active, highlighting replaces linkification (mark bg, radius 3,
padding 0 1).

Media inside bubble (above text, in array order):

- `data:image/(png|jpeg|gif|webp);base64,…` → photo, max 260×320,
  radius 12, margin 2 −6 4, aspect-fill crop.
- `https://…` → file row: 44 circle (accent, white ext label 11/600),
  name 16/20 600 ellipsis max 220, `点按打开` 14/18 opacity 0.65;
  gap 10, padding 2 0. Tap opens externally.
- Anything else → `附件暂不支持预览`, 14 pt, opacity 0.65.

### 3.6 Quota line, badge format, quota bars

Quota summary (list row second line, chat subtitle, pinned body) is built
from `quota.planLabel/planValue/planUsedPercent` plus the optional
`extra*` triple:

- If used-percent is a finite number: segment text
  `{label}剩 {remaining}%` where
  `remaining = round(100 − clamp(used, 0, 100))`.
  Example from source comment: `每日剩 58% · 每月剩 82%`
  (labels themselves are backend-provided).
- Else segment text is `{label} {value}`, or just `{label}` if value empty.
- Segments join with ` · `.
- Level by remaining: `< 20` danger, `20…50` warn, `> 50` ok.
  In the list row, warn segments are warn-colored and danger segments
  danger-colored; ok segments keep text-2. Subtitle/pinned render plain.
- `minRemaining` = lowest remaining across segments (null if none known);
  pinned `额度预警` bar shows when `minRemaining < 20`.
- No quota object → no summary (fallbacks in §2.2/§2.3 apply).

There is no numeric quota badge; list badges are only `!` (expired),
`1` (approval), or a spinner (refreshing) — §2.2.

Info quota cell: label (+ optional subtext under it), value right-aligned
16 pt text-2, and if used-percent known a bar below: track height 4
radius 2 bar-track; fill width = clamped used-percent, radius 2, color
ok / warn / danger by the same remaining thresholds. Note the bar shows
**used** proportion while its color encodes **remaining**.

### 3.7 Formatting rules (`format.ts`)

- Clock time: local `HH:mm`, zero-padded; empty when timestamp 0.
- List time (of newest message): today → `HH:mm`; yesterday → `昨天`;
  2–6 days ago → weekday `周日 周一 周二 周三 周四 周五 周六`;
  same year → `M/d`; older → `YYYY/M/d`. (No zero padding on M/d.)
- Date pill: today `今天`, yesterday `昨天`, same year `M月d日`,
  else `YYYY年M月d日`.
- Day boundaries are local-timezone calendar days.
- File size: `< 1024` → `{n} B`; `< 1 MiB` → `{n/1024, 1 decimal} KB`;
  else `{n/1048576, 1 decimal} MB`; 0/negative → empty string.
- File extension label: characters after last `.`, max 4, uppercased;
  no dot or trailing dot → `文件`.
- Last-message timestamp for row time = max `createdAtMs`, 0 if none.

### 3.8 Component specifics

**Approval card.** Incoming group-first+last row; column min-width driven
by button stack (min-width 220). Bubble contains title `需要审批`
(15/20, 600, margin-bottom 4) and summary (mono 14/19, pre-wrap), clamped
to 6 lines until tapped (tap toggles expanded; state resets per account).
Below the bubble, gap 2: option buttons in rows of **2** (gap 2), each
flex-equal, height 40, radius 8, padding 0 10, bg inline-btn with blur 10,
label 15/20 weight 500 ellipsis, white in light / `text` in dark;
destructive options danger-colored. Final row: single full-width
`稍后处理 · 继续对话` button whose bottom corners are radius 17 (matching
bubble). All approval buttons disabled while the account is busy (any
action). An odd trailing option occupies its row at full width (radius 8).

**Swipe actions.** Each action 74 wide, full row height (76), column
centered, gap 3, icon 24, label 13/16, white text. Widths: 222 total
(normal), 74 (legacy). Colors §3.1.

**Attachment strip** (above composer bar, Telegram reply-panel style):
margin 8 12 0, padding 6 4 6 10, left accent bar width 2 radius 1
(inset 4 top/bottom), gap 10. Thumbnails row gap 6: each 36×36 —
image thumb radius 6 aspect-fill, or file tile 36×36 radius 6 accent with
ext label 10/600. Remove button 18×18 circle at top −6 right −6,
toast-bg/toast-text, × glyph 10 stroke 2.6. Meta column: title
`附件 · N 个` (+ ` · 读取中…`), names line ellipsis. Clear-all × button
24×24, glyph 16, text-2.

**Welcome wave.** 46 vertical bars, width 4, radius 2, gap 3, accent
color, container height 110, centered. Bar i (0…45), `x = (i − 22.5)/22.5`:
height % = `3 + (1−|x|)^0.9 × (28 + 62 × cos(8x + 0.2)²)`,
opacity = `1 − 0.8|x|`.

**Icons.** Stroke icons, viewBox 24×24, round caps/joins, stroke-width
1.8 unless noted, `currentColor`, default box 24×24. Exact paths
(`src/ui/dom.ts`) — port as custom shapes or match with SF Symbols:

| Name | Path `d` | Used at |
|---|---|---|
| back | `M14.5 4.5L7 12l7.5 7.5` | nav back, 28, stroke 2.2 |
| add | `M12 5v14M5 12h14` | list nav `+`, 26 |
| refresh | `M20 10a8 8 0 1 0-1 6M20 4v6h-6` | **(defined, unused)** |
| search | `M16.5 10.5a6 6 0 1 1-12 0 6 6 0 0 1 12 0ZM15 15l5.5 5.5` | nav 26; search fields 17 stroke 2.2 |
| up | `M12 19V6M6 11.5L12 5.5l6 6` | send 18 stroke 2.4; finder prev 22 |
| down | `M12 5v13M6 12.5l6 6 6-6` | scroll-down 22; finder next 22 |
| close | `M6 6l12 12M18 6L6 18` | toast 16; attach remove 10 stroke 2.6; attach clear 16 |
| stop | `M7 7h10v10H7z` | stop button 14, stroke 2.6 |
| file (paperclip) | `M9 13l6-6a2 2 0 1 1 3 3l-8 8a4 4 0 0 1-6-6l8-8a6 6 0 0 1 9 8l-8 8` | attach button 26 |
| edit | `M14.5 5.5l4 4L8 20H4v-4L14.5 5.5z` | swipe `改名` 24 |
| export | `M12 4v11M7.5 10.5L12 15l4.5-4.5M5 19h14` | swipe `导出` 24 |
| trash | `M5 7h14M10 7V4h4v3M8 7l1 13h6l1-13` | swipe `移除` 24 |
| clock | `M12 5a7 7 0 1 0 0 14 7 7 0 0 0 0-14ZM12 9v3.5l2.5 1.5` | pending tick 12, stroke 2 |
| check | `M4 12.5l5 5L20 6.5` | sent tick 15×10, stroke 2.4 |
| checks | `M2.5 12.5l4.5 4.5L17 7M11.5 16l1.5 1.5L21.5 9` | synced tick 15×10, stroke 2.4 |

### 3.9 Sheet chrome

Overlay covers screen, z 50. Shade `rgba(0,0,0,.40)`, opacity transition
300 ms. Sheet wrap anchored bottom, padding 0 8 (8 + safe-area bottom;
8 flat when keyboard open), max-height 92%, slides from
`translateY(105%)` to 0 over 300 ms `cubic-bezier(.2,.9,.3,1)`.
Sheet: sheet-bg, radius 14, padding 18 16 16, scrollable.
Title 17/22 600 centered, margin 0 24 6. Body text 14/19 text-2 centered,
margin 0 8 14. Action group: margin-top 10, bg, radius 12, clipped;
action min-height 52, padding 13 16, 17/22, accent, centered; separators
full-width 0.5 sep; danger variant danger text; strong variant 600.
Cancel group separate, margin-top 8, radius 12, strong `取消`.
Inputs: bg, radius 10, padding 11 12, 17 pt, inset 0.5 sep ring.
Export text area height 36vh, 14/19. Login choices inside sheet:
margin-top 12; primary/alt margin-top 12; login note margin-top 12.
Close: shade/cancel tap; content removed after 320 ms.

### 3.10 Motion

| Animation | Spec |
|---|---|
| Page push / pop / settle | 380 / 300 / 300 ms `cubic-bezier(.2,.9,.3,1)` |
| Under-page shade | opacity 300 ms ease |
| Sheet slide / shade | 300 ms same curve / 300 ms ease |
| Row swipe settle, PTR settle | 280 ms same curve |
| Bubble entrance | 200 ms same curve, from scale 0.9 + translateY 8, opacity 0 |
| Toast entrance | 220 ms same curve, from translateY −8, opacity 0 |
| Send button show/hide | transform 180 ms `cubic-bezier(.2,.9,.3,1.4)` (overshoot), opacity 140 ms; hidden = scale 0, opacity 0, non-interactive |
| Scroll-down show/hide | opacity/transform 180 ms ease; hidden translateY 8 |
| Finder match flash | accent ring `0 0 0 3px` held 0–60%, gone at 100%, 900 ms |
| Spinner | 0.8 s linear infinite |
| Typing dots | §3.5 |

Reduced motion (`prefers-reduced-motion`): page/sheet transitions become
opacity 150 ms (sheet no slide), row/PTR settle transitions off, bubble /
toast / flash animations off, typing duration 2.4 s, send/scroll-down
fade only (no transform).

---

## 4. Interaction behaviors

### 4.1 Pull-to-refresh (list only)

Custom gesture (`src/ui/gestures.ts`), not the platform control:

- Armed only on list page, not while initial loading, and only if at least
  one account is non-legacy and non-expired; starts only at scrollTop 0.
- Pull distance = `min(120, dy × 0.45)` (0.45 damping). Indicator (44 pt
  tall, spinner 20 + label) translates with the content; visible once
  pull > 8. Labels: `下拉刷新额度`, at pull ≥ 70 `松开刷新额度` with
  accent spinner segment.
- Release at ≥ 70: content holds at 44, label `更新中…`, spinner animates;
  refresh runs **sequentially**: for each account in list order, if
  non-legacy, non-expired and not already busy, await its quota refresh.
  Nav status shows `更新中…` throughout. Then settle back (280 ms).
- Release below 70, or dragging up past −8: cancel, settle to 0.
- No pull-to-refresh on chat or info pages.

### 4.2 Edge-swipe back (chat and info)

- Touch must start within 24 pt of the left edge, single finger; disabled
  while a sheet is open or a nav animation is running. List page has none.
- Direction lock after 8 pt: vertical-dominant movement cancels the
  gesture; horizontal locks and follows the finger, page clamped to
  0…width, under-page parallax from −25% width toward 0 proportionally.
- Release: pop completes if dragged > 35% of width **or** flick velocity
  > 0.5 pt/ms (velocity measured over the last ≥60 ms of movement,
  max 12 sampled points). Settle 300 ms either way.
- Chat pop also exits finder mode and deselects the account; info pop
  returns to chat. Back chevrons do the same without the drag.

### 4.3 Row swipe actions (list)

- Left swipe on a row reveals its actions (§3.8); direction locks after
  8 pt (horizontal must be ≥ vertical, else it's a scroll). Starting a
  swipe closes any other open row — only one row open at a time.
- Overshoot resistance 0.3× beyond fully closed/open. Release: opens if
  dragged past half the actions width or flick velocity < −0.5 pt/ms;
  otherwise closes. Settle 280 ms. The click following a real swipe is
  swallowed (350 ms window) so it doesn't open the chat.
- Tapping the main area of the already-open row just closes it; tapping a
  closed row opens that chat (and closes any open row). Choosing an action
  closes the row, then opens the corresponding sheet. Any list re-render
  with changed content closes the open row.

### 4.4 Keyboard handling

Web implementation pins the app shell to the visual viewport
(`src/ui/keyboard.ts`): height/top follow `visualViewport`, page scroll is
held at 0, and `body.kb` is set when the occluded height exceeds 80 pt.
Effect to replicate in SwiftUI: composer, finder bar and sheet sit flush
on the keyboard with **no home-indicator gap** — their bottom padding
drops the safe-area inset (composer/finder: 6 pt flat; sheet wrap: 8 pt
flat) while the keyboard is up, and restores `+ safe-area` when down.
Normal SwiftUI keyboard avoidance gives this; just don't add extra
safe-area padding above the keyboard.

Return key: in rename/proxy fields it saves; in finder field it jumps to
next match; in the composer it inserts a newline (send is button-only,
despite `enterkeyhint="send"`).

### 4.5 Send flow and message states

Composer send button appears (scale-in, §3.10) only when draft text
trimmed is non-empty or ≥1 attachment exists, and is disabled while the
account is busy or attachments are still reading. Draft text is sent
**untrimmed**.

Sequence:

1. If account busy → send does nothing.
2. If an approval is pending → `abandon-send` sheet (§2.6); confirming
   abandons the approval first and sends only if abandon succeeds.
3. Send: transcript scrolls to bottom; busy action `send`; composer action
   button becomes the red stop button; subtitle `正在输入…`; list summary
   `正在回复…`.
4. Optimistic bubble: while busy `send`/`stop`, if the draft still has
   content and no `pending` message with identical content exists, an
   outgoing bubble shows draft text (or attachment names joined by `、`)
   with a clock tick, followed by the typing/streaming bubble. Once the
   backend record contains the pending message, the optimistic copy is
   suppressed.
5. Streaming: progress text events (§4.8) replace the typing dots in the
   incoming bubble as they arrive (rendered via rAF); auto-scrolls only
   if already near bottom.
6. On success the draft (text + files) is deleted. On failure the draft is
   kept, an error toast shows, and the message record may carry
   `pending`/`unknown`/`failed` state (below).
7. After any send/retry settles, if the account has `pending`/`unknown`
   outgoing messages and nothing else is running, an automatic sync
   reconciles against server history.

Stop button (busy `send`/`approval`/`stop`): requests cancellation;
busy becomes `stop`, subtitle stays `正在输入…`. If the cancel call itself
fails, busy reverts to the previous action and an error toast shows.
Sync/refresh (`refresh` busy) is **not** stoppable and shows no stop
button.

Message delivery states (`MsgState`) and UI:

| State | Tick | Extra UI | Meaning |
|---|---|---|---|
| `pending` | clock | counts toward auto-sync | sent locally, unconfirmed |
| `sent` | single check | — | accepted |
| `synced` | double check | — | confirmed in server history |
| `failed` | none | red `!` → `msg` sheet | send failed |
| `unknown` | none | red `!` → `msg` sheet | may or may not have landed |
| absent | single check (none if legacy) | — | historical record |

`msg` sheet actions: `重试发送` re-sends by `clientId` (busy `send`, then
auto-sync check); `删除本地` deletes only the local record (busy `edit`).
Both disabled while the account is busy.

### 4.6 Drafts and attachments

- One draft per account (text + files), kept in memory across navigation
  and account switches; deleted on successful send, and when the account
  is removed or its chat cleared. Not persisted across launches (frontend
  state only).
- Composer field auto-grows to max 132 pt (6 lines), then scrolls.
- Attachment picking: multi-select. Validation over existing + new files:
  total count ≤ 3, no zero-byte files, combined size ≤ 20 MiB
  (20×1024×1024). Violation → toast `最多 3 个非空附件，合计不超过 20 MB`,
  nothing added. Read failure → toast `无法读取附件`.
- While reading: attach button, per-thumb remove, clear-all disabled;
  strip title appends ` · 读取中…`; send button hidden/disabled.
- Upload payload per file: `name`, `mimeType` (may be empty string),
  `size`, `dataBase64`. Image thumbnails preview from the base64 data.

### 4.7 Search behaviors

- **List search**: filters accounts by title or email, case-insensitive
  substring, query trimmed. Active and legacy sections filter
  independently; `取消` clears query, blurs field, hides itself. Search UI
  exists only when ≥1 account. Note: the legacy-only `登录 Hark` button
  and section headers follow the filtered result; no-match state §2.2.
- **Finder**: matches message **content** only, case-insensitive substring,
  query trimmed. Typing jumps to the first match; prev/next and Return
  cycle with wrap-around; target row scrolls to center and flashes
  (§3.10). Highlighting applies to all bubbles while query non-empty and
  disables linkification. Prev/next disabled with zero matches.

### 4.8 Refresh / poll cadence as seen from the UI

There is **no periodic polling timer in the frontend** (no `setInterval`
anywhere in `src/`). Data reaches the UI only through:

1. Initial `reload()` on launch (full account list + proxy URL).
2. Awaited command results: every mutation returns the full updated
   `Account` record, which replaces the local copy (§5.3).
3. Streaming progress events named `hark-progress` with payload
   `{ id, request, text }`; accepted only when `request` matches the
   in-flight job and busy action is `send` or `approval`. A failed event
   subscription is ignored (final reply still arrives via the command
   result).
4. Foreground sync: when the app becomes visible again, if the active
   account has `pending`/`unknown` outgoing messages and is idle, a sync
   runs automatically. Same auto-sync after send/retry (§4.5 step 7).
5. Manual refreshes: pull-to-refresh (§4.1), info `刷新额度`
   (quota only) and `同步对话` (history reconcile) — both present as
   busy `refresh`.

Any backend-internal polling is invisible to this layer; a UIKit port
should reproduce exactly these triggers and no timer.

Concurrency guards (controller): one job per account at a time; mutations
blocked while initial load runs; legacy accounts reject all mutations;
only one login in flight globally. On mutation error for an existing
account, that one record is re-fetched and reconciled (expired-auth or
deferred-deletion may have persisted despite the error), preserving the
original error toast. A mutation result whose id doesn't match, or that
comes back legacy/id-less, fails with `账号响应不匹配`.

### 4.9 Approval handling, including 稍后处理 (abandon)

- Approval card renders after the last message, before any streaming row.
  List row shows `待确认请求` + badge `1`; chat subtitle `待确认请求`.
- Tapping an option resolves with its index; busy `approval`, subtitle
  `处理中…`, typing/stream bubble shows, all inline buttons disabled.
  Scroll position is preserved (scroll-to-bottom only if already near
  bottom).
- `稍后处理 · 继续对话` abandons the approval without answering
  (busy `approval`, same in-flight presentation), freeing the conversation
  for new messages. It is always present as the last full-width button.
- Sending while approval pending routes through the `abandon-send`
  confirmation sheet (§4.5 step 2) — there is no direct send.
- Summary tap toggles 6-line clamp; expansion state resets when switching
  accounts.

### 4.10 Scrolling, long-press, links, misc

- Near-bottom threshold: within 80 pt of the end. Scroll-down button
  shows when not near bottom; new messages arriving while scrolled up
  increment the unseen badge (`99+` cap); reaching bottom (scroll or
  button) clears it. Opening an account and sending jump to bottom.
- Long-press a bubble 550 ms (cancelled by move/end; resulting click
  swallowed) opens the `copy` sheet; bubbles with empty content don't
  trigger it. Context menu on bubbles is suppressed. Bubble text itself
  is selectable in the web UI.
- Copy uses clipboard API with a fallback; result label `已复制` /
  `请长按文本复制` (§2.6).
- Only `https://` links open externally; anything else errors with toast
  `仅支持 HTTPS 链接`.
- Toast precedence: local error > controller error > backend notice.
  Errors/notices are keyed per account (or `new` for list-level); an error
  raised for a non-active account also surfaces on the list. Dismissing
  clears both error and notice for the current key. Backend `notice` on an
  account record is transient: shown as toast, then dropped from the
  record.
- Proxy save takes effect immediately, no restart; success closes sheet
  and re-renders list/info values.

---

## 5. Data each screen needs (model wiring)

Types below are `src/model.ts` verbatim in shape; optionality matters
(`?` + `| null` = may be absent or null — treat both as nil in Swift).

### 5.1 Core models

```swift
enum Provider { case apple, google, email }

struct Upload {            // outgoing attachment
    var name: String
    var mimeType: String   // may be ""
    var dataBase64: String
    var size: Int          // bytes
}

enum MsgState { case pending, sent, synced, failed, unknown }

struct Message {
    var role: Role                 // .user | .assistant
    var content: String
    var createdAtMs: Int64         // epoch milliseconds
    var media: [Media]?            // { kind: String, url: String, name: String? }
    var clientId: String?          // local outbox id while tracked locally
    var state: MsgState?           // absent on historical/legacy records
    var serverId: String?          // server id once confirmed
}

struct QuotaDetail {
    var planLabel: String
    var planValue: String
    var planSubtext: String?
    var planUsedPercent: Double?   // 0…100 used; UI derives remaining
    var extraLabel: String?
    var extraValue: String?
    var extraSubtext: String?
    var extraUsedPercent: Double?
}

struct Approval {
    var summary: String
    var options: [(label: String, destructive: Bool)]
}

struct Account {
    var id: String
    var alias: String              // may be "" → fall back to email, then "Hark"
    var email: String?
    var legacy: Bool               // read-only archive record
    var expired: Bool              // login expired
    var quota: QuotaDetail?
    var messages: [Message]
    var approval: Approval?
    var notice: String?            // transient toast; dropped after display
}

struct ViewState {
    var accounts: [Account]
    var active: String?            // active account id
    var loading: Bool              // initial load
    var error: String              // "" = none; for active account (or list)
    var loadError: String          // "" = load succeeded
    var proxyUrl: String           // "" = direct
    var notice: String             // "" = none; transient toast
    var busy: [String: String]     // accountId → action (below)
    var progress: [String: String] // accountId → streaming text
}
```

Busy action strings: `login`, `edit` (rename/discard), `refresh`
(quota refresh **and** sync), `delete`, `clear`, `approval`
(approve/abandon), `send` (send/retry), `stop` (cancel requested).
Absence of the account's key = idle.

### 5.2 Per-screen field requirements

| Screen | Reads | Local UI state (not in model) |
|---|---|---|
| List | `accounts[]` (id, alias, email, legacy, expired, quota, approval?, messages for last-time/last-content), `loading`, `loadError`, `busy`, `proxyUrl` (welcome), `error`/`notice` | search query, open swipe row, PTR state |
| Welcome | `busy` (login), `proxyUrl` | — |
| Chat | active `Account` whole record, `busy[id]`, `progress[id]`, `error`/`notice` | draft (text/files/reading) per account, finder on/query/match index, approval expanded, near-bottom, unseen count |
| Info | `Account` (alias, email, legacy, expired, quota, messages count only for change detection), `busy[id]`, `proxyUrl` | — |
| Sheets | target `Account`, `busy`, `proxyUrl`; `msg` sheet needs message `clientId`; `copy` needs message `content`; `export` needs all `messages` (role+content) | sheet kind, target id, clientId, copied text |
| Toast | `error`, `notice` (+ local validation error) | shown text, auto-dismiss timer |

Derived values the port must compute identically: account title, avatar
initial + gradient index (§3.4), quota summary/segments/minRemaining
(§3.6), list time / date label / clock (§3.7), bubble group flags (§3.5),
last-message timestamp, needs-sync = non-legacy account with any
`pending`/`unknown` message, file size/ext labels (§3.7).

### 5.3 API surface the UI calls (`API` in `model.ts`)

All mutations are async and report success/failure to the UI; each carries
a fresh request UUID internally for progress/cancel matching.

| UI call | Backend command | Notes |
|---|---|---|
| `reload()` | `get_manager_state`, then `get_proxy_url` | initial load; also `重新载入` |
| `login(provider, id?)` | `login_hark` | id nil = new account (prepend + select) |
| `refresh(id)` | `trigger_quota_sync` | busy `refresh` |
| `sync(id)` | `sync_direct_chat` | busy `refresh`; auto-sync triggers §4.8 |
| `send(id, text, files)` | `send_direct_message` (+ device timezone) | busy `send`; progress events |
| `retry(id, clientId)` | `retry_direct_message` | busy `send` |
| `discard(id, clientId)` | `discard_direct_message` | busy `edit` |
| `approve(id, index)` | `resolve_direct_approval` | busy `approval`; progress events |
| `abandonApproval(id)` | `abandon_direct_approval` | busy `approval` |
| `stop(id)` | `cancel_direct_message` | only during `send`/`approval` |
| `rename(id, alias)` | `rename_account` | busy `edit` |
| `clear(id)` | `clear_direct_chat` | busy `clear` |
| `remove(id)` | `remove_account` | busy `delete`; record dropped locally |
| `setProxy(url)` | `set_proxy_url` | `""` clears; immediate effect |
| `open(url)` | `open_external_url` | https only, else `仅支持 HTTPS 链接` |
| `select(id?)`, `dismiss()`, `foreground()` | — (local) | navigation, toast dismiss, foreground sync check |

Progress event: `hark-progress` → `{ id: String, request: String,
text: String }` (§4.8).

### 5.4 UIKit port notes (derived, not source facts)

- Model the three pages as a custom stack (or `NavigationStack` with
  hidden bars) to reproduce the −25% parallax + shade; stock push
  animation is close but the under-page dimming is custom.
- Keep the controller semantics (§4.8 guards, per-account busy/progress
  dictionaries, error/notice keying) in an `@Observable` store; views
  above are pure functions of `ViewState` + local state in §5.2.
- Colors: define the §3.1 table as dynamic colors keyed on
  `colorScheme`; do not substitute system semantic colors — values differ
  (e.g. chat bg `#DBE4EC`, outgoing bubble `#E1FFC7`/`#2B5278`).
- Bubble tail/grouping (§3.5) needs a custom `Shape`; meta-in-last-line
  float is the hardest layout to match — approximate with an
  `HStack` baseline-aligned meta at the bubble's bottom-trailing, or a
  custom layout that reserves meta width on the final line.
