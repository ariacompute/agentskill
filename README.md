<div align="center">
<a name="readme-top"></a>

# agentskill

**Four read-only skill manuals for production operations**

Evidence in, judgement out: fault scoping, joint diagnosis, report drafting and knowledge Q&A,<br/>
packaged as an agenthub registry source and pulled into an agent's skill directory on demand.

**English** · [简体中文](./README_cn.md) · [Skills](./skills) · [Script](./scripts/agenthub-skill-source.sh) · [AGENTS.md](./AGENTS.md)

[![][badge-skills]][skills-dir] [![][badge-manual]][skill-format] [![][badge-license]][license]
</div>

<details>
<summary><kbd>Table of contents</kbd></summary>

#### TOC

**Get started**

- [🧭 Overview](#-overview)
- [🧩 Skills](#-skills)
- [🚀 Quick start](#-quick-start)
- [📄 Skill format](#-skill-format)

**Contract**

- [📦 Registry payloads](#-registry-payloads)
- [🛡 Pull rules](#-pull-rules)
- [🔒 Security and permissions](#-security-and-permissions)

**Operations**

- [🧱 Prerequisites and compatibility](#-prerequisites-and-compatibility)
- [🧪 Verification](#-verification)
- [📝 License](#-license)
- [🤝 Engineering conventions](#-engineering-conventions)

</details>

## 🧭 Overview

This repository is the **content half** of Aria's skill surface. It holds four `SKILL.md`
manuals, the two registry payloads that publish them, and one script that carries them into
agenthub and out to an agent. There is no server, no agent runtime, no model call and no
database here.

```
install → register → sync → pull → bind-skills
```

- **install** copies the manuals into the agenthub container so their `file://` endpoints resolve.
- **register** creates or updates a `kind=skill` registry source.
- **sync** imports the four records into agenthub's catalogue.
- **pull** reads each manual through `GET /api/resources/{id}/manual` and writes it into an
  agent's skill directory.
- **bind-skills** prints, and with `--apply` saves, an agent record binding the four skills.

## 🧩 Skills

| Skill | Requirement | What it answers |
| --- | --- | --- |
| [`fault-scoping`](./skills/fault-scoping/SKILL.md) | F4-02 | Scopes a fault from stored alerts, asset records, metrics and logs plus AgentMem's read-only graph; returns a four-part conclusion |
| [`joint-diagnosis`](./skills/joint-diagnosis/SKILL.md) | F4-03 | Runs the three steps of ontology lookup, downstream validation and history comparison, then decides escalate or hand over |
| [`report-draft`](./skills/report-draft/SKILL.md) | F4-01 | Drafts fault reports and inspection reports in their two section types from the stored timeline and evidence, marking every field that needs review |
| [`knowledge-qa`](./skills/knowledge-qa/SKILL.md) | F4-04 | Checks answerability first and, when answerable, answers with `concept_id@version#content_hash` citations |

All four are **read-only**: the only tools they may call are `search_terms`, `graph_retrieve`,
`read_knowledge`, `query`, `neighbors`, `path` and `check_answerable`. The seven tools apply to
all four manuals and match each manual's "allowed tools" table, its capability-to-tool mapping
table (the shared allowed-tool whitelist, used on demand — not every skill calls every capability),
and the `tools` array in `registry/skills.json` item for item. `check_answerable` is a general graph
tool, not a knowledge-QA-only one.
They never dispatch work, change configuration, restart or scale a service, write knowledge or
the graph, run computations or rebuild an index.

## 🚀 Quick start

Prerequisites: a reachable agenthub (port 3500 by default) with registry-source management and
`GET /api/resources/{id}/manual`; `bash`, `curl`, `python3`; `docker` access for `install` and
for the default container-side `pull`.

```bash
# Either entry point reaches the same backend; the public URL goes through the tunnel.
export AGENTHUB_URL=http://localhost:3500  # or https://agenthubtest.ariacompute.com
# Owner login is preferred: newly synced records are restricted, and only an
# owner session can see them for pull/bind-skills (an API key cannot).
export AGENTHUB_EMAIL=<bootstrap-admin-email>
export AGENTHUB_PASSWORD=<bootstrap-admin-password>
# AGENTHUB_API_KEY=ahk_... is enough for register/sync only.

# Start it from THIS repository root so registry/skills.json is served (the file lives here);
# the agenthub container fetches http://host.docker.internal:8099/registry/skills.json.
python3 -m http.server 8099 --bind 0.0.0.0  # internal network only
./scripts/agenthub-skill-source.sh install --apply
./scripts/agenthub-skill-source.sh register --apply
./scripts/agenthub-skill-source.sh sync --apply
./scripts/agenthub-skill-source.sh pull --apply
./scripts/agenthub-skill-source.sh bind-skills --apply --agent agenttest
# On upgrades, rebind after importing new records and before pruning:
# sync --apply -> bind-skills --apply -> sync --apply --prune -> pull --apply
./scripts/agenthub-skill-source.sh sync --apply --prune
```

`--agent` matches a `kind=agent` resource **name** (not its id, nor the container name). Use a
real name such as `agenttest`; the seed agent's name is `aria-agent-cloud` (`demo-agent` is only
its id). When the name is not found the script lists the available names.

| Command | Meaning |
| --- | --- |
| `install` | Copies the manuals into the agenthub container so their `file://` endpoints resolve. |
| `register` | Creates or updates a `kind=skill` registry source (from `registry/agenthub-source.json`). |
| `sync` | Imports the four skill records into agenthub's catalogue (from `registry/skills.json`); with `--prune`, also calls `POST /api/registry-sources/{id}/prune` to retire stale source-owned records. |
| `pull` | Reads each manual through `GET /api/resources/{id}/manual` and writes it into the agent's skill directory. |
| `bind-skills` | Prints, and with `--apply` saves, a record binding the four skills to an agent. |

Every subcommand is a **dry run** unless `--apply` is passed. Dry runs may still issue read-only
GETs (`register` and `sync` look up the source, `bind-skills` reads resources); `pull` also
downloads and validates each manual. Nothing is written to disk or to agenthub without
`--apply`.

| Setting | Default | Purpose |
| --- | --- | --- |
| `AGENTHUB_URL` / `--hub-url` | `http://localhost:3500` | agenthub base URL |
| `AGENTHUB_SKILL_NAMESPACE` / `--namespace` | `agentskill` | registry namespace for the source and records |
| `AGENTHUB_SKILL_AGENT` / `--agent` | `demo-agent` | agent resource **name** bound by `bind-skills` (pass a real name) |
| `AGENTHUB_CONTAINER` / `AGENT_CONTAINER` | `agenticops-agenthub-1` / `agenticops-agent-cloud-1` | containers for install and pull |
| `AGENTHUB_FILES_DIR` | `/var/lib/agenthub/files` | agenthub file root inside the container |
| `AGENT_RSI_SKILLS_DIR` / `AGENTSKILL_SKILLS_DIR` | `/app/.aria/skills` / `~/.ariacompute/skills` | container-side and host-side pull targets; the first is the agent's own catalog variable |

`pull` writes into the agent container by default, at `$AGENT_RSI_SKILLS_DIR` (default
`/app/.aria/skills`); `--via host` writes `$AGENTSKILL_SKILLS_DIR` instead. Docker access is
needed only for `install` and the default `pull`. The old name `AGENT_SKILLS_DIR` is deprecated:
the script honours it with a warning when `AGENT_RSI_SKILLS_DIR` is unset, and warns that it is
ignored when both are set — never silently falling back to the default directory. The warning is
emitted after argument parsing, so `--help` stays clean.

`install` / `register` / `sync` verify before acting that every `url` in
`registry/skills.json` starts with `file://$AGENTHUB_FILES_DIR/$NAMESPACE/skills/` (dry runs too),
normalising a trailing slash on `AGENTHUB_FILES_DIR` first. `pull` / `bind-skills` do not depend on
that install-only directory: they only check that the payload URL's namespace segment matches
`$NAMESPACE`. Overriding the files root or the namespace without updating the payload fails fast
rather than producing manuals that return 404 on pull or querying a mismatched namespace.

## 📄 Skill format

Each skill is one `SKILL.md` with three shapes that different consumers rely on:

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

1. The file starts with YAML front matter containing `name: <slug>` and `description: ...`; the
   first body line is `# 中文标题（slug）`. agenthub takes the first `# ` line after the front matter
   as the title, dsh uses the front matter for skill discovery, and the agent takes the directory
   name as the skill name.
2. The body has **one numbered step list**, 8–10 steps, each under 200 characters. No unordered
   `-` steps: agenthub parses numbered lines as the step sequence.
3. Everything else lives in tables — metadata, confidence and degradation, safety red lines. No
   long prose sections. The one exception is a single output-contract fenced `json` example
   block; it is not a step and agenthub's step parser ignores code blocks entirely.

The directory name is the skill name. Renaming a slug means updating `name`, `url`, `package`
and `docs` in `registry/skills.json` in the same change, or `pull` will write a directory that no
record points at.

<div align="right">

[![][back-to-top]](#readme-top)

</div>

## 📦 Registry payloads

`registry/skills.json` is the upstream catalogue payload. Each entry points at a **directory**
inside the agenthub container, not a file:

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

`registry/agenthub-source.json` declares the source itself:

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

The static directory on port 8099 exists only for internal synchronisation — do not expose it to
the public internet. The agenthub container must resolve `host.docker.internal`, or the source URL
must be changed to an address it can reach.

## 🛡 Pull rules

`pull` reads approved `kind=skill` records in the namespace, 100 per page, resolves each skill name
to its **highest semantic version** (agenthub's dedup key is `(namespace, name, version)`, so a
version bump leaves old records in the catalogue), logs ignored superseded records, then fetches
each selected manual and decides what to do with the local copy. To remove those old records from
agenthub itself on an upgrade, run `sync --apply` (import the new records), then
`bind-skills --apply` (rebind to the highest-version ids — **after** import and **before** prune),
then `sync --apply --prune`: agenthub's `POST /api/registry-sources/{id}/prune` deletes only
source-owned records absent from the current upstream payload, refuses empty/truncated/broken
payloads, and leaves `last_sync_count` and agent bindings untouched. `sync --prune` refuses to
delete a record while an agent still binds its id; `bind-skills` also removes dangling ids whose
records no longer exist, so rerunning it repairs the binding instead of growing it. `pull` still
resolves the highest version as defence in depth.

| Local state | Action |
| --- | --- |
| Directory or `SKILL.md` missing | `create` |
| Directory exists but is absent from the manifest (even if bytes equal upstream) | `skip-unrecorded`; not recorded in the manifest, `--force` adopts it |
| Manifest sha256 == local sha256 == upstream sha256 | `skip-unchanged` |
| Local sha256 equals the manifest record, upstream changed | `update` |
| Local sha256 drifted from the manifest | `skip-drift`; `--force` overwrites |

If the approved listing is empty, `pull` first checks the unfiltered `kind=skill` listing: visible
but unapproved records (curation) simply produce a warning. An owner session sees every record, so
an empty listing means the records were curated/deleted and `last_sync_count` is stale — also a
warning, not an error. Only a non-owner identity (an API key with `IsOwner=false`) inspects the
registry source's `last_sync_count`: when it is greater than zero `pull` exits non-zero instead of
silently returning 0, and when that lookup is refused (403) it also exits non-zero with an
actionable message about rerunning with an owner session rather than requiring `sources:manage`
beyond `resources:read`.

Before writing, `pull` validates the safe slug, front matter when present (strictly parsed,
with **exactly** `name` and `description`, `name` equal to the skill slug and non-empty
`description`; required for record version ≥ 1.2.0, warned and accepted for older versions), the
`# ` first body line, a UTF-8 body of at most 256 KiB, the response `sha256`, and `bytes` when
supplied. If every approved manual fails validation, `pull` exits non-zero. `pulled N skill(s)`
counts distinct skills, not catalogue records. The destination records
`{name: {resource_id, sha256}}` in `.agenthub-skills.json`; only `create` and `update` change the
manifest. `--prune` deletes only directories recorded in the manifest that the source no longer
lists — unrecorded directories are never removed automatically. Directories are `0755` and files
`0644`.

The destination belongs to `pull` alone and is read-only for the agent. A hand edit changes the
bytes, the sha256 drift check then skips that directory on the next run, and `--force` only
restores it from upstream rather than serving as an edit channel. To change a manual, edit
`skills/` and `pull` again; a new skill is a sibling directory, never a rewrite of a delivered one.

**Troubleshooting — lost manifest.** Ownership is recorded only in `.agenthub-skills.json`. If it is
deleted, or was written by an older version, existing directories are all classified as
`skip-unrecorded` even when their bytes match upstream. Restore the manifest from backup, or re-run
`pull --apply --force` to adopt the directories again.

## 🔒 Security and permissions

- **No write surface**: skills only read stored evidence. They cannot dispatch tasks, change
  configuration, restart or scale services, write knowledge or the graph, run computations or
  rebuild an index.
- **Human in the loop**: `ai_generated` and `requires_human_confirm` are always true; a
  low-confidence conclusion is handed to a human instead of being presented as fact.
- **No secrets in output**: no credentials, tokens, internal addresses or personal data.
- **Credentials come from the environment only**: `AGENTHUB_EMAIL` and `AGENTHUB_PASSWORD` are
  exchanged for a session cookie in a temporary file that is removed on exit, including on
  failure. Email/password wins when both credential forms are set; `AGENTHUB_API_KEY` is used as a
  bearer token only as a fallback. This order is deliberate: agenthub resolves an API key with
  `IsOwner=false`, so a key cannot see newly synced (restricted) records for `pull`/`bind-skills`.
  If the login fails while an API key is also set, `register`/`sync` warn and fall back to the key;
  `pull`/`bind-skills` still fail so a visibility problem is never hidden.

| Subcommand | Permission |
| --- | --- |
| `register` / `sync` | `sources:manage` |
| `pull` | `resources:read` |
| `bind-skills --apply` | `resources:write` |

<div align="right">

[![][back-to-top]](#readme-top)

</div>

## 🧱 Prerequisites and compatibility

- agenthub with registry source management and `GET /api/resources/{id}/manual`.
- `bash`, `curl` and `python3` on the machine that runs the script.
- `docker` for `install` and for the default container-side `pull`.
- An older agenthub image without `/manual` answers 404 for every manual, so `pull` skips all
  four skills; upgrade the image before the first run.

The source configuration expects `http://host.docker.internal:8099/registry/skills.json`; either
add the host mapping to the agenthub container or serve the file at an address it can reach.

## 🧪 Verification

`make verify` runs `bash -n` plus `tests/acceptance.sh` (140 checks), a self-contained suite with a
local agenthub mock. It checks the script syntax, both registry payloads, the manual format contract
(four records, unique names, strictly parsed front matter with `name` matching the slug and
`description` matching the payload, the canonical 7-row capability-to-tool mapping table, README
example parity, 8–10 numbered steps, under 200 characters per step, under 256 KiB), the pull
front-matter validation matrix, the URL/namespace guards, trailing-slash normalisation, restricted
visibility (API key cannot see restricted records; owner session can pull/bind them), the
empty-listing guard (curation, stale `last_sync_count`, 403 fail-closed without `sources:manage`),
duplicate version resolution and skill-count summaries, `sync --prune` (dry-run, success,
idempotence, 502 failure, binding guard, safe migration order), dangling-id repair, login-failure
fallback for `register`/`sync`, and the pull
branches for create, idempotence, tampered digests, drift, `--force`, `--prune`, unrecorded
directories and 404 manuals.
CI runs the same command:

```bash
make verify
```

With Docker available, `make verify-docker` runs `tests/docker-smoke.sh` (12 checks) against two
throwaway non-root containers and exercises the real `install --apply` (`docker exec` / `docker cp`)
and container-side `pull --apply` (`docker cp` plus `docker exec -u root chmod`) command bodies.

Individual offline checks (the format guard below prints `ok`):

```bash
bash -n scripts/agenthub-skill-source.sh
python3 -m json.tool registry/skills.json >/dev/null
python3 -m json.tool registry/agenthub-source.json >/dev/null
# plus the format guard in AGENTS.md §Verification, which prints "ok"
```

Script behaviour is pinned by `--help` (exit 0), no subcommand (exit 2) and an unknown argument
(exit 1); `install` in dry-run prints the two docker commands and reports four manuals.

The first live deployment still has to run the five core `--apply` steps against a real instance
(plus the optional `sync --apply --prune` on upgrades). The acceptance criteria for that chain
(AC-10 – AC-17) live in [`requirements.md`](./requirements.md).

<div align="right">

[![][back-to-top]](#readme-top)

</div>

## 📝 License

MIT.

## 🤝 Engineering conventions

This repository follows Harness Engineering:

- [`AGENTS.md`](AGENTS.md): entry point and directory index for agent engineering context
- [`requirements.md`](requirements.md): requirement spec (scope / contract / acceptance, reviewed
  by a human before coding)
- [`task.md`](task.md): implementation and verification record
- [`releasenotes.md`](releasenotes.md) / [`releasenotes_cn.md`](releasenotes_cn.md): what this
  release ships and which checks were run

<div align="right">

[![][back-to-top]](#readme-top)

</div>

---

<div align="center">

Copyright © 2026 [ariacompute][org]. <br/>
This project is [MIT](./LICENSE) licensed.

</div>

<!-- LINK GROUP -->

[org]: https://github.com/ariacompute
[skills-dir]: ./skills
[skill-format]: #-skill-format
[license]: ./LICENSE
[back-to-top]: https://img.shields.io/badge/-BACK_TO_TOP-151515?style=flat-square
[badge-skills]: https://img.shields.io/badge/skills-4-151515?labelColor=black&style=flat-square
[badge-manual]: https://img.shields.io/badge/manual-SKILL.md-151515?labelColor=black&style=flat-square
[badge-license]: https://img.shields.io/badge/license-MIT-151515?labelColor=black&style=flat-square
