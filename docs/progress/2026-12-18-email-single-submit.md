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

本地 Linux 只能执行 Node、TLS 夹具及 Swift 语法解析，不能代替 UIKit 编译、Simulator 或 iOS 15.1.1 真机验收。本轮 CI 结果、截图和产物摘要将在取得后补记；当前未声称 Simulator、真实 Hark 或真机通过。不合 main，不替换旧交付包，不改仓库/App 名、README 声明或图标。
