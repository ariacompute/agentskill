#!/usr/bin/env bash
# Self-contained acceptance suite for agentskill. No docker and no live agenthub
# are needed: a local mock serves the endpoints the sync script calls, and pull
# runs against a host directory selected with --via host.
set -euo pipefail

# The mock is reached over loopback. A 127.* no_proxy entry is not understood
# by curl, so make every request in this suite bypass any ambient proxy.
export no_proxy='*' NO_PROXY='*'

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/scripts/agenthub-skill-source.sh"
TMP="$(mktemp -d)"
SERVER_PID=""
HUB=""
DEST="$TMP/dest"
OWNER_DEST="$TMP/owner-dest"
pass=0
fail=0

ok()  { printf 'ok   %s\n' "$1"; pass=$((pass + 1)); }
bad() { printf 'FAIL %s\n' "$1"; fail=$((fail + 1)); }
expect_contains() {
    if grep -qF -- "$2" "$1"; then ok "$3"; else bad "$3 (missing: $2)"; fi
}
expect_absent() {
    if grep -qF -- "$2" "$1"; then bad "$3 (unexpected: $2)"; else ok "$3"; fi
}
cleanup() {
    if [ -n "$SERVER_PID" ]; then kill "$SERVER_PID" 2>/dev/null || true; fi
    rm -rf "$TMP"
}
trap cleanup EXIT

run_hub() {
    AGENTHUB_URL="$HUB" AGENTHUB_API_KEY=test-key AGENTSKILL_SKILLS_DIR="$DEST" \
        "$SCRIPT" "$@"
}
run_owner_hub() {
    # Owner path: email/password set alongside a key, so this also proves the
    # login branch takes precedence. Uses an isolated destination.
    AGENTHUB_URL="$HUB" AGENTHUB_API_KEY=test-key \
        AGENTHUB_EMAIL=owner@example.com AGENTHUB_PASSWORD=owner-pass \
        AGENTSKILL_SKILLS_DIR="$OWNER_DEST" \
        "$SCRIPT" "$@"
}
set_state() {
    python3 - "$TMP/state.json" "$@" <<'PY'
import json, sys
path = sys.argv[1]
state = json.load(open(path, encoding="utf-8"))
for item in sys.argv[2:]:
    key, value = item.split("=", 1)
    state[key] = json.loads(value)
json.dump(state, open(path, "w", encoding="utf-8"))
PY
}
set_manual_case() {
    python3 - "$TMP/state.json" "$ROOT/skills/fault-scoping/SKILL.md" "$ROOT/registry/skills.json" "$1" <<'PY'
import json, sys
state_path, manual_path, registry_path, case = sys.argv[1:5]
text = open(manual_path, encoding="utf-8").read()
body = text.split("\n---", 1)[1].lstrip("\n")
name = "fault-scoping"
# D2: derive the description from the payload instead of keeping a third copy.
reg = json.load(open(registry_path, encoding="utf-8"))["skills"]
desc = next(s["description"] for s in reg if s["name"] == name)
if case == "wrong-name":
    content = "---\nname: totally-wrong-name\ndescription: " + desc + "\n---\n\n" + body
elif case == "missing-description":
    content = "---\nname: " + name + "\n---\n\n" + body
elif case == "extra-key":
    content = "---\nname: " + name + "\ndescription: " + desc + "\nversion: 1.3.0\n---\n\n" + body
elif case == "bad-yaml":
    content = "---\nname: " + name + "\ndescription: 定界: 输出结论\n---\n\n" + body
elif case == "unclosed":
    content = "---\nname: " + name + "\ndescription: " + desc + "\n\n" + body
elif case == "dash-title":
    content = "---\n\n" + body
elif case == "legacy":
    content = body
elif case == "all-wrong-name":
    content = None
else:
    raise SystemExit("unknown case: " + case)
st = json.load(open(state_path, encoding="utf-8"))
if case == "all-wrong-name":
    st["manual_overrides"] = {
        s: "---\nname: totally-wrong-name\ndescription: bad\n---\n\n" + body
        for s in ("fault-scoping", "joint-diagnosis", "report-draft", "knowledge-qa")
    }
else:
    st["manual_overrides"] = {name: content}
json.dump(st, open(state_path, "w", encoding="utf-8"))
PY
}
clear_manual_case() {
    python3 - "$TMP/state.json" <<'PY'
import json, sys
path = sys.argv[1]
st = json.load(open(path, encoding="utf-8"))
st.pop("manual_overrides", None)
json.dump(st, open(path, "w", encoding="utf-8"))
PY
}
manifest_has() {
    python3 - "$DEST/.agenthub-skills.json" "$1" <<'PY'
import json, sys
manifest = json.load(open(sys.argv[1], encoding="utf-8")) or {}
raise SystemExit(0 if sys.argv[2] in manifest else 1)
PY
}

# --- AC-1 .. AC-5: offline gates -------------------------------------------
if bash -n "$SCRIPT"; then ok "AC-1 bash -n"; else bad "AC-1 bash -n"; fi
if "$SCRIPT" --help >"$TMP/help" 2>&1; then ok "AC-5 --help"; else bad "AC-5 --help"; fi
if "$SCRIPT" >/dev/null 2>&1; then bad "AC-5 no subcommand"; else ok "AC-5 no subcommand"; fi
if "$SCRIPT" --bogus >/dev/null 2>&1; then bad "AC-5 unknown argument"; else ok "AC-5 unknown argument"; fi

if python3 - "$ROOT" <<'PY'
import json, pathlib, re, sys
root = pathlib.Path(sys.argv[1])
reg = json.loads((root / "registry/skills.json").read_text(encoding="utf-8"))
json.loads((root / "registry/agenthub-source.json").read_text(encoding="utf-8"))
assert len(reg["skills"]) == 4
assert len({s["name"] for s in reg["skills"]}) == 4
expected = ["search_terms", "graph_retrieve", "read_knowledge", "query",
            "neighbors", "path", "check_answerable"]

def front_matter(text, slug):
    """Strict parser for the simple YAML mapping used by SKILL.md front matter."""
    assert text.startswith("---\n"), slug
    lines = text.splitlines(keepends=True)
    end = next((i for i in range(1, len(lines))
                if lines[i].rstrip("\r\n") == "---"), None)
    assert end is not None, slug
    fields = {}
    for line in lines[1:end]:
        m = re.fullmatch(r"([A-Za-z_][A-Za-z0-9_-]*): ?(.*)", line.rstrip("\r\n"))
        assert m, (slug, line)
        key, val = m.group(1), m.group(2)
        if val.startswith('"'):
            val = json.loads(val)
        elif val.startswith("'"):
            assert val.endswith("'") and len(val) >= 2, (slug, line)
            val = val[1:-1].replace("''", "'")
        else:
            # YAML plain scalars cannot contain ": ", end with ":", contain " #",
            # or have leading/trailing whitespace; quoting is required otherwise.
            assert ": " not in val and not val.endswith(":") \
                and " #" not in val and val == val.strip(), (slug, line)
        fields[key] = val
    return fields, "".join(lines[end + 1:]).lstrip("\n")

for s in reg["skills"]:
    package = root / s["package"]
    docs = root / s["docs"]
    assert package.is_dir() and package.name == s["name"], s["name"]
    raw = docs.read_bytes()
    text = raw.decode("utf-8")
    fields, body = front_matter(text, s["name"])
    assert set(fields) == {"name", "description"}, s["name"]
    assert fields.get("name") == s["name"], s["name"]
    assert fields.get("description") == s["description"], s["name"]
    lines = body.splitlines()
    assert re.fullmatch(r"# .+（" + re.escape(s["name"]) + r"）", lines[0]), s["name"]
    steps = [l for l in lines if re.match(r"^\d+\. ", l)]
    assert 8 <= len(steps) <= 10, (s["name"], len(steps))
    assert all(len(l) < 200 for l in steps), s["name"]
    assert len(raw) <= 256 << 10, s["name"]
    assert s["url"].endswith("/skills/" + s["name"]), s["name"]
    assert s["tools"] == expected, s["name"]
    row = next(l for l in lines if l.startswith("| 允许工具 |"))
    assert re.findall(r"`([^`]+)`", row) == expected, s["name"]
    assert text.count("```json") == 1, s["name"]
    assert f"| 版本 | {s['version']} |" in text, s["name"]
    assert "链路追踪" not in text, s["name"]
    assert "completeness=unknown" not in text, s["name"]
    assert "不含步骤数" in text, s["name"]
    # D1: the capability-to-tool mapping table is a canonical 7-row set, not
    # just a header string; bind its tool column to the payload whitelist.
    header = "| 能力 | 工具名（无前缀标准名） |"
    assert header in text, s["name"]
    idx = lines.index(header)
    assert lines[idx + 1] == "| --- | --- |", s["name"]
    mapping = []
    for row in lines[idx + 2:]:
        if not row.startswith("| "):
            break
        cells = [c.strip() for c in row.strip().strip("|").split("|")]
        assert len(cells) == 2, (s["name"], row)
        mapping.append((cells[0], cells[1].strip("`")))
    assert len(mapping) == 7, (s["name"], mapping)
    assert len({cap for cap, _ in mapping}) == 7, s["name"]
    assert [tool for _, tool in mapping] == expected, s["name"]
    # D3: the shared table is the allowed-tool whitelist, used on demand.
    assert "允许工具全集" in text and "按需选用" in text, s["name"]
    assert all(not any(f"`{t}`" in line for t in expected) for line in steps), s["name"]
# D2: registry/skills.json is the single source of truth for description and
# tools; bind the README example copies to it as well.
for readme in ("README.md", "README_cn.md"):
    doc = (root / readme).read_text(encoding="utf-8")
    example = json.loads(re.search(r"```json\n(.*?)\n```", doc, re.S).group(1))
    entry = next(s for s in reg["skills"] if s["name"] == "fault-scoping")
    for key in ("name", "description", "version", "tools"):
        assert example[key] == entry[key], (readme, key)
PY
then ok "AC-2..AC-4 registry + manual format + tool whitelist order + D1/D2/D3 guards"; else bad "AC-2..AC-4 registry + manual format + tool whitelist order + D1/D2/D3 guards"; fi

# H1: every documented upgrade path must import new records before rebinding,
# and rebind before prune (otherwise agent bindings dangle on deleted records).
if python3 - "$ROOT" <<'PY'
import pathlib, re, sys
root = pathlib.Path(sys.argv[1])
patterns = [r"sync --apply(?! --prune)", r"bind-skills --apply",
            r"sync --apply --prune", r"pull --apply"]

def section(path, start, end=None):
    text = (root / path).read_text(encoding="utf-8")
    i = text.index(start)
    return text[i:text.index(end, i)] if end else text[i:]

cases = [
    ("releasenotes.md §15", section("releasenotes.md", "## 15.", "## 16.")),
    ("releasenotes_cn.md §15", section("releasenotes_cn.md", "## 十五、", "## 十六、")),
    ("task.md risk 7", section("task.md", "7. **agenthub 侧旧版本记录残留", "## 5.")),
    ("AGENTS.md commands", section("AGENTS.md", "## 常用命令", "`--via host`")),
]
for label, text in cases:
    pos = -1
    for pat in patterns:
        m = re.search(pat, text[pos + 1:])
        assert m, (label, pat)
        pos = pos + 1 + m.start()
PY
then ok "H1 documented migration order (import -> rebind -> prune -> pull)"; else bad "H1 documented migration order"; fi

# --- finding 4 / 3 and N1 / N6: guards, deprecation, clean help -------------
if AGENTHUB_FILES_DIR=/tmp/other AGENTHUB_SKILL_NAMESPACE=other "$SCRIPT" install >"$TMP/guard" 2>&1; then
    bad "AC-18 install URL prefix mismatch rejected"
else
    expect_contains "$TMP/guard" "do not start with" "AC-18 install URL prefix mismatch rejected"
fi
if AGENTHUB_FILES_DIR=/tmp/other AGENTHUB_SKILL_NAMESPACE=other "$SCRIPT" register >"$TMP/guard-register" 2>&1; then
    bad "N1 register URL prefix mismatch rejected"
else
    expect_contains "$TMP/guard-register" "do not start with" "N1 register URL prefix mismatch rejected"
fi
if AGENTHUB_FILES_DIR=/tmp/other AGENTHUB_SKILL_NAMESPACE=other "$SCRIPT" sync >"$TMP/guard-sync" 2>&1; then
    bad "N1 sync URL prefix mismatch rejected"
else
    expect_contains "$TMP/guard-sync" "do not start with" "N1 sync URL prefix mismatch rejected"
fi
if AGENTHUB_FILES_DIR=/tmp/other AGENTHUB_SKILL_NAMESPACE=other "$SCRIPT" pull --via host >"$TMP/guard-pull" 2>&1; then
    bad "namespace guard covers pull (R1)"
else
    expect_contains "$TMP/guard-pull" "do not target namespace 'other'" "namespace guard covers pull (R1)"
fi
if AGENTHUB_FILES_DIR=/tmp/other AGENTHUB_SKILL_NAMESPACE=other "$SCRIPT" bind-skills >"$TMP/guard-bind" 2>&1; then
    bad "namespace guard covers bind-skills (R1)"
else
    expect_contains "$TMP/guard-bind" "do not target namespace 'other'" "namespace guard covers bind-skills (R1)"
fi
expect_absent "$TMP/guard" "install would populate different directory" "guard message does not blame only install"
if AGENTHUB_FILES_DIR=/var/lib/agenthub/files/// "$SCRIPT" install >"$TMP/trailing-slash" 2>&1; then
    expect_contains "$TMP/trailing-slash" "/var/lib/agenthub/files/agentskill/skills" "AGENTHUB_FILES_DIR trailing slash normalised"
else
    bad "AGENTHUB_FILES_DIR trailing slash normalised"
fi
if AGENT_SKILLS_DIR=/legacy "$SCRIPT" install >"$TMP/deprecated" 2>&1; then
    expect_contains "$TMP/deprecated" "deprecated" "AGENT_SKILLS_DIR warns and is honoured"
else
    bad "AGENT_SKILLS_DIR warns and is honoured"
fi
if AGENT_SKILLS_DIR=/legacy AGENT_RSI_SKILLS_DIR=/current "$SCRIPT" install >"$TMP/deprecated2" 2>&1; then
    expect_contains "$TMP/deprecated2" "ignored" "deprecated alias ignored when new var is set"
else
    bad "deprecated alias ignored when new var is set"
fi
if AGENT_SKILLS_DIR=/legacy "$SCRIPT" --help >"$TMP/help-deprecated" 2>&1; then
    expect_absent "$TMP/help-deprecated" "warning: AGENT_SKILLS_DIR" "N6 --help stays clean with deprecated var"
else
    bad "N6 --help stays clean with deprecated var"
fi

# --- local mock of the agenthub control plane ------------------------------
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')"
HUB="http://127.0.0.1:$PORT"
printf '{"sources":[],"agent_skills":[],"removed":[],"missing_manual":[],"extra_records":[],"statuses":{},"deny_sources":false,"restricted":false,"login_fail":false,"deleted_ids":[],"prune_calls":0,"prune_fail":false}' >"$TMP/state.json"
cat >"$TMP/mock.py" <<'PY'
import hashlib, http.server, json, os, sys, urllib.parse
root, state_path, port = sys.argv[1], sys.argv[2], int(sys.argv[3])

def state():
    return json.load(open(state_path, encoding="utf-8"))

def save(value):
    json.dump(value, open(state_path, "w", encoding="utf-8"))

def strip_front_matter(text):
    if text.startswith("---\n"):
        end = text.find("\n---", 4)
        if end != -1:
            return text[end + 4:].lstrip("\n")
    return text

def skill_rows():
    st = state()
    removed = set(st.get("removed", []))
    deleted = set(st.get("deleted_ids", []))
    rows = []
    for name in sorted(os.listdir(os.path.join(root, "skills"))):
        path = os.path.join(root, "skills", name, "SKILL.md")
        if not os.path.isfile(path) or name in removed or "skill-" + name in deleted:
            continue
        raw = open(path, "rb").read()
        rows.append({"name": name, "id": "skill-" + name,
                     "version": st.get("record_version", "1.0.0"),
                     "content": raw.decode("utf-8"), "bytes": len(raw),
                     "sha256": hashlib.sha256(raw).hexdigest()})
    # Real agenthub deduplicates on (namespace, name, version), so a version
    # upgrade leaves old records in the catalogue, sorted by random-looking ID.
    for extra in st.get("extra_records", []):
        name = extra["name"]
        if name in removed or extra["id"] in deleted:
            continue
        raw = open(os.path.join(root, "skills", name, "SKILL.md"), "rb").read()
        content = strip_front_matter(raw.decode("utf-8")) if extra.get("legacy") else raw.decode("utf-8")
        body = content.encode("utf-8")
        rows.append({"name": name, "id": extra["id"],
                     "version": extra.get("version", "1.1.1"),
                     "content": content, "bytes": len(body),
                     "sha256": hashlib.sha256(body).hexdigest()})
    return sorted(rows, key=lambda r: r["id"])

def manual_title(content):
    text = content
    if text.startswith("---\n"):
        end = text.find("\n---", 4)
        if end != -1:
            text = text[end + 4:].lstrip("\n")
    return text.splitlines()[0].removeprefix("# ").strip()

class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def send_json(self, code, obj):
        body = json.dumps(obj, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        u = urllib.parse.urlparse(self.path)
        query = urllib.parse.parse_qs(u.query)
        path = u.path
        st = state()
        if path == "/api/resources":
            kind = (query.get("kind") or [""])[0]
            namespace = (query.get("namespace") or [""])[0]
            status = (query.get("status") or [""])[0]
            if kind == "skill":
                rows = skill_rows()
                # Match the real control plane: an unknown namespace or a
                # non-approved status must never leak records to pull/bind.
                if namespace and namespace != "agentskill":
                    rows = []
                if status:
                    statuses = st.get("statuses", {})
                    rows = [r for r in rows if statuses.get(r["name"], "approved") == status]
                # Restricted identity: newly synced records are visible only
                # to an owner session cookie, never to a bare API key.
                cookie = self.headers.get("Cookie") or ""
                if st.get("restricted") and "agenthub_session=owner-session" not in cookie:
                    rows = []
                self.send_json(200, {"resources": [
                    {"name": r["name"], "id": r["id"], "version": r["version"]}
                    for r in rows], "total": len(rows)})
            elif kind == "agent":
                self.send_json(200, {"resources": [
                    {"name": "demo-agent", "id": "agent-1", "version": "1"}], "total": 1})
            else:
                self.send_json(200, {"resources": [], "total": 0})
            return
        if path == "/api/resources/agent-1":
            self.send_json(200, {"name": "demo-agent", "kind_config": {
                "agent": {"skills": st.get("agent_skills", [])}}})
            return
        if path.startswith("/api/resources/") and "/" not in path[len("/api/resources/"):]:
            rid = path[len("/api/resources/"):]
            if rid == "agent-1" or any(r["id"] == rid for r in skill_rows()):
                self.send_json(200, {"id": rid, "name": rid})
            else:
                self.send_json(404, {"error": "not found"})
            return
        if path.startswith("/api/resources/") and path.endswith("/manual"):
            rid = path.split("/")[3]
            row = next((r for r in skill_rows() if r["id"] == rid), None)
            if row is None or row["name"] in st.get("missing_manual", []):
                self.send_json(404, {"error": "no manual"})
                return
            content = st.get("manual_overrides", {}).get(row["name"], row["content"])
            raw = content.encode("utf-8")
            body = {"resource_id": rid, "name": row["name"], "version": row["version"],
                    "title": manual_title(content),
                    "content": content,
                    "bytes": len(raw), "sha256": hashlib.sha256(raw).hexdigest()}
            if row["name"] == st.get("tamper_sha"):
                body["sha256"] = "0" * 64
            self.send_json(200, body)
            return
        if path == "/api/registry-sources":
            if st.get("deny_sources"):
                self.send_json(403, {"error": "sources:manage required"})
                return
            self.send_json(200, {"sources": st.get("sources", [])})
            return
        self.send_json(404, {"error": "not found"})

    def do_POST(self):
        path = urllib.parse.urlparse(self.path).path
        st = state()
        if path == "/api/auth/login":
            # A session cookie marks an owner principal, which is what the
            # script needs to see newly synced (restricted) records.
            if st.get("login_fail"):
                self.send_json(401, {"error": "invalid credentials"})
                return
            st["logins"] = st.get("logins", 0) + 1
            save(st)
            body = json.dumps({"user": {"id": "owner", "name": "Owner"}}).encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Set-Cookie", "agenthub_session=owner-session; Path=/")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if path == "/api/registry-sources":
            sources = st.get("sources", [])
            src = {"id": "src-%d" % (len(sources) + 1),
                   "namespace": "agentskill", "name": "agentskill",
                   "last_sync_count": 0}
            st["sources"] = sources + [src]
            save(st)
            self.send_json(201, src)
            return
        if path.endswith("/sync"):
            for source in st.get("sources", []):
                source["last_sync_count"] = 4
            save(st)
            self.send_json(200, {"status": "completed", "imported": 4,
                                 "updated": 0, "skipped": 0, "total": 4})
            return
        if path.endswith("/prune"):
            st["prune_calls"] = st.get("prune_calls", 0) + 1
            if st.get("prune_fail"):
                save(st)
                self.send_json(502, {"error": "upstream_unreachable"})
                return
            # Keep keys present in the current upstream payload; everything
            # else owned by this source is retired (as agenthub Prune does).
            version = st.get("record_version", "1.0.0")
            keep = {(name, version) for name in sorted(os.listdir(os.path.join(root, "skills")))}
            deleted = set(st.get("deleted_ids", []))
            newly = sorted(r["id"] for r in skill_rows()
                           if (r["name"], r["version"]) not in keep)
            st["deleted_ids"] = sorted(deleted | set(newly))
            save(st)
            self.send_json(200, {"deleted": len(newly), "deleted_ids": newly,
                                 "at": "2026-12-23T00:00:00Z"})
            return
        self.send_json(404, {"error": "not found"})

    def do_PUT(self):
        path = urllib.parse.urlparse(self.path).path
        st = state()
        if path.startswith("/api/registry-sources/"):
            sid = path.rsplit("/", 1)[1]
            body = {"id": sid}
            for source in st.get("sources", []):
                if source.get("id") == sid:
                    length = int(self.headers.get("Content-Length") or 0)
                    payload = json.loads(self.rfile.read(length) or b"{}")
                    source["namespace"] = payload.get("namespace", source["namespace"])
                    source["name"] = payload.get("name", source["name"])
                    save(st)
                    body = source
                    break
            self.send_json(200, body)
            return
        if path.startswith("/api/resources/"):
            length = int(self.headers.get("Content-Length") or 0)
            body = json.loads(self.rfile.read(length) or b"{}")
            cfg = body.get("kind_config") or {}
            st["agent_skills"] = (cfg.get("agent") or {}).get("skills") or []
            save(st)
            self.send_json(200, {"name": "demo-agent"})
            return
        self.send_json(404, {"error": "not found"})

http.server.ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
PY
python3 "$TMP/mock.py" "$ROOT" "$TMP/state.json" "$PORT" >"$TMP/server.log" 2>&1 &
SERVER_PID=$!
for _ in $(seq 1 50); do
    if curl -sf "$HUB/api/registry-sources?namespace=agentskill" >/dev/null 2>&1; then break; fi
    sleep 0.1
done

# --- N4: the stub enforces the same filters/title parsing as the real hub ---
if curl -sf "$HUB/api/resources?kind=skill&namespace=other&status=approved" \
    | python3 -c 'import json,sys; assert json.load(sys.stdin)["resources"] == []'; then
    ok "N4 mock filters unknown namespace"
else
    bad "N4 mock filters unknown namespace"
fi
if curl -sf "$HUB/api/resources?kind=skill&namespace=agentskill&status=pending" \
    | python3 -c 'import json,sys; assert json.load(sys.stdin)["resources"] == []'; then
    ok "N4 mock filters non-approved status"
else
    bad "N4 mock filters non-approved status"
fi
if curl -sf "$HUB/api/resources/skill-knowledge-qa/manual" \
    | python3 -c 'import json,sys; t=json.load(sys.stdin)["title"]; assert t == "知识问答（knowledge-qa）", t'; then
    ok "N4 mock manual title strips markdown prefix"
else
    bad "N4 mock manual title strips markdown prefix"
fi

# --- R1: pull/bind must not depend on the install-only AGENTHUB_FILES_DIR ---
if AGENTHUB_FILES_DIR=/tmp/other run_hub pull --via host >"$TMP/r1-pull" 2>&1; then
    expect_contains "$TMP/r1-pull" "would write 4 skill(s)" "R1 pull ignores AGENTHUB_FILES_DIR"
    expect_absent "$TMP/r1-pull" "do not start with" "R1 pull has no install-dir guard"
else
    bad "R1 pull ignores AGENTHUB_FILES_DIR"
fi
if AGENTHUB_FILES_DIR=/tmp/other run_hub bind-skills >"$TMP/r1-bind" 2>&1; then
    expect_contains "$TMP/r1-bind" "[dry-run] payload printed above" "R1 bind-skills ignores AGENTHUB_FILES_DIR"
    expect_absent "$TMP/r1-bind" "do not start with" "R1 bind-skills has no install-dir guard"
else
    bad "R1 bind-skills ignores AGENTHUB_FILES_DIR"
fi

# --- AC-6 .. AC-9, AC-11: dry-run and registration -------------------------
if run_hub install >"$TMP/dry-install" 2>&1; then
    expect_contains "$TMP/dry-install" "[dry-run] docker cp" "AC-6 install dry-run"
else
    bad "AC-6 install dry-run"
fi
if run_hub register >"$TMP/dry-register" 2>&1; then
    expect_contains "$TMP/dry-register" "[dry-run] POST" "AC-7 register dry-run"
else
    bad "AC-7 register dry-run"
fi
if run_hub sync >"$TMP/sync-unregistered" 2>&1; then
    bad "AC-7 sync refuses unregistered source"
else
    expect_contains "$TMP/sync-unregistered" "register --apply first" "AC-7 sync refuses unregistered source"
fi
if run_hub register --apply >"$TMP/register" 2>&1; then ok "AC-11 register created"; else bad "AC-11 register created"; fi
if run_hub sync >"$TMP/dry-sync" 2>&1; then
    expect_contains "$TMP/dry-sync" "[dry-run] POST" "AC-7 sync dry-run"
else
    bad "AC-7 sync dry-run"
fi
if run_hub register --apply >"$TMP/register2" 2>&1; then
    expect_contains "$TMP/register2" "PUT replaces" "AC-11 repeated register updates"
else
    bad "AC-11 repeated register updates"
fi
if run_hub sync --apply >"$TMP/sync" 2>&1; then
    expect_contains "$TMP/sync" "imported=4" "AC-11 sync reports totals"
else
    bad "AC-11 sync reports totals"
fi
if run_hub bind-skills >"$TMP/dry-bind" 2>&1; then
    expect_contains "$TMP/dry-bind" "[dry-run] payload printed above" "AC-9 bind-skills dry-run"
else
    bad "AC-9 bind-skills dry-run"
fi

# --- AC-8, AC-12, AC-17: pull, byte fidelity, tamper -----------------------
if run_hub pull --via host >"$TMP/dry-pull" 2>&1; then
    expect_contains "$TMP/dry-pull" "would write 4 skill(s)" "AC-8 pull dry-run"
else
    bad "AC-8 pull dry-run"
fi
if [ -d "$DEST" ]; then bad "AC-8 dry-run created no files"; else ok "AC-8 dry-run created no files"; fi

if run_hub pull --via host --apply >"$TMP/pull1" 2>&1; then ok "AC-12 initial pull"; else bad "AC-12 initial pull"; fi
for name in fault-scoping joint-diagnosis report-draft knowledge-qa; do
    if cmp -s "$DEST/$name/SKILL.md" "$ROOT/skills/$name/SKILL.md"; then
        ok "AC-12 $name byte-for-byte"
    else
        bad "AC-12 $name byte-for-byte"
    fi
done
if python3 - "$DEST/.agenthub-skills.json" <<'PY'
import json, sys
manifest = json.load(open(sys.argv[1], encoding="utf-8"))
assert len(manifest) == 4, manifest
PY
then ok "AC-12 manifest has four records"; else bad "AC-12 manifest has four records"; fi
if python3 - "$DEST" <<'PY'
import os, sys
dest = sys.argv[1]
assert oct(os.stat(dest).st_mode & 0o777) == "0o755"
for name in ("fault-scoping", "joint-diagnosis", "report-draft", "knowledge-qa"):
    assert oct(os.stat(os.path.join(dest, name)).st_mode & 0o777) == "0o755"
    assert oct(os.stat(os.path.join(dest, name, "SKILL.md")).st_mode & 0o777) == "0o644"
assert oct(os.stat(os.path.join(dest, ".agenthub-skills.json")).st_mode & 0o777) == "0o644"
PY
then ok "AC-12 permissions 0755/0644"; else bad "AC-12 permissions 0755/0644"; fi

if run_hub pull --via host --apply >"$TMP/pull2" 2>&1; then
    expect_contains "$TMP/pull2" "no skill changed" "AC-12 second pull is idempotent"
else
    bad "AC-12 second pull is idempotent"
fi

set_state 'tamper_sha="fault-scoping"'
before="$(sha256sum "$DEST/fault-scoping/SKILL.md" | awk '{print $1}')"
if run_hub pull --via host --apply >"$TMP/tamper" 2>&1; then
    expect_contains "$TMP/tamper" "skip fault-scoping: response failed validation" "AC-17 tampered sha256 skipped"
else
    bad "AC-17 tampered sha256 skipped"
fi
after="$(sha256sum "$DEST/fault-scoping/SKILL.md" | awk '{print $1}')"
if [ "$before" = "$after" ]; then ok "AC-17 tampered copy left intact"; else bad "AC-17 tampered copy left intact"; fi
set_state 'tamper_sha=""'

# --- AC-13 / AC-19: drift, force, unrecorded --------------------------------
printf '\n<!-- local edit -->\n' >>"$DEST/joint-diagnosis/SKILL.md"
if run_hub pull --via host --apply >"$TMP/drift" 2>&1; then
    expect_contains "$TMP/drift" "skip joint-diagnosis: local bytes differ from the manifest" "AC-13 drift skipped"
else
    bad "AC-13 drift skipped"
fi
if run_hub pull --via host --apply --force >"$TMP/force" 2>&1; then
    if cmp -s "$DEST/joint-diagnosis/SKILL.md" "$ROOT/skills/joint-diagnosis/SKILL.md"; then
        ok "AC-13 --force restores upstream bytes"
    else
        bad "AC-13 --force restores upstream bytes"
    fi
else
    bad "AC-13 --force restores upstream bytes"
fi

python3 - "$DEST/.agenthub-skills.json" <<'PY'
import json, sys
path = sys.argv[1]
manifest = json.load(open(path, encoding="utf-8"))
manifest.pop("report-draft", None)
json.dump(manifest, open(path, "w", encoding="utf-8"), ensure_ascii=False, indent=2, sort_keys=True)
PY
if run_hub pull --via host --apply >"$TMP/unrecorded" 2>&1; then
    expect_contains "$TMP/unrecorded" "skip report-draft: an unrecorded directory already exists" "AC-19 unrecorded reachable"
else
    bad "AC-19 unrecorded reachable"
fi
if manifest_has report-draft; then bad "AC-19 unrecorded not adopted silently"; else ok "AC-19 unrecorded not adopted silently"; fi
if run_hub pull --via host --apply --force >"$TMP/adopt" 2>&1; then
    if manifest_has report-draft; then ok "AC-19 --force adopts into manifest"; else bad "AC-19 --force adopts into manifest"; fi
else
    bad "AC-19 --force adopts into manifest"
fi

# --- AC-14 / AC-17: prune and 404 ------------------------------------------
mkdir -p "$DEST/stray"
printf '# 手工目录\n' >"$DEST/stray/SKILL.md"
set_state 'removed=["knowledge-qa"]'
if run_hub pull --via host --apply --prune >"$TMP/prune" 2>&1; then
    expect_contains "$TMP/prune" "prune knowledge-qa" "AC-14 prune reports stale record"
else
    bad "AC-14 prune reports stale record"
fi
if [ ! -e "$DEST/knowledge-qa" ]; then ok "AC-14 stale directory removed"; else bad "AC-14 stale directory removed"; fi
if [ -f "$DEST/stray/SKILL.md" ]; then ok "AC-14 unrecorded directory survives"; else bad "AC-14 unrecorded directory survives"; fi
set_state 'removed=[]'

set_state 'missing_manual=["fault-scoping"]'
if run_hub pull --via host --apply >"$TMP/404" 2>&1; then
    expect_contains "$TMP/404" "skip fault-scoping: manual HTTP 404" "AC-17 missing manual skipped"
else
    bad "AC-17 missing manual skipped"
fi
set_state 'missing_manual=[]'

# --- AC-15: binding --------------------------------------------------------
if run_hub bind-skills --apply >"$TMP/bind" 2>&1; then
    expect_contains "$TMP/bind" "agent demo-agent updated" "AC-15 bind applied"
else
    bad "AC-15 bind applied"
fi
if python3 - "$TMP/state.json" <<'PY'
import json, sys
ids = json.load(open(sys.argv[1], encoding="utf-8"))["agent_skills"]
assert len(ids) == 4 and len(set(ids)) == 4, ids
PY
then ok "AC-15 four distinct skill ids bound"; else bad "AC-15 four distinct skill ids bound"; fi
if run_hub bind-skills --apply >"$TMP/bind2" 2>&1; then
    if python3 - "$TMP/state.json" <<'PY'
import json, sys
ids = json.load(open(sys.argv[1], encoding="utf-8"))["agent_skills"]
assert len(ids) == 4, ids
PY
    then ok "AC-15 repeated bind has no duplicates"; else bad "AC-15 repeated bind has no duplicates"; fi
else
    bad "AC-15 repeated bind has no duplicates"
fi

# --- Owner login precedence: pull/bind work with email/password, not just key
# The script prefers email/password so pull/bind-skills get the owner bypass
# that newly synced (restricted) records need. Prove both: the login is issued
# even with an API key set, and the full pull/bind chain completes.
set_state 'logins=0'
if run_owner_hub pull --via host --apply >"$TMP/owner-login-pull" 2>&1; then
    if cmp -s "$OWNER_DEST/fault-scoping/SKILL.md" "$ROOT/skills/fault-scoping/SKILL.md"; then
        ok "owner-login pull wrote real manuals"
    else
        bad "owner-login pull wrote real manuals"
    fi
else
    bad "owner-login pull applied"
fi
if run_owner_hub bind-skills --apply >"$TMP/owner-login-bind" 2>&1; then
    expect_contains "$TMP/owner-login-bind" "agent demo-agent updated" "owner-login bind applied"
else
    bad "owner-login bind applied"
fi
# Both commands set an API key too; two logins prove email/password won.
if python3 - "$TMP/state.json" <<'PY'
import json, sys
assert json.load(open(sys.argv[1], encoding="utf-8")).get("logins") == 2
PY
then ok "email/password takes precedence over API key (login used twice)"; else bad "email/password takes precedence over API key"; fi

# --- M1 / M4: restricted records invisible to API key, visible to owner ----
set_state 'restricted=true' 'login_fail=false'
RESTRICTED_KEY_DEST="$TMP/restricted-key-dest"
if AGENTHUB_URL="$HUB" AGENTHUB_API_KEY=test-key AGENTSKILL_SKILLS_DIR="$RESTRICTED_KEY_DEST" \
    "$SCRIPT" pull --via host --apply >"$TMP/restricted-key-pull" 2>&1; then
    bad "M1 empty listing with synced source fails"
else
    expect_contains "$TMP/restricted-key-pull" "last_sync_count=4" "M1 empty listing with synced source fails"
fi
if [ ! -d "$RESTRICTED_KEY_DEST" ]; then
    ok "M4 API key cannot pull restricted records"
else
    bad "M4 API key cannot pull restricted records"
fi
if AGENTHUB_URL="$HUB" AGENTHUB_API_KEY=test-key "$SCRIPT" bind-skills --apply >"$TMP/restricted-key-bind" 2>&1; then
    bad "M4 API key cannot bind restricted records"
else
    expect_contains "$TMP/restricted-key-bind" "skills not synced yet" "M4 API key cannot bind restricted records"
fi
RESTRICTED_OWNER_DEST="$TMP/restricted-owner-dest"
if AGENTHUB_URL="$HUB" AGENTHUB_API_KEY=test-key \
    AGENTHUB_EMAIL=owner@example.com AGENTHUB_PASSWORD=owner-pass \
    AGENTSKILL_SKILLS_DIR="$RESTRICTED_OWNER_DEST" \
    "$SCRIPT" pull --via host --apply >"$TMP/restricted-owner-pull" 2>&1; then
    for name in fault-scoping joint-diagnosis report-draft knowledge-qa; do
        if cmp -s "$RESTRICTED_OWNER_DEST/$name/SKILL.md" "$ROOT/skills/$name/SKILL.md"; then
            ok "M4 owner session pulls $name under restricted visibility"
        else
            bad "M4 owner session pulls $name under restricted visibility"
        fi
    done
else
    bad "M4 owner session pulls restricted records"
fi
if run_owner_hub bind-skills --apply >"$TMP/restricted-owner-bind" 2>&1; then
    expect_contains "$TMP/restricted-owner-bind" "agent demo-agent updated" "M4 owner session binds restricted records"
else
    bad "M4 owner session binds restricted records"
fi
set_state 'restricted=false'

# --- M3: register/sync fall back to API key when owner login fails ---------
set_state 'login_fail=true'
if run_owner_hub register --apply >"$TMP/login-fallback-register" 2>&1; then
    expect_contains "$TMP/login-fallback-register" "falling back to AGENTHUB_API_KEY for register" "M3 register falls back to API key"
else
    bad "M3 register falls back to API key"
fi
if run_owner_hub sync --apply >"$TMP/login-fallback-sync" 2>&1; then
    expect_contains "$TMP/login-fallback-sync" "falling back to AGENTHUB_API_KEY for sync" "M3 sync falls back to API key"
else
    bad "M3 sync falls back to API key"
fi
if run_owner_hub pull --via host --apply >"$TMP/login-fallback-pull" 2>&1; then
    bad "M3 pull does not silently fall back to API key"
else
    expect_contains "$TMP/login-fallback-pull" "login failed: HTTP 401" "M3 pull does not silently fall back to API key"
fi
if env -u AGENTHUB_API_KEY AGENTHUB_URL="$HUB"     AGENTHUB_EMAIL=owner@example.com AGENTHUB_PASSWORD=owner-pass \
    "$SCRIPT" register --apply >"$TMP/login-no-key" 2>&1; then
    bad "M3 login failure without API key still fails"
else
    expect_contains "$TMP/login-no-key" "login failed: HTTP 401" "M3 login failure without API key still fails"
fi
if env -u AGENTHUB_API_KEY AGENTHUB_URL="$HUB" AGENTHUB_EMAIL=owner@example.com \
    "$SCRIPT" sync --apply >"$TMP/partial-cred" 2>&1; then
    bad "partial credentials rejected explicitly"
else
    expect_contains "$TMP/partial-cred" "AGENTHUB_PASSWORD is empty" "partial credentials rejected explicitly"
fi
set_state 'login_fail=false'

# --- F4: pull front matter validation and distinguishable diagnostics ------
FM_DEST="$TMP/fm-dest"
fm_pull() {
    AGENTHUB_URL="$HUB" AGENTHUB_API_KEY=test-key AGENTSKILL_SKILLS_DIR="$FM_DEST" \
        "$SCRIPT" pull --via host --apply >"$TMP/fm-pull.log" 2>&1
}
expect_fm_fail() {
    local case="$1" diagnostic="$2" label="$3"
    rm -rf "$FM_DEST"
    set_manual_case "$case"
    if fm_pull; then
        expect_contains "$TMP/fm-pull.log" "skip fault-scoping: response failed validation" "$label"
    else
        bad "$label (unexpected non-zero exit)"
    fi
    expect_contains "$TMP/fm-pull.log" "$diagnostic" "$label diagnostic"
    if [ -f "$FM_DEST/fault-scoping/SKILL.md" ]; then
        bad "$label (no file written)"
    else
        ok "$label (no file written)"
    fi
}
expect_fm_fail wrong-name "manual front matter name 'totally-wrong-name' does not match 'fault-scoping'" "F4 wrong front matter name rejected"
expect_fm_fail missing-description "manual front matter is malformed (expected name/description)" "F4 missing description rejected"
expect_fm_fail bad-yaml "unquoted description contains YAML delimiter" "F4 unquoted YAML delimiter rejected"
expect_fm_fail extra-key "unexpected key(s): version" "G2 extra front matter key rejected"
expect_fm_fail unclosed "manual front matter is unclosed (missing closing ---)" "F4 unclosed front matter rejected"
expect_fm_fail dash-title "manual front matter is unclosed" "F4 leading --- horizontal rule rejected"

rm -rf "$FM_DEST"
set_manual_case legacy
set_state 'record_version="1.1.1"'
if fm_pull; then
    expect_contains "$TMP/fm-pull.log" "warning: manual fault-scoping has no YAML front matter" "F4 legacy manual accepted with warning"
else
    bad "F4 legacy manual accepted with warning"
fi
set_state 'record_version="1.2.0"'
expect_fm_fail legacy "manual v1.2.0 requires YAML front matter (expected name/description)" "F4 v1.2.0 record requires front matter"

rm -rf "$FM_DEST"
clear_manual_case
if fm_pull; then
    expect_contains "$TMP/fm-pull.log" "pulled 4 skill(s)" "F4 v1.2.0 manuals with v1.2.0 records accepted"
else
    bad "F4 v1.2.0 manuals with v1.2.0 records accepted"
fi

rm -rf "$FM_DEST"
set_manual_case all-wrong-name
if fm_pull; then
    bad "F4 nothing pulled exits non-zero"
else
    expect_contains "$TMP/fm-pull.log" "nothing pulled: all 4 approved manual(s) failed validation" "F4 nothing pulled exits non-zero"
    expect_contains "$TMP/fm-pull.log" "upgrade this script to v1.2.0+" "F4 nothing pulled suggests version mismatch"
fi
clear_manual_case

# --- G1/G3: version upgrade leaves duplicate records; resolve highest version
set_state 'record_version="1.3.0"' \
    'extra_records=[{"name":"joint-diagnosis","id":"skill-0000000000000000","version":"1.1.1","legacy":true},{"name":"fault-scoping","id":"skill-ffffffffffffffff","version":"1.1.1","legacy":true},{"name":"report-draft","id":"skill-0000000000000001","version":"1.1.1","legacy":true},{"name":"knowledge-qa","id":"skill-fffffffffffffffe","version":"1.1.1","legacy":true}]'
G1_DEST="$TMP/g1-dest"
if AGENTHUB_URL="$HUB" AGENTHUB_API_KEY=test-key AGENTSKILL_SKILLS_DIR="$G1_DEST" \
    "$SCRIPT" pull --via host --apply >"$TMP/g1-pull" 2>&1; then
    expect_contains "$TMP/g1-pull" "resolved 4 skill(s) from 8 approved record(s)" "G1 duplicate records resolved by version"
    expect_contains "$TMP/g1-pull" "ignore superseded record joint-diagnosis v1.1.1 (id skill-0000000000000000); using v1.3.0 (id skill-joint-diagnosis)" "G1 names ignored old record"
    expect_contains "$TMP/g1-pull" "pulled 4 skill(s) into" "G3 summary counts skills, not records"
    expect_absent "$TMP/g1-pull" "pulled 8 skill(s)" "G3 does not report 8 skills"
    for name in fault-scoping joint-diagnosis report-draft knowledge-qa; do
        if cmp -s "$G1_DEST/$name/SKILL.md" "$ROOT/skills/$name/SKILL.md"; then
            ok "G1 highest-version manual written for $name"
        else
            bad "G1 highest-version manual written for $name"
        fi
    done
    if python3 - "$G1_DEST/.agenthub-skills.json" <<'PY'
import json, sys
m = json.load(open(sys.argv[1], encoding="utf-8"))
assert set(m) == {"fault-scoping", "joint-diagnosis", "report-draft", "knowledge-qa"}, m
assert all(m[n]["resource_id"] == "skill-" + n for n in m), m
PY
    then ok "G1 manifest points to highest-version record ids"; else bad "G1 manifest points to highest-version record ids"; fi
else
    bad "G1 pull with duplicate version records"
fi
set_state 'agent_skills=["skill-0000000000000000","skill-ffffffffffffffff"]'
if AGENTHUB_URL="$HUB" AGENTHUB_API_KEY=test-key "$SCRIPT" bind-skills --apply >"$TMP/g1-bind" 2>&1; then
    expect_contains "$TMP/g1-bind" "ignore superseded record" "G1 bind ignores old records"
    if python3 - "$TMP/state.json" <<'PY'
import json, sys
ids = json.load(open(sys.argv[1], encoding="utf-8"))["agent_skills"]
want = {"skill-" + n for n in ("fault-scoping", "joint-diagnosis", "report-draft", "knowledge-qa")}
assert len(ids) == 4 and set(ids) == want, ids
PY
    then ok "G1 bind replaces old-version ids with highest-version ids"; else bad "G1 bind replaces old-version ids with highest-version ids"; fi
else
    bad "G1 bind-skills with duplicate version records"
fi
set_state 'extra_records=[]' 'agent_skills=[]'

# --- R2: curated deletion / unapproved records must not false-alarm --------
set_state 'removed=["fault-scoping","joint-diagnosis","report-draft","knowledge-qa"]'
if AGENTHUB_URL="$HUB" AGENTHUB_API_KEY=test-key \
    AGENTHUB_EMAIL=owner@example.com AGENTHUB_PASSWORD=owner-pass \
    AGENTSKILL_SKILLS_DIR="$TMP/r2-deleted-dest" \
    "$SCRIPT" pull --via host --apply >"$TMP/r2-deleted" 2>&1; then
    expect_contains "$TMP/r2-deleted" "owner session sees no skill records" "R2 curated deletion explains empty listing"
    expect_absent "$TMP/r2-deleted" "last_sync_count=4" "R2 no stale last_sync_count guard error"
else
    bad "R2 curated deletion explains empty listing"
fi
set_state 'removed=[]' \
    'statuses={"fault-scoping":"pending","joint-diagnosis":"pending","report-draft":"pending","knowledge-qa":"pending"}'
if AGENTHUB_URL="$HUB" AGENTHUB_API_KEY=test-key \
    AGENTHUB_EMAIL=owner@example.com AGENTHUB_PASSWORD=owner-pass \
    AGENTSKILL_SKILLS_DIR="$TMP/r2-unapproved-dest" \
    "$SCRIPT" pull --via host --apply >"$TMP/r2-unapproved" 2>&1; then
    expect_contains "$TMP/r2-unapproved" "visible skill record(s) are not approved" "R2 unapproved records do not false-alarm"
else
    bad "R2 unapproved records do not false-alarm"
fi

# --- R3': resources:read-only identity without sources:manage must fail closed
set_state 'statuses={}' 'deny_sources=true' \
    'removed=["fault-scoping","joint-diagnosis","report-draft","knowledge-qa"]'
if AGENTHUB_URL="$HUB" AGENTHUB_API_KEY=test-key AGENTSKILL_SKILLS_DIR="$TMP/r3-key-dest" \
    "$SCRIPT" pull --via host --apply >"$TMP/r3-key" 2>&1; then
    bad "R3' read-only key fails closed on source lookup 403"
else
    expect_contains "$TMP/r3-key" "cannot inspect registry source" "R3' read-only key fails closed on source lookup 403"
    expect_contains "$TMP/r3-key" "owner session" "R3' 403 diagnostic points to owner session"
    expect_absent "$TMP/r3-key" "sources:manage required" "R3' no raw sources:manage error"
fi
if [ ! -d "$TMP/r3-key-dest" ]; then
    ok "R3' 403 writes no skill directories"
else
    bad "R3' 403 writes no skill directories"
fi
if AGENTHUB_URL="$HUB" AGENTHUB_API_KEY=test-key \
    AGENTHUB_EMAIL=owner@example.com AGENTHUB_PASSWORD=owner-pass \
    AGENTSKILL_SKILLS_DIR="$TMP/r3-owner-dest" \
    "$SCRIPT" pull --via host --apply >"$TMP/r3-owner" 2>&1; then
    expect_absent "$TMP/r3-owner" "sources:manage" "R3' owner session never calls sources:manage on empty listing"
else
    bad "R3' owner session never calls sources:manage on empty listing"
fi
set_state 'deny_sources=false' 'removed=[]' 'record_version="1.0.0"'

# --- H3 / H1 / H2 / P1..P6: bind-aware prune, safe order, dangling repair ---
# H3/H1: unsafe "rebind before import" order — the catalogue still has only
# 1.2.0 records while the payload declares 1.3.0, so prune would delete the
# bound 1.2.0 records even though they are the current highest in the catalogue.
set_state 'record_version="1.2.0"' 'extra_records=[]' 'deleted_ids=[]' 'prune_calls=0' \
    'agent_skills=["skill-fault-scoping","skill-joint-diagnosis","skill-report-draft","skill-knowledge-qa"]'
if run_hub sync --apply --prune >"$TMP/prune-guard-old" 2>&1; then
    bad "H3 refuses prune before new-version records are imported"
else
    expect_contains "$TMP/prune-guard-old" "sync --prune refused" "H3 refuses prune before new-version records are imported"
    expect_contains "$TMP/prune-guard-old" "demo-agent=skill-fault-scoping" "H3 names bound old-version record"
fi

set_state 'record_version="1.3.0"' 'deleted_ids=[]' 'prune_calls=0' 'prune_fail=false' \
    'agent_skills=["skill-0000000000000000"]' \
    'extra_records=[{"name":"joint-diagnosis","id":"skill-0000000000000000","version":"1.2.0"},{"name":"report-draft","id":"skill-ffffffffffffffff","version":"1.2.0"}]'
# H3: an agent still binds a superseded id -> both dry-run and --apply refuse.
if run_hub sync --prune >"$TMP/prune-guard-dry" 2>&1; then
    bad "H3 sync --prune dry-run refuses bound superseded id"
else
    expect_contains "$TMP/prune-guard-dry" "sync --prune refused" "H3 sync --prune dry-run refuses bound superseded id"
    expect_contains "$TMP/prune-guard-dry" "demo-agent=skill-0000000000000000" "H3 dry-run names the offending binding"
fi
if run_hub sync --apply --prune >"$TMP/prune-guard-apply" 2>&1; then
    bad "H3 sync --apply --prune refuses bound superseded id"
else
    expect_contains "$TMP/prune-guard-apply" "sync --prune refused" "H3 sync --apply --prune refuses bound superseded id"
    expect_contains "$TMP/prune-guard-apply" "bind-skills --apply" "H3 refusal explains how to rebind"
    if python3 - "$TMP/state.json" <<'PY'
import json, sys
st = json.load(open(sys.argv[1], encoding="utf-8"))
assert st["prune_calls"] == 0 and st["deleted_ids"] == [], st
assert st["sources"][0]["last_sync_count"] == 4, st
PY
    then ok "H3 refusal deletes nothing and does not sync"; else bad "H3 refusal deletes nothing and does not sync"; fi
fi

# P1: with safe bindings, dry-run prints both requests without calling prune.
set_state 'agent_skills=["skill-fault-scoping","skill-joint-diagnosis","skill-report-draft","skill-knowledge-qa"]'
if run_hub sync --prune >"$TMP/prune-dry" 2>&1; then
    expect_contains "$TMP/prune-dry" "[dry-run] POST $HUB/api/registry-sources/src-1/sync" "P1 sync --prune dry-run prints sync"
    expect_contains "$TMP/prune-dry" "[dry-run] POST $HUB/api/registry-sources/src-1/prune" "P1 sync --prune dry-run prints prune"
    if python3 - "$TMP/state.json" <<'PY'
import json, sys
assert json.load(open(sys.argv[1], encoding="utf-8"))["prune_calls"] == 0
PY
    then ok "P1 dry-run makes no prune call"; else bad "P1 dry-run makes no prune call"; fi
else
    bad "P1 sync --prune dry-run"
fi

# H1: safe migration order is sync --apply -> bind-skills --apply ->
# sync --apply --prune -> pull --apply (rebind AFTER importing new records).
set_state 'agent_skills=["skill-0000000000000000"]'
if run_hub sync --apply >"$TMP/migration-sync" 2>&1; then
    expect_contains "$TMP/migration-sync" "sync status=completed" "H1 step 1 imports new records"
else
    bad "H1 step 1 sync --apply"
fi
if run_hub bind-skills --apply >"$TMP/prune-bind" 2>&1; then
    if python3 - "$TMP/state.json" <<'PY'
import json, sys
ids = json.load(open(sys.argv[1], encoding="utf-8"))["agent_skills"]
want = {"skill-" + n for n in ("fault-scoping", "joint-diagnosis", "report-draft", "knowledge-qa")}
assert len(ids) == 4 and set(ids) == want, ids
PY
    then ok "H1 step 2 bind-skills --apply after sync drops superseded ids"; else bad "H1 step 2 bind-skills --apply after sync drops superseded ids"; fi
else
    bad "H1 step 2 bind-skills --apply after sync"
fi
if run_hub sync --apply --prune >"$TMP/prune-apply" 2>&1; then
    expect_contains "$TMP/prune-apply" "sync status=completed" "P3 sync --apply --prune runs sync"
    expect_contains "$TMP/prune-apply" "pruned 2 record(s)" "P3 prune reports deleted count"
    expect_contains "$TMP/prune-apply" "  deleted skill-0000000000000000" "P3 prune reports deleted ids"
    expect_contains "$TMP/prune-apply" "  deleted skill-ffffffffffffffff" "P3 prune reports second deleted id"
    if python3 - "$TMP/state.json" <<'PY'
import json, sys
st = json.load(open(sys.argv[1], encoding="utf-8"))
assert st["prune_calls"] == 1, st
assert st["deleted_ids"] == ["skill-0000000000000000", "skill-ffffffffffffffff"], st
assert st["sources"][0]["last_sync_count"] == 4, st
want = {"skill-" + n for n in ("fault-scoping", "joint-diagnosis", "report-draft", "knowledge-qa")}
assert set(st["agent_skills"]) == want, st["agent_skills"]
PY
    then ok "P3 prune state, bindings and last_sync_count preserved"; else bad "P3 prune state, bindings and last_sync_count preserved"; fi
else
    bad "P3 sync --apply --prune"
fi
if run_hub sync --apply --prune >"$TMP/prune-again" 2>&1; then
    expect_contains "$TMP/prune-again" "pruned 0 record(s)" "P4 second prune is idempotent"
    if python3 - "$TMP/state.json" <<'PY'
import json, sys
st = json.load(open(sys.argv[1], encoding="utf-8"))
assert st["prune_calls"] == 2 and len(st["deleted_ids"]) == 2, st
PY
    then ok "P4 second prune calls endpoint once more"; else bad "P4 second prune calls endpoint once more"; fi
else
    bad "P4 second prune is idempotent"
fi
set_state 'prune_fail=true'
if run_hub sync --apply --prune >"$TMP/prune-fail" 2>&1; then
    bad "P5 prune failure aborts with non-zero status"
else
    expect_contains "$TMP/prune-fail" "prune registry source: HTTP 502" "P5 prune failure reports HTTP 502"
    if python3 - "$TMP/state.json" <<'PY'
import json, sys
st = json.load(open(sys.argv[1], encoding="utf-8"))
assert st["prune_calls"] == 3 and len(st["deleted_ids"]) == 2, st
PY
    then ok "P5 prune failure deletes nothing further"; else bad "P5 prune failure deletes nothing further"; fi
fi
if "$SCRIPT" register --prune >"$TMP/prune-invalid" 2>&1; then
    bad "P6 --prune rejected on register"
else
    expect_contains "$TMP/prune-invalid" "--prune is only valid for sync or pull" "P6 --prune rejected on register"
fi

# H2: dangling ids (already deleted records) are removed, not accumulated.
set_state 'agent_skills=["skill-0000000000000000","skill-ffffffffffffffff","skill-fault-scoping","skill-joint-diagnosis","skill-report-draft","skill-knowledge-qa"]'
if run_hub bind-skills --apply >"$TMP/h2-bind" 2>&1; then
    expect_contains "$TMP/h2-bind" "removed dangling id skill-0000000000000000" "H2 reports first dangling id"
    expect_contains "$TMP/h2-bind" "removed dangling id skill-ffffffffffffffff" "H2 reports second dangling id"
    if python3 - "$TMP/state.json" <<'PY'
import json, sys
ids = json.load(open(sys.argv[1], encoding="utf-8"))["agent_skills"]
want = {"skill-" + n for n in ("fault-scoping", "joint-diagnosis", "report-draft", "knowledge-qa")}
assert len(ids) == 4 and set(ids) == want, ids
PY
    then ok "H2 bind self-heals dangling ids without growing the list"; else bad "H2 bind self-heals dangling ids without growing the list"; fi
else
    bad "H2 bind-skills --apply repairs dangling ids"
fi

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
