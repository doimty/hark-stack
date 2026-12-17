# Hark Stack 持续完善进度

## 2026-12-16 · 聊天顶栏

本轮只修聊天顶栏；起点为本地 `main` 的 `486347b`。

- 移除标题、搜索及头像各自的玻璃胶囊，改为整条原生毛玻璃导航栏和细分隔线。
- 保留居中双行标题、对话搜索、点标题/头像进入账号信息；右侧头像为 37pt，按钮点击区域为 44pt。
- 导航栏外观绑定到聊天页面的 `UINavigationItem`，覆盖普通、滚动边缘和横屏紧凑状态，避免把聊天样式带进账号信息页。
- 已通过 `git diff --check` 和代码自查。当前 Linux 环境没有 Swift/Xcode，尚未编译、运行 XCTest 或进行真机视觉验收。

交付状态：`b114e77300b1301afed17ea0868204dab213a178` 已按父提交核对后快进推送，推送后远端 SHA 与本地一致。[CI 49733786835](https://github.com/doimty/hark-stack/actions/runs/49733786835) 成功，单元测试、设备 IPA 构建、arm64 / iOS 15.0 下限检查、上传均通过；产物 `hark-unsigned-ios15` / `16970955220` 的 SHA 匹配。真机视觉验收待 Yahel。

## 2026-12-16 · 输入栏比例

本轮只校准输入栏。参考 Telegram-iOS 固定提交 `871072ba95ce3186b27bd8a20158cbc783258cc8`，不依据截图猜尺寸：

- [ChatTextInputPanelNode.swift](https://github.com/TelegramMessenger/Telegram-iOS/blob/871072ba95ce3186b27bd8a20158cbc783258cc8/submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Sources/ChatTextInputPanelNode.swift#L371)：17pt 字号、紧凑宽度的文本最小高度 31pt；内部上下各 1pt、左右各 13pt（L809），文字真实 inset 上 4.5pt / 下 5.5pt（L418）。合并到 UIKit 后输入框高 33pt，文本 inset 上 5.5pt / 下 6.5pt。
- 同文件 L1368、L2502、L2588：输入框外边距上下 6pt / 左右 42pt，单行面板高 45pt；附件区域宽 40pt，右侧操作区域宽 44pt，均与底行居中对齐。
- [ChatTextInputActionButtonsNode.swift L331](https://github.com/TelegramMessenger/Telegram-iOS/blob/871072ba95ce3186b27bd8a20158cbc783258cc8/submodules/TelegramUI/Components/Chat/ChatTextInputActionButtonsNode/Sources/ChatTextInputActionButtonsNode.swift#L331)：发送背景为 33pt 圆形，按钮区域宽 44pt。

实现：整宽毛玻璃覆盖底部安全区，独立圆角输入框、外置附件和发送按钮；修正原单行文字偏上及按钮偏下。空草稿保留 Hark 原有隐藏发送按钮的行为，多行仍增长到 132pt 后内部滚动；附件预览、过期重登、旧记录只读保留。

交付状态：`e848834462ac9ac6ef7a6a747888b8a343d67b09` 已通过 deploy key SSH 快进推送 main，推送前确认远端为直接父提交 `b114e77`，推送后远端 SHA 一致。[CI 49742901815](https://github.com/doimty/hark-stack/actions/runs/49742901815) 的 UIKit 测试、设备 IPA 构建、arm64 / iOS 15.0 下限检查和上传全部成功；产物 `hark-unsigned-ios15` / `16972614946` 的 SHA 一致。本机无 Xcode，真机验收待 Yahel，重点检查单/多行、附件条、浅/深色、键盘收放和横屏。

## 2026-12-16 · 自审查与附件图片账号隔离

本次续跑先完成遗留输入栏提交的推送与 CI，再开始本轮唯一任务。已只读检查 UIKit UI、Apple/Google 原生 OAuth、邮箱 WebKit、聊天发送/重试/轮询、附件导入、多账号存储/移除、额度解析，以及保留的 TypeScript / Rust 实现。以下是按当前代码证据排序的待办，不代表已完成全仓库动态验收：

1. **P1，本轮：附件图片的账号隔离。** 原 `ImageLoader` 使用 `URLSession.shared`，未禁止从共享 Cookie 仓补凭据；`AuthService` 会把最近登录或续期的会话双写该仓。图片缓存只以 URL 为键，同一受保护 URL 在不同账号或无会话时可能复用已登录图片。
2. **P1，下一轮候选：重登与同账号任务互斥。** `AccountListViewController.startLogin` 只有页面级 `loginBusy`，`AuthService.finishLogin` 直接写 vault 与账号；没有进入 `ChatService` 的 `.login` 槽，可能与刷新、发送或移除交错。先用隔离依赖验证，再做一个小修复。
3. **P2：气泡末行与状态布局。** 检查短文本、换行/RTL、长 URL、图片/文件以及 pending→synced 的时间戳位置；已定位 Telegram 固定提交 `871072ba95ce3186b27bd8a20158cbc783258cc8` 下 `submodules/TelegramUI/Components/Chat/ChatMessageTextBubbleContentNode/Sources/ChatMessageTextBubbleContentNode.swift` L653–758 的 text inset、trailingLineWidth 与状态高度分配，需按源码验证实际布局。
4. **P2：附件与额度稳定性。** 继续检查多文件批量导入中途失败/超限时的原子性、照片大图内存占用、媒体响应/代理；检查额度数值、重置时间解析及连接取消。真实登录、发消息和额度接口尚未实测。

本轮实现：

- 将图片请求移到 `Core/ImageLoader.swift`，使用独立 ephemeral `URLSession`，禁用系统 Cookie / URL 凭据仓与磁盘 URL 缓存。保留 data URL、异步主线程回调及图片内存缓存，并读取当前应用代理设置。
- 内存缓存以会话 Cookie 的 SHA-256 摘要和 URL 分区，不把凭据明文放进键；不同会话及未登录状态不共用缓存。
- 仅 `https://app.hark.com` 的默认 / 443 端口接收该次明确提供的 Cookie；拒绝 HTTP、URL 内用户名/密码。重定向重新生成请求，外站不携带 Cookie、拒绝 HTTPS 降级；外站起始请求不携带 Hark 凭据进入后续跳转。
- 只缓存 2xx 且能解码的图片；403 等响应即使包含图片也不显示或缓存。限制内存图片缓存成本为 32 MiB。
- 新增 4 项 `ImageLoaderTests`，使用 `URLProtocol` 和 2×2 色块测试数据，覆盖同 URL 多会话/无会话隔离、同会话缓存复用、精确域/端口、错误响应后重试及重定向。没有接触真实账号、钥匙串或 Hark 网络。

验证：基线 `npm test` 已通过（3 个文件 / 44 项），`npm run build` 已通过（TypeScript、Vite、Safari 15 / iOS 15 webcompat）。本轮 `git diff --check`、调用点与请求路径静态自查已通过；Linux 本地无 Swift/Xcode，新增 XCTest 和设备构建须等待本轮独立 CI，不沿用输入栏的通过结论。iOS 15.1.1 真机没有执行。

交付状态：本条随代码提交，随后按直接父提交核验、deploy key SSH 非强制推送 main，并等待该提交 CI 成功后再处理下一项。实际 SHA、运行及产物结果在后续一轮追加。

## 2026-12-16 · 图片隔离验收与登录互斥

上轮交付补记：`6c92852c2e96529c31e18c2e4009bfa62d9a59fa` 已由直接父提交 `e848834` 通过 deploy key SSH 快进推 main，推送后远端 SHA 一致。[CI 49745899989](https://github.com/doimty/hark-stack/actions/runs/49745899989) 的 UIKit 测试、设备 IPA、arm64 / iOS 15.0 下限检查及上传全部成功；产物 `hark-unsigned-ios15` / `16975235452` 与代码 SHA 一致。前述 4 项图片回归已包含在该次成功的测试 job。iOS 15.1.1 真机没有执行。

本轮只修登录互斥，起点为上轮已验收的 `6c92852`：

- `ChatService.beginLogin` 在同一把服务锁内同时检查全局登录与目标账号的忙碌状态，并占 `.login` 槽；不存在/只读/已移除账号在占槽后重验，不打开浏览器。
- `LoginLease` 从登录窗口打开前保留到身份验证、vault/账号写入全部完成；成功、错误、取消均先释放再回调 UI。只允许释放一次，迟到的重复回调不能释放新登录；未持有的 lease 析构时也释放。
- `LoginFlow.login` 及原生 OAuth 兼容入口共用租约；邮箱、Google、Apple 均无法绕过。保留现有三种登录协议及错误提示。
- 同账号发送、同步/额度刷新、删除消息、改名、清空、移除走原来的任务槽，因此登录时拒绝；其他账号仍可正常刷新/发送。已有异步 `.login` 调用同样检查全局唯一性。
- 新增 4 项 `LoginConcurrencyTests`，使用临时存储与模拟的登录尾部写入验证登录期间的本地修改/异步互斥、跨账号操作、全局唯一、重复完成、忙碌拒绝、失效账号及放弃后释放。原本的全类别本地修改回归增加 `.login` 场景。不调用真实认证、钥匙串、WebKit 或 Hark 网络。

验证：`git diff --check` 和所有登录入口/租约释放路径静态复核已通过。本地没有 Swift/Xcode；新增测试和设备 IPA 需按本轮新 SHA 的独立 CI 验收，结果随下一轮提交追加。没有执行 iOS 15.1.1 真机或真实账号登录；窗口实际展示/取消和多场景切换仍需实机验收。

交付状态：待本轮提交、直接父提交核对及 SSH 快进推 main；等待 CI 全部成功再开始下一项。下一项优先核对 Telegram 源码中的 RTL 末行状态处理并增加气泡几何回归。

环境续跑：`gh` 没有登录，公开仓库 CI 使用 GitHub REST API 按完整 `head_sha` 查询 run/jobs/artifacts；追加查询参数避免状态缓存导致 queued / in_progress 来回。普通 SSH 曾连续出现 banner 超时；通过现有 `HTTPS_PROXY` CONNECT 到 GitHub 官方 `ssh.github.com:443` 后，仍使用 `/home/hatch/.ssh/hark-stack-deploy` 和 `/home/hatch/.ssh/known_hosts`、`HostKeyAlias=github.com` 验证，已可查询远端。临时转发脚本 `/tmp/hark-ssh-proxy.py` 不进仓库，代理凭据只从环境读取；重建时不要输出环境凭据。`hatch-git` 会清理本地 `core.sshCommand`，后续用每条命令的 `GIT_SSH_COMMAND`，不要依赖 git config 保存 SSH 参数。

## 2026-12-16 · 登录互斥验收与额度异常数值

上轮交付补记：`50baf493802ef0674cbf6b345836a3ddecb31e86` 已从直接父提交 `6c92852` 经 deploy key SSH 443 快进推 main，推送后远端 SHA 一致。[CI 49749166108](https://github.com/doimty/hark-stack/actions/runs/49749166108) 的 UIKit 测试、设备 IPA、arm64 / iOS 15.0 下限检查及上传全部成功；产物 `hark-unsigned-ios15` / `16976619346` 的 SHA 一致。测试、设备构建各自经历 runner 等待，未重复触发或重跑。公开日志下载接口返回 403（未登录），未冒称取得测试日志计数；run/jobs/artifact 状态均按该 SHA 查询核对。iOS 15.1.1 真机没有执行。

本轮只修额度数值边界，起点为 `50baf49`。等待上轮 CI 时自审查发现 `AccountStatusService` 在没有总量时直接执行 `Int(remaining.rounded())`；服务端返回有效 JSON 数字 `1e100` 或超出 Int 的整数会导致 Swift 运行时 trap，故将此崩溃修复提到气泡布局之前。

- `JSONValue.double` 只接受有限 NSNumber，并拒绝 JSON 布尔值，避免把 `true` 当作额度 `1` 或让 NaN / infinity 进入计算。
- 剩余额度使用 `Int(exactly:)` 检验取整结果；超出可表示范围则该摘要不可用。现有刷新流程在未得到额度时保留上次结果并提示；正常每日/月度百分比及取整显示不变。
- 新增 4 项 `QuotaParsingTests`：从真实 JSON 解码超大数和 Int 边界、NaN/∞/布尔值、正常 0 与四舍五入、极端比例 clamp 和每日异常时保留有效月度额度。测试只处理本地数据。

验证：`git diff --check` 已通过；已复核额度中的所有 Double→Int 路径，比例计算在取整前限制到 0…100，未再发现同类无界转换。`JSONValue.double` 仅供额度解析使用，额度缺失后保留上次结果的调用路径已核对。本地没有 Swift/Xcode，本轮编译、XCTest、iOS 15.0 设备 IPA 以新提交 CI 为准。没有执行真实额度 API 或 iOS 15.1.1 真机。

交付状态：待提交、核对远端直接父提交后 SSH 非强制推 main；等待本轮 CI 全部成功后再开始气泡末行布局。

## 2026-12-16 · 额度验收与 RTL 气泡布局

上轮交付补记：`70e40f75be50350e784ab204875815d362f4a7ae` 已从远端直接父提交 `50baf49` 经 deploy key SSH 443 非强制快进推 main，推送后 SHA 一致。[CI 49753496780](https://github.com/doimty/hark-stack/actions/runs/49753496780) 的 UIKit 单元测试、设备 IPA、arm64 / iOS 15.0 下限检查及上传全部成功；产物 `hark-unsigned-ios15` / `16977819044` 与提交 SHA 一致。设备 job 等待 macOS runner 后成功，只有一次 run attempt；状态查询的临时 HTTP 错误未触发重跑。没有执行真实额度 API 或 iOS 15.1.1 真机。

本轮只修 RTL 文本气泡的宽度与状态行，起点为已验收的 `70e40f7`。原实现使用末行 `maxX` 和整体 `usedRect.maxX`，会把右对齐 RTL 文字左侧空白计入宽度，也无法保证 RTL 出现在前一行、末行是 LTR 时遵循 Telegram 的单独状态行策略。

- 参考 Telegram-iOS 固定提交 `871072ba95ce3186b27bd8a20158cbc783258cc8`：[ChatMessageTextBubbleContentNode.swift L675](https://github.com/TelegramMessenger/Telegram-iOS/blob/871072ba95ce3186b27bd8a20158cbc783258cc8/submodules/TelegramUI/Components/Chat/ChatMessageTextBubbleContentNode/Sources/ChatMessageTextBubbleContentNode.swift#L675) 在末尾文本块含 RTL 时禁用同行状态；[ChatMessageDateAndStatusNode.swift L924](https://github.com/TelegramMessenger/Telegram-iOS/blob/871072ba95ce3186b27bd8a20158cbc783258cc8/submodules/TelegramUI/Components/Chat/ChatMessageDateAndStatusNode/Sources/ChatMessageDateAndStatusNode.swift#L924) 按实际状态高度增加一行。
- 方向判断参考同提交 [InteractiveTextComponent.swift L1507](https://github.com/TelegramMessenger/Telegram-iOS/blob/871072ba95ce3186b27bd8a20158cbc783258cc8/submodules/TelegramUI/Components/InteractiveTextComponent/Sources/InteractiveTextComponent.swift#L1507) 的 CoreText 首个 glyph run；L225 起将各行 RTL 汇总到文本块。Hark 纯文本作为同一块处理。
- 继续使用正在显示的 UITextView TextKit 行片段；按真实行宽收缩短 RTL 气泡，再按最终容器重新核算末行及状态空间。含 RTL 行时单独留出状态高度；短 LTR 文字仍内联状态，不引入新尺寸参数。
- 新增 4 项 `MessageCellLayoutTests`，直接创建真实 cell、执行 Auto Layout 与 TextKit，检查文字区域不与时间/勾重叠、文字高度不裁切、状态在气泡内；覆盖阿拉伯文/希伯来文收发、前行 RTL 后行英文、短英文、长文本/URL/emoji 的 320/430/844pt 宽度，以及同宽 pending→synced、高亮和旧记录状态。测试不访问真实账号或网络。

验证：`git diff --check` 与 Telegram 固定源码比对已通过。本机无 Swift/Xcode；本轮独立 CI 才能证明新增 XCTest 和设备构建可用，几何测试也不替代 iOS 15.1.1 真机视觉验收。尾随换行的 TextKit extra line fragment、图片/文件组合的状态布局留待后续单项核验。

交付状态：待本轮提交、核对远端为直接父提交后 deploy key SSH 非强制推 main；完整 CI 成功后再开始附件导入/稳定性下一项。

## 2026-12-16 · RTL 气泡验收与 Cookie 到期边界

上轮交付补记：`f43b62cf60a74384b7c0cc0aab68e1052fd87e75` 已从远端直接父提交 `70e40f7` 经 deploy key SSH 443 非强制快进推 main，推送后 SHA 一致。[CI 49757342224](https://github.com/doimty/hark-stack/actions/runs/49757342224) 的 UIKit 单元测试、设备 IPA、arm64 / iOS 15.0 下限检查及上传全部成功；产物 `hark-unsigned-ios15` / `16980890882` 与提交 SHA 一致。新增 4 项真实 cell 几何回归包含在成功的测试 job 中。只有一次 run attempt，测试 runner 排队期间未重复触发。没有执行 iOS 15.1.1 真机视觉验收。

本轮只修原生 Cookie 到期时间计算，起点为已验收的 `f43b62c`。只读审查发现登录续期直接执行 `nowSecs + maxAge`，`Max-Age=9223372036854775807` 会在合并 Cookie 时溢出；同一个 HTTP 日期解析器也接受超大年份，在 Expires 或 Retry-After 日期的日历换算中溢出。将这类崩溃修复排到一般资源优化之前。

- `Max-Age` 正值采用 `addingReportingOverflow`，溢出或超出四位年份范围时限制为 `9999-12-31 23:59:59 UTC`。保留轮换后的 Cookie，不丢弃新的会话；正常有效期、非正数删除及 Max-Age 优先于 Expires 的行为保留。
- HTTP 日期在完成两位年份转换后校验 `1601…9999`，避免无界年份进入乘法。现有三种 HTTP 日期格式兼容测试保留；非法 Expires 仍按现有策略忽略，不制造删除指令。
- 新增 3 项 `CookieExpiryTests`，使用本地 Cookie JSON 和响应头字符串覆盖超大/越界 Max-Age、旧会话替换、到期上限、正常续期、Int64.min / 0 删除与优先级、超大年份的 Expires / Retry-After，以及 1601 / 9999 年边界。未访问真实 Cookie、账号或网络。

验证：`git diff --check` 已通过；UTC 时间戳上限/下限用 Python 标准库独立核对，已静态检查 Cookie 到期运算调用点。本地无 Swift/Xcode，编译、XCTest、设备 IPA 仍以本轮新提交的独立 CI 为准；没有真实登录续期或 iOS 15.1.1 真机验收。

审查新增待办：`HarkAPI` 每次构造带 delegate 的 URLSession，却没有失效释放路径，持续刷新/发送可能积累会话资源；下一项优先为其生命周期补充释放和回归。保留的 Rust `session_cookies.rs` 也存在同类 Max-Age 裸加法/HTTP 年份边界，后续单独核验及修复。附件导入和气泡尾随换行继续留在队列。

交付状态：待本轮提交、远端直接父提交核对与 deploy key SSH 非强制推 main；完整 CI 成功后再进入下一项。

## 2026-12-16 · Cookie CI 排队取消后的恢复

`fc9824ff65343e54fb5790bdbb18ebd181f02bfc` 已核对远端为直接父提交 `f43b62c` 后，经 deploy key SSH 443 非强制快进推 main，推送后 SHA 一致。[CI 49763553528](https://github.com/doimty/hark-stack/actions/runs/49763553528) 已终态 `failure`，但 UIKit 测试 job `153304195101` 从 09:24:58 到 09:39:59 UTC 排队后 `cancelled`，`runner_id=0`、runner 名为空、steps 为空；设备 IPA job `153313533802` 为 `skipped`。本次没有执行测试或构建，不能作为代码失败或通过的结论。

本轮重新通过公开 REST run/jobs 与 SSH 远端核对以上状态。当前 `gh` 未登录且没有可用 API token，deploy key 仅用于 Git；依 Yahel 授权，仅提交这份进度记录以重新触发 CI，不修改 Cookie 实现或工作流。推送前再次核对远端为直接父提交 `fc9824f`，使用普通快进推送；等待该文档提交的完整 CI 成功才开始 HarkAPI 生命周期，若实际执行后失败则先查日志修复。新提交的 SHA、CI 与产物结果在后续一轮补记。

## 2026-12-16 · Cookie CI 恢复验收与 HarkAPI 生命周期

恢复提交 `6a9209363ed2cfceab6d131c106ed595da2e4f96` 已从远端直接父提交 `fc9824f` 经 deploy key SSH 443 非强制快进推 main，推送后 SHA 一致。[CI 49769347611](https://github.com/doimty/hark-stack/actions/runs/49769347611) 于 10:04:24 UTC 前完成：UIKit 测试、设备 IPA、arm64 / iOS 15.0 下限检查、上传全部成功；产物 `hark-unsigned-ios15` / `16985426018` 的 SHA 与恢复提交一致。这次只运行一次 attempt，已实际执行测试及构建；上轮 Cookie 到期边界改动由本次 CI 验证。没有执行真实登录续期或 iOS 15.1.1 真机验收。

本轮只修 HarkAPI 带 delegate 的 URLSession 生命周期。原实现每次刷新、发送或 OAuth 都新建 session，缺少显式失效路径；URLSession 会持续持有 delegate，长期使用可能积累会话资源。

- 在 HarkAPI 析构时调用 `finishTasksAndInvalidate()`，允许已开始的任务结束并释放 session/delegate。一次业务操作内的连续请求、上传与轮询仍复用同一个 session。
- 保留生产入口的系统/用户代理、超时、禁用共享 Cookie 及拒绝重定向策略。配置副本与 session 构造入口供本地传输回归使用，不读取真实账号、代理设置或钥匙串。
- 新增 3 项 `HarkAPILifecycleTests`，使用真实 URLSession 加本地 URLProtocol，覆盖连续成功请求复用、传输错误及 HTTP 503 后恢复、进行中的 Swift Task 取消与 URLProtocol 停止后复用。每项最后释放 HarkAPI，并等待真实 session 与 delegate 的弱引用清空，验证资源释放；不以 mock 析构回调替代。

验证：本地 `git diff --check` 和全部生产调用点静态复核；Linux 没有 Swift/Xcode，新增 XCTest 与设备构建以本轮独立 CI 为准。没有访问真实 Hark 服务，也没有执行 iOS 15.1.1 真机验证。

交付状态：待本轮提交、远端直接父提交核对与 deploy key SSH 非强制推 main；完整 CI 成功后再开始附件导入。实际 SHA、CI 与产物结果在下一轮补记。

## 2026-12-16 · HarkAPI runner 容量取消与 UI 验证新优先级

`61f11e5dea72d475ef32dbc70c2d8426cc6c2c05` 已从直接父提交 `6a92093` 经 deploy key SSH 443 非强制快进推 main，推送后 SHA 一致。[CI 49771354327](https://github.com/doimty/hark-stack/actions/runs/49771354327) 已终态 `failure`：测试 job `153330655273` 在 10:07:35–10:22:36 UTC 排队后取消，`runner_id=0`、无 runner、无 steps，IPA job 跳过。检查注释明确为 hosted runner 多次分配失败，另提示 macOS arm64 容量不足；未编译或执行代码，不能作为生命周期修复失败或通过的结论。没有 API 重跑认证，本轮只提交这份记录重新触发验证；先核对远端直接父提交 `61f11e5`，普通快进推送，等待新 CI 全部成功。

Yahel 新优先级（本轮 CI 成功后立即开始）：新增 XCUITest target，在 GitHub Actions 的 iOS Simulator 实际点击和输入，覆盖启动、邮箱/Google/Apple 登录入口及邮箱表单、账号列表滚动与进入会话、气泡/顶栏/输入栏、呼出键盘/输入/发送状态和附件网格。使用稳定 accessibilityIdentifier，无坐标硬点；关键页面截图与失败现场随 xcresult/screenshot artifact 上传，须跑绿并确认截图产物存在后才继续其他自审查。使用独立测试数据及模拟服务边界，不调用真实账号或把模拟器结果当作 iOS 15.1.1 真机/真实认证验收。

## 2026-12-16 · HarkAPI 验收与 Actions UI 点击验证

恢复提交 `3282d7c6782fb2f086fedc7b122a1cf9da4b45c8` 已从直接父提交 `61f11e5` 经 deploy key SSH 443 非强制快进推 main，推送后 SHA 一致。[CI 49774405627](https://github.com/doimty/hark-stack/actions/runs/49774405627) 于 10:36:35 UTC 前全部成功：UIKit 单元测试（含 3 项 HarkAPI 生命周期回归）、设备 IPA、arm64 / iOS 15.0 下限检查及上传通过。产物 `hark-unsigned-ios15` / `16986758853` 与恢复提交 SHA 一致，只有一次 attempt；设备 runner 排队期间没有重复触发。没有执行真实 Hark 或 iOS 15.1.1 真机验证。

本轮依 Yahel 新优先级，只增加可持续运行的 Simulator UI 点击与截图验证：

- XcodeGen 增加 `HarkStackUITests` UI testing target 和独立 `HarkStackUI` scheme；Actions 新增 `Simulator UI taps and screenshots` job，在单元测试后运行，成功后才构建设备 IPA，设备下限仍为 iOS 15.0。
- 登录入口、账号行/列表、聊天顶栏/消息/输入栏/发送/附件及附件网格加稳定 accessibilityIdentifier；邮箱 HTML 保留既有 id 并增加明确字段标签。通过元素查询 tap/typeText/swipe，不使用固定坐标点击。
- 两组 XCUITest 实际启动 App：点击 Google/Apple 进入真实 ASWebAuthenticationSession 的本地授权页，再通过回调进入会话；邮箱页仍使用原 WebKit 表单，输入邮箱/密码后登录。另一组在浅/深色下滚动 20 个账号、点击进入末尾会话，检查收发气泡与顶栏、聚焦呼出软件键盘、输入/检查发送按钮/发送并收到固定回复、点击附件打开网格及取消。
- 测试夹具仅编译进 Debug 模拟器并需 `--uitesting` 参数：独立临时账号库、内存凭据、URLProtocol 本地 API 响应与邮箱 fetch 替身，Google/Apple 授权页由 runner loopback 服务提供。生产控制器、表单 JS、任务/存储流程和布局照常执行；不使用真实账号、密码、外部验证码或真实认证成功结论。
- 关键页面的 XCTAttachment 均 `keepAlways`；保留失败终场截图和 accessibility hierarchy。脚本导出全部截图及完整 xcresult/log，`always()` 上传 `hark-ui-simulator-evidence`。成功时进一步要求 20 个指定页面名称各自对应有效导出 PNG，缺失即 job 失败；浅/深色页面及键盘均留证。

本地验证：`git diff --check`、shell/Python 语法及工程/workflow YAML 解析通过；loopback 授权服务的两种 provider/nonce 编码与非法 nonce 拒绝已验证；截图校验脚本已验证完整清单通过、缺图和无效 PNG 拒绝。查阅 XcodeGen target/scheme 规范及 xcresulttool export attachments 参数。Linux 没有 Xcode/Simulator，尚未编译 UI target 或执行任何 UI 点击；须等待本提交的 Actions 实际测试和截图产物。模拟器验证不能替代 iOS 15.1.1 真机验收。

交付状态：待本轮提交、远端直接父提交核对和 deploy key SSH 非强制推 main；先修本轮 CI 的实际失败，整轮通过并确认截图 artifact 后才继续附件导入。CI/SHA/产物及必要修复在后续一轮补记。

## 2026-12-16 · XCUITest 首轮 runner 排队取消后的恢复

UI 提交 `2865c99fd8b4e42c76634feaa8e45789e7b4109d` 已从直接父提交 `3282d7c` 经 deploy key SSH 443 非强制快进推 main，恢复环境后再次核对远端 SHA 一致。[CI 49778438646](https://github.com/doimty/hark-stack/actions/runs/49778438646) 终态 `failure`；11:26 UTC 公开 jobs/artifacts/annotations 复核显示：UIKit job `153355053996` 于 10:46:12–11:01:13 UTC 排队后 `cancelled`，`runner_id=0`、runner 名为空、steps 为空；UI job `153364280322` 与 IPA job `153364281721` 均 `skipped`，产物数为 0。注释明确为 hosted runner 多次分配失败，并提示 macOS arm64 容量不足。没有编译、单元测试或 UI 点击执行，不能作为代码失败或通过的结论。

依既有授权，本轮只追加进度记录重新触发完整 CI，不改 UI 实现或工作流。提交后先核对远端为直接父提交 `2865c99`，再用 deploy key SSH 普通快进推 main；须等待该新 SHA 的单元测试、Simulator UI 点击与 20 张截图检查、截图 artifact 上传、设备 IPA 全部成功，才继续附件批量导入原子性。实际执行失败则先读取日志/截图并修复；观察超时或 API 限流不触发新运行。模拟器与 CI 不替代 iOS 15.1.1 真机验收。

## 2026-12-16 · XCUITest 实际失败证据与启动/邮箱修复

恢复提交 `374900ade8ed2f982e4cd06288fbf953838ef833` 已从直接父提交 `2865c99` 经 deploy key SSH 443 非强制快进推 main，12:10 UTC 再次核对对应 [CI 49786060288](https://github.com/doimty/hark-stack/actions/runs/49786060288) 为实际失败：UIKit 单元测试成功；UI job `153392814539` 已执行 XCUITest、返回 exit 65；IPA job `153400358699` 跳过。这轮不是 runner 排队取消，未用 docs-only 提交重试。

失败证据 `hark-ui-simulator-evidence` / `16995094651` 上传成功，已下载 130,507,672 字节 ZIP，读取 `xcodebuild.log`、导出截图、attachment manifest 和 xcresult 内应用控制台/崩溃报告。两个测试各失败一次：账号夹具启动时 20 个账号共用 subject，第二次插入触发 `Cannot create UI fixture: 这个账号已经存在`；邮箱页轮询调用 `callAsyncJavaScript` 时出现空地址 `EXC_BAD_ACCESS`，输入前 App 已崩溃。Google/Apple 本地授权浏览器的链接点击与返回聊天均已实际通过并有截图；本轮没有完整 20 张通过清单或 IPA，不视为 UI 验收。

- 测试账号改用独立 subject，保留真实账号库的身份去重保护、20 行滚动及点击验证。
- 邮箱会话轮询改用原始 Objective-C `evaluateJavaScript` 入口和主 frame 的 `WKScriptMessageHandler` 回传异步结果，避开弱链接下缺失的 Swift Result overlay；仍执行原有 fetch、Cookie 捕获与身份校验，不绕过登录表单。完成时移除新增 handler，页面加载期间不发轮询。
- 邮箱初始截图等待真实输入框出现后才保存，保留邮箱/密码键盘输入与提交断言；20 张截图及后续设备 IPA 的门槛不变。

本地可执行校验为 `git diff --check` 与脚本语法/轮询 JS 的隔离验证；Linux 无 Xcode/Simulator，Swift 编译和真实模拟点击必须由本轮新 SHA 的 CI 验证。下载时 Python HTTPS 隧道连续超时，同一环境的 `curl` 成功取得公开 artifact；代理凭据始终只从环境读取，未写入仓库或输出。iOS 15.1.1 真机验收仍待 Yahel。

交付状态：待提交，先核对远端为直接父提交 `374900a` 再经 deploy key SSH 普通快进推 main；等待单元测试、Simulator UI 点击、20 张命名截图检查/截图 artifact、设备 IPA 全部成功才继续附件批量导入原子性。若实际执行继续失败，按本轮相同方式读取原始日志与截图并修复。

## 2026-12-16 · 账号/聊天点击通过与授权夹具并发连接

修复提交 `67d285c61e02fe77c32debe2afaf2ecca186cb82` 已从直接父提交 `374900a` 经 deploy key SSH 443 普通快进推 main，推送后 SHA 一致。[CI 49796479096](https://github.com/doimty/hark-stack/actions/runs/49796479096) 实际终态失败：UIKit 单元测试成功，UI job `153419984329` exit 65，IPA 跳过，失败证据上传成功。已下载 100,865,695 字节证据 ZIP，读取日志、截图 manifest、accessibility hierarchy 和应用控制台；`testAccountListChatKeyboardSendAndAttachments` 在浅/深色均通过，20 行账号滚动/点击、顶栏、气泡、聚焦键盘/输入/发送/清空和附件网格均实际执行，12 张对应截图齐全。没有凑齐完整登录/20 张清单，不视为整轮通过。

本轮只修本地授权 fixture 服务的并发连接。失败点是 Google 系统浏览器打开 loopback 后显示空白，15 秒内未出现继续链接；浏览器 accessibility 树显示 localhost 页面/加载状态，App 没有崩溃，邮箱因该断言失败尚未执行。检查 Python `HTTPServer` 单连接实现后，本地用一个已连接但未发 HTTP 请求的 socket 模拟浏览器预连接，第二连接的正常页面请求稳定超时，复现该阻塞机制。

- loopback 服务改用 `ThreadingHTTPServer`，每连接 10 秒超时，使空闲预连接不阻塞真正的授权页面请求。仍仅监听 `127.0.0.1:8765`。
- 仅在成功提供页面后记录 URL path，日志不包含 query/nonce 或代理凭据，后续失败证据可区分服务是否实际收到浏览器请求。
- 不修改 UI 断言、坐标或截图门槛；保留 Google/Apple 真 ASWebAuthenticationSession 页面的链接点击和邮箱表单输入/提交。

本地验证：空闲预连接保持开启时，Google/Apple 的合法页面可并发取得并保留正确 callback/nonce；非法 nonce/provider 仍拒绝。Python 语法、`git diff --check` 通过。Linux 无 Xcode/Simulator，下一次独立 CI 仍须证明完整 UI 与设备 IPA；模拟器不代表 iOS 15.1.1 真机或真实 Hark 登录验收。

交付状态：待提交，核对远端为直接父提交 `67d285c` 后 deploy key SSH 非强制快进推 main；完整 CI、20 张截图检查/产物、设备 IPA 全绿才进入附件批量导入原子性。若继续实际失败，先读取新证据修复。

## 2026-12-16 · 完整 UI 点击验收与附件批量原子性

`9c4e6f6aebfbdc657a96b60ac5caaef76d54178c` 已从远端直接父提交 `67d285c` 经 deploy key SSH 443 普通快进推 main，恢复环境后再次核对远端 SHA 一致。[CI 49801645649](https://github.com/doimty/hark-stack/actions/runs/49801645649) 于 13:28:10 UTC 前全部成功：UIKit 单元测试、Simulator UI 点击及截图检查/上传、设备 IPA、arm64 / iOS 15.0 下限检查和上传均通过。这轮只有一次运行；VM 在观察期间再次重启后，已重建 `/tmp` 观察工具与只从环境读取凭据的 SSH CONNECT 代理，继续查询同一 run，没有重复触发 CI。

已实际下载 `hark-ui-simulator-evidence` / `17004394972`（23,626,777 字节），ZIP SHA-256 与 GitHub 产物摘要一致。日志显示两个 XCUITest 均通过，0 失败：Google/Apple 系统授权浏览器链接点击并回到聊天、邮箱 WebKit 表单输入及提交、浅/深色账号滚动与进入会话、气泡/顶栏、聚焦键盘/输入/发送状态和回复、附件网格及取消均执行完成。重新运行仓库截图校验脚本确认 20 个指定页面齐全，实际导出 23 张有效 PNG；另已查看邮箱输入/键盘、深色聊天键盘、浅色附件网格截图。设备产物 `hark-unsigned-ios15` / `17004990665` 已下载并核对 ZIP 摘要，包含 `hark-ios15-unsigned.ipa`，绑定同一 SHA。以上为模拟器夹具与设备构建证据，不代表真实 Hark 登录/接口或 iOS 15.1.1 真机验收。

本轮只修附件批量导入原子性，按 UI 规范 §4.6 保留现有草稿：

- 新选择先检查现有加新增的总数，再在后台逐个有界读取、暂存并校验非空和合计 20 MiB，全部成功后在主线程一次追加；任一文件超限、为空或读取失败时整批不添加，旧附件及文字保留。现有单文件 security-scoped / 256 KiB 分块读取保留。
- 读取期间禁用添加、各附件移除及发送，附件条显示“读取中…”；移除处理和导入入口同时拒绝迟到动作/重复导入，结束后恢复操作。照片导入也共用这段状态锁及限制验证；大图解码内存优化留待后续独立任务。
- 新增 5 项 `AttachmentImportTests`：真实临时文件覆盖恰好 3 个/20 MiB、超数量时不读文件、第二文件超限/空/读取失败；真实聊天控制器保持读取未完成，验证禁用移除和重复导入、失败保留草稿及恢复操作，并验证整批追加和数量超限后不留下部分新增。不读取真实账号、钥匙串或 Hark 网络。

本地 `git diff --check` 与所有附件变更入口/发送恢复路径自查通过。本环境无 Swift/Xcode，新增 XCTest、完整 Simulator UI 及设备 IPA 须等待本轮新 SHA 的独立 CI；不能沿用上一轮成功结论。提交后按远端直接父提交核验、deploy key SSH 非强制快进推 main，等待全绿且截图/IPA 产物齐全才进入 OAuth 429 溢出修复。

## 2026-12-16 · 附件设备 runner 取消与 UI 整改优先级

附件提交 `fffced2c4910f86b65903e1c54bb50bb32e50534` 已核对远端为直接父提交 `9c4e6f6` 后，经 deploy key SSH 443 普通快进推 main，推送后 SHA 一致。[CI 49810394774](https://github.com/doimty/hark-stack/actions/runs/49810394774) 的 UIKit 单元测试（含新增 5 项附件回归）成功，两个 XCUITest 0 失败；已下载截图产物 `17007931560`（23,513,745 字节），ZIP 摘要与 GitHub 一致，重新运行 gate 验证 20 个指定页面、实际导出 23 张 PNG。设备 job `153482913293` 于 14:21 UTC 后终态 `cancelled`，steps 为空，注释明确为 hosted runner 多次分配失败/macOS arm64 容量不足，另有 internal server error；未构建 IPA，本轮尚未完整验收。仅追加此记录重新触发完整 CI，不修改附件实现或工作流，不以排队时长或观察进程丢失为重试依据。

Yahel 22:11 CST 真机反馈更新最高优先级：当前 CI 收尾后暂停 OAuth 等其它自进化，先统一 UIKit 的间距、字号、图标、头像、触控区/可见尺寸、圆角与顶/底栏 token，按 Telegram 固定源码及此前参考图校准顶栏玻璃层次、气泡/日期/状态、输入/停止按钮和失败横幅；源码参数及适配依据写入文档。旧版顶栏胶囊不可原样恢复。新 UI 要先取得模拟器截图验证再推送；当前 Linux 无 Xcode/Simulator，既有 Actions 需远端代码才能运行，正在核对可用执行路径，尚未推送任何 UI 整改。模拟器证据不代替 iOS 15.1.1 真机验收。

恢复提交 `528c8aa24e50dfe4fd9e52bb4e6328651817c13e` 已由直接父提交 `fffced2` 经 SSH 非强制快进推 main，推送后远端一致。[CI 49819424199](https://github.com/doimty/hark-stack/actions/runs/49819424199) 于 14:41 UTC 后终态取消：测试 job `153497434951` 没有 steps，注释为 runner 多次分配失败及 internal server error；UI `153508917103`、IPA `153508918899` 跳过，产物为空。本条仅记录容量取消再触发收尾 CI。UI token 草稿尚未提交/推送，不混入本次 docs-only 重试；继续遵守新 UI 先模拟器截图验证后推送的要求。

## 2026-12-16 · 附件完整 CI 收尾与 UI 统一尺寸预览

恢复提交 `4bb870db27c51f2ca7acbad0f0475eea64551d64` 已从直接父提交 `528c8aa` 经 deploy key SSH 普通快进推 main。恢复后再次通过 SSH 核对远端 main 一致。[CI 49823704374](https://github.com/doimty/hark-stack/actions/runs/49823704374) 于 15:10 UTC 前三个 job 全部成功：单元测试 `153512788793`、Simulator UI `153515609362`、设备 IPA `153523783355`；本轮没有重复触发。UI 日志为 2 tests / 0 failures，下载产物 `17012663189`（22,909,672 字节），ZIP SHA256 `cc30d8d99436a75cf0ac639ab9132968672db3b577d0545256ce5393b8d02609` 与 GitHub 一致；用该基线提交的 gate 验证 20 指定页面/23 PNG。设备产物 `17013183522` 已下载，745,636 字节、ZIP SHA256 `48f8c8f49ca0c5c99f19c1febda31a2b87180aaa896d3441451558f107f3a33f` 一致，内含 `hark-ios15-unsigned.ipa`，Info.plist MinimumOSVersion=15.0。附件批量原子性这一轮至此完整收尾，暂停 OAuth 等其它自进化。

本轮只处理 Yahel 的 UI 尺寸反馈。统一尺寸表、固定 Telegram 源码行号及 Hark 适配差异见 [UIKit scale](uikit-scale.md)。所有 UIKit 页面主要间距/字号/图标/圆角/触控/布局尺寸统一引用 Theme；邮箱 HTML 也从同一 token 插值。顶栏使用一致薄材质与描边，头像 28、导航图形 18、17/13 标题，右侧搜索/头像共用一组；保留系统 back item。气泡正文 16、最大宽 .68/340、6/11 inset、11pt 同行时间/13×11 勾，日期 22×13；停止与发送共享蓝色 33pt 圆盘/44pt 槽；输入框多行圆角封顶 16.5。聊天错误提示改为独立 header row 推挤 table，可关闭后归还空间，横幅 13pt 文本/16pt 图形/44pt 关闭槽。不是原样恢复旧版顶栏。

新增真实 UIKit 几何回归与 XCUITest 生成中/停止、同步 HTTP 503 横幅/关闭、账号信息 push/back 截图；原 20 页面门槛保留并扩为 30，失败依然上传证据。生成中与同步失败通过 Debug Simulator 的网络 fixture 触发真实 ChatService/控制器路径，不伪造生产布局状态。此前 Telegram 图片未随恢复上下文附上，当前磁盘未找到，不声称已复看旧图；固定源码已实际取得并按参数校准。

交付路径：Linux 无 Xcode/Simulator，先提交/普通 SSH 推独立 `feat/ui-scale-preview` 跑 Actions；main 保持 `4bb870d`。预览全部成功后下载 artifact、核摘要、逐张目视关键界面比例/遮挡/留白，必要时继续修预览；截图合格后才快进 main 并等待完整 main CI。当前仅本地草稿和静态检查，尚未执行新 UI 的模拟点击/目视验收，也未进行 iOS 15.1.1 真机验收。

预览首轮补记：UI 草稿 `028fc82757e0597db997ea32342e0b5dc592980f` 已核对 main 为其直接父提交 `4bb870d`、新预览 ref 不存在后，经 deploy key SSH 普通推 `feat/ui-scale-preview`，推后 SHA 一致；未推 main。[CI 49832076665](https://github.com/doimty/hark-stack/actions/runs/49832076665) 单元测试（含 2 项 ChatScale 与新增尾随换行回归）成功；UI job 实际执行，3 tests / 2 failures，IPA skipped。已完整下载失败产物 `17019026648`，285,334,290 字节，SHA256 `032e18ecf025ac21fd87c4d874b9809ebcee6c424c62493ddec3381ea5b3748f` 与 GitHub 一致。Xcode/Simulator 启动准备约 12 分钟，实际三个 UI tests 约 209 秒，并非持续生成导致无限等待。

失败证据明确：账号信息已成功 push，原生 back 在 hierarchy 中 label=`返回`，UIKit 未把前一页 UIBarButtonItem 的 identifier 传给原生返回按钮，导致测试找不到 `info.back`；改查该导航栏明确的原生无障碍标题，保留边缘返回。同步失败横幅已真实出现，hierarchy 高 44、table 紧接其下，日期在 table 内；测试却以无容差 `>=44` 比较得到 `43.999999999999986` 误失败，改为半点容差，不改变生产横幅大小/避让断言。生成中的流式文本、44×45 停止槽及真实停止点击通过并已有截图；Google/Apple/邮箱整组通过。浅/深色完整 30 页面和视觉验收仍待下一轮，不能称新 UI 通过。

预览容量取消补记：修复提交 `f896436340d8309a7834e931c01941e84d630780` 已核对预览远端为直接父提交 `028fc82` 后，经 deploy key SSH 普通快进推 `feat/ui-scale-preview`，main 保持 `4bb870d`。[CI 49839827692](https://github.com/doimty/hark-stack/actions/runs/49839827692) 于 16:14 UTC 后确认终态：测试 job `153570150820` 排队约 15 分钟后 cancelled，steps 为空；注释明确为 hosted runner 多次分配失败、internal server error 及 macOS arm64 容量不足。UI `153582198992`、IPA `153582201052` 均 skipped，artifacts 为空。本轮未执行新测试，不代表前轮修复通过或失败；没有因轮询超时、换机消息或排队时长另开运行。依既有授权仅提交本段记录重触发预览完整 CI，仍不推 main。首轮 hierarchy 还发现标题按钮被 UIKit 压到约 34pt 高，后续将独立修正其实际 fitting size 并验证；该未完成修复留在工作区，不混入本次 docs-only 重试。截图视觉验收与 iOS 15.1.1 真机验收均未完成。

第二次预览容量取消：docs-only 恢复提交 `a668f6973936461439395f23493f00ef151a031f` 已核对直接父提交后普通快进推预览分支。公开 Actions 列表和 REST 最初延迟未出现运行，之后从该提交的 checks 页面找到并核对 [CI 49843741704](https://github.com/doimty/hark-stack/actions/runs/49843741704)，未因短暂查询不到而重复推送。16:31 UTC 后测试 job `153583979330` cancelled，steps 为空，注释仍为 hosted runner 分配失败/internal server error/macOS arm64 容量不足；UI `153595815982`、IPA `153595817161` skipped，artifacts 为空。仅追加这份终态记录再次触发，待完整 CI；本地标题 fitting-size 修复及其回归、遗漏的邮箱 CSS/tab token 引用、各页面截图配套 hierarchy 保留未提交，不混入容量重试。首轮生成中截图独立按像素量出蓝色圆盘 99×99px，即该 3× 模拟器的 33×33pt；此测量证明可见尺寸，不能替代目视验收。当前图片查看工具只呈现占位，尚无法形成可信逐张视觉结论，故新 UI 继续停留预览分支，不推 main。

第三次预览容量取消：docs-only 提交 `7575f92dbb84054e45a09c0f234b204566f1d604` 已核对预览直接父提交为 `a668f69` 后普通 SSH 快进推送，main 仍 `4bb870d`。[CI 49847633321](https://github.com/doimty/hark-stack/actions/runs/49847633321) 于 16:49 UTC 后终态：测试 `153597857784` cancelled、无 steps，注释为 hosted runner 多次分配失败/internal server error/macOS arm64 容量不足，UI `153609655221`、IPA `153609655308` skipped，产物为空。期间本地观察进程退出 143，已复查远端仍排队后继续观察原 run，没有把观察进程退出当 CI 失败。依授权仅记录终态再触发预览；本地未提交 UI 补充修复已保存于工作区，另存无凭据恢复补丁 `/home/hatch/.cache/hark-ui-preview-wip.patch`（SHA256 `50ef02617e8bf812636715922b7d60af6d7ca8a689659d0cc4880119611c3938`），包含标题真实 fitting size、紧凑导航栏 32/28 高度、导航布局回归、遗漏 token 及逐截图 hierarchy。该补充尚未编译/截图验收，不混入 docs-only 恢复，主线继续等待预览证据。

第四次预览容量取消：第三次取消记录已提交为 `95ce1df13d0b8023a9e3e5862e13d743dd315dc0`，核对预览远端为直接父 `7575f92`、main 为 `4bb870d` 后，经 deploy key SSH 普通快进推预览，推后 SHA 一致。由提交 checks 页找到并绑定 [CI 49853682378](https://github.com/doimty/hark-stack/actions/runs/49853682378)；17:10 UTC 左右环境再次重启，`/tmp` 工具丢失，已从持久无凭据副本恢复并继续观察同一 run，未重复触发。17:17 UTC 后确认测试 `153619561645` cancelled、无 steps，注释为 hosted runner 分配失败/internal server error/macOS arm64 容量不足；UI `153631339029`、IPA `153631338933` skipped，产物为空。依授权仅追加文档记录再次恢复预览，不修改工作流，不声称新测试执行成功。

本地补充自查：标题 fitting-size 修复及回归保留；另补紧凑返回按钮背景 28pt（竖屏 40pt）、随颜色 trait 重新解析，并把回归的 trait override 从聊天子页移到整个导航控制器的父容器，覆盖 regular→compact→regular 和短/长标题。这样导航栏和内容使用相同 size class，避免仅子页 compact 的伪横屏条件。`git diff --check` 通过，Linux 没有 Xcode，尚未编译/运行。7 个 UI/规范文件另存 `/home/hatch/.cache/hark-ui-preview-wip-compact.patch`（30,009 字节，SHA256 `da1e19c5d1dcf05ccacfc05bcadb42949d885e3c5ca352a69579116822b30ef6`）；旧补丁保留。本地图片查看仍只返回占位，无法确认逐张视觉合格，主线继续等待预览证据与实际目视。

第五次预览容量取消：docs-only 提交 `215a5b492142deddd5fbcf8c1d7db72b4dedf981` 已核对直接父 `95ce1df` 后普通快进推预览，main 仍 `4bb870d`。[CI 49857592691](https://github.com/doimty/hark-stack/actions/runs/49857592691) 单元测试 `153633395219` 于 17:23 UTC 成功，UI `153636337272` 等待 runner 后在 17:38 UTC 终态 cancelled、steps 为空，注释明确 hosted runner 分配失败/internal server error/macOS arm64 容量不足；IPA `153647737426` skipped，产物为空。没有执行 UI，不把单测成功算作完整预览通过；本提交仅恢复完整预览 CI。

本地标题补充继续完善但尚未提交：导航几何回归现在明确取标题 stack 的主标题，检查短/长文本 frame 留在按钮内，避免误改 UIButton 内部 label；XCUITest 新增浅/深色真实账号长备注 fixture，验证标题 184×44pt、与搜索不相交且头像/搜索可点击并截图，保留原 30 图而将下一轮门槛扩为 32；工作流仅对应 step 名称更新，runner/超时/执行顺序不变。已确认 Info.plist 只支持竖屏，compact 几何回归不代表真实旋转/横屏验收，未扩大方向支持。最新 10 个 UI/规范/截图门槛文件恢复补丁 `/home/hatch/.cache/hark-ui-preview-wip-title.patch`（34,100 字节、SHA256 `c8bc319490a7a3dac0a9877977e15608ad9f266758fb961bf75306047e2fdde0`），前两版仍保留。`git diff --check` 与 gate Python 语法通过，Swift/XCUITest 尚待下一轮独立 CI；图片仍未能形成可信目视结论，不放行 main。

第六次预览容量取消：docs-only 提交 `120a8df3b71b36890128da8f60cc6e511b54f9aa` 已通过 SSH 再次核对为预览远端 HEAD，main 仍为 `4bb870d`。恢复目标后继续观察原 [CI 49862061501](https://github.com/doimty/hark-stack/actions/runs/49862061501)，没有因暂停/恢复或排队时长另开运行。18:06 UTC 经公开 REST 与 Actions 页面交叉核对：run 为 completed/failure、attempt 1；单元测试 `153649242892` success，UI `153656828154` 于 18:05:37 UTC cancelled，`runner_id=0`、runner 名为空、steps 为空；注释明确 hosted runner 多次分配失败、internal server error 及 macOS arm64 容量不足。IPA `153667924074` skipped，artifacts 为空。依授权仅追加本段记录恢复完整预览 CI，不修改 runner/workflow，也不把单测成功当作完整 UI 验收。

本地 10 个未提交 UI/测试/规范文件与恢复补丁已逐项核对，没有丢失；继续独立保留，不混入本次 docs-only 提交。固定 Telegram 源码复核还发现文档引用需修正：末行状态参数实际在 `ChatMessageTextBubbleContentNode` L676–686，列表普通头像上限在 `ChatListItem` L2321 为 60，L3848 的 54 用于 inline navigation 过渡；Hark 列表 54 是紧凑适配。修正文档及 Theme 注释随下一轮标题补充一起验收。图片工具仍未呈现可辨认图像，尚不能确认逐张目视合格，不放行 main；尚未执行 iOS 15.1.1 真机验收。

第七次预览容量取消：docs-only 恢复提交 `dbba214ca6882b6a9a7a8981a9829c441947f461` 已核对预览远端为直接父 `120a8df`、main 为 `4bb870d` 后，经 deploy key SSH 普通快进推预览，推后完整 SHA 一致。由提交 checks 页发现并核对 [CI 49867744513](https://github.com/doimty/hark-stack/actions/runs/49867744513)；18:23 UTC 已确认 run completed/failure、attempt 1，单测 `153669396879` 于 18:22:35 UTC cancelled、`runner_id=0`、steps 为空，注释为 hosted runner 多次分配失败/internal server error/macOS arm64 容量不足。UI `153680798372`、IPA `153680800000` skipped，产物为空。本轮未执行代码，仅记录终态再次恢复完整预览。UI 修改不混入重触发；main 继续等待截图视觉验收。最新本地 UI/源码引用校正补丁另存 `/home/hatch/.cache/hark-ui-preview-wip-title-source-audit.patch`（39,065 字节，SHA256 `84278ca690c5fd5acfc44f24b728cb844bcfd166b7d00672861205f72158dd50`），旧补丁和两份 quick 文件均保留。

第八次预览容量取消：`1be3ffb63a1fc3cb456686d11ddbc04634b525dc` 已核对预览直接父为 `dbba214` 后普通 SSH 快进推送，远端 main 仍 `4bb870d`。[CI 49871341377](https://github.com/doimty/hark-stack/actions/runs/49871341377) 于 18:40 UTC 经 REST 与 Actions 页面交叉确认 completed/failure、attempt 1：单测 `153682054013` 于 18:39:18 UTC cancelled、`runner_id=0`、steps 为空，注释明确 hosted runner 多次分配失败/internal server error/macOS arm64 容量不足；UI `153693199896`、IPA `153693201943` skipped，artifacts 为空。仅记录本次终态再次恢复预览，不改 runner、不降低门槛，也不把查询超时当失败。本地长标题回归已补真实点击搜索/取消、头像进入信息页/返回，仍未提交或编译执行；10 个 UI 文件另存 `/home/hatch/.cache/hark-ui-preview-wip-title-controls.patch`（39,599 字节，SHA256 `d1ee1d9508e87e816fef9089ccbfe6b6fefd4faf855680689307993d91fa3410`），旧补丁继续保留。

第九次预览容量取消：docs-only 提交 `372588892041b7474bb8e7c1862ea62806ae1087` 已核对直接父 `1be3ffb` 后经 deploy key SSH 普通快进推预览，推后 SHA 一致，main 仍为 `4bb870d`。[CI 49874922353](https://github.com/doimty/hark-stack/actions/runs/49874922353) 于 18:57 UTC 经 REST 与页面交叉确认 completed/failure、attempt 1：单测 `153694833141` 在 18:56:32 UTC cancelled，`runner_id=0`、steps 为空，注释为 hosted runner 多次分配失败/internal server error/macOS arm64 容量不足；UI `153705898391`、IPA `153705898710` skipped，artifacts 为空。未执行测试或构建，仅记录终态恢复完整预览；不更改 runner/workflow，不把短暂查询超时当重触发理由。未提交 UI 修复及两份 quick 文件继续保留，新 UI 尚未获得完整截图验收，不放行 main，未做 iOS 15.1.1 真机验证。

第十次预览容量取消：第九次取消记录已提交为 `e2890efaa892c073d154111c068b7d5bbaf931f6`，核对预览远端为直接父 `3725888`、main 为 `4bb870d` 后，经 deploy key SSH 普通快进推预览，推后完整 SHA 一致。[CI 49879941468](https://github.com/doimty/hark-stack/actions/runs/49879941468) 的单元测试 `153712511251`、UI `153716009828` 均已实际执行并成功。已下载截图产物 `17040435881`，38,263,289 字节、SHA256 `a37c47df05aac76c6f402d1883091b2f604aa0aedffd2adf2980f71d9683d62c` 与 GitHub 一致；日志为 3 tests / 0 failures，用该提交的 gate 重新确认 30 指定页面、34 PNG。原生返回与横幅半点容差修复通过。19:40 UTC 后设备 IPA `153727504459` 终态 cancelled，steps 为空，页面注释明确 hosted runner 多次分配失败/internal server error/macOS arm64 容量不足；run 为 completed/failure、attempt 1，没有 IPA。jobs REST 已限流，取消原因以该 job 的公开页面注释及空 steps 交叉确认，不把查询失败当 CI 失败。依授权仅提交这条终态记录恢复完整预览，不修改 runner/workflow。环境替换后 `/tmp` 工具已从持久无凭据副本恢复，10 个 UI WIP 与补丁摘要完全一致，运行期间继续观察同一 run，没有提前重触发。新截图查看仍只呈现占位，逐张视觉合格尚未确认，新 UI 不推 main，iOS 15.1.1 真机未验。

第十一次预览容量取消：docs-only 提交 `feb75ea96b24d36fd8dc16822ac1fa319c59216d` 对应 [CI 49887790989](https://github.com/doimty/hark-stack/actions/runs/49887790989)，原观察进程在 19:58 UTC 记录三个 job 全部终态，20:00 UTC 重新读取同一 run 与单测 job 公开页面交叉确认：单测 `153740298184` cancelled、steps 为空，注释明确 hosted runner 多次分配失败、internal server error 及 macOS arm64 容量不足；UI `153751387577`、IPA `153751398636` skipped，artifacts 为空。本轮没有执行测试或构建，仅按既有授权追加终态记录重新触发完整预览；不改 runner/workflow，不因排队时长或观察进程结束重复触发。10 个 UI WIP 与持久恢复补丁逐字节相同（39,599 字节、SHA256 `d1ee1d9508e87e816fef9089ccbfe6b6fefd4faf855680689307993d91fa3410`），保留独立提交验收；两份 quick 文件未动。main 仍等待完整预览及可辨认截图的逐张视觉验收，未做 iOS 15.1.1 真机验证。

## 2026-12-16 · UI 预览完整 CI 与导航标题 fitting size

容量恢复提交 `1d24199cd547735ab7565179e057061c4c910325` 已核对预览远端为直接父 `feb75ea`、main 为 `4bb870d` 后，经 deploy key SSH 普通快进推 `feat/ui-scale-preview`，推后 SHA 一致。[CI 49891688663](https://github.com/doimty/hark-stack/actions/runs/49891688663) 在 20:43 UTC 前三个 job 全部成功：单测 `153754058542`、UI `153764193164`、IPA `153782516078`。观察进程中途退出 143 时重新读取同一 run 并继续观察，未提前重触发。

- UI 日志为 3 tests / 0 failures；下载截图产物 `17046442449`，38,690,493 字节，SHA256 `06c4bf9adbf0d6d0cc9f0866c8481421d1c4b4825c1191cf88244813b5cdba36` 与 GitHub 一致。用本轮提交里的原始 gate 重新验证 30 指定页面、34 PNG，设备为 iPhone 16 Pro Max Simulator。原图索引及图集保存在仓库外 `/home/hatch/.cache/hark-ci-evidence/49891688663/`。
- 设备产物 `17047925516` 已下载，766,878 字节，ZIP SHA256 `72dcaba49975e73b4b27aed72405462e72b736f621dc0018633817f23cf2b627` 一致；内含 `hark-ios15-unsigned.ipa`，独立读取 Info.plist 的 MinimumOSVersion=15.0、Mach-O arm64 / LC_BUILD_VERSION iOS minos=15.0.0，CI 的整个设备下限检查与上传均成功。未进行 iOS 15.1.1 真机验收。

本轮只补 UI 尺寸闭环，不进入其它自进化项。连续几轮实际导出的 hierarchy 均显示原标题按钮被 UIKit 压到约 119.3×34pt；设置初始 frame 不足以保证导航栏实际 fitting size。新增 `NavigationTitleButton` 显式 intrinsic size / `sizeThatFits`，首选宽 184pt（紧凑 120、最小 96）、竖屏高 44/玻璃 40，受限空间为 32/28；尺寸变更时失效 intrinsic size。右侧搜索/头像组与原生返回背景同高，trait 变化时重新解析动态色；不依赖在布局回调中强写 titleView 宽度。

真实导航控制器、UIWindow 和父容器的几何回归覆盖 320/390/844pt、regular→compact→regular、短/长标题、文字在按钮内、标题不与搜索相交及原生返回背景。Info.plist 仍仅竖屏，该 compact 回归不代表旋转/横屏验收。XCUITest 保留原 30 页，新增浅/深色长账号备注、184×44pt 标题断言、实际点击搜索/取消和头像/原生返回；每张截图同时附 hierarchy，下一轮 gate 为 32 页。遗漏的 tab 图形/文字、邮箱 CSS 和设置页 SF Symbol 均接入现有 Theme token；工作流仅对应截图数量改 step 标题，runner、超时、顺序未改。

本地媒体库中已用 OCR 定位到三张 NAGRAM 参考页（聊天、列表、附件）和两张此次 Hark 反馈原图，尺寸及完整摘要写入 [UIKit scale](uikit-scale.md)，不把历史聊天内容写入仓库；修正了 TG 列表普通头像 60 与导航过渡 54、末行状态参数行号的来源说明。图片查看工具目前仍只呈现占位，没有完成可辨认图片的逐张目视核对；OCR、hierarchy、测试绿均不作为视觉验收。新 UI 继续只在预览分支，main 不放行。

验证：`git diff --check`、Python/shell 语法通过；确认 32 图清单唯一且完整保留原 30 页，仅增长标题浅/深两页。Linux 无 Xcode，新增 Swift/UI 回归尚未执行；待本提交的完整预览 CI、截图原图和 IPA。11 个 UI 文件的提交前恢复补丁 `/home/hatch/.cache/hark-ui-preview-wip-title-reference-settings.patch`（41,999 字节，SHA256 `9a06089dd4f5cebadf8a71aab8e82377efa0eaa9e0aabd0705e03cff3054c656`），旧补丁和两份 quick 文件均保留。提交后仍须核对远端直接父，再经 deploy key SSH 非强制快进推预览；完整 CI 通过及实际逐张视觉合格后才快进 main，并等待 main 独立 CI。

## 2026-12-16 · 标题修复首轮实际失败与单测取证

标题 fitting-size 提交 `d7ea069460901c3862184042688bb3768e6877f0` 已核对预览直接父为 `1d24199`、main 为 `4bb870d` 后，经 deploy key SSH 普通快进推预览，推后 SHA 一致。[CI 49900701686](https://github.com/doimty/hark-stack/actions/runs/49900701686) 于 21:04 UTC 确认终态：单测 `153786548854` 实际取得 runner，checkout、xcodegen 安装及项目生成成功；Simulator 测试步骤从 20:50:44 执行至 21:03:26 UTC，以 exit code 65 失败。UI `153799686086`、IPA `153799686230` skipped，artifacts 为空。这不是 runner 排队取消，不做 docs-only 容量重试，不把上轮 30 图成功套用到新增 Swift/32 图。

公开 job/check 页面和步骤状态已保存于仓库外 `/home/hatch/.cache/hark-ci-evidence/49900701686/`。页面只有 exit 65，详细步骤日志接口返回 404；未登录 REST API 此时限流至 21:30 UTC，尚未获得具体断言或崩溃证据。本轮唯一改动为补足单测取证：原 `xcodebuild test` 保留相同 simulator、部署目标与测试集合，增加显式 xcresult 路径及合并 stdout/stderr 的日志，测试步骤仍用 `set -euo pipefail` 保留失败状态；增加 `always()` 上传 `hark-unit-test-evidence`，成功或失败均可下载日志和原始结果后定位。runner、超时、三 job 依赖及 32 页截图门槛不变。先从下一轮真实证据修失败，再继续 UI/IPA 和视觉验收，不凭 exit 65 猜测修改布局。

本地 `git diff --check`、工作流 YAML 解析及内嵌 shell 语法检查通过；Linux 无 Xcode，本轮取证路径须由预览 CI 实际验证。图片查看仍未呈现可辨认像素，逐张视觉验收未完成，main 仍为 `4bb870d`；iOS 15.1.1 真机未验。两个未跟踪 quick 文件保留。本轮提交后继续核对远端直接父、普通快进推预览并观察同一新 run。

## 2026-12-16 · 导航布局回归宿主加载修复

取证提交 `0aa5c014c155cbf4b1559d70507649c5aaa30ec6` 已核对预览直接父为 `d7ea069` 后普通 SSH 快进推送，main 保持 `4bb870d`。[CI 49905223725](https://github.com/doimty/hark-stack/actions/runs/49905223725) 单测 `153803044506` 实际执行失败；新增上传步骤成功，产物 `hark-unit-test-evidence` / `17049291507` 已下载，58,529,334 字节，SHA256 `20c9198613985db97e4b4f50a750af1e5b4379b0f2073576ab3a561cb59c539e` 与 GitHub 页面一致，包内保留完整日志和原始 xcresult。UI `153807675533`、IPA `153807677855` skipped，没有截图/IPA。

日志明确编译成功、共 95 tests / 1 failure；唯一失败为 `ChatScaleLayoutTests.swift:48` 的 `XCTUnwrap`：`navigationItem.titleView` 尚为 nil。该回归在离屏导航 push 和设置窗口 root 后立即读取导航项，控制器尚未执行 `viewDidLoad/setupNav`，并非测到了错误尺寸。其余 94 项，包括气泡几何、停止按钮圆盘、多行输入及横幅推挤回归均通过，但不构成完整 UI 验收。

本轮仅修这一个回归宿主：显式 `chat.loadViewIfNeeded()` 构造生产导航项，展示测试窗口后执行真实 window/host/navigation 初次布局，再读取 titleView。320/390/844pt、regular→compact→regular、短/长标题、文字留在按钮内、标题不与搜索相交、返回背景尺寸等断言全部保留，不改生产布局或截图门槛。本地 `git diff --check` 通过；Linux 无 UIKit/Xcode，需新 SHA 的预览 CI 执行所有断言和 32 页 XCUITest。main 仍等待完整预览和实际逐张视觉核对；没有执行 iOS 15.1.1 真机验收。

## 2026-12-16 · 标题实际宽度约束

宿主加载修复 `9af42d5846ed14c0b052021715cb9db0899d67e6` 已核对直接父 `0aa5c01` 后普通 SSH 快进推预览，main 仍 `4bb870d`。[CI 49907880200](https://github.com/doimty/hark-stack/actions/runs/49907880200) 单测 `153812606988` 实际执行失败，取证上传成功；UI `153820964736`、IPA `153820966216` skipped。本轮 artifact `17051436979` 已下载，74,772,412 字节，SHA256 `f4e6179814607aa283375386625820ec4748dabb90e972699def6948eb885d15` 与 GitHub 一致。完整日志保存在仓库外 `/home/hatch/.cache/hark-ci-evidence/49907880200/`。

宿主修复后，95 个用例只有导航几何这个用例失败，其中 7 条断言精确显示标题宽度超标：窄屏测得 160pt 而首选 156pt，长标题在普通导航行测得 230pt、compact 下 456.33pt，超过 184/120pt。该回归的高度、玻璃、文字在按钮内、返回背景和标题/搜索不相交检查均未失败；其余 94 项通过。这说明 `intrinsicContentSize/sizeThatFits` 只处理了部分 fitting 路径，UILabel 的压缩阻力仍会在导航栏 Auto Layout fitting 时撑宽标题。不能按 runner 容量或仅测试宿主问题处理。

本轮只修生产标题宽度：在既有高度约束旁增加明确宽度约束，初值使用 `Theme.Layout.Navigation.titleWidth`，每次布局与按钮首选宽度一起更新为现有可用空间计算结果；不增加一次性尺寸、不强写 frame、不放松任何测试断言。窄屏仍按 96…184pt 收缩，compact 仍首选 120pt；长文字由既有截断策略留在胶囊内。Token 表同步说明实际约束。`git diff --check` 通过；Linux 无 Xcode，需新一轮全部单测、32 页 UI/截图产物及 IPA 后再形成验收结论。逐张视觉核对仍未完成，新 UI 不放行 main；未做 iOS 15.1.1 真机验收。

## 2026-12-16 · 导航宽度回归通过，UI runner 容量取消后恢复

宽度约束提交 `6104000d57af6cfd76f78eb8426832e9b5775b0d` 已推预览，21:44 UTC 通过 deploy key SSH 443 再次核对本地与远端 `feat/ui-scale-preview` 完整 SHA 一致；远端 main 仍为 `4bb870db27c51f2ca7acbad0f0475eea64551d64`。继续观察原 [CI 49911212542](https://github.com/doimty/hark-stack/actions/runs/49911212542)，没有因换机、恢复或排队时长另开运行。

单测 job `153824632643` 已成功；证据产物 `17052286463` 已下载，230,880 字节、ZIP SHA256 `a291122a280f833e2e549804b63471f3d3d1866e30a2b82ee00d63d6415136cf` 与 GitHub 一致。完整日志明确为 95 tests / 0 failures，`testNativeNavigationKeepsTitleHitAreaAndGlassSize` 通过，包括窄屏、长标题及 regular→compact→regular 的原有全部断言；另外两项停止/发送圆盘、输入栏与横幅几何回归也通过。原始 ZIP、日志及独立摘要保存在仓库外 `/home/hatch/.cache/hark-ci-evidence/49911212542/`。

21:48 UTC REST 与公开 Actions 页面交叉核对时，UI job `153827128088` 仍为 queued、无已执行步骤，IPA 等待其结果；这不是终态取消，不触发新 CI。32 页 XCUITest、截图导出及设备 IPA 仍待验证。重新尝试直接查看历史参考 JPEG、原始模拟器 PNG 及 430px 复核缩略图，图片工具均只返回占位，未得到可辨认图像；因此不能形成实际逐张视觉验收结论，不以几何/像素测量或测试绿替代，不放行 main。未执行 iOS 15.1.1 真机验收，两份 quick 文件保留。

21:57 UTC 终态复核：run completed/failure、attempt 1；UI job 在 21:56:46 UTC cancelled、`runner_id=0`、runner 名为空、steps 为空，公开 job 注释明确 hosted runner 多次分配失败/internal server error/macOS arm64 容量不足。IPA `153837673210` skipped；只有已核对的单测 artifact，没有新截图/IPA。单元测试实际成功和 UI 未执行分别记录，不把这轮称为完整预览通过。依既有授权仅提交本次进度文档，核对预览远端为直接父 `6104000` 后普通 SSH 快进推预览以恢复完整 CI；main 保持等待，runner/workflow 与生产代码不变。终态 run/jobs JSON 和原始公开页面已存到同一证据目录。

恢复提交 `509b4ddd8690950c3515b7b2c77d43c858b0f514` 已核对预览直接父 `6104000` 后普通 SSH 快进推送，推后 SHA 一致。[CI 49915269202](https://github.com/doimty/hark-stack/actions/runs/49915269202) 的单测 `153839153607` 再次成功：下载产物 `17054305517`，230,263 字节、SHA256 `74a71b734fa382018375cd5c35381f3559e40e0aca8d9dfec01f8bea8be6d160` 一致，日志为 95 tests / 0 failures，导航几何回归全部保留并通过。22:20 UTC REST 和页面交叉确认 run completed/failure、attempt 1；UI `153842789055` 在 22:19:15 UTC cancelled、`runner_id=0`、steps 为空，注释明确 hosted runner 多次分配失败/internal server error/macOS arm64 容量不足；IPA `153853218766` skipped，无截图/IPA。仅追加本次终态记录恢复完整预览，不改代码或 workflow、不推 main。证据保存在仓库外 `/home/hatch/.cache/hark-ci-evidence/49915269202/`。额外记录待验收点：现有回归证明 transcript 与 composer 边界不相交，但尚未证明多行输入增长/附件条出现后末条消息完整可见；不能用该几何断言代替截图或真实布局滚动验证。图片工具占位问题与真机未验状态仍未解决。

## 2026-12-16 · 32 页完整预览通过与多行输入验收补充

恢复提交 `99898955c99186b4b4f12d6fbbacbf97d2ac5a57` 已核对预览直接父 `509b4dd` 后经 deploy key SSH 443 普通快进推送，推后完整 SHA 一致。[CI 49919698187](https://github.com/doimty/hark-stack/actions/runs/49919698187) 于 22:36 UTC 前三个 job 全部成功、attempt 1：单测 `153854713417`、UI `153858027501`、设备 IPA `153863239931`。本轮 UI 和设备 job 均实际取得 runner，未重复触发。

- 单测 artifact `17055860522` 已下载，230,957 字节、SHA256 `f330d389653a48d7bfad746f78ec67db3e2a847e509bad3e9125d770039422db` 与 GitHub 一致；日志为 95 tests / 0 failures，导航宽度及全部几何断言通过。
- UI artifact `17057090708` 已下载，41,776,325 字节、SHA256 `30eeee4eb038af1fd0d8ae38663478ca89013c8449d7d1b76e7808170d094b6b` 一致；日志为 3 tests / 0 failures。用该提交原始 gate 重新验证 32 命名页面 / 36 PNG，每页恰有一份 PNG 和对应 hierarchy，均为 iPhone 16 Pro Max Simulator。短/长标题浅深四页的实际 title frame 均为 184×44pt，右侧搜索/头像为 44pt 触控区；同步失败横幅实际高 44，table 从横幅下方开始；生成中停止槽为 44×45pt。原图、配套索引和图集保存在仓库外 `/home/hatch/.cache/hark-ci-evidence/49919698187/`。
- 设备 artifact `17055582088` 已下载，769,547 字节、SHA256 `bc4486875d563a960b697f037bcac81080f2773c882df0d09f5794ceb9641948` 一致，内含 `hark-ios15-unsigned.ipa`；独立读取 Info.plist MinimumOSVersion=15.0、Mach-O arm64 / LC_BUILD_VERSION iOS minos=15.0.0。CI 设备下限检查及上传成功。这是构建验证，不是 iOS 15.1.1 真机验收。

重新打开当前实际聊天原始 PNG，图片工具仍只返回占位，没有得到可辨认像素，实际逐张目视核对未完成；不以 hierarchy 或 CI 绿替代，main 继续保持 `4bb870d`。

本轮只补底栏反馈的一项验收缺口。现有四条消息夹具和几何回归只能证明 table 与 composer 边界不相交，不能证明长记录下输入栏增长后的末条消息仍可见。新增 Debug Simulator 的长记录 fixture（既有消息前追加 24 条），XCUITest 在浅/深色下真实点入会话、呼出键盘、输入六行草稿，等待真实输入栏增长，检查末条文本完整处于 table 可视范围、文本高度未被裁剪、输入栏不超过 132pt 且在键盘上方；新增两张 `chat-multiline-light/dark` 截图及 hierarchy，保留原 32 页，将下一轮门槛扩为 34 页。不预先改变生产滚动行为；实际失败时从日志/截图确定原因再修复。runner、超时、执行顺序不改，workflow 仅修改截图数量说明。

本地 `git diff --check`、截图 gate Python 语法、工作流 YAML 和所有 run 步骤 shell 语法检查通过。Linux 无 Swift/Xcode，新增 Swift/UI 回归尚未执行；待本次预览提交的独立 CI，不能把旧轮成功当作新增回归通过。未提交或删除两份 quick 文件，未做真机验收。

多行输入验证续记：提交 `6a653df5ed36dff7aa6ba77a8b59a28d48ca1187` 已推预览，22:56 UTC 再通过 deploy key SSH 443 核对本地与远端完整 SHA 一致，远端 main 仍为 `4bb870db27c51f2ca7acbad0f0475eea64551d64`。继续原 [CI 49924508174](https://github.com/doimty/hark-stack/actions/runs/49924508174)，观察进程仍在运行，没有重复触发。单测 `153871627066` 实际执行成功；产物 `17057178998` 已下载，232,159 字节、SHA256 `beec3e896ddaa0834757333d5a6e2297413904acc906298a6107e26a79e7956d` 与 GitHub 一致且绑定该 SHA，完整日志为 95 tests / 0 failures，导航几何全部断言保留并通过。23:00 UTC 前 UI `153876563817` 仍 queued、steps 为空、无终态取消，新增的长记录多行输入回归及 34 页截图门槛尚未执行，IPA 等待 UI；不能提前作通过或代码失败结论。证据保存在仓库外 `/home/hatch/.cache/hark-ci-evidence/49924508174/`。再次打开上一轮聊天 PNG 时图片工具仍返回占位和空白后续消息，逐张目视未完成，不放行 main，不以单测或 hierarchy 代替视觉验收。两份 quick 文件保持原摘要，iOS 15.1.1 真机未验。

## 2026-12-16 · 多行输入遮挡复现与底部滚动保持

继续观察同一 [CI 49924508174](https://github.com/doimty/hark-stack/actions/runs/49924508174)，23:15 UTC 已确认 completed/failure、attempt 1：95 项单测成功；UI `153876563817` 实际执行四项测试，原账号/聊天/附件、生成停止/横幅、登录三项通过，新增 `testLongHistoryComposerGrowthKeepsLatestMessageVisible` 在浅色六行输入后的原第 228 行断言失败；设备 IPA `153888903551` skipped。这次是实际行为失败，不做 docs-only 容量重试。

失败 artifact `17058734993` 已下载，173,326,892 字节、SHA256 `b0ec5d3dcb38bc39144075907cee9758c1b7b9a505c80ac43fe36f1bffbfa871` 与 GitHub 一致，绑定 `6a653df`。日志证明输入前末条完整可见、六行文本与输入栏增长检查通过，失败截图 `chat-multiline-light` 的配套 hierarchy 明确：table 为 y=100.3 / h=365.7，底为 466pt；末条文本 y=456 / h=77，底为 533pt；composer 从 466pt 开始，输入框高 132pt。末条有 67pt 处在会话可视范围外，复现了用户所报输入栏遮住末条气泡的问题。浅色断言失败后深色未执行，截图门槛未通过，不能称为完整 UI 验收。原 ZIP、日志、PNG、hierarchy 和 REST 终态保存在仓库外 `/home/hatch/.cache/hark-ci-evidence/49924508174/`；图片工具打开该原始 PNG 仍只返回占位，以上是实际运行及几何证据，不冒称逐张目视。

本轮只修这个输入栏增长问题：文本变更回调先记录消息列表是否在底部且未拖动/惯性滚动或搜索，再更新按钮和输入栏高度、完成真实布局，最后将原本跟随底部的会话保持在末条；浏览历史的位置不强制拉回。滚动 delegate 同时限定为消息列表，避免输入框内部滚动覆盖其底部状态。不增加独立尺寸，不修改既有失败断言、34 页截图门槛、runner 或 workflow。Linux 无 Xcode，须等待此修复提交独立完成单测、原四项 UI、34 页截图检查/产物和设备 IPA，再核对新截图；main 继续等待实际逐张视觉验收后才快进并跑独立 CI，未做 iOS 15.1.1 真机验收。两份未跟踪 quick 文件保留原样。

## 2026-12-16 · 多行输入修复的快照等待取证

底部保持修复 `471d62f40143dfc6206c014fb42f2cf96ef74af4` 已核对预览远端为直接父 `6a653df` 后，经 deploy key SSH 443 普通快进推送，推后完整 SHA 一致。[CI 49931035605](https://github.com/doimty/hark-stack/actions/runs/49931035605) 于 23:49 UTC 终态 failure、attempt 1：单测 `153894328754` 成功，UI `153897762683` 实际 exit 65，IPA `153909189706` skipped。观察期间再次换机导致本地进程与 `/tmp` 消失，先从持久缓存恢复工具，再读取同一远端 run；未因此重触发。恢复后 SSH 再核对预览仍 `471d62f`、main 仍 `4bb870d`，两份 quick 文件摘要未变。

单测 artifact `17060032576` 已下载，231,734 字节、SHA256 `dd21db854d07562e784620b23e534ef6974c37554cde7473ee7af971528508cc` 与 GitHub 一致，日志为 95 tests / 0 failures。UI artifact `17060159579` 已下载，207,150,751 字节、SHA256 `9273868e99ac419e3b11ab1cfa1738a6547d449c45dab06a74cd77f21051356b` 一致且绑定修复 SHA；日志为原三项 UI 通过，长记录测试浅色完整通过、深色在第 228 行等待结果为 timedOut。独立运行原截图 gate 确认 34 命名页 / 39 PNG，并为每页定位到一份对应 hierarchy；截图齐全不抵消测试失败，也没有 IPA。

两张多行输入现场的实际坐标相同：table 从 100.3 到 466pt，末条 cell 从 345 到 454pt，末条文本从 357 到 434pt，输入框 132pt；这次末条完整位于会话区，不能把深色超时直接说成遮挡复现。原可见性谓词每次远程读取 5 个属性（消息 frame 和 table frame 各重复两次，加 isHittable），深色日志中一次观测跨越约 4 秒，接近整个 5 秒等待预算；现场与查询耗时支持等待被快照往返耗尽的可能性，尚须新证据确认。本轮只将两个 frame 各读取一次、可见性等待改为 15 秒，并为每次观测保存耗时、两个完整 frame、isHittable 和布尔结果。保留原所有可见性条件、完整文本高度、132pt 上限、table/composer 和键盘边界断言，另在截图后直接断言末条上下边界与可点击性；不改生产代码或 34 页门槛。Linux 无 Xcode，新测试须独立 CI 验证；main 继续等待完整预览与实际逐张目视，iOS 15.1.1 真机未验。证据和图集位于仓库外 `/home/hatch/.cache/hark-ci-evidence/49931035605/`，图片工具仍只显示占位，未冒称目视。

2026-12-17 00:00 UTC 续核：公开 Actions 页面确认同一 run 的单测成功、UI 失败、IPA 跳过，SSH 确认预览仍为 `471d62f`、main 仍为 `4bb870d`，没有正在执行的旧观察进程或另一次重触发。当前改动通过 `git diff --check`、三个修改文件的 UTF-8 读取与两份 quick 文件摘要检查；两个已下载 artifact 的精确字节数、SHA256 和 head_sha 也已重新验证。Linux 无 Swift/Xcode，本地没有编译或运行此次测试调整。下一步仅提交测试及两份进度/尺寸文档，核对远端预览为直接父后普通 SSH 快进，等该提交的独立完整 CI。

## 2026-12-17 · 多行输入的消息行可点击性取证

测试取证提交 `ce1345216e00f1cde3ca968c0d6018736721d28f` 已从直接父 `471d62f` 经 deploy key SSH 443 普通快进推预览，恢复后再次核对本地与远端 SHA 一致，main 仍为 `4bb870d`。继续同一 [CI 49937460762](https://github.com/doimty/hark-stack/actions/runs/49937460762)，00:20 UTC 经公开页面和 REST 交叉确认 completed/failure、attempt 1：单测 `153916547077` 成功，UI `153919988866` 实际执行失败，IPA `153926599575` skipped；不是 runner 容量取消，没有重复触发。

单测产物 `17063377784` 已下载，231,963 字节、SHA256 `34dbfc6f58e2e9287556d9e23c4477fb3a380aceb1652eaa6066a92a94e49402` 一致，完整日志为 95 tests / 0 failures。UI 产物 `17064332590` 已下载，181,890,408 字节、SHA256 `375a3f80b7ce9c6577d5d77f1dcebcfd466be67bf49d2d7f0c00fa7ab7c9ca25` 与 GitHub REST/页面一致且绑定本提交。原三项 UI 通过；长记录测试浅色的初始和六行输入等待均完成，每次查询约 1.02/1.26 秒，输入后文字 y=357…434、完整 cell y=345…454、table y=100.3…466pt，`hittable=true`。其后截图完成，再次直接查询只读 UITextView 的 `isHittable` 在原第 246 行抛出 `Activation point invalid and no suggested hit points based on element frame`。这个失败发生在已通过的可见性等待之后，不能当成遮挡复现，也不能把上一轮深色等待超时归因为已证实的快照耗时。测试在浅色停止，未执行深色；独立截图 gate 确认缺少 `chat-multiline-dark`，38 PNG 不构成完整 34 页验收。

本轮仅修该回归的观测目标：按真实 table cell identifier 定位末条消息，在 cell 内用明确的 TextView query 读取文字 frame；可点击性改检查 cell 的命中区域，同时在等待和截图后明确要求完整 cell 与完整文字都位于 transcript 上下边界内。继续实际输入六行，保留原文字高度、132pt 输入上限、键盘和 composer 边界、15 秒等待、每次完整观测附件及 34 页截图门槛；不改生产布局、runner 或 workflow。新断言包含时间戳所在的整行，不能由仅一小块可点击内容满足。Linux 无 Xcode，须新 SHA 的独立完整 CI 执行，尚不能说修复通过。

原始 ZIP、REST 终态、完整日志、浅色观测和配套 hierarchy 保存在仓库外 `/home/hatch/.cache/hark-ci-evidence/49937460762/`。图片查看再次只返回占位，实际逐张目视仍未完成；main 不放行，iOS 15.1.1 真机未验。两份 quick 文件继续保留。

## 2026-12-17 · 34 页完整预览通过，等待实际视觉审查

消息行查询提交 `dc929069cec6f49c2d3f0c8b1d91886e4c48e627` 已核对预览远端为直接父 `ce13452` 后，经 deploy key SSH 443 普通快进推送，推后完整 SHA 一致。继续唯一 [CI 49941405143](https://github.com/doimty/hark-stack/actions/runs/49941405143)，00:53 UTC 后经公开 Actions 页面与带去缓存参数的 REST 交叉确认 completed/success、attempt 1；单测 `153930120049`、UI `153934791004`、设备 IPA `153942445080` 均实际执行并成功，所有测试、截图导出、设备下限检查和上传步骤成功。没有因执行时间或本地观察句柄改变重触发。

- 单测 artifact `17064644578`，231,512 字节、ZIP SHA256 `45420e4dcc7842385323ec45c4b0040e93fd68bfbd16f70dc0de4a2a3144060c`；下载后与 GitHub 摘要及 head_sha 一致，完整日志为 **95 tests / 0 failures**，导航宽度、输入栏/横幅及气泡回归通过。
- UI artifact `17065733627`，46,000,598 字节、ZIP SHA256 `f6523c5722b3fcd0e4dd28c41345bf4fd76199e35e85896fde7a5bb41af6986e`；摘要及提交绑定一致，完整日志为 **4 tests / 0 failures**。独立重跑本提交 screenshot gate 确认 **34 命名页面 / 39 PNG**，另核对 34 份一一配套 hierarchy；原生登录/列表/聊天/输入发送/附件、长标题控件点击、真实生成停止/同步 503 横幅关闭、浅深色长记录六行输入均完成。
- 新增长记录观测两色都通过：输入前文字 y=456…533、cell y=444…553、table 底=565pt；六行输入后文字 y=357…434、cell y=345…454、table 底=466pt，`cellHittable=true`，四次查询约 0.83…1.39 秒。截图后整行/文字边界、文字高度、132pt 输入上限、composer 和键盘边界断言均通过。早先 `6a653df` 实际复现的输入栏遮挡已由生产修复及本轮两色长记录回归验证；这不能单独证明整体视觉比例合格。
- 设备 artifact `17067366822`，769,611 字节、ZIP SHA256 `c71090ece8b07ccd062144a19692fd238b0552590706e9ab38c257c7d1f7ff12`；摘要及提交绑定一致，内含 `hark-ios15-unsigned.ipa`，IPA SHA256 `0f32ef21fd5586844342f3a75eb10668619204ff9f434ab29a76416dcce90a16`。独立解包核对 Info.plist MinimumOSVersion=15.0、arm64 Mach-O / LC_BUILD_VERSION platform=iOS / minos=15.0.0，显示名仍为 Hark Stack、未启用文件共享。此项是设备构建验证，**不是 iOS 15.1.1 真机验收**。

原始 ZIP、REST 终态、日志、逐页索引、完整观测与独立校验记录保存在仓库外 `/home/hatch/.cache/hark-ci-evidence/49941405143/`，图集为该目录下 `review.html`。统一 token 与固定 Telegram 参数表仍见 [UIKit scale](uikit-scale.md)；本轮重读引用源码，核对 33pt 按钮背景、17/13 标题、37pt TG 原头像、40/44 输入操作槽、6/42 面板 inset、6/11 气泡 inset、22/13 日期及 20/14 徽标。Hark 的 28pt 顶栏头像、.68/340 气泡宽度是明确记录的适配。五张历史参考/反馈图的原文件与文档 SHA256 也一致。

实际视觉审查仍未完成：再次打开本轮原始 `chat-bubbles-light` PNG，图片工具仍只返回占位，没有可辨认像素；此前 JPEG/缩略图同样无法显示。未声称已逐张看过，不用 gate、hierarchy、OCR 或源码参数代替比例、遮挡、留白的实际目视结论。00:54 UTC 左右再次 SSH 核对预览仍 `dc92906`，main 仍 `4bb870db27c51f2ca7acbad0f0475eea64551d64`；视觉合格前不推进 main，之后还须独立完整 main CI。两份 quick 文件摘要未变。本段仅写入本地进度草稿；不为已成功的代码重复触发 CI，待视觉审查可继续后与最终验收记录一并提交。

01:10 UTC 续核：deploy key SSH 再确认两个远端 SHA 未变，同一 run 公开页面仍为三项作业成功，三份 artifact 及摘要一致；未重复触发。原始聊天 PNG 再次只返回空白占位，工具发现仍无可用替代图像查看器。为实际视觉审查准备了仓库外单文件 `~/.cache/hark-ci-evidence/49941405143/visual-review-offline.html`（30,651,913 字节，SHA256 `23360b0f728d636181742c99055188e2cce2267c1509cbe63baa0dcbdc55ba16`），内嵌本轮 34 张命名原始截图和五张历史参考/反馈，不依赖登录或外部请求；支持原像素放大、逐页记录问题以及导出绑定完整 SHA、运行号和图片摘要的 JSON/文字意见。独立校验 34 页无缺失或重复、39 份唯一源图内嵌摘要全部相符、无外部资源请求、JavaScript 语法通过；没有浏览器交互或实际视觉结论。构建脚本持久保存在 `~/.cache/hark-tools/build-visual-review.py`，清单及检查结果与图集同目录。所有页默认未审阅；须由恢复后的图像查看或实际看图者提供具体视觉发现，不能把审阅包生成当作验收通过。进度仍仅保留本地草稿，main 与真机验收关口不变。

本次恢复后连续三轮重新确认相同图像阻塞：当前浅/深色原始 PNG 与历史 JPEG 都只返回空白占位，无可用替代查看工具，未收到实际看图意见；目标因此标记 blocked，而非完成或暂停。第三轮再次 SSH 确认预览 `dc92906`、main `4bb870d`，三份已成功 CI artifact、离线图集及两份 quick 文件摘要完整。恢复条件是图像可实际辨认或收到绑定本轮页面的具体视觉发现；届时继续逐张核对/修复预览，视觉合格后普通快进 main 并等待独立完整 CI，不重复触发当前已成功运行。

2026-12-17 01:38 UTC 再次恢复：按实际 git 和 deploy key SSH 核对本地/远端预览仍为 `dc92906`、main 为 `4bb870d`；工作区保留两份文档草稿和原摘要的 quick 文件，没有生产/测试源码 WIP。同一 CI `49941405143` 仍为三项成功、三份 artifact 存在，未重触发。发现 VM 自带 `/opt/meta-chromium/chrome` 后，使用独立缓存 profile 实际打开现有离线审阅包，完成原生浏览器交互校验：34 页初始均未审阅，39 份唯一原始图片（48 次引用）全部解码，聊天原图放大为 1320×2868、实际渲染宽 1320；逐页记录、重载恢复、JSON/Markdown 下载均通过，零外部 HTTP 请求、零 JavaScript 异常。自动化使用明确标注的合成表单记录，检查后已清除缓存记录并删除临时导出，34 页恢复未审阅；这些记录不是实际视觉意见。结果保存在仓库外 `~/.cache/hark-ci-evidence/49941405143/visual-review-browser-check.json`，脚本为 `~/.cache/hark-tools/check-visual-review-browser.mjs`。

原始 PNG、历史 JPEG 和新导出的浏览器截图均再次只向模型返回空白占位；浏览器能解码不等于模型实际看到了图片，比例、材质、遮挡、留白及参考图对照仍未验收。本次用户恢复后按新的阻塞审计计数，目标保持 active；main 未推进、没有重复 CI，仍等待可辨认像素或本轮截图的具体实际视觉发现。iOS 15.1.1 真机未验。

01:43 UTC 新一轮阻塞审计达到三次：依次复核原始聊天/参考/浏览器截图、生成中停止页、深色聊天页，图像工具持续只返回空白占位；本轮深色聊天与横幅原图的摘要完整，未收到本轮实际看图意见。上一轮无进展，并无仍在运行的 CI 可等待；浏览器交互验证已完成，继续重复查询或生成审阅包不能补上实际目视。目标工具已确认状态为 blocked，未宣称完成；保持预览 `dc92906`、已有成功 CI 和文档草稿，未推进 main、未重复触发 CI。恢复条件仍为可辨认的图像输入或绑定本轮页面的具体实际视觉发现。

01:50 UTC 换机续核：本地仍在 `feat/ui-scale-preview`，deploy key SSH 确认预览远端与本地完整 SHA 均为 `dc929069cec6f49c2d3f0c8b1d91886e4c48e627`，main 仍为 `4bb870db27c51f2ca7acbad0f0475eea64551d64`。从持久无凭据副本恢复四份 `/tmp` SSH/CI 辅助脚本，代理凭据仍只从环境读取；同一 CI 公开页面再次确认三个作业全部成功，三份 artifact ID 与摘要仍一致，没有重触发。工作区只有原两份文档草稿及两个受保护 quick 文件，后者摘要未变，`git diff --check` 通过。当前聊天原始 PNG 与历史 TG 聊天 JPEG 均再次只返回空白占位，没有收到实际视觉意见；源码续核未发现新的尺寸迁移遗漏，不为占用等待时间制造代码修改或重复审阅包。用户已恢复目标为 active，本次按新的阻塞审计记录第一次确认，尚不能放行 main 或宣称视觉/真机验收完成。

## 2026-12-17 · 按补充指令完成非目视验收

Yahel 补充要求图像仍为空白时转做 token/约束、Telegram 参数、XCUITest 覆盖和 34 张截图文件验收，不重复复核同一阻塞再标记 blocked；视觉结论等她的逐页意见。本轮依此执行，目标保持 active。已成功的 CI `49941405143` 不重跑，main 不推进，所有核查使用当前 `dc92906` 源码及原始产物，没有新增生产/测试修改。

| 核查项 | 本轮实际证据与结论 |
| --- | --- |
| 源码与执行提交一致 | 17 个生产/测试/fixture/gate 源文件逐字节等于完整 `dc929069cec6f49c2d3f0c8b1d91886e4c48e627`；不是用未执行的本地源码解释旧 CI |
| Token / 消费约束 | 解析 78 个标量 token 并核对 55 处字体映射、复合 inset、尺寸计算和消费表达式；重点为 17/13 顶栏、28 头像/18 图形、`.68/340` 气泡、6/11 inset、16 正文/11 时间、22 日期、33…132 输入/16.5 圆角、33 圆盘/44×45 槽、44 横幅/13 文字/16 图形、3 列网格/2 最小间隙、20/14 徽标。定向直接字号/圆角/间距/固定尺寸/inset 字面量扫描未发现遗漏；不是 Swift 语义穷举 |
| Telegram 参数 | 重新下载固定 `871072ba95ce3186b27bd8a20158cbc783258cc8` 的 9 份引用源文件，全字节和引用行与缓存一致。`ChatTextInputPanelNode` L378–379/809 的 31+1+1=33，L396–416 real inset 4.5/5.5 与内部 1 相加为 5.5/6.5，L1369/2502/2518/2576 为 6/42、40、26、44；`ChatTextInputActionButtonsNode` L331–334 为高 33/宽减 11/半高角；标题 L26–27 为 17/13，原头像 L78 为 37；common L139–147 为 min40×35、6±pixel/11、图像角16/header34；日期 L319/358–362 为13/17、22/6；列表 L2066/2321/2337/3848 为14/20、普通头像60/导航过渡54。Hark 的28头像、16正文、.68/340宽、54列表头像、网格/横幅规则均标为适配，未冒充TG原值 |
| 真实断言执行 | 从原完整日志重新解析 95 个单测与 4 个 UI 用例，全部 passed，其中三项 ChatScale 和五项 MessageCell 布局测试确有执行。未检出常见 Auto Layout 冲突/歧义日志；不将“未检出”当作所有路径证明。具体断言覆盖与缺口见下表及 [UIKit scale](uikit-scale.md) |
| 三份原始 ZIP | 摘要、精确字节数、run/head 绑定与所有成员 ZIP CRC 通过。已展开的 UI 89 个文件、单测日志 1 个文件逐字节等于 ZIP 成员；未展开的 xcresult 数据仍完整保留在原 ZIP 且 CRC 通过；IPA ZIP 单成员通过 CRC |
| 34 页 / 39 PNG | 独立复跑本提交 gate 通过；39 PNG 的每一 chunk CRC、IHDR/IEND、文件终点、Pillow verify 与完整像素解码全部通过，全部 RGB 1320×2868。34 必需页面各为独立文件且 SHA256 各异，逐页唯一配对 hierarchy、UTF-8/非空、同测试/设备，窗口均为440×956pt、3倍像素比。额外五张仅为Apple欢迎页及四项teardown，不充当必需页面 |

| 整改要求 | 现有 XCUITest / 单测所覆盖 | 本轮独立数值核对及明确边界 |
| --- | --- | --- |
| 顶栏与长标题 | 两色184×44、长标题不越过搜索；真实搜索/取消、头像/信息页/原生返回；单测320/390/844pt、regular/compact切换与40/28玻璃/返回背景 | 两色hierarchy标题184×44、搜索/头像各44×44；18图形、28可见头像、17/13字体来自源码，UI未直接量它们；边缘返回/横屏未执行 |
| 气泡/时间戳/日期 | UI只量incoming文字宽≤.68屏宽；五项单测量完整bubble上限、TextKit/状态不交叠、短拉丁同行、RTL另行、中英/emoji/URL/尾随换行、状态重配 | 日期hierarchy高22；不能把文字宽断言称为完整bubble UI断言，也不能由源码/坐标判断留白与可读性 |
| 输入/发送/停止 | 实际键盘输入/发送、fixture回复/清空；生成中可点击44×45、键盘/输入边界，实际停止后退出标签；单测33圆盘居中、33…132输入及16.5角 | 两色发送/停止槽相同44×45，field高33，键盘下composer高45/无键盘79；field与触控槽边界重合2，约束推导33圆盘与field间距3.5，不是圆盘遮挡结论 |
| 六行末条无遮挡 | 两色长记录实际输入六行，前后完整cell和文字均在table内、cell命中，截图后再次断言，高度/132上限/composer与键盘边界 | 两色输入132/composer144、table底466、末cell345…454；只证明当前模拟器fixture，不代表其它设备安全区 |
| 同步失败横幅 | HTTP503走真实同步路径，失败文字、43.5…60高、位于table/日期上方；实际关闭收回；单测真实失败导入、44最小高/关闭区 | 两色hierarchy高44，与table留4，关闭收回52；文案范围、13字体/16图形观感仍待视觉意见 |
| 附件网格 | UI确认grid存在/cell>0、照片/文件入口可命中、实际关闭；未断言列数/间隙 | 两色hierarchy三列145×145，x=0/147.7/295；水平间隙2.7/2.3、垂直2，2pt是flow layout最小值。当前为未授权占位网格，不代表照片缩略图或导入验收 |
| 列表徽标 | fixture含1/12/128（显示99+）、静音；UI有列表/滚动截图；无徽标尺寸/内容的专门UI断言 | 源码20最小直径/14文字/左右6、行高72。整行合并无障碍，hierarchy不暴露badge frame，不能补称已量到徽标 |

报告位于仓库外 `~/.cache/hark-ci-evidence/49941405143/nonvisual-acceptance-audit.json`（SHA256 `51e6d0da2b8e273e3d052a38b54ddd2ab1d807be913cb1afe5d794bdafca68dc`），含逐页文件名/字节数/摘要/尺寸/配对关系、约束消费行、真实通过用例及限制；TG 新鲜源码比对为同目录 `nonvisual-telegram-source-check.json`（SHA256 `02a9a7df66d53f1310e2104cb9e21eaed33e33addb0111d35e83a922ba80fad8`），可复查脚本为 `~/.cache/hark-tools/audit-ui-nonvisual.py`。现有 CI gate 只检查命名映射、PNG签名和distinct文件，本次加强校验在本地读取原 artifact 完成，没有修改 CI。PNG/hierarchy 顺序采样最大间隔2.296秒，不是原子同帧；完整解码也不能证明视觉合格。

上述非目视项目已完成，本地文档草稿和恢复补丁保留；视觉验收等 Yahel 基于现有34页给出逐页意见，收到后逐项处理，不把图片工具空白本身作为反复审计/改码/重跑CI的理由。main仍`4bb870d`，完整goal未完成，目标active，iOS15.1.1真机未验。两份quick文件摘要不变，不提交、不删除。

02:19 UTC 接续：上轮属于实际进展，非目视验收已完成。本轮补齐现有逐页意见导出的只读接收，脚本 `~/.cache/hark-tools/read-ui-review.py` 从原审阅包提取绑定并与已验证产物/逐页索引交叉核对，可读取“部分已审、其它未审”的导出，不需要等34页全填完才处理具体问题。核对schema、完整SHA/run/artifact摘要、每页图片摘要、页面集合及计数；报告问题页、缺少具体描述的问题页和未审列表。特别确认表内`actual_visual_review=true`仅为导出者声明全部标记完成，可能仍有issue，不能作为视觉通过或真实看图的证明。18组合成内存输入分支通过，结果见原证据目录`review-intake-check.json`；合成记录明确不是真实意见，未生成意见导出文件，也未更改原HTML或浏览器记录。读入命令见[UIKit scale](uikit-scale.md)末节。尚未收到Yahel的实际逐页意见，本轮没有再打开空白图、重做审阅包、修改生产/测试、提交推送或重触发成功CI；main不推进、目标active。

全局尺寸续核补齐欢迎/邮箱、账号信息、设置、通用sheet及系统bar的边界：7个源文件与`dc92906`逐字节一致，另49处字号/尺寸消费表达式使用Theme。现有hierarchy确认欢迎页三种登录按钮400×52、两色账号信息头像字母区域96×96；邮箱表单52为最小高度，未填图中54、带键盘已填图中53均满足下限，未冒称固定52。设置行62和账号头部210仅为估算，实际布局另行fitting；系统浏览器/键盘/back/alert/section header/page-sheet chrome由系统布局，符号pointSize不等于图片frame。当前34页没有设置、通用操作sheet、到期/旧版/approval/pinned-bar/附件条的独立命名截图，不能算这些状态视觉已验。完整表格见[UIKit scale](uikit-scale.md)末节，仓库外证据为`nonvisual-secondary-screens.json`（SHA256 `5e7a2643a99d50811b1192439903879f544ac4c2231250c155e9d85b6b6fe000`），脚本`~/.cache/hark-tools/audit-secondary-scale.py`。未发现需要新增生产修复的token用法；未改代码、未增加CI、未改原审阅包，仍待Yahel具体逐页意见，main不推进。

补充小字号可读性线索：按当前Theme固定sRGB值计算16组名义对比度，浅色接收/发送时间约4.27/4.19，静音徽标白字2.38，普通徽标两色4.02/4.07，文件扩展名深色2.50；日期alpha与chat渐变两端点作source-over估算，浅色3.20…3.42。具体颜色、公式、范围与数据见原证据目录`nonvisual-fixed-color-contrast.json`（SHA256 `115015e66b9c7d7efcd943ce63a1d67dbf28b2966341ffa47701716ae0a65714`）和[UIKit scale](uikit-scale.md)“固定颜色的可读性线索”。4.5小字/3图形仅为额外审阅参考，未新增验收门槛或声称整App规范符合性；系统动态颜色/材质/阴影/抗锯齿未算，也没有实际像素采样。低于参考值的颜色组合记录为供Yahel逐页评审的候选，未称作她已发现的问题；保留当前配色与成功CI，不据此替代视觉验收、修改代码或推进main。目标仍active，真机未验。

02:39 UTC 当前依赖终态：已先完成用户要求的所有非目视验收，另有逐页意见只读接收、全局其余页面消费约束和固定颜色可读性线索；随后连续三轮没有收到 Yahel 的任何实际逐页意见或导出文件，也无仍在运行的 CI/进程可以观察。目标工具现已确认 `blocked`，完整目标未完成。此状态记录的是剩余实际视觉结论缺失，不是仅因图片工具空白而跳过替代验收；上述非目视工作及所有证据均已保留。恢复后从现有34页的具体意见继续，部分页面意见也可处理，不重新规划、不重复现有验收，不放行main或重跑成功CI。工作区仍只有两份文档草稿、两份未跟踪quick文件，摘要不变。

## 2026-12-17 · 10:52 真机反馈修复：重登、松手刷新、悬浮底栏

已收到 Yahel 安装 `feat/ui-scale-preview` / `dc92906` 后的具体真机反馈，不再等待原34页完整意见才处理。两张原始 JPEG 的 SHA256 与文件名一致，均1284×2778；图片工具仍未呈现可辨认像素，未声称实际看图。本轮只推预览，**不合 main，等待 Yahel 装机确认**。

- 登录：`AccountStore.StoreError` 只有 `message` 字段，原来不实现 `LocalizedError`，桥接为 NSError 后的“错误1”不能区分具体失败；它不是 Hark HTTP 状态。OAuth 的同一个 catch 覆盖请求、兑换及 `finishLogin` 本机保存，并用 `HarkAPI.describe` 把任何 NSError 都称作网络错误；真实存储原因因而丢失。现按错误类型/域分别报告本地保存、钥匙串、DNS、超时、TLS、离线，保留可解释原因，去掉内部Swift类型。账号文件的两段Foundation replace改为同目录原子rename，捕获真实文件系统原因；旧iOS替换问题是待真机确认的可能来源，现有截图不足以确定空间/权限/具体底层errno。登录尾段保存失败恢复原凭据、保留原账号/消息，成功后才写系统Cookie。凭据文件读取失败不再伪装“文件不存在”并将账号标过期。域名仍是`https://app.hark.com`，URLSession继续系统代理/VPN、可选用户代理、禁自动Cookie及跳转；本轮未凭空修改域名或绕过TLS。
- 刷新：列表/聊天原来直接以 `UIRefreshControl.valueChanged` 启动网络，`ChatViewController.scrollViewDidScroll` 仅维护底部和已读状态，没有直接同步。统一 `ReleaseRefreshControl` 保留系统拉伸展示，valueChanged不派发任务，只在真实scroll delegate松手、相对开始inset的距离≥100时启动；短拉或越线后收回均取消，迟到事件不重复刷新。100进入Theme。
- 底栏：`FloatingTabBarController` 隐藏原贴底bar，在列表内容上叠加独立圆角 `systemThinMaterial`；选中项内胶囊高亮，两项相同触控/字号/图形比例。内容延伸到底部，滚动余量80使末行可移至胶囊上方，push后隐藏并在返回恢复。尺寸依据和64/360/16/8/6/20/24/11等token见[uikit-scale.md](uikit-scale.md)新增行；是iOS15材质模拟，不调用Liquid Glass API。
- 验证：新增本地保存失败→账号/凭据回滚→重试、读取失败与真实过期区分、错误域分类、刷新按住/短拉/越线收回/迟到事件、窄宽底栏材质/居中/内容穿底/push-pop单测。XCUITest真实拖动后按住2秒，Debug Simulator只记录真实URLProtocol请求和超过阈值的采样；要求按住请求=0、松手后增加、短拉不增加，并在列表与聊天均执行。两色真实过期账号Google重新授权、输入发送按钮恢复，以及底栏切换/滚动截图纳入46页门槛。Linux Swift语法解析通过；本机交叉工具链因SwiftShims缺失无法typecheck，不能计为iOS构建通过，完整验证待新预览CI。

首轮预览 `368c124` / CI `49965703101` 是实际单测失败，非排队取消：101项执行、11条断言失败，UI/IPA跳过。精确59,542,796字节的单测artifact `17075213876` 已下载，SHA256 `f129fbc8b0a81a7e6e7a7708b4f62f1170473b316b9ac3879a8cb3c073a934e2` 与GitHub匹配；登录恢复3项、刷新2项均通过。底栏10条断言揭示子导航赋值晚于容器viewDidLoad、设置滚动余量/导航委托未连接，以及UIImageView的SF Symbol alignment insets让图框长到25…26.33。修为viewControllers赋值后连接、24pt普通容器内手工居中20pt图形；不降低原断言。另更新旧“已读写入失败”的固定文本断言，要求包含具体本机原因；保留原文件/内存不变断言。修复提交须独立完整CI。

第二轮 `8f7abef` / [CI 49967212794](https://github.com/doimty/hark-stack/actions/runs/49967212794) 实际执行101项单测，只剩底栏push后同步读取`isHidden`这一条失败；尺寸、图框、设置余量及其它100项均通过，UI/IPA仍跳过。下载artifact `17076123790`，70,486,957字节、SHA256 `467bbdab4c9324eff3ce47ec612005ea38c19ad826fe3bf5d6f2adf66a7c5d2e` 与GitHub元数据一致，所有ZIP成员CRC通过，证据保存在仓库外`~/.cache/hark-ci-evidence/49967212794/`。日志同时出现测试窗口/页面的unbalanced appearance transitions：测试在同一同步调用内反复切tab并立即push、拆窗，未让UIKit完成真实显隐。此次仅修测试宿主时序：展示、每次切换及push/pop后异步等待真实visibleViewController/窗口/transitionCoordinator与预期胶囊状态，5秒内不满足仍失败；保留所有几何与显隐断言，并新增导航委托身份断言。生产代码不变，需新CI确认，不以宿主解释替代通过证据。main不推进，真实Hark网络与iOS15.1.1仍未验。

第三轮 `763731c` / [CI 49969923885](https://github.com/doimty/hark-stack/actions/runs/49969923885) 仍是同一底栏用例失败：101项执行，其余100项通过，三次显隐等待超时及push隐藏断言失败；UI/IPA跳过。artifact `17078471089`，57,626,270字节、SHA256 `36d8c938c30057f137b64107a75af5bfec4b19657d488bd3cab72a9c465e12bd`，下载摘要/字节/全部CRC一致。异步等待没有解决未完成转场，不能认定仅为同步读取过早。测试窗口原为`UIWindow(frame:)`、没有连接scene；改为从应用当前foregroundActive的`UIWindowScene`创建并makeKeyAndVisible，结束后恢复原key window。等待条件与5秒上限保留，增加分项诊断与可见页面/窗口/transitionCoordinator断言，实际push/pop隐藏仍必须通过；生产逻辑本次不改。后续按新CI证据继续，不将此宿主修复预称为已验证根因。

第四轮 `3ec4215` / [CI 49971180762](https://github.com/doimty/hark-stack/actions/runs/49971180762)：重启后通过deploy key SSH核对本地/远端预览完整SHA为`3ec4215825d14e0a548ae9e83739f1f725eb003c`，main仍`4bb870d`；没有因本地观察进程丢失另开CI。单测`154029550374`实际成功，独立从完整日志逐个核对101项全passed，包括底栏真实scene下的几何/委托/push-pop、3项登录恢复、2项刷新边界。artifact `17079130989`，242,492字节、SHA256 `a406270ff0683f5f43c15a765d6fa864ba512da7813f253fef4501f302cbd023`与GitHub一致，ZIP全部成员CRC通过；摘要及执行用例保存在仓库外`~/.cache/hark-ci-evidence/49971180762/unit-verified.json`。底栏测试仍出现一条测试窗口appearance警告，不声称日志无警告；所有严格可见页面/窗口/转场/隐藏断言已通过。UI`154033789134`继续执行46页真实点击/拖动流程，设备IPA尚待其结果，本轮完整验收仍未完成。图像工具读取用户JPEG依旧只有占位，未将文件解码或几何当作实际目视。

第四轮UI终态补记：`154033789134`实际执行6项，5项passed，仅新增底栏/过期重登用例在初次`tabs.chats.isSelected`失败；IPA`154041161695` skipped。下载UI artifact `17080630282`，135,832,592字节、SHA256 `483039e7ea3289e0c2caf229e9663c96bf9e31a08f93330124d35fc191c33059`与GitHub一致、全部成员CRC通过。hierarchy中胶囊为x40/y850/360×64、选中背景x46/y856/174×52，两按钮均缺selected；viewControllers后赋值只连接了导航栈，viewDidLoad时selectedIndex尚未建立，没有再次刷新按钮状态。本轮补赋值后的updateSelection/updateVisibility/layout，并在单测中新增初始对话selected trait、设置未选中断言，UI原断言不变。

刷新真实手势已在这次失败轮独立通过：短拉不新增请求；长拉按住2秒，列表超过阈值采样58次、whileHeld=0、松手距离222.67pt、请求0→20；聊天采样55次、whileHeld=0、松手距离180.67pt、请求1→2。观测附件和原始短拉/松手PNG、hierarchy完整保留；这是模拟器夹具下的真实触摸/URLProtocol请求证据，非真机Hark请求。底栏失败早于过期重登流程，该UI恢复路径尚未执行，不借普通新登录通过冒称重登通过。仍需下一提交完整6项/46图/IPA。

第五轮 `3c53e37d6a48a10e6832da1f9114cd1e777a4d6e` / [CI 49976926629](https://github.com/doimty/hark-stack/actions/runs/49976926629)：VM恢复后先核对工作区只有两份原摘要quick文件、远端预览为直接父`3ec4215`、main仍`4bb870d`，再通过deploy key SSH普通快进推预览；未重跑旧成功CI。重启后的进程以uid 0运行，SSH默认known_hosts位置与环境HOME不一致，首次推送被主机验证拒绝；已逐个比对GitHub HTTPS `/meta`官方公钥与`/home/hatch/.ssh/known_hosts`的三种指纹，显式设置`UserKnownHostsFile`及`StrictHostKeyChecking=yes`后成功，未关闭主机验证。每条命令仍用`GIT_SSH_COMMAND`、443、HostKeyAlias和环境读取凭据的CONNECT代理。

单测`154048502983`实际成功，artifact `17082165478`已下载，243,355字节、SHA256 `6f2f78789a5454908a3aea4d0ba7b42315d0acc6e26e0eeee155358128e8d769`与GitHub一致、全ZIP CRC通过。日志逐项确认为101 tests / 0 failures，初始对话selected/accessibility trait、窄宽底栏/真实scene push-pop、3项登录恢复和2项刷新边界回归全部执行通过。测试窗口仍有一条appearance warning，未称日志无警告；后续UI与IPA的最终结果及独立文件核验如下。

按当前SHA额外只读核对28处新token消费/触发连线：底栏64/360/16/8、选中inset6、图框24/图形20、字体11/间隔2、滚动余量80；列表与聊天均接到真实scroll delegate的松手回调，`onRefresh`只有越线松手这一处派发，原生valueChanged没有网络调用。记录在本轮证据目录`new-feedback-source-audit.json`；这只是源码绑定核对。原“无法发起登录”catch覆盖OAuth启动、兑换和最终保存，错误字面不能证明发生在发请求前；`StoreError 错误1`也不能反推出设备errno。实际`app.hark.com`连接/代理/沙盒保存仍待Yahel装机，未擅自改域名或关闭TLS。

第五轮终态：CI于05:03:46 UTC completed/success，单测`154048502983`、UI`154051957558`、设备`154059783108`全部success。通过原始UI job日志独立逐项确认6 tests / 0 failures，新增底栏与过期账号重新授权用例已实际完整执行（浅深两色），真实按住/松手刷新用例通过；日志明确`Verified 46 required screens; exported 53 PNG attachments`。原始设备日志确认实际构建成功、arm64、plist MinimumOSVersion=15.0、Mach-O minos=15.0，以及上传成功。三份原始job日志、run/jobs终态JSON/HTML和artifact元数据均保存在仓库外`~/.cache/hark-ci-evidence/49976926629/`。

| 当前提交产物 | ID | 字节 | GitHub/上传日志SHA256 | 独立文件核验状态 |
| --- | --- | --- | --- | --- |
| 单测日志/结果 | `17082165478` | 243,355 | `6f2f78789a5454908a3aea4d0ba7b42315d0acc6e26e0eeee155358128e8d769` | 原始ZIP已下载，摘要/全部CRC/101用例通过 |
| UI截图/日志/结果 | `17082541711` | 61,875,582 | `7914aba2517f5157202a2ac066e896785396b7ebbc057be4c6c1e3429e47a9ae` | ZIP摘要/全部CRC一致；6项通过；53PNG完整解码，46页各有独立截图及配套hierarchy |
| 设备IPA | `17082378846` | 786,574 | `e6267d59826c87c4a769c5112ffff2caa540eb389b30ce075ec6218002da4b68` | ZIP摘要/全部CRC一致；已解包复核arm64、plist 15.0、Mach-O minos 15.0.0 |

下载服务曾返回HTTP500，恢复后已取得上述全部原始ZIP；没有为取证重触发成功CI。三份产物均独立核对完整head_sha/run绑定、精确字节、GitHub SHA256、ZIP全部成员CRC及已解压文件与原ZIP相等。05:30 UTC重新读取同一run公开页面仍为三个作业成功、三份artifact摘要一致；deploy key SSH确认预览仍`3c53e37`、main仍`4bb870d`。本次收尾仅更新两份文档，不改实现、测试或workflow。

| 当前代码验收项 | 原始证据与独立复核结果 | 范围/限制 |
| --- | --- | --- |
| 截图完整性 | 53份PNG逐文件通过签名、全部chunk CRC、Pillow verify及完整解码，均RGB/1320×2868；46个命名页各有唯一截图文件和同一test/device配套hierarchy，窗口440×956pt | iPhone 16 Pro Max Simulator；截图与树为相邻采样，最大相差1.427秒，不称同一原子帧。46页有45种PNG摘要，`accounts-light`与`refresh-short-accounts`短拉取消后像素一致，各自独立捕获；另7图是欢迎页/6份teardown，未充数 |
| 玻璃底栏 | 浅深色对话/滚动/设置6页：外胶囊x40/y850/360×64；选中背景y856/174×52，对话x46、设置x220，和对应按钮frame/selected trait一致；列表延伸至y956，胶囊底y914 | 与64/360/6 token一致，内容布局延伸到胶囊下方；`systemThinMaterial`及透明底板由源码/单测核对，真实模糊质感仍待目视 |
| 松手刷新 | `testPullRefreshWaitsForReleaseAndCancelsShortPull`实际触摸：短拉请求不增加；长拉越线后按住2秒，列表58次、聊天55次越线采样且whileHeld=0/dragging=0；松手距离222.67/180.67pt，请求分别0→20、1→2 | 调用真实控制器/服务、记录URLProtocol夹具请求；列表一次刷新会遍历多个账号。非实时Hark请求，非iOS15.1.1触控验收 |
| 过期重登 | `testFloatingGlassTabsAndExpiredAccountReauthentication`浅深色均从过期账号进入Google系统授权/回调并完成身份保存，输入框保留`Reauthenticated`、发送按钮恢复“发送”，push后的聊天树无`tabs.glass` | 回调为loopback OAuth、状态请求为URLProtocol；保存失败回滚/读取失败不误标过期由3项单测覆盖，不能证明设备上的网络、钥匙串或原失败errno |
| 原有关键页 | 聊天顶栏/气泡/输入、生成中停止、同步失败、附件网格、长记录六行输入的浅深色截图及树均在46页中；push后的聊天/附件无底栏覆盖 | 文件、树与断言核验通过，实际比例/材质/留白/参考图对照尚未目视通过 |

可复核文件位于`~/.cache/hark-ci-evidence/49976926629/`：`feedback-evidence-audit.json`（SHA256 `cf8937cf1b0bef3e57614fd17f55269b8f7233ce3ddf3a3ae63526434408fd54`）、`screenshot-index.json`（`28d12eaf526c89659d70c5b258271a63a265bccee7f00106c4152fa8a2ef1c9a`）、`ipa-verified.json`（`9c13b0620aaf0631e38f1bcbc257be1546938b27b66af8e1046516401ddab427`）；复核脚本为仓库外`~/.cache/hark-tools/audit-preview-feedback-evidence.py`与`verify-preview-ipa.py`。底栏浅色原图为UI artifact的`screenshots/245DD74F-A3AE-4ECC-91F9-B800C7589B98.png`，其余页面文件由索引映射。解出的`hark-ios15-unsigned.ipa`为793,157字节，SHA256 `5ac5b2bb81c8826aabfc939afafc1bc5d0c37e53c2c4983406bc691a69006ab5`；这是未签名设备包，尚未在iOS15.1.1安装或运行。

本轮原始底栏PNG仍只向模型呈现空白占位，未重复尝试相同阻塞，也未将完整解码/断言/坐标当作逐张看图。按Yahel允许的替代路径完成上述非目视验收；实际玻璃质感、图标/留白比例及真机重登结果留待她安装本轮包确认。原“StoreError 错误1”没有底层设备原因，仍不能断言其具体errno。预览代码的完整CI和产物取证已收尾，**本轮不合main，整体UI视觉/真机验收未完成**；OAuth 429及其它自进化仍暂缓。

第六轮文档提交`e189c2d4069d8f3d6f37ec2abe9cef3d0d14e412` / [CI 49984774437](https://github.com/doimty/hark-stack/actions/runs/49984774437)是新的实际UI失败，不能用第五轮全绿替代：核对远端预览为直接父`3c53e37`后普通快进推送，仅两份文档变化，58个生产/测试/脚本/workflow文件与第五轮逐字节一致。单测`154074113922`成功，下载artifact `17085430477`，243,499字节、SHA256 `0baf1fa3abae1d560a080a401cd06e73bf8a294085eed69fda30e0e7aa41b9d8`、全部CRC及101项逐用例通过。UI`154076225069`实际执行6项/5项通过，只有深色过期重登在原146行等待“Continue Google”15秒超时；设备`154083150234`跳过。底栏浅深色几何/选中、浅色重登、按住/松手/短拉、长记录及原其它页面流程均已执行，缺少`login-expired-recovered-dark`，52PNG不满足46命名页完整验收。

失败UI artifact `17085174636`已续传取得264,278,963字节，SHA256 `b53fe07624837577df47160e16101df7861a03b7705f261ae0393e65b75f7896`与GitHub一致、全部ZIP成员CRC通过。读取失败现场树、原始录像状态和xcresult解出的应用控制台：深色账号仍过期，点击Google后sheet消失，未出现登录失败alert或系统浏览器链接；本地服务器仅记录readiness、浅色重登、独立Google和Apple四次请求，没有深色请求。应用控制台在05:49:45明确记录`ASWebAuthenticationSession support for http scheme is deprecated ... Use https scheme instead`，说明已执行到系统授权会话，不能归因为存储保存失败。该警告本身仍不足以证明深色偶发缺页的唯一根因；未擅自宣称已定位真机原故障。证据位于`~/.cache/hark-ci-evidence/49984774437/`的`failure-triage.json`、原日志/ZIP/截图树与`diagnostics/`；录像OCR仅识别状态，不作视觉比例结论。

此次最小修正只处理Debug Simulator授权fixture：每轮在artifact目录外生成有效期一天的临时CA/localhost与127.0.0.1 SAN服务器证书，私钥0600，仅通过`simctl keychain add-root-cert`信任到本轮一次性模拟器；浏览器地址改为`https://127.0.0.1:8765`。Python在每连接worker中完成TLS握手，保留空闲TCP/TLS预连接不阻塞后续页面的能力；结束清理临时私钥，未改主机信任、生产Hark域名/证书验证或设备包登录逻辑。XCUITest仍实际点Google系统浏览器/回调并执行浅深色恢复断言，15秒上限和6项/46页门槛不变；缺浏览器时额外保存对应状态截图、应用及springboard树。

本地shell/Python语法及`git diff --check`通过；独立启动真实HTTPS fixture，校验两个provider并发请求、特殊字符nonce完整回调、非法route/nonce返回404、未信任CA拒绝连接；同时保留一个未发TLS的TCP预连接和一个已握手未发HTTP的连接，四个页面请求均在约0.01秒返回，私钥权限0600。结果见`https-fixture-local-check.json`。Linux不能验证`simctl`信任或系统浏览器，故本次fixture修正仍须新预览提交完整CI，不能把本地HTTPS检查算作iOS UI成功。换机后按持久副本重建`/tmp/hark-ssh-proxy.py`，凭据仍只从环境读取；两份quick文件原摘要未变。

第七轮 `7d5d93b062e17e1f704f4564cc70c509e39ed53f` / [CI 49992132283](https://github.com/doimty/hark-stack/actions/runs/49992132283)：20:22 CST换机恢复后先核对本地/远端预览SHA一致、main仍`4bb870d`，仅两份原摘要quick文件未跟踪；重建环境读取凭据的临时SSH代理后只读取原run，没有因观察进程丢失重触发。终态为实际UI失败，非runner排队取消。单测`154098077155`成功，artifact `17087907526`的243,308字节、SHA256 `21a2ed567e35d0d4e62c8022b4d77080a6082517f944485fa18d041c07b40eab`、全CRC及101项逐用例通过已核验；测试窗口一条appearance warning仍单独保留。

UI `154099996000`执行6项/5项通过：HTTPS系统浏览器的Google/Apple新登录及浅深色过期重登均已通过，两个`login-expired-recovered`页面存在；按住/松手/短拉、底栏选中与长记录回归也通过。唯一失败是原263行在深色`input.typeText("Hello from UI")`后立即读到`Hello from `；日志在t=124.06s读取失败，t=126.32s后teardown配套hierarchy已为完整`Hello from UI`、仍有键盘焦点及发送按钮。实际证据支持输入/无障碍值尚未完成时采样，未发现永久丢字，不把这个模拟器时序归为真机输入已合格。UI artifact `17089450188`已下载，274,975,763字节、SHA256 `d11910861facf866d67da086d47fb717f79a52dfe54927fa202aad5e5e6a6a33`及全ZIP CRC通过；49PNG因用例中止缺页，不能算46页完整验收，IPA `154108376269` skipped。证据与`failure-triage.json`位于`~/.cache/hark-ci-evidence/49992132283/`。HTTPS服务日志有两条被客户端提前关闭的TLS握手EOF，后续五次授权页面均正常返回，不将其当作本轮失败原因或静默抹去。

本次只修该输入断言的同步：真实键盘只输入一次，最多5秒等待无障碍值**精确等于**完整草稿，随后仍执行原精确相等、发送可用/位置、真实点击发送、精确fixture回复与草稿清空检查；不重输、不截断预期、不改生产代码或46页门槛。本地`git diff --check`通过；Linux不能执行XCUITest，须新预览提交独立完成101单测/6项UI/46页截图artifact/设备IPA并核验产物。实际视觉与iOS15.1.1真实Hark验收仍未完成，本轮不合main。

## 2026-12-17 · 反馈修复预览的完整交付证据

输入等待提交 `2c4f55751ba1028e783ed0da3c2f330e8354f521` 已核对预览远端为直接父`7d5d93b`后，经deploy key SSH 443普通快进推`feat/ui-scale-preview`；推后SHA一致，main仍`4bb870db27c51f2ca7acbad0f0475eea64551d64`。唯一push触发的[CI 50060080335](https://github.com/doimty/hark-stack/actions/runs/50060080335)已completed/success、attempt 1：单测`154328273356`、UI`154331336664`、设备IPA`154338715893`均实际执行成功。没有重跑之前成功的CI。

完整日志逐项确认为101项单测/0失败、6项XCUITest/0失败；浅深色精确草稿、真实点击发送/精确回复/清空、Google/Apple/邮箱登录、两色过期重登及原全部页面均执行通过。生产、单测、脚本、workflow的57个文件与`7d5d93b`逐字节一致，本次代码变化只有UI输入同步。三份产物均已下载，完整run/head绑定、精确字节、GitHub SHA256、全部ZIP CRC及已展开文件与ZIP成员一致性通过；下载中途HTTP500后读取同一artifact恢复，没有重触发构建。

| 产物 | ID | ZIP字节数 | SHA256 |
| --- | --- | --- | --- |
| 单测日志/结果 | `17121230791` | 243,886 | `2ada3543232842cdbb6897c74f7e14fd7b7cda2fda4404e3b24766fbe36abb89` |
| UI截图/日志/结果 | `17122075119` | 62,777,712 | `938f47d3b60c638eee9e677145f899d29a54faf9b5ac3c704bc50d8062f90d2d` |
| 未签名设备IPA | `17121566381` | 786,574 | `e270e8e1fad8322f73099f3c500f55638db1290d016bfa6d00d808b309913006` |

- 文件与配对：原gate通过46命名页/53PNG。53张均RGB/1320×2868，每张的全部chunk CRC、文件终点、Pillow verify与完整解码通过；46页各有独立PNG及同test/device配套hierarchy，窗口440×956pt、iPhone 16 Pro Max Simulator。图/树相邻采样最大0.871秒，不称原子同帧。46页有44种像素摘要：短拉取消后的列表与初始列表相同；Google/Apple登录完成后同一fixture账号页也相同，已另核对各自浏览器链接、独立文件/树、不同进程及完成时间。仓库外核验脚本记录这两个语义相同页对，CI门槛未改；额外7图不充数。
- 底栏：六张浅深色对话/滚动/设置页胶囊均x40/y850/360×64pt；选中区与对应按钮174×52pt、y856，selected trait正确。列表至y956，超过胶囊底y914；push聊天树无底栏覆盖。材质类型由源码/单测核对，实际模糊质感未目视验收。
- 松手刷新：真实长拉后按住2秒，列表/聊天分别58/55次越线采样、whileHeld均0；松手222.67/180.67pt后夹具请求0→20/1→2，短拉不新增。越线收回、迟到valueChanged的取消/不重复由单测覆盖；不冒充真机Hark流量。
- 重登与关键页：两色过期账号均完成HTTPS系统浏览器授权/回调/保存，草稿`Reauthenticated`与“发送”恢复；保存失败回滚、读取失败不误标过期、错误分类三项单测通过。顶栏/气泡/输入、停止、同步失败/关闭、附件网格、六行长记录两色页齐全，完整末行/文字边界检查通过，输入高132/composer高144/table底466pt。
- 设备包：内部CRC通过，Info.plist最低15.0，Mach-O为arm64、iOS minos15.0.0；IPA SHA256为`99df9ff4a489c1dba2cfc46d1b0d2afd20cfb3018337f22d8f43380a38c3f16b`。主可执行文件摘要与第五轮`3c53e37`一致；后续仅fixture/输入等待/文档变化，不能称为新的设备端行为改变。

证据目录`~/.cache/hark-ci-evidence/50060080335/`：`screenshot-index.json`逐页映射原图/树（SHA256 `4d48440d0db76924af937c9aa63deb0ac3bf4cdba0a67dfa477e75a12bfcf33e`），`feedback-evidence-audit.json`记录几何/刷新/重登/文件核验（`49f1ac7bdda9c0413f01d176d9ac8e9612c676e740f93e129de4d683a6d1556b`），`ipa-verified.json`记录包解析（`4e668f4cce7f526557fe01fcfa87c4471f9b481ea3b2088dd2a2cbebb0343aa6`）。浅/深底栏原图分别是UI产物的`screenshots/A04BE2DB-A349-4E64-960E-902F9271A102.png`、`screenshots/1D28E45F-BA00-4E58-A94F-3785FA98E379.png`。

图像工具已有空白占位问题，依Yahel允许的替代路径完成非目视验收，不重复打开相同阻塞或声称逐张看过。实际玻璃质感、比例/留白、历史TG参考对照，以及原设备StoreError具体errno、iOS15.1.1真实Hark网络/钥匙串/存储/触控/装机效果均未验收。单测仍有一条测试窗口appearance warning；UI日志无所扫描的appearance/约束诊断，HTTPS服务一条客户端提前关闭握手的EOF及随后五次成功页面请求保留记录。

本次收尾仅提交两份证据文档，仍等待其独立完整CI；失败按证据处理，不为追加同次success记录连续制造docs-only构建。完整goal保持active，**不合main，交付后等Yahel装机确认**，其它自进化暂缓。两份quick文件原摘要不变。

## 2026-12-17 · ee8bd1d 交付后的独立非目视核对

按本轮巡检补充，保留已交付预览 `ee8bd1dd3ca6990c29b781cf9120dd2e4d074c1f`，不因缺少 Yahel 装机意见重复确认同一依赖或标记 blocked，改做不依赖反馈的独立审计。该提交的 [CI 50067086665](https://github.com/doimty/hark-stack/actions/runs/50067086665) 为 completed/success：单测 `154352549342`、UI `154356427496`、设备 IPA `154368372066` 及各自全部 steps 均实际执行成功；三份 artifact 存在。run 总览 REST 曾限流，已用同一 run 的公开页面和成功返回的 jobs/artifacts 数据交叉核对，没有重触发构建。预览本地/远端均 `ee8bd1d`，main 仍 `4bb870db27c51f2ca7acbad0f0475eea64551d64`。

此前完整 token/断言审计绑定旧版 `dc92906` / CI49941405143，不能用它替代本次核对。本轮重新绑定当前提交的全部 59 个已跟踪 `ios/`、`scripts/`、`.github/` 文件，逐字节核对工作区与提交；独立脚本只在仓库外读取源码及既有产物。当前 [尺寸表](uikit-scale.md) 的 token、实际约束与以下证据保持一致：

| 独立核对项 | 本轮结果 | 证据范围与限制 |
| --- | --- | --- |
| Token 与实际消费 | 解析求值 118 个标量 token；核对 144 处字号、复合 inset、组件计算与消费表达式；定向扫描 13 个非 Theme UI/Scene 文件，无匹配的散落非零字号、圆角、间距、固定宽高或 inset | 包含新增悬浮底栏和刷新门槛。扫描有明确模式与排除项，不是 Swift 语义穷举；系统 fitting、零值、倍数、动画和绘图内部坐标不算独立组件尺寸 |
| 固定 TG 引用 | 从固定提交 `871072ba95ce3186b27bd8a20158cbc783258cc8` 重新读取 9 份实际引用源码，精确字节、SHA256、缓存与引用行全部一致 | 17/13 标题、6/11 文本 inset、33 圆盘等有 TG 参数依据；本次底栏 64/360、20 图形、100 刷新阈值是 Hark 的 iOS15 适配，不冒称 TG 或系统 Liquid Glass 原值 |
| 测试声明与执行 | 将两个测试目录中各 XCTestCase 的完整 suite/method 集合与当前原始日志逐项比较：101 项单测、6 项 XCUITest，均 passed；无漏项、额外项、重复或 skipped | Linux 本轮没有执行新的 UIKit/Simulator 测试，核验的是已下载原始 CI 日志；同名方法按 suite 区分 |
| 原始产物完整性 | 三份 ZIP 重新核对当前 run/head、精确字节、GitHub SHA256、全部成员 CRC；已有解压成员与原 ZIP 内容相等 | 单测 artifact `17124695011`：244,322 字节；UI `17125101040`：62,894,118 字节；IPA `17124916568`：786,574 字节；不是只读取旧 pass 摘要 |
| 截图与配套树 | 重新在临时目录运行原 screenshot gate，结果与归档 gate 相等：46 个命名页、53 张 PNG；46 页各有独立图和同 test/device 配套树；全部 PNG 的 chunk CRC、终点及完整解码通过，均 RGB/1320×2868 | 实际为 iPhone16ProMax Simulator，440×956pt。46 页有 44 种像素摘要；`accounts-light`/`refresh-short-accounts`、`chat-sync-dismissed-light`/`refresh-short-chat` 分别回到相同正常页，独立文件不充数。图/树顺序采样，最大相差 1.361 秒，不称同一原子帧 |
| 两次全绿运行的布局回归 | 对照代码 CI50060080335 与当前文档 CI50067086665：59 个执行相关文件逐字节相同；46 页中的 312 个稳定控件矩形全部相同，最大坐标/宽高差 0pt（核对容差 0.11pt） | 从两轮各自配套 hierarchy 提取固定 identifier 的首个矩形；包括顶栏、输入、停止、横幅、附件、底栏与末条消息。不是 PNG 视觉相同、所有子视图一致或多设备验收 |

本轮重新核对的具体约束：底栏高64/最大宽360/侧边至少16/安全区上方8；选中区 `64−2×6=52` 高，两列在440pt宽模拟器为174×52；图框24、图形20、内缩2、文字11、间隔2，滚动余量 `64+8+8=80`。源码使用 `UIVisualEffectView/systemThinMaterial`，外层和材质内容底板透明；六张两色底栏页的列表延伸到 y956，超过胶囊底 y914。顶栏标题184×44、搜索与头像触控区44×44，正文16、气泡上限 `min(340,floor(width×.68))`、上下6/左右11、时间11与勾13×11；日期22、含上下间距的行高34；输入33…132、发送/停止触控槽44×45、同体系可见圆盘33、输入圆角封顶16.5。上述 token 与实际消费均纳入审计，不能把图形字号当作无障碍触控 frame。

| 需求 | 当前实际执行的覆盖与本轮独立观测 | 保留的覆盖缺口 |
| --- | --- | --- |
| 松手刷新 | `testPullRefreshWaitsForReleaseAndCancelsShortPull` 对列表/聊天执行真实短拉和越线后按住2秒；按住请求0，越线采样58/55，松手距离222.67/180.67pt后请求0→20/1→2。源码只有 `dragEnded` 越过100pt后派发，`valueChanged` 和聊天 `didScroll` 不派发刷新；两项单测覆盖越线收回、迟到事件与只执行一次 | 退回阈值内取消是单测覆盖，未另做真实手势UI用例；请求为URLProtocol夹具，不是真机Hark流量 |
| 底栏与过期重登 | `testFloatingGlassTabsAndExpiredAccountReauthentication` 两色点击切换、滚动、系统Google浏览器授权/回调和恢复输入/“发送”；真实scene单测覆盖320/390/440宽、初始选择、内容下穿及push/pop显隐；3项LoginRecovery单测覆盖保存失败回滚、保留账号历史、读取失败不误标过期及错误分类 | 20pt图形和透明底板/材质类型由源码核验；实际模糊质感未目视。回调是loopback HTTPS，状态是fixture，单测用内存vault；未验设备Keychain或真实Hark。旧图的StoreError具体errno仍未知 |
| 顶栏/气泡/日期 | 两色短/长标题边界、搜索/信息/原生返回点击；3项ChatScaleLayout及5项MessageCellLayout单测均有执行，含完整气泡宽、TextKit末行/status不相交、LTR同行、RTL另行、中英/emoji/URL/尾随换行；两色树日期均22高 | UI宽度断言量incoming文字，不能说它直接量完整气泡；18pt图形、28pt可见头像、17/13字体、徽标14/20/6由源码支持，UI未直接量这些子视图。列表徽标合并无障碍，无专门尺寸/内容断言 |
| 输入/停止/长记录 | 保留一次真实键盘输入、完整值精确等待、发送/精确回包/清空断言；生成中真实点击停止。六行输入前后及截图后都断言整cell/文字可见；两色树为输入132、composer144、table底466、末cell345…454、正文357…434 | UI量44×45触控槽，可见33圆盘由单测支持；槽与field边界2pt重合不能说成圆盘遮挡。仅该模拟器夹具，不替代设备键盘、安全区或边缘返回 |
| 同步横幅/附件 | 两色HTTP503经生产同步路径显示，44高、与table隔4，真实关闭后返还52；附件实际打开/关闭、入口可命中；本轮独立量三列145正方形，横间隙2.7/2.3、纵2，满足2pt最小间隙 | UI原断言仅grid存在/cell>0及入口，无列数/间距断言；图为未授权占位网格，不是照片缩略图或导入。横幅高度区间只覆盖该503文案，不能推广至所有本地化/大字体 |

上述11项需求各自绑定已执行用例、当前源码行与真实断言表达式，详见仓库外 `~/.cache/hark-ci-evidence/50067086665/current-nonvisual-regression-audit.json`，SHA256 `b01758ed40a261e5554de4ecb54f6ebf9609e538ac80008882690c88c95ebd03`；可复查脚本为 `~/.cache/hark-tools/audit-current-preview-nonvisual.py`，输入表为同证据目录的 `nonvisual-audit-baseline-tables.json`。当前单测日志仍有1条测试窗口 appearance warning；UI日志无所扫描的约束/appearance诊断。没有把无诊断当作所有路径无问题。通用自定义sheet、旧版只读、approval、低额度pinned bar、附件条和实际照片缩略图仍缺少独立命名页；现有compact单测不等于横屏或多设备XCUITest。

本轮没有发现 token/约束数值不一致、当前源码声明用例漏跑、损坏/缺失截图或上述两次布局采样漂移；这只是所列范围内的非目视结论。实际玻璃质感、尺寸观感、留白、历史参考图对照及 iPhone13ProMax/iOS15.1.1 的真实网络、存储/Keychain、重登和触控仍待 Yahel 意见，未宣称视觉或真机通过。遵守“不改这份交付/不触发成功CI”的最新指令，**仅在本地更新本节，不提交或push该文档，不改变 `ee8bd1d` 交付或workflow**；其它实现/测试未改，main不合入，两份quick文件保持原摘要且未跟踪。goal保持active，后续仅按明确授权继续独立核对或收到具体反馈后修预览。

## 2026-12-17 · 次级页面与完整键盘区域补充核对

沿用“保留ee8bd1d交付、不合main、不重触发CI”的巡检授权，本轮补查10个当前提交源码文件、38处实际约束消费，并直接读取已核验原始UI ZIP中的配套无障碍树。未改生产、测试、workflow或已交付产物；这不是新一轮Simulator运行，也未重新生成图集或尝试将空白图像工具作为验收。

| 补充项目 | 当前 ee8bd1d / CI50067086665 的证据 | 结论边界 |
| --- | --- | --- |
| 欢迎/登录选择 | Google/Apple/邮箱与代理四个按钮均400×52pt；三种登录按钮连续排列无矩形交叠，最下代理底y712.3，底栏顶y850；当前fixture四个入口都在胶囊上方 | 只证明440pt宽这一页；欢迎用独立ScrollView，`setFloatingTabClearance`只更新已隐藏的table，当前没有窄屏欢迎截图或欢迎末内容滚动断言。不能据该大屏页推导全部屏宽安全 |
| 账号信息头 | 两色avatar均96×96，avatar底到标题顶12pt、标题底到邮箱顶4pt；无悬浮底栏覆盖；源码每次layout重新fitting header | `profileHeaderEstimate=210`只是初始估算，不能写成固定实测高度；table树末尾重复描述相同header矩形，不是出现第二个头像。名称/邮箱尺寸由树支持，不证明任意长文案不截断 |
| 设置列表 | 两色table到y956、胶囊底y914；当前row实际高63.7，和17/14字号、2pt间距源码消费相符 | `settingsRowEstimate=62`是估算，不能说实际固定62。现有UI仅切换到设置并截图，未滚到设置最后一行或点击设置账号；下穿布局不是末行可达性证据 |
| 包含输入辅助条的键盘边界 | 两色输入发送、生成停止、六行输入、过期重登共8页：composer底均y610；系统`SystemInputAssistantView`为y610…655，按键区y655…898。输入底≤604、发送/停止底610，均未进入辅助条 | 比原UI仅对照`app.keyboards`按键区的边界更严格；仍是这些既有截图的相邻树采样，不包含候选词文案变化、所有键盘种类或iOS15.1.1设备行为 |
| 邮箱页 | 未聚焦时三个表单控件实际高54；键盘后高53；邮箱/密码/登录纵向有序、横向均在0…440内。键盘工具栏顶y566，登录按钮底458，保留108pt | CSS52pt为最小高度，不是实际固定值。WebView延伸到窗口底，表单由WebKit滚动到可见；当前树不能证明验证码、长错误提示或设备旧WebKit所有状态 |
| 附件工具栏 | 两色照片/文件/取消按钮高均44；照片/文件矩形不交叠，底y922，窗口底余34pt | 系统sheet chrome保持OS fitting；没有授权照片、实际缩略图/选择导入或网格滚动到末项的视觉验收 |
| 通用自定义sheet | 源码scroll四边约束safe area、content宽等于frame，stack顶部24/底部16、最大宽480，动作最小52/取消最小44 | 仅源码约束覆盖，没有独立命名截图；不能拿系统附件sheet替代其动态内容/键盘状态验收 |

**新增待目视确认的账号信息footer候选。** 两色`account-info`树中网络说明footer为`(0,876,440,46)`；“未设置（系统代理）”副文字为`(40,878,125.3,17)`，与footer交叠125.3×17pt；“登录信息存储”标题为`(40,917.3,101.3,20.3)`，交叠101.3×4.7pt。这组矩形在代码CI50060080335和文档CI50067086665各自原始ZIP的两色树中均存在，因此不是仅本轮索引误配。但AX section footer frame、table缓存/屏外描述未必等于实际可见文字绘制区域，现有UI打开账号信息后就返回，没有滚动footer的断言；**目前只记录几何交叠候选，不宣称真实遮挡、已确定根因或已修复**。收到Yahel该页具体意见后在预览逐项处理，当前不改变交付。

报告为仓库外`~/.cache/hark-ci-evidence/50067086665/current-secondary-layout-audit.json`，SHA256 `9b4496a8b387850c10552a77347946e51dd486b69f759b7a49da4f7e3b118bbe`；复查脚本`~/.cache/hark-tools/audit-preview-secondary-layout.py`。本轮完成新的次级页面与输入辅助条证据核对，不重复标记同一反馈依赖为blocked；goal保持active。进度仅本地保留，未commit/push/触发CI；两个quick文件原摘要不变，实际视觉和iOS15.1.1真机验收仍未完成。

## 2026-12-17 · IPA 实际交付与功能优先续指令

Yahel最新要求“功能先完善，UI自由发挥不用纠结审美”，优先级为登录过期重登失败、下拉刷新提前触发、底栏液态玻璃，再到聊天/账号完整可用。先交付当前包，再继续功能闭环；不再将审美意见作为继续功能工作的前置条件。仍保留预览分支、不强推、不合main、不改仓库/App名、README非官方声明或图标；两个quick文件不提交不删除。此前“不改ee8bd1d交付”继续适用于这个已交付包，后续授权功能修复用新提交和独立CI，不重触发已成功run。

已从CI50067086665的原始artifact `17124916568` 重新验真并提取IPA，放入`/home/hatch/workspace/your_files/Hark-Stack-preview-ee8bd1d-iOS15-unsigned.ipa`，同时提供`.ipa.sha256`与`Hark-Stack-preview-ee8bd1d-notes.md`。原artifact为786,574字节、SHA256 `9b3d54ee7878e297a4f6667d94d30e7c96a6e47df63ed90b66cf11584ce9b9e0`；包为793,157字节、SHA256 `9228c9b77250b306be721a1f554c6c4cd96d9e09becb05a2bf3d76a3a72f2ae3`。完整run/head绑定、原ZIP/内部IPA全CRC、Info.plist最低15.0和Mach-O arm64/minos15.0.0本轮重新通过。此轮尝试额外下载遇到网络URLError，采用此前从CI取得并逐字节验真的原始ZIP，没有重建或重复触发。包为未签名，需按既有方式签名安装；不是已经完成iOS15.1.1装机。

| 三点反馈 | 当前包内的实现与证据 | 剩余验证/后续工作 |
| --- | --- | --- |
| 登录过期重登 | 本机保存与网络错误分开、保留具体原因；同目录rename；保存账号失败回滚vault且保留账号/历史，成功后才写系统cookie；读取vault失败不误标过期。3项LoginRecovery与浅深色系统浏览器重登UI通过 | 旧设备StoreError错误1没有底层errno，不能说具体设备根因已证实；真实Hark、网络/代理、设备存储/Keychain未验。继续优先审查真实重登失败/回滚/重试路径 |
| 下拉提前刷新 | valueChanged不派发，只实际松手且≥100pt发起；短拉/收回/迟到事件不重复。实际按住2秒，列表/聊天请求0，松手才增加；对应单测通过 | iOS15.1.1实际触控/服务未验；不将模拟器夹具请求当真实Hark |
| 悬浮玻璃底栏 | iOS15的systemThinMaterial悬浮胶囊/选中态/下穿内容，64高/最大360宽/20图形；初始选择、切换、push/pop和两色截图通过 | 不是新系统Liquid Glass API；设备安全区、键盘和实际材质观感尚未确认。后续按功能可用性处理，审美不再阻挡其它功能 |

交付核验记录在`~/.cache/hark-ci-evidence/50067086665/your-files-delivery.json`。本轮已先给出IPA可点击链接与三项状态，之后继续新授权功能任务；尚未收到可证明真实设备三项通过的结果。

## 2026-12-17 · 功能优先首轮：OAuth 429 不再导致登录崩溃

先交付上节ee8bd1d IPA后，继续最高优先级登录失败路径，确认`AuthService.startDesktopOAuth`对HTTP429的等待提示使用`(s + 59) / 60`。合法Int最大值秒数会在加59时trap，使限流响应变成应用崩溃，不能进入现有“登录失败/重试”。这不是旧设备StoreError错误1的已证明根因，而是本轮源码可确定的独立登录阻断边界。

本轮仅修此项：用UInt64解析非负秒数，按`seconds / 60 + (seconds % 60 == 0 ? 0 : 1)`向上取整；0…59仍显示秒、60以上显示分钟，缺失/负数/超出UInt64/非数字采用“请稍后重试”，不展示负等待时间。现有请求、Hark域名/TLS、手动重试与限流语义不变。OAuth启动新增可选HarkAPI注入点，正常调用仍创建原20秒客户端，供真实URLSession/URLProtocol回归驱动错误到成功路径；不碰账号、Keychain或生产系统cookie。

新增`OAuthRateLimitTests`三项：固定整数边界（含Int.max及UInt64.max）、无效/负/超范围响应头，以及真实生产OAuth启动方法依次接收429(Int.max)、429(-1)、200，确认两次可读HarkError后仍生成正确HTTPS app.hark.com授权代理地址、地区和新nonce；无隐式重复请求，provider/body/path保持正确。本地`git diff --check`通过，并用独立大整数算术交叉验证10,012个边界/随机值；这不是Swift运行。Linux无Xcode，新增测试及现有101项单测、6项XCUITest、46命名页/截图artifact、设备IPA须新预览提交完整CI，未以旧绿色放行新代码。ee8bd1d交付文件保持原摘要，不重触发旧成功run，不合main。

功能转向前完成的证据门槛负例检查也保留：临时副本基线同时被原gate和既有仓库外完整审计接受；20种损坏/错配/缺页负例中，原gate拒绝4种，另16种只由完整审计拒绝。包括仅PNG签名、CRC损坏/尾随垃圾、缺少/错设备/错用例hierarchy、时间倒置/过长、重复名称及错head/run/摘要；20种均被完整审计拒绝。内层用合成ZIP重新计算合成摘要隔离检测条件，没有将合成文件当GitHub产物或修改原证据。报告`~/.cache/hark-ci-evidence/50067086665/evidence-negative-case-audit.json`，SHA256 `0b4232c5a163c2cba98d17b870f33ea7d6a8944d9654798fdac303f57b4c1f70`；仅说明有限反例下的检测范围，不新增CI gate或宣称全面防错。

`1306e79ec6a0425b4e1abde9f6359f88b4c9819b` 已经核对远端为直接父 `ee8bd1d` 后，以 deploy key 普通快进推至预览；main 仍 `4bb870d`。本轮 [CI 50088436771](https://github.com/doimty/hark-stack/actions/runs/50088436771) 单测 `154427800714`、UI `154431210541` 已实际成功：104 项单测（含新增三项 OAuth 回归）、6 项 UI 声明与日志执行集合完全一致，53 个相关执行源文件与该 SHA 逐字节绑定。单测 artifact `17132397140` 为248,464字节、SHA256 `bfe83e3f58f475438b32d70b9d057b310f958fb1bc4c6a3ffdd3cbf44609c86c`；UI artifact `17136360701` 为62,334,755字节、SHA256 `09f155c4be4fee4311f1079b935df622632a9c09d960d62e215cdbd647c3e3f9`，均下载并核对 GitHub 摘要/字节/ZIP CRC。46 必需页齐全，53 PNG 完整解码且均1320×2868；六个底栏状态360×64、选中区174×52；浅深色过期重登恢复发送；列表/聊天越线按住采样57/55次，whileHeld均0，松手后夹具请求0→20/1→2。单测仍有一条测试窗口 appearance warning，UI未检出所扫描的约束/appearance诊断。证据在同run目录的 `ui-verified.json`、`source-binding.json`、`functional-geometry.json`。图像工具仍空白，未声称目视或真机通过。截至16:12 UTC，设备 IPA 任务 `154451470946` 仍 queued、无steps，不是已取消或失败；整轮尚未通过，不重触发，也不开始下一生产修复。

继续只读审查确认邮箱登录超时缺口：`WebLoginViewController.poll()` 先因 `checking` 或 `webView.isLoading` 返回，再判断600秒期限。若会话 fetch 一直不回传或页面持续加载，期限永远不执行，登录占用也无法通过超时回调释放；此为源码证据，不是已复现的真机故障。待本轮整轮成功后，优先修该判断顺序并测试卡住状态下的超时、只完成一次和重试释放，不以简单算术测试替代控制器路径。

16:13 UTC 终态为 completed/failure，原因是 IPA 排队取消：`154451470946` 于15:58:08…16:13:10等待约15分钟，`conclusion=cancelled`、`runner_id=0`、`steps=[]`；GitHub页面明确提示 “The job was not acquired by Runner of type hosted even after multiple attempts” / “Due to capacity constraints”，并有internal server error。不是设备编译或代码失败，但缺少本SHA的IPA，不能记作整轮成功。原单测/UI证据保留，终态记录为同目录 `terminal-triage.json`。依既有授权，仅以本进度文档提交重新触发完整预览CI，生产/测试/workflow不改，不重跑已经成功的旧run，完整全绿后再继续下一功能项；当前可交付包仍为ee8bd1d。

仅进度提交 `c1b1963b6edc22a769d272e84be332eaf1838fd4` 核对远端直接父1306e79后快进推预览，[CI50098629912](https://github.com/doimty/hark-stack/actions/runs/50098629912) 于16:37 UTC确认completed/failure。单测 `154463947631` 实际104项全passed，artifact `17137324007` 为249,430字节、SHA256 `9105c168721a9d74b05b03b9bb2f2caf6bdc3dc15af0a9466a75c6c7575e9742`，下载/摘要/CRC/日志逐用例已核对，原一条测试窗口appearance warning仍保留。UI `154468100137` 等待约15分钟后cancelled、runner_id=0、无steps；GitHub明确hosted runner未接单/容量不足/internal server error（correlation `532abaf1-25f7-464c-8aa4-1c3ce9dbba85`），IPA `154479707140` skipped。没有新增测试失败证据，也没有本轮截图或IPA，不能以1306e79的UI通过替代本轮整轮。证据在同run目录 `unit-verified.json` / `terminal-triage.json`。继续按既有排队取消授权仅提交本终态记录重触发；邮箱期限控制器修复与三项实际卡住状态回归只存仓库外草稿，未应用，等完整绿后再进入下一功能提交。main与原交付包未动，两份quick摘要不变。

## 待办顺序

1. 当前已交付文件为`your_files/Hark-Stack-preview-ee8bd1d-iOS15-unsigned.ipa`，对应CI50067086665全绿；该文件和旧run不改动、不重触发。OAuth429修复1306e79的CI50088436771单测/UI通过，IPA未获得runner即取消；本次只推进度终态记录重新触发完整预览CI，须104单测/6项UI/46页截图artifact/设备IPA全绿，再下载验真交付新包。之后优先修邮箱登录卡住时跳过期限、无法释放占用的问题。main仍`4bb870d`，不合入；正常success记录与下一功能提交合并，不为补一次success制造docs-only循环。
2. 采用最新功能优先顺序：先检查和修复登录过期重登失败路径，再复核下拉提前触发、底栏交互，之后聊天/账号完整可用；不为等待审美反馈空转。OAuth 429、Rust Cookie边界及照片内存等按功能影响排序，避免抢占前述阻断项。
3. Yahel 待真机验证本轮过期账号重新授权、按住/短拉/松手刷新、浅深色底栏模糊/滚动/切换，以及聊天/账号功能；保留账号信息网络footer的AX几何交叠候选、窄屏欢迎及设置末行可达性覆盖缺口，实际问题未证实。iPhone13ProMax/iOS15.1.1的真实网络、存储、键盘/安全区、账号信息push-pop与边缘返回单独记录；当前仅声明竖屏，不把compact单测当横屏验收。设备确认不阻挡已授权功能修复；具体反馈到来再逐项处理，不提前合main或冒称真机通过。
4. 继续逐项核验 Apple/Google/邮箱登录、聊天收发与中断、附件、多账号和额度；静态审查或模拟器测试不代表真实 Hark 或真机行为。

已有未跟踪文件 `quick-optimize-ui.md` 和 `quick-review.md` 不提交、不删除。不把模拟器测试、编译或静态检查当作 iOS 15.1.1 真机验收。仓库名、App 名、README 非官方声明及图标均不在本轮修改范围。
