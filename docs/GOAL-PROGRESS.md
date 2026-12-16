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

## 待办顺序

1. 先取得本轮图片账号隔离的独立 CI 终态，失败先读日志修复；成功才进入下一项。CI 观察超时或暂时查不到不是运行失败，不因此另开运行。
2. 优先按上面的自审查排序检查重登任务槽，其次气泡末行布局，均每轮一个小任务、一个提交、一次快进推 main，并等待 CI 成功。
3. Yahel 待真机验证顶栏与输入栏：iPhone 13 Pro Max / iOS 15.1.1 的浅/深色、长标题、横屏、账号信息 push/pop 与边缘返回、单/多行输入、附件条、键盘与底部安全区。开发继续后续项，真机结果单独记录。
4. 继续逐项核验 Apple/Google/邮箱登录、聊天收发与中断、附件、多账号和额度；静态审查或模拟器测试不代表真实 Hark 或真机行为。

已有未跟踪文件 `quick-optimize-ui.md` 和 `quick-review.md` 不提交、不删除。不把模拟器测试、编译或静态检查当作 iOS 15.1.1 真机验收。仓库名、App 名、README 非官方声明及图标均不在本轮修改范围。
