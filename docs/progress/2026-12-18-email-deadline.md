# 2026-12-18 邮箱登录总期限与挂起后重试

继续 Yahel 最新“功能优先、小步验证、不合 main”方向。上一轮 b42ba21 的 CI50223729652 三项成功，104 UIKit 单测、8 JS 回归、7 UI 用例及 50 必需页/58 PNG、设备 IPA 原文件已经独立核验，另有交付记录。本轮开始前只读确认远端预览为直接父 b42ba21，main 仍为 4bb870d，不重触发成功 CI。Reynard 的 accessory 误报已取消，本轮也不改键盘/accessory。

## 根因和修复

WebLoginViewController.poll 在检查 600 秒总期限前，先因 checking 或 WebView.isLoading 返回。会话探针、Cookie 读取或页面加载若不回调，后续 timer tick 全部绕过期限，外层全局登录 lease 无法自动释放。此前仅有源码证据及未应用草稿；本轮在当前代码上应用期限修复，保留上一轮 JS 防重复提交。

总期限现在先于这些状态守卫，采用 systemUptime 单调时钟，600 秒边界即结束。finish 只执行一次，停止 timer/空白检查与主/弹出 WebView 加载，移除消息处理器，再按正常 completion 释放登录占用；不写入账号、历史或凭据。没有缩短真实设备的 600 秒，也没有自动重发登录。手动取消仍保留。

## 验证范围和条件

- 新增三项真实控制器单测，注入单调时钟和挂起回调的 WKWebView 子类：599.999 秒不提前结束，600 秒时挂起探针和持续加载均超时一次；临时真实 AccountStore 文件/账号/历史保持，实际 ChatService 登录 lease 释放后可重新取得；脚本错误可再探测，取消/迟到错误/后续 tick 不结束替代登录。
- 新增 XCUITest 在真实 WKWebView 中令会话 fetch 永不 resolve，先断言夹具 DOM 的 Session probe held 确实出现，再等原生 timer 关闭页面并显示可读超时；实际点“重试”重新打开邮箱，点“取消”回到可用登录入口。仅 Debug Simulator 的该 launch flag 将期限加速到 12 秒，不访问真实 Hark，不接收凭据，设备构建排除该逻辑；默认 600 秒由单测边界另验。
- 原 8 项生产表单 JS 回归及全部已有 UIKit/UI 用例继续保留；截图门槛由 50 增至 54 页，新增会话挂起、超时、重新打开和取消四页。
- 本地 Linux 不能编译 UIKit/WebKit，CI 尚未取得前不声称上述 iOS 测试通过。推送仅当前预览分支，核对直接父后 deploy key 非强制快进；本轮单测、UI 点击/截图原产物、设备 IPA 全部通过并核验后才结束本轮。图片工具占位时只做文件/AX 验证，如实保留目视和 iOS 15.1.1 真机未验收。

原有未提交 docs/GOAL-PROGRESS.md 和两份 quick 文件逐字节保留，本轮另记此文件。仓库/App 名、README 声明、图标和 main 不变。

## 本轮运行记录

功能提交 `3b067af57b3d901c52d7d47742d5ee201c8a35a6` 在核对远端预览为直接父 b42ba21 后普通快进推送，main 未动。[CI50239141595](https://github.com/doimty/hark-stack/actions/runs/50239141595) attempt 1 的单测 job `154947255006` 已实际取得 runner 并 success。原始单测 artifact `17202120128` 已下载并核对 GitHub 字节/摘要及全部 ZIP CRC：256,119 字节、SHA256 `c388ad1aefbe418d72cb1f437a8c858068b7f8b34db8ef41be6d1f4f1eff7ddd`。日志全部 107 项 UIKit 测试 passed，声明集合完全执行，新增三项 WebLoginDeadlineTests 均实际 passed；8 项 Node 生产 JS 回归全 passed。仍有原有一条测试窗口 appearance warning，未隐藏。原始证据在 `~/.cache/hark-ci-evidence/50239141595/unit-verified.json`。

06:42:17 UTC 观察到整轮 completed/success、attempt 1：UI job `154950253852`、设备 job `154956109268` 同样实际取得 runner 且全部步骤成功。没有排队取消、重跑或重复构建。UI artifact `17200974149` 为 67,234,016 字节、SHA256 `6cfa229223194a0250b47851c44d54f2ad789ae9789a81eb6360d7cb13c35d7e`；设备 artifact `17202406666` 为 787,161 字节、SHA256 `2c7e672a31dad7c0cebeccbde9492913ac2a58324230e484c9d1c262f046b335`。三份原 ZIP 均已下载，GitHub 字节/摘要及全部 ZIP CRC 一致。

UI 原始日志的 8 项用例全部 passed，声明集合完全执行，包含 `testStalledEmailSessionTimesOutAndAllowsExplicitRetry`；54 个必需页面各有独立截图、配套 hierarchy 及同测试/设备/时序绑定。共 63 张 PNG 全部通过签名、逐块 CRC、RGB/1320×2868 完整解码。新四页树分别包含挂起探针标记、可读超时与“重试”、重新打开的邮箱表单、取消后的登录入口；超时/取消页不残留 WebView，重试/取消页无失败 alert。原表单防重观测仍为首轮 1 次请求、显式重试后总计 2 次；两份松手刷新观测的 whileHeld 均为 0。UI 日志无所扫描的约束/appearance 诊断，不扩大为全部路径均无问题。

设备包 Mach-O 实际为 arm64/iOS，Info.plist 及最低二进制版本均为 15.0；8 个 Simulator 标记（含新期限 flag/DOM 标记）均未进入设备二进制，原生产防重入口存在。52 份源码/runner 文件已逐字节绑定本提交。独立整轮报告 `~/.cache/hark-ci-evidence/50239141595/cycle-acceptance.json` 结合 run 终态及三项文件证据，不以 UI verifier 单独代表整轮。

新未签名 IPA 另存 `your_files/Hark-Stack-preview-3b067af-email-deadline-iOS15-unsigned.ipa`，**793,976 字节**，SHA256 **`d95880637b7b0bfb9d933f7c3d54b0ac72ed4bc8bb30a6731e5a0fabc86f98ff`**。四张新页面原 PNG、配套树和交付清单在 `your_files/Hark-Stack-3b067af-email-deadline-evidence/`，旧交付包均保持原样。原始结果另有 `unit-verified.json`、`ui-verified.json`、`screenshot-index.json`、`ipa-verified.json`、`device-fixture-isolation.json`、`source-binding-current.json` 和 `your-files-delivery.json`。

四页均尝试图片工具，但当前仍只返回空白占位，**未完成实际目视验收**。本轮证明 Simulator 上的受控挂起/重试路径及本机构建文件；真实 Hark/CAPTCHA/网络、设备存储、iOS 15.1.1 真机仍未验证，不归因于原 StoreError 1。原 GOAL-PROGRESS 与 quick 文件摘要不变，不合 main。本轮功能/CI/文件交付完成，整体 goal 保持 active；结果只本地补记，不为成功 CI 追加 docs-only 构建，后续继续按功能优先逐项推进。
