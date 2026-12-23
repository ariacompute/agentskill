#!/usr/bin/env bash
# Register this repository's skills as an agenthub skill registry source, sync
# them into the catalogue, and pull the manuals into an agent's skill directory.
#
# Every subcommand is a dry run unless --apply is given: it prints the requests
# and file writes it would perform, which is what makes the first run against a
# live instance reviewable before it changes anything.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REGISTRY_FILE="$REPO_DIR/registry/skills.json"
SOURCE_FILE="$REPO_DIR/registry/agenthub-source.json"

HUB_URL="${AGENTHUB_URL:-http://localhost:3500}"
NAMESPACE="${AGENTHUB_SKILL_NAMESPACE:-agentskill}"
SOURCE_NAME="${AGENTHUB_SKILL_SOURCE_NAME:-agentskill}"
TARGET_AGENT="${AGENTHUB_SKILL_AGENT:-demo-agent}"
AGENTHUB_CONTAINER="${AGENTHUB_CONTAINER:-agenticops-agenthub-1}"
AGENT_CONTAINER="${AGENT_CONTAINER:-agenticops-agent-cloud-1}"
AGENTHUB_FILES_DIR="${AGENTHUB_FILES_DIR:-/var/lib/agenthub/files}"
APPLY=0
VIA=container
FORCE=0
PRUNE=0
SUBCOMMAND=""
AUTH_HEADER=""
COOKIE_JAR=""
TMP_DIR=""

usage() {
    cat <<'EOF'
Usage: scripts/agenthub-skill-source.sh <install|register|sync|pull|bind-skills> [options]

Subcommands:
  install        copy skills/ into the agenthub container so file:// endpoints resolve
  register       create or update the kind=skill registry source on agenthub
  sync           run one sync of that source, importing the skill records (with --prune,
                 also retire source-owned records absent from the updated upstream payload,
                 after verifying no agent binding would be left dangling)
  pull           fetch each synced skill manual and write it into the agent's skill dir
  bind-skills    print (and with --apply, PUT) an agent record binding the four skills,
                 replacing superseded and dangling ids

Options:
  --apply                 actually perform writes; without it every subcommand is a dry run
  --via container|host    pull destination: the agent container (default) or the host directory
  --force                 overwrite a skill whose local bytes drifted from the manifest
  --prune                 sync: delete stale source-owned catalogue records (refuses if an
                          agent still binds a record that would be deleted);
                          pull: delete skill directories the source no longer lists
  --hub-url URL           agenthub base URL (default $AGENTHUB_URL or http://localhost:3500)
  --namespace NAME        registry namespace for the source and its records (default agentskill)
  --agent NAME            agent resource name bind-skills targets (default demo-agent)
  --container NAME        agent container for --via container (default agenticops-agent-cloud-1)
  -h, --help              show this help

Credentials come from the environment, never from a flag. Email/password wins
when both are present, because a session has the owner bypass that pull and
bind-skills need to see newly synced (restricted) records; an API key never has
that bypass and is only enough for register/sync (or already-public resources):
  AGENTHUB_EMAIL / AGENTHUB_PASSWORD  log in and keep an owner session cookie (preferred)
  AGENTHUB_API_KEY                    an ahk_... key with sources:manage and resources:read;
                                      register/sync fall back to it when login fails

Environment overrides: AGENTHUB_URL, AGENTHUB_SKILL_NAMESPACE, AGENTHUB_SKILL_SOURCE_NAME,
AGENTHUB_SKILL_AGENT, AGENTHUB_CONTAINER, AGENT_CONTAINER, AGENTHUB_FILES_DIR,
AGENT_RSI_SKILLS_DIR, AGENTSKILL_SKILLS_DIR.
AGENT_SKILLS_DIR is a deprecated alias of AGENT_RSI_SKILLS_DIR: it is honoured with a
warning when the new variable is unset, and ignored with a warning when both are set.
EOF
}

die() {
    printf 'error: %s\n' "$*" >&2
    exit 1
}

note() {
    printf '%s\n' "$*"
}

run() {
    if [ "$APPLY" -eq 1 ]; then
        "$@"
    else
        printf '[dry-run] %s\n' "$*"
    fi
}

cleanup() {
    if [ -n "$TMP_DIR" ]; then rm -rf "$TMP_DIR"; fi
    if [ -n "$COOKIE_JAR" ]; then rm -f "$COOKIE_JAR"; fi
}
trap cleanup EXIT

while [ $# -gt 0 ]; do
    case "$1" in
        install|register|sync|pull|bind-skills)
            SUBCOMMAND="$1"
            shift
            ;;
        --apply) APPLY=1; shift ;;
        --force) FORCE=1; shift ;;
        --prune) PRUNE=1; shift ;;
        --via)
            VIA="${2:?--via needs container or host}"
            shift 2
            ;;
        --via=*) VIA="${1#*=}"; shift ;;
        --hub-url)
            HUB_URL="${2:?--hub-url needs a URL}"
            shift 2
            ;;
        --hub-url=*) HUB_URL="${1#*=}"; shift ;;
        --namespace)
            NAMESPACE="${2:?--namespace needs a name}"
            shift 2
            ;;
        --namespace=*) NAMESPACE="${1#*=}"; shift ;;
        --agent)
            TARGET_AGENT="${2:?--agent needs a resource name}"
            shift 2
            ;;
        --agent=*) TARGET_AGENT="${1#*=}"; shift ;;
        --container)
            AGENT_CONTAINER="${2:?--container needs a name}"
            shift 2
            ;;
        --container=*) AGENT_CONTAINER="${1#*=}"; shift ;;
        -h|--help) usage; exit 0 ;;
        *) die "unknown argument: $1 (try --help)" ;;
    esac
done

if [ -z "$SUBCOMMAND" ]; then
    usage
    exit 2
fi
case "$SUBCOMMAND" in
    sync|pull) ;;
    *) [ "$PRUNE" -eq 0 ] || die "--prune is only valid for sync or pull" ;;
esac
case "$VIA" in
    container|host) ;;
    *) die "--via must be container or host, got: $VIA" ;;
esac
HUB_URL="${HUB_URL%/}"
# Normalise the files root so a trailing slash cannot make install and the URL
# guard disagree about the same directory.
while [ "$AGENTHUB_FILES_DIR" != "/" ] && [ "${AGENTHUB_FILES_DIR%/}" != "$AGENTHUB_FILES_DIR" ]; do
    AGENTHUB_FILES_DIR="${AGENTHUB_FILES_DIR%/}"
done

# Argument parsing is done: warn only for a real subcommand so --help and usage
# errors keep stderr clean.
# AGENT_SKILLS_DIR was renamed to AGENT_RSI_SKILLS_DIR. Honour the old name when
# the new one is absent, but always warn: silent ignoring would send pull to the
# default directory while the operator believed it was configured.
if [ -n "${AGENT_SKILLS_DIR:-}" ]; then
    if [ -n "${AGENT_RSI_SKILLS_DIR:-}" ]; then
        printf 'warning: AGENT_SKILLS_DIR is deprecated and ignored because AGENT_RSI_SKILLS_DIR is set\n' >&2
    else
        printf 'warning: AGENT_SKILLS_DIR is deprecated; use AGENT_RSI_SKILLS_DIR (honouring its value now)\n' >&2
        AGENT_RSI_SKILLS_DIR="$AGENT_SKILLS_DIR"
    fi
fi
# The same variable the agent container resolves its shared catalog from, so pull
# and the agent can never point at different directories.
CONTAINER_SKILLS_DIR="${AGENT_RSI_SKILLS_DIR:-/app/.aria/skills}"
HOST_SKILLS_DIR="${AGENTSKILL_SKILLS_DIR:-$HOME/.ariacompute/skills}"

last_status=""
last_body=""
api_call() {
    local method="$1" path="$2" data="${3:-}"
    local args=(--silent --show-error --request "$method" "$HUB_URL$path" --write-out $'\n%{http_code}')
    if [ -n "$AUTH_HEADER" ]; then args+=(--header "$AUTH_HEADER"); fi
    if [ -n "$COOKIE_JAR" ]; then args+=(--cookie "$COOKIE_JAR" --cookie-jar "$COOKIE_JAR"); fi
    if [ -n "$data" ]; then args+=(--header 'Content-Type: application/json' --data "$data"); fi
    local out
    out=$(curl "${args[@]}") || die "request failed: $method $path"
    last_status="${out##*$'\n'}"
    last_body="${out%$'\n'*}"
}

ensure_auth() {
    if [ -n "$AUTH_HEADER" ] || [ -n "$COOKIE_JAR" ]; then
        return 0
    fi
    # Prefer an owner session when email/password are available. A new record
    # synced from a registry source starts restricted, and an API key resolves
    # with IsOwner=false, so pull/bind-skills cannot see it without a grant.
    # Login keeps a session cookie whose owner bypass does see it. Fall back to
    # the key only when no email/password were supplied (register/sync, or an
    # already-public/granted catalogue).
    if [ -n "${AGENTHUB_EMAIL:-}" ] || [ -n "${AGENTHUB_PASSWORD:-}" ]; then
        [ -n "${AGENTHUB_EMAIL:-}" ] || die "AGENTHUB_PASSWORD is set but AGENTHUB_EMAIL is empty"
        [ -n "${AGENTHUB_PASSWORD:-}" ] || die "AGENTHUB_EMAIL is set but AGENTHUB_PASSWORD is empty"
        COOKIE_JAR="$(mktemp)"
        local body
        body=$(python3 - "$AGENTHUB_EMAIL" "$AGENTHUB_PASSWORD" <<'PY'
import json, sys
print(json.dumps({"email": sys.argv[1], "password": sys.argv[2]}))
PY
)
        api_call POST /api/auth/login "$body"
        if [ "$last_status" = "200" ]; then
            return 0
        fi
        local login_error="HTTP $last_status $last_body"
        rm -f "$COOKIE_JAR"
        COOKIE_JAR=""
        # register/sync can still finish with the API key when the owner login
        # is rejected (expired/wrong password alongside a key in CI). pull and
        # bind-skills keep failing: an API key cannot see restricted records.
        case "$SUBCOMMAND" in
            register|sync)
                if [ -n "${AGENTHUB_API_KEY:-}" ]; then
                    printf 'warning: login failed: %s; falling back to AGENTHUB_API_KEY for %s\n' \
                        "$login_error" "$SUBCOMMAND" >&2
                    AUTH_HEADER="Authorization: Bearer $AGENTHUB_API_KEY"
                    return 0
                fi
                ;;
        esac
        die "login failed: $login_error"
    fi
    [ -n "${AGENTHUB_API_KEY:-}" ] || die "set AGENTHUB_EMAIL and AGENTHUB_PASSWORD (preferred), or AGENTHUB_API_KEY"
    AUTH_HEADER="Authorization: Bearer $AGENTHUB_API_KEY"
}

require_ok() {
    local what="$1"
    [ "$last_status" = "200" ] || die "$what: HTTP $last_status $last_body"
}

# resource_list_page appends "name<TAB>id<TAB>version" rows from one response
# file to $1 and prints the total number of matching records.
resource_list_page() {
    python3 - "$1" "$2" <<'PY'
import json, sys
dest, page = sys.argv[1], sys.argv[2]
body = json.load(open(page, encoding="utf-8"))
with open(dest, "a", encoding="utf-8") as fh:
    for r in body.get("resources") or []:
        fh.write("\t".join([
            str(r.get("name", "")),
            str(r.get("id", "")),
            str(r.get("version", "")),
        ]) + "\n")
print(int(body.get("total") or len(body.get("resources") or [])))
PY
}

list_resources() {
    local dest="$1" query="$2" offset=0 total=1
    : >"$dest"
    while [ "$offset" -lt "$total" ]; do
        api_call GET "/api/resources?${query}&limit=100&offset=$offset"
        require_ok "list resources"
        printf '%s' "$last_body" >"$dest.page.json"
        total=$(resource_list_page "$dest" "$dest.page.json")
        offset=$((offset + 100))
    done
    rm -f "$dest.page.json"
}

# agenthub deduplicates records on (namespace, name, version), so a version
# increment leaves both the old and the new record in the catalogue, ordered by
# random-looking ID. Resolve each name to its highest semantic version instead
# of letting listing order pick one at random (G1). Prints one line per ignored
# superseded record; writes the selected name<TAB>id<TAB>version rows to $dest.
select_latest_records() {
    local src="$1" dest="$2" log="$3"
    python3 - "$src" "$dest" >"$log" <<'PY'
import re, sys
src, dest = sys.argv[1], sys.argv[2]

def version_key(version):
    m = re.fullmatch(r"v?(\d+)(?:\.(\d+))?(?:\.(\d+))?(?:-([0-9A-Za-z.-]+))?", str(version or "").strip())
    if not m:
        return (-1, 0, 0, 0, "", str(version or ""))
    nums = tuple(int(p or 0) for p in m.groups()[:3])
    pre = m.group(4)
    return nums + (0 if pre else 1, pre or "", "")

rows = []
with open(src, encoding="utf-8") as fh:
    for line in fh:
        parts = line.rstrip("\n").split("\t")
        if len(parts) >= 3 and parts[0] and parts[1]:
            rows.append((parts[0], parts[1], parts[2]))

best = {}
for name, rid, version in rows:
    key = version_key(version)
    cur = best.get(name)
    if cur is None or key > cur[0] or (key == cur[0] and rid < cur[1]):
        best[name] = (key, rid, version)

with open(dest, "w", encoding="utf-8") as fh:
    for name in sorted(best):
        _, rid, version = best[name]
        fh.write("%s\t%s\t%s\n" % (name, rid, version))

ignored = set()
for name, rid, version in rows:
    _, br, bv = best[name]
    if rid != br:
        ignored.add("ignore superseded record %s v%s (id %s); using v%s (id %s)" % (
            name, version, rid, bv, br))
for line in sorted(ignored):
    print(line)
PY
    while IFS= read -r line; do
        [ -n "$line" ] && note "$line"
    done <"$log"
}

# install/register/sync check the full file:// prefix against AGENTHUB_FILES_DIR
# because they publish endpoints that install will fill. pull/bind-skills never
# touch that install-only directory: they only query the catalogue by namespace,
# so they check the payload URL's namespace segment instead (R1).
check_payload_url_consistency() {
    local mode="${1:-full}"
    [ -f "$REGISTRY_FILE" ] || die "missing $REGISTRY_FILE"
    local expected="file://${AGENTHUB_FILES_DIR%/}/$NAMESPACE/skills/"
    local bad
    bad=$(python3 - "$REGISTRY_FILE" "$expected" "$NAMESPACE" "$mode" <<'PY'
import json, sys
path, expected, namespace, mode = sys.argv[1:5]
skills = json.load(open(path, encoding="utf-8")).get("skills") or []
bad = []
for s in skills:
    url = str(s.get("url", ""))
    if mode == "namespace":
        parts = url.rstrip("/").split("/")
        ns = parts[-3] if len(parts) >= 4 and parts[-2] == "skills" else ""
        if not url.startswith("file://") or ns != namespace or parts[-1] != str(s.get("name", "")):
            bad.append(str(s.get("name", "?")))
    elif not url.startswith(expected):
        bad.append(str(s.get("name", "?")))
print(",".join(bad))
PY
) || die "cannot parse $REGISTRY_FILE"
    if [ -n "$bad" ]; then
        if [ "$mode" = "namespace" ]; then
            die "registry/skills.json url(s) for [$bad] do not target namespace '$NAMESPACE'; align --namespace/AGENTHUB_SKILL_NAMESPACE with the payload or update the payload urls"
        fi
        die "registry/skills.json url(s) for [$bad] do not start with '$expected'; the payload endpoints point at a different directory from the one install populates, so /manual would 404. Align AGENTHUB_FILES_DIR / --namespace with the payload, or update the payload urls."
    fi
}

cmd_install() {
    local dest="$AGENTHUB_FILES_DIR/$NAMESPACE/skills"
    [ -d "$REPO_DIR/skills" ] || die "no skills/ directory in $REPO_DIR"
    check_payload_url_consistency
    run docker exec "$AGENTHUB_CONTAINER" mkdir -p "$dest"
    run docker cp "$REPO_DIR/skills/." "$AGENTHUB_CONTAINER:$dest/"
    note "installs $(find "$REPO_DIR/skills" -mindepth 2 -maxdepth 2 -name SKILL.md | wc -l | tr -d ' ') manuals into $AGENTHUB_CONTAINER:$dest"
}

cmd_register() {
    [ -f "$SOURCE_FILE" ] || die "missing $SOURCE_FILE"
    check_payload_url_consistency
    local payload
    payload=$(python3 - "$SOURCE_FILE" "$NAMESPACE" "$SOURCE_NAME" <<'PY'
import json, sys
path, namespace, name = sys.argv[1:4]
with open(path, encoding="utf-8") as fh:
    src = json.load(fh)
src["namespace"] = namespace
src["name"] = name
print(json.dumps(src, ensure_ascii=False))
PY
)
    ensure_auth
    api_call GET "/api/registry-sources?namespace=$NAMESPACE"
    require_ok "list registry sources"
    local id
    id=$(printf '%s' "$last_body" | python3 -c '
import json, sys
namespace, name = sys.argv[1], sys.argv[2]
for s in json.load(sys.stdin).get("sources") or []:
    if s.get("namespace") == namespace and s.get("name") == name:
        print(s.get("id", ""))
        break
' "$NAMESPACE" "$SOURCE_NAME")

    if [ -n "$id" ]; then
        note "source $NAMESPACE/$SOURCE_NAME exists as $id; PUT replaces it"
        if [ "$APPLY" -eq 1 ]; then
            api_call PUT "/api/registry-sources/$id" "$payload"
            require_ok "update registry source"
            note "updated via $HUB_URL/api/registry-sources/$id"
        else
            printf '[dry-run] PUT %s/api/registry-sources/%s\n%s\n' "$HUB_URL" "$id" "$payload"
        fi
        return
    fi

    note "source $NAMESPACE/$SOURCE_NAME does not exist; POST creates it"
    if [ "$APPLY" -eq 1 ]; then
        api_call POST /api/registry-sources "$payload"
        [ "$last_status" = "201" ] || die "create registry source: HTTP $last_status $last_body"
        note "created via $HUB_URL/api/registry-sources"
    else
        printf '[dry-run] POST %s/api/registry-sources\n%s\n' "$HUB_URL" "$payload"
    fi
}

find_source_id() {
    api_call GET "/api/registry-sources?namespace=$NAMESPACE"
    require_ok "list registry sources"
    printf '%s' "$last_body" | python3 -c '
import json, sys
namespace, name = sys.argv[1], sys.argv[2]
for s in json.load(sys.stdin).get("sources") or []:
    if s.get("namespace") == namespace and s.get("name") == name:
        print(s.get("id", ""))
        break
' "$NAMESPACE" "$SOURCE_NAME"
}

# Prune never rewrites agent bindings, so deleting a record whose
# (namespace, name, version) is absent from the upstream payload while an agent
# still binds its id would leave a dangling 404 reference (H3). Compare every
# agent's bindings against the payload keys before calling prune (dry-run
# included), so the operator can import and rebind first rather than silently
# breaking the agent. Basing this on the payload (not on today's highest
# version in the catalogue) also catches the unsafe "rebind before import"
# order, where only old-version records exist in the catalogue yet.
check_prune_bindings() {
    local all="$TMP_DIR/prune-skills.tsv"
    local agents="$TMP_DIR/prune-agents.tsv" bindings="$TMP_DIR/prune-bindings.jsonl"
    list_resources "$all" "kind=skill&namespace=$NAMESPACE"

    list_resources "$agents" "kind=agent"
    : >"$bindings"
    local name agent_id
    while IFS=$'\t' read -r name agent_id _; do
        [ -n "$agent_id" ] || continue
        api_call GET "/api/resources/$agent_id"
        require_ok "read agent $name"
        printf '%s\n' "$last_body" >>"$bindings"
    done <"$agents"

    python3 - "$all" "$bindings" "$COOKIE_JAR" "$NAMESPACE" "$REGISTRY_FILE" <<'PY'
import json, sys
all_path, bindings_path, cookie, namespace, registry_path = sys.argv[1:6]
payload = json.load(open(registry_path, encoding="utf-8"))
keep = {(s.get("name", ""), str(s.get("version", ""))) for s in payload.get("skills") or []}
visible = {}
with open(all_path, encoding="utf-8") as fh:
    for line in fh:
        parts = line.rstrip("\n").split("\t")
        if len(parts) >= 3 and parts[0] and parts[1]:
            visible[parts[1]] = (parts[0], parts[2])
doomed = {rid for rid, key in visible.items() if key not in keep}
at_risk = []
unseen = []
with open(bindings_path, encoding="utf-8") as fh:
    for line in fh:
        line = line.strip()
        if not line:
            continue
        agent = json.loads(line)
        rid_list = ((agent.get("kind_config") or {}).get("agent") or {}).get("skills") or []
        for rid in rid_list:
            if rid in doomed:
                at_risk.append("%s=%s" % (agent.get("name", "?"), rid))
            elif rid not in visible:
                unseen.append("%s=%s" % (agent.get("name", "?"), rid))
# A non-owner identity cannot see restricted records; a bound id it cannot see
# is not proof that prune is safe.
if not cookie and unseen:
    raise SystemExit("cannot verify prune safety: non-owner identity cannot see agent binding(s) %s in namespace %s; rerun with AGENTHUB_EMAIL/AGENTHUB_PASSWORD for an owner session" % (", ".join(unseen), namespace))
if at_risk:
    raise SystemExit("sync --prune refused: agent binding(s) still point at record(s) that prune would delete: %s; run 'sync --apply' to import the new records, then 'bind-skills --apply' to rebind before pruning" % ", ".join(at_risk))
PY
}

cmd_sync() {
    check_payload_url_consistency
    ensure_auth
    local id
    id=$(find_source_id)
    [ -n "$id" ] || die "source $NAMESPACE/$SOURCE_NAME is not registered; run register --apply first"
    if [ "$PRUNE" -eq 1 ]; then
        TMP_DIR="$(mktemp -d)"
        check_prune_bindings
    fi
    if [ "$APPLY" -ne 1 ]; then
        note "[dry-run] POST $HUB_URL/api/registry-sources/$id/sync"
        note "would import the records listed in $REGISTRY_FILE"
        if [ "$PRUNE" -eq 1 ]; then
            note "[dry-run] POST $HUB_URL/api/registry-sources/$id/prune"
            note "would retire source-owned records absent from $REGISTRY_FILE"
        fi
        return
    fi
    api_call POST "/api/registry-sources/$id/sync"
    require_ok "sync registry source"
    printf '%s' "$last_body" | python3 -c '
import json, sys
r = json.load(sys.stdin)
print("sync status=%s imported=%s updated=%s skipped=%s total=%s" % (
    r.get("status"), r.get("imported"), r.get("updated"), r.get("skipped"), r.get("total")))
'
    if [ "$PRUNE" -eq 1 ]; then
        # Prune is a second, explicit request: the upstream payload is re-read by
        # agenthub, and a failed/empty/truncated answer aborts before deleting.
        api_call POST "/api/registry-sources/$id/prune"
        require_ok "prune registry source"
        printf '%s' "$last_body" | python3 -c '
import json, sys
r = json.load(sys.stdin)
print("pruned %s record(s)" % r.get("deleted", 0))
for rid in r.get("deleted_ids") or []:
    print("  deleted %s" % rid)
'
    fi
}

# read_manifest prints the pull manifest at the destination, or nothing.
read_manifest() {
    if [ "$VIA" = container ]; then
        docker exec "$AGENT_CONTAINER" sh -c "cat '$CONTAINER_SKILLS_DIR/.agenthub-skills.json' 2>/dev/null" 2>/dev/null || true
    else
        cat "$HOST_SKILLS_DIR/.agenthub-skills.json" 2>/dev/null || true
    fi
}

skill_file_exists() {
    local name="$1"
    if [ "$VIA" = container ]; then
        docker exec "$AGENT_CONTAINER" test -f "$CONTAINER_SKILLS_DIR/$name/SKILL.md" >/dev/null 2>&1
    else
        [ -f "$HOST_SKILLS_DIR/$name/SKILL.md" ]
    fi
}

skill_file_sha() {
    local name="$1"
    if [ "$VIA" = container ]; then
        docker exec "$AGENT_CONTAINER" sha256sum "$CONTAINER_SKILLS_DIR/$name/SKILL.md" 2>/dev/null | awk '{print $1}'
    else
        sha256sum "$HOST_SKILLS_DIR/$name/SKILL.md" 2>/dev/null | awk '{print $1}'
    fi
}

# An empty approved listing has three distinct causes: (a) visible records exist
# but none are approved (curation), (b) an owner session sees no records at all
# (they were curated/deleted, so last_sync_count is stale), or (c) a non-owner
# identity cannot see restricted records. Only (c) needs the registry source's
# last_sync_count; checking it unconditionally required sources:manage (beyond
# pull's documented resources:read) and false-alarmed after curation (R2/R3).
# If that lookup is denied, fail closed: an empty listing must never equal
# success for an identity that cannot confirm the source state (R3').
check_empty_listing() {
    local all_listing="$1"
    if [ -s "$all_listing" ]; then
        note "warning: no approved skill records in namespace $NAMESPACE; visible skill record(s) are not approved (or were curated)"
        return 0
    fi
    if [ -n "$COOKIE_JAR" ] && [ -z "$AUTH_HEADER" ]; then
        note "warning: owner session sees no skill records in namespace $NAMESPACE; previously synced records may have been curated/deleted (last_sync_count is not reset on deletion)"
        return 0
    fi
    api_call GET "/api/registry-sources?namespace=$NAMESPACE"
    if [ "$last_status" != "200" ]; then
        die "cannot inspect registry source $NAMESPACE/$SOURCE_NAME to verify an empty listing (HTTP $last_status); a resources:read-only identity cannot confirm whether synced skills exist, so rerun pull with AGENTHUB_EMAIL/AGENTHUB_PASSWORD for an owner session instead of treating an empty listing as success"
    fi
    local count
    count=$(printf '%s' "$last_body" | python3 -c '
import json, sys
ns, name = sys.argv[1], sys.argv[2]
try:
    body = json.load(sys.stdin)
except Exception:
    body = {}
for s in body.get("sources") or []:
    if s.get("namespace") == ns and s.get("name") == name:
        print(int(s.get("last_sync_count") or 0))
        break
' "$NAMESPACE" "$SOURCE_NAME")
    if [ -n "$count" ] && [ "$count" -gt 0 ]; then
        die "registry source $NAMESPACE/$SOURCE_NAME reports last_sync_count=$count but the approved skill listing is empty; the current credentials cannot see those records (an API key has IsOwner=false and cannot see restricted records) or none are approved. Check credentials/authorization; use AGENTHUB_EMAIL/AGENTHUB_PASSWORD for an owner session."
    fi
}

cmd_pull() {
    check_payload_url_consistency namespace
    ensure_auth
    TMP_DIR="$(mktemp -d)"
    local listing="$TMP_DIR/upstream.tsv" selected="$TMP_DIR/selected.tsv" plan="$TMP_DIR/plan.tsv"
    mkdir -p "$TMP_DIR/downloads" "$TMP_DIR/out"

    list_resources "$listing" "kind=skill&namespace=$NAMESPACE&status=approved"
    if [ ! -s "$listing" ]; then
        local all_listing="$TMP_DIR/all.tsv"
        list_resources "$all_listing" "kind=skill&namespace=$NAMESPACE"
        check_empty_listing "$all_listing"
        note "no approved skill records in namespace $NAMESPACE; nothing to pull"
        return 0
    fi

    select_latest_records "$listing" "$selected" "$TMP_DIR/ignored.log"
    local records skills
    records=$(wc -l <"$listing" | tr -d ' ')
    skills=$(wc -l <"$selected" | tr -d ' ')
    if [ "$records" -gt "$skills" ]; then
        note "resolved $skills skill(s) from $records approved record(s); older versions were skipped"
    fi

    local manifest="$TMP_DIR/manifest.json"
    read_manifest >"$manifest"
    if [ ! -s "$manifest" ]; then printf '{}' >"$manifest"; fi

    local name id version checked=0
    while IFS=$'\t' read -r name id version; do
        if [ -z "$name" ] || [ -z "$id" ]; then continue; fi
        if ! [[ "$name" =~ ^[a-z0-9][a-z0-9-]*$ ]]; then
            note "skip $name: not a safe slug"
            continue
        fi
        checked=$((checked + 1))
        api_call GET "/api/resources/$id/manual"
        if [ "$last_status" != "200" ]; then
            note "skip $name: manual HTTP $last_status"
            continue
        fi
        printf '%s' "$last_body" >"$TMP_DIR/manual.json"
        local sha
        if ! sha=$(python3 - "$TMP_DIR/downloads" "$name" "$TMP_DIR/manual.json" <<'PY'
import hashlib, json, os, re, sys
outdir, name, path = sys.argv[1:4]
body = json.load(open(path, encoding="utf-8"))
content = body.get("content") or ""
raw = content.encode("utf-8")
if len(raw) > 256 << 10:
    raise SystemExit("manual exceeds 256 KiB")

def parse_front_matter(text):
    """Return (fields, body) for YAML front matter, or (None, text)."""
    if not text.startswith("---\n"):
        return None, text
    lines = text.splitlines(keepends=True)
    end = next((i for i in range(1, len(lines))
                if lines[i].rstrip("\r\n") == "---"), None)
    if end is None:
        raise SystemExit("manual front matter is unclosed (missing closing ---)")
    fields = {}
    for line in lines[1:end]:
        m = re.fullmatch(r"([A-Za-z_][A-Za-z0-9_-]*): ?(.*)", line.rstrip("\r\n"))
        if not m:
            raise SystemExit("manual front matter is malformed (expected 'key: value' lines)")
        key, val = m.group(1), m.group(2)
        if val.startswith('"'):
            try:
                val = json.loads(val)
            except Exception:
                raise SystemExit("manual front matter is malformed (bad quoted %s)" % key)
        elif val.startswith("'"):
            if not val.endswith("'") or len(val) < 2:
                raise SystemExit("manual front matter is malformed (bad quoted %s)" % key)
            val = val[1:-1].replace("''", "'")
        elif ": " in val or val.endswith(":") or " #" in val or val != val.strip():
            raise SystemExit("manual front matter is malformed (unquoted %s contains YAML delimiter)" % key)
        fields[key] = val
    return fields, "".join(lines[end + 1:]).lstrip("\n")

def version_at_least(record_version, minimum):
    try:
        parts = [int(p) for p in str(record_version or "").split(".")[:3]]
        return tuple(parts + [0] * (3 - len(parts))) >= minimum
    except ValueError:
        return False

fields, visible = parse_front_matter(content)
if fields is not None:
    missing = {"name", "description"} - set(fields)
    extra = set(fields) - {"name", "description"}
    if missing:
        raise SystemExit("manual front matter is malformed (expected name/description) - missing %s" % ", ".join(sorted(missing)))
    if extra:
        raise SystemExit("manual front matter is malformed (unexpected key(s): %s; expected exactly name/description)" % ", ".join(sorted(extra)))
    if fields.get("name") != name:
        raise SystemExit("manual front matter name %r does not match %r" % (fields.get("name"), name))
    if not fields.get("description"):
        raise SystemExit("manual front matter is malformed (expected name/description)")
elif version_at_least(body.get("version"), (1, 2, 0)):
    raise SystemExit("manual v%s requires YAML front matter (expected name/description); upgrade the manual or the sync script" % body.get("version"))
else:
    print("warning: manual %s has no YAML front matter (legacy format); v1.2.0+ manuals require name/description" % name, file=sys.stderr)

if not visible.startswith("# "):
    if fields is not None:
        raise SystemExit("manual body after front matter does not start with a markdown title")
    raise SystemExit("manual does not start with a markdown title or YAML front matter")

digest = hashlib.sha256(raw).hexdigest()
if digest != body.get("sha256"):
    raise SystemExit("sha256 mismatch: server claims %s" % body.get("sha256"))
if body.get("bytes") not in (None, len(raw)):
    raise SystemExit("byte count mismatch: server claims %s" % body.get("bytes"))
target = os.path.join(outdir, name)
os.makedirs(target, exist_ok=True)
with open(os.path.join(target, "SKILL.md"), "w", encoding="utf-8", newline="") as fh:
    fh.write(content)
print(digest)
PY
        ); then
            note "skip $name: response failed validation"
            continue
        fi

        local recorded action
        recorded=$(python3 - "$manifest" "$name" <<'PY'
import json, sys
manifest = json.load(open(sys.argv[1], encoding="utf-8")) or {}
print((manifest.get(sys.argv[2]) or {}).get("sha256", ""))
PY
)
        if ! skill_file_exists "$name"; then
            action="create"
        else
            local actual
            actual=$(skill_file_sha "$name" || true)
            # The manifest decides ownership. An existing directory it never
            # recorded is not ours to adopt, even when its bytes happen to match
            # upstream: skip it and require --force. Testing the manifest first
            # is what makes this branch reachable; with --force the directory is
            # adopted into the manifest via "update".
            if [ -z "$recorded" ] && [ "$FORCE" -ne 1 ]; then
                action="skip-unrecorded"
            elif [ -n "$actual" ] && [ "$actual" = "$sha" ] && [ "$actual" = "$recorded" ]; then
                action="skip-unchanged"
            elif [ -n "$actual" ] && [ "$actual" != "$recorded" ] && [ "$FORCE" -ne 1 ]; then
                action="skip-drift"
            else
                action="update"
            fi
        fi
        printf '%s\t%s\t%s\t%s\n' "$name" "$id" "$sha" "$action" >>"$plan"
    done <"$selected"

    if [ ! -s "$plan" ]; then
        note "nothing pulled: all $checked approved manual(s) failed validation; if the manuals start with YAML front matter, upgrade this script to v1.2.0+ (manuals and script must be upgraded together)"
        return 1
    fi

    local writes=0
    while IFS=$'\t' read -r name id sha action; do
        case "$action" in
            create|update)
                writes=$((writes + 1))
                note "$action $name ($sha)"
                ;;
            skip-drift) note "skip $name: local bytes differ from the manifest; use --force to overwrite" ;;
            skip-unrecorded) note "skip $name: an unrecorded directory already exists; use --force to overwrite" ;;
            skip-unchanged) note "skip $name: already up to date" ;;
        esac
    done <"$plan"

    # Decide the next manifest and what prune would remove in one pass: the
    # manifest records what was written, so a later run can tell a stale copy
    # from one somebody edited by hand.
    python3 - "$TMP_DIR" "$PRUNE" <<'PY'
import json, os, sys
tmp, prune = sys.argv[1], sys.argv[2] == "1"
manifest = json.load(open(os.path.join(tmp, "manifest.json"), encoding="utf-8")) or {}
upstream = set()
with open(os.path.join(tmp, "plan.tsv"), encoding="utf-8") as fh:
    for line in fh:
        name, resource_id, sha, action = line.rstrip("\n").split("\t")
        upstream.add(name)
        if action in ("create", "update"):
            manifest[name] = {"resource_id": resource_id, "sha256": sha}
stale = sorted(name for name in manifest if name not in upstream) if prune else []
for name in stale:
    del manifest[name]
json.dump(manifest, open(os.path.join(tmp, "manifest.new.json"), "w", encoding="utf-8"),
          ensure_ascii=False, indent=2, sort_keys=True)
with open(os.path.join(tmp, "prune.names"), "w", encoding="utf-8") as fh:
    for name in stale:
        fh.write(name + "\n")
PY

    local stale=0
    if [ -s "$TMP_DIR/prune.names" ]; then
        stale=$(wc -l <"$TMP_DIR/prune.names" | tr -d ' ')
        while IFS= read -r name; do
            note "prune $name"
        done <"$TMP_DIR/prune.names"
    fi

    if [ "$APPLY" -ne 1 ]; then
        note "[dry-run] would write $writes skill(s) and prune $stale via $VIA"
        return 0
    fi

    if [ "$writes" -gt 0 ]; then
        while IFS=$'\t' read -r name _ _ action; do
            case "$action" in
                create|update)
                    mkdir -p "$TMP_DIR/out/$name"
                    cp "$TMP_DIR/downloads/$name/SKILL.md" "$TMP_DIR/out/$name/SKILL.md"
                    ;;
            esac
        done <"$plan"
        cp "$TMP_DIR/manifest.new.json" "$TMP_DIR/out/.agenthub-skills.json"

        if [ "$VIA" = container ]; then
            docker cp "$TMP_DIR/out/." "$AGENT_CONTAINER:$CONTAINER_SKILLS_DIR/" \
                || die "docker cp failed; is $AGENT_CONTAINER running?"
            while IFS=$'\t' read -r name _ _ action; do
                case "$action" in
                    create|update)
                        # docker cp preserves the host uid (often 1000) while the
                        # agent container runs as a different uid (10001 here); the
                        # container user cannot chmod files it does not own, so set
                        # the modes as root inside the container.
                        docker exec -u root "$AGENT_CONTAINER" chmod 0755 "$CONTAINER_SKILLS_DIR/$name"
                        docker exec -u root "$AGENT_CONTAINER" chmod 0644 "$CONTAINER_SKILLS_DIR/$name/SKILL.md"
                        ;;
                esac
            done <"$plan"
            docker exec -u root "$AGENT_CONTAINER" chmod 0644 "$CONTAINER_SKILLS_DIR/.agenthub-skills.json"
        else
            while IFS=$'\t' read -r name _ _ action; do
                case "$action" in
                    create|update)
                        install -d -m 0755 "$HOST_SKILLS_DIR/$name" \
                            || die "cannot create $HOST_SKILLS_DIR/$name; check permissions or use --via container"
                        install -m 0644 "$TMP_DIR/out/$name/SKILL.md" "$HOST_SKILLS_DIR/$name/SKILL.md" \
                            || die "cannot write $HOST_SKILLS_DIR/$name/SKILL.md; check permissions or use --via container"
                        ;;
                esac
            done <"$plan"
            install -m 0644 "$TMP_DIR/manifest.new.json" "$HOST_SKILLS_DIR/.agenthub-skills.json" \
                || die "cannot write the manifest into $HOST_SKILLS_DIR"
        fi
    elif [ "$stale" -gt 0 ]; then
        if [ "$VIA" = container ]; then
            docker cp "$TMP_DIR/manifest.new.json" "$AGENT_CONTAINER:$CONTAINER_SKILLS_DIR/.agenthub-skills.json" \
                || die "docker cp failed; is $AGENT_CONTAINER running?"
            docker exec -u root "$AGENT_CONTAINER" chmod 0644 "$CONTAINER_SKILLS_DIR/.agenthub-skills.json"
        else
            install -m 0644 "$TMP_DIR/manifest.new.json" "$HOST_SKILLS_DIR/.agenthub-skills.json" \
                || die "cannot write the manifest into $HOST_SKILLS_DIR"
        fi
    else
        note "no skill changed; manifest left untouched"
    fi

    if [ "$stale" -gt 0 ]; then
        while IFS= read -r name; do
            if [[ "$name" =~ ^[a-z0-9][a-z0-9-]*$ ]]; then
                if [ "$VIA" = container ]; then
                    docker exec "$AGENT_CONTAINER" rm -rf "$CONTAINER_SKILLS_DIR/$name"
                else
                    rm -rf "$HOST_SKILLS_DIR/$name"
                fi
            fi
        done <"$TMP_DIR/prune.names"
    fi

    if [ "$VIA" = container ]; then
        note "pulled $writes skill(s) into $AGENT_CONTAINER:$CONTAINER_SKILLS_DIR"
    else
        note "pulled $writes skill(s) into $HOST_SKILLS_DIR"
    fi
}

cmd_bind() {
    check_payload_url_consistency namespace
    ensure_auth
    TMP_DIR="$(mktemp -d)"
    local skills="$TMP_DIR/skills.tsv" selected="$TMP_DIR/selected.tsv" all_skills="$TMP_DIR/all-skills.tsv"
    list_resources "$skills" "kind=skill&namespace=$NAMESPACE&status=approved"
    select_latest_records "$skills" "$selected" "$TMP_DIR/ignored.log"
    # All visible skills (not just this namespace/approved) are candidates for
    # detecting ids that no longer exist at all (H2).
    list_resources "$all_skills" "kind=skill"

    local agents="$TMP_DIR/agents.tsv" agent_id=""
    list_resources "$agents" "kind=agent"
    agent_id=$(awk -F'\t' -v want="$TARGET_AGENT" '$1 == want { print $2; exit }' "$agents")
    if [ -z "$agent_id" ]; then
        note "available agent resource names (use one with --agent):" >&2
        cut -f1 "$agents" | sed '/^$/d' | sed 's/^/  - /' >&2
        die "agent $TARGET_AGENT not found; pass --agent with the resource name"
    fi

    api_call GET "/api/resources/$agent_id"
    require_ok "read agent $TARGET_AGENT"
    printf '%s' "$last_body" >"$TMP_DIR/agent.json"

    local context="$TMP_DIR/bind-context.json" unknown="$TMP_DIR/bind-unknown.ids"
    local confirmed="$TMP_DIR/bind-confirmed.ids" payload="$TMP_DIR/agent.bound.json"
    python3 - "$skills" "$selected" "$all_skills" "$TMP_DIR/agent.json" "$REGISTRY_FILE" "$context" "$unknown" <<'PY'
import json, sys
skills_path, selected_path, all_path, agent_path, registry_path, ctx_path, unknown_path = sys.argv[1:8]
wanted = [s["name"] for s in json.load(open(registry_path, encoding="utf-8"))["skills"]]
by_name = {}
with open(selected_path, encoding="utf-8") as fh:
    for line in fh:
        parts = line.rstrip("\n").split("\t")
        if len(parts) >= 2:
            by_name[parts[0]] = parts[1]
superseded = set()
with open(skills_path, encoding="utf-8") as fh:
    for line in fh:
        parts = line.rstrip("\n").split("\t")
        if len(parts) >= 2 and parts[0] in by_name and parts[1] != by_name[parts[0]]:
            superseded.add(parts[1])
existing = set()
with open(all_path, encoding="utf-8") as fh:
    for line in fh:
        parts = line.rstrip("\n").split("\t")
        if len(parts) >= 2 and parts[1]:
            existing.add(parts[1])
missing = [name for name in wanted if name not in by_name]
if missing:
    raise SystemExit("skills not synced yet: " + ", ".join(missing))
agent = json.load(open(agent_path, encoding="utf-8"))
bound = ((agent.get("kind_config") or {}).get("agent") or {}).get("skills") or []
json.dump({"agent": agent, "bound": bound, "superseded": sorted(superseded),
           "existing": sorted(existing), "by_name": by_name, "wanted": wanted},
          open(ctx_path, "w", encoding="utf-8"), ensure_ascii=False)
with open(unknown_path, "w", encoding="utf-8") as fh:
    for rid in dict.fromkeys(rid for rid in bound if rid not in superseded and rid not in existing):
        fh.write(rid + "\n")
PY
    # A bound id absent from the listing may still exist elsewhere (different
    # namespace or visibility). Probe it before treating it as dangling (H2).
    : >"$confirmed"
    if [ -s "$unknown" ]; then
        while IFS= read -r rid; do
            [ -n "$rid" ] || continue
            api_call GET "/api/resources/$rid"
            if [ "$last_status" = "200" ]; then
                printf '%s\n' "$rid" >>"$confirmed"
            elif [ "$last_status" != "404" ]; then
                die "check bound resource $rid: HTTP $last_status $last_body"
            fi
        done <"$unknown"
    fi
    python3 - "$context" "$confirmed" "$payload" <<'PY'
import json, sys
ctx = json.load(open(sys.argv[1], encoding="utf-8"))
confirmed = {line.strip() for line in open(sys.argv[2], encoding="utf-8") if line.strip()}
superseded = set(ctx["superseded"])
existing = set(ctx["existing"]) | confirmed
dangling = [rid for rid in ctx["bound"] if rid not in existing and rid not in superseded]
for rid in dict.fromkeys(dangling):
    print("removed dangling id %s" % rid)
bound = [rid for rid in ctx["bound"] if rid not in superseded and rid not in dangling]
for name in ctx["wanted"]:
    rid = ctx["by_name"][name]
    if rid not in bound:
        bound.append(rid)
agent = ctx["agent"]
cfg = agent.get("kind_config") or {}
agent_cfg = cfg.get("agent") or {}
agent_cfg["skills"] = bound
cfg["agent"] = agent_cfg
agent["kind_config"] = cfg
json.dump(agent, open(sys.argv[3], "w", encoding="utf-8"), ensure_ascii=False, indent=2)
print("agent=%s binds=%s" % (agent.get("name"), ",".join(ctx["wanted"])))
PY

    note "PUT $HUB_URL/api/resources/$agent_id"
    note "$(cat "$payload")"
    if [ "$APPLY" -ne 1 ]; then
        note "[dry-run] payload printed above; re-run with --apply to PUT it"
        return 0
    fi
    api_call PUT "/api/resources/$agent_id" "$(cat "$payload")"
    require_ok "bind skills to agent"
    note "agent $TARGET_AGENT updated"
}

case "$SUBCOMMAND" in
    install) cmd_install ;;
    register) cmd_register ;;
    sync) cmd_sync ;;
    pull) cmd_pull ;;
    bind-skills) cmd_bind ;;
    *) die "unknown subcommand: $SUBCOMMAND" ;;
esac
