# 2026-12-18 发送中断消息的显式恢复

上一轮 `162842c` 的 CI [50300089010](https://github.com/doimty/hark-stack/actions/runs/50300089010) 已三项全部成功并验真交付（133 XCTest、8 JS、12 UI、69必需页面/82 PNG）。802661字节未签名IPA与SHA256见同日重登额度伴随记录，不重跑成功构建、不合main。本轮只处理发送后进程终止/最终写盘失败遗留pending没有普通单消息恢复入口。

此前仓库外真实AccountStore重开+新ChatService运行已确认：空/离线同步均保留pending而canRetry=false；匹配服务端用户记录才可synced。另在实际send的onPending之后阻断hark-v1.tmp写入，成功/待审批/明确失败/需重登/暂不可用五类结果均留下pending，释放busy后仍不可处理。原证据 `~/.cache/hark-ui-preview-recovery/pending-restart-runtime-probe.json` 与相邻日志保存。这不是“请求肯定未发出”的证明，禁止自动重发。

服务只在内存记录当前worker拥有的消息key，在保存pending前取得所有权，结束时同busy一起释放；不改磁盘schema。聊天单元格通过服务所有权区分正在执行pending（时钟，无恢复按钮）与遗留pending（显示为送达未确认，既有44pt处理按钮）；历史只读不显示恢复按钮。账号其它任务/消息不被误认作这条消息仍在发送。原pending数据、key、retryText、附件字节和新composer草稿保留。

显式重试将pending和unknown统一先查询服务端；匹配记录则只合并并标synced，不调用send；成功查询无匹配才用原key、原文本/附件和最新thread重试。查询离线/失败/异常审批均停止，不再像旧unknown路径在预检不可用时继续发送；明确401/403保留重登处理，取消/合并写失败仍禁止发送。sheet说明先核对、草稿保留、查询不可用不发送，同时保留“可能重复”限制：快照缺记录不等于完整送达证明，真实服务端幂等仍未证实。展示sheet时收起键盘保留文本；与此前误报Reynard accessory无关，未删除/添加任何accessory实现。

新增8项PendingRecoveryTests实际驱动临时AccountStore与注入边界：重开不改文件/不发送；匹配快照零重发；空快照原key及新thread；pending/unknown×4预检失败不重发且文件不变；auth/取消保护；五类最终写失败释放所有权且可恢复；merge写失败不发送；真实附件缓存重开后原name/MIME/bytes恢复与成功清理。新增1项UIKit cell回归验证live/orphan/archive及复用、状态值和真实按钮action。现有133项不删，合计142 XCTest。

新增1项XCUITest通过真实App发送→保持POST等待→terminate→同一隔离真实文件重启，必须有不确定送达处理入口、零自动POST；离线点击恢复不发送且保留草稿；再重启后输入新草稿，通过实际sheet显式重试。两种服务端状态分别要求“缺记录→只发1次且原key/文本”“已送达→只合并，POST为0”。网络fixture仅DEBUG Simulator，UI_TEST_STORE_ID经UUID验证只命名隔离目录；可用同步/busy完成状态与请求计数作为诊断，不替代真实按钮/文本断言。原69页门槛不减，新增live/重开/sheet/离线/原key重试/服务端已送达6页，合计13 UI、75必需页面。

提交前：Swift5 DEBUG iOS17 Simulator及iOS15设备语法解析、diff检查通过；8项生产邮箱JS通过；Linux隔离实际编译运行新增8项、现有服务11项、浏览器8项、重登额度5项合计32/32通过。Linux服务副本移除UIKit/read-state/default平台网络依赖和1条composer断言；仓库原iOS测试完全保留，平台vault/cookie入口trap；证据 `~/.cache/hark-ui-preview-recovery/pending-recovery-round/local-validation.json`。UIKit与新XCUITest仍需新CI，不能以Linux/parse代替Simulator或真机验收。核对远端等于提交直接父后deploy-key非强制快进preview，等完整CI/新截图/IPA逐项验真再交付。

原GOAL-PROGRESS草稿SHA256 `77ad50b9b5d1c1dccdf6c69fa674d8e8e684a474dd07f2a42efcb9d1b28b136c`与quick两文件保持原样，不暂存不删。成功结果先伴随文档本地追加，随下一功能提交发布。图片工具持续空白，目视、真实Hark网络/Keychain及iOS15.1.1真机验收仍未完成；main不合，名称/README非官方声明/图标不变，goal active。
