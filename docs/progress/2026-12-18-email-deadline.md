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
