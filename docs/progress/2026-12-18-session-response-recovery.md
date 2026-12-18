# 2026-12-18 会话异常响应保留登录与普通重试

换机后先核对预览本地/远端均为直接父 `3b067af57b3d901c52d7d47742d5ee201c8a35a6`、main 仍为 `4bb870d`。CI50239141595 attempt 1 三项保持 success，已交付 IPA、54 页/63 PNG 及 107 单测/8 UI 原文件完整，不重触发。本轮延续 Yahel“功能优先”方向，只修会话响应误判；Reynard accessory 误报已取消，不改键盘。原 GOAL-PROGRESS 和 quick 文件保留原字节，进度另记此文件。

## 根因和行为

此前原服务/真实隔离文件的 Linux 运行已复现：get-session HTTP200 返回坏 JSON、HTML、缺 user 或数组根，会成为 needsAuth；refreshQuota 将 expired=true 写入文件，重开后普通刷新被 loadSession 直接挡住，只能显式重登。不能以这些输入断定 Yahel 真机当时的根因。

本轮把无法确认的响应归为 unavailable 并给出“暂时无法确认登录，请稍后重试”，本次不更新额度或授权登录，也不改账号/凭据/历史，普通刷新仍可恢复。空白/空正文和非对象 user 同属未知格式；有效 user 但缺全部身份且 profile 未补到邮箱同样不应判为不同账号。明确 JSON null、user:null 和 HTTP401/403 仍要求重登；有明确不同身份仍拒绝并保留原账号数据。不改变 billing401/403 既有策略、不放宽账号绑定、不自动重发操作。

测试依赖只允许传入配置好的 HarkAPI，以及额度入口的读包/状态边界；默认仍为生产 URLSession、KeychainVault、CookieSink 与持久化，未启用共享 Cookie。六项新增单测通过真实 URLSession/URLProtocol、生产分类/AuthService、真实隔离 AccountStore 文件和重开覆盖异常→恢复、明确登出后阻断、缺失/错误身份、429/503/超时、显式重登拒绝保存后恢复及保存失败重试；没有用状态替身代替生产分类。

新增 XCUITest 从设置栈进入同一账号信息，先返回 HTTP200 HTML，验证可读提示、旧额度保留且未过期；点关闭/再刷新取得40%已用，再回列表进入聊天实际发送并收到回复。该夹具只有一个合成账号且身份与 packet 一致，避免把原多账号夹具身份错配当成生产失败；所有新夹具仅 Debug Simulator 编译，设备包排除。原有全部 UI/JS 回归保留，截图门槛由54增至58页。

本地 Linux 只能做 Swift 语法/受控运行与文件核对，UIKit 编译、点击/截图及设备 IPA 需新提交 CI 整轮通过后独立取证；未取得前不声称通过。图片工具占位时如实保留目视/iOS15.1.1 真机未验收。核对远端直接父后普通快进推当前预览分支，不合 main、不改旧交付、不重触发成功 CI，不动仓库/App 名、README 声明及图标。

本地预检已完成：Swift5 语法解析、原8项生产表单JS全通过；仓库新增六项 XCTest 用例原样（只加 Linux FoundationNetworking import）在隔离 SwiftPM 中编译运行，6 tests/0 failures。服务分类/AuthService按原声明执行、AccountStore只机械替换Darwin导入，所有请求由本地URLProtocol截获；平台vault/系统Cookie默认方法设为trap，未被调用。运行保留原三处try? warning，日志与源码摘要在 `~/.cache/hark-session-response-tests/test-verified.json`，不将其算作iOS CI或真机验收。当前声明合计113项UIKit单测、9项UI用例、58个必需截图页面；待新CI取证。

## CI 与交付结果

`bb5af135d1d149efd0ad3cb40ce28273a1cbdfc9` 推送前用 deploy key SSH 核对远端预览恰为直接父 `3b067af57b3d901c52d7d47742d5ee201c8a35a6`，普通快进推送成功。CI [50249738096](https://github.com/doimty/hark-stack/actions/runs/50249738096) attempt1 三个 job 均实际 runner 执行并 completed/success；换机后重新只读核实终态，未重触发。远端预览与本地同为 bb5af13，main 仍 `4bb870db27c51f2ca7acbad0f0475eea64551d64`，未合入。

113项 XCTest（含6项新增）与8项生产表单JS全通过，声明/执行集合逐项相等。9项UI用例全通过；原始UI ZIP包含58个必需页面、68张1320×2868 RGB PNG，逐张PNG块CRC/全解码通过，截图与同一用例/设备/时间的hierarchy一一绑定。四个新增页面依次包含异常提示及旧25%额度、成功40%额度、同账号未过期行、真实点击发送后的`UI reply: Session recovery`。发送后文本已清空，生产逻辑正常隐藏发送键；独立核验器初次误要求此时仍有`chat.send`，读取原始树/点击日志/生产逻辑后改为验证输入框与回复，并保留该核验纠正记录，应用代码未因核验假设修改。旧邮箱单次提交1→2请求、期限回归及按住不请求/松手才增加的观察附件继续有效；刷新请求计数仍只代表各自所选接口。

三个原始artifact均核对GitHub大小/SHA256、ZIP全部成员CRC，54份执行源码绑定本提交。设备IPA核对Info.plist与Mach-O均为iOS15.0最低版本、arm64、设备平台，10个Simulator专用夹具标记均不在设备主程序。原始证据与报告：`~/.cache/hark-ci-evidence/50249738096/`；独立整轮核验：`cycle-acceptance.json`，UI、单测与IPA分别有`ui-verified.json`、`unit-verified.json`、`ipa-verified.json`。全部截图的文件/层级核验不等同目视比例通过；四张新图调用图像工具仍为空白占位，已如实记录目视验收未完成，无重触发。

新IPA另放 `your_files/Hark-Stack-preview-bb5af13-session-response-recovery-iOS15-unsigned.ipa`：**795451字节**，SHA256 **`cd8940fc6d2816dcd91971da5cbea572c5efd170a3ffd97bca2c23820593790f`**，未签名。四组原始PNG/TXT与验真报告放 `your_files/Hark-Stack-bb5af13-session-response-recovery-evidence/`，已有b42ba21和3b067af交付哈希保持一致。真实Hark账号/网络/CAPTCHA、生产Keychain/文件保护和iOS15.1.1真机仍未验证，不把CI当真机。

原未提交GOAL-PROGRESS和两个quick文件哈希均保持换机基线。成功结果先记本文件本地，不为纯docs再构建。此轮闭环后继续功能优先的登录/会话及聊天账号问题；goal保持active，预览不合main。
