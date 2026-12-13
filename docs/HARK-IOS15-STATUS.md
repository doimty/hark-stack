# Hark-only · iOS 15 状态

目标设备：iPhone 13 Pro Max / iOS 15.1.1（19B81）。最低部署版本保持 15.0。
仓库：`doimty/hark-stack`（从叠号 `refactor/hark-ios15` 拆出独立仓库）。

## 已完成

- 前端生产构建通过：`tsc`、Vite、`scripts/check-webcompat.mjs`（Safari 15 / iOS 15）。
- Rust、Swift 已在 CI（macOS runner）编译通过并产出未签名 IPA；前端与 Rust 单元测试在 CI 运行。
- 多平台代码从编译入口移除：协议模块由 6 个减为 Hark 一个；Tauri 命令收敛为 Hark 专用命令集。
- 权限、capability、CSP、构建依赖同步收紧；删除桌面、Android、sync-server、浏览器扩展、网站等目标。
- Telegram 风格界面：账号聊天列表 → 聊天 → 信息三页 push/pop、边缘返回、行左滑操作、下拉刷新额度、气泡尾巴与分组、打字指示、审批 inline 按钮、额度只在信息页以进度条呈现。
- 发送可靠性：用户消息发送前落盘（pending），clientId 同时作 idempotencyKey；失败/未知状态可重试或删除本地；停止/超时后可同步补回服务端回复，不静默重复发送。
- 审批逃生口：「稍后处理」本地放弃待审批，输入框永不锁死；审批已过期时自动清除。
- 会话续期：每个 Hark 响应的 Set-Cookie 合并回钥匙串，滚动会话不再约 7 天强制重新登录（假设服务端按 better-auth 方式滚动续期）。
- 邮箱登录：应用内 WKWebView 打开 hark.com/login（非持久化数据存储），轮询隔离 Cookie 仓，检测到 session_token 后用 get-session 验证，再把 Cookie 按 OAuth 同一格式存钥匙串；可取消，10 分钟超时报错，页面打不开时显示真实错误。注：网页窗口走系统网络配置，不走应用内代理。
- 代理与报错：可选代理 URL（http/https/socks5）持久化并即时生效于全部 Hark 接口与媒体抓取；登录/额度/载入失败透传真实原因（超时/连接失败/HTTP 状态+服务端消息），空列表不再把登录失败误报成「载入失败」。
- 轮询健壮性：401/403 立即判定需重新登录，429 按 Retry-After 等待，5xx/网络指数退避；绑定对话仅 404 时切主对话并提示，不再静默切换。
- 旧 `accounts.json` 只读归档：仅白名单读取 Hark 元数据与当前单聊文本，写回独立 `hark-v1.json`，不修改原文件。
- 导出走剪贴板；`Info.ios.plist` 不再开启文件共享，沙盒数据不在「文件」App 中暴露。

## 未验证

- **未真机验证**：iOS 15.1.1 上的登录、Keychain（无签名构建的 entitlement）、键盘、安全区、深色模式、手势（边缘返回/左滑/下拉刷新）与整体观感均未实测。
- **Hark 网页回退已移除**：复杂 Hark 交互（如非协议覆盖的卡片）只能提示重试，不再打开网页。
- 服务端历史匹配为启发式（serverId 优先、content 兜底）；附件消息的服务端 content 格式未知，匹配不上时靠同 idempotencyKey 重发兜底（假设服务端按 idempotencyKey 去重）。

## 已知风险

- 旧版登录凭据不会迁移，旧账号需要在专版中重新授权一次（避免把多平台会话误当 Hark 会话）。
- 协议假设 Hark 的 `/api/auth/get-session`、`/billing/summary`、`/messages/*` 接口在当前版本可用；接口变更会导致登录或额度失败。
- 停止发送只取消本地等待，消息可能已送达 Hark；界面以「未知」状态呈现并可同步确认，避免重复发送。
- 发布身份已独立：显示名 Hark Stack、bundle id `com.doimty.harkstack`、版本 0.1.0、产物 `hark-ios15-unsigned.ipa`，与上游叠号可共存、不会被其更新器误认。代价：旧版沙盒与钥匙串不可达，账号需重新登录；`accounts.json` 手动导入入口待补（只读归档代码保留，同容器有文件时仍生效）。

## UIKit 重写（feat/uikit-rewrite，2026-12-14）

作者决定放弃 Tauri/WebView 套壳，纯 Swift + UIKit 重写（要最流畅）：
UITableView cell 复用、TG 风格聊天列表（54pt 渐变头像、置顶/静音/未读徽标、
左滑置顶/静音/改名/导出/移除）与气泡（17pt 圆角、分组内角 6、组尾尾巴、
时间+双勾在气泡内、日期 pill、审批 inline 按钮+稍后处理）。
协议层自 Rust 实现移植：app.hark.com 接口、social-start/expo 代理/redeem
保留为兜底；主登录通道改为统一 WKWebView（hark.com/login，邮箱/Google/Apple
同页，补全 Safari UA、iOS 15 polyfill 文档起始注入主框架、JS 报错回传、
window.open 弹窗处理、get-session 成功判定、WKHTTPCookieStore 抓 Cookie、
钥匙串+双写系统 Cookie 仓）。URLSession 走系统代理/VPN，可选应用内代理覆盖。
发送 pending 落盘+稳定 idempotencyKey+同步补回+unknown 状态、审批放弃、
Cookie Set-Cookie 合并续期、轮询状态分类退避均与旧版一致。
图片媒体保留远程 URL 由 UI 带会话 Cookie 加载（旧版内联 data URL，未移植）。
真机行为未验证（登录、钥匙串 entitlement、Google 网页登录是否被拦、键盘/观感）。
