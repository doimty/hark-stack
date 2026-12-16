# UIKit 统一尺寸与截图验收

2026-12-16，针对 Yahel 的顶栏、气泡、停止按钮、输入栏、同步提示及全局尺寸反馈。生产 UIKit 的唯一尺寸入口是 `ios/HarkStack/UI/Theme.swift`；控制器、cell、sheet、登录 HTML 均引用其字号、间距、图标、圆角和组件尺寸。零值、布局倍数、绘图内部路径坐标、动画时长及业务数量不属于独立 UI 尺寸。

## Token 表（pt）

| 类别 | Token / 值 | 用途与依据 |
| --- | --- | --- |
| 间距 | `Space` = 1 / 2 / 4 / 6 / 8 / 12 / 16 / 20 / 24 / 32 | 2pt 基础阶梯；1pt 用于细线，6pt 保留 TG 面板外 inset；像素线用 `1 / screen.scale` |
| 字号 | 时间 11、说明/副标题/日期/横幅 13、细节/徽标 14、列表预览 15、气泡 16、标题/表单/输入 17、sheet 20、账号名称 22、欢迎标题 28 | TG 标题 17/13、时间/勾 11；气泡 16 是本次缩小适配，保留系统原生行高 |
| 图标 | 小图标 12、导航 18、附件 20、发送 15、停止 11、横幅 16、网格占位 24 | 图形与触控区分开；附件比 TG 原版 26 缩小，回应图标过大反馈 |
| 头像 | 列表 54、聊天顶栏 28、账号信息 96；对应 initial 22/13/38 | TG 列表 54；顶栏 TG 原值 37，Hark 按本次反馈改 28 |
| 触控 | 导航/关闭/消息操作 44，表单行 52；附件槽 40×45、发送/停止槽 44×45 | 保留 TG composer 槽比例，按钮可见圆盘固定 33×33 |
| 圆角 | 6 / 12 / 14 / 16 / 22；圆盘/日期用半高 | 气泡 16、连组 6；玻璃输入框圆角封顶 16.5，多行时不扩大 |
| 顶栏 | 系统导航行 44；玻璃高 40，标题首选宽 184，窄屏自动收缩，内 inset 12；搜索/头像共享 88pt 组 | 17/13 两行可容纳在 40pt 内；返回仍使用 UIKit 原生 back item/边缘返回，背景统一胶囊；不同于旧 206×44 标题加两个独立大头像/搜索胶囊 |
| 气泡 | 最大 `min(340, floor(viewWidth × .68))`；最小 40；文本 inset 上下 6、左右 11；分组间 6、组内 2 | TG text inset 6/11；`.68` 与 340 上限是本次收窄适配，**不是** TG 原版宽度参数 |
| 时间/勾 | 时间 11、勾 13×11；正文与状态保留 6；右 8、底 5 | LTR 按 TextKit 末行宽度同行，放不下或含 RTL 时另留状态行；保留尾随换行高度 |
| 日期 | 13 medium、高 22、左右 6、上下行间隙各 6 | 对照 TG date header 的 22/6/13，避免日期比正文更突出 |
| 输入栏 | 单行 33，最大 132；外上下各 6，最低面板 45；左槽 42；文本 inset 5.5 / 13 / 6.5 / 13 | TG compact 的 31+内部上下 1 = 33；上下 6、左右 42，保留系统键盘/安全区布局 |
| 附件 | 三列、间隙 2；工具栏图形 20、文字 15；附件条 inset 6/8，移除按钮至少高 44 | 网格、sheet、输入栏使用同一阶梯，避免独立放大 |
| 横幅 | 文字 13、图形 16、关闭触控 44；最小高 44、最多两行，inset 上下 6/左右 12 | 聊天独立 header row 推挤 table；关闭收回空间，日期/首气泡不被浮层盖住 |
| 列表徽标 | 最小直径 20、文字 14 regular、左右 6 | TG 20/14；fixture 同时呈现 1/12/99+ 与静音状态 |

## 固定 Telegram 源码依据

所有链接固定于 `871072ba95ce3186b27bd8a20158cbc783258cc8`，不引用随时间变化的 master。

| 源文件与行号 | 实际源码参数 | Hark 使用方式 |
| --- | --- | --- |
| [ChatTextInputPanelNode L371](https://github.com/TelegramMessenger/Telegram-iOS/blob/871072ba95ce3186b27bd8a20158cbc783258cc8/submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Sources/ChatTextInputPanelNode.swift#L371)；L396 / L809 / L1369 | 17pt compact 最低文本 31；内部上下 1；左右 13；panel 上下 6 / 左右 42 | 33pt field、同外 inset，文本垂直居中适配 UIKit |
| 同文件 [L2502](https://github.com/TelegramMessenger/Telegram-iOS/blob/871072ba95ce3186b27bd8a20158cbc783258cc8/submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Sources/ChatTextInputPanelNode.swift#L2502) / L2518 / L2576 | attachment slot 40、attachment image 26×26、action slot 44 | 槽保持 40/44，附件可见图形缩至 20 |
| [ChatTextInputActionButtonsNode L331](https://github.com/TelegramMessenger/Telegram-iOS/blob/871072ba95ce3186b27bd8a20158cbc783258cc8/submodules/TelegramUI/Components/Chat/ChatTextInputActionButtonsNode/Sources/ChatTextInputActionButtonsNode.swift#L331) | background 高 33、inner width 减 11、半高圆角 | 自绘 33pt disc，send/stop 共享；不依赖 UIButton.Configuration 自适应背景 |
| [ChatTitleView L26](https://github.com/TelegramMessenger/Telegram-iOS/blob/871072ba95ce3186b27bd8a20158cbc783258cc8/submodules/TelegramUI/Components/ChatTitleView/Sources/ChatTitleView.swift#L26) | 标题 17 semibold、副标题 13 | 顶栏 17/13，固定材质和尺寸阶梯 |
| [ChatAvatarNavigationNode L78](https://github.com/TelegramMessenger/Telegram-iOS/blob/871072ba95ce3186b27bd8a20158cbc783258cc8/submodules/TelegramUI/Components/Chat/ChatAvatarNavigationNode/Sources/ChatAvatarNavigationNode.swift#L78) | 头像 37 | 明确适配为 28，不把它当 TG 原值 |
| [ChatMessageItemCommon L139](https://github.com/TelegramMessenger/Telegram-iOS/blob/871072ba95ce3186b27bd8a20158cbc783258cc8/submodules/TelegramUI/Components/Chat/ChatMessageItemCommon/Sources/ChatMessageItemCommon.swift#L139) | widthFill .85、min 40×35、text inset top 6+pixel / left 11 / bottom 6-pixel / right 11；图片圆角 16 | 使用 6/11 文本 inset、40 最小宽、16 圆角；Hark 最大宽 .68/340 单列适配 |
| [ChatMessageTextBubbleContentNode L653](https://github.com/TelegramMessenger/Telegram-iOS/blob/871072ba95ce3186b27bd8a20158cbc783258cc8/submodules/TelegramUI/Components/Chat/ChatMessageTextBubbleContentNode/Sources/ChatMessageTextBubbleContentNode.swift#L653) / L675 / L734 | text 内部 inset 2/2/5/2；含 RTL 时禁同行 status；否则按末行 trailing width 浮动状态 | 使用真实显示 TextKit line fragments 算状态空间，保留 RTL 独立状态行 |
| [ChatMessageDateAndStatusNode L358](https://github.com/TelegramMessenger/Telegram-iOS/blob/871072ba95ce3186b27bd8a20158cbc783258cc8/submodules/TelegramUI/Components/Chat/ChatMessageDateAndStatusNode/Sources/ChatMessageDateAndStatusNode.swift#L358) / L533 / L592 | check 与 date font `floor(base×11/17)`，status width `floor(base×13/17)` | 时间 11、勾 13×11；无需放大到正文大小 |
| [ChatMessageDateHeader L319](https://github.com/TelegramMessenger/Telegram-iOS/blob/871072ba95ce3186b27bd8a20158cbc783258cc8/submodules/TelegramUI/Components/Chat/ChatMessageItemImpl/Sources/ChatMessageDateHeader.swift#L319) / L358 | font `floor(base×13/17)` medium、height 22、horizontal 6 | 日期 13 medium / 22 / 6 |
| [ChatListItem L2066](https://github.com/TelegramMessenger/Telegram-iOS/blob/871072ba95ce3186b27bd8a20158cbc783258cc8/submodules/ChatListUI/Sources/Node/ChatListItem.swift#L2066) / L2337 / L3848 | badge font `floor(base×14/17)`、diameter `floor(base×20/17)`、avatar `54/17×base` | badge 14 / 20、avatar 54 |

Yahel 此前的 Telegram 图片未随恢复上下文附上，当前磁盘也未定位到原图；本轮依据明确反馈及以上实际下载的固定源码校准，不声称已经复看旧参考图。玻璃为 iOS 15 的 `systemThinMaterial`、统一动态填充和像素描边；不宣称实现新系统专用的 Liquid Glass API。

## 验证与证据规则

1. 当前 Linux 无 Xcode/Simulator。独立 `feat/ui-scale-preview` 分支运行现有 Actions，预览期间 main 保持已完整通过的基线。
2. 运行真实生产控制器/ChatService，测试 fixture 仅替换 Debug Simulator 网络和账号；保持真实 WebKit 邮箱表单、系统 OAuth 浏览器、XCUITest 元素点击和键盘输入。新增持续生成/同步 HTTP 503 边界，点击停止/关闭而不是直接伪造界面状态。
3. 原 20 个登录/列表/聊天/键盘/发送/附件页面保留，增加浅/深色账号信息、生成中、停止后、同步失败和关闭后，共 30 个命名截图门槛；失败同样上传 xcresult/log/现场图。
4. 新增 UIKit 几何回归：发送/停止 33pt 可见圆盘、44pt 槽；320/390/844pt 窄宽、多行输入上限与圆角；真实导入失败触发横幅、推挤 transcript、关闭还原；气泡中英、RTL、尾随换行与时间戳不重叠。
5. 预览运行成功后实际下载摘要一致的 artifact，逐张看浅/深色关键截图，记录比例、遮挡、留白。测试绿不能代替目视检查；若不合格继续修复预览。
6. 截图合格后才普通快进 main，再等该 SHA 的单元测试、UI、截图门槛/产物、设备 IPA 全绿。模拟器与设备编译均不是 iPhone 13 Pro Max / iOS 15.1.1 真机验收。

当前状态：本地实现/测试草稿，待预览 Actions 编译、模拟点击和逐张截图检查；尚未推送 UI 至 main，尚未真机验收。
