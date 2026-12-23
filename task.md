# task.md — agentskill（Aria AgentSkill 手册仓库）

> 实施与验证记录。当前状态：**SK-1 – SK-7 已交付并验收**（4 份手册 + 2 份注册载荷 + 1 个脚本 +
> 文档 + 自动化测试）。AC-10 – AC-17 已在真实 agenthub 控制面与契约替身上执行完毕。
> 评估基线为 **4 个提交**：`ab2dd08` → `8033567` → `e918a26` → `c155b78`，评估时工作树干净；
> 完整度评估发现 1 – 8 已由修复提交 `1748565` 落地（见 §5），残留发现 N1 – N6 已由 `8b4b973`
> 修复；v4 评估的 M1 – M7 与 §6 残留条目已在本轮修复（见 §5 末行）；v6 评估的内容层发现
> C1 – C5 已由本轮 1.1.1 修订修复（见 §5）；v8 评估的 F1 – F6 已由本轮 1.2.0 修订修复（见 §5）；
> v9 评估的 G1 – G3 与残留 D1 – D3、R1 – R3 已由本轮 1.3.0 修订修复（见 §5）。

## 1. 交付物

| 路径 | 内容 | 状态 |
| --- | --- | --- |
| `skills/fault-scoping/SKILL.md` | 故障定界（F4-02） | 完成 |
| `skills/joint-diagnosis/SKILL.md` | 联合诊断（F4-03） | 完成 |
| `skills/report-draft/SKILL.md` | 报告起草（F4-01） | 完成 |
| `skills/knowledge-qa/SKILL.md` | 知识问答（F4-04） | 完成 |
| `registry/skills.json` | 四条 skill 目录载荷 | 完成 |
| `registry/agenthub-source.json` | `kind=skill` 源（namespace/name = agentskill） | 完成 |
| `scripts/agenthub-skill-source.sh` | install / register / sync / pull / bind-skills | 完成 |
| `README.md` / `README_cn.md` | 中英双语入口（按 agenthub README 风格） | 完成 |
| `releasenotes.md` / `releasenotes_cn.md` | 中英发布说明 | 完成 |
| `AGENTS.md` | 工程上下文与硬约束 | 完成 |
| `requirements.md` | SK-1 – SK-7 规范与验收 | 完成 |
| `tests/acceptance.sh` | 离线 + 本地替身验收矩阵 | 完成 |
| `Makefile` / `.github/workflows/ci.yml` | `make verify` 与 CI 入口 | 完成 |

手册基线（v1.3.0 修订后实测，含 front matter 全文字节）：

| 技能 | 字节 | 步骤 | 最长步 | sha256 |
| --- | --- | --- | --- | --- |
| fault-scoping | 6561 | 10 | 49 | `bada3bd538a638d1c20485ea81fbcd2fd354abc71a14ac53f5a2ab130ed1e1e6` |
| joint-diagnosis | 6342 | 9 | 43 | `852daa2c1f47801d7431ccdfb25113bd8e33d9d4a3c2346041c32af4629b60c8` |
| report-draft | 6531 | 9 | 41 | `c47540bd03856d7bf1d2ce92ac7196278d8d3f57b11caca5555354db2fbf66ea` |
| knowledge-qa | 5764 | 9 | 52 | `b7af535a28d43862f5d4b5ad6ef169e02145555531171420362af9acc6ee9b91` |

## 2. 任务清单

| ID | 任务 | 状态 | 证据 |
| --- | --- | --- | --- |
| T1 | 写四份技能手册，覆盖 F4-01 – F4-04 | 完成 | 四份 `SKILL.md`，格式校验全过 |
| T2 | 写上游载荷与源配置 | 完成 | `registry/skills.json` 4 条；`agenthub-source.json` namespace/name=agentskill |
| T3 | 写同步脚本五个子命令 | 完成 | `bash -n` 通过；`--help` / 无参 / 未知参数行为符合 SK-7 |
| T4 | 写使用说明（`README_cn.md`） | 完成 | 端到端命令、pull 落盘规则、权限表 |
| T5 | 补工程上下文、规范与实施记录（本文件、`AGENTS.md`、`requirements.md`） | 完成 | 三份文档已落盘并与脚本行为对齐 |
| T6 | 离线静态验收（AC-1 – AC-5） | 完成 | 见 §3 |
| T7 | dry-run 验收（AC-6 – AC-9） | 完成 | 五个子命令 dry-run 实测，均不写盘 |
| T8 | live apply 验收（AC-10 – AC-17） | 完成 | 真实 agenthub 控制面 + 契约替身双跑，AC-10 – AC-17 全过 |
| T9 | 英文 `README.md` 与发布说明 | 完成 | `README.md` / `README_cn.md` 与两份 releasenotes 已补齐 |
| T10 | 对齐只读工具白名单（发现 1 / 2） | 完成 | 四份载荷 `tools` 与手册逐项一致；`requirements.md` SK-1.6 及文档同步 |
| T11 | 环境变量弃用与 URL 守卫（发现 3 / 4） | 完成 | 识别并告警旧变量；`install` 校验载荷 `url` 前缀 |
| T12 | `skip-unrecorded` 可达性（发现 5） | 完成 | 按 manifest 判定归属；AC-19 纳入验收矩阵 |
| T13 | 状态文档与格式契约（发现 6 / 8） | 完成 | 本文件状态更新；SK-1.5 显式允许输出示例代码块 |
| T14 | 自动化测试与 CI（发现 7） | 完成 | `tests/acceptance.sh` + `make verify` + GitHub Actions |
| T15 | 修复残留发现 N1 – N6 | 完成 | `make verify` 46/46：三处 URL 守卫、`--help` 无告警、工具顺序相等、替身过滤与标题解析、README 排障说明 |
| T16 | 修复 v4 发现 M1 – M7 与 v3 残留 | 完成 | `make verify` 66/66：空列表守卫、Breaking changes 节、登录失败回落、身份可见性替身与断言、`make verify-docker` 12/12、全子命令 URL 守卫、尾斜杠规范化、守卫文案去 install 主语 |
| T17 | 修复 v6 发现 C1 – C5 | 完成 | 手册升至 1.1.1：去掉无工具支撑的链路追踪、改用 AgentMem `verdict` 词汇、步骤改能力名并加映射表、预算注明不含步骤数；`requirements.md` SK-1.8 / `AGENTS.md` 回写行为约束；静态守卫补断言，`make verify` 66/66 |
| T18 | 修复 v8 发现 F1 – F6 | 完成 | 载荷与手册升至 1.2.0；两份发布说明改写并新增迁移说明；`task.md` 刷新基线与 §3 过期数字；`pull` 严格校验 front matter 并区分诊断、全部失败时非零退出；验收补 `description` 相等与畸形 front matter 矩阵，`make verify` 88/88 |
| T19 | 修复 v9 发现 G1 – G3 与残留 D1 – D3、R1 – R3 | 完成 | 手册与载荷升至 1.3.0；`pull`/`bind-skills` 按最高语义化版本解析同名记录并替换旧绑定、按技能计数；运行时 front matter 恰好两键；`pull`/`bind` 守卫去 `AGENTHUB_FILES_DIR` 依赖；空列表守卫区分策展/删除/非 owner 且不需 `sources:manage`；验收补 D1 映射表集合、D2 示例与载荷一致、D3 措辞守卫及重复版本/策展/403 矩阵，`make verify` 112/112 |
| T20 | `sync --prune` 对接 agenthub 源清理接口 | 完成 | agenthub 新增 `POST /api/registry-sources/{id}/prune`（`sources:manage`，按 `(namespace, name, version)` 仅删源有且上游已无的记录，fail-closed 不改 `last_sync_count`）；`sync --prune` 在成功 sync 后调用 prune 并打印 `pruned N record(s)` 与删除 id，仅 `sync`/`pull` 允许 `--prune`；验收替身/测试覆盖 dry-run、成功、幂等、502 失败与安全迁移顺序，`make verify` 126/126 |
| T21 | 修复 v10 发现 H1 / H2 / H3 / R3′ | 完成 | 两份发布说明与 `task.md` 风险 7 的迁移顺序改为 `sync --apply` → `bind-skills --apply` → `sync --apply --prune` → `pull --apply`（H1）；`sync --prune` 调用前检查 agent 绑定，拒绝删除仍被绑定的旧记录（H3）；`bind-skills` 剔除并打印已不存在的悬空 id（H2）；非 owner 身份源查询 403 时 `pull` 非零退出（R3′）；验收替身补资源存在性探测与 14 项新断言，`make verify` 140/140 |

## 3. 验证记录（2026-12-14）

```bash
$ bash -n scripts/agenthub-skill-source.sh
# exit 0

$ ./scripts/agenthub-skill-source.sh --help
# exit 0，打印五个子命令、选项与凭据来源

$ ./scripts/agenthub-skill-source.sh
# exit 2（无子命令时打印 usage）

$ ./scripts/agenthub-skill-source.sh --bogus
# exit 1：error: unknown argument: --bogus (try --help)

$ ./scripts/agenthub-skill-source.sh install
[dry-run] docker exec agenticops-agenthub-1 mkdir -p /var/lib/agenthub/files/agentskill/skills
[dry-run] docker cp <repo>/skills/. agenticops-agenthub-1:/var/lib/agenthub/files/agentskill/skills/
installs 4 manuals into agenticops-agenthub-1:/var/lib/agenthub/files/agentskill/skills
```

JSON 与格式守卫（脚本见 `AGENTS.md` §验证，输出 `ok`）覆盖：

- `skills` 恰好 4 条；`name` 唯一；`url` 均以 `/skills/<name>` 结尾；`package` / `docs` 存在。
- 四份手册以 YAML front matter 起始，`name` 与 slug 一致，`description` 与 `registry/skills.json` 逐字一致；正文首行均为 `# 中文标题（slug）`。
- 步骤数 10 / 9 / 9 / 9，均在 8–10；最长一步 52 字（< 200）；最大正文 6419 字节（< 256 KiB），逐项明细见 §1 表。

补充取证（完整度评估 v1，2026-12-14）：

- AC-10 – AC-17 在真实 agenthub 控制面（内存 registry + 真实 handler / SourceService）与契约替身
  上双跑通过；真实 `sync` 日志为 `imported=4 updated=0 skipped=0`，落盘正文与
  `skills/*/SKILL.md` 逐字节一致。
- 新增回归矩阵 `tests/acceptance.sh`，`make verify` 一键跑离线门禁与本地替身分支（创建 / 幂等 /
  摘要篡改 / 漂移 / `--force` / `--prune` / 未记录 / 404 / URL 守卫 / 变量弃用）。
- 残留发现 N1 – N6 复测：`make verify` 46/46（原 40 项 + 6 项新断言），新增三处 URL 守卫、
  弃用告警时序、工具数组顺序相等、替身 namespace/status 过滤与标题解析。`knowledge-qa` 正文
  仅调换“允许工具”表顺序，字节数仍为 4457，sha256 更新见 §1 表格。

仍未覆盖：

- `shellcheck`：本机未安装，仅 `bash -n`。

v4 修复验证（2026-12-15）：

- `make verify`：66/66 通过（原 46 项 + 20 项新增断言：五个子命令 URL 守卫、尾斜杠规范化、
  守卫文案、restricted 可见性、空列表守卫、登录失败回落、半套凭据）。
- `make verify-docker`：12/12 通过。用一次性非 root（uid 10001）容器与 Docker volume 实测
  `install --apply` 的 `docker exec` / `docker cp` 与容器侧 `pull --apply` 的 `docker cp` +
  `docker exec -u root chmod`；容器用户可读、权限 0755/0644，二次 pull 读取 manifest 幂等。
  同时确认 `docker cp` 保留宿主 uid（1000），非 root 用户的 `chmod` 会在旧实现上 EACCES，
  因此保留 `-u root` 变体并已实测。

v8 修复验证（2026-12-22）：

- `make verify`：88/88 通过（原 66 项 + 22 项新增断言）：严格 front matter 解析与
  `description == 载荷 description`；`pull` 对 `name` 不符、缺 `description`、标量含未加引号
  YAML 分隔符、未闭合 front matter、首行 `---` 横线的 fail-closed 诊断与不写盘；记录版本
  < 1.2.0 的旧手册告警并接受、≥ 1.2.0 强制要求 front matter；全部已批准手册失败时 `pull`
  非零退出并提示升级脚本。
- `AGENTS.md` §验证 离线格式守卫与 PyYAML 解析结果一致，输出 `ok`；`make verify-docker`
  本机实测 12/12 通过（一次性非 root 容器，`install --apply` 与容器侧 `pull --apply` 的
  docker 命令本体均覆盖）。

v9 修复验证（2026-12-23）：

- `make verify`：112/112 通过（原 88 项 + 24 项新增断言）：D1 精确 7 行能力→工具映射表与载荷
  `tools` 顺序、D2 README 示例与载荷一致并去掉测试夹具中的描述副本、D3 映射表措辞；G1 重复版本
  记录（含 ID 排在旧/新两侧）按最高版本解析、manifest 与 agent 绑定指向最高版本、G3 按技能计数；
  G2 额外 front matter 键 fail-closed；R1 `pull`/`bind` 不再受 `AGENTHUB_FILES_DIR` 误拦但保留
  namespace 守卫；R2 策展删除/未批准不再因陈旧 `last_sync_count` 误报；R3 owner 会话不调用
  `sources:manage`，403 时打印可操作告警。
- `AGENTS.md` §验证 离线格式守卫同步补 D1/D2/D3 断言，输出 `ok`。

源清理对接验证（2026-12-23）：

- `make verify`：126/126 通过（原 112 项 + 14 项新增断言）：`sync --prune` dry-run 打印
  `[dry-run] POST …/prune` 且不调用接口；`sync --apply` 导入新记录后 `bind-skills --apply`
  替换旧版本绑定；`sync --apply --prune` 打印 `pruned 2 record(s)` 与删除 id、不改
  `last_sync_count` 与 agent 绑定，重复执行 `pruned 0 record(s)`；prune 返回 502 时非零退出并报
  `prune registry source: HTTP 502`，不再删除；`register --prune` 被拒绝。

v10 修复复测（2026-12-23）：

- `make verify`：140/140 通过（原 126 项 + 14 项新增断言）：H3 绑定守卫在 dry-run 与 `--apply`
  两侧均拒绝删除仍被 agent 绑定的旧记录且不调用 prune；H1 顺序 `sync --apply` →
  `bind-skills --apply` → `sync --apply --prune` 后绑定不悬空；H2 删记录后重跑
  `bind-skills --apply` 打印 `removed dangling id …` 并把绑定收敛回 4 个新 id；R3′ 非 owner 身份
  源查询 403 时非零退出并提示改用 owner 会话，不落盘任何目录。

## 4. 未完成与风险

1. **`install --apply` 的 docker 命令本体**：`make verify-docker`（12/12）已在一次性非 root
   容器中实测；真实 agenthub 镜像上的 `file://` 端点语义仍需按目标镜像复核（评估发现 9）。
2. **旧镜像无 `/manual`**：`pull` 会全部 404 并跳过；README 已提示，但验收时需先确认镜像版本。
3. **`host.docker.internal:8099` 解析**：Linux 上的 agenthub 容器需要 `--add-host` 或等效配置，
   否则 `register/sync` 拉不到 `registry/skills.json`。
4. **覆盖 namespace / 文件根目录须同步改载荷**：`install` / `register` / `sync` 都会校验 `url`
   前缀并报错，但运维仍需同步修改 `registry/skills.json` 的 `url`，不能只改环境变量。
5. **旧变量 `AGENT_SKILLS_DIR`**：脚本已兼容读取并告警（解析参数后打印，`--help` 干净）；新部署
   应统一使用 `AGENT_RSI_SKILLS_DIR`。
6. **manifest 丢失不是无害恢复动作**：归属只认 `.agenthub-skills.json`，丢失或由旧版本写入时同名
   目录会判为 `skip-unrecorded`，需从备份恢复或 `pull --apply --force` 收编（README 已提示）。
7. **agenthub 侧旧版本记录残留（已提供清理路径）**：版本递增在 agenthub 目录留下
   `(namespace, name, version)` 不同的多条记录；`pull`/`bind-skills` 按最高版本解析并忽略旧记录，
   新版 agenthub 提供 `POST /api/registry-sources/{id}/prune`。升级必须按
   `sync --apply`（导入新记录）→ `bind-skills --apply`（重绑到新 id，必须在导入之后、清理之前）→
   `sync --apply --prune` → `pull --apply` 执行；`sync --prune` 会拒绝删除仍被 agent 绑定的
   旧记录，`bind-skills` 会剔除已不存在的悬空 id，且空载荷/截断/上游故障 fail-closed；旧版
   agenthub 无该端点时仍需策展人手工下线（发布说明 §14 / §15 / §16 已写明）。

## 5. 变更记录

| 日期 | 变更 |
| --- | --- |
| 2026-12-14 | 初始交付：4 份技能手册、两份 registry 载荷、同步脚本、`README_cn.md` |
| 2026-12-14 | 补齐 `AGENTS.md`、`requirements.md`、`task.md`（本文件），记录 SK-1 – SK-7 与实测基线 |
| 2026-12-14 | 参照 agenthub README 布局重写 `README.md` / `README_cn.md`，并补齐两份发布说明 |
| 2026-12-14 | 补记历史改动：`c155b78` 的提交说明只写了限制条目顺序，其实际 diff 还把脚本变量 `AGENT_SKILLS_DIR` 更名为 `AGENT_RSI_SKILLS_DIR` 并同步四份文档；本轮补弃用说明与兼容告警，不改写既有提交 |
| 2026-12-14 | 修复完整度评估发现 1 – 8：工具白名单三方对齐、旧变量告警、`install` URL 前缀守卫、`skip-unrecorded` 可达、状态文档更新、`tests/acceptance.sh` + `make verify` + CI、SK-1.5 代码块豁免 |
| 2026-12-14 | 修复残留发现 N1 – N6：URL 守卫覆盖 `register`/`sync`、基线措辞、`tools` 规范顺序、替身契约收紧、manifest 排障说明、弃用告警后移；`make verify` 46/46 |
| 2026-12-15 | 修复 v4 发现 M1 – M7：`pull` 空列表查 `last_sync_count` 显式报错；两份发布说明新增 `Breaking changes`；`register`/`sync` 登录失败回落 API key；替身与断言补 restricted 身份可见性；新增可选 `tests/docker-smoke.sh` / `make verify-docker` 实测 docker 本体；守卫文案去 install 主语；全部子命令跑 URL 守卫；`AGENTHUB_FILES_DIR` 尾斜杠规范化；`make verify` 66/66 |
| 2026-12-21 | v1.1.0 内容增强：四份手册在既有单元格与步骤内吸收 ongrid RCA 方法论（指标/日志/链路追踪关联、拓扑爆炸半径、相关≠根因、查询预算与错误处理、工具发现约定），结构契约不变；版本与 registry、README 示例、基线表同步 |
| 2026-12-21 | v1.1.1 修复 v6 发现 C1 – C5：手册删除链路追踪关联（无输入契约与取数工具）、`completeness=unknown` 改为 AgentMem `check_answerable` 的 `verdict` 词汇（`partial`/`insufficient`）、步骤工具名改能力名并补「能力与工具映射」表、查询预算注明「工具调用次数，不含步骤数」；`requirements.md` 新增 SK-1.8 并将行为约束回写 `AGENTS.md`；静态守卫补断言，版本与基线同步 |
| 2026-12-22 | v1.2.0 修复 v8 发现 F1 – F6：载荷与四份手册版本升至 1.2.0；两份发布说明修订「无 front matter」描述并新增格式变更节、Breaking changes 与迁移步骤（手册与脚本必须同时升级）；`AGENTS.md` 变更检查清单与离线守卫、`requirements.md` SK-1.5/SK-2.2/SK-4.3/AC-3/AC-24 同步；`pull` 严格解析 front matter，校验 `name`/`description` 与记录版本，给出可区分诊断并在全部失败时非零退出；验收补 `description == 载荷`、严格 YAML 标量校验与畸形 front matter 对抗矩阵，`make verify` 88/88；`task.md` §1 基线表与 §3 过期数字刷新 |
| 2026-12-23 | v1.3.0 修复 v9 发现 G1 – G3 与残留 D1 – D3、R1 – R3：手册与载荷升至 1.3.0、映射表措辞改为允许工具全集按需选用（D3）；`pull`/`bind-skills` 按最高语义化版本解析同名记录、点名忽略旧记录并替换旧绑定，汇总按技能计数（G1/G3）；运行时 front matter 恰好两键（G2）；`pull`/`bind` 守卫去 `AGENTHUB_FILES_DIR` 依赖（R1）；空列表守卫区分策展/删除/非 owner 且不需 `sources:manage`（R2/R3）；验收与 `AGENTS.md` 离线守卫补 D1 映射表集合、D2 README 示例与载荷一致断言，`make verify` 112/112；两份发布说明与 `task.md` 基线同步 |
| 2026-12-23 | `sync --prune` 对接 agenthub `POST /api/registry-sources/{id}/prune`；验收替身与测试覆盖 dry-run/成功/幂等/502/安全迁移顺序，`make verify` 126/126；两份 README、两份发布说明、`AGENTS.md`、`requirements.md`、`task.md` 同步删除「无清理接口」表述并写明升级顺序 |
| 2026-12-23 | 修复 v10 评估 H1 / H2 / H3 / R3′：修正发布说明与风险 7 的迁移顺序（`sync --apply` → `bind-skills --apply` → `sync --apply --prune` → `pull --apply`）；`sync --prune` 调用前校验 agent 绑定并拒绝删除仍被绑定的旧记录；`bind-skills` 剔除悬空 id；非 owner 源查询 403 时 `pull` 非零退出；验收替身补 `GET /api/resources/{id}` 探测与 14 项断言，`make verify` 140/140 |
