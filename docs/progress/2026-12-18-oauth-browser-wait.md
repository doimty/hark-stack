# 2026-12-18 系统授权页等待与启动诊断

换机后复核本地/远端预览均为 `8e948ae9382cf4a7ee287584fce8108da56804f7`，main 仍为 `4bb870d`。原 GOAL-PROGRESS 未提交差异和两个 quick 文件逐字节保存；Reynard accessory 误报没有引入 Hark 键盘修改。本轮只处理当前失败 CI，不合 main，不重触发成功运行。

CI [50265005605](https://github.com/doimty/hark-stack/actions/runs/50265005605) 已是 completed/failure、attempt 1。单测 job `155032742907` 实际通过 120 XCTest 和 8 项生产邮箱 JS；UI job `155034673563` 实际执行后 9/10 通过，欢迎页 Google 授权链接在 15 秒等待后仍不存在；IPA job skipped。两次过期账号重登、Cookie 轮转后连续刷新及发送均已通过，但不能代替整轮成功。原失败 UI artifact `17213323524` 为 174674241 字节，SHA256 `f5f7dea4d2584ffa1d1f584e7a849e853afe5702253087b98e9823250a87b440`；日志、截图、录像与 xcresult 保存在仓库外对应 run 目录。

失败时应用仍显示登录中，既没有授权链接也没有失败提示；回环服务器只记录前两次重登的页面请求及启动探针，没有该欢迎页请求。现有证据不能区分 OAuth 启动请求挂起、系统浏览器启动或延迟授权提示，不能归因为 Cookie 修复或真机网络。

原测试仅在点击后最初 3 秒处理 SpringBoard 提示，然后只等链接。本轮改为同一 30 秒有界等待内持续检查可点击授权链接与应用/SpringBoard 的“Continue/继续”提示，仍须实际点击真实 ASWebAuthenticationSession 页面、回调并完成原登录断言。成功和失败都附应用及系统 hierarchy；失败另外留截图。没有重试整个用例、绕过浏览器、跳过场景或减少 61 页截图门槛。

生产入口只在 DEBUG Simulator 且 `--uitesting` 下暴露固定阶段名：启动请求、响应完成、窗口有无、浏览器 start 接受/拒绝、回调、身份核对和失败；无 URL、nonce、code 或 Cookie 值。对应 AX 标识为 `login.oauth.diagnostics`，并写固定阶段日志。设备路径不改变授权行为，不加入诊断标记。

本机为 Linux，Swift 语法解析不等于 UIKit 编译或 iOS 运行。提交前检查与新 CI/产物结果随后记录于此；新 run 必须包含 120 单测、8 JS、10 UI、61 页必需截图和设备 IPA 全部成功。目视与真实 Hark/Keychain/iOS 15.1.1 真机另行验收；旧 IPA 原样保留。正常成功记录只本地补记，不为其单独触发 CI。

提交前已实际通过 Swift 5 模式的 DEBUG arm64 iOS 17 Simulator 两文件语法解析、arm64 iOS 15 设备 LoginFlow 语法解析、8/8 生产表单 JS 回归及 `git diff --check`。原失败 UI 和单测 ZIP 均与 GitHub 字节数/摘要一致，全部 CRC 通过，原始日志用例集合分别为 9 passed/1 failed 和 120 passed；没有把这次检查当作新 UI 运行。GOAL-PROGRESS 仍为恢复时 SHA256 `77ad50b9b5d1c1dccdf6c69fa674d8e8e684a474dd07f2a42efcb9d1b28b136c`，两份 quick 摘要保持原值。

## 首次 CI：UI 未取得 runner

`2861a137cfe56c6855cee756dfadad354b6a5c70` 推送前通过 deploy key SSH 核对远端预览恰为直接父 `8e948ae`，普通快进成功。CI [50277738089](https://github.com/doimty/hark-stack/actions/runs/50277738089) attempt 1 于 11:03 UTC 复核为 completed/failure：单测 job `155075848832` success，120 XCTest 与声明集合完全相等、8 JS 全 passed，55 份执行源码绑定当前提交；单测 artifact `17219375305` 为 277583 字节，SHA256 `b6a4dcf3769ddced5af4192eefc9077d8f4b88ec59f14eacde9e7368c8ed893e`，GitHub 字节/摘要和全部 ZIP CRC 已核验。24 条编译 warning 与前轮归一化集合完全相同，无新增；未宣称零 warning。

UI job `155081479563` 排队约 15 分钟后 cancelled，`runner_id=0`、无 steps。GitHub 注释为 hosted runner 多次未接单、internal server error（correlation `bfd12843-3766-4648-aff4-467957980ee0`）及 macOS arm64 容量不足；设备 job `155089582654` skipped。没有新 UI 执行、截图或 IPA，不能验收本轮；不是新增测试失败。终态及产物证据在 `~/.cache/hark-ci-evidence/50277738089/`，`terminal-triage.json`、`unit-verified.json`、`source-binding-current.json`。按既有容量取消授权仅追加本段记录重新触发完整 CI，不改生产/测试/workflow，不重跑任何成功整轮，不合 main；原 GOAL-PROGRESS 草稿与 quick 文件继续逐字节保留。

## 重试 CI 与交付

最小终态记录提交 `5af0d0668e6f0be575bcedccb9d9d2231d4b4233`，推送前用 deploy key SSH 核对远端预览为直接父 `2861a13` 后普通快进。与实现提交的差异仅本文件，未改应用、测试或 workflow。CI [50282291147](https://github.com/doimty/hark-stack/actions/runs/50282291147) attempt 1 现已 completed/success；单测 `155091335068`、UI `155094607678`、设备包 `155105828557` 均取得 runner、全部相关步骤实际成功。换机后通过 REST 和公开页面交叉复核终态，没有因本地观察进程消失重跑。远端预览与本地仍为 `5af0d06`，main 仍 `4bb870db27c51f2ca7acbad0f0475eea64551d64`。

120 项 XCTest 的声明/执行集合相等，8 项生产邮箱 JS 全 passed；55 份执行源码绑定当前提交。10 项 UI 全 passed，61 个必需页面都有独立 PNG 与同用例/设备、相邻时间的 hierarchy；原产物内 72 张 PNG 均为 RGB/1320×2868，全部 chunk CRC 及完整解码通过。浅深色底栏仍为 360×64pt、选中区 174×52pt，列表延伸至胶囊下方；push 聊天无底栏覆盖。列表/聊天越线按住采样 58/55 次、请求均为 0；松手 222.67/180.67pt 后所选接口请求 0→20/1→2，短拉取消仍通过。连续刷新场景实际取得 40%→60% 已用，随后真实点击发送并收到 `UI reply: Cookie renewal`。这些都是 Simulator 合成账号/网络夹具，非真实 Hark 验收。

欢迎页 Google/Apple 及浅深色过期账号重登四场景均有独立 `login-browser-startup-*` 附件、对应 provider 真实浏览器链接、点击日志、回调后的聊天/重登输入状态；HTTPS 回环日志为四个 Google 请求（含最初 ready 探针）及一个 Apple 页面。原失败根因仍不能仅凭本轮成功确定。新增诊断的 AX value 在 `debugDescription` 中被截为 `OAuth stage: brows...`，目标进程 NSLog 未进入 xcodebuild stdout；因此不能把完整 `browser-start-accepted` 文本写成已验证。仓库外浏览器核验器首次要求完整值而失败，读取四份原树后改为明确记录截断限制，并以真实链接、点击及后续完成证明浏览器运行；未改应用、CI 门槛或重新触发成功运行。后续若需确切阶段，应单独读取该 AX 元素完整 value，不能靠截断树推断。

三份原始 artifact 均完成 run/head、GitHub 精确字节/SHA256、全部 ZIP CRC 核验：

| Artifact | ID | 字节 | SHA256 |
| --- | --- | ---: | --- |
| UI | 17222422390 | 75865842 | `f58f327f286bfb319638de691b183190a97a0736af63d8471c34c74282d8dc4e` |
| 单测 | 17221025815 | 279459 | `43061a4c124cf96339dab8448f5b7218eb17e03cb49cf51645880a0a9febb786` |
| 设备 IPA 外 ZIP | 17222152115 | 789876 | `95374eaa4bdeaf9c0265522c26d08a990f8fe21c80c49f1165de80651cf89b0f` |

设备 IPA 内部 ZIP 全 CRC、arm64、Info.plist 最低 15.0 和 Mach-O minos 15.0.0 通过；15 个模拟器专用/诊断标记均不在设备主程序。新包原字节另存 `/home/hatch/workspace/your_files/Hark-Stack-preview-5af0d06-oauth-browser-iOS15-unsigned.ipa`，**796234 字节**，SHA256 **`7e11b2a3e53fc824306635a0c62de81c88b3c99dae1987afc2984d2a690b8f73`**，有 `.sha256` 和配套说明。13 组未改动 PNG/TXT 及验真报告放在 `your_files/Hark-Stack-5af0d06-oauth-browser-evidence/`；包含新登录、过期重登、两色玻璃底栏、松手刷新和 Cookie 连续刷新/发送。旧三个功能 IPA 及 ee8bd1d/2c5d89c 交付保持原样。

完整原始证据在 `~/.cache/hark-ci-evidence/50282291147/`；整轮验收 `cycle-acceptance.json`，各项分别有 `unit-verified.json`、`ui-verified.json`、`oauth-browser-startup-verified.json`、`ipa-verified.json`，截图索引 `screenshot-index.json`，交付 `your-files-delivery.json`。UI 日志未出现所扫描的约束/appearance 错误；保留原编译与 action 弃用/容量 warning，不声称无任何告警。

原失败页和新连续刷新页均再次调用图片工具，仍只返回空白占位，**实际目视验收未完成**。真实 Hark/代理网络/CAPTCHA、设备 Keychain/文件保护及 iOS 15.1.1 真机未验证；本包未签名，需按既有方法签名安装。不将模拟器、文件或几何核验冒充上述验收。原 GOAL-PROGRESS 草稿及两个 quick 文件保持恢复基线；本轮结果仅本地补记本文件，避免为成功记录再触发构建。整体 goal 保持 active，继续功能优先，不合 main，不改名称、README 声明或图标。
