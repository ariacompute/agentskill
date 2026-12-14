# task.md — agentskill（Aria AgentSkill 手册仓库）

> 实施与验证记录。当前状态：**SK-1 – SK-6 已交付**（4 份手册 + 2 份注册载荷 + 1 个脚本 + 文档）；
> **SK-7 只完成离线验收**，`register / sync / pull / bind-example` 尚未对 live agenthub 执行
> `--apply`。仓库只有初始提交 `ab2dd08`（LICENSE + 两行 README），其余文件尚未提交（多数已 staged）。

## 1. 交付物

| 路径 | 内容 | 状态 |
| --- | --- | --- |
| `skills/fault-scoping/SKILL.md` | 故障定界（F4-02） | 完成 |
| `skills/joint-diagnosis/SKILL.md` | 联合诊断（F4-03） | 完成 |
| `skills/report-draft/SKILL.md` | 报告起草（F4-01） | 完成 |
| `skills/knowledge-qa/SKILL.md` | 知识问答（F4-04） | 完成 |
| `registry/skills.json` | 四条 skill 目录载荷 | 完成 |
| `registry/agenthub-source.json` | `kind=skill` 源（namespace/name = agentskill） | 完成 |
| `scripts/agenthub-skill-source.sh` | install / register / sync / pull / bind-example | 完成 |
| `README.md` / `README_cn.md` | 中英双语入口（按 agenthub README 风格） | 完成 |
| `releasenotes.md` / `releasenotes_cn.md` | 中英发布说明 | 完成 |
| `AGENTS.md` | 工程上下文与硬约束 | 完成 |
| `requirements.md` | SK-1 – SK-7 规范与验收 | 完成 |

手册基线（2026-12-14 实测）：

| 技能 | 字节 | 步骤 | 最长步 | sha256 |
| --- | --- | --- | --- | --- |
| fault-scoping | 5187 | 10 | 55 | `a0a3b92ee06c886e70b69726f79d67d6530198e209b4fb092cc5274e88126ec7` |
| joint-diagnosis | 4998 | 9 | 52 | `93c8233e72ce7d4aa3c26ba97e84256a6b6b4b57dc93b3bd0145b9bf4339df57` |
| report-draft | 5206 | 9 | 55 | `1c775c168697e9261cec2945c37fdf231986039ae86e237aa2348c90833d9c6f` |
| knowledge-qa | 4457 | 9 | 73 | `8060905356eb2499533c0db832cc57ca4c6cf3ea751c1ef4b0ef18e4c8a3b5a3` |

## 2. 任务清单

| ID | 任务 | 状态 | 证据 |
| --- | --- | --- | --- |
| T1 | 写四份技能手册，覆盖 F4-01 – F4-04 | 完成 | 四份 `SKILL.md`，格式校验全过 |
| T2 | 写上游载荷与源配置 | 完成 | `registry/skills.json` 4 条；`agenthub-source.json` namespace/name=agentskill |
| T3 | 写同步脚本五个子命令 | 完成 | `bash -n` 通过；`--help` / 无参 / 未知参数行为符合 SK-7 |
| T4 | 写使用说明（`README_cn.md`） | 完成 | 端到端命令、pull 落盘规则、权限表 |
| T5 | 补工程上下文、规范与实施记录（本文件、`AGENTS.md`、`requirements.md`） | 完成 | 三份文档已落盘并与脚本行为对齐 |
| T6 | 离线静态验收（AC-1 – AC-5） | 完成 | 见 §3 |
| T7 | dry-run 验收（AC-6 – AC-9） | 部分完成 | 仅 `install` 与 usage 分支实测；其余需鉴权/服务端 |
| T8 | live apply 验收（AC-10 – AC-17） | 未执行 | 需要 agenthub ≥3500、容器与凭据 |
| T9 | 英文 `README.md` 与发布说明 | 完成 | `README.md` / `README_cn.md` 与两份 releasenotes 已补齐 |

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
- 四份手册首行均为 `# 中文标题（slug）`，无 front matter。
- 步骤数 10 / 9 / 9 / 9，均在 8–10；最长一步 73 字（< 200）；最大正文 5206 字节（< 256 KiB）。

未执行项：

- `register` / `sync` / `pull` / `bind-example` 的 dry-run 与 `--apply`：都需要可达 agenthub 与
  `sources:manage` / `resources:read` / `resources:write` 凭据；本机未做。
- `shellcheck`：本机未安装，未运行（仅 `bash -n`）。

## 4. 未完成与风险

1. **live 全链未跑通**：`install`（需 docker）→ `register` → `sync` → `pull` → `bind-example`
   的 `--apply` 尚未在真实实例上验证；AC-10 – AC-17 仍待执行。
2. **旧镜像无 `/manual`**：`pull` 会全部 404 并跳过；README 已提示，但验收时需先确认镜像版本。
3. **`host.docker.internal:8099` 解析**：Linux 上的 agenthub 容器需要 `--add-host` 或等效配置，
   否则 `register/sync` 拉不到 `registry/skills.json`。
4. **文档同步**：README 的快速开始、`AGENTS.md` 的命令与 `releasenotes` 的能力清单需随脚本选项
   一起更新；当前四份文档与脚本一致。
5. **无自动化测试**：脚本只有 `bash -n` 与人工 dry-run；`pull` 的漂移/prune 分支没有回归用例。

## 5. 变更记录

| 日期 | 变更 |
| --- | --- |
| 2026-12-14 | 初始交付：4 份技能手册、两份 registry 载荷、同步脚本、`README_cn.md` |
| 2026-12-14 | 补齐 `AGENTS.md`、`requirements.md`、`task.md`（本文件），记录 SK-1 – SK-7 与实测基线 |
| 2026-12-14 | 参照 agenthub README 布局重写 `README.md` / `README_cn.md`，并补齐两份发布说明 |
