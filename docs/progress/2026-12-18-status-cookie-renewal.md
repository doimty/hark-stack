# 2026-12-18 身份检查中的即时 Cookie 续期

延续 Yahel“功能先完善”授权，预览分支上一轮 bb5af13 / CI50249738096 三项全部 success，原始单测、UI截图与设备IPA已独立验证并另交付，不重触发该成功run。本轮只修同一次登录/额度身份检查里的GET续期衔接，不合main；Reynard accessory误报已取消，未改Hark键盘。

## 问题与修复

此前受控URLSession运行已复现：get-session发回新Cookie后，billing仍带旧header；当合成服务策略立即拒绝旧值时会得到401/403并标过期。billing轮转后补查profile也有同样的旧header问题。它不证明真实Hark当时采用此策略，不认定是Yahel真机StoreError1根因。

身份检查入口改为接收cookie-array JSON，保留原domain/path/expirationDate信息。每次get-session/billing响应后用原CookieJar合并本操作已有基线，下一GET重新生成授权header；更新/新增/删除按顺序累积。原CookieSink继续捕获全部原始响应，finishLogin身份核对通过后与refreshQuota原保存路径照常处理，没有提前授权身份、消费调用方sink、启用共享Cookie、自动重放请求或变更聊天POST/审批/上传策略。明确401/403/null、空凭据及身份不匹配保护保持；若有效响应明确删除全部可用Cookie则停止后续认证GET。可选billing429/503仍按既有策略保留身份及未知额度。

7项新XCTest通过实际URLSession/URLProtocol、真实状态分类、登录保存和隔离AccountStore文件覆盖：连续两批更新/新增/删除、sink原始顺序保留、无sink时本操作续期、异域/异常path不采用、明确删除停止、401/403不自动重试、429/503不误改认证策略、重登后重开凭据含全部续期、未知/不同身份绝不保存、并发两账号基线隔离。所有网络被本地URLProtocol截获，合成vault通过原依赖闭包，不代表真实Keychain。

新增Simulator UI用例从设置→账号信息连续点击刷新：第一轮必须使用续期后的值取到40%已用，第二轮还要求上轮续期已持久化并取到60%已用，随后回对话实际发送并收到`UI reply: Cookie renewal`。夹具对任何旧Cookie直接拒绝，只在DEBUG Simulator编译，原全部UI场景保持；新增3页截图门槛，合计10项UI/61页。设备IPA须检查新增夹具标记未编入。

## 当前验证

Swift5语法解析、原8项生产邮箱表单JS通过。新增7项与上一轮6项原样XCTest（只添加Linux FoundationNetworking import）在独立SwiftPM实际编译执行，13/13通过；账号文件真实隔离IO，平台默认vault/CookieSync及便捷API入口设为trap且未调用。保留原3处未使用try? warning。源码边界、原日志与核验位于`~/.cache/hark-status-cookie-renewal-tests/`，只作为Linux受控运行，未当iOS/真机验收。

提交前声明总计120项UIKit单测、8项JS、10项UI、61页必需截图；必须新CI通过并独立核对原始artifact才验收。核对远端直接父后deploy-key SSH普通快进推当前预览，等待CI，不强推、不合main。原GOAL-PROGRESS与quick文件原字节保留，进度单列本文件；上一轮结果在session-response-recovery记录，不为成功结果纯docs再触发构建。名称、README声明、图标保持。

尚未完成新CI、截图逐文件核验及新IPA交付；图像工具若仍为空白占位如实记录目视未验收，真实Hark/网络/CAPTCHA/Keychain及iOS15.1.1真机另待装机验证。goal保持active。

本轮后续：原 8e948ae 的 CI50265005605 因欢迎页 Google 浏览器链接未出现实际失败，单测及新增连续刷新/发送 UI 均通过，仍未把部分通过当整轮。授权等待与 Simulator 诊断提交 2861a13、一次容量取消记录重试后，执行源码相同的最新预览 5af0d06 / CI50282291147 已三项 success，120 XCTest/8 JS/10 UI、61 必需页面/72 PNG、三份产物及设备 IPA 独立验真完成。新包已另交付 `your_files/Hark-Stack-preview-5af0d06-oauth-browser-iOS15-unsigned.ipa`（796234 字节，SHA256 `7e11b2a3e53fc824306635a0c62de81c88b3c99dae1987afc2984d2a690b8f73`）。包含本文件所述即时 Cookie 续期修复，连续刷新 40%→60% 和随后发送回复均由该轮原始证据确认。详见 [OAuth 等待与交付记录](2026-12-18-oauth-browser-wait.md)。图像工具依旧空白，实际目视、真实 Hark 和 iOS15.1.1 真机未验；不合 main、不重跑成功 CI，本段仅本地结果记录。
