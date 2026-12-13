# Hark Stack · hark-stack

Hark 专用的 iOS 多账号客户端：在多个 Hark 账号之间切换，查看每日 / 每月额度，原生收发对话。
面向 **iOS 15.0+**，以 **iPhone 13 Pro Max / iOS 15.1.1（19B81）** 为实测目标。

> 状态：**WIP**。前端构建与 Safari 15 兼容检查已通过；Rust、Swift 已在 CI（macOS runner）编译通过并产出未签名 IPA，单元测试在 CI 运行；尚未做真机验证。
> 未完成项与已知风险见 [docs/HARK-IOS15-STATUS.md](docs/HARK-IOS15-STATUS.md)。

## 为什么是专版

原项目（叠号）覆盖 Muse、Cue、小豆、Dot 等多个平台。这个仓库只保留 Hark，
把多平台协议、桌面端、Android、同步服务、浏览器扩展与网站全部移出编译面：

- Tauri 命令从 150 个收敛为 10 个，权限与 CSP 同步收紧。
- 单一 Hark 协议实现，Rust 源码从约 87k 行降到约 3.3k 行。
- 登录走 iOS 系统授权窗口（Google / Apple），会话存本机钥匙串，不进网页存储。
- 邮箱登录走应用内网页（hark.com/login）：Hark 邮箱接口对非浏览器客户端要求 CAPTCHA，网页流程则无感通过；网页登录成功后抓取会话 Cookie 存入同一钥匙串路径。网页窗口走系统网络配置，不走应用内代理设置。
- 网络代理可配置（登录页与账号信息页，http/https/socks5，留空直连，修改立即生效）：iOS 上 reqwest 读不到系统代理，当前网络连不上 Hark 时在此填写。登录/载入失败会显示真实原因（超时、连接失败、HTTP 状态），不再只报「请稍后重试」。
- 独立 bundle id（`com.doimty.harkstack`），与上游叠号可共存；旧版沙盒数据不可达，账号需重新登录。旧版 `accounts.json` 只读归档代码保留（同容器内存在该文件时只提取 Hark 元数据与单聊文本），手动导入入口待补。

## 功能

| 能力 | 说明 |
| --- | --- |
| 多账号 | 系统窗口登录 Google / Apple，或应用内网页邮箱登录，账号按服务端身份绑定，避免同名误合并 |
| 双额度 | 每日上限与每月上限，含重置时间与百分比 |
| 对话 | 主会话原生收发、流式显示、停止等待 |
| 附件 | 图片 / 文件，单次最多 3 个、合计 20 MB |
| 审批 | Hark 工具请求需手动确认，危险项单独标红 |
| 导出 | 当前对话导出为 Markdown，可复制 |
| 旧数据 | 同容器内有旧版 `accounts.json` 时以只读记录展示，可导出；新 bundle id 下需手动导入（待补）或重新登录 |

## 构建

- 前端：`npm ci && npm run build`（`tsc` + Vite + Safari 15 兼容检查）。
- iOS：`.github/workflows/ios-build.yml`（macOS runner，产出未签名 IPA，并校验 `MinimumOSVersion` 与每个 Mach-O 的最低版本）。
- 本地 macOS 构建：`bash scripts/build-ios-ipa.sh`，需要 Xcode、Rust、`xcodegen`。

## 数据与隐私

- 授权凭据仅存设备钥匙串（`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`），随账号移除一并删除。
- 对话与额度存应用沙盒内 `hark-v1.json`，不上传任何第三方服务。
- 应用不打开 Hark 网页，也不使用共享 WebKit 存储，避免跨账号串数据。

## 许可与来源

Apache License 2.0，见 [LICENSE](LICENSE)。
衍生自 [ldjx7/multi-agent-account-manager](https://github.com/ldjx7/multi-agent-account-manager)（叠号）。
