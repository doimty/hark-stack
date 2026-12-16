# Stack

> **Unofficial third-party client for personal use only.** This project is not affiliated with, endorsed by, or sponsored by Hark. All trademarks, service marks, and product names belong to their respective owners. Use at your own risk; you are responsible for complying with the terms of service of any service you access through this client.

面向 Hark 服务的 iOS 多账号客户端：在多个账号之间切换，查看每日 / 每月额度，原生收发对话。

面向 **iOS 15.0+**，以 **iPhone 13 Pro Max / iOS 15.1.1（19B81）** 为实测目标。

> 状态：**WIP · UIKit 原生重写**（分支 `feat/uikit-rewrite`）。纯 Swift + UIKit（无 SwiftUI、无 WebView 套壳界面），UITableView cell 复用保证 iOS 15.1.1 流畅度；协议层自 Tauri/Rust 实现逐项移植（见 [docs/protocol-spec.md](docs/protocol-spec.md)），界面按 Telegram 设计系统（见 [docs/ui-spec.md](docs/ui-spec.md)）。CI（macOS runner）跑单元测试并产出未签名 IPA；尚未做真机验证。
> 未完成项与已知风险见 [docs/HARK-IOS15-STATUS.md](docs/HARK-IOS15-STATUS.md)。Tauri 旧实现保留在仓库中作协议参考，CI 不再构建它。

开发接手入口：[逐步交接文档](docs/HANDOFF.md)。继续修改前先核对其中的提交、对应云测、未验证项和回退边界；稳定性开发从 `feat/ios-reliability` 的 `ec0c749` 接续到 `feat/ios-reliability-followup`，不要把模拟器测试通过当作 iOS 15.1.1 真机验收。

## 为什么是专版

上游项目（叠号）覆盖 Muse、Cue、小豆、Dot 等多个平台。这个仓库聚焦 Hark 服务，
把多平台协议、桌面端、Android、同步服务、浏览器扩展与网站全部移出编译面：

- Tauri 命令从 150 个收敛为 10 个，权限与 CSP 同步收紧。
- 单一 Hark 协议实现，Rust 源码从约 87k 行降到约 3.3k 行。
- 登录走统一网页通道：应用内 WKWebView 打开 hark.com/login，邮箱 / Google / Apple 都在页面内完成（验证码在页面内过）；补全 Safari UA、注入 iOS 15 polyfill、JS 报错回传日志；成功以页面内 get-session 验证为准，再抓 Cookie 存本机钥匙串。原生 social-start + 系统授权窗口保留为兜底。
- 网络走 URLSession，系统代理/VPN 自动生效（旧 Tauri 版 reqwest 禁代理导致登录发起失败）；可选应用内代理（http/https/socks5）覆盖。原生请求与登录网页使用同一 Safari UA。
- 登录/载入失败显示真实原因（超时、连接/DNS 失败、HTTP 状态+服务端消息），不再只报「请稍后重试」。钥匙串在无签名构建下若缺 entitlement（-34018），自动回退沙盒文件存储（假设，待真机验证）。
- 独立 bundle id（`com.doimty.harkstack`），与上游叠号可共存；旧版沙盒数据不可达，账号需重新登录。旧版 `accounts.json` 只读归档代码保留（同容器内存在该文件时只提取 Hark 元数据与单聊文本），手动导入入口待补。

## 功能

| 能力 | 说明 |
| --- | --- |
| 多账号 | 系统窗口登录 Google / Apple，或应用内网页邮箱登录，账号按服务端身份绑定，避免同名误合并 |
| 双额度 | 每日上限与每月上限，含重置时间与百分比 |
| 对话 | 主会话原生收发、流式显示、停止等待 |
| 附件 | 图片 / 文件，单次最多 3 个、合计 20 MB |
| 审批 | 服务端工具请求需手动确认，危险项单独标红 |
| 导出 | 当前对话导出为 Markdown，可复制 |
| 旧数据 | 同容器内有旧版 `accounts.json` 时以只读记录展示，可导出；新 bundle id 下需手动导入（待补）或重新登录 |

## 构建

- iOS：`.github/workflows/ios-build.yml`（macOS runner，XcodeGen 生成工程，单元测试 + 未签名 IPA，并校验 `MinimumOSVersion` 与每个 Mach-O 的最低版本）。
- 本地 macOS 构建：`bash scripts/build-uikit-ipa.sh`，需要 Xcode、`xcodegen`。工程定义在 `ios/project.yml`。

## 数据与隐私

- 授权凭据仅存设备钥匙串（`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`），随账号移除一并删除。
- 对话与额度存应用沙盒内 `hark-v1.json`，不上传任何第三方服务。
- 登录流程使用应用内 WKWebView；应用不使用共享 WebKit 存储，避免跨账号串数据。

## 许可与来源

Apache License 2.0，见 [LICENSE](LICENSE)。
衍生自 [ldjx7/multi-agent-account-manager](https://github.com/ldjx7/multi-agent-account-manager)（叠号）。
