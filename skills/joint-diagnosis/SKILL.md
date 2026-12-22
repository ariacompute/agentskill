---
name: joint-diagnosis
description: 运维联合诊断：本体定位、下游校验与历史比对三步取证，判断是否需要升级或转人工。
---

# 联合诊断（joint-diagnosis）

| 项 | 内容 |
| --- | --- |
| 技能名 | joint-diagnosis |
| 版本 | 1.3.0 |
| 需求编号 | F4-03 |
| 触发场景 | 单点已定位但需判断下游影响、消息堆积或时延异常需要联合判断；单次排查默认查询预算 10 次（工具调用次数，不含步骤数） |
| 输入来源 | 运控库只读查询、AgentMem 只读图谱与知识、已入库指标与日志；步骤用能力名，实际工具名以 `tools/list` 返回名称与 schema 为准（前缀随客户端变化），不可用能力须注明未授权或未配置 |
| 允许工具 | `search_terms`、`graph_retrieve`、`read_knowledge`、`query`、`neighbors`、`path`、`check_answerable` |
| 禁止能力 | 派单、变更配置、写知识、写图谱、跑计算、重建图谱索引 |

诊断分三步：本体定位、下游校验、历史比对。三步各自取证，任一步缺数据都按降级处理，不用另外两步的结果替代。

## 输入契约

| 输入 | 要求 |
| --- | --- |
| 初始现象 | 调用方给出的对象、时间窗与观察到的异常 |
| 运控库 | 通过 `query` 只读读取，须记录查询语句与返回时间 |
| AgentMem | 本体节点、邻居关系、知识条款，条目须带版本 |
| 指标与日志 | 覆盖异常窗与历史对照窗 |
| 人工补充 | 现场操作记录与已知变更，注明来源与时间 |

## 能力与工具映射（允许工具全集）

| 能力 | 工具名（无前缀标准名） |
| --- | --- |
| 术语检索 | `search_terms` |
| 图检索 | `graph_retrieve` |
| 条款读取 | `read_knowledge` |
| 运控库只读查询 | `query` |
| 邻居展开 | `neighbors` |
| 路径查询 | `path` |
| 可答性检查 | `check_answerable` |

下表是四份手册共用的只读能力/工具白名单，按需选用，未用到的能力不代表必须调用；步骤正文只写能力名；AgentMem 工具名固定且无前缀，客户端若加前缀，以运行时 `tools/list` 返回为准。

## 执行步骤

1. 确认待判对象与时间窗，复述调用方给出的初始现象。
2. 用术语检索与图检索定位本体节点及其直接邻居。
3. 用运控库只读查询读取该对象的状态、配置摘要与队列长度。
4. 读取下游节点的消费速率、落库成功率与积压量，并与上游指标、日志按时序关联。
5. 用邻居展开与路径查询展开两跳依赖，标记共享资源、单点与拓扑爆炸半径。
6. 对照历史同时段基线，判断当前偏移是否落在正常波动内。
7. 消息堆积但消费速率与落库均正常时判为可观察的正常堆积；相关性不等于根因，不升级。
8. 缺关键指标或两侧数据矛盾时降级，写清缺口并转人工复核。
9. 汇总三步发现，输出四要素结论与分步明细。

## 输出契约（四要素）

| 要素 | 字段 | 说明 |
| --- | --- | --- |
| 结论 | `conclusion` | 三步合并后的判断，写明是否升级 |
| 依据 | `reasoning_chain`、`evidence`、`steps` | `steps` 按本体定位、下游校验、历史比对分三段 |
| 置信度 | `confidence`、`confidence_factors`、`low_confidence` | 任一步缺数据不得给 high |
| 下一步 | `recommended_next_step` | 明确继续观察、升级处置或转人工 |

```json
{
  "skill": "joint-diagnosis",
  "version": "1.3.0",
  "ai_generated": true,
  "requires_human_confirm": true,
  "conclusion": "上游积压属可观察的正常堆积，下游消费与落库正常，暂不升级。",
  "reasoning_chain": ["队列积压增长但消费速率同步提升", "落库成功率维持基线"],
  "steps": [
    {"stage": "ontology", "finding": "定位到队列与两个消费组", "evidence": ["graph:queue-7@v3"]},
    {"stage": "downstream", "finding": "消费速率与落库成功率正常", "evidence": ["metric:consume_rate", "metric:commit_ok"]},
    {"stage": "history", "finding": "同时段历史存在同等幅度堆积", "evidence": ["baseline:last-week"]}
  ],
  "evidence": [
    {"type": "metric", "ref": "queue_depth@2026-01-01T10:00Z", "quote": "depth 12000"},
    {"type": "metric", "ref": "consume_rate@2026-01-01T10:00Z", "quote": "1200/s"}
  ],
  "confidence": "medium",
  "confidence_factors": ["两侧指标一致", "缺少消费组线程状态"],
  "low_confidence": false,
  "missing_data": ["消费组线程状态"],
  "citations": ["concept-12@2#ef34ab56"],
  "recommended_next_step": "继续观察 30 分钟，若积压与消费速率同时回落则关闭。"
}
```

## 证据与引用规则

| 规则 | 要求 |
| --- | --- |
| 分步留痕 | 每个 stage 至少一条证据，证据须带对象与时间窗 |
| 库查询可复现 | 运控库结论须注明查询语句与返回时间，便于复核 |
| 引用格式 | 知识引用写成 `concept_id@version#content_hash` |
| 不跨步替代 | 本体定位的结论不能填补下游校验的空缺；相关性不等于根因 |
| 基线可比 | 历史比对须说明基线窗口与可比性，不做跨周期硬套；空结果、离线、错误、旧快照，或可答性结论 `verdict` 为 `partial` / `insufficient`，不得解释为健康 |

## 置信度与降级

| 置信度 | 判定条件 |
| --- | --- |
| high | 三步数据齐全且互相印证 |
| medium | 三步齐全但存在单一来源或未覆盖观测点 |
| low | 任一步缺关键数据、两侧矛盾或基线不可比 |

降级规则：缺关键指标立即转人工；不得用估算值替代缺失指标；降级时在 `missing_data` 中逐项列出缺口。

## 安全红线

| 红线 | 说明 |
| --- | --- |
| 只读 | 运控库仅允许 `query` 读操作，禁止任何写入语句；排查本身不授权写操作，401/403 停止重试，429 按 `Retry-After` 有限重试最多两次 |
| 不越权动作 | 不派单、不扩缩容、不重放消息、不写知识、不写图谱、不跑计算 |
| 不泄露 | 输出不含凭据、连接串、内网地址与个人隐私信息 |
| 不臆断 | 正常堆积的判定必须同时满足消费速率与落库正常，缺一条即不得下此结论 |
| 人工确认 | `ai_generated` 恒为 true，`requires_human_confirm` 恒为 true |
