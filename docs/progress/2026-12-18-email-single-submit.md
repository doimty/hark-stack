# 2026-12-18 邮箱登录连续回车防重

本轮依据 Yahel 最新纠正恢复“功能优先、小步验证、不合 main”的原目标。键盘上方“完成”条来自 Reynard 浏览器，已停止 Hark accessory 排查；开始功能轮之前核实所有生产代码与 HEAD 相同，原有未提交 `docs/GOAL-PROGRESS.md` 差异和两份未跟踪 quick 文件逐字节不变。没有为这条误报修改键盘、composer、搜索或 WebKit accessory。

保留原 GOAL-PROGRESS 文件及其未提交修改，本轮另记此文件。当前工作分支 `feat/ui-scale-preview`，直接父提交 `2c5d89c57bb34637630d9d77a491e1223af6bda2`；原 CI [50103574110](https://github.com/doimty/hark-stack/actions/runs/50103574110) 已核实三个 job 全 success，不重触发。

## 问题和修复

此前独立审计发现：邮箱轻量表单仅禁用登录按钮，密码框 Enter 仍直接进入 `submit()`。请求、验证码或正文读取未结束时连续回车会重复发起认证，成功等待原生会话接管期间亦可再次提交。

本轮只修复该功能：在表单提交入口设置同步 `submitting` guard，覆盖 CAPTCHA 发现/执行、POST、正文读取及成功移交期；输入校验失败和现有失败出口释放锁，保留邮箱密码以便显式重试。Enter 阻止默认提交行为，仍调用同一入口。没有更改真实 Hark 认证接口、会话写入或账号存储策略，也不把此问题归为历史 StoreError 1 的已证实原因。

## 验证和放行条件

- 本地 Node 执行原始生产 JS：改前 7 项中 6 项失败（POST 挂起时反复 Enter/回调可产生多次请求），空输入对照通过；修复后补充 CAPTCHA 失败对照，共 8 项，覆盖重复 Enter/点击、发现/执行/正文读取的等待期，以及 HTTP/网络/正文/CAPTCHA 失败恢复。
- 新增 XCUITest 使用真实 WKWebView 表单、软件键盘和 Enter 事件。隔离 HTTPS loopback 夹具保持首个响应挂起，断言多次 Enter 仍只有 1 个请求；返回 401 后核对可读错误、字段保留及按钮恢复，再 Enter 重试，断言总计 2 个请求并经真实原生会话接管进入聊天。
- 夹具仅接收空 POST，不传邮箱密码、不接收 Cookie；只存在 Debug Simulator 编译条件内。既有 OAuth 浏览器夹具继续使用同一临时证书，App 设备包不含 UIAutomation。
- 截图门槛保留原 46 页，新增挂起、失败、重试、完成四页，共 50 页。单测、UI 点击/断言、截图产物和 iOS 15 arm64 IPA 全部成功后才完成本轮；失败读取当前 run 证据修复，runner 未接单如实记录，成功 CI 不重跑。

本地 Linux 只能执行 Node、TLS 夹具及 Swift 语法解析，不能代替 UIKit 编译、Simulator 或 iOS 15.1.1 真机验收。下述 CI 状态与原始文件核验分别记录，不合 main、不替换旧交付包、不改仓库/App 名、README 声明或图标。

## 本轮 CI 结果与交付

功能提交 `b42ba212ed82ef6a07459a8624b97ca8975f97b5` 已在核对远端预览为直接父 `2c5d89c` 后，用 deploy key、ssh.github.com:443 和逐命令 `GIT_SSH_COMMAND` 普通快进推送。main 保持 `4bb870d`。新 [CI 50223729652](https://github.com/doimty/hark-stack/actions/runs/50223729652) attempt 1 于 2026-12-18 04:43:54 UTC 整轮 completed/success：单测 job `154897154645`、UI job `154900290275`、设备 job `154906674468` 均实际取得 runner 并成功，无排队取消、重跑或重复构建。

已下载单测 artifact `17195086476`，248,616 字节，SHA256 `e529ee88cd5ec30e40697fcef8e8fbe480b45b8c0dd6b017261e802d86799393`，与 GitHub 一致且全部 ZIP CRC 通过。日志中 104 项 UIKit 单测与声明集合完全一致、全部 passed，生产 JS 的 8 项 Node 回归亦全部 passed。原测试窗口 appearance warning 仍保留，没有隐藏。

UI/设备日志已经通过既有只读转接完整下载。UI 日志逐项 7 tests/0 failures，包含新增真实 WKWebView 连续 Enter/401 后重试用例（31.165 秒）；CI 导出并校验 50 必需页、58 PNG。设备日志确认 arm64 及 Info.plist/Mach-O 最低 15.0。上传日志的 artifact ID、字节数及摘要均与 GitHub API 一致：

| 产物 | ID | ZIP 字节 | 上传摘要 SHA256 |
| --- | --- | ---: | --- |
| Simulator UI 截图与结果 | 17195616493 | 65,086,707 | `85d3e9498cfda01edd86e461dd581f78cf34b48b265a2722561a7999ad7a8dce` |
| 设备 IPA artifact | 17196141178 | 787,034 | `8ec79e272dd55e473a2b7c1a5e1269323366cd97cd4bb1ba2ea990467ee9b9dc` |

nightly.link 曾对本轮及已下载的旧包对照持续返回 HTTP 500；只重试原产物下载，没有重触发 CI。2026-12-18 05:20:12 UTC 第 30 次下载恢复，UI/设备两份 ZIP 均已落盘，字节数及 SHA256 与 GitHub 一致，全部 ZIP CRC 通过。这项下载故障已解除，保留原始故障记录。

独立核验原 UI 产物：7 项声明用例全部实际 passed；50 个必需页面均有原 PNG、配套 hierarchy、测试名/设备/时序绑定，共 58 张 PNG，全部通过签名、逐块 CRC 和完整像素解码检查（RGB，1320×2868）。新增观测附件原文为 `Held first request: ["pending": 1, "requests": 1]` 与 `Explicit retry: ["pending": 1, "requests": 2]`，与真实 WebKit 键盘用例断言对应。扫描的 UI 日志未发现约束/appearance 诊断；单测原有窗口 appearance warning 仍保留。61 份源码及 runner 文件已与本提交逐字节绑定。设备包实际 Mach-O 为 arm64、iOS 平台、最低 15.0，Info.plist 同为 15.0；8 个 Simulator 夹具标记在设备二进制中均不存在，生产防重入口存在。

新 IPA 已另存到 `your_files/Hark-Stack-preview-b42ba21-email-single-submit-iOS15-unsigned.ipa`，**793,390 字节**，SHA256 **`b6110d30b1169d11ae7e69d2b1f6d2a7a1fde086b44d22cf4a3747db0b843281`**。这是未签名设备包，旧 ee8bd1d/2c5d89c 交付文件保持原样。四份新增截图与配套树在 `your_files/Hark-Stack-b42ba21-email-submit-evidence/`：`login-email-pending-single-submit`、`login-email-single-submit-failed`、`login-email-single-submit-retry`、`login-email-single-submit-complete`。首轮挂起和重试挂起截图像素相同，代表相同可见等待状态，独立请求计数分别为 1 与 2，没有将它们算作不同视觉结果。

证据根目录 `~/.cache/hark-ci-evidence/50223729652/` 包含 `unit-verified.json`、`ui-verified.json`、`screenshot-index.json`、`ipa-verified.json`、`device-fixture-isolation.json`、`source-binding-current.json` 和 `your-files-delivery.json`。`ui-verified.json` 只验 UI job，不能单独代表整轮；本轮整体验收另结合 run 终态、104 单测及设备文件核验。05:42 UTC 再次只读确认远端预览为 b42ba21、main 仍为 4bb870d，CI attempt 1 三项 success，未重跑。

图片工具对四份新截图仍只返回空白占位，**未完成实际目视验收**，不能以 PNG/AX 检查代替。iOS 15.1.1 真机、真实 Hark 邮箱/CAPTCHA/网络/存储和 Yahel 装机仍未验证。本轮功能及 CI/文件交付闭环完成，整体 goal 保持 active，继续功能优先逐项修复，不合 main；仅本地补记结果，避免为已成功 CI 追加 docs-only 构建。
