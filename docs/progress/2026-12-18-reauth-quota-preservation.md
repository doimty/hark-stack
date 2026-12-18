# 2026-12-18 重登保留最后一次已知额度

上一轮浏览器主动超时 `1a7c463` / CI [50292958576](https://github.com/doimty/hark-stack/actions/runs/50292958576) 已全部成功、128 XCTest/8 JS/11 UI、65 必需页面/77 PNG、三份原始产物和设备 IPA 已验真并交付，不重跑。远端预览和本地均为该直接父，main 仍 `4bb870d`。继续功能优先，不合 main；本轮只处理重登额度丢失。

仓库外受控 Swift 运行已复现：既有过期账号 quota 为 75%，身份核验成功而可选 billing 没取得额度时，原 `finishLogin` 把 quota 直接设为 nil；返回账号及重开真实隔离 AccountStore 文件均为 nil，凭据已更新且 expired=false。这个结果来自合成网络/vault 和真实登录尾段，不是 Yahel 原真机 StoreError 1 的证明。最早探针合成 Cookie 缺 httpOnly，被授权检查拒绝；补齐后实际复现。

修复仅在既有账号更新时有有效 `status.quotaDetail` 才替换 quota，与普通额度刷新保留已知数值的方向一致；新账号仍使用本次结果或 nil，不从其它账号借额度，不把旧值当作新测量。身份匹配、明确 401/403/null 拒绝、登录凭据先写/账号写失败回滚及 Cookie 双写时序不变，不新增自动重试。

新增 5 项 XCTest 驱动实际 URLSession/URLProtocol、AccountStatusService、finishLogin、隔离 AccountStore 文件和内存 vault：429、503、HTML、无可解析字段及网络超时均保留完整主/额外额度、重登状态、原备注/历史/thread/未读/置顶/静音；有效新 0/40/100% 完整替换；新/原未知账号仍 nil 且其它账号不变；本地写失败回滚原账号/文件/凭据、移除故障后显式重试成功；不同身份、null/坏 JSON、billing401/403 不写凭据或账号。来源和对照日志在 `~/.cache/hark-oauth-browser-deadline-tests/reauth-quota-before-after-verified.json` 与 before/after 日志。第一次新账号夹具复用了已有 subject 被正确拒绝，改为独立 subject 后，同一套测试对照旧实现只有两项目标用例失败、其余3项通过；应用修复后5/5通过。Linux仅新测试添加 FoundationNetworking import，登录尾段除注释外绑定本仓库相同实现，未触及默认平台入口；这些结果不是 UIKit/真机运行。

新增 Simulator XCUITest 从设置→既有过期账号信息→重新登录→真实系统 Google 浏览器→回调；第一次可选 billing 固定503，必须保留25%、清除过期状态并停留在账号信息；随后显式刷新取得60%，返回对话发送并收到 `UI reply: Quota preserved`。fixture 仅 DEBUG Simulator，生产身份保护不放宽。原65页不减，新增过期/保留/刷新/发送4页，合计 **133 XCTest、8 JS、12 UI、69 必需页面**。完成状态用持久页面/过期状态判断，避免依赖2.5秒 toast；保留真实浏览器点击和后续发送断言。

提交前 Swift5 DEBUG iOS17 Simulator 与 iOS15 设备语法解析、原8项生产邮箱JS、diff检查通过；新5项已编译执行对照通过。下一步核对远端直接父、deploy-key SSH普通快进预览，完整新CI与原日志/截图/IPA逐项验真后交付；未绿不验收。成功结果先本地记录，随下一功能提交发布，避免docs-only成功构建。

原 GOAL-PROGRESS 恢复草稿保持 SHA256 `77ad50b9b5d1c1dccdf6c69fa674d8e8e684a474dd07f2a42efcb9d1b28b136c`；quick 两文件未跟踪、原摘要、不提交不删。进度沿既有伴随文件记录，上一轮完整结果随本次功能提交纳入。名称、README声明、图标和main不变。图片工具上一轮仍空白，目视、真实Hark/代理/CAPTCHA/Keychain与iOS15.1.1真机未验，本轮需新Simulator证据及设备包。goal保持active。


## 13:30 UTC 完整 CI 与交付终态

提交 `162842c4dc0c655ffee952eac63840367950f72f` 的 CI [50300089010](https://github.com/doimty/hark-stack/actions/runs/50300089010) attempt1 completed/success；单元/UI/设备3个job均实际runner执行，steps全部success/skipped。133项声明与执行XCTest精确相等（含5项重登额度、8项系统浏览器deadline）、8项邮箱JS、12项UI均通过；69必需页面、82张原始RGB PNG均1320×2868，PNG chunk CRC/完整解码、全部ZIP CRC、解出文件与原ZIP一致、页面PNG/AX/用例及58份执行源绑定通过。24条单元编译warning标准化后与上一轮相同，无新增诊断；UI日志无约束冲突/ambiguous/unbalanced appearance。

本轮真实设置操作用例45.710秒，账号过期25%→Google系统浏览器真实Link点击及回调→留在账号信息、expired消失且25%保留→手动刷新60%→返回聊天并收到`UI reply: Quota preserved`。首次外部timeline核验脚本错误假设Tap日志包含“重新登录/刷新额度”文字；原XCUITest实际上输出匿名Cell坐标。已用**同次操作前原始AX中标签的Cell祖先frame**精确绑定日志中546.0与436.3两行点击，断言截图→点击→下一截图的时序；未修改App、用例或CI。7组原始浏览器启动上下文均有真实授权Link；AX阶段值仍被debugDescription截断，不能据此声称完整阶段文本已验证。主动超时回归77.358秒，无Cancel点击，pending→expired45.162秒；只有显式Retry后点击provider Link。按住下拉期间两处请求数均0，松手后才增加；浮动底栏既有位置与选中态断言保留。

3份产物经GitHub ID/大小/摘要逐字节验真：unit17227976964，300365B，SHA256 `0e8f6670500816d4c6ce8985d808a106918ef1f2e8a514a24bbc62158cf04457`；UI17230520936，82766929B，SHA256 `a9ae6c77b7a2db62bda4b5405182208ee332258d9645bdc439d431096d418384`；设备17229488300，796153B，SHA256 `0caf44449a59372ece245f2c5e6ae4946cdf8e1b1215572786ca933f28198062`。设备主程序arm64，plist15.0与Mach-O minos15.0.0，17个Simulator夹具/阶段标记均不在设备binary。

交付 `/home/hatch/workspace/your_files/Hark-Stack-preview-162842c-reauth-quota-iOS15-unsigned.ipa`，**802661字节**，SHA256 **`f99e80a824ed060ab3ea0dc660553fbc6dfe7ccee433947d23b6543b16156df4`**；未签名，按既有方式签名安装。`your_files/Hark-Stack-162842c-reauth-quota-evidence/`含21组原PNG/TXT、完整验真/时序/源码绑定/旧实现对照报告；5份既有功能包未改变。远端preview=本地162842c，main仍4bb870d；不重跑成功CI、不合main。原GOAL-PROGRESS和quick文件原字节/摘要保持，成功记录随下一功能提交发布，不为发布成功记录单独触发构建。图片工具仍空白，**目视、真实Hark网络/代理/CAPTCHA/设备Keychain及iOS15.1.1真机均未验收**。
