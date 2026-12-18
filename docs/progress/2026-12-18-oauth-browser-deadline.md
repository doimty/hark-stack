# 2026-12-18 系统浏览器授权主动超时

上一轮 `5af0d06` / CI [50282291147](https://github.com/doimty/hark-stack/actions/runs/50282291147) 在换机后复核为三项 completed/success，120 XCTest、8 生产表单 JS、10 UI、61 必需页面及设备 IPA 已独立核验并交付，未重触发。当前本地和远端预览均为该提交，main 仍 `4bb870d`。继续功能优先，只在 `feat/ui-scale-preview` 小步推进，不合 main；Reynard accessory 误报没有残留 Hark 改动。

本轮源码确认的缺口：Google/Apple 系统浏览器原有 600 秒检查位于 checked continuation 返回之后；浏览器不回调时不会触发检查，登录全局槽及重登账号槽会一直保留。这不是 Yahel 当时真机 StoreError 1 的已证明根因，也不声称真实 Hark 浏览器已复现挂起。

新增 `OAuthBrowserAttempt`，由每次尝试持有真实浏览器及单调时钟期限，600 秒到达主动取消并返回“授权已超时，请重试”。回调到达时同样检查期限，不能因计时器迟到而接受超时 URL。状态变更统一主线程；先标完成、取消计时器、取走回调和浏览器，再取消浏览器并交付一次结果，覆盖 cancel 同步回调及 start 返回 false 的竞争。系统会话与 presentation anchor 随各自尝试持有；清除全局引用须匹配尝试身份，迟到旧回调不影响新尝试。正常浏览器成功后仍持有原登录 lease，直到 nonce 验证、兑换、身份确认及凭据/账号保存结束；不改身份验证或 Cookie 策略。

新增 8 项 XCTest，通过真实协调器、ChatService lease、隔离 AccountStore 文件测试：无回调在 599.999/600 秒边界、主动取消的重入、旧回调/旧计时工作不释放新重试、期限前成功/期限后 URL、start 拒绝、start 内同步成功后返回 false、取消及缺失 URL、后台队列回调、真实 Dispatch 定时无回调也能结束。账号及原文件保持不变；成功回调后的 lease 仍保留到调用方完成验证/保存。使用合成浏览器和时钟，不是实际等 600 秒或真机授权。

新增 1 项 XCUITest：真正打开 ASWebAuthenticationSession 的回环 HTTPS Google 页面，不点击链接直到原生主动超时；确认浏览器退出及明确错误，点击“重试”打开第二次浏览器、实际点击链接完成授权，然后发送并取得 `UI reply: After OAuth timeout`。仅 DEBUG Simulator 且专用 fixture 参数将期限改成 45 秒；设备仍为 600 秒，无生产端点/凭据。原 61 页全部保留，新增等待、到期、重试、完成 4 页必需截图门槛，合计 **128 XCTest、8 JS、11 UI、65 必需页面**。

本机 Linux 提交前已完成 Swift 5 模式 DEBUG iOS 17 Simulator 及 iOS 15 设备语法解析、8/8 原生产表单 JS、diff whitespace 检查。新协调器原样及真实 ChatService/AccountStore 在隔离 SwiftPM 受控运行，8/8 新测试实际编译执行通过，包含真实 Dispatch 定时；Linux XCTest 发现仅把同步 MainActor 测试声明改 async，未改变测试体，两个协议文件仅加 FoundationNetworking import。平台 vault、系统 Cookie 和默认网络便捷入口设 trap 且未调用。原有 try? warning 保留，不称零告警。来源绑定与日志在 `~/.cache/hark-oauth-browser-deadline-tests/`；这些 Linux 结果不代表 UIKit 编译、系统浏览器运行或真机验收。

推送前须核对远端预览是直接父提交，deploy key SSH 普通快进推预览，等待新 CI 三项全绿并独立验真原始日志、65 页截图/完整 PNG、设备 IPA 后再交付。未完成 CI 不写成通过；排队取消先读 runner/steps/注释，仅容量取消按授权最小记录重试，实际失败保留证据修复。成功结果先本地追加，随下一个功能提交发布，避免纯成功记录重复构建。

原 `docs/GOAL-PROGRESS.md` 恢复草稿逐字节保留（SHA256 `77ad50b9b5d1c1dccdf6c69fa674d8e8e684a474dd07f2a42efcb9d1b28b136c`），进度按既有方式列于本伴随文件；两个 quick 文件保持未跟踪及原摘要，不提交或删除。名称、README 声明、图标及 main 不变。目视工具此前返回空白，实际目视验收、真实 Hark/代理网络/Keychain 及 iOS15.1.1 真机仍未完成；本轮需新 Simulator 证据。goal 保持 active。
