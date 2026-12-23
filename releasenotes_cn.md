# agentskill 发布说明

## 一、平台总览

agentskill 交付 Aria 的四份生产运维域技能手册、把它们发布出去的注册载荷，以及一条把它们送进
agenthub、再拉到 agent 的脚本链：

```
install → register → sync → pull → bind-skills
```

- **install**：把手册复制进 agenthub 容器，使手册的 `file://` 端点可读。
- **register**：创建或更新 `kind=skill` 注册源。
- **sync**：把这四条 skill 记录导入 agenthub 资源目录。
- **pull**：逐条经 `GET /api/resources/{id}/manual` 取回正文，写入 agent 技能目录。
- **bind-skills**：打印（`--apply` 时保存）把四个技能绑到某个 agent 的记录。

仓库只含手册、载荷与脚本，不含服务端、agent 运行时、模型调用或数据库代码。

## 二、四个技能

| 技能 | 需求编号 | 用途 |
| --- | --- | --- |
| `fault-scoping` | F4-02 | 基于已入库告警、资产档案、指标与日志，结合 AgentMem 只读图谱与知识做故障定界，输出四要素结论 |
| `joint-diagnosis` | F4-03 | 本体定位、下游校验、历史比对三步联合诊断，判断是否升级或转人工 |
| `report-draft` | F4-01 | 按故障报告与巡检报告两类章节，基于已入库时间线与证据起草待复核报告 |
| `knowledge-qa` | F4-04 | 先判知识库可答性，可答时给出带 `concept_id@version#content_hash` 引用的答案 |

每份手册都是一个 `SKILL.md`：以 YAML front matter 起始（**恰好**含 `name: <slug>` 与
`description: ...` 两个键，其中 `description` 与注册载荷条目逐字一致），正文首行
`# 中文标题（slug）`，正文只有一个 8–10 步的编号步骤列表（每步不足 200 字），其余信息用表格；
输出契约另附一个 fenced `json` 示例块，步骤解析会整段忽略。这些格式被不同消费方读取——
agenthub 取 front matter 之后首个 `# ` 行当标题、`数字.` 行当步骤；dsh 用 front matter 的
`name` / `description` 发现技能；agent 取目录名当技能名——因此是格式契约，不是写作风格。
自 v1.2.0 起脚本在 `pull` 时也校验 front matter；对记录版本低于 1.2.0 的旧格式手册，
v1.2.0+ 脚本仍接受并打印告警。

## 三、注册载荷

- `registry/skills.json`：四条技能的 name、description、version、repository、目录 URL、tags、
  可用工具、package 与 docs。URL 固定为
  `file:///var/lib/agenthub/files/agentskill/skills/<slug>`，与 `install` 的落点一致。七项允许工具
  在载荷与四份手册中都按 AGENTS.md 的规范顺序排列，调用产物的能力列表随之保持该顺序。
- `registry/agenthub-source.json`：上游源声明，namespace 与 name 都是 `agentskill`，`kind=skill`，
  `enabled=true`，`fixture=false`，指向
  `http://host.docker.internal:8099/registry/skills.json`。

8099 上的静态目录只用于内网同步，不得暴露到公网。

## 四、同步脚本

`scripts/agenthub-skill-source.sh` 是唯一入口。所有子命令默认 dry-run，只有 `--apply` 才写。
dry-run 仍可能发只读 GET（`register` / `sync` 查源、`bind-skills` 读资源），`pull` 还会下载并
校验正文；但没有 `--apply` 时一律不落盘。

| 选项 / 环境变量 | 作用 |
| --- | --- |
| `--hub-url` / `AGENTHUB_URL` | agenthub 地址（默认 `http://localhost:3500`） |
| `--namespace` / `AGENTHUB_SKILL_NAMESPACE` | 注册命名空间（默认 `agentskill`） |
| `--agent` / `AGENTHUB_SKILL_AGENT` | `bind-skills` 的目标 agent（默认 `demo-agent`） |
| `--via container` / `host` | pull 落点：agent 容器（默认）或宿主机目录 |
| `--force` | 覆盖本地字节已漂移、或未记录的目录 |
| `--prune` | 删除 manifest 里记录、但上游已不再列出的目录 |
| `AGENTHUB_CONTAINER` / `AGENT_CONTAINER` | install 与 pull 使用的容器名 |
| `AGENTHUB_FILES_DIR` / `AGENT_RSI_SKILLS_DIR` / `AGENTSKILL_SKILLS_DIR` | 安装、容器拉取与主机拉取的目录 |
| `AGENT_SKILLS_DIR`（已弃用） | `AGENT_RSI_SKILLS_DIR` 的旧别名：新变量未设置时兼容读取并告警；两者都设置时告警并忽略旧名；告警在参数解析后打印，`--help` 保持干净 |

`install` / `register` / `sync` 会拒绝 `url` 前缀与
`file://$AGENTHUB_FILES_DIR/$NAMESPACE/skills/` 不符的载荷，dry-run 同样拦截；
`AGENTHUB_FILES_DIR` 末尾多余的斜杠先规范化。`pull` / `bind-skills` 不依赖这个仅 install
使用的目录，只校验载荷 URL 的 namespace 段与当前 `$NAMESPACE` 一致。

凭据只从环境读取。同时设置 `AGENTHUB_EMAIL` 与 `AGENTHUB_PASSWORD` 时优先登录换取 owner 会话
（即使也设置了 `AGENTHUB_API_KEY`），会话 cookie 写在临时文件里，退出（含失败）即删除；因为
API key 的 `IsOwner=false`，看不到新同步的 restricted 记录。`AGENTHUB_API_KEY` 仅在缺少邮箱/
密码时作为兜底；登录失败且同时有 key 时，`register`/`sync` 告警并回落到 key，`pull`/`bind-skills`
仍直接失败，不掩盖可见性问题。

| 子命令 | 需要的权限 |
| --- | --- |
| `register` / `sync` | `sources:manage` |
| `pull` | `resources:read` |
| `bind-skills --apply` | `resources:write` |

## 五、pull 行为

- 读取命名空间内已批准的 `kind=skill` 记录（每页 100 条），对同名技能只保留**语义化版本最高**
  的一条（agenthub 去重键含 version，升级后旧记录仍留在目录中）；被取代的旧记录点名写日志并跳过，
  `pulled N skill(s)` 的 N 为技能数而非记录数。`bind-skills` 同样按最高版本解析，并替换指向旧
  版本记录的绑定。
- 已批准列表为空时，先复查不带 status 的可见记录：有可见但未批准的记录（策展）时告警并返回；
  owner 会话可见全部记录，因此仍为空表示记录已被策展删除/下线、`last_sync_count` 已陈旧，同样
  告警而不报错。仅非 owner 身份（API key）检查注册源 `last_sync_count`：大于 0 时非零退出；
  源查询被 403 拒绝时也以非零退出并提示改用 owner 会话，不再额外要求超出 `resources:read` 的
  `sources:manage`，也绝不把空列表当作成功（见第十六节 R3′）。
- 逐条 `GET /api/resources/{id}/manual`；非 200 一律跳过并打印 HTTP 状态。404 表示该记录没有
  可读手册，或镜像尚未包含该路由。
- 写盘前校验：名称是安全 slug、存在 front matter 时**恰好**含 `name` 与 `description` 两个键
  （`name` 等于技能名、`description` 非空；记录版本 ≥ 1.2.0 强制要求 front matter，低版本仅告警
  并接受）、正文首行以 `# ` 开头、
  UTF-8 正文不超过 256 KiB、`sha256` 与响应一致、`bytes` 给出时也必须一致。全部已批准手册
  都校验失败时 `pull` 以非零退出，并给出手册/脚本版本不一致的排查提示。
- 在目标目录的 `.agenthub-skills.json` 记录 `{name: {resource_id, sha256}}`；只有 `create` 与
  `update` 会改动 manifest。manifest 丢失或由旧版本写入时，同名目录即使字节一致也会判为
  `skip-unrecorded`，需从备份恢复或用 `--force` 重新收编。
- 本地 sha256 与 manifest 记录不一致（有人手改）时跳过；未记录但同名目录已存在时也跳过；
  `--force` 才覆盖。
- `--prune` 只删除 manifest 里记录、且上游已不再列出的目录；未记录的目录永不自动删除。
- 目录权限 `0755`、文件 `0644`；默认写入 agent 容器，`--via host` 则写
  `$AGENTSKILL_SKILLS_DIR`（默认 `~/.ariacompute/skills`）。

默认经容器写盘，因此宿主机目录属主不是当前用户时不会在常用路径上触发 `EACCES`。

## 六、安全

- 技能只读：允许工具固定为 `search_terms`、`graph_retrieve`、`read_knowledge`、`query`、
  `neighbors`、`path`、`check_answerable` 七项，四份手册一致并与 `registry/skills.json` 的
  `tools` 数组逐项对齐。不派单、不改配置、不重启、不扩缩容、不写知识或图谱、不跑计算、不重建索引。
- `ai_generated` 与 `requires_human_confirm` 恒为 true；低置信度结论交人工。
- 输出不含凭据、令牌、内网地址与个人隐私。
- 脚本不保存凭据；每次覆盖前都做 slug、front matter 一致性、尺寸、哈希与首行校验。

## 七、文档

`README.md` 与 `README_cn.md` 给出安装与五个子命令的可复制命令；`AGENTS.md` 记录目录、格式与
脚本硬约束，以及离线验证块；`requirements.md` 定义 SK-1 – SK-7 与验收项；`task.md` 保留交付
基线、实测摘要与未完成事项。

## 八、Breaking changes

- **`bind-example` 已更名为 `bind-skills`**（`95ec881`，v1.1.0）。不保留别名，旧子命令会以
  `error: unknown argument: bind-example (try --help)` 失败；请把脚本、CI 与文档中的调用改为
  `bind-skills`。`--agent` 现按 agent 资源 **name** 匹配（不再按 id），未命中时列出可用名称并
  以非零退出。
- **凭据优先级反转**（`e9fa909`，v1.1.1）。同时设置 `AGENTHUB_EMAIL` 与 `AGENTHUB_PASSWORD` 时，
  即使也设置了 `AGENTHUB_API_KEY`，脚本仍先登录换取 owner 会话；因为 API key 的
  `IsOwner=false`，在 `pull`/`bind-skills` 中看不到新同步的 restricted 记录。
  `AGENTHUB_API_KEY` 仅在未提供邮箱密码时作为兜底（以及 `register`/`sync` 登录失败后的回落）。
- **手册新增 YAML front matter**（`v1.2.0`）。四份 `SKILL.md` 顶部新增 `name: <slug>` 与
  `description: <中文摘要>`（与注册载荷的 description 逐字一致），`registry/skills.json` 版本
  由 `1.1.1` 升为 `1.2.0`。**手册与同步脚本必须同时升级**：旧版脚本遇到带 front matter 的
  v1.2.0 手册会报 `manual does not start with a markdown title`，跳过全部四份技能却仍以 exit 0
  结束。请先升级 `scripts/agenthub-skill-source.sh` 到 v1.2.0+，再执行 `install --apply`、
  `register --apply`、`sync --apply`。v1.2.0+ 脚本仍接受无 front matter 的旧手册（记录版本低于
  1.2.0 时告警）。详见第十三节。
- **front matter 必须恰好两个键**（`v1.3.0`）：运行时现拒绝 `version:` 等额外键，与静态守卫及
  AC-3 一致。
- **版本递增会在 agenthub 目录留下旧记录**（`v1.3.0`）：`pull` 与 `bind-skills` 现始终按最高
  语义化版本解析；在支持 `POST /api/registry-sources/{id}/prune` 的 agenthub 上，依次执行
  `sync --apply` → `bind-skills --apply` → `sync --apply --prune`（重绑必须在导入新记录之后、
  清理之前）即可下线旧记录。详见第十四、十五节。

## 九、前置与兼容性

- 可达的 agenthub（默认 3500 端口），包含注册源管理与 `GET /api/resources/{id}/manual`。
- `install` 与默认的容器侧 `pull` 需要 `docker` 权限；脚本需要 `bash`、`curl` 与 `python3`。
- agenthub 容器需能解析 `host.docker.internal`（或改源 URL），否则 `register` / `sync` 读不到
  `registry/skills.json`。
- 旧镜像没有 `/manual` 时一律 404，`pull` 会跳过全部技能；需先升级镜像。

## 十、验证

本版本 `make verify` 通过：`bash -n` 加 `tests/acceptance.sh`（140 项，内置带身份语义的本地
agenthub 替身，覆盖离线守卫（7 行能力→工具映射表、README 与载荷一致、措辞）、URL/namespace
守卫、尾斜杠规范化、弃用告警时序、替身的 namespace/status
过滤与标题解析、restricted 可见性（API key 看不到记录、owner 会话可拉取与绑定）、空列表守卫
（403 fail-closed）、文档迁移顺序、绑定感知的 prune 守卫、悬空绑定自愈、
`register`/`sync` 登录失败回落、pull 的 front matter 校验矩阵（`name` 不符、缺 `description`、
未加引号 YAML 分隔符、未闭合、旧格式版本门与全部失败非零退出），以及漂移、`--force`、
`--prune`、未记录、摘要篡改与 404 分支）。
有 Docker 时可跑 `make verify-docker`（12 项，可选），在一次性非 root 容器里实测
`install --apply` 与容器侧 `pull --apply` 的 docker 命令本体。离线检查包括两份 registry JSON 解析和四份手册的格式
守卫（四条记录、名称唯一、front matter 含 `name`/`description` 且与载荷一致、8–10 个编号步骤、
单步不足 200 字、正文不超过 256 KiB、工具按规范顺序）。脚本行为
由 `--help`（退出 0）、无子命令（退出 2）、未知参数（退出 1）固定；`install` 的 dry-run 会打印
两条 docker 命令并报告四份手册。

首次部署仍需对真实实例依次执行
`install --apply → register --apply → sync --apply → pull --apply`，再执行
`bind-skills --apply`；这条链的验收项是 `requirements.md` 的 AC-10 – AC-17。

## 十一、v1.1.0 内容增强（2026-12-21）

v1.1.0 时四份手册的结构保持不变（当时的首行标题尚无 front matter、8–10 个编号步骤、表格、
单一 JSON 块、工具按规范顺序），只在既有单元格与步骤内改写文字，吸收 ongrid 风格的 RCA 方法论：指标/日志/
链路追踪关联、拓扑爆炸半径、相关不等于根因、默认查询预算 10 次与 401/403 停止、429 有限重试，
以及以 `tools/list` 为准的运行时工具发现。手册、`registry/skills.json` 与 README 示例中的
版本由 1.0.0 升为 1.1.0；`task.md` 更新了实测字节数与 sha256 基线。技能数量与交付链、验收套件
均未改变。

## 十二、v1.1.1 内容一致性修订（2026-12-21）

修复完整度评估 v6 的内容层发现 C1 – C5，结构与工具白名单不变：

- **C1**：`fault-scoping` 与 `report-draft` 删除「链路追踪」关联——当前输入契约与允许工具都没有
  trace/span 来源。
- **C2**：`completeness=unknown` 改为 AgentMem `check_answerable` 的真实词汇
  （`verdict` 为 `partial` / `insufficient`；AgentMem 不存在 `completeness` 字段）。
- **C3**：`requirements.md` 新增 SK-1.8 内容与检索纪律，并在 `AGENTS.md` 回写查询预算、
  401/403/429 重试、相关性≠根因、沉默失败、能力名/工具名分离与外部文本不作指令等约束。
- **C4**：步骤正文只写能力名，每份手册新增「能力与工具映射」表；实际调用名以 `tools/list` 为准。
- **C5**：查询预算注明「工具调用次数，不含步骤数」。

四份手册、`registry/skills.json` 与 README 示例版本由 1.1.0 升为 1.1.1；`task.md` 更新基线。
静态守卫补充对应断言，`make verify` 仍为 66 项全部通过。

## 十三、v1.2.0 — dsh 兼容 front matter 与拉取校验（2026-12-22）

修复完整度评估 v8 的发现 F1 – F6。本次为**格式契约变更**，按 minor 版本递增：

- 四份 `SKILL.md` 顶部新增 YAML front matter：`name: <slug>`（等于目录名）与
  `description: <中文摘要>`（与 `registry/skills.json` 对应条目逐字一致）。正文首行仍是
  `# 中文标题（slug）`，agenthub 的 `/manual` 标题与步骤解析保持不变。
- `registry/skills.json` 版本号（以及手册 `| 版本 |` 行与 JSON 示例中的版本）由 `1.1.1` 升为
  `1.2.0`；`task.md` 刷新字节数与 sha256 基线。
- **迁移（必须执行）**：手册与 `scripts/agenthub-skill-source.sh` 必须同时升级。先部署
  v1.2.0+ 脚本，再依次执行 `install --apply` → `register --apply` → `sync --apply` →
  `pull --apply`。旧版脚本遇到 v1.2.0 手册会报 `manual does not start with a markdown title`、
  打印 `nothing pulled` 并以 exit 0 结束，静默跳过全部四份技能。若主机已处于该状态，升级脚本后
  重跑 `pull --apply` 即可：manifest 只记录成功写入的技能，下次会补齐四份。
- 向后兼容：v1.2.0+ 脚本仍接受记录 `version` 低于 1.2.0 的无 front matter 旧手册，仅打印告警。
- `pull` 现严格解析 front matter（不允许标量中出现未加引号的 YAML 分隔符）、校验 `name` 等于
  技能名且 `description` 非空，区分「front matter 畸形」与「缺少 `# ` 标题」，并在一份手册都
  未拉下来时以非零退出。
- 验收套件新增 `front matter description == 载荷 description` 断言，并覆盖畸形 front matter、
  `name` 不符、缺 `description` 与旧格式等分支。

## 十四、v1.3.0 — 按版本解析与守卫对齐（2026-12-23）

修复完整度评估 v9 的 G1 – G3 与残留 D1 – D3、R1 – R3。四份手册措辞调整，手册与载荷版本由
`1.2.0` 升为 `1.3.0`；`task.md` 刷新字节数与 sha256 基线。

- **G1（P2）**：agenthub 去重键为 `(namespace, name, version)`，v1.2.0 强制升级后每个技能留下
  两条已批准记录，且按随机 ID 排序。`pull` 与 `bind-skills` 现按语义化版本最高者解析，点名日志
  `ignore superseded record <name> v<旧> (id …); using v<新> (id …)`，`bind-skills` 还会替换指向
  旧版本记录的绑定。**迁移说明**：先执行 `sync --apply` 导入新版本记录，再执行
  `bind-skills --apply` 把绑定替换为新版本 id，最后执行 `sync --apply --prune` 经 agenthub 的
  `POST /api/registry-sources/{id}/prune` 下线源有的旧记录（见第十五节）；`pull` 侧最高版本
  解析仍作为纵深防御保留。
- **G2（P3）**：运行时 front matter 校验现与静态守卫及 AC-3 一致，恰好要求 `name` 与
  `description` 两个键，额外键 fail-closed 并给出可区分诊断。
- **G3（P3）**：`pull` 先按技能去重再生成计划，`pulled N skill(s)` 的 N 为技能数而非记录数；
  存在重复记录时另打印 `resolved N skill(s) from M approved record(s)`。
- **D1 / D2 / D3**：验收与离线守卫新增 7 行能力→工具映射表的精确断言，把两份 README 示例 JSON
  与 `tests/acceptance.sh` 的手动用例夹具绑定到 `registry/skills.json` 这一唯一来源，并固定映射表
  措辞（`允许工具全集`、`按需选用`），避免「列出七项能力」被误读为「每份手册必须调用全部能力」。
- **R1（P3）**：`pull` / `bind-skills` 不再依赖仅 install 使用的 `AGENTHUB_FILES_DIR`，只校验载荷
  URL 的 namespace 段与当前 `$NAMESPACE` 一致。
- **R2 / R3（P3）**：已批准列表为空时先查不带 status 的可见记录；策展未批准与 owner 会话下记录
  已删除/下线的情况均告警返回，不再因陈旧的 `last_sync_count` 误报。仅非 owner 身份检查
  `last_sync_count`；403 时以非零退出并给出改用 owner 会话的提示（见第十六节 R3′），而非额外
  要求 `sources:manage` 或把空列表当作成功。

## 十五、`sync --prune` 对接 agenthub 源清理（2026-12-23）

agenthub 新增 `POST /api/registry-sources/{id}/prune`（`sources:manage`），目录清理不再需要策展人
手工删除。`agentskill` 复用 `sync --prune`，不新增子命令，也不自动清理：

- `sync --prune`（dry-run）额外打印 `[dry-run] POST …/prune` 但不调用接口；
  `sync --apply --prune` 在成功 `sync` 后再调用 prune，打印 `pruned N record(s)` 与排序后的
  `deleted_ids`。prune 返回 4xx/5xx 时命令以 `prune registry source: HTTP <status> <body>` 失败退出。
- `--prune` 仅对 `sync` / `pull` 有效：`pull` 仍只删 manifest 记录而上游不再列出的本地目录；
  `sync` 则清理 agenthub 侧源有记录。
- 调用 prune 前（dry-run 同样），`sync --prune` 以 `registry/skills.json`（上游载荷）的
  `(name, version)` 键为准，结合可见目录把 id 映射到键，再核对所有 agent 的
  `kind_config.agent.skills`：若仍有绑定指向将被删除的记录，则以 `sync --prune refused` 拒绝并
  列出 `agent=id`；这也能拦住「导入前就重绑」的错误顺序（此时目录里只有旧版本记录）。非 owner
  身份看不到某个绑定 id 时同样 fail-closed。prune 本身不改写 agent 绑定。
- 1.2.0→1.3.0 升级的安全顺序：`sync --apply`（导入新记录）→ `bind-skills --apply`（**在导入之后、
  清理之前**重绑到新 id）→ `sync --apply --prune` → `pull --apply`。上游故障、空载荷、截断或非法
  条目会让 agenthub 拒绝删除任何记录；`last_sync_count` 不变。
- 验收替身与测试覆盖 dry-run、成功、幂等、502 失败、绑定守卫、悬空绑定修复、安全迁移顺序以及
  其他子命令拒绝 `--prune`；`make verify` 140/140。

## 十六、v10 完整度修复：H1 / H2 / H3 / R3′（2026-12-23）

- **H1（P2）迁移顺序**：§15 与 `task.md` 风险 7 原先把 `bind-skills --apply` 写在导入新记录之前，
  最高版本解析只能选中旧 id，随后的 prune 删除这些记录并让 agent 绑定指向 404。现统一为
  `sync --apply` → `bind-skills --apply` → `sync --apply --prune` → `pull --apply`。
- **H2（P3）悬空绑定**：`bind-skills` 现还会剔除目录中已不存在的绑定 id（列表查不到时用
  `GET /api/resources/{id}` 探测），打印 `removed dangling id <id>`；在 prune 后重跑即可自愈，
  不会在旧 id 旁继续追加新 id。
- **H3（P3）绑定感知的 prune 守卫**：`sync --prune` 在仍有 agent 绑定指向将被删除的旧记录时直接
  拒绝，使 H1 的不安全顺序无法再静默制造悬空绑定。
- **R3′（P3）M1 守卫 fail-closed**：非 owner 身份的 `GET /api/registry-sources` 查询被 403 拒绝时，
  `pull` 改为非零退出并提示改用 owner 会话，不再返回 0 且只打印一条告警。
