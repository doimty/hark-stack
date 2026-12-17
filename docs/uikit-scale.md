# UIKit 统一尺寸与截图验收

2026-12-16，针对 Yahel 的顶栏、气泡、停止按钮、输入栏、同步提示及全局尺寸反馈。生产 UIKit 的唯一尺寸入口是 `ios/HarkStack/UI/Theme.swift`；控制器、cell、sheet、登录 HTML 均引用其字号、间距、图标、圆角和组件尺寸。零值、布局倍数、绘图内部路径坐标、动画时长及业务数量不属于独立 UI 尺寸。

## Token 表（pt）

| 类别 | Token / 值 | 用途与依据 |
| --- | --- | --- |
| 间距 | `Space` = 1 / 2 / 4 / 6 / 8 / 12 / 16 / 20 / 24 / 32 | 2pt 基础阶梯；1pt 用于细线，6pt 保留 TG 面板外 inset；像素线用 `1 / screen.scale` |
| 字号 | 时间 11、说明/副标题/日期/横幅 13、细节/徽标 14、列表预览 15、气泡 16、标题/表单/输入 17、sheet 20、账号名称 22、欢迎标题 28 | TG 标题 17/13、时间/勾 11；气泡 16 是本次缩小适配，保留系统原生行高 |
| 图标 | 小图标 12、导航 18、附件 20、发送 15、停止 11、横幅 16、网格占位/系统 tab 24 | 图形与触控区分开；附件比 TG 原版 26 缩小，回应图标过大反馈 |
| 头像 | 列表 54、聊天顶栏 28、账号信息 96；对应 initial 22/13/38 | TG 普通列表上限 60，导航过渡目标 54；Hark 列表保持 54 的紧凑适配；顶栏 TG 原值 37，Hark 按本次反馈改 28 |
| 触控 | 导航/关闭/消息操作 44，表单行 52；附件槽 40×45、发送/停止槽 44×45 | 保留 TG composer 槽比例，按钮可见圆盘固定 33×33 |
| 圆角 | 6 / 12 / 14 / 16 / 22；圆盘/日期用半高 | 气泡 16、连组 6；玻璃输入框圆角封顶 16.5，多行时不扩大 |
| 顶栏 | 竖屏导航行 44 / 玻璃 40；紧凑导航行 32 / 玻璃 28、只显示主标题；标题首选宽 184（紧凑 120）、最小 96，窄屏自动收缩，内 inset 12；搜索/头像共享 88pt 组 | 17/13 两行可容纳在 40pt 内；标题同时提供 fitting size 与随可用空间更新的明确宽度约束，避免长文字在 Auto Layout fitting 中撑宽胶囊；紧凑高度对齐 UIKit 导航栏，返回仍用原生 back item/边缘返回；不同于旧 206×44 标题加两个独立大头像/搜索胶囊 |
| 气泡 | 最大 `min(340, floor(viewWidth × .68))`；最小 40；文本 inset 上下 6、左右 11；分组间 6、组内 2 | TG text inset 6/11；`.68` 与 340 上限是本次收窄适配，**不是** TG 原版宽度参数 |
| 时间/勾 | 时间 11、勾 13×11；正文与状态保留 6；右 8、底 5 | LTR 按 TextKit 末行宽度同行，放不下或含 RTL 时另留状态行；保留尾随换行高度 |
| 日期 | 13 medium、高 22、左右 6、上下行间隙各 6 | 对照 TG date header 的 22/6/13，避免日期比正文更突出 |
| 输入栏 | 单行 33，最大 132；外上下各 6，最低面板 45；左槽 42；文本 inset 5.5 / 13 / 6.5 / 13 | TG compact 的 31+内部上下 1 = 33；上下 6、左右 42，保留系统键盘/安全区布局 |
| 附件 | 三列、间隙 2；工具栏图形 20、文字 15；附件条 inset 6/8，移除按钮至少高 44 | 网格、sheet、输入栏使用同一阶梯，避免独立放大 |
| 横幅 | 文字 13、图形 16、关闭触控 44；最小高 44、最多两行，inset 上下 6/左右 12 | 聊天独立 header row 推挤 table；关闭收回空间，日期/首气泡不被浮层盖住 |
| 列表徽标 | 最小直径 20、文字 14 regular、左右 6 | TG 20/14；fixture 同时呈现 1/12/99+ 与静音状态 |
| 邮箱页 | 行高 body 1.35 / heading 1.25 / notice 1.45；标题字距 −0.5、焦点内线 1.5 / 外晕 3 | 从原登录 CSS 保留值迁入 Theme，避免字号之外仍散落独立尺寸；tab 标题共用 11pt 字号 |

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
| [ChatMessageTextBubbleContentNode L653](https://github.com/TelegramMessenger/Telegram-iOS/blob/871072ba95ce3186b27bd8a20158cbc783258cc8/submodules/TelegramUI/Components/Chat/ChatMessageTextBubbleContentNode/Sources/ChatMessageTextBubbleContentNode.swift#L653) / [L676–686](https://github.com/TelegramMessenger/Telegram-iOS/blob/871072ba95ce3186b27bd8a20158cbc783258cc8/submodules/TelegramUI/Components/Chat/ChatMessageTextBubbleContentNode/Sources/ChatMessageTextBubbleContentNode.swift#L676) | text 内部 inset 2/2/5/2；含 RTL 时将 trailing width 设为 10000，另排 status；否则将末行宽传给 `.trailingContent` | 使用真实显示 TextKit line fragments 算状态空间，保留 RTL 独立状态行 |
| [ChatMessageDateAndStatusNode L358](https://github.com/TelegramMessenger/Telegram-iOS/blob/871072ba95ce3186b27bd8a20158cbc783258cc8/submodules/TelegramUI/Components/Chat/ChatMessageDateAndStatusNode/Sources/ChatMessageDateAndStatusNode.swift#L358) / L533 / L592 | check 与 date font `floor(base×11/17)`，status width `floor(base×13/17)` | 时间 11、勾 13×11；无需放大到正文大小 |
| [ChatMessageDateHeader L319](https://github.com/TelegramMessenger/Telegram-iOS/blob/871072ba95ce3186b27bd8a20158cbc783258cc8/submodules/TelegramUI/Components/Chat/ChatMessageItemImpl/Sources/ChatMessageDateHeader.swift#L319) / L358 | font `floor(base×13/17)` medium、height 22、horizontal 6 | 日期 13 medium / 22 / 6 |
| [ChatListItem L2066](https://github.com/TelegramMessenger/Telegram-iOS/blob/871072ba95ce3186b27bd8a20158cbc783258cc8/submodules/ChatListUI/Sources/Node/ChatListItem.swift#L2066) / [L2321](https://github.com/TelegramMessenger/Telegram-iOS/blob/871072ba95ce3186b27bd8a20158cbc783258cc8/submodules/ChatListUI/Sources/Node/ChatListItem.swift#L2321) / L2337 / L3848 | badge font `floor(base×14/17)`、diameter `floor(base×20/17)`；普通 avatar `min(60, floor(base×60/17))`，inline navigation 过渡目标 `floor(base×54/17)` | badge 14 / 20；列表 avatar 54 是 Hark 的紧凑适配，不称为 TG 普通列表原值 |

玻璃为 iOS 15 的 `systemThinMaterial`、统一动态填充和像素描边；不宣称实现新系统专用的 Liquid Glass API。

## 历史参考图定位

恢复时图片没有出现在会话上下文；后续在本地媒体库 `user/media_library/image/` 找到原始文件，以本地 OCR 识别出 NAGRAM 聊天、列表、附件页面，以及此次 22:09 / 22:10 的 Hark 反馈页。下面的完整摘要也是图片文件名去掉 `.jpg` 后的值，各文件均为 1284×2778px；只列页面用途，不将历史聊天内容写入仓库。

| 用途 | SHA256 / 本地相对路径 |
| --- | --- |
| NAGRAM 聊天顶栏、气泡与输入区参考 | `04/042c4b910288fdae2a671ab715fa8fa7910772d0790421a3ad8967dd7eb4911f.jpg` |
| NAGRAM 列表与徽标参考 | `39/3963ab32d142a1b4e7e672e831be0cf555495ba7de2bf93b1692ed8c52f72f51.jpg` |
| NAGRAM 附件页面参考 | `93/93f5b8995f854bcc8dbaf13964a2998cce7eed9f65b24363593990bc8595c62d.jpg` |
| 22:09 Hark 生成中反馈 | `24/2478fb643919a657511e65a7b355719e959eb82d537f37828a1e2992751b49ec.jpg` |
| 22:10 Hark 同步失败反馈 | `89/89489056b26b90c348f2a252c251a01f863897271d37498937e0cda84d076e57.jpg` |

本地 OCR 记录位于仓库外 `/home/hatch/.cache/hark-ui-reference/historical-image-ocr.json`，仅用于定位来源。当前图片查看工具仍未呈现可辨认图像，尚未目视确认参考图的玻璃边界或逐张对照新 UI；不能把 OCR 文字框当作实际控件尺寸，也不能把 NAGRAM 截图参数冒称 Telegram 官方源码参数。上表来源定位不等于视觉验收通过，仍须按下述规则检查实际截图后才放行 main。

## 验证与证据规则

1. 当前 Linux 无 Xcode/Simulator。独立 `feat/ui-scale-preview` 分支运行现有 Actions，预览期间 main 保持已完整通过的基线。
2. 运行真实生产控制器/ChatService，测试 fixture 仅替换 Debug Simulator 网络和账号；保持真实 WebKit 邮箱表单、系统 OAuth 浏览器、XCUITest 元素点击和键盘输入。新增持续生成/同步 HTTP 503 边界，点击停止/关闭而不是直接伪造界面状态。
3. 原 20 个登录/列表/聊天/键盘/发送/附件页面保留，增加浅/深色账号信息、生成中、停止后、同步失败和关闭后，再增加浅/深色长标题与长记录多行输入，共 34 个命名截图门槛；每个截图同时保存对应无障碍树，供核对实际 frame；失败同样上传 xcresult/log/现场图。长标题由同一账号 fixture 设置真实账号备注，检查截断后标题仍在 184×44pt 内，实际点击右侧搜索并取消、点击头像进入账号信息再返回。长记录夹具在既有四条消息前追加 24 条消息，实际聚焦键盘并输入六行文字，检查输入栏增长后末条消息仍完整位于 transcript 可视区域，输入栏上限仍为 132pt；不能用短记录和 table/composer 边界不相交代替这项滚动验证。
4. 新增 UIKit 几何回归：发送/停止 33pt 可见圆盘、44pt 槽；320/390/844pt 窄宽、多行输入上限与圆角；真实导入失败触发横幅、推挤 transcript、关闭还原；气泡中英、RTL、尾随换行与时间戳不重叠。标题回归把真实导航控制器放入父容器，向整个导航控制器切换 regular/compact/regular，验证标题与玻璃高度、原生返回背景 40/28 及右侧控件不相交；颜色变化时重新解析返回背景。目前 Info.plist 仅支持竖屏，这项 compact 是受限空间的 UIKit 几何回归，不代表实际旋转或横屏截图验收。
5. 预览运行成功后实际下载摘要一致的 artifact，逐张看浅/深色关键截图，记录比例、遮挡、留白。测试绿不能代替目视检查；若不合格继续修复预览。
6. 截图合格后才普通快进 main，再等该 SHA 的单元测试、UI、截图门槛/产物、设备 IPA 全绿。模拟器与设备编译均不是 iPhone 13 Pro Max / iOS 15.1.1 真机验收。

当前状态：`9989895` / CI 49919698187 已完整通过 95 项单测、3 项 UI 测试、32 个命名页面（36 PNG 及 32 份配套 hierarchy）与设备 IPA，标题实际为 184×44pt。新增回归提交 `6a653df` / CI 49924508174 的单测及原三项 UI 通过，但长记录六行输入实际失败：输入栏升至 132pt 后 table 底为 466pt，末条文本延伸到 533pt，67pt 落到输入栏后方。修复 `471d62f` 在文本变更前记录底部状态、输入栏布局后保持末条可见，并限定消息列表滚动 delegate 的来源；其 CI 49931035605 单测 95/0、原三项 UI 及长记录浅色通过，深色可见性等待超时，IPA 跳过。已核对摘要的 34 命名页 / 39 PNG 和配套 hierarchy 显示两色末条文本均在 357…434pt、table 底为 466pt，不能将该超时直接归因为遮挡。本轮仅把每次谓词内两个 frame 各读取一次、可见性等待由 5 秒增至 15 秒，附上查询耗时、frame 和 hittable 观测；保留全部原边界条件、完整文字高度、132pt 输入上限与 34 页门槛，并增加截图后的直接边界断言。快照往返耗尽等待预算仍是待证实假设，新测试须独立完整 CI。图片查看工具仍返回占位，实际逐张目视核对未完成。尚未推送 UI 至 main，尚未真机验收。

续核 `ce13452` / CI 49937460762：95 项单测及原三项 UI 通过；长记录浅色初始/六行等待均通过、观测耗时 1.02/1.26 秒，截图后再次读取只读 UITextView 的 `isHittable` 抛出 activation point invalid，深色未执行，缺少该页截图，IPA 跳过。本轮将文字 query 限定在末条 cell 内，可点击性检查真实 cell，同时在等待和截图后要求整行及文字上下边界全部位于 transcript 内，避免只读文字激活点不稳定，也覆盖状态行；六行输入、文字高度、输入上限、键盘/composer 边界及 34 页门槛全部保留。尚待新提交的完整 CI 和实际逐张视觉验收；不以已有浅色坐标或旧轮 CI 放行 main。
