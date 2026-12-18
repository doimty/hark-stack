# 2026-12-18 发送中断消息的显式恢复

上一轮 `162842c` 的 CI [50300089010](https://github.com/doimty/hark-stack/actions/runs/50300089010) 已三项全部成功并验真交付（133 XCTest、8 JS、12 UI、69必需页面/82 PNG）。802661字节未签名IPA与SHA256见同日重登额度伴随记录，不重跑成功构建、不合main。本轮只处理发送后进程终止/最终写盘失败遗留pending没有普通单消息恢复入口。

此前仓库外真实AccountStore重开+新ChatService运行已确认：空/离线同步均保留pending而canRetry=false；匹配服务端用户记录才可synced。另在实际send的onPending之后阻断hark-v1.tmp写入，成功/待审批/明确失败/需重登/暂不可用五类结果均留下pending，释放busy后仍不可处理。原证据 `~/.cache/hark-ui-preview-recovery/pending-restart-runtime-probe.json` 与相邻日志保存。这不是“请求肯定未发出”的证明，禁止自动重发。

服务只在内存记录当前worker拥有的消息key，在保存pending前取得所有权，结束时同busy一起释放；不改磁盘schema。聊天单元格通过服务所有权区分正在执行pending（时钟，无恢复按钮）与遗留pending（显示为送达未确认，既有44pt处理按钮）；历史只读不显示恢复按钮。账号其它任务/消息不被误认作这条消息仍在发送。原pending数据、key、retryText、附件字节和新composer草稿保留。

显式重试将pending和unknown统一先查询服务端；匹配记录则只合并并标synced，不调用send；成功查询无匹配才用原key、原文本/附件和最新thread重试。查询离线/失败/异常审批均停止，不再像旧unknown路径在预检不可用时继续发送；明确401/403保留重登处理，取消/合并写失败仍禁止发送。sheet说明先核对、草稿保留、查询不可用不发送，同时保留“可能重复”限制：快照缺记录不等于完整送达证明，真实服务端幂等仍未证实。展示sheet时收起键盘保留文本；与此前误报Reynard accessory无关，未删除/添加任何accessory实现。

新增8项PendingRecoveryTests实际驱动临时AccountStore与注入边界：重开不改文件/不发送；匹配快照零重发；空快照原key及新thread；pending/unknown×4预检失败不重发且文件不变；auth/取消保护；五类最终写失败释放所有权且可恢复；merge写失败不发送；真实附件缓存重开后原name/MIME/bytes恢复与成功清理。新增1项UIKit cell回归验证live/orphan/archive及复用、状态值和真实按钮action。现有133项不删，合计142 XCTest。

新增1项XCUITest通过真实App发送→保持POST等待→terminate→同一隔离真实文件重启，必须有不确定送达处理入口、零自动POST；离线点击恢复不发送且保留草稿；再重启后输入新草稿，通过实际sheet显式重试。两种服务端状态分别要求“缺记录→只发1次且原key/文本”“已送达→只合并，POST为0”。网络fixture仅DEBUG Simulator，UI_TEST_STORE_ID经UUID验证只命名隔离目录；可用同步/busy完成状态与请求计数作为诊断，不替代真实按钮/文本断言。原69页门槛不减，新增live/重开/sheet/离线/原key重试/服务端已送达6页，合计13 UI、75必需页面。

提交前：Swift5 DEBUG iOS17 Simulator及iOS15设备语法解析、diff检查通过；8项生产邮箱JS通过；Linux隔离实际编译运行新增8项、现有服务11项、浏览器8项、重登额度5项合计32/32通过。Linux服务副本移除UIKit/read-state/default平台网络依赖和1条composer断言；仓库原iOS测试完全保留，平台vault/cookie入口trap；证据 `~/.cache/hark-ui-preview-recovery/pending-recovery-round/local-validation.json`。UIKit与新XCUITest仍需新CI，不能以Linux/parse代替Simulator或真机验收。核对远端等于提交直接父后deploy-key非强制快进preview，等完整CI/新截图/IPA逐项验真再交付。

原GOAL-PROGRESS草稿SHA256 `77ad50b9b5d1c1dccdf6c69fa674d8e8e684a474dd07f2a42efcb9d1b28b136c`与quick两文件保持原样，不暂存不删。成功结果先伴随文档本地追加，随下一功能提交发布。图片工具持续空白，目视、真实Hark网络/Keychain及iOS15.1.1真机验收仍未完成；main不合，名称/README非官方声明/图标不变，goal active。


## 14:08 UTC 已推送与单元产物

已核对远端preview=`162842c`是直接父、main=`4bb870d`后，以deploy-key ssh.github.com:443和逐命令GIT_SSH_COMMAND普通快进推送`a0a062641b59a1b303418b55b40b55bf49b5a588`。CI [50310371964](https://github.com/doimty/hark-stack/actions/runs/50310371964) attempt1运行中，无重复触发。单元job155186836318实际runner1000011138完成success；原产物17232633309，315340字节，SHA256 `44caac39ae5b7cc5ab2bbe1ac92c59515f7d2bfc40a1664275d7c10e16a74e01`，GitHub元数据/CRC/声明执行精确集合验证142/142 XCTest及8/8 JS通过，含8项PendingRecovery及1项UIKit恢复按钮复用。59份执行源绑定当前commit，24条诊断标准化与上一轮完全一致、无新增。UI job155189530898取得runner1000011140，75页点击步骤执行中；尚无新UI截图/设备IPA，未将整轮验收通过。6份此前已交付功能IPA逐字节复核保留。


## 等待UI期间的下一项实际取证（未修改生产实现）

仓库外新增受控URLSession探针调用当前生产`fetchSnapshotFrames`/`orderedSnapshotMessages`，6种HTTP200异常正文（缺frames、错误正文、frames null/对象、非法字符串帧、snapshot messages null）均被接受为空解析结果；两种合法空集合对照同样接受。随后实际`ChatService.retry`→原default snapshot closure→`fetchChatSnapshot`→真实被URLProtocol拦截的GET→merge→注入send入口，以上8种输入均snapshot GET=1、send entry=1、原key保留。说明“查询成功但正文无效”仍会被当前解析当作未找到记录；不是实际Hark重复发送已发生。证据`~/.cache/hark-ui-preview-recovery/snapshot-response-runtime-probe.json`及两个原日志，默认HarkAPI边界仅在仓库外接入显式合成URLSession配置，其余平台仍trap、无真实凭据/网络。待当前恢复轮完整CI闭环后，将严格区分无效与有效空快照列为下一项独立修复，不在同轮混入实现。


## 14:33 UTC UI 产物独立验真通过，设备尚排队

UI job155189530898实际runner1000011140 completed/success，13项声明/执行完全相等全通过；原69页均保留，新增6页共75必需页面，89张RGB1320×2868 PNG完整解码/chunk CRC、原ZIP CRC、解出文件逐字节一致、PNG/AX同设备同用例/相邻时间绑定通过，无约束/ambiguous/unbalanced appearance诊断。原UI产物17233518167，93503097字节，SHA256 `2ed462f17cde82683450c21d6d2418adf783d9577f19b1cec845b6cdb793f6a3`。

新增恢复UI99.100秒，日志6次App启动、6次终止（含teardown），真实点击处理按钮及3次“重试发送”。重开后POST=0；离线预检通过实际XCTest读取完整XCUI value断言POST=0、提示“本次没有重新发送”且草稿保留；可用查询无记录分支snapshot1→4、send0→1、postedKeys精确等于原磁盘key；已有服务端记录分支snapshot1→2、send0→0、postedKeys=[]，两分支均只有1条原文本、保留`Keep my new draft`并撤掉恢复按钮。处理入口/查询离线/最终完成PNG-TXT及原始观察记录已绑定。观察记录是Swift插值的NSDictionary/NSArray描述（不是JSON），外部核验脚本最初按JSON解析失败，已严格解析原六个字段及桥接数组；未改App/断言/CI。AX debugDescription截断table诊断value，离线零发送的精确数字来自执行中的XCTest断言，不能冒称AX里看到完整计数。

几何复核：transcript结束于composer前，input在composer内，重开处理按钮44×44pt且在表内可点。原下拉按住请求均0、松手增加，两色玻璃底栏既有断言、新额度25→60及随后发送、7组真实浏览器启动上下文继续通过；主动浏览器超时81.753秒，无Cancel点击，pending→expired45.159秒。新截图再次view_image仍空白，保存`pending-geometry-and-visual-limit.json`，不假称逐张目视。设备job155201817602仍queued、runner未分配、无steps；GitHub容量提示不等于取消，继续同run等待、不另开构建、不验收整轮。当前最新交付仍162842c的已验真包。


## 14:41 UTC 设备 runner 排队取消，按授权仅记录终态重试

CI50310371964最终completed/failure。单元/UI job均success且原产物已验真，设备job155201817602在排队约15分钟后cancelled：API明确runner_id=0、steps=[]，公开原注释为`Internal server error`及`The job was not acquired by Runner of type hosted even after multiple attempts`，附macOS容量提示；原HTML和终态JSON保存在对应run证据目录。没有设备构建执行、没有新IPA，不能将本轮报全绿。按既有runner容量取消授权，仅提交本伴随进度记录正常快进preview重新触发完整流水线，生产/测试/workflow内容与a0a0626逐字节不变；不重跑任何已成功整轮、不合main。上一可用交付仍162842c。下一项快照有效性修复待本恢复轮完整验收后再进。
