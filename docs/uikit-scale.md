# UIKit 统一尺寸与截图验收

2026-12-16，针对 Yahel 的顶栏、气泡、停止按钮、输入栏、同步提示及全局尺寸反馈。生产 UIKit 的唯一尺寸入口是 `ios/HarkStack/UI/Theme.swift`；控制器、cell、sheet、登录 HTML 均引用其字号、间距、图标、圆角和组件尺寸。零值、布局倍数、绘图内部路径坐标、动画时长及业务数量不属于独立 UI 尺寸。

## Token 表（pt）

| 类别 | Token / 值 | 用途与依据 |
| --- | --- | --- |
| 间距 | `Space` = 1 / 2 / 4 / 6 / 8 / 12 / 16 / 20 / 24 / 32 | 2pt 基础阶梯；1pt 用于细线，6pt 保留 TG 面板外 inset；像素线用 `1 / screen.scale` |
| 字号 | 时间 11、说明/副标题/日期/横幅 13、细节/徽标 14、列表预览 15、气泡 16、标题/表单/输入 17、sheet 20、账号名称 22、欢迎标题 28 | TG 标题 17/13、时间/勾 11；气泡 16 是本次缩小适配，保留系统原生行高 |
| 图标 | 小图标 12、导航 18、附件/悬浮 tab 20、发送 15、停止 11、横幅 16、网格占位 24 | 图形与触控区分开；附件比 TG 原版 26 缩小，回应图标过大反馈 |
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
| 悬浮底栏 | `TabBar` 高 64、最大宽 360、侧边至少 16、距底部安全区 8；内选中胶囊 inset 6、高 52；图形 20、图框 24、字 11、间隔 2；列表滚动余量 80 | Yahel 2026-12-17 10:52 真机反馈后的 iOS 15 适配；高 64 = 52 操作行 + 上下各 6，沿用现有间距和触控阶梯。`UIVisualEffectView/systemThinMaterial`，无实色全宽底板；不冒称 TG 原始或新系统 Liquid Glass 参数 |
| 刷新门槛 | `Refresh.releaseDistance` = 100 | 以一次拖动开始时的 adjusted top inset 为基准；仅松手时越线才派发刷新，UIKit 原生控制器继续提供拉伸/进度。100 是 Hark 行为阈值，不是 TG 源码参数 |
| 邮箱页 | 行高 body 1.35 / heading 1.25 / notice 1.45；标题字距 −0.5、焦点内线 1.5 / 外晕 3 | 从原登录 CSS 保留值迁入 Theme，避免字号之外仍散落独立尺寸；tab 标题共用 11pt 字号 |

## 固定 Telegram 源码依据

所有链接固定于 `871072ba95ce3186b27bd8a20158cbc783258cc8`，不引用随时间变化的 master。

| 源文件与行号 | 实际源码参数 | Hark 使用方式 |
| --- | --- | --- |
| [ChatTextInputPanelNode L371](https://github.com/TelegramMessenger/Telegram-iOS/blob/871072ba95ce3186b27bd8a20158cbc783258cc8/submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Sources/ChatTextInputPanelNode.swift#L371)；L396–416 / L809 / L1369 | 17pt compact 最低文本 31；内部上下 1、左右 13；real inset 在 17pt 时上下 4.5/5.5；panel 上下 6 / 左右 42 | `31+1+1=33` field；UIKit 文本 inset 为 `4.5+1=5.5` / `5.5+1=6.5`、左右 13，同外 inset |
| 同文件 [L2502](https://github.com/TelegramMessenger/Telegram-iOS/blob/871072ba95ce3186b27bd8a20158cbc783258cc8/submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Sources/ChatTextInputPanelNode.swift#L2502) / L2518 / L2576 | attachment slot 40、attachment image 26×26、action slot 44 | 槽保持 40/44，附件可见图形缩至 20 |
| [ChatTextInputActionButtonsNode L331](https://github.com/TelegramMessenger/Telegram-iOS/blob/871072ba95ce3186b27bd8a20158cbc783258cc8/submodules/TelegramUI/Components/Chat/ChatTextInputActionButtonsNode/Sources/ChatTextInputActionButtonsNode.swift#L331) | background 高 33、inner width 减 11、半高圆角 | 自绘 33pt disc，send/stop 共享；不依赖 UIButton.Configuration 自适应背景 |
| [ChatTitleView L26](https://github.com/TelegramMessenger/Telegram-iOS/blob/871072ba95ce3186b27bd8a20158cbc783258cc8/submodules/TelegramUI/Components/ChatTitleView/Sources/ChatTitleView.swift#L26) | 标题 17 semibold、副标题 13 | 顶栏 17/13，固定材质和尺寸阶梯 |
| [ChatAvatarNavigationNode L78](https://github.com/TelegramMessenger/Telegram-iOS/blob/871072ba95ce3186b27bd8a20158cbc783258cc8/submodules/TelegramUI/Components/Chat/ChatAvatarNavigationNode/Sources/ChatAvatarNavigationNode.swift#L78) | 头像 37 | 明确适配为 28，不把它当 TG 原值 |
| [ChatMessageItemCommon L139](https://github.com/TelegramMessenger/Telegram-iOS/blob/871072ba95ce3186b27bd8a20158cbc783258cc8/submodules/TelegramUI/Components/Chat/ChatMessageItemCommon/Sources/ChatMessageItemCommon.swift#L139)；L140–147 | compact 的 width fill 含 inset 36、boundary 500、free factor .85；min 40×35；text inset top 6+pixel / left 11 / bottom 6-pixel / right 11；图片圆角 16、timestamp header 34 | 使用对称 6/11 文本 inset、40×35 最小尺寸、16 圆角及 34pt 日期行；Hark 最大宽 .68/340 是单列适配，不等同 TG 宽度算法 |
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
6. Yahel 2026-12-17 10:52 的最新指令限定本轮只推预览，**即使 CI/截图核查通过也不合 main，等待她装机确认**。此前“截图合格后快进 main”的步骤暂停；未来推进仍需另外取得授权及 main 独立完整 CI。模拟器与设备编译均不是 iPhone 13 Pro Max / iOS 15.1.1 真机验收。

当前状态：`9989895` / CI 49919698187 已完整通过 95 项单测、3 项 UI 测试、32 个命名页面（36 PNG 及 32 份配套 hierarchy）与设备 IPA，标题实际为 184×44pt。新增回归提交 `6a653df` / CI 49924508174 的单测及原三项 UI 通过，但长记录六行输入实际失败：输入栏升至 132pt 后 table 底为 466pt，末条文本延伸到 533pt，67pt 落到输入栏后方。修复 `471d62f` 在文本变更前记录底部状态、输入栏布局后保持末条可见，并限定消息列表滚动 delegate 的来源；其 CI 49931035605 单测 95/0、原三项 UI 及长记录浅色通过，深色可见性等待超时，IPA 跳过。已核对摘要的 34 命名页 / 39 PNG 和配套 hierarchy 显示两色末条文本均在 357…434pt、table 底为 466pt，不能将该超时直接归因为遮挡。本轮仅把每次谓词内两个 frame 各读取一次、可见性等待由 5 秒增至 15 秒，附上查询耗时、frame 和 hittable 观测；保留全部原边界条件、完整文字高度、132pt 输入上限与 34 页门槛，并增加截图后的直接边界断言。快照往返耗尽等待预算仍是待证实假设，新测试须独立完整 CI。图片查看工具仍返回占位，实际逐张目视核对未完成。尚未推送 UI 至 main，尚未真机验收。

续核 `ce13452` / CI 49937460762：95 项单测及原三项 UI 通过；长记录浅色初始/六行等待均通过、观测耗时 1.02/1.26 秒，截图后再次读取只读 UITextView 的 `isHittable` 抛出 activation point invalid，深色未执行，缺少该页截图，IPA 跳过。本轮将文字 query 限定在末条 cell 内，可点击性检查真实 cell，同时在等待和截图后要求整行及文字上下边界全部位于 transcript 内，避免只读文字激活点不稳定，也覆盖状态行；六行输入、文字高度、输入上限、键盘/composer 边界及 34 页门槛全部保留。尚待新提交的完整 CI 和实际逐张视觉验收；不以已有浅色坐标或旧轮 CI 放行 main。

旧基线验证 `dc92906` / [CI 49941405143](https://github.com/doimty/hark-stack/actions/runs/49941405143)：整轮 completed/success，95 项单测、4 项 UI 测试、34 命名页面/39 PNG 及 34 配套 hierarchy、arm64/iOS 15.0 设备 IPA 全部核验通过。浅深色六行输入后的整行均在 y=345…454、文字在 357…434、table 底为 466pt；完整 cell 命中、整行及文字边界、132pt 输入上限与键盘/composer 边界通过。三份 artifact 的精确字节数、SHA256、提交绑定和证据路径见 GOAL-PROGRESS 对应记录。原始截图工具仍只返回占位，尚未实际逐张核对比例、遮挡、留白或对照历史参考图；CI/坐标不等于视觉审查。main 保持 `4bb870d`；按上方最新规则，本轮不合main，等待Yahel装机确认。iOS 15.1.1 真机未验。

离线视觉意见入口：仓库外 `~/.cache/hark-ci-evidence/49941405143/visual-review-offline.html` 已内嵌 34 张命名原始截图及五张历史参考/反馈，支持放大、逐页标记和导出绑定完整提交/图片摘要的意见。内嵌原图摘要、34 页完整性及脚本语法已独立校验。2026-12-17 01:38 UTC 使用 VM 自带 Chromium 完成浏览器交互校验：39 份唯一原图均解码、原像素放大及记录/恢复/两种下载通过，零外部请求、零脚本异常；合成校验记录已清除，结果见同目录 `visual-review-browser-check.json`。浏览器截图向模型仍只返回空白占位，实际视觉审查未完成。所有页保持未审阅，浏览器解码或自动化结果均不能放行 main。

## 2026-12-17 · 10:52 反馈后的46页预览证据

实现提交`368c124`及后续修复至`3c53e37d6a48a10e6832da1f9114cd1e777a4d6e`，完整[CI 49976926629](https://github.com/doimty/hark-stack/actions/runs/49976926629)为success：101项单测、6项XCUITest、46个命名页面门槛和arm64/iOS15.0设备IPA均通过。原34页保留，新增短拉取消/松手后列表与聊天4页、浅深色对话/滚动/设置底栏6页、浅深色过期重登恢复2页。三份artifact已下载，完整提交/run绑定、GitHub SHA256、精确字节及ZIP全部CRC通过；详见[进度记录](GOAL-PROGRESS.md)本轮表格。

53份PNG均为1320×2868，逐文件chunk CRC及完整解码通过；46页各有独立截图文件及同test/device配套hierarchy，窗口440×956pt。短拉取消后的列表与原列表像素相同，因此46页为45种PNG摘要；这两个页面的附件文件、用例和采样均独立。截图与hierarchy相邻采样最大间隔1.427秒，不能当作同一原子帧。另7张是欢迎/teardown截图，不纳入46页门槛。

浅深色底栏均实测为x40/y850/360×64pt；选中背景及按钮174×52pt、y856，对话x46/设置x220，各自selected trait正确。列表延伸至y956，超过胶囊底y914，聊天push后底栏消失；窄宽布局、材质类型、初始选择及真实scene push-pop另有单测覆盖。这验证token/约束和内容延伸，不证明毛玻璃的实际视觉质感。`UIVisualEffectView/systemThinMaterial`与上表64/360/16/8/6/20/24/11比例是iOS15适配，并非Telegram源码原值或系统Liquid Glass。

真实XCUITest拖动后按住2秒：列表/聊天分别58/55次越线采样，按住请求均为0；松手222.67/180.67pt后请求0→20/1→2，短拉不新增请求。刷新根因是原`UIRefreshControl.valueChanged`直连任务，现仅scroll delegate松手且相对初始inset距离≥100pt才派发，迟到valueChanged不重复。过期账号浅深色均经Google系统浏览器/loopback回调恢复到可输入及“发送”；本地保存失败回滚和读取失败区分另由单测验证。以上网络为URLProtocol夹具，不代表真实Hark或设备钥匙串。

证据目录`~/.cache/hark-ci-evidence/49976926629/`的`screenshot-index.json`映射全部命名页到原图/树；`feedback-evidence-audit.json`记录几何、刷新、重登及完整性，`ipa-verified.json`记录实际解包。当前底栏原图向模型仍为空白占位，按Yahel允许的路径完成非目视验收，没有声称逐张看过。玻璃质感、比例/留白、历史参考图对照、原设备StoreError的具体errno、iOS15.1.1真实Hark网络及装机行为仍未验收；单测日志有一条测试窗口appearance warning，UI日志无该类诊断。只交付预览，等待Yahel装机意见，不合main或转入其它自进化。

文档提交`e189c2d`的独立CI49984774437实际有一项UI失败：深色第二次重登未出现Google浏览器链接，浅色及其余5项通过，缺少深色恢复页，IPA跳过。已取得并核对失败产物、树及xcresult控制台；HTTP授权fixture收到系统弃用警告，但尚未证明它是唯一根因。本次改为每轮临时CA、仅模拟器信任的HTTPS loopback，保留真实系统授权窗、回调、15秒等待和46页门槛；不改生产TLS或实际Hark地址。具体证据和本地TLS/预连接检查见[进度记录](GOAL-PROGRESS.md)第六轮，新提交完整CI通过前不称当前预览交付成功。

HTTPS fixture提交`7d5d93b` / CI49992132283的浅深色过期重登及Google/Apple新登录均通过；整轮仍因另一条深色输入即时采样失败而未通过，IPA跳过。键盘输入后立即读到`Hello from `，随后teardown树为完整`Hello from UI`；本轮只加最多5秒的精确完整值等待，保留原输入/发送/回包全部断言，不重复输入或改变生产UI。新提交仍须完整101单测/6项UI/46页/IPA证据，不能用上一轮重登通过替代整轮验收；失败ZIP、树及精确字节/摘要见[进度记录](GOAL-PROGRESS.md)第七轮。main继续保持不合入，真机与实际视觉效果待Yahel确认。

最新完整预览为`2c4f55751ba1028e783ed0da3c2f330e8354f521` / [CI50060080335](https://github.com/doimty/hark-stack/actions/runs/50060080335)，101单测/6项UI/46页门槛/设备IPA全部成功，三份产物已下载并独立核对run/head、精确字节、GitHub摘要和全部ZIP CRC。53PNG均RGB/1320×2868、逐chunk CRC及完整解码通过；46页各独立文件/配套树，窗口440×956pt，相邻采样最大0.871秒。46页有44种像素摘要：短拉取消后的列表与初始列表相同，Google/Apple完成后同一fixture账号页也相同；provider浏览器链接、不同进程及完成时间均独立核对。未改变截图门槛。

本轮浅深底栏仍为360×64、选中174×52pt、内容到y956穿过胶囊底y914；真实按住2秒请求0、列表/聊天58/55次越线采样、松手222.67/180.67pt后请求0→20/1→2；两色过期重登及精确键盘输入/发送/回包/清空均通过。`~/.cache/hark-ci-evidence/50060080335/screenshot-index.json`为本轮46页原图/树索引，完整摘要表和核验限制见[进度记录](GOAL-PROGRESS.md)“反馈修复预览的完整交付证据”。IPA为arm64、最低15.0，主可执行文件与`3c53e37`相同，后续fixture/等待修正不改变设备端实现。尚未实际逐张看图或验收iOS15.1.1真实Hark；只交付预览，等Yahel装机确认，不合main。

## 2026-12-17 · 非目视验收与断言覆盖

按 Yahel 续指令，本轮不再尝试重复打开空白图片或据此标记 blocked；改验不依赖目视的项目，视觉结论等待 Yahel 的逐页意见。全部核查绑定 `dc929069cec6f49c2d3f0c8b1d91886e4c48e627` / CI `49941405143`，生产、测试、fixture 和 screenshot gate 共 17 个源文件与该 SHA 逐字节相符；没有修改生产/测试代码，没有推进 main 或重复触发成功 CI。

**参数与实际约束。** 重新下载固定 Telegram 提交的 9 份引用源文件，完整字节及已引用行均与缓存一致。逐项解析核对 78 个标量 token，并核对 55 处字号映射、复合 inset、尺寸计算和实际消费表达式。间距 1/2/4/6/8/12/16/20/24/32、字号 11/13/14/15/16/17/20/22/28/38、图标 12/18/20/24/15/11/16、圆角 6/12/14/16/22 都与表格和生产声明一致。常见直接字号、圆角、间距、固定宽高及 inset 数字的定向扫描无新增命中；这是有明确模式和排除项的源码审查，不是 Swift 语义穷举。

| 部件 | Token 与生产约束核对 | 相对 Telegram 的结论 |
| --- | --- | --- |
| 顶栏 | 标题/副标题 17/13；常规 44/40，compact 32/28；标题宽 96…184、内 inset 12；右组 2×44；头像 28，导航符号 18 | 17/13 来自 `ChatTitleView` L26–27；TG 原头像 37（`ChatAvatarNavigationNode` L78）。28、胶囊宽高及图形 18 是 Hark 适配；副标题可缩到 .9，不能声称任何文案总是实际 13pt |
| 气泡/状态 | `min(340,floor(width×.68))`、最小 40×35；上下 6/左右 11、正文 16、系统原生行高；时间 11、勾 13×11，间隔 6/尾 8/底 5 | `ChatMessageItemCommon` L139–147 提供 40×35、6±pixel/11、图像角 16；Hark 用对称 6。时间/勾按 `ChatMessageDateAndStatusNode` L358/533/592 的 11/17、13/17 比例；.68/340、正文 16 与连组角 6 为适配 |
| 日期 | 文字 13 medium、高 22、左右 6；上下各 6 形成 34 行高 | `ChatMessageDateHeader` L319/358–362 的 13/17、22/6；`ChatMessageItemCommon` L147 header 高 34 |
| 输入/发送/停止 | 字体 17、单行 33、上限 132、上下各 6、左右文本 13；圆角封顶 16.5；附件槽 40×45/图形 20，操作槽 44×45/可见圆盘 33；发送/停止图形 15/11 | `ChatTextInputPanelNode` L371–416/809/1369/2502/2518/2576：31+内部 1+1、real inset 4.5/5.5、左右 13、外 6/42、槽 40/44、TG 附件图形 26；`ChatTextInputActionButtonsNode` L331–334：背景高 33、宽减 11、半高圆角。20pt 附件、132 上限和操作图形是 Hark 适配 |
| 横幅 | 字体 13、图形 16、关闭 44×44、最小 44、最多两行、inset 6/12；聊天通过 header row 推挤 transcript | Hark 的错误提示规则；没有可引用的 TG 同款 503 横幅参数。不得将 Hark 数值冒称 TG 官方值 |
| 附件/列表 | 网格三列，2pt 最小行/列间隙；列表行 72、头像 54；徽标最小直径 20、字体 14、左右 6 | `ChatListItem` L2066/2321/2337/3848：徽标 14/20、普通头像上限 60、inline navigation 目标 54。Hark 的 54pt 列表头像、三列网格和 72 行高均为适配 |

**当前 CI 真实覆盖。** 重新从完整日志逐个解析出 95 项单测和 4 项 UI 用例，全部 passed；其中三项 `ChatScaleLayoutTests` 和五项 `MessageCellLayoutTests` 均确有执行。日志未检出 `Unable to simultaneously satisfy constraints`、`UIViewAlertForUnsatisfiableConstraints` 或 `Ambiguous Layout`，这不证明所有运行路径无约束问题。

| 要求 | XCUITest 已执行的动作/断言 | 单测或本次独立数值证据；仍缺什么 |
| --- | --- | --- |
| 顶栏与长标题 | 两色短/长标题 184×44、长标题不越过搜索，搜索/头像可命中；实际点搜索/取消、账号信息 push/原生返回 | 单测 320/390/844pt、regular→compact→regular、玻璃和返回背景 40/28；UI 没有直接量 18pt 图形、28pt 可见头像、17/13 字号或执行边缘手势 |
| 气泡与日期 | 两色 incoming **文字**宽 ≤ .68×屏宽、消息存在 | 五项单测量完整 bubble 上限、TextKit 行与时间戳不相交、短拉丁同行、RTL 独立状态行、中英/emoji/URL/尾随换行及状态重配；日期 22pt 由两色 hierarchy 确认。文字宽断言不能替代完整气泡宽断言 |
| 输入与发送 | 空草稿隐藏 send，实际键盘输入/发送、收到 fixture 回复、清空；输入框不越过键盘 | 单测 33…132 输入和 16.5 圆角；发送/停止可见圆盘 33pt 居中且位于 44×45 槽内。UI 不直接测可见圆盘 |
| 生成停止 | fixture 持续生成经过真实 ChatService，44×45 操作槽可点击，与输入边界相交 ≤2，位于键盘上方；实际点击并等待退出停止标签 | 2pt 是输入 field 与**触控槽**边界重合；33pt 圆盘在 44pt 槽居中，按约束计算与 field 有 3.5pt 距离，不能把槽的重合作为圆盘遮挡。此为几何推导，未目视 |
| 长记录六行 | 两色 24 条额外历史，实际输入六行；前后完整 cell/文字在 table 内、cell 命中；截图后再次核对整行、文字高度、≤132、table/composer/键盘边界 | 当前两色 hierarchy：输入 132、composer 144、table 底 466、末 cell y345…454。这是该模拟器夹具的完整可见性证据 |
| 同步失败横幅 | fixture 503 通过真实同步路径触发，失败文案、43.5…60 高、banner 位于 table/可命中日期上方；实际关闭消失，table 顶恢复 | 单测真实失败导入触发 notice、最小 44、关闭触控 ≥44；两色 hierarchy 为高 44、距 table 4、关闭收回 52。UI 高度区间只覆盖这条文案和屏宽 |
| 附件网格 | 点击后 grid 存在且有 cell，照片/文件入口可命中，再实际关闭 | 本次 hierarchy 独立量三列 145×145；x=0/147.7/295，横向间隙 2.7/2.3，纵向 2。flow layout 的 2 是最小间隙。原 UI 无列数/间隙断言，当前截图为未授权的占位网格，不能算照片缩略图或导入验收 |
| 未读徽标 | 两色列表初始/滚动截图，实际滚至第 20 项 | 源码 fixture 为 1/12/128（渲染 99+）、含静音，badge 20/14/6；account cell 合并无障碍，hierarchy 不暴露 badge frame，现有 UI 无徽标尺寸/内容专门断言 |

**34 页与文件完整性。** 三份原始 ZIP 的字节数、SHA256、run/head 绑定和全 ZIP CRC 均通过。所有已展开的单测/UI 文件与 ZIP 成员逐字节一致；未展开的 xcresult 数据成员仍在原 ZIP 内并通过 CRC。原 gate 独立复跑仍为 34 页/39 PNG；本次进一步验证每个 PNG 的全部 chunk CRC、IHDR/IEND、文件终点及完整像素解码。39 张均为 RGB、1320×2868；34 个必需页面对应 34 个独立文件且 SHA256 各异，并各有唯一、非空、UTF-8 的配套 hierarchy，绑定同一测试及设备 `iPhone 16 Pro Max`，窗口均为 440×956pt、像素比 3。额外五张为 `login-welcome-apple` 和四项测试的 teardown 截图；不拿它们填补缺页。PNG 与 hierarchy 为顺序采样，最大间隔 2.296 秒，不是原子同帧。

现有 screenshot gate 只验证名字/文件映射、PNG 签名和 distinct 文件，不含本次完整解码、CRC 或 hierarchy 配对校验；本次是使用现有 artifact 的独立加强核查，没有变更 CI 门槛。完整逐页字节数、摘要、尺寸、配对关系、几何与断言矩阵见仓库外 `~/.cache/hark-ci-evidence/49941405143/nonvisual-acceptance-audit.json`，固定源文件新鲜比对见 `nonvisual-telegram-source-check.json`；可复查脚本是 `~/.cache/hark-tools/audit-ui-nonvisual.py`。所有非目视证据均不替代视觉结论：34 页仍待 Yahel 实际逐页意见，main 不推进；iOS 15.1.1 真机未验。

## 逐页意见接收

沿用已有 `visual-review-offline.html`，实际看图者可先导出部分已审页面，其余保持“未审阅”；不必等满 34 页再反馈具体问题。收到 JSON 后运行 `python3 /home/hatch/.cache/hark-tools/read-ui-review.py /实际路径/hark-ui-review-dc92906.json`，只读校验并输出已报告问题、缺少具体描述的问题页和未审页面。脚本核对 schema、完整提交、run、artifact 摘要、逐页图片摘要及页面集合/计数，未改审阅包、浏览器记录、仓库、main 或 CI。

该表的 `actual_visual_review=true` 只表示导出者填了姓名且所有页都标记过，可以同时存在 `issue`，不能解读为视觉验收通过；记录本身也不能证明填表者实际看图。接收脚本始终将视觉合格和真机验收保留为未证实，供后续结合 Yahel 的具体意见判断。18 组仅在内存构造的合成输入分支已验证部分意见、缺描述、全部审完仍有问题，以及错误版本/图片绑定、缺页/重复页、错误计数和过早验收标记的处理；检查记录为同证据目录 `review-intake-check.json`，未生成真实意见文件，尚未收到 Yahel 逐页意见。无需重复打开空白图、生成另一份图集或重跑成功 CI。

## 全局尺寸的其余页面

另核对 `SceneDelegate`、欢迎列表、登录选择、账号信息、设置、通用 sheet 和 Web 登录共 7 个已绑定 `dc92906` 的源文件，49 处字号/间距/宽高消费表达式与 Theme 一致。它们未包含在前述聊天核心的 55 处检查计数内；这是补充源码覆盖，未执行新测试或生成新截图。

| 页面 | 生产 token 与既有证据 | 限制 |
| --- | --- | --- |
| 全局导航/tab | 导航标题 17，tab 图形 24、标签 11；均来自 Theme | 系统 bar、back、键盘、alert、section header、sheet chrome 使用 UIKit 自身 fitting，符号 pointSize 不等于 UIImage 或无障碍 frame 的宽高 |
| 欢迎/登录选择 | 标题 28、说明 15；行文字 17、说明 13/14、图形 18/12、图形框 30，行高 52，容器宽上限 420、波形高 84；当前 welcome hierarchy 三种登录按钮均为400×52 | 欢迎页已有截图/点击证据；图形观感仍待目视 |
| 账号信息/额度 | 头像 96、initial 38、名称 22、邮箱 15、说明 14；额度文字 17/13/15、进度条高 4/角 2；两色 hierarchy 的头像字母区域均为96×96 | `profileHeaderEstimate=210` 是初始估算，布局后重新 fitting；table hierarchy 两处重复描述同一个96pt区域，不据此声称出现两个头像 |
| 设置 | 主/副文字 17/14、间隔 2、行 inset 12/16、图形18/预留24 | `settingsRowEstimate=62` 是估算，不是固定行高；现有34页无设置页命名截图 |
| 通用操作 sheet | 标题20、副标题15、操作17、图形18；操作最小52/取消最小44，圆角22、宽上限480、水平16/顶部24 | 现有34页没有 `SheetViewController` 的专门命名截图；附件系统 page sheet 不替代通用操作 sheet 验收 |
| 邮箱表单 | 字体17/行高1.35，标题28/1.25、提示14/1.45，宽上限380、圆角14；输入/登录按钮最小高52、padding12/16 | 当前 hierarchy 输入/密码/登录均为未填时54、带键盘已填时53，满足最小52；不得把 min-height 写成实际固定52 |

到期重登、旧版只读、approval、低额度 pinned bar 与附件条状态也没有独立命名页；本轮不以正常聊天页或源码审查替代这些状态的视觉验收。上述完整消费行及既有 frame 见同证据目录 `nonvisual-secondary-screens.json`，可复查脚本为 `~/.cache/hark-tools/audit-secondary-scale.py`。此次未发现需要另开生产修复的 token 用法；保持原34页审阅包及成功CI，等Yahel具体逐页意见后再修改预览。

## 固定颜色的可读性线索

为补充小字号/徽标的可读性检查，按当前 `dc92906` 的固定 sRGB token 计算相对亮度与对比度：通道在线性化阈值 .04045 两侧分别用 `c/12.92` 或 `((c+.055)/1.055)^2.4`，亮度权重 .2126/.7152/.0722，对比度为 `(Lmax+.05)/(Lmin+.05)`。下面是名义值，未采样渲染像素；使用 [W3C contrast minimum](https://www.w3.org/WAI/WCAG22/Understanding/contrast-minimum.html) 的小字4.5:1、非文字图形3:1作额外审阅参考，不新增既定验收门槛或宣称整App符合/不符合规范。

| 对象 | 浅色名义比值 | 深色名义比值 | 供逐页意见核对的线索 |
| --- | --- | --- | --- |
| 接收气泡时间11pt | 4.27:1 | 6.18:1 | 浅色低于上述小字参考值；不是文字重叠问题 |
| 发送气泡时间11pt | 4.19:1 | 5.45:1 | 浅色时间和勾使用同组色值，实际可读性待看图 |
| 静音未读徽标白字14pt | 2.38:1 | 5.18:1 | 浅色灰底白字优先核对；不由CI绿色推导可读性合格 |
| 普通徽标白字14pt | 4.02:1 | 4.07:1 | 使用primaryFill；同色圆盘上的发送/停止非文字图形为同一比值，须区分文字与图形 |
| 文件扩展名白字11pt | 4.02:1 | 2.50:1 | 底色使用accent，深色accent更亮；当前34页没有文件气泡的专门命名截图，仅是源码线索 |
| 日期白字13pt | 3.20…3.42:1 | 17.63…18.55:1 | 将datePill的alpha与chat渐变两个端点作未取整source-over估算；不是实际材质渲染测量 |

共16组计算和源码绑定记录见原证据目录 `nonvisual-fixed-color-contrast.json`。系统label/secondaryLabel、材质、阴影、抗锯齿及照片上的状态条不在这份固定色计算范围内。上述低于参考值的项目保留为具体可读性候选，供Yahel逐页意见与后续修复使用；本轮未改配色、未改现有审阅包、未重跑成功CI或推进main，不将数值分析当作视觉验收。

最新恢复状态：已收到 Yahel 2026-12-17 10:52 针对 `dc92906` 安装包的实际真机意见，原反馈依赖已解除；本轮修松手刷新、悬浮玻璃底栏、过期重登及本机错误误报。预览截图门槛增为 46：原34页保留，新增两色底栏/滚动/设置选中态/过期重登，共8页，列表与聊天短拉/松手刷新共4页。真机图 SHA 为 `f7c4bf0c661f51f1a492072bf6290dafc7298e1162980735c35652b184fd247a`、`34dc7674b0639b3eb31bee3bbd34fca839c719b531be8b277ce2cc2c6b63aa11`，均1284×2778；当前图像工具未显示可辨认像素，按用户明确问题实施，不宣称已看图。新代码须独立预览 CI，原成功 CI 不重跑；main 保持 `4bb870d`，本轮明确不合 main，等 Yahel 装机确认。设备网络和 iOS15.1.1 修复效果尚未验证。
