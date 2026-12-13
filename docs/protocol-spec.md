# Hark Protocol Specification (for UIKit reimplementation)

Extracted exactly from the Tauri/Rust reference implementation on branch
`feat/tg-ui-optimize`, head `4bda23c`, files:

- `src-tauri/src/protocol_hark.rs` (endpoints, OAuth, poll, quota, upload)
- `src-tauri/src/auth.rs` (login/session orchestration)
- `src-tauri/src/session_cookies.rs` (cookie capture/merge/header, callback parsing)
- `src-tauri/src/storage.rs` (local persistence, message state, snapshot merge)
- `src-tauri/src/protocol_client.rs` (HTTP client, proxy, media download, outcome types)
- `src-tauri/src/commands.rs` (call-site state transitions, validation, cancel/retry/abandon)

Field names below are quoted character-for-character from the wire JSON unless
labelled as local-storage/IPC fields. Anything the reference does not establish
is collected in §10 "Ambiguities / not in the reference". Do not invent values
for those.

---

## 1. Transport: base URL, headers, timeouts, proxy

### 1.1 Base URL and origins

| Constant | Value |
|---|---|
| API base (`HARK_API_BASE`) | `https://app.hark.com/api` |
| Origin header | `https://app.hark.com` |
| Thread URL constructed locally | `https://app.hark.com/chat/{cid}` |
| OAuth callback scheme/host | `hark-desktop://sign-in` |

There is no environment/region host switching: region travels only as the
`hark_region` query parameter / `X-Hark-Region` header during login (§3).
All API calls go to `app.hark.com` regardless of region.

### 1.2 Default headers

Authenticated API calls use `hark_headers(cookie_header)`, exactly:

```
Cookie: <authorized_header output, §4.3>     (omitted only if the value is not a valid header value)
Origin: https://app.hark.com
Referer: https://app.hark.com/
Accept: application/json
User-Agent: Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/136.0.0.0 Safari/537.36
Content-Type: application/json               (only on requests with a JSON body; set by reqwest `.json()`)
```

Notes:

- The User-Agent (`CHROME_UA`) is a client-level default, so it is also sent
  on the unauthenticated OAuth calls and on the S3 upload PUT and media GETs.
- No `Authorization` header, no `Accept-Language`, no API key, no CSRF token
  header anywhere in the reference. Authentication is cookie-only.
- OAuth start/redeem (§3) do **not** use `hark_headers`. They set only:
  `Origin: https://app.hark.com`, `Referer: https://app.hark.com/login`,
  plus UA and JSON `Content-Type`. No `Cookie`, no explicit `Accept`.
  Redeem additionally sets `X-Hark-Region: <region>` when a region is known.
- The S3 upload PUT (§7) sets only `Content-Type: <put_ct>` plus UA.
  No cookie/origin/referer/accept is sent to the presigned URL.
- Media download GETs (§5.9) set only UA, plus `Cookie` under the strict
  origin rules in §5.9. No origin/referer/accept.

### 1.3 HTTP client behaviour (`build_protocol_http_client(timeout_secs)`)

- `https_only(true)` — plain-HTTP URLs are rejected by the client.
- Redirects: **none** (`Policy::none()`). A 3xx is returned to the caller and
  classified by status (see per-endpoint handling; e.g. poll treats 3xx as a
  client error, send treats it as unknown/`Unavailable`).
- Connect timeout: **10 s** for every protocol client.
- Total per-request timeout: caller-supplied, see table. (reqwest's timeout
  covers the whole request including body read; it is per request, not per
  operation. A fresh client is built per top-level operation, and the same
  client is reused for all requests inside that operation.)

| Operation | Client timeout |
|---|---|
| `fetch_account_status` (get-session + billing + profile, sequential) | 15 s |
| OAuth social start | 20 s |
| OAuth redeem | 20 s |
| `send_and_poll_reply` (main-conv, pre-poll, uploads, send, poll loop, media) | 60 s |
| `resolve_approval_and_resume` (pre-poll, tool-response, poll loop, media) | 35 s |
| `fetch_chat_snapshot` (main-conv, snapshot poll, media) | 35 s |
| Media download (`fetch_media_response`, own client per hop) | 30 s total deadline across hops, 10 s connect per hop |

Consequence for the poll loop: a single poll request may block up to the
client timeout (60 s / 35 s) and the loop deadlines (§5.6) are only
re-checked after it returns.

### 1.4 Proxy

- Optional user-configured proxy applied to **all** Hark API traffic
  (including OAuth, upload PUT, media). Persisted as `proxyUrl` (§8).
- Accepted schemes: `http`, `https`, `socks5`, `socks5h`; host must be
  non-empty; validated by actually constructing the reqwest proxy.
  Empty/whitespace string = no proxy. The persisted form is the URL-parser
  normalized string (e.g. `http://127.0.0.1:7890` → `http://127.0.0.1:7890/`).
- When a proxy is set it overrides any environment/system proxy
  (`no_proxy().proxy(...)`). When unset, the protocol client keeps reqwest
  defaults (environment proxy variables if present — none on iOS).
- Media downloads differ: with no user proxy they force `no_proxy()` plus a
  custom DNS resolver that only returns public IPs (§5.9); with a user proxy
  the proxy resolves DNS and that resolver is not used.
- Clients are built per call, so changing the proxy takes effect immediately.

### 1.5 Outcome classification (`ProtocolOutcome<T>`)

Every protocol operation returns one of these; the Swift port should keep the
same taxonomy because local state transitions depend on it (§5.7):

| Variant | Meaning |
|---|---|
| `Ok(T)` | Completed. |
| `NeedsAuth(String)` | Session invalid/expired (almost always HTTP 401 or 403). Caller marks account `expired`. |
| `NeedsApproval { partial_text, thread_url, approval, server_id, user_server_id, notice }` | Assistant is blocked on a user-input/approval request (§5.8). |
| `Failed(String)` | Definitely **not** accepted by the server (pre-send failure or send 4xx). Safe to mark the local message `failed` and retry later. |
| `StaleApproval(String)` | The approval being resolved no longer exists server-side (4xx on tool-response). |
| `Unavailable(String)` | Outcome **unknown**: the request may have been accepted (network error / 5xx on send, poll timeout, approval-like state without a resolvable request, …). Local message becomes `unknown`, never auto-resent blindly. |

Transport errors are described to the user distinguishing timeout /
connect-DNS failure / HTTP status / decode-body failure, with the underlying
detail trimmed to 160 chars. (Wording is UI copy; the classification above is
the protocol-relevant part.)

---

## 2. Endpoint catalogue

All paths are relative to `https://app.hark.com/api` unless noted.
"Cookies captured" = raw `Set-Cookie` response headers are fed to the
renewal merge (§4.2). This happens for every authenticated API response
listed, success or failure, as long as a response was received.

| # | Method & path | Auth | Cookies captured | § |
|---|---|---|---|---|
| 1 | `POST /auth/sign-in/social` | none | no | 3.2 |
| 2 | `GET https://app.hark.com/api/auth/expo-authorization-proxy?authorizationURL=…&hark_region=…` | browser | n/a (browser) | 3.3 |
| 3 | `POST /auth/desktop-sign-in/redeem[?hark_region=…]` | code+verifier | direct (response is the session) | 3.5 |
| 4 | `GET /auth/get-session` | cookie | yes | 6.1 |
| 5 | `GET /billing/summary` | cookie | yes | 6.2 |
| 6 | `GET /profile` | cookie | yes | 6.1 |
| 7 | `GET /conversations/main?timezone=…` | cookie | yes | 5.1 |
| 8 | `GET /sync/poll?conversationId=…&manager=…&v=2&mode=in_tab&dial=initial&first=1` | cookie | yes | 5.5 |
| 9 | `POST /messages/send?cid=…` | cookie | yes | 5.4 |
| 10 | `POST /messages/tool-response` | cookie | yes | 5.8 |
| 11 | `POST /files/upload/{cid}/presign` | cookie | yes | 7.1 |
| 12 | `PUT <upload_url>` (presigned, external host) | signature in URL | no | 7.2 |
| 13 | `POST /files/{cid}/{attachment_id}/finalize` | cookie | yes | 7.3 |
| 14 | `POST /images/presign` | cookie | yes | 5.9 |
| 15 | `GET <media url>` (artifact/attachment download) | cookie only if origin is `https://app.hark.com` | no | 5.9 |

There is **no conversations-list endpoint** in the reference, no
conversation-create/delete/rename, no message-edit/delete, no server-side
abort/cancel endpoint, and no logout endpoint. The app only ever talks to
one bound conversation per account (the "main" conversation, or a previously
bound thread URL). See §10.

### 2.1 Status-code classification summary

401 and 403 are treated identically everywhere: `NeedsAuth`.
429 is special-cased in exactly two places: OAuth social start (§3.2,
surfaced to the user with a wait hint, no automatic retry) and the reply
poll loop (§5.6, backoff honouring `Retry-After`). Everywhere else 429
falls into the generic bucket for that endpoint (notably: on
`POST /messages/send` it is a 4xx → `Failed`, and `Retry-After` is ignored;
on the one-shot snapshot poll it is a generic non-2xx → `Unavailable`).

Per-endpoint detail is in the sections below; the pattern is:

- Pre-send / read endpoints: network error or non-2xx (other than 401/403)
  → `Unavailable`, except inside `send_and_poll_reply` before the send POST
  where failures are downgraded to `Failed` (definitely not accepted).
- `POST /messages/send`: 401/403 → `NeedsAuth`; 404 on a *bound* thread →
  one retry against the main conversation; other 4xx → `Failed`;
  5xx/3xx/network → `Unavailable` (unknown).
- `POST /messages/tool-response`: 401/403 → `NeedsAuth`; other 4xx →
  `StaleApproval`; 5xx/3xx/network → `Unavailable` (decision may have applied).
- Poll loop: 2xx healthy; 401/403 → `NeedsAuth` immediately; 429 →
  rate-limit delay; 5xx/network → exponential backoff; other (incl. 3xx,
  404, 422) → client error, abort after 3 consecutive.

Error response bodies are almost never parsed. Exceptions: OAuth start and
redeem read a `message` string (redeem also falls back to `code`); send and
tool-response include the first 180 / 160 chars of the body verbatim in the
error string.

---

## 3. Login flow

Providers accepted by the app layer: `"google"`, `"apple"`, `"email"`.
Anything else is rejected locally (`不支持的登录方式`) before any request.
Google/Apple use the desktop OAuth + PKCE flow below; email uses an in-app
webview (§3.7). Both end at the same cookie-storage path (§3.6).

### 3.1 PKCE / nonce generation (`generate_hark_pkce`)

This is **non-standard PKCE**: the challenge is smuggled inside the callback
`nonce`, and no `code_challenge` is sent to the social-start endpoint.

```
verifier  = base64url_nopad( 32 cryptographically-random bytes )   // 43 chars, [A-Za-z0-9_-]
challenge = base64url_nopad( SHA-256( verifier as ASCII bytes ) )  // 43 chars
nonce     = "pkce." + challenge                                    // 48 chars total
```

- Random source: `rand::thread_rng().fill_bytes` (OS-seeded CSPRNG).
  Swift equivalent: `SecRandomCopyBytes` / `SystemRandomNumberGenerator`.
- Encoding is URL-safe base64 **without padding** for both values.
- The verifier is kept only in memory; it is sent once, at redeem (§3.5).
- The nonce is sent in the callback URL (§3.2) and must come back verbatim
  in the callback (§3.4); that equality check is the CSRF/state binding.

### 3.2 Social start: `POST /auth/sign-in/social`

Callback URL construction (`build_hark_callback_url`):

```
hark-desktop://sign-in?nonce=<nonce>                  // as used by auth.rs (loopback_port = None)
hark-desktop://sign-in?nonce=<nonce>&loopback_port=<port>   // supported by the builder, unused by auth.rs
```

Query values are percent-encoded by the URL builder (the nonce alphabet
needs no encoding except none; `.` is left as-is).

Request (headers per §1.2 OAuth variant; client timeout 20 s):

```json
{
  "provider": "google",
  "callbackURL": "hark-desktop://sign-in?nonce=pkce.<challenge>",
  "errorCallbackURL": "hark-desktop://sign-in?nonce=pkce.<challenge>",
  "disableRedirect": true
}
```

- `provider` normalization inside `start_hark_desktop_oauth`: trim +
  lowercase; `"apple"` stays `"apple"`, **anything else becomes `"google"`**.
  (The app layer already restricts to google/apple/email, so in practice
  only google/apple reach here.)
- `callbackURL` and `errorCallbackURL` are the identical string.

Response handling:

- Response header `x-hark-region` (trimmed, non-empty) is captured as the
  region. If absent, region defaults to `"us"`. ⚠ This default is applied
  unconditionally — the reference always ends up with a region.
- `Retry-After` response header is read as integer seconds only
  (HTTP-date form is **not** parsed here).
- Non-2xx:
  - 429 → error `Hark 接口触发临时限流（HTTP 429…）` with wait hint:
    `，约需等待 {ceil(s/60)} 分钟` if `s >= 60`, `，约需等待 {s} 秒` if
    smaller, `，请稍后重试` if no parseable `Retry-After`. No automatic retry.
  - Other → error includes body JSON field `message` if present, else
    `HTTP {status}`.
- 2xx: body JSON field `url` (string, trimmed, non-empty) is required —
  the provider authorization URL. Missing/empty → error. No other response
  field is read. `Set-Cookie` on this response is ignored.

### 3.3 Browser authorization via expo-authorization-proxy

The browser is **not** sent to `url` directly. It is sent to
(`build_hark_expo_proxy_url`):

```
https://app.hark.com/api/auth/expo-authorization-proxy?authorizationURL=<percent-encoded url>&hark_region=<region>
```

- `authorizationURL` is the `url` from §3.2, percent-encoded as a query
  value by the URL builder.
- `hark_region` is appended iff region is non-empty after trim — in practice
  always, because of the `"us"` default in §3.2.
- Parameter order is `authorizationURL` first, then `hark_region`.

The URL is opened via the external plugin call
`authenticate_web_session(app, browser_url, "hark-desktop", true)`, which
returns the final callback URL string. Its internals (system auth session vs
webview, what the `true` flag means) are **not in the six files** — see §10.
For SwiftUI this maps naturally to `ASWebAuthenticationSession` with
callback URL scheme `hark-desktop`.

Timing: a clock starts just before opening the browser; after it returns,
if elapsed > **600 s** the login is rejected (`授权已超时，请重试`) even if
the callback looks valid. There is no in-browser timeout in the reference
itself.

### 3.4 Callback URL validation (`session_cookies::callback`)

The returned URL must satisfy **all** of:

- scheme exactly `hark-desktop`, host exactly `sign-in`;
- path `""` or `"/"`;
- no username, no password, no port, no fragment;
- query pairs: `nonce` required, must equal the generated nonce exactly;
  `code` required; region taken from `region` **or** `hark_region`;
- presence of `error`, `error_description`, or `cookie` query keys →
  reject outright;
- any of `nonce`/`code`/`region`/`hark_region` appearing twice, or with an
  empty/whitespace-only value → reject;
- unknown query keys are ignored.

Returns `(code, Option<region>)`. Every failure yields the same opaque
error (`授权回调不匹配，请重新登录`); no detail is surfaced.

### 3.5 Redeem: `POST /auth/desktop-sign-in/redeem`

Region resolution: callback region (§3.4) if present, else the start region
(§3.2, which defaults to `"us"`). So in the normal flow a region is always
sent. If a region is present (trimmed, non-empty) it is sent **both** ways:

- query: `?hark_region=<region>`
- header: `X-Hark-Region: <region>`

Request (headers per §1.2 OAuth variant; client timeout 20 s):

```json
{
  "code": "<code from callback>",
  "verifier": "<43-char PKCE verifier from §3.1>",
  "setCookies": true
}
```

Response handling:

- Non-2xx → error with body JSON `message`, else `code`, else `HTTP {status}`.
  (Note: `code` here is an error-code string field, unrelated to the auth code.)
- 2xx: session cookies are collected from **both** sources, in this order
  (`serialize_hark_redeemed_cookies`):
  1. Every `Set-Cookie` response header line, parsed per §4.1; deletion
     directives (`Max-Age<=0` / past `Expires`) are dropped.
  2. Body JSON: if `cookies` is an array, each entry that is a string is
     parsed as a `Set-Cookie` line (deletions dropped), and each entry that
     is an object is taken **verbatim** as a stored cookie object (§4.1
     shape assumed, not validated here). Else if `cookies` or `cookie` is a
     string, it is split into lines and each line parsed as `Set-Cookie`.
- No deduplication at this stage: duplicates by name can exist in the stored
  array; §4.3 resolves them (last wins).
- If the resulting array is empty → error
  (`Hark 授权兑换响应中未包含有效 Cookie`), login aborted.
- Result is the JSON-serialized cookie array string — the `raw`/`data`
  payload stored in the vault packet (§3.6, §8.4).

### 3.6 Identity verification and account creation (`auth::login`)

After redeem (or email webview, §3.7), with `raw` = cookie-array JSON string:

1. `authorized_header(raw)` must succeed (§4.3) — i.e. at least one
   unexpired, well-formed `*.hark.com` cookie. Else login fails, nothing stored.
2. `fetch_account_status(header)` (§6.1) must return `Ok`. Any other outcome
   aborts login with nothing stored. Renewal cookies captured during this
   call are merged into `raw` (§4.2); if the merged result would fail
   `authorized_header`, the pre-merge `raw` is kept instead.
3. Account identity (`subject`): `id:{user.id}` if the session user id is
   present (§6.1), else `mail:{email}`, else login fails
   (`未识别到账号身份，未保存登录`). Email here is the normalized
   (trimmed, lowercased, contains `@`) address from §6.1.
4. Re-login into an existing account slot: if the new `subject` differs from
   the stored one, abort (`登录的不是此账号，原账号未更改`), original
   account untouched.
5. Vault packet stored (§8.4): key = account id (existing id, or a fresh
   UUID v4 hyphenated lowercase for a new account);
   value = JSON string `{"subject": "<subject>", "data": "<raw cookie array JSON string>"}`.
   Note `data` is a string containing JSON, not a nested array.
6. New account record: `alias` = session `name`, else email local part
   (before `@`), else `"Hark"`; `email` = status email or `""`;
   `expired=false`; `quota` = status quota detail (may be `null`);
   `messages=[]`, `threadUrl=null`, `approval=null`.
   Insert rejects a duplicate `subject` or duplicate `id`
   (`这个账号已经存在，请在原账号中重新登录`); on insert failure the vault
   packet just written is removed (rollback).
7. Re-login updates only `expired=false`, `email`, `quota`.
   `alias`, `subject`, `messages`, `threadUrl`, `approval` are preserved.

### 3.7 Email login

`provider == "email"` skips §3.1–§3.5 entirely. The reference calls the
external plugin `web_login_cookies(app)`, which shows the Hark web login page
in an in-app webview and returns captured session cookies in the same
cookie-array JSON string form. Rationale recorded in code: Hark's email API
endpoints demand a CAPTCHA token from non-browser clients, while the web
flow passes invisibly. The webview URL, completion detection, and cookie
extraction are **not in the six files** (§10). From `raw` onward, §3.6
applies unchanged.

### 3.8 Session load and expiry (`auth::session`, `auth::refresh`)

Loading a session for any operation:

1. If the account record has `expired == true` → error `请重新登录`
   immediately, vault not consulted.
2. Load vault packet by account id. Parse `{"subject","data"}`; require
   `packet.subject == account.subject` and `authorized_header(packet.data)`
   to succeed. The resulting header + raw cookie string are the session.
3. Any mismatch/parse failure/empty header → set `expired=true` on the
   account and error `登录已过期，请重新登录`.
   (A vault *transport* error propagates as-is without marking expired.)

Quota refresh (`trigger_quota_sync` → `auth::refresh`): load session, call
`fetch_account_status`, persist cookie renewals (§4.2), then:

- `Ok` with matching subject **and** a quota detail → store quota (and email
  if present). `Ok` with matching subject but **no** quota → error
  `本次未获得额度，保留上次结果`, old quota kept.
- `NeedsAuth`, or `Ok` with a **different** subject → `expired=true`, error.
- `Unavailable`/`Failed`/`StaleApproval`/`NeedsApproval` → error, state unchanged.
- `Ok` with neither subject id nor email → identity error
  (`未识别到账号身份，未保存登录`), state unchanged (not marked expired).

---

## 4. Cookie handling

There is no shared WebKit/OS cookie store. Cookies live only in the vault
packet (§8.4) as a JSON array; the `Cookie` header is rebuilt from it on
every session load, and renewals from `Set-Cookie` are merged back after
every protocol call.

### 4.1 Stored cookie object shape

```json
{
  "name": "__Secure-better-auth.session_token",
  "value": "tok123.sig",
  "domain": ".app.hark.com",
  "path": "/",
  "secure": true,
  "httpOnly": true,
  "sameSite": "lax",
  "expirationDate": 1702592000
}
```

- `name`, `value`, `domain`, `path`, `secure`, `httpOnly` always present in
  objects produced by the reference; `sameSite` and `expirationDate` are
  optional and omitted when unknown.
- `expirationDate` is epoch **seconds** (integer when produced by parsing;
  read back as float).
- The example name above is from the reference's tests. ⚠ **No cookie name
  is hardcoded anywhere in the logic** — see §4.3. The session cookie is
  whatever Hark sets (better-auth style naming in tests:
  `__Secure-better-auth.session_token`, `Max-Age=2592000` = 30 days,
  `Domain=app.hark.com; Path=/; HttpOnly; Secure; SameSite=Lax`).

Parsing one `Set-Cookie` line (`parse_set_cookie`, syntactic only):

- Split on `;`; first segment must be `name=value` (split on first `=`;
  name and value trimmed; empty name → line ignored). Value may itself
  contain `=`.
- Defaults: `domain = "app.hark.com"`, `path = "/"`,
  `secure = name has prefix "__Secure-" or "__Host-"`, `httpOnly = false`,
  `sameSite = none`, no expiry.
- Attributes (case-insensitive names): `Secure` → secure=true;
  `HttpOnly` → httpOnly=true; `Domain=v` → domain stored as `.{v}` with
  leading dots stripped from `v` first — **except** `__Host-` cookies, whose
  domain is stored without the leading dot; `Path=v` → path=v;
  `SameSite=v` → lowercased; `Max-Age=n` → integer seconds;
  `Expires=date` → parsed HTTP date (IMF-fixdate, RFC 850, and asctime
  forms all accepted; 2-digit years: `<70` → 2000s, else 1900s).
  Unknown attributes ignored. Empty attribute values ignored.
- Expiry resolution: `Max-Age` wins over `Expires`.
  `Max-Age <= 0` → deletion directive. `Max-Age > 0` →
  `expirationDate = now + Max-Age`. No `Max-Age`: `Expires <= now` →
  deletion; future `Expires` → that epoch; neither → session cookie
  (no `expirationDate`, never expires locally).

### 4.2 Capture and renewal merge

Capture (`capture_cookies`): after each authenticated API response (§2
table), all raw `Set-Cookie` header values that are valid UTF-8 strings are
appended to a per-operation sink, in order, unparsed. Capture happens
before status classification, so renewals on error responses (including
401) are still collected.

Persist (`auth::persist_cookies`): after the operation finishes — success,
failure, or cancellation of the wait — the sink is drained; if empty,
nothing happens. Otherwise `merge_cookies(raw, lines, now)` runs and, if it
returns a changed array, the vault packet is rewritten with the same
subject. This is **best-effort**: a vault write failure is logged and
swallowed; it never fails the operation. Note the merge runs against the
cookie string loaded at session start, so concurrent operations on the same
account could clobber each other's renewals (the app layer serializes
per-account work with exclusive jobs, §8.5).

Merge rules (`merge_cookies`):

1. Stored entries whose `expirationDate <= now` are pruned first.
2. Each captured line is parsed (§4.1); unparseable lines skipped.
3. Policy filter — a captured cookie is **never stored** if any of:
   - normalized domain (trim, strip leading `.`, lowercase) is not
     `hark.com` or `*.hark.com`;
   - `path` is not one of `/`, `/api`, `/api/`;
   - `name` contains bytes outside `[A-Za-z0-9._-]`;
   - it is not a deletion and `value` is empty or contains bytes outside
     ASCII graphic (`0x21`–`0x7E`) or contains `;`.
     (So values with spaces or non-ASCII are dropped.)
4. Identity key = `(name, normalized domain, path)`. Same name on `/` and
   `/api` are distinct stored cookies.
5. Deletion directive → remove the entry with that key if present.
   Otherwise replace the entry with that key in place, or append if new.
6. Returns the new JSON array string **only if something actually changed**
   (prune, delete, replace-with-different, append); identical renewal →
   no vault write.

### 4.3 Building the `Cookie` header (`authorized_header`)

Applied to the stored array at session load and right after login:

1. Parse the array; non-JSON → error.
2. For each entry, keep it only if **all** hold:
   - `name` and `value` are strings;
   - `domain` (default `"app.hark.com"` if missing/non-string), leading
     `.` stripped, equals `hark.com` or ends with `.hark.com`
     (case-sensitive comparison here — stored domains are already
     normalized by §4.1/§4.2, but verbatim body objects from redeem are not);
   - `path` (default `"/"`) is `/`, `/api`, or `/api/`;
   - `expirationDate` absent, or `> now` (epoch seconds, float compare);
   - `name` non-empty, all bytes in `[A-Za-z0-9._-]`;
   - `value` non-empty, all bytes ASCII graphic and not `;`.
3. Deduplicate **by name only** (path/domain ignored at this stage):
   later entries overwrite earlier ones.
4. If nothing survives → error (`登录已过期，请重新登录`).
5. Header = `name=value` pairs **sorted by name** (BTreeMap order),
   joined with `"; "`.

⚠ No specific cookie name is required. Any single surviving `*.hark.com`
cookie produces a header and passes local validation; whether it actually
authenticates is decided by the server (401/403 → `NeedsAuth`).

`secure` / `httpOnly` / `sameSite` are stored but never consulted when
building the header (all traffic is HTTPS to `app.hark.com` anyway).

---

## 5. Conversations and messages

### 5.1 Main conversation: `GET /conversations/main?timezone=<tz>`

- Query: single parameter `timezone`. Value: caller-supplied timezone if
  non-empty after trim, else `"Asia/Shanghai"`. (Where the frontend gets
  the timezone is outside the six files; commands pass an optional string
  through. Snapshot sync and approval resume pass no timezone, so they use
  the default when they need the main conversation.)
- Headers: `hark_headers`. Cookies captured.
- 401/403 → `NeedsAuth`. Network error / other non-2xx / invalid JSON →
  `Unavailable` (downgraded to `Failed` when called pre-send, §5.4).
- Response fields read: `conversationId`, else `id` — first non-empty
  trimmed string is the cid. Missing → `Unavailable`
  (`Hark 主会话缺少 conversationId`). No other field is read; in
  particular no message history is taken from this response.

Bound-thread cid extraction (`parse_hark_cid_from_thread_url`) from the
stored `threadUrl`:

1. If it parses as a URL: query `cid` or `conversationId` (first match,
   non-empty) wins; else the path segment immediately following a segment
   equal to `chat`, `c`, or `conversations`, unless that segment is
   `main` or `new`.
2. If it does not parse as a URL and contains no `/` and no space, the
   whole string is taken as a bare cid.
3. Otherwise no cid → fall back to the main conversation.

Whenever an operation succeeds against a cid, the stored binding is updated
to `threadUrl = "https://app.hark.com/chat/{cid}"`.

### 5.2 Server message model (as parsed from sync frames)

Each message object in a snapshot/patch (§5.5) is parsed into:

| Local field | Wire field(s), in priority order | Default |
|---|---|---|
| `id` | `id`, else the map key / patch `id`/`messageId` fallback | required — message dropped without an id |
| `role` | `role` | `""` |
| `content` | `content`, else `text`, else `message` — **string only** | `""` |
| `is_streaming` | `isStreaming` (bool) | `false` |
| `job_status` | `jobStatus` (string) | `""` |
| `error` | `error` (string) | none |
| `artifacts` | `artifacts` (array of objects, kept verbatim) | `[]` |
| `attachments` | `attachments` (array of objects, kept verbatim) | `[]` |
| `pending_approval` | extracted recursively from the whole object (§5.8) | none |

⚠ `content` must be a plain string. Array-of-parts content
(`[{type:"text",…}]`) is **not** handled — it parses as `""`. Role values
acted on: `"user"` and `"assistant"` (case-insensitive comparisons in the
poll/snapshot logic; snapshot storage lowercases the role). Any other role
is ignored by snapshot sync and never selected as a reply.

`jobStatus` values the logic distinguishes (compared lowercased):

- Active: `running`, `pending`, `queued`, `generating`, `searching`,
  `processing` (plus `isStreaming == true` counts as active).
- Approval-blocked: `waiting_approval`, `requires_action`,
  `pending_approval`, `awaiting_confirmation`, `waiting_confirmation`,
  `approval_required`, `needs_approval`, `requires_approval`.
- Terminal-bad: `failed`, `error`, `cancelled`.
- Anything else (including `completed` and `""`) is treated as settled.
  Completion does **not** require `jobStatus == "completed"` (§5.6).

### 5.3 Approval / tool-request model (as parsed)

Extraction (`extract_hark_pending_approval`) recursively walks any JSON
value (objects and arrays, depth limit: recursion stops beyond depth 8)
looking for an object that has a `userInputRequest` object, subject to:

- The containing object's `status` (lowercased) is not one of
  `completed`, `cancelled`, `failed`, `resolved`, `approved`, `denied`.
- The containing object's `userInputResolution` is absent or `null`.
- `userInputRequest.requestId` (else `userInputRequest.id`) is a non-empty
  trimmed string not in the caller-supplied ignore set (used after
  resolving, §5.8, so the just-answered request is not re-detected).

From the first match (object values are walked in map order — ⚠ serde_json
without `preserve_order` iterates keys sorted, so "first" is by sorted key
path, not wire order), build:

| Local field (`DirectApprovalRequest`) | Source |
|---|---|
| `provider` | constant `"hark"` |
| `approvalId` | `requestId` / `id` above |
| `conversationId` | the cid being polled (not from the payload); `null` if cid empty |
| `dispatchId` | nearest enclosing object's `dispatchId` (else `dispatch_id`) walking down the recursion, else `userInputRequest.dispatchId`; trimmed non-empty; may be `null` |
| `displayHint` | `userInputRequest.displayHint`, trimmed non-empty, else `null` |
| `summary` | `userInputRequest.prompt`, else `title`, else `description`; trimmed non-empty; else `"Hark 请求授权确认"` |
| `options[]` | see below |
| `messageRevision`, `allowAlwaysScope`, `inputMode`, `inputPlaceholder` | **always `null`** — the extractor never populates them |

Options (`{label, decision, destructive}`), first applicable rule:

1. `userInputRequest.choices` is an array → one option per non-empty
   trimmed string entry: `label = decision = <the string>`,
   `destructive = false`. (Non-string entries skipped. If `choices` exists
   but yields no options, rule 2 is **not** tried; rule 3 applies.)
2. Else `userInputRequest.cardFill.candidates` is an array whose first
   entry has a non-empty `secretId` → two options:
   `{label:"允许填充", decision:"{\"approved\":true,\"secretId\":\"<first secretId>\"}", destructive:false}`
   and `{label:"拒绝", decision:"{\"approved\":false}", destructive:true}`.
   Only the **first** candidate is ever offered. The decision is a JSON
   **string**, sent verbatim as the tool-response `value` (§5.8).
3. Else (no options yet): `{label:"允许", decision:"approve", destructive:false}`
   and `{label:"拒绝", decision:"deny", destructive:true}`.

There is no free-text input support in the reference: even if the server
asks for text input, only the options above are offered.

### 5.4 Send: `POST /messages/send?cid=<cid>`

Full send sequence (`send_and_poll_reply`, client timeout 60 s):

1. Empty cookie header → `NeedsAuth` before any request.
2. Resolve cid: bound thread cid (§5.1) if present, else
   `GET /conversations/main`. Main-conv failure here → `Failed`
   (or `NeedsAuth`), **not** `Unavailable`: nothing was sent yet.
3. `manager_id` = fresh UUID v4 hyphenated (see §5.5).
4. Pre-poll snapshot (§5.5): one best-effort poll to learn existing message
   ids (`before_ids`). **All** pre-poll failures are ignored, including
   401 — the send itself will surface auth failure.
5. Attempt loop, at most 2 attempts (second only after bound-thread 404):
   a. Upload attachments (§7) against the current cid. Upload failure →
      `Failed` (or `NeedsAuth`); nothing sent yet. ⚠ On the 404 retry,
      attachments are uploaded **again** from scratch (new presign/finalize).
   b. `responseMessageId` = fresh UUID v4 hyphenated per attempt.
   c. POST send (below).
   d. On 404 with a bound thread on attempt 0: fetch main conversation,
      set transient notice `原对话已失效，已切换到主对话`, re-run pre-poll
      on the new cid, and retry with the **same idempotency key** and a new
      `responseMessageId`.
6. Poll for the reply (§5.6) on the final cid.

Send request — query `cid` duplicates the body's `conversationId`:

```json
{
  "timezone": "Asia/Shanghai",
  "conversationId": "<cid>",
  "message": "<prompt text, verbatim>",
  "idempotencyKey": "<clientId UUID, §5.7>",
  "responseMessageId": "<fresh UUID v4>",
  "attachments": [ /* only present if non-empty; objects from §7.3 */ ]
}
```

- Headers: `hark_headers`. Cookies captured.
- Success = any 2xx. **The response body is not read at all** on success.
  The assistant reply is obtained exclusively by polling (§5.6); the user
  message's server id is inferred from the poll snapshot (§5.6), not from
  the send response.
- 401/403 → `NeedsAuth`. 404 on bound thread, first attempt → main-thread
  retry (above). Other 4xx (including 429; `Retry-After` ignored) →
  `Failed` with `Hark 发送返回 HTTP {status}` + first 180 chars of body.
  5xx, 3xx, or network error → `Unavailable` (may have been accepted).

Local validation before send (`commands::send_direct_message`): text and
files not both empty; `text` ≤ 256 KiB (UTF-8 bytes); ≤ 3 files; each file
name non-empty and ≤ 512 bytes, `localPath` must be absent, size > 0,
decoded base64 length must equal declared `size`, total file size
≤ 20 MiB. Sending is rejected locally while an approval is pending
(`请先处理授权请求`) and if a message with the same clientId already
exists (`消息已存在，请勿重复发送`).

### 5.5 Sync poll: `GET /sync/poll`

Used for: pre-send snapshot, reply polling loop, approval pre-snapshot and
resume polling, and one-shot history sync. Query parameters, exact set and
values (order as constructed; servers should not care):

```
conversationId=<cid>&manager=<uuid v4 hyphenated>&v=2&mode=in_tab&dial=initial&first=1
```

- `manager` is a fresh UUID v4 per top-level operation, reused across all
  polls within it (pre-poll + loop + thread-switch re-poll share one;
  approval pre-poll + resume loop share one; snapshot sync has its own).
  Its server semantics are not documented in the reference (§10) — copy the
  pattern exactly.
- Every poll sends the identical query, including `first=1` and
  `dial=initial` on every iteration. There is no cursor/sequence parameter;
  each response is applied on top of the accumulated local message map.
- Headers: `hark_headers`. Cookies captured on every poll response.

Response body: JSON object; only `frames` is read. `frames` is an array
whose entries are either JSON **strings** (each parsed as JSON) or JSON
objects directly. Unparseable string frames are skipped. Missing/non-array
`frames` = no updates (not an error). Other top-level fields ignored.

Frame types (`type` field); unknown types ignored:

**`snapshot`** — `data` object (or the frame itself if `data` absent):
- `data.messages`: array of message objects (§5.2), or object map
  `id → message object` (key is the fallback id). Each upserts into the
  message map by id, replacing any previous state for that id wholesale.
- `data.windows` and `data.asks`: each is searched for a pending approval
  (§5.3); a found approval becomes a synthetic assistant message with id
  `hark-approval-{approvalId}`, empty content, `jobStatus="requires_approval"`.

**`patches`** — patch array at `data` or `patches`. Each patch has `op`:

- `entry_add` / `message_add`:
  - First, the whole patch is searched for a pending approval (§5.3) →
    synthetic approval message as above.
  - `entry` field (default `"message"`): if not `"message"` and its
    lowercase form contains `approval`, `permission`, `confirm`,
    `consent`, or `authorize`, and no approval is currently known, a
    synthetic assistant message is inserted with id = patch `id` /
    `entryId` / `"hark-approval-prompt"`, `jobStatus="requires_approval"`,
    and error `Hark 当前操作需要授权或交互确认，请切回「网页端」处理`
    (this is the unresolvable-approval path, §5.6). Non-message entries
    are otherwise skipped.
  - Message entries: id from patch `id` / `messageId`; message object from
    `value` / `message`; upserted per §5.2.
- `message_update`: id from `id` / `messageId`; fields object = `fields`
  or the patch itself. If the message exists locally, update in place:
  `content`/`text`/`message` (string) **replaces** content; `delta`
  (string) is **appended** to content (both applied if both present,
  replace first); `isStreaming`, `jobStatus`, `error`, `artifacts`,
  `attachments` replace when present with the right type. A pending
  approval extracted from the fields object is attached to the message.
  If the message does not exist locally, only an extracted approval is
  kept (as a synthetic approval message); the update itself is dropped.
- `panel_add` / `panel_update` / `tool_use_add` / `tool_use_update`:
  search the patch for a pending approval → synthetic approval message.
  If none found and the patch indicates resolution — `fields.userInputResolution`
  or `userInputResolution` present and non-null, or `fields.status`/`status`
  lowercased in {`resolved`,`approved`,`denied`,`cancelled`,`completed`} —
  then any known approval whose `approvalId` equals patch/fields
  `requestId`, or whose `dispatchId` equals patch/fields `dispatchId`,
  is removed from the map.
- Any other `op`: ignored.

One-shot snapshot variant (`fetch_chat_snapshot`, §5.10) uses the same poll
but flattens frames in first-seen server order with slightly different
rules: only `snapshot` messages and `entry_add`/`message_add`/
`message_update` are applied (no synthetic approval messages, no
`windows`/`asks` scan, no panel/tool ops, non-message entries skipped,
updates to unknown ids dropped — though each parsed message still carries
its extracted pending approval for the keep-filter in §5.10); upsert
replaces in place keeping first-seen position.

### 5.6 Reply poll loop and completion evaluation

Loop parameters (`poll_hark_reply`):

- Hard deadline: start + **240 s**. Idle deadline: start + **90 s**,
  extended as below but never past the hard deadline. Loop runs while
  `now < idle_deadline && now < hard_deadline`; on exit →
  `Unavailable("Hark 协议拉取回复超时，请稍后查看")`.
- Each iteration: one `GET /sync/poll` (§5.5), then evaluate state
  (even if the poll failed), then sleep.
- Healthy cadence: **450 ms** before any assistant text has been emitted
  as progress, **300 ms** after. Sleep is capped at the remaining hard
  deadline.
- Status classification per poll response:

  | Status | Class | Behaviour |
  |---|---|---|
  | 200–299 | Healthy | Reset transient attempt counter and consecutive-client-error counter to 0; apply frames. Unparseable body = no frames, still healthy. |
  | 401, 403 | NeedsAuth | Return `NeedsAuth` immediately. |
  | 429 | RateLimited | Sleep `rate_limit_delay` (below); transient attempt += 1. |
  | 500–599 | Transient | Sleep `poll_backoff`; transient attempt += 1. |
  | anything else (incl. 3xx, 404, 422) | ClientError | Consecutive client errors += 1; at **3** return `Unavailable("Hark 同步接口返回 HTTP {status}")`; otherwise sleep `poll_backoff`, transient attempt += 1. |
  | network error | — | Sleep `poll_backoff`; transient attempt += 1. No error-count cap; bounded only by deadlines. |

  Note: 429/5xx/network do not reset the consecutive-client-error counter;
  only a healthy response does.
- `poll_backoff(attempt, jitter)`: `min(1000ms << min(attempt,3) + jitter, 8000ms)`
  — i.e. 1 s, 2 s, 4 s, 8 s, 8 s… plus jitter. Jitter is uniform
  **0–250 ms** inclusive, fresh per sleep, total still capped at 8 s.
  `attempt` is the counter value before incrementing (first failure: 0).
- `rate_limit_delay(retry_after, attempt, jitter)`: if `Retry-After`
  parsed (integer seconds, or HTTP-date converted to seconds-from-now,
  floored at 0): `clamp(retry_after, 500ms, 30s)` — so `Retry-After: 0`
  sleeps 500 ms, anything ≥ 30 sleeps 30 s. If absent/unparseable:
  `poll_backoff(attempt, jitter)`.

Evaluation after each poll (`evaluate_hark_poll_state_inner`):

1. Candidates = assistant messages whose id ∉ `before_ids`. If none, keep
   polling. (For approval resume, see the guard in §5.8.)
2. `best` = candidate with non-empty trimmed content or non-empty
   artifacts/attachments, maximizing `(content length in bytes, artifacts+attachments count)`.
3. `any_active` = any candidate `isStreaming` or jobStatus in the active
   set (§5.2).
4. Approval/error scan over candidates (⚠ HashMap iteration order —
   if multiple candidates qualify differently, which wins is
   nondeterministic in the reference):
   - Candidate with `pending_approval` → return `NeedsApproval` with
     partial text = `best` content (or `""`), partial server id = `best`
     id, the approval, thread URL, and inferred user server id (below).
   - Candidate with approval-blocked jobStatus but no extractable request
     → `Unavailable` with the message's `error` or the default
     `Hark 当前操作需要授权或交互确认，请切回「网页端」处理`.
   - Candidate with jobStatus `failed`/`error`/`cancelled`, **or any
     non-null `error` string**, → `Unavailable` with that error or
     `Hark 任务状态异常: {jobStatus}`. This fires even if another
     candidate has good content, and even while still streaming.
5. Progress/idle extension: if `best` has non-empty content different from
   the last emitted progress text, emit it as progress (full cumulative
   text, not a delta; forwarded to the UI as event `hark-progress` with
   `{id, request, text}`) and set idle deadline to `now + 75 s` (capped at
   hard). Else if `any_active`, idle deadline = `now + 60 s` (capped).
   If there is no `best` but `any_active`, same +60 s extension.
   No candidate/no activity → no extension (90 s initial idle applies).
6. Completion: if `best` exists and **not** `any_active` → `Ok` reply:
   text = `best.content` (may be empty for attachment-only replies),
   media = resolved (§5.9) from **all** candidates' artifacts+attachments
   concatenated, server id = `best.id`, thread URL, inferred user server id.
   Note: a candidate with empty content and no media never completes the
   turn by itself; the loop waits for content/media or deadline.

User server-id inference (`find_user_server_id`): among user messages with
id ∉ `before_ids`: if exactly one, that's it; else if a prompt is known
(send path only) and exactly one candidate's trimmed content equals the
trimmed prompt, that's it; else unknown (`null`). Approval resume passes
no prompt, so only the exactly-one rule applies there.

### 5.7 Idempotency, pending/unknown states, retry, discard, cancel

Idempotency key lifecycle:

- The frontend generates a UUID per send attempt-of-record; commands
  validate it parses as a UUID. This one value is simultaneously:
  the local message `clientId`, the send body's `idempotencyKey`, and the
  job/request identifier for cancellation/progress.
- The user message is **persisted before the network send** with
  `state="pending"`, `clientId=<uuid>`, display content (text plus one
  `\n[附件：{name}]` line per attachment), and storage-only `retryText`
  = the clean typed text (§8.2). A second send with an existing clientId
  is rejected.
- The same key is reused: across the bound-thread-404 main-conversation
  retry (§5.4), and across user-initiated retries of the same local
  message, forever. It is never regenerated for an existing message.
  `responseMessageId` and `manager` are *not* stable — fresh per
  operation/attempt (§5.4, §5.5).

Local user-message states: `pending | sent | synced | failed | unknown`
(assistant messages are `synced`; absent state on old records, §8.2).
Transitions:

| Event | New state | Side effects |
|---|---|---|
| Persisted before send | `pending` | — |
| Send outcome `Ok` | `synced` | `serverId` set from inferred user server id if known; assistant reply appended (if text or media non-empty) with its server id; `threadUrl` updated; `approval` cleared |
| Send outcome `NeedsApproval` | `sent` | Partial assistant text appended if non-empty (with server id); `approval` stored; `threadUrl` updated. `sent` = accepted server-side, approval in flight |
| Send outcome `NeedsAuth` | `failed` | Account `expired=true` |
| Send outcome `Failed` | `failed` | Definitely not accepted; safe to retry |
| Send outcome `Unavailable`/`StaleApproval` | `unknown` | May have been accepted; do not blindly resend |
| User cancels the wait (send/retry) | `unknown` | The future is dropped; the request may still land. Error shown: `已停止等待。消息可能已送达 Hark，请勿重复发送。` |
| Snapshot sync proves server has it (§5.10) | `pending`/`unknown`/`sent` → `synced` | `serverId` filled if absent. `failed` is **never** resurrected by a content match |
| Approval resolved `Ok` | all `sent` → `synced` | Reply appended; approval cleared |
| Approval `StaleApproval` | all `sent` → `unknown` | Approval cleared locally |
| Approval abandoned locally (§5.8) | all `sent` → `unknown` | Approval cleared locally; no server call |
| Retry started | `pending` | Then same outcome table as send |

Retry (`retry_direct_message`), only for states `failed | unknown | pending`
(also blocked while an approval is pending):

- Attachments are not persisted, so retry is text-only: text =
  `retryText`, else display content with trailing `[附件：…]` label lines
  stripped. Empty result → error (`附件消息无法重试，请重新发送`).
- If state was `unknown`: first run one-shot snapshot sync (§5.10) and
  merge. If the message is now `synced`, return without resending.
  `NeedsAuth` from the sync marks the account expired and aborts.
  Any other sync failure falls through to resend — safety relies on the
  reused idempotency key.
- Resend = `send_and_poll_reply` with the same clientId as idempotency
  key, no attachments, current bound thread (re-read after sync, which may
  have switched it).

Discard (`discard_direct_message`): only `pending | failed | unknown`
messages can be deleted locally. `sent`/`synced` cannot (abandon the
approval first to move `sent` → `unknown`).

Cancel (`cancel_direct_message`): signals the job's cancellation channel;
the protocol future is dropped at the next await point. Cookie renewals
captured up to that point are still persisted. Cancellation is purely
local — no server abort exists.

### 5.8 Approval resolution and abandon

Resolve (`resolve_direct_approval` → `resolve_approval_and_resume`,
client timeout 35 s):

1. UI supplies the option **index**; the stored option's `decision` string
   is the value sent. Unknown index → local error.
2. cid = `approval.conversationId`, else cid parsed from stored
   `threadUrl` (§5.1), else local error. `dispatchId` = stored value or
   `""` if `null`. `requestId` = `approval.approvalId`.
3. Pre-poll (§5.5) with the resolved `requestId` in the ignore set, so the
   old request is not re-detected. From the snapshot, record:
   `pre_texts` = content of every assistant message;
   `latest_assistant_id` = last assistant message in snapshot order
   (or last assistant patch); `before_ids` = every message that is
   neither active (streaming / pending approval / active or
   approval-blocked jobStatus) nor the latest assistant message.
   Pre-poll failures are ignored (empty state), like send.
4. `POST /messages/tool-response`, headers `hark_headers`, cookies captured:

```json
{
  "conversationId": "<cid>",
  "dispatchId": "<dispatchId or empty string>",
  "requestId": "<approvalId>",
  "type": "user_input",
  "value": "<decision string, verbatim>"
}
```

   `value` is always a JSON string — including the cardFill decisions,
   which are JSON-encoded strings (§5.3), and the default `"approve"` /
   `"deny"`.
5. Status handling: 401/403 → `NeedsAuth` (approval kept locally for
   after re-login; account marked expired). Other 4xx → `StaleApproval`
   (approval cleared, `sent` → `unknown`). 5xx/3xx/network →
   `Unavailable` (approval and `sent` state kept; decision may have
   applied). Error strings include first 160 chars of body. Success body
   is not read.
6. On success: approval-blocked jobStatuses in the pre-poll message map
   are cleared (status and error), then the reply poll loop (§5.6) runs
   with a resume guard:
   - Candidates prefer brand-new assistant ids (not in `pre_texts`); if
     none, all non-`before_ids` assistants are candidates.
   - Old-status deferral: until a change is observed (any candidate
     active, or content differs from `pre_texts`, or candidate not in
     `pre_texts`) **or 15 s have elapsed** since poll start, an
     approval-blocked status on a pre-existing message is ignored and
     completion is deferred. This prevents the stale pre-resolution state
     from instantly re-triggering.
   - A new pending approval can surface again → `NeedsApproval` with the
     new approval replacing the old; user message stays `sent`.
   - `Ok` → reply appended, `sent` → `synced`, approval cleared.

Abandon (`abandon_direct_approval`): **local only**. No server endpoint is
called (none is known). Requires a pending approval; clears it and moves
`sent` → `unknown`, unlocking the composer. The server may still hold the
approval; a later sync/send surfaces whatever it decided. The message can
then be sync-checked/retried (§5.7) or discarded.

### 5.9 Media/attachment resolution (server → local)

Assistant `artifacts` + `attachments` items (verbatim JSON objects) are
resolved to local media (`resolve_hark_media_items`), at most **12** items
per message, deduplicated by `s3:{s3Key}` else `url:{fullUrl}`:

Item fields read (first non-empty trimmed string wins):

| Purpose | Fields |
|---|---|
| Direct URL | `downloadUrl`, `url` |
| S3 key | `s3Key`, `s3_key` |
| Preview URL | `previewUrl`, `preview_url` (only if `https://`, `http://`, or `data:`) |
| MIME | `mediaType`, `mimeType`, `contentType`, `mime_type` |
| Name | `name`, `filename`, `path`, else last `/`-segment of the S3 key |

URL resolution order per item: direct URL → presigned URL for its S3 key
(below) → preview URL. Items with none are skipped. Relative URLs are
absolutized against `https://app.hark.com` (`/x` → `https://app.hark.com/x`,
`x` → `https://app.hark.com/x`).

Image presign (download): if any item lacks a direct URL but has an S3 key,
one call `POST /images/presign`, headers `hark_headers`, cookies captured:

```json
{ "keys": ["<unique trimmed s3 keys, first-seen order>"] }
```

Response read: `urls` object mapping key → URL string. Any failure
(non-2xx, network, bad JSON) yields an empty/partial map and resolution
falls back to preview URL / skipping. This endpoint is best-effort and
never fails the turn. (Distinct from upload presign, §7.)

Kind classification: MIME `image/*` → `image`, `video/*` → `video`; else
by extension of name/S3-key/URL: `.png .jpg .jpeg .webp .gif` → `image`,
`.mp4 .webm .mov` → `video`, else `file`. Special case: kind `file` with
an S3 key, no non-image MIME, and no known non-image extension
(`.pdf .txt .md .csv .json .zip .doc .docx .xls .xlsx .mp3 .wav .ogg`)
is promoted to `image` (generated images often arrive extensionless).

Image inlining: `image` items whose URL is not already `data:` are
downloaded and replaced with a `data:{contentType};base64,…` URL
(fallback MIME `image/png`, max **12 MiB**). Download failure keeps the
remote URL. Non-image kinds keep the remote URL. If MIME was unknown, it
is recovered from the data URL's content type.

Media download rules (`fetch_media_response`):

- URL must be safe-public HTTPS: scheme `https`; host not `localhost` /
  `*.localhost`; IP hosts must be public (loopback/private/link-local/
  documentation/CGNAT/benchmarking/multicast/reserved rejected; IPv6 must
  be global unicast `2000::/3` minus special ranges). No username/password.
- Redirects followed manually, max 6 requests total, statuses
  301/302/303/307/308, `Location` resolved relative to current URL,
  HTTPS→non-HTTPS downgrade rejected, every hop re-validated as above.
- `Cookie` header sent only while the URL origin is exactly
  `https://app.hark.com`, and permanently dropped after any cross-origin
  redirect hop.
- Without a user proxy: DNS answers are filtered to public IPs only
  (rebinding protection) and system proxy is disabled. With a user proxy,
  the proxy resolves DNS (URL checks still apply per hop).
- 30 s total deadline; body read capped at the caller's max (12 MiB here);
  `Content-Length` over cap → fail before reading; empty body → fail.

Resulting local `MediaAttachment`: `{kind, url, mimeType?, name?,
localPath: null, textPreview: null, sizeBytes: null, syncBlobSha256: null}`
(camelCase in storage/IPC; absent optionals omitted).

### 5.10 History sync (one-shot snapshot)

`sync_direct_chat` → `fetch_chat_snapshot` (client timeout 35 s):

1. cid = bound thread cid if present; else main conversation (§5.1).
2. One `GET /sync/poll` (§5.5). 401/403 → `NeedsAuth` (account marked
   expired). **404 on the bound thread** → fetch main conversation, set
   notice `原对话已失效，已切换到主对话`, poll main instead (404 there →
   `Unavailable`). Other non-2xx (including 429) / network / bad JSON →
   `Unavailable`. No retry, no backoff.
3. Flatten frames in first-seen server order (§5.5 snapshot variant).
4. Keep filter: user messages with non-empty trimmed content; assistant
   messages that are not streaming, have no pending approval, jobStatus
   not in active ∪ approval-blocked ∪ {`failed`,`error`,`cancelled`}, and
   have non-empty content or artifacts/attachments. Other roles dropped.
5. Media resolved (§5.9) only for kept assistant messages with
   artifacts/attachments whose server id is **not** already known locally,
   most recent first, at most **20** messages. Others get no media.
6. Merge into local history (`merge_server_snapshot`), one-to-one in
   server order, identical texts pair oldest-first:
   - Server user message: match local user message by `serverId` or
     `clientId` equal to the server id, else by trimmed content equality
     against display content or `retryText`. On match: `pending`/
     `unknown`/`sent` → `synced`; fill `serverId` if absent. Server user
     messages are **never appended** locally. A `failed` local message
     consumes a content match but stays `failed`.
   - Server assistant message: match by `serverId`, else adopt an
     unmatched local assistant message with no serverId and identical
     non-empty trimmed content. On match: state `synced`, fill serverId.
     No match: append as new assistant message (unless content empty and
     no media). Re-merging the same snapshot is a no-op.
7. `threadUrl` updated to the cid actually used; notice surfaced once.

Sync does not clear or set a pending approval, and does not fetch quota.

---

## 6. Account status, quota, profile, billing

`fetch_account_status(cookie_header)` (client timeout 15 s) is the single
identity+quota probe, used at login (§3.6) and quota refresh (§3.8).
Empty cookie header → `NeedsAuth` with no request. Client construction
failure (bad proxy) → `Unavailable`.

### 6.1 Session and profile

`GET /auth/get-session`, headers `hark_headers`, cookies captured:

- Network error → `Unavailable`. 401/403 → `NeedsAuth`.
  Other non-2xx → `Unavailable("Hark 暂不可用（HTTP {status}）")`.
- Body trimmed `null` or empty → `NeedsAuth`. Invalid JSON →
  `NeedsAuth`. Top-level `user` missing or not an object → `NeedsAuth`.
- Fields read:
  - `user.email` → trimmed, lowercased, kept only if it contains `@`.
  - `user.name` → trimmed, kept only if non-empty.
  - Subject id: `user.id`, else `session.userId` — trimmed non-empty string.
- No other session field is read (expiry, token, etc. ignored; cookie
  expiry is handled locally per §4).

`GET /profile` — called **only if email is still unknown** after
get-session (regardless of whether name/subject are known). Headers
`hark_headers`, cookies captured. Best-effort: any failure (including
401/403) is silently ignored and does **not** change the outcome. On 2xx
JSON: top-level `email` (same normalization) and `name` (only if name
still unknown) are read. No nested `user` object is consulted here.

### 6.2 Billing: `GET /billing/summary`

Called unconditionally after a valid session (before profile). Headers
`hark_headers`, cookies captured.

- Network error → silently ignored (quota stays unknown, outcome still
  `Ok`). ⚠ Unlike get-session, a transport failure here does not fail
  the probe.
- 401/403 → whole probe returns `NeedsAuth` (even though get-session
  succeeded).
- Other non-2xx, or 2xx with unparseable JSON → quota unknown, still `Ok`.
- 2xx JSON → parsed by `parse_hark_billing_summary` (§6.3); no match →
  quota unknown, still `Ok`.

### 6.3 Quota derivation

Result type `HarkAccountStatus { subject, email, name, quota_text,
quota_percent, quota_detail }`. ⚠ `quota_percent` is the **remaining**
percent (`100 - usedPercent`), while `quota_text` and the detail values
express **used** percent. Only `quota_detail` is persisted (§8); text and
percent are derived views.

**Primary shape — meters.** Meter object located at, in order:
`meters.harkTokens`, else `meters` itself, else top-level `harkTokens`,
else the root object if it has `dailyLimit` or `poolLimit`. Fields (all
numbers, read as f64):

| Field | Meaning |
|---|---|
| `dailyLimit` | daily cap, must be `> 0` to count |
| `dailyUsed` | daily consumption |
| `dailyResetsAt` | ISO-8601 reset time string |
| `poolLimit` | monthly/pool cap, must be `> 0` to count |
| `poolUsed` | pool consumption |
| `poolResetsAt` | ISO-8601 reset time string |

Plan name: `plan.name`, else `planName`, else `plan` (string), trimmed;
a leading `hark ` prefix (case-insensitive, first 5 bytes) is stripped,
so `"Hark Pro"` → `"Pro"`.

Percent: `round(used / limit * 100)` clamped to `0..100`, integer.
(Rust `f64::round`: half away from zero.)

- If daily limit+used present: detail =
  `planLabel = "{plan} · 每日"` (or `"每日上限"` if plan empty),
  `planValue = "已使用 {dailyPct}%"`,
  `planSubtext = resetText(dailyResetsAt)`,
  `planUsedPercent = dailyPct`;
  extra (monthly) fields filled iff pool limit+used present:
  `extraLabel = "每月上限"`, `extraValue = "已使用 {poolPct}%"`,
  `extraSubtext = resetText(poolResetsAt)`, `extraUsedPercent = poolPct`.
  `quota_text = planValue`, `quota_percent = 100 - dailyPct`.
- Else if only pool present: plan fields describe the pool
  (`"{plan} · 每月"` or `"每月上限"`, subtext from `poolResetsAt`),
  extra fields `null`, `quota_percent = 100 - poolPct`.
- If neither pair is complete, fall through to the generic shape.

**Generic fallback shape.** Usage object `u` = first present of `usage`,
`billing`, `credits`, `subscription`, else root. Numeric fields, first
present wins:

- remaining: `remaining`, `remaining_credits`, `remainingCredits`,
  `credits_remaining`, `creditsRemaining`, `balance`, `creditBalance`, `left`
- total: `total`, `limit`, `total_credits`, `totalCredits`, `max`, `allowance`
- used: `used`, `used_credits`, `usedCredits`, `consumed`

Requires remaining or used present. Plan name: `u.plan_name`, `u.planName`,
`u.plan`, `plan_name`, `planName`, `plan`, `tier`, `u.name` (first
non-empty trimmed string), else `"Hark 额度"`. If total `> 0`:
`usedPct = round((used ?? max(total-remaining,0)) / total * 100)` clamped
`0..100`; `planValue = "已使用 {usedPct}%"`, `quota_percent = 100-usedPct`.
Else if remaining present: `planValue = "剩余 {round(remaining)}"`,
`planUsedPercent = null`, `quota_percent = null`.
`planSubtext = resetText(u.resets_at ?? u.resetsAt)`. Extra fields `null`.
⚠ This fallback is speculative/defensive parsing; the meters shape is the
one exercised by tests.

**Reset text** (`format_hark_reset_iso`): parse ISO-8601
`YYYY-MM-DDTHH:MM[:SS][offset]` by fixed character positions (offset
`±HH:MM`/`±HHMM` honoured; no offset = UTC; fractional seconds after
`:SS` are skipped by the offset scan and effectively ignored).
Relative to now:

| Diff | Text |
|---|---|
| `<= 60 s` (including past) | `即将重置` |
| `< 60 min` | `约 {ceil(diff/60)} 分钟后重置` |
| `< 24 h`, whole hours | `约 {h} 小时后重置` |
| `< 24 h`, with minutes | `约 {h}小时{m}分 后重置` (note spacing, as in source) |
| otherwise | `约 {round(hours/24)} 天后重置` where days = `(hours+11)/24` integer division |

Unparseable/absent → `null` subtext.

**Persisted quota detail** (`QuotaDetail`, camelCase in storage/IPC):
`planLabel` (string, default `""`), `planValue` (string, default `""`),
`planSubtext` (string?), `planUsedPercent` (u8?), `extraLabel` (string?),
`extraValue` (string?), `extraSubtext` (string?), `extraUsedPercent` (u8?).
All fields default when absent; optionals serialize as `null` (not omitted).

---

## 7. File/image upload

Uploads happen inside send (§5.4 step 5a), sequentially per attachment,
against the conversation cid, before the send POST. Input attachment
(from the frontend, camelCase): `{name, mimeType, dataBase64, size,
localPath?}` — validated per §5.4 (`localPath` must be absent; it exists
in the type but is rejected). Empty `mimeType` becomes
`application/octet-stream`. All steps share the send operation's 60 s
client. There are no retries; any failure aborts the send as `Failed`
(or `NeedsAuth`), with nothing sent. Partial uploads from earlier files
in the same batch are not rolled back or cleaned up.

### 7.1 Presign: `POST /files/upload/{cid}/presign`

Headers `hark_headers`, cookies captured. Body:

```json
{
  "filename": "<attachment name>",
  "content_type": "<mime type>",
  "size": 12345
}
```

`size` is the decoded byte length (u64). Response: 401/403 →
`NeedsAuth`; other non-2xx → error `Hark 上传签名返回 HTTP {status}`
(body not read). 2xx JSON fields:

| Field | Required | Use |
|---|---|---|
| `upload_url` | yes, non-empty | PUT target; must pass safe-public-HTTPS URL check (§5.9 rules, without the DNS pinning) else error |
| `attachment_id` | yes, non-empty | finalize path + send attachment object |
| `s3_key` | yes, non-empty | finalize body + send attachment object |
| `path` | no, default `""` | finalize body + send attachment object |
| `content_type` | no | PUT `Content-Type`; falls back to request mime if absent/blank |

### 7.2 Direct PUT to `upload_url`

`PUT` with raw file bytes as body and exactly one explicit header,
`Content-Type: <content_type from presign or mime>`, plus client UA.
No cookie/origin/referer/accept. Redirects not followed (client policy);
any non-2xx (including 3xx) → error `Hark S3 上传返回 HTTP {status}`.
Response body ignored, cookies not captured. `https_only` applies.
⚠ Unlike media download, DNS for the upload host is not pinned to public
IPs; only the URL string is validated.

### 7.3 Finalize: `POST /files/{cid}/{attachment_id}/finalize`

Headers `hark_headers`, cookies captured. Body:

```json
{
  "s3_key": "<from presign>",
  "path": "<from presign, may be empty string>"
}
```

401/403 → `NeedsAuth`; other non-2xx → error
`Hark 上传确认返回 HTTP {status}`. 2xx body parsed leniently (invalid
JSON treated as empty object). The attachment object embedded in the send
body's `attachments` array is built with finalize-response fields taking
precedence, presign/request values as fallback:

```json
{
  "attachment_id": "<finalize.attachment_id | presign attachment_id>",
  "name":          "<finalize.name | original filename>",
  "media_type":    "<finalize.media_type | PUT content type>",
  "size":          "<finalize.size (u64) | byte length>",
  "path":          "<finalize.path | presign path>",
  "s3_key":        "<finalize.s3_key | presign s3_key>",
  "kind":          "file"
}
```

`kind` is always the literal `"file"`, including for images. Note the
snake_case keys here vs camelCase in the download-side media model (§5.9).

---

## 8. Local storage schema

### 8.1 Files

| File | Contents | Written by reference? |
|---|---|---|
| `<app-data-dir>/hark-v1.json` | Account database (below) | Yes — atomic rewrite on every change |
| `<app-data-dir>/hark-v1.tmp` | Temp file during write (create, write, fsync, rename over `hark-v1.json`) | Transient |
| `<app-data-dir>/accounts.json` | Legacy multi-provider archive; read-only projection (§8.3) | **Never** rewritten |
| Vault (external plugin, keyed by account id) | Session cookie packet (§8.4) | Yes, via plugin |

The app-data directory path itself is supplied by the Tauri shell and is
not in the six files (§10). A corrupt `hark-v1.json` (unparseable, or
account/deleting ids that are not canonical lowercase hyphenated UUIDs, or
duplicate ids across accounts+deleting) fails to open and is **never**
overwritten.

### 8.2 `hark-v1.json` schema (schemaVersion 2)

```json
{
  "schemaVersion": 2,
  "accounts": [ /* Account objects */ ],
  "deleting": ["<account uuid>", "..."],
  "proxyUrl": "http://127.0.0.1:7890/"
}
```

- `schemaVersion`: absent in old files (read as 0, implicit v1); stamped
  to `2` on every save. v2 added message `clientId`/`state`/`serverId`;
  old records load via field defaults, migration is idempotent.
- `deleting`: account ids whose vault packet still needs removal.
  Removal flow: account is removed from `accounts` and its id appended to
  `deleting` in one durable write, then vault `remove` is attempted, then
  the id is dropped from `deleting`. On every app-state load, pending
  `deleting` ids are retried (vault remove, then forget).
- `proxyUrl`: optional; omitted when unset (§1.4).

Account object (camelCase):

```json
{
  "id": "<uuid v4>",
  "alias": "Display name",
  "email": "user@example.com",
  "subject": "id:<user.id>  |  mail:<email>",
  "expired": false,
  "quota": { /* QuotaDetail §6.3, or null */ },
  "messages": [ /* Message objects */ ],
  "threadUrl": "https://app.hark.com/chat/<cid> | null",
  "approval": { /* DirectApprovalRequest §5.3, or null */ }
}
```

Message object (camelCase; optional fields omitted when absent/empty):

```json
{
  "role": "user | assistant",
  "content": "display text (user: typed text + \\n[附件：name] lines)",
  "createdAtMs": 1700000000000,
  "media": [ /* MediaAttachment §5.9; omitted if empty */ ],
  "clientId": "<uuid; user messages only; = idempotencyKey>",
  "state": "pending | sent | synced | failed | unknown",
  "serverId": "<server message id once known>",
  "retryText": "<clean typed text; storage-only, never sent to UI>"
}
```

Pending-send record shape (persisted before the network send, §5.7):

```json
{
  "role": "user",
  "content": "hello\n[附件：photo.png]",
  "createdAtMs": 1700000000000,
  "clientId": "3f6b…-uuid",
  "state": "pending",
  "retryText": "hello"
}
```

No attachment bytes/metadata are persisted with the message — retry is
text-only (§5.7). `createdAtMs` is local wall-clock at creation (for
server-synced messages, at local append time, not server time; no server
timestamp field is parsed anywhere).

Approval object (`DirectApprovalRequest`, camelCase): `provider`,
`approvalId`, `conversationId?`, `dispatchId?`, `displayHint?`,
`messageRevision?`, `allowAlwaysScope?`, `inputMode?`,
`inputPlaceholder?`, `summary`, `options: [{label, decision, destructive}]`.
Optionals omitted when `null`; `options` defaults to `[]`,
`destructive` defaults to `false`. The full object including `decision`
values is persisted; the UI projection exposes only
`{summary, options: [{label, destructive}]}`.

Media object (`MediaAttachment`, camelCase): `kind`, `url`, and optional
`mimeType`, `name`, `localPath`, `textPreview`, `sizeBytes`,
`syncBlobSha256` (omitted when null; the reference only ever sets
`kind`/`url`/`mimeType`/`name` for Hark media).

Quota object: §6.3. Note quota optionals serialize as explicit `null`,
unlike message/approval/media optionals which are omitted.

UI/IPC projections (for parity, not storage): account view =
`{id, alias, email, expired, quota, legacy:false, messages, approval}`
plus transient `notice` only in the response that produced it (never
persisted). `subject`, `threadUrl`, approval ids/decisions never cross to
the UI. Message view = `{role, content, createdAtMs, media?, clientId?,
state?, serverId?}` — `retryText` never crosses; assistant messages
without a stored state project as `state:"synced"`.

### 8.3 Legacy archive projection

`accounts.json` (if present) is read for accounts with
`providerId == "hark"` and a parseable `uuid`, joined with
`cueDirectChats` entries matching `providerId == "hark"` and
`accountUuid`; messages keep non-empty `content`, role `user`→`user`,
`assistant`/`member`→`assistant`, `createdAtMs` default 0. Projected as
read-only accounts `{id:"archive:{uuid}", alias, legacy:true,
expired:false, messages}` appended after real accounts. They cannot be
retired/edited through the store. Duplicate uuids: first wins.

### 8.4 Vault packet (session cookies)

- Key: account id (UUID string). Operations via external plugin:
  `vault(app, id, "load" | "store" | "remove", Option<packet>)`.
- Value: JSON string `{"subject":"id:…|mail:…","data":"<cookie array JSON string>"}`
  (§4.1 for the inner array). The subject binding prevents a packet from
  being used for a different account record (§3.8).
- The plugin's storage mechanism (Keychain etc.) is not in the six files
  (§10). Comments in the reference call it the keychain
  (`钥匙串清理将在下次打开时重试`).

### 8.5 Concurrency / job rules (call-site level)

`jobs.rs` was out of scope; from `commands.rs` call sites:

- Login takes an exclusive `@auth` lease plus an exclusive lease on the
  target account id (or `@new`). Quota sync, rename, remove, clear-chat,
  and discard take an exclusive per-account lease. Lease conflict surfaces
  as an error to the caller (exact message in `jobs.rs`, §10).
- Send, approval-decide, sync, retry, and abandon run under
  `begin(accountId, requestUuid)` which yields a cancellation receiver;
  `cancel_direct_message(accountId, requestUuid)` triggers it. Request
  UUIDs are validated as UUIDs before any work.
- Rename: alias trimmed, 1–48 chars (Unicode scalar count).
- Clear chat: `messages=[]`, `approval=null`, `threadUrl=null` (local
  only; no server call; quota/identity kept).

---

## 9. Constants quick reference

| Constant | Value |
|---|---|
| API base | `https://app.hark.com/api` |
| UA | `Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/136.0.0.0 Safari/537.36` |
| Connect timeout | 10 s |
| Client timeouts | status 15 s · oauth 20 s · send 60 s · approval 35 s · snapshot 35 s · media 30 s total |
| PKCE verifier | 32 random bytes → 43-char base64url-nopad |
| Nonce | `pkce.` + 43-char base64url-nopad SHA-256(verifier) = 48 chars |
| Browser auth max elapsed | 600 s |
| Default region | `us` |
| Default timezone | `Asia/Shanghai` |
| Poll query | `v=2&mode=in_tab&dial=initial&first=1` + `conversationId`, `manager` |
| Poll cadence | 450 ms, then 300 ms after first progress text |
| Poll deadlines | idle 90 s initial, +75 s on new text, +60 s while active, hard 240 s |
| Poll backoff | 1/2/4/8 s cap + 0–250 ms jitter; 429: `Retry-After` clamped 0.5–30 s |
| Poll client-error abort | 3 consecutive |
| Approval resume old-status grace | 15 s |
| Send limits | text ≤ 256 KiB, ≤ 3 files, ≤ 20 MiB total, filename ≤ 512 bytes |
| Media caps | 12 items/message, 12 MiB image inline, 20 messages' media per sync |
| Alias length | 1–48 chars |
| Storage file / schema | `hark-v1.json`, `schemaVersion: 2` |

---

## 10. Ambiguities / not in the reference

Flagged rather than guessed. A UIKit port must decide these from other
sources (plugin code, live traffic, product calls):

1. **External auth plugin** (`tauri_plugin_account_session`):
   `authenticate_web_session(app, url, "hark-desktop", true)` semantics
   (system auth session vs webview, the boolean's meaning, cookie
   isolation), `web_login_cookies(app)` email-login webview (start URL,
   completion detection, which cookies are extracted and in what shape),
   `vault(...)` storage backend/protection class, `open_external_url`.
   Only their call signatures and return shapes are visible here.
2. **No conversations list.** The reference never enumerates
   conversations; one account = one bound/main conversation. Whether a
   list endpoint exists server-side is unknown from these files.
3. **Session cookie name** is never hardcoded; tests use
   `__Secure-better-auth.session_token`. Any `*.hark.com` cookie passes
   local checks (§4.3). Which cookies the server actually requires, and
   their real lifetimes/rotation cadence, are server facts.
4. **`manager`, `v=2`, `mode=in_tab`, `dial=initial`, `first=1`** poll
   parameters: semantics unknown; copied verbatim on every poll. Whether
   `manager` must be stable per operation or can be per-request is
   untested by the reference — it reuses one UUID per operation.
5. **Send response body** is ignored; whether it contains the user/assistant
   message ids (making §5.6 inference unnecessary) is unknown.
   `responseMessageId` is generated client-side; whether the server echoes
   it as the assistant message id is never checked.
6. **Message content** is string-only in the parser. If the server sends
   content parts/arrays for some message kinds, the reference renders them
   empty. Server timestamps, model names, token counts, tool-call details
   beyond `userInputRequest` are not parsed.
7. **Approval payloads**: `messageRevision`, `allowAlwaysScope`,
   `inputMode`, `inputPlaceholder` exist in the stored model but are never
   populated by the extractor — presumably vestiges of another provider or
   a planned feature. Free-text approval input is unsupported. The
   `cardFill` flow offers only the first candidate. Whether `value` in
   tool-response should sometimes be a JSON object rather than a string is
   unknown; the reference always sends a string.
8. **`dispatchId` may be empty string** in tool-response when extraction
   found none; whether the server accepts that is untested in code (the
   approval would presumably fail as stale).
9. **Region**: default `"us"` is assumed when `x-hark-region` is absent;
   the set of valid regions and whether redeem must match the start region
   are server facts. Callback region overrides start region without
   validation.
10. **Billing generic fallback** (§6.3) is defensive guessing; only the
    meters shape is test-covered. Also note the plan-name prefix strip
    slices the first 5 **bytes** (`raw_plan[..5]`), which would panic on
    a plan name whose 5th byte is not a char boundary — a port should
    strip the prefix safely instead of reproducing that.
11. **Profile shape**: only top-level `email`/`name` are read; a nested
    shape would be missed. Profile is only consulted when email is
    missing, never for subject/name alone.
12. **429 handling is inconsistent** by design of the reference: surfaced
    at OAuth start, backed off in the poll loop, but a plain `Failed`
    (send) / `Unavailable` (snapshot, main-conv, upload, tool-response
    4xx→`StaleApproval`) elsewhere, with `Retry-After` ignored.
13. **Approval/error candidate scan order** is HashMap-dependent (§5.6);
    with multiple simultaneous candidates the reference's choice is
    nondeterministic. A port should pick a deterministic rule.
14. **Frame/object key order**: approval extraction walks serde_json maps
    in sorted-key order (no `preserve_order`), so "first approval found"
    may differ from wire order. Snapshot `messages` as an object map
    likewise loses server ordering in the reference.
15. **Timezone source**: the frontend supplies an optional timezone string
    for send; sync/approval paths always default to `Asia/Shanghai` when
    fetching the main conversation. What the server does with `timezone`
    is unknown.
16. **App-data directory location**, job-lease conflict error text, and
    progress-event UI handling live outside the six files.
17. **Email-login CAPTCHA claim** is a code comment; the email API
    endpoints themselves are never called by the reference.
18. **Upload `kind:"file"`** for all attachments and snake_case keys are
    as-sent; whether the server distinguishes image attachments by
    `media_type` alone is a server fact.
