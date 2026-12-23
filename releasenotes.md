# agentskill Release Notes

## 1. Overview

agentskill ships four production-operations skill manuals for Aria, the registry
payloads that publish them, and one script that carries them end to end:

```
install → register → sync → pull → bind-skills
```

- **install** copies the manuals into the agenthub container so their `file://`
  endpoints resolve.
- **register** creates or updates a `kind=skill` registry source.
- **sync** imports the four skill records into agenthub's catalogue.
- **pull** reads each manual through `GET /api/resources/{id}/manual` and writes
  it into an agent's skill directory.
- **bind-skills** prints (and with `--apply`, saves) an agent record binding the
  four skills.

The repository contains no server, agent runtime, model call or database code.

## 2. Skills

| Skill | Requirement | Purpose |
| --- | --- | --- |
| `fault-scoping` | F4-02 | Fault scoping over stored alerts, asset records, metrics and logs, plus AgentMem's read-only graph and knowledge; outputs a four-part conclusion |
| `joint-diagnosis` | F4-03 | Three-step joint diagnosis — ontology lookup, downstream validation, history comparison — and a decision to escalate or hand over |
| `report-draft` | F4-01 | Drafts incident and inspection reports from the stored timeline and evidence, marking every field that needs review |
| `knowledge-qa` | F4-04 | Checks answerability first, then answers with `concept_id@version#content_hash` citations |

Every manual is a single `SKILL.md` that starts with YAML front matter (exactly `name: <slug>` and
`description: ...`, where `description` matches the payload entry verbatim), followed by a
`# 中文标题（slug）` first body line, one numbered step list of 8–10 steps under 200
characters each, and tables for metadata, confidence and safety rules, plus one fenced `json`
output example that is ignored by the step parser. Those shapes are read by
different consumers — agenthub takes the first `# ` line after the front matter as the title
and numbered lines as steps; dsh uses the front matter's `name` and `description` for skill
discovery; the agent takes the directory name as the skill name — so they are treated as a
format contract, not a style choice. Since v1.2.0 the sync script also validates front matter on
`pull`; older front-matter-less manuals remain accepted by v1.2.0+ scripts with a warning
when the record version is below 1.2.0.

## 3. Registry payloads

- `registry/skills.json` lists the four skills with name, description, version,
  repository, directory URL, tags, allowed tools, package path and documentation
  path. The URL is
  `file:///var/lib/agenthub/files/agentskill/skills/<slug>` — the exact target of
  `install`. The seven allowed tools follow the canonical AGENTS.md order in both
  the payload and every manual, so the generated capability list keeps that order.
- `registry/agenthub-source.json` declares the upstream source: namespace and
  name `agentskill`, `kind=skill`, `enabled=true`, `fixture=false`, pointing at
  `http://host.docker.internal:8099/registry/skills.json`.

The static directory on port 8099 exists only for internal synchronisation. It
must not be exposed to the public internet.

## 4. Sync script

`scripts/agenthub-skill-source.sh` is the only entry point. Every subcommand is a
dry run unless `--apply` is passed. Dry runs may still issue read-only GETs
(register and sync look up the source, bind-skills reads resources); `pull` also
downloads and validates each manual. Nothing is written without `--apply`.

| Option / environment | Effect |
| --- | --- |
| `--hub-url` / `AGENTHUB_URL` | agenthub base URL (default `http://localhost:3500`) |
| `--namespace` / `AGENTHUB_SKILL_NAMESPACE` | registry namespace (default `agentskill`) |
| `--agent` / `AGENTHUB_SKILL_AGENT` | agent bound by `bind-skills` (default `demo-agent`) |
| `--via container` or `host` | pull destination: agent container (default) or host directory |
| `--force` | overwrite a local copy whose bytes drifted, or an unrecorded directory |
| `--prune` | delete directories recorded in the manifest that the source no longer lists |
| `AGENTHUB_CONTAINER` / `AGENT_CONTAINER` | container names for install and pull |
| `AGENTHUB_FILES_DIR` / `AGENT_RSI_SKILLS_DIR` / `AGENTSKILL_SKILLS_DIR` | install, container-pull and host-pull directories |
| `AGENT_SKILLS_DIR` (deprecated) | old alias of `AGENT_RSI_SKILLS_DIR`; honoured with a warning when the new variable is unset, warned and ignored when both are set; the warning is printed after argument parsing so `--help` stays clean |

`install` / `register` / `sync` reject a payload whose `url` prefix does not match
`file://$AGENTHUB_FILES_DIR/$NAMESPACE/skills/`, including in dry runs; a trailing
slash on `AGENTHUB_FILES_DIR` is normalised first. `pull` / `bind-skills` do not
depend on that install-only directory and only check that the payload URL's
namespace segment matches `$NAMESPACE`.

Credentials come only from the environment. When `AGENTHUB_EMAIL` and
`AGENTHUB_PASSWORD` are both set they are exchanged for an owner session cookie
in a temporary file that is removed on exit (including on failure), even when
`AGENTHUB_API_KEY` is also set: an API key resolves with `IsOwner=false` and
cannot see newly synced restricted records. `AGENTHUB_API_KEY` is the fallback
when no email/password are supplied; if the login fails while a key is set,
`register`/`sync` warn and fall back to the key, while `pull`/`bind-skills` still
fail rather than hiding a visibility error.

| Subcommand | Permission |
| --- | --- |
| `register` / `sync` | `sources:manage` |
| `pull` | `resources:read` |
| `bind-skills --apply` | `resources:write` |

## 5. Pull behaviour

- Reads approved `kind=skill` records in the namespace, 100 per page, and resolves
  each name to its **highest semantic version** (agenthub's dedup key includes
  version, so upgrades leave old records in the catalogue). Superseded records
  are named in the log and skipped; `pulled N skill(s)` counts distinct skills,
  not records. `bind-skills` applies the same resolution and replaces bindings
  pointing at superseded ids.
- If the approved listing is empty, first checks the unfiltered `kind=skill`
  listing: visible but unapproved records (curation) produce a warning. An owner
  session sees every record, so an empty listing means curated/deleted records
  and a stale `last_sync_count` — also a warning. Only a non-owner identity
  (API key) inspects `last_sync_count`: greater than zero exits non-zero; a 403
  source lookup also exits non-zero with an actionable message about rerunning
  with an owner session, instead of requiring `sources:manage` beyond
  `resources:read` or reporting an empty listing as success.
- Fetches each manual through `GET /api/resources/{id}/manual`; any non-200
  answer skips that skill and prints the HTTP status. A 404 means the record has
  no readable manual, or the image predates the route.
- Validates before writing: safe slug, YAML front matter when present (**exactly**
  `name` and `description`, `name` equals the skill slug and `description` is
  non-empty; required for record version ≥ 1.2.0, warned and accepted for older
  versions), first body line starts with `# `, UTF-8 body at most 256 KiB,
  `sha256` matches the response, and `bytes` matches when supplied. When every
  approved manual fails validation, `pull` exits non-zero with a diagnostic that
  mentions the manual/script version mismatch.
- Records `{name: {resource_id, sha256}}` in `.agenthub-skills.json`. Only
  `create` and `update` change the manifest. A missing or legacy manifest makes
  every existing directory `skip-unrecorded` even when its bytes match upstream;
  restore it from backup or re-adopt with `--force`.
- Skips a local copy whose sha256 differs from the manifest, and an unrecorded
  directory that already exists; `--force` overwrites both.
- `--prune` removes only directories recorded in the manifest that upstream no
  longer lists. Unrecorded directories are never deleted automatically.
- Writes directories `0755` and files `0644`, either into the agent container
  (default) or `$AGENTSKILL_SKILLS_DIR` (default `~/.ariacompute/skills`).

Because `pull` runs against the agent container by default, a host directory
owned by another user cannot cause `EACCES` on the usual path.

## 6. Security

- Skills are read-only by construction: the seven allowed tools — `search_terms`,
  `graph_retrieve`, `read_knowledge`, `query`, `neighbors`, `path` and
  `check_answerable` — apply to all four manuals and match the `tools` array in
  `registry/skills.json`. No dispatch, configuration change, restart, scaling,
  knowledge or graph write, computation or index rebuild.
- `ai_generated` and `requires_human_confirm` are always true; low-confidence
  findings are handed to a human.
- Outputs carry no credentials, tokens, internal addresses or personal data.
- The script never stores credentials; every write is checked for slug safety,
  front matter consistency, size, hash and prefix before it replaces an existing copy.

## 7. Documentation

`README.md` and `README_cn.md` cover installation and the five subcommands with copyable
commands. `AGENTS.md` records the repository map, hard format and script
constraints, and the offline verification block. `requirements.md` defines
SK-1–SK-7 and the acceptance checks. `task.md` keeps the delivered baseline,
measured digests and open items.

## 8. Breaking changes

- **`bind-example` was renamed to `bind-skills`** (`95ec881`, v1.1.0). There is
  no alias: the old subcommand fails with
  `error: unknown argument: bind-example (try --help)`. Update scripts, CI jobs
  and docs to call `bind-skills`. `--agent` now matches the agent resource
  **name** (not its id), and an unmatched name exits non-zero after listing the
  available agent names.
- **Credential precedence reversed** (`e9fa909`, v1.1.1). When `AGENTHUB_EMAIL`
  and `AGENTHUB_PASSWORD` are both set, the script logs in for an owner session
  even if `AGENTHUB_API_KEY` is also set, because an API key resolves with
  `IsOwner=false` and cannot see newly synced (restricted) records for
  `pull`/`bind-skills`. `AGENTHUB_API_KEY` is now only the fallback when no
  email/password are supplied (and for `register`/`sync` after a failed login).
- **YAML front matter added to manuals** (`v1.2.0`). All four `SKILL.md` files now start
  with `name: <slug>` and `description: <中文摘要>` (identical to the payload description),
  and `registry/skills.json` versions moved from `1.1.1` to `1.2.0`. **Manuals and the sync
  script must be upgraded together**: a pre-1.2.0 script rejects v1.2.0 manuals with
  `manual does not start with a markdown title` and skips all four skills while still exiting
  0. Upgrade `scripts/agenthub-skill-source.sh` to v1.2.0+ before running `install --apply`,
  `register --apply` and `sync --apply`. v1.2.0+ scripts still read older front-matter-less
  manuals (with a warning) as long as the record version is below 1.2.0. See §13.
- **Front matter must contain exactly two keys** (`v1.3.0`). Runtime validation now
  rejects extra keys such as `version:`, matching the static guard and AC-3.
- **Version increments leave old records in the agenthub catalogue** (`v1.3.0`).
  `pull` and `bind-skills` now always select the highest semantic version; on an
  agenthub with `POST /api/registry-sources/{id}/prune`, run `sync --apply`,
  then `bind-skills --apply`, then `sync --apply --prune` to retire superseded
  records (rebind only after the new records are imported, before prune). See §14 and §15.

## 9. Prerequisites and compatibility

- A reachable agenthub (port 3500 by default) with registry source management and
  `GET /api/resources/{id}/manual`.
- `docker` access for `install` and for the default container-side `pull`;
  `bash`, `curl` and `python3` for the script.
- Containers must resolve `host.docker.internal` (or the source URL must be
  changed) for `register` / `sync` to read `registry/skills.json`.
- An older agenthub image without `/manual` answers 404, so `pull` skips every
  skill; upgrade the image first.

## 10. Verification

`make verify` passes on this release: `bash -n` plus `tests/acceptance.sh` (140
checks), a self-contained identity-aware mock-agenthub suite covering offline
checks (including the canonical mapping table, README/payload parity and wording
guards), the URL/namespace guards, trailing-slash normalisation,
deprecation-warning timing, the mock's namespace/status filtering, restricted
visibility (API key cannot see records; owner session can pull/bind them), the
empty-listing guard (403 fail-closed), documented migration order, bind-aware
prune guard, dangling-id repair, login-failure fallback for `register`/`sync`, the pull
front-matter validation matrix (wrong `name`, missing `description`, unquoted YAML
delimiter, unclosed block, legacy format and version gate, all-invalid non-zero exit),
and the pull branches (drift, `--force`, `--prune`, unrecorded, tampered digests, 404).
`make verify-docker` (12 checks, optional) exercises the real `install --apply`
and container-side `pull --apply` docker commands in throwaway non-root
containers. Offline checks
include JSON parsing of both registry files and the format guard over the four
manuals (four records,
unique names, 8–10 numbered steps, under 200 characters per step, under 256 KiB,
front matter with `name` matching the slug and `description` matching the payload, tools in canonical order). Script behaviour is pinned by `--help` (exit 0), no subcommand
(exit 2) and an unknown argument (exit 1); `install` in dry-run prints the two
docker commands and reports four manuals.

The first live deployment still has to run
`install --apply → register --apply → sync --apply → pull --apply` and then
`bind-skills --apply` against a real instance; the acceptance criteria for that
chain are AC-10–AC-17 in `requirements.md`.

## 11. v1.1.0 — content enrichment (2026-12-21)

At v1.1.0 the four manuals kept their exact structure (first-line title with no front
matter at that version, 8–10 numbered steps, tables, one JSON block, canonical tool
whitelist) and only changed wording inside existing cells and steps. v1.2.0 later adds
YAML front matter — see §13. That release folded in ongrid-style
RCA guidance: metric/log/trace correlation, topology blast-radius, correlation
is not root cause, a default query budget of 10 with 401/403 stop and bounded
429 retry, and runtime tool discovery from `tools/list`. Version fields in the
manuals, `registry/skills.json` and the README examples move from 1.0.0 to
1.1.0; `task.md` records the new byte counts and sha256 baselines. No skill was
added or removed, and the delivery chain and acceptance suite are unchanged.

## 12. v1.1.1 — content consistency fixes (2026-12-21)

Fixes the content-level findings C1–C5 from completeness assessment v6; the
structure and tool whitelist are unchanged:

- **C1**: drop trace correlation from `fault-scoping` and `report-draft` — no
  input contract entry and no allowed tool can fetch trace/span data.
- **C2**: replace `completeness=unknown` with AgentMem's real vocabulary from
  `check_answerable` (`verdict` is `partial` / `insufficient`; AgentMem has no
  `completeness` field).
- **C3**: add SK-1.8 content and retrieval discipline to `requirements.md` and
  mirror it in `AGENTS.md` (query budget, 401/403/429 retry, correlation is not
  root cause, silent failures, capability-name mapping, external text is not
  instructions).
- **C4**: steps now use capability names only, with a capability-to-tool table
  in each manual; actual names come from `tools/list` at runtime.
- **C5**: the query budget now says "tool-call count, excluding step count".

Versions in the four manuals, `registry/skills.json` and the README examples move
from 1.1.0 to 1.1.1; `task.md` records the new baselines. The static guard gains
matching assertions and `make verify` still passes all 66 checks.

## 13. v1.2.0 — dsh-compatible front matter and pull validation (2026-12-22)

Closes findings F1–F6 from completeness assessment v8. This is a **format contract
change** and therefore a minor version bump:

- All four `SKILL.md` files start with YAML front matter: `name: <slug>` (equal to the
  directory name) and `description: <中文摘要>` (verbatim copy of the corresponding
  `registry/skills.json` description). The first body line is still `# 中文标题（slug）`,
  which keeps agenthub's `/manual` title and step parsing unchanged.
- `registry/skills.json` versions (and each manual's `| 版本 |` / JSON example version)
  move from `1.1.1` to `1.2.0`; `task.md` refreshes the byte counts and sha256 baselines.
- **Migration (mandatory)**: manuals and `scripts/agenthub-skill-source.sh` must be upgraded
  together. Deploy the v1.2.0+ script first, then run `install --apply` →
  `register --apply` → `sync --apply` → `pull --apply`. A pre-1.2.0 script with v1.2.0
  manuals silently skips all four skills (`manual does not start with a markdown title`,
  `nothing pulled`, exit 0). If a host is already in that state, upgrade the script and
  re-run `pull --apply`; the manifest records only successful writes, so the four skills
  will be created/updated on the next run.
- Backward compatibility: v1.2.0+ scripts still accept front-matter-less manuals when the
  record `version` is below 1.2.0, emitting a warning instead of failing.
- `pull` now parses front matter strictly (no unquoted YAML delimiter in scalars), checks
  `name` == skill slug and non-empty `description`, distinguishes malformed front matter
  from a missing `# ` title, and exits non-zero when no manual was pulled at all.
- Acceptance suite asserts `front matter description == payload description` and covers
  malformed front matter, wrong `name`, missing `description`, and legacy-format cases.

## 14. v1.3.0 — version-aware resolution, guard alignment (2026-12-23)

Closes G1–G3 and residual D1–D3, R1–R3 from completeness assessment v9. Manual and payload
versions move from `1.2.0` to `1.3.0` (wording changed in all four manuals); `task.md` refreshes
the byte counts and sha256 baselines.

- **G1 (P2)**: agenthub deduplicates on `(namespace, name, version)`, so the mandatory v1.2.0
  upgrade left two approved records per skill, ordered by random-looking ID. `pull` and
  `bind-skills` now resolve each name to the highest semantic version, log
  `ignore superseded record <name> v<old> (id …); using v<new> (id …)`, and `bind-skills`
  replaces stale old-version bindings. **Migration note**: run `sync --apply` to import the new
  version records, then `bind-skills --apply` to rebind to their ids, then `sync --apply --prune`
  to retire superseded source-owned records via agenthub's
  `POST /api/registry-sources/{id}/prune` (see §15); `pull` keeps highest-version resolution as
  defence in depth.
- **G2 (P3)**: runtime front matter validation now enforces exactly `name` and `description`,
  matching the static guard and AC-3; extra keys fail closed with a distinguishable diagnostic.
- **G3 (P3)**: `pull` deduplicates by skill before planning, so `pulled N skill(s)` counts
  skills rather than catalogue records; when duplicates exist it also prints
  `resolved N skill(s) from M approved record(s)`.
- **D1 / D2 / D3**: acceptance and offline guards now assert the exact 7-row capability-to-tool
  mapping table, bind README example JSON and `tests/acceptance.sh` manual case fixtures to
  `registry/skills.json` as the single source of truth, and pin the mapping-table wording
  (`允许工具全集`, `按需选用`) so listing all seven capabilities does not imply every skill calls
  all of them.
- **R1 (P3)**: `pull` / `bind-skills` no longer depend on install-only `AGENTHUB_FILES_DIR`; they
  check only that payload URL namespace segments match `$NAMESPACE`.
- **R2 / R3 (P3)**: an empty approved listing is first checked against the unfiltered visible
  listing. Curated/unapproved records and owner-session deletions return a warning instead of a
  stale `last_sync_count` error. Only non-owner identities inspect `last_sync_count`; a 403 fails
  closed with an actionable message (see §16, R3′) rather than requiring `sources:manage` beyond
  `resources:read` or treating an empty listing as success.

## 15. Source-scoped registry cleanup via `sync --prune` (2026-12-23)

Agenthub now exposes `POST /api/registry-sources/{id}/prune` (`sources:manage`), so catalogue
cleanup no longer needs manual curator deletion. `agentskill` reuses `sync --prune` rather than
adding a subcommand or automatic pruning:

- `sync --prune` (dry-run) prints the additional `[dry-run] POST …/prune` request without calling
  it; `sync --apply --prune` runs a successful `sync` and then calls prune, printing
  `pruned N record(s)` plus the sorted `deleted_ids`. A 4xx/5xx from prune fails the command with
  `prune registry source: HTTP <status> <body>`.
- `--prune` is accepted only for `sync` and `pull`; on `pull` it still deletes stale local
  directories recorded in the manifest, while on `sync` it retires agenthub catalogue records.
- Before calling prune (dry-run included), `sync --prune` compares every agent's
  `kind_config.agent.skills` against the `(name, version)` keys in `registry/skills.json` (the
  upstream payload), mapping ids via the visible catalogue. If any binding points at a record prune
  would delete, it refuses with `sync --prune refused` and lists the offending `agent=id` pairs;
  this also catches the unsafe "rebind before import" order, where only old-version records exist
  in the catalogue. A non-owner identity that cannot see a bound id fails closed. Prune never
  rewrites agent bindings itself.
- Safe migration from a 1.2.0→1.3.0 upgrade: `sync --apply` (import the new records) →
  `bind-skills --apply` (rebind to the new ids **after** import and **before** prune) →
  `sync --apply --prune` → `pull --apply`. Upstream failure, empty payload, truncation or a
  malformed entry makes agenthub refuse to delete anything; `last_sync_count` is unchanged.
- Acceptance mock and tests cover dry-run, success, idempotence, 502 failure, binding guard,
  dangling-id repair, safe migration order and `--prune` rejection on other subcommands;
  `make verify` is 140/140.

## 16. v10 completeness fixes: H1 / H2 / H3 / R3′ (2026-12-23)

- **H1 (P2) migration order**: §15 and `task.md` risk 7 used to put `bind-skills --apply` before
  importing the new records, so highest-version resolution rebound to the old ids and the following
  prune deleted them, leaving agent bindings pointing at 404s. The documented order is now
  `sync --apply` → `bind-skills --apply` → `sync --apply --prune` → `pull --apply`.
- **H2 (P3) dangling bindings**: `bind-skills` now also removes bound ids that no longer exist in
  the catalogue (probed with `GET /api/resources/{id}` when absent from listings), printing
  `removed dangling id <id>`; rerunning it after a prune repairs the binding instead of appending
  new ids next to stale ones.
- **H3 (P3) bind-aware prune guard**: `sync --prune` refuses to prune while an agent binding still
  references a superseded record, so the unsafe H1 order can no longer silently create dangling
  bindings.
- **R3′ (P3) M1 guard fail-closed**: when a non-owner identity's `GET /api/registry-sources`
  lookup is denied (403), `pull` now exits non-zero with an owner-session hint instead of
  returning 0 with an empty listing and only a warning.
