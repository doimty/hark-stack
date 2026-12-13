# Hark-only · iOS 15 重构状态

目标设备：iPhone 13 Pro Max / iOS 15.1.1（19B81）。最低部署版本保持 15.0。
分支：`refactor/hark-ios15`（从 `feat/ios15-compat` @736e187 切出）。

## 已完成（本地已验证）

- 前端生产构建通过：`tsc`、Vite、`scripts/check-webcompat.mjs`（Safari 15 / iOS 15）。
- 多平台代码从编译入口移除：协议模块由 6 个减为 Hark 一个；`lib.rs` 由 3238 行降为 43 行。
- Tauri 命令由 150 个收敛为 10 个（账号、登录、改名、移除、额度、发送、审批、停止、清空、打开链接）。
- 权限、capability、CSP、构建依赖同步收紧；删除桌面、Android、sync-server、浏览器扩展、网站等目标。
- 新增 Hark 专用界面（`src/ui.ts`、`src/ui.css`、`src/controller.ts`、`src/model.ts`），含登录、账号卡、双额度、单聊、附件、审批、导出。
- 新增 Rust 侧模块：`auth.rs`（系统授权 + Keychain + 身份绑定）、`commands.rs`（会话/发送/停止）、`jobs.rs`（分账号互斥与请求级取消）。
- 旧 `accounts.json` 只读归档：仅白名单读取 Hark 元数据与当前单聊文本，写回独立 `hark-v1.json`，不修改原文件。

## 未完成 / 未验证（提交时为 WIP）

- **Rust 从未编译**：本机 iSH 无 cargo/rustc，CI 的 macOS runner 是首次编译，预计需要修编译错误。
- **Swift 插件未编译**：本机无 Xcode，`AccountSessionPlugin.swift`、`Package.swift` 改动未验证。
- **单元测试未执行**：`storage.rs`、`jobs.rs`、`auth.rs` 内的测试已写但未跑。
- **未真机验证**：iOS 15.1.1 上的登录、Keychain、键盘、安全区、深色模式均未实测。
- **`Cargo.lock` 未重算**：依赖裁剪后锁文件仍含旧依赖，首次构建由 cargo 自动更新。
- **Hark 网页回退已移除**：复杂 Hark 交互（如非协议覆盖的卡片）只能提示重试，不再打开网页。

## 已知风险

- 旧版登录凭据不会迁移，旧账号需要在专版中重新授权一次（避免把多平台会话误当 Hark 会话）。
- 协议假设 Hark 的 `/api/auth/get-session`、`/billing/summary`、`/messages/*` 接口在当前版本可用；接口变更会导致登录或额度失败。
- 停止发送只取消本地等待，消息可能已送达 Hark，界面会明确提示避免重复发送。
