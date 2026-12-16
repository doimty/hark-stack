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

交付状态：待推送、待 CI 验证。本机无 Xcode；静态自查后提交，核对远端父提交后快进推送。真机验收待 Yahel，重点检查单/多行、附件条、浅/深色、键盘收放和横屏。

## 待办顺序

1. Yahel 待真机验证本轮顶栏：iPhone 13 Pro Max / iOS 15.1.1 的浅色、深色、长标题、横屏、账号信息 push/pop 和边缘返回。开发继续处理后续项，真机结果单独记录。
2. 本轮输入栏通过 CI 后，Yahel 待验单/多行、附件条、键盘和底部安全区，开发继续下一项。
3. 检查气泡末行与时间戳在短文本、多行、长 URL、附件及发送状态变化时是否相撞或多留空白。
4. 分别核验 Apple/Google/邮箱登录、聊天收发与中断、附件、多账号和额度；发现问题后逐项修复，每项一个提交且等待 CI 成功。

已有未跟踪文件 `quick-optimize-ui.md` 和 `quick-review.md` 不提交、不删除。不把模拟器测试、编译或静态检查当作 iOS 15.1.1 真机验收。仓库名、App 名、README 非官方声明及图标均不在本轮修改范围。
