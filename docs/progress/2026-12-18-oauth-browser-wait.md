# 2026-12-18 系统授权页等待与启动诊断

换机后复核本地/远端预览均为 `8e948ae9382cf4a7ee287584fce8108da56804f7`，main 仍为 `4bb870d`。原 GOAL-PROGRESS 未提交差异和两个 quick 文件逐字节保存；Reynard accessory 误报没有引入 Hark 键盘修改。本轮只处理当前失败 CI，不合 main，不重触发成功运行。

CI [50265005605](https://github.com/doimty/hark-stack/actions/runs/50265005605) 已是 completed/failure、attempt 1。单测 job `155032742907` 实际通过 120 XCTest 和 8 项生产邮箱 JS；UI job `155034673563` 实际执行后 9/10 通过，欢迎页 Google 授权链接在 15 秒等待后仍不存在；IPA job skipped。两次过期账号重登、Cookie 轮转后连续刷新及发送均已通过，但不能代替整轮成功。原失败 UI artifact `17213323524` 为 174674241 字节，SHA256 `f5f7dea4d2584ffa1d1f584e7a849e853afe5702253087b98e9823250a87b440`；日志、截图、录像与 xcresult 保存在仓库外对应 run 目录。

失败时应用仍显示登录中，既没有授权链接也没有失败提示；回环服务器只记录前两次重登的页面请求及启动探针，没有该欢迎页请求。现有证据不能区分 OAuth 启动请求挂起、系统浏览器启动或延迟授权提示，不能归因为 Cookie 修复或真机网络。

原测试仅在点击后最初 3 秒处理 SpringBoard 提示，然后只等链接。本轮改为同一 30 秒有界等待内持续检查可点击授权链接与应用/SpringBoard 的“Continue/继续”提示，仍须实际点击真实 ASWebAuthenticationSession 页面、回调并完成原登录断言。成功和失败都附应用及系统 hierarchy；失败另外留截图。没有重试整个用例、绕过浏览器、跳过场景或减少 61 页截图门槛。

生产入口只在 DEBUG Simulator 且 `--uitesting` 下暴露固定阶段名：启动请求、响应完成、窗口有无、浏览器 start 接受/拒绝、回调、身份核对和失败；无 URL、nonce、code 或 Cookie 值。对应 AX 标识为 `login.oauth.diagnostics`，并写固定阶段日志。设备路径不改变授权行为，不加入诊断标记。

本机为 Linux，Swift 语法解析不等于 UIKit 编译或 iOS 运行。提交前检查与新 CI/产物结果随后记录于此；新 run 必须包含 120 单测、8 JS、10 UI、61 页必需截图和设备 IPA 全部成功。目视与真实 Hark/Keychain/iOS 15.1.1 真机另行验收；旧 IPA 原样保留。正常成功记录只本地补记，不为其单独触发 CI。

提交前已实际通过 Swift 5 模式的 DEBUG arm64 iOS 17 Simulator 两文件语法解析、arm64 iOS 15 设备 LoginFlow 语法解析、8/8 生产表单 JS 回归及 `git diff --check`。原失败 UI 和单测 ZIP 均与 GitHub 字节数/摘要一致，全部 CRC 通过，原始日志用例集合分别为 9 passed/1 failed 和 120 passed；没有把这次检查当作新 UI 运行。GOAL-PROGRESS 仍为恢复时 SHA256 `77ad50b9b5d1c1dccdf6c69fa674d8e8e684a474dd07f2a42efcb9d1b28b136c`，两份 quick 摘要保持原值。
