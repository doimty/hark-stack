# 2026-12-18 系统浏览器授权主动超时

上一轮 `5af0d06` / CI [50282291147](https://github.com/doimty/hark-stack/actions/runs/50282291147) 在换机后复核为三项 completed/success，120 XCTest、8 生产表单 JS、10 UI、61 必需页面及设备 IPA 已独立核验并交付，未重触发。当前本地和远端预览均为该提交，main 仍 `4bb870d`。继续功能优先，只在 `feat/ui-scale-preview` 小步推进，不合 main；Reynard accessory 误报没有残留 Hark 改动。

本轮源码确认的缺口：Google/Apple 系统浏览器原有 600 秒检查位于 checked continuation 返回之后；浏览器不回调时不会触发检查，登录全局槽及重登账号槽会一直保留。这不是 Yahel 当时真机 StoreError 1 的已证明根因，也不声称真实 Hark 浏览器已复现挂起。

新增 `OAuthBrowserAttempt`，由每次尝试持有真实浏览器及单调时钟期限，600 秒到达主动取消并返回“授权已超时，请重试”。回调到达时同样检查期限，不能因计时器迟到而接受超时 URL。状态变更统一主线程；先标完成、取消计时器、取走回调和浏览器，再取消浏览器并交付一次结果，覆盖 cancel 同步回调及 start 返回 false 的竞争。系统会话与 presentation anchor 随各自尝试持有；清除全局引用须匹配尝试身份，迟到旧回调不影响新尝试。正常浏览器成功后仍持有原登录 lease，直到 nonce 验证、兑换、身份确认及凭据/账号保存结束；不改身份验证或 Cookie 策略。

新增 8 项 XCTest，通过真实协调器、ChatService lease、隔离 AccountStore 文件测试：无回调在 599.999/600 秒边界、主动取消的重入、旧回调/旧计时工作不释放新重试、期限前成功/期限后 URL、start 拒绝、start 内同步成功后返回 false、取消及缺失 URL、后台队列回调、真实 Dispatch 定时无回调也能结束。账号及原文件保持不变；成功回调后的 lease 仍保留到调用方完成验证/保存。使用合成浏览器和时钟，不是实际等 600 秒或真机授权。

新增 1 项 XCUITest：真正打开 ASWebAuthenticationSession 的回环 HTTPS Google 页面，不点击链接直到原生主动超时；确认浏览器退出及明确错误，点击“重试”打开第二次浏览器、实际点击链接完成授权，然后发送并取得 `UI reply: After OAuth timeout`。仅 DEBUG Simulator 且专用 fixture 参数将期限改成 45 秒；设备仍为 600 秒，无生产端点/凭据。原 61 页全部保留，新增等待、到期、重试、完成 4 页必需截图门槛，合计 **128 XCTest、8 JS、11 UI、65 必需页面**。

本机 Linux 提交前已完成 Swift 5 模式 DEBUG iOS 17 Simulator 及 iOS 15 设备语法解析、8/8 原生产表单 JS、diff whitespace 检查。新协调器原样及真实 ChatService/AccountStore 在隔离 SwiftPM 受控运行，8/8 新测试实际编译执行通过，包含真实 Dispatch 定时；Linux XCTest 发现仅把同步 MainActor 测试声明改 async，未改变测试体，两个协议文件仅加 FoundationNetworking import。平台 vault、系统 Cookie 和默认网络便捷入口设 trap 且未调用。原有 try? warning 保留，不称零告警。来源绑定与日志在 `~/.cache/hark-oauth-browser-deadline-tests/`；这些 Linux 结果不代表 UIKit 编译、系统浏览器运行或真机验收。

推送前须核对远端预览是直接父提交，deploy key SSH 普通快进推预览，等待新 CI 三项全绿并独立验真原始日志、65 页截图/完整 PNG、设备 IPA 后再交付。未完成 CI 不写成通过；排队取消先读 runner/steps/注释，仅容量取消按授权最小记录重试，实际失败保留证据修复。成功结果先本地追加，随下一个功能提交发布，避免纯成功记录重复构建。

原 `docs/GOAL-PROGRESS.md` 恢复草稿逐字节保留（SHA256 `77ad50b9b5d1c1dccdf6c69fa674d8e8e684a474dd07f2a42efcb9d1b28b136c`），进度按既有方式列于本伴随文件；两个 quick 文件保持未跟踪及原摘要，不提交或删除。名称、README 声明、图标及 main 不变。目视工具此前返回空白，实际目视验收、真实 Hark/代理网络/Keychain 及 iOS15.1.1 真机仍未完成；本轮需新 Simulator 证据。goal 保持 active。

## 本轮完整 CI 与交付

实现提交 `1a7c4639a21fa43d057a58c0fbc1f999d3abcd25` 推前通过 deploy-key SSH 核对远端预览恰为直接父 `5af0d06`、main 仍 `4bb870d`，普通快进推预览。CI [50292958576](https://github.com/doimty/hark-stack/actions/runs/50292958576) attempt 1 已 completed/success；单测 job `155127468323`、UI `155130466985`、设备 IPA `155141154054` 全部取得 runner，相关步骤实际成功。观察脚本一次被终止后只读重查同 run，未重新构建。

128 项 XCTest 声明/执行集合完全相等，新 8 项期限回归在 iOS Simulator 上通过，8 项生产邮箱 JS 通过；57 份执行源码绑定提交。24 条单测 warning 归一化 checkout、行号和 AppIntents 时间/PID/TID 后与上一轮集合相同，无新增告警消息，不称零 warning。11 项 UI 全通过，65 个必需页面原 PNG/TXT 同用例/设备与时间绑定齐全；77 张 PNG 均 RGB/1320×2868，chunk CRC、完整解码及原 ZIP 比对通过。浅深色底栏 360×64pt、选中 174×52pt，按住/松手刷新、过期重登、Cookie 40%→60%及发送原门槛均通过。

新增浏览器用例实际历时 98.462 秒；首次页面未点 provider 链接也未点 Cancel/取消，等待截图到超时截图相隔 42.587 秒，自动退出显示“授权已超时，请重试”；随后真实点击重试、第二个系统浏览器链接、输入并发送，原树保留 `UI reply: After OAuth timeout`。这验证 45 秒加速 fixture 的真实系统浏览器退出及显式重试路径；600 秒精确边界由单测时钟覆盖，未声称实际等待十分钟或真机执行。欢迎 Google/Apple、浅深色重登、期限首次/重试共 6 个真实链接场景都有原始启动附件。AX stage 仍在 debugDescription 截断，不宣称完整阶段文本已验证。

三份原 artifact 皆核对 GitHub run/head、精确大小/SHA256 与全部 ZIP CRC：UI `17226067401` 为 80652328 字节，`b89555eb2f988786ee458f172de05a955ed78b1f59201c99710d6772643cfa89`；单测 `17224946787` 为 290839 字节，`6d56930173f9979e8a73c7068421b7a650560069961c9a2911f45d7add1fb88c`；IPA 外 ZIP `17226668296` 为 795862 字节，`d62ebb32e792e1aae7c9765f4430909d09420e3182e84f258bb8d2ba495997d7`。设备包 arm64、plist 15.0 / Mach-O minos 15.0.0，16 个模拟器夹具/诊断标记均不在设备主程序。

新 IPA 原字节交付 `/home/hatch/workspace/your_files/Hark-Stack-preview-1a7c463-oauth-deadline-iOS15-unsigned.ipa`，**802710 字节**，SHA256 **`a18550f1860da733574e8d1ddadbb0a5173e2d55f073b00be87c89c37fd4594b`**，有摘要文件与说明；17 组原始截图/树及报告在 `your_files/Hark-Stack-1a7c463-oauth-deadline-evidence/`。四份上一轮已记录交付完整保留，ee8bd1d/2c5d89c 不改。完整证据在 `~/.cache/hark-ci-evidence/50292958576/`，包括 `cycle-acceptance.json`、`browser-deadline-timeline-verified.json`、`source-binding-current.json`、三项 artifact 核验及交付报告。

新超时截图再次调用图片工具仍只得到空白占位，实际目视未完成。真实 Hark/代理/CAPTCHA、Keychain/文件保护和 iOS15.1.1 真机未验，本包未签名；不将 Simulator/文件/几何核验当上述验收。保护草稿与 quick 文件原摘要保持，不合 main。本结果仅本地补记，随下个实际功能提交发布，不为成功记录额外触发 CI。下一轮已有仓库外实际复现：匹配账号重登身份有效但 quota=nil 时，原 75% 额度在返回值及重开存储均被清空；将单独修复其保留策略，不混入本次已交付代码。goal 保持 active。
