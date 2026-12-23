<div align="center">
<a name="readme-top"></a>

# agentskill

**四份面向生产运维的只读技能手册**

证据进、判断出：故障定界、联合诊断、报告起草与知识问答，<br/>
打包为 agenthub 注册源，按需拉取到 agent 的技能目录。

[English](./README.md) · **简体中文** · [技能](./skills) · [脚本](./scripts/agenthub-skill-source.sh) · [AGENTS.md](./AGENTS.md)

[![][badge-skills]][skills-dir] [![][badge-manual]][skill-format] [![][badge-license]][license]
</div>

<details>
<summary><kbd>Table of contents</kbd></summary>

#### TOC

**上手**

- [🧭 定位](#-定位)
- [🧩 技能](#-技能)
- [🚀 快速开始](#-快速开始)
- [📄 手册格式](#-手册格式)

**契约**

- [📦 注册载荷](#-注册载荷)
- [🛡 拉取规则](#-拉取规则)
- [🔒 安全与权限](#-安全与权限)

**运维**

- [🧱 前置与兼容](#-前置与兼容)
- [🧪 验证](#-验证)
- [📝 许可证](#-许可证)
- [🤝 工程约定](#-工程约定)

</details>

## 🧭 定位

本仓库是 Aria 技能面的**内容半边**：四份 `SKILL.md` 手册、两份发布它们的注册载荷，以及一条
把它们送进 agenthub、再拉到 agent 的脚本。仓库不含服务端、agent 运行时、模型调用与数据库。

```
install → register → sync → pull → bind-skills
```

- **install**：把手册复制进 agenthub 容器，使手册的 `file://` 端点可读。
- **register**：创建或更新 `kind=skill` 注册源。
- **sync**：把这四条记录导入 agenthub 资源目录。
- **pull**：逐条经 `GET /api/resources/{id}/manual` 取回正文，写入 agent 技能目录。
- **bind-skills**：打印（`--apply` 时保存）把四个技能绑到某个 agent 的记录。

## 🧩 技能

| 技能 | 需求编号 | 回答什么 |
| --- | --- | --- |
| [`fault-scoping`](./skills/fault-scoping/SKILL.md) | F4-02 | 基于已入库告警、资产档案、指标与日志，结合 AgentMem 只读图谱做故障定界，输出四要素结论 |
| [`joint-diagnosis`](./skills/joint-diagnosis/SKILL.md) | F4-03 | 本体定位、下游校验、历史比对三步联合诊断，判断升级还是转人工 |
| [`report-draft`](./skills/report-draft/SKILL.md) | F4-01 | 按故障报告与巡检报告两类章节，基于已入库时间线与证据起草报告，每个待复核字段显式标注 |
| [`knowledge-qa`](./skills/knowledge-qa/SKILL.md) | F4-04 | 先判可答性，可答时给出带 `concept_id@version#content_hash` 引用的答案 |

四份手册都是**只读**的：允许调用的工具固定为 `search_terms`、`graph_retrieve`、
`read_knowledge`、`query`、`neighbors`、`path`、`check_answerable` 七项。这七项对四份手册共同
适用，与各手册的“允许工具”表、「能力与工具映射（允许工具全集）」表（按需选用，不代表每份手册
都会调用全部能力）以及 `registry/skills.json` 的 `tools` 数组逐项对齐。
`check_answerable` 是通用图工具，并非知识问答专用。它们不派单、不改配置、不重启或扩缩容、不写
知识或图谱、不跑计算、不重建索引。

## 🚀 快速开始

前置：可达的 agenthub（默认 3500 端口），具备注册源管理与
`GET /api/resources/{id}/manual`；本机有 `bash`、`curl`、`python3`；`install` 与默认的
容器侧 `pull` 需要 `docker` 权限。

```bash
# 两个入口指向同一后端；公网地址经 tunnel 转发。
export AGENTHUB_URL=http://localhost:3500  # 或 https://agenthubtest.ariacompute.com
# 优先用 owner 登录：新同步的记录是 restricted，只有 owner 会话能为 pull/bind-skills 看见它们
# （API key 不行）。
export AGENTHUB_EMAIL=<bootstrap-admin-email>
export AGENTHUB_PASSWORD=<bootstrap-admin-password>
# 只用 register/sync 时 AGENTHUB_API_KEY=ahk_... 也够。

# 在**本仓库根目录**启动，好让 registry/skills.json 可被访问；agenthub 容器会回访
# http://host.docker.internal:8099/registry/skills.json。
python3 -m http.server 8099 --bind 0.0.0.0  # 仅限内网
./scripts/agenthub-skill-source.sh install --apply
./scripts/agenthub-skill-source.sh register --apply
./scripts/agenthub-skill-source.sh sync --apply
./scripts/agenthub-skill-source.sh pull --apply
./scripts/agenthub-skill-source.sh bind-skills --apply --agent agenttest
# 升级时：导入新记录 → 重绑 → 清理（sync --apply -> bind-skills --apply -> sync --apply --prune -> pull --apply）
./scripts/agenthub-skill-source.sh sync --apply --prune
```

`--agent` 匹配的是 `kind=agent` 资源的 **name**（不是 id，也不是容器名）。用真实名字，比如
`agenttest`；种子 agent 的 name 是 `aria-agent-cloud`（`demo-agent` 只是它的 id）。找不到时脚本会列出可用名字。

| 命令 | 含义 |
| --- | --- |
| `install` | 把手册复制进 agenthub 容器，使手册的 `file://` 端点可读。 |
| `register` | 创建或更新 `kind=skill` 注册源（依据 `registry/agenthub-source.json`）。 |
| `sync` | 把这四条技能记录导入 agenthub 资源目录（依据 `registry/skills.json`）；带 `--prune` 时再调用 `POST /api/registry-sources/{id}/prune` 清理该源已失效的记录。 |
| `pull` | 逐条经 `GET /api/resources/{id}/manual` 取回正文，写入 agent 的技能目录。 |
| `bind-skills` | 打印（`--apply` 时保存）把四个技能绑到某个 agent 的记录。 |

所有子命令默认 **dry-run**，只有 `--apply` 才写。dry-run 仍可能发只读 GET（`register` 与
`sync` 查源，`bind-skills` 读资源）；`pull` 还会下载并校验正文。没有 `--apply` 时，不会向磁盘
或 agenthub 写入任何东西。

| 设置 | 默认值 | 作用 |
| --- | --- | --- |
| `AGENTHUB_URL` / `--hub-url` | `http://localhost:3500` | agenthub 地址 |
| `AGENTHUB_SKILL_NAMESPACE` / `--namespace` | `agentskill` | 注册源与记录的命名空间 |
| `AGENTHUB_SKILL_AGENT` / `--agent` | `demo-agent` | `bind-skills` 的目标 agent 资源 **name**（请传真实名字） |
| `AGENTHUB_CONTAINER` / `AGENT_CONTAINER` | `agenticops-agenthub-1` / `agenticops-agent-cloud-1` | install 与 pull 使用的容器 |
| `AGENTHUB_FILES_DIR` | `/var/lib/agenthub/files` | 容器内 agenthub 文件根目录 |
| `AGENT_RSI_SKILLS_DIR` / `AGENTSKILL_SKILLS_DIR` | `/app/.aria/skills` / `~/.ariacompute/skills` | 容器侧与主机侧拉取目录；前者即 agent 自身的目录变量 |

`pull` 默认写入 agent 容器的 `$AGENT_RSI_SKILLS_DIR`（默认 `/app/.aria/skills`）；`--via host`
改为写 `$AGENTSKILL_SKILLS_DIR`。只有 `install` 与默认 `pull` 需要 docker 权限。旧名
`AGENT_SKILLS_DIR` 已弃用：`AGENT_RSI_SKILLS_DIR` 未设置时脚本会兼容读取并告警，两者都设置时告警并忽略旧名，
不会静默回落到默认目录。告警在参数解析之后才打印，`--help` 不受影响。

`install` / `register` / `sync` 会在执行前校验 `registry/skills.json` 每条 `url` 均以
`file://$AGENTHUB_FILES_DIR/$NAMESPACE/skills/` 开头（dry-run 同样拦截）；`AGENTHUB_FILES_DIR`
末尾多余的斜杠会先被规范化。`pull` / `bind-skills` 不依赖这个仅 install 使用的目录，只校验载荷
URL 的 namespace 段与当前 `$NAMESPACE` 一致。覆盖文件根目录或命名空间而未同步改载荷时会立即
报错，而不是留下 pull 阶段返回 404 的手册，或查询到命名空间脱节的源。

## 📄 手册格式

每份技能都是一个 `SKILL.md`，其中三处形状被不同消费方依赖：

```markdown
---
name: <slug>
description: <中文摘要，与 registry/skills.json 的 description 逐字一致>
---

# 中文标题（slug）

| 项 | 内容 |
| --- | --- |
| 技能名 | <slug> |
| 版本 | 1.3.0 |
| 需求编号 | F4-0x |

1. …
8. …
```

1. 文件以 YAML front matter 起始，必须含 `name: <slug>` 与 `description: ...`；正文首行是
   `# 中文标题（slug）`。agenthub 取 front matter 后的首个 `# ` 行当标题；dsh 用 front matter 发现技能；
   agent 取目录名当技能名。
2. 正文只有一个**编号步骤列表**，8–10 步，每步不足 200 字；不混入无序 `-` 步骤，agenthub 按
   编号行解析步骤序列。
3. 其余信息都写成表格——元信息、置信度与降级、安全红线；不写长段散文。唯一例外是输出契约的
   一个 fenced `json` 示例块：它不算步骤，agenthub 的步骤解析会整段忽略代码块。

目录名就是技能名。改 slug 必须在同一次改动里同步更新 `registry/skills.json` 的 `name`、`url`、
`package` 与 `docs`，否则 `pull` 写入的目录没有记录指向。

<div align="right">

[![][back-to-top]](#readme-top)

</div>

## 📦 注册载荷

`registry/skills.json` 是上游目录载荷。每条指向 agenthub 容器内的一个**目录**，不是文件：

```json
{
  "name": "fault-scoping",
  "description": "运维故障定界：基于已入库告警、资产档案、指标与日志，结合 AgentMem 只读图谱与知识，输出四要素结论。",
  "version": "1.3.0",
  "repository": "https://github.com/ariacompute/agentskill",
  "url": "file:///var/lib/agenthub/files/agentskill/skills/fault-scoping",
  "tags": ["skill", "research", "fault-scoping", "F4-02"],
  "tools": ["search_terms", "graph_retrieve", "read_knowledge", "query", "neighbors", "path", "check_answerable"],
  "package": "skills/fault-scoping",
  "docs": "skills/fault-scoping/SKILL.md"
}
```

`registry/agenthub-source.json` 声明源本身：

```json
{
  "namespace": "agentskill",
  "kind": "skill",
  "name": "agentskill",
  "url": "http://host.docker.internal:8099/registry/skills.json",
  "auth_scheme": "none",
  "enabled": true,
  "fixture": false
}
```

8099 上的静态目录只用于内网同步，不得暴露到公网。agenthub 容器必须能解析
`host.docker.internal`，否则需要把源 URL 改成它可达的地址。

## 🛡 拉取规则

`pull` 读取命名空间内已批准的 `kind=skill` 记录（每页 100 条），对同名技能只保留**语义化版本
最高**的一条（agenthub 去重键是 `(namespace, name, version)`，版本递增会留下旧记录），点名日志
记录被忽略的旧版本，再逐条取回手册并决定本地副本怎么处理。若要在升级时从 agenthub 侧一并下线
旧记录，必须依次执行 `sync --apply`（导入新记录）→ `bind-skills --apply`（**导入之后、清理之前**
重绑到最高版本 id）→ `sync --apply --prune`：agenthub 的
`POST /api/registry-sources/{id}/prune` 只删除该源导入、且当前上游载荷中已不存在的记录，空载荷/
截断/上游故障一律拒绝，`last_sync_count` 与 agent 绑定均不变；`sync --prune` 在仍有 agent 绑定
指向将被删除的旧记录时会拒绝清理，`bind-skills` 还会剔除已不存在的悬空 id（使重跑可自愈而非
累积）；`pull` 侧的最高版本解析仍作为纵深防御保留。

| 本地状态 | 动作 |
| --- | --- |
| 目录或 `SKILL.md` 不存在 | `create` |
| 目录存在但 manifest 无记录（即使字节与上游一致） | `skip-unrecorded`，不写入 manifest；`--force` 才纳入 |
| manifest 记录 == 本地 sha256 == 上游 sha256 | `skip-unchanged` |
| 本地 sha256 等于 manifest 记录、上游已变 | `update` |
| 本地 sha256 与 manifest 不一致 | `skip-drift`；`--force` 才覆盖 |

若已批准列表为空，`pull` 先复查不带 status 的可见记录：有可见但未批准的记录（策展状态）时告警
并正常返回；owner 会话可见全部记录，因此仍为空说明记录已被策展删除/下线、`last_sync_count`
已陈旧，同样告警而不报错。仅非 owner 身份（`IsOwner=false` 的 API key）才检查注册源的
`last_sync_count`：大于 0 时非零退出，而不是打印“nothing to pull”后返回 0；源查询被 403 拒绝时
同样非零退出并提示改用 owner 会话，不再额外要求超出 `resources:read` 的 `sources:manage`，也绝不
把空列表当作成功。

写盘前，`pull` 会校验：安全 slug、front matter 存在时严格解析且**恰好**含 `name` 与
`description` 两个键（`name` 等于技能名、`description` 非空；记录版本 ≥ 1.2.0 强制要求 front
matter，旧版本仅告警并接受）、正文首行以 `# ` 开头、UTF-8 正文不超过 256 KiB、响应 `sha256`
一致、`bytes` 给出时也一致；全部已批准手册都校验失败时以非零退出。`pulled N skill(s)` 的 N 是
按技能目录去重后的技能数，不是目录里的记录数。目标目录的 `.agenthub-skills.json` 记录
`{name: {resource_id, sha256}}`，只有 `create` 与 `update` 会改动它。`--prune` 只删除 manifest
里记录、且源已不再列出的目录——未记录的目录永不自动删除。目录权限 `0755`，文件 `0644`。

拉取落点归 `pull` 独占管理，对 agent 只读：手改会改变字节，下一次运行的 sha256 漂移检测会跳过该
目录，`--force` 只用于按上游恢复，不是编辑通道。要改手册请改 `skills/` 后重新 `pull`；新增技能
另建并列目录，不覆盖已下发的目录。

**排障——manifest 丢失。** 归属权只认 `.agenthub-skills.json`：若该文件被删除，或由旧版本写入，
所有已存在目录即使字节与上游完全一致，也会判为 `skip-unrecorded`。请从备份恢复 manifest，或执行
`pull --apply --force` 重新收编目录。

## 🔒 安全与权限

- **没有写面**：技能只读已入库证据，不派单、不改配置、不重启或扩缩容、不写知识或图谱、不跑
  计算、不重建索引。
- **人工在环**：`ai_generated` 与 `requires_human_confirm` 恒为 true；低置信度结论交给人工，
  不当作既定事实。
- **输出不带密**：不含凭据、令牌、内网地址与个人隐私。
- **凭据只从环境读**：用 `AGENTHUB_EMAIL` 与 `AGENTHUB_PASSWORD` 登录，会话 cookie 写在临时文件里，
  退出（含失败）即删除。两种凭据都存在时优先用邮箱/密码；`AGENTHUB_API_KEY` 仅作为回退方案
  用于 bearer token。这样安排是因为 agenthub 解析 API key 时 `IsOwner=false`，
  key 看不到新同步的（restricted）记录，无法用于 `pull`/`bind-skills`。若同时设置了 API key 且登录
  失败，`register`/`sync` 会告警并回落到 key；`pull`/`bind-skills` 仍直接失败，不掩盖可见性问题。

| 子命令 | 需要的权限 |
| --- | --- |
| `register` / `sync` | `sources:manage` |
| `pull` | `resources:read` |
| `bind-skills --apply` | `resources:write` |

<div align="right">

[![][back-to-top]](#readme-top)

</div>

## 🧱 前置与兼容

- agenthub 具备注册源管理与 `GET /api/resources/{id}/manual`。
- 运行脚本的机器有 `bash`、`curl` 与 `python3`。
- `install` 与默认的容器侧 `pull` 需要 `docker`。
- 旧版 agenthub 镜像没有 `/manual`，逐条都返回 404，`pull` 会跳过全部四个技能；首次运行前先
  升级镜像。

源配置期望指向 `http://host.docker.internal:8099/registry/skills.json`；要么给 agenthub 容器
加主机映射，要么把文件放到它可达的地址。

## 🧪 验证

`make verify` 运行 `bash -n` 与 `tests/acceptance.sh`（140 项，内置本地 agenthub 替身的自包含
验收套件），覆盖脚本语法、两份注册载荷、手册格式契约（四条记录、名称唯一、8–10 个编号步骤、
单步不足 200 字、正文不超过 256 KiB、front matter 严格解析且 `name` 等于 slug、`description` 与
载荷一致、7 行能力→工具映射表与 README 示例对齐）、pull 的 front matter 校验矩阵、URL/namespace
守卫、尾斜杠规范化、restricted 可见性（API key 看不到 restricted 记录，owner 会话可拉取/绑定）、
空列表守卫（策展删除/未批准/403 无 `sources:manage` 时非零退出）、重复版本记录按最高版本解析与
按技能计数、`register`/`sync` 登录失败回落、`sync --prune` 的 dry-run/成功/幂等/502 失败/绑定守卫/
安全迁移顺序，以及悬空绑定自愈与 pull 的创建、幂等、摘要篡改、漂移、`--force`、`--prune`、
未记录目录与 404 分支；
CI 跑同一条命令：

```bash
make verify
```

有 Docker 时可跑 `make verify-docker`（`tests/docker-smoke.sh`，12 项）：用两个一次性非 root
容器实测 `install --apply`（`docker exec` / `docker cp`）与容器侧 `pull --apply`
（`docker cp` 加 `docker exec -u root chmod`）的命令本体。

单独的离线检查（下方格式守卫输出 `ok`）：

```bash
bash -n scripts/agenthub-skill-source.sh
python3 -m json.tool registry/skills.json >/dev/null
python3 -m json.tool registry/agenthub-source.json >/dev/null
# 以及 AGENTS.md §验证 里的格式守卫，输出 ok
```

脚本行为由 `--help`（退出 0）、无子命令（退出 2）、未知参数（退出 1）固定；`install` 的
dry-run 会打印两条 docker 命令并报告四份手册。

首次部署仍需对真实实例依次执行五个核心 `--apply` 步骤（升级时可选再执行
`sync --apply --prune`）；这条链的验收项（AC-10 – AC-17）在
[`requirements.md`](./requirements.md)。

<div align="right">

[![][back-to-top]](#readme-top)

</div>

## 📝 许可证

MIT。

## 🤝 工程约定

本仓库遵循 Harness Engineering：

- [`AGENTS.md`](AGENTS.md)：agent 工程上下文的入口与目录索引
- [`requirements.md`](requirements.md)：需求规格（范围 / 契约 / 验收，编码前经人工审核）
- [`task.md`](task.md)：实施与验证记录
- [`releasenotes.md`](releasenotes.md) / [`releasenotes_cn.md`](releasenotes_cn.md)：本版本交付
  什么、跑过哪些检查

<div align="right">

[![][back-to-top]](#readme-top)

</div>

---

<div align="center">

Copyright © 2026 [ariacompute][org]。<br/>
本项目以 [MIT](./LICENSE) 许可发布。

</div>

<!-- LINK GROUP -->

[org]: https://github.com/ariacompute
[skills-dir]: ./skills
[skill-format]: #-手册格式
[license]: ./LICENSE
[back-to-top]: https://img.shields.io/badge/-BACK_TO_TOP-151515?style=flat-square
[badge-skills]: https://img.shields.io/badge/skills-4-151515?labelColor=black&style=flat-square
[badge-manual]: https://img.shields.io/badge/manual-SKILL.md-151515?labelColor=black&style=flat-square
[badge-license]: https://img.shields.io/badge/license-MIT-151515?labelColor=black&style=flat-square
