# Hark Stack · 逐步交接

本文件是唯一交接入口。对话记录不保证保留；接手前先读本文件，再做代码或云端操作。

## 规则

1. 每完成一步代码改动，就在本文件「步骤记录」末尾追加一条，和代码同一个提交。
2. 每条必须写：本步意图、改动文件、实际验证结果、未验证项、对应提交、下一步。
3. 验证状态只用三种：**已通过**（附命令或运行链接）、**失败**（附错误输出）、**没有执行**。不放宽为「应该可以」。
4. 云端结果在提交后补记，不改写历史条目，追加新条目。
5. 只在 `feat/**` 分支提交；不直接写 `main`，不强行推送，不改默认分支。

## 基线

- 仓库：`doimty/hark-stack`，公开仓库，默认分支 `main`。
- 工作分支：`feat/ios-reliability`。
- 基线提交：`8347bfb`（修复 iOS 15.1.1 下拉刷新 WebKit 主线程崩溃），本分支已包含。
- 云端已通过：`eb23c37`（UIKit 单元测试 + iOS 15 未签名 IPA，run 49148842719）。
  该结果**不包含**它的后续本地改动。

## 当前进度

### 已上传并云端验证

| 提交 | 内容 | 云端结果 |
|---|---|---|
| `eb23c37` | 本地数据写保护、真实任务取消、同账号互斥、附件重试保护、草稿保留、限量读取 | 测试通过；IPA 构建通过；[run 49148842719](https://github.com/doimty/hark-stack/actions/runs/49148842719) |

### 本地已完成、尚未提交

对比基线 `eb23c37`：6 个文件，+182 / −45。

| 改动 | 文件 | 意图 |
|---|---|---|
| 代理保存失败提示 | `UI/AccountListViewController.swift` | 不再吞掉存储错误并误报「已保存」 |
| 刷新结果反馈 | 同上 | 全成功静默、部分失败提示数量、全失败显示原因；防重复下拉 |
| 消息删除一致性 | `Core/AccountStore.swift`、`Core/ChatService.swift`、`UI/ChatViewController.swift`、`UI/SheetViewController.swift` | 校验与删除放进同一次存储更新，失败回滚 |
| 弹窗禁用条件 | `UI/SheetViewController.swift` | 忙碌或不可重试时禁用按钮，不再点了才报错 |
| 长按复制快照 | `UI/ChatViewController.swift` | 复制选中时的文本，避免列表更新后错位或越界 |
| 搜索 | 同上 | 回填关键词、忽略空白、上下条循环、退出时清理 |
| 状态快照 | 同上 | 行号、单元格、复制、搜索统一读同一份消息快照 |
| 滚动保护 | 同上 | 同步不再强制跳底；搜索与阅读时不被抢位置；拖动和惯性时不自动定位 |
| 发送定位 | 同上 | 主动发送后退出搜索并定位到新消息 |
| 无障碍 | 同上 | 「回到底部」朗读未读数 |

本地静态检查：`git diff --check` 已通过；没有 Swift 编译器和 XCTest，**没有执行**编译与单元测试。新增测试也**没有执行**。

### 未验证

- 新增测试 `testAccountStoreMissingFileAllowsFirstWrite`、`testAccountStoreUnreadablePathRefusesWrite`、`testAccountStoreCorruptFilesRefuseWritesAndPreserveOriginal`、`testRetryNeverDropsFiles`、`testBoundedFileRead`、`testExclusiveWorkerAndCancellation`、`testDiscardPreservesLatestReplyAndRollsBackRejectedChange`、`testQuotaRefreshFeedback`、`testFinderCyclesOnlyAcrossMatchingMessages`、`testFinderPreviousWrapsAndHandlesShrinkingResults`：本地**没有执行**，云端待跑。
- iOS 15.1.1 真机：登录、键程、滚动、搜索定位、附件、停止发送：**没有执行**。
- IPA 只验证过 `eb23c37`，不代表本地改动可发布。

## 步骤记录

### 2026-12-14 03:19 · 建立交接文档

- 意图：把散落在对话外的进度、判据和未验证项收进仓库，供后续接手。
- 改动：新增本文件。
- 验证：`git ls-remote` 已核对分支与远端；GitHub 现存文档只有 `HARK-IOS15-STATUS.md`、`protocol-spec.md`、`ui-spec.md`，本文件此前不存在。
- 未验证：本文件尚未提交、推送。
- 下一步：和本地改动一起提交并推送，云测跑完后在本节之后追加结果条目。

## 下一步

1. 提交本地 6 个文件与本文件，推送 `feat/ios-reliability`。
2. 等 UIKit 单元测试和 iOS 15 IPA 构建，把结果追加到步骤记录。
3. 云测通过后，在 iOS 15.1.1 真机验证：冷启动、下拉刷新、发送/停止、附件、搜索定位、阅读历史时刷新。
4. 真机问题修完后，再评估合并到 `main`。
