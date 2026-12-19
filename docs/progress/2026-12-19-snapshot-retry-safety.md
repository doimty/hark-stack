# 2026-12-19 快照响应有效性与重试安全

本轮接在 `890681d` 的发送中断恢复完整 CI 之后，修复 pending/unknown 显式重试在 HTTP 200 响应无效时把“没有解析到消息”误当成“消息不存在”的风险。普通同步仍接受 heartbeat、空 patches 和其它无更新响应，并保持本地消息不变；只有结构完整的历史快照才提供缺席证据。完整历史中的用户消息必须有可识别 id、role 和非空文本，消息内容字段必须是字符串，附件字段必须是对象数组；坏帧、坏记录、空用户记录和混合坏帧都会使响应失去完整历史资格。

`ServerSnapshot.hasCompleteMessageHistory` 将完整历史证据沿 `fetchSnapshotFrames`、`fetchChatSnapshot` 传给 `ChatService.retry`。重试先在内存副本上合并：已发现原用户消息时只确认送达并标记 synced；没有确认时必须有完整历史才能使用原 idempotency key 继续发送，否则返回“尚未取得可核对的完整对话记录……本次没有重新发送”，保留原文件、消息、附件和 composer 草稿。普通 `sync` 不使用该缺席证据门槛。

新增 `SnapshotRetrySafetyTests` 通过受控 `URLProtocol` 驱动当前生产 parser/service，覆盖 14 种无更新或损坏响应、4 种合法空历史、正向 user patch 确认以及普通 sync 无操作；与现有 `PendingRecoveryTests` 8 项、`ChatFlowReliabilityTests` 19 项合计本地 Swift 6.0.3 Linux 目标回归 `31/31` 通过。Linux harness 仅将 FoundationNetworking、ChatDraft/ChatReadState helper 和平台存储入口隔离，不执行 UIKit、Keychain、系统 Cookie、真实 Hark 网络或设备运行；这些边界不替代 iOS CI 和真机验收。

Simulator UI fixture 增加两种重开 pending 预检：HTTP 200 heartbeat/空 patches，以及 HTTP 200 损坏 history。两种情形都要求点击重试后发送请求为 0、原 key/草稿保留、恢复按钮仍在，并分别截取 `pending-preflight-no-updates` 与 `pending-preflight-malformed-history`。Actions 门槛由 75 页增至 77 页，runner、超时、job 顺序和设备 IPA 检查不变。

上一轮 `50318226293` (`890681d`) 已完成三 job success 并交付 IPA：`your_files/Hark-Stack-preview-890681d-pending-recovery-iOS15-unsigned.ipa`，801,945 字节，SHA256 `02f9e56da884ef7c7b0a6a3567d456dd78e96d92b93e32e2c101419812a407e9`。该包的 142 XCTest、8 JS、13 UI、75 页/89 PNG 和 arm64 iOS 15.0 IPA 均已逐项验真；本轮新代码尚未在 Actions 编译。上一轮 Simulator/IPA 证据仍不是目视验收、iOS 15.1.1 真机、真实 Hark 网络或 Keychain 验收，图片工具继续返回空白占位。

本轮不合 `main`，不 force-push，不修改仓库/App 名、README 官方声明或图标；`docs/GOAL-PROGRESS.md` 与未跟踪的 `quick-optimize-ui.md`、`quick-review.md` 保持原样。下一步是核对远端 preview 直接父提交后用 deploy key SSH 快进推送，等待新 CI 的单测、77 页 Simulator 截图和设备 IPA 全部成功；任何 runner 容量取消只按既有流程记录并重触发，不把静态或 Simulator 结果说成真机验收。
