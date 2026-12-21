#!/usr/bin/env bash
# Optional docker smoke test: exercises the real docker commands behind
# `install --apply` and container-side `pull --apply` (including the root chmod
# that fixes docker cp's host-uid ownership) against throwaway non-root
# containers. The regular `make verify` suite stays docker-free.
set -euo pipefail

export no_proxy='*' NO_PROXY='*'

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/scripts/agenthub-skill-source.sh"
IMAGE="${DOCKER_SMOKE_IMAGE:-debian:bookworm-slim}"
TMP="$(mktemp -d)"
HUB_CONTAINER="agentskill-smoke-hub-$$"
AGENT_CONTAINER="agentskill-smoke-agent-$$"
HUB_VOLUME="agentskill-smoke-hub-files-$$"
AGENT_VOLUME="agentskill-smoke-agent-skills-$$"
SERVER_PID=""
pass=0
fail=0

ok()  { printf 'ok   %s\n' "$1"; pass=$((pass + 1)); }
bad() { printf 'FAIL %s\n' "$1"; fail=$((fail + 1)); }
cleanup() {
    if [ -n "$SERVER_PID" ]; then kill "$SERVER_PID" 2>/dev/null || true; fi
    docker rm -f "$HUB_CONTAINER" "$AGENT_CONTAINER" >/dev/null 2>&1 || true
    docker volume rm "$HUB_VOLUME" "$AGENT_VOLUME" >/dev/null 2>&1 || true
    rm -rf "$TMP"
}
trap cleanup EXIT

if ! command -v docker >/dev/null 2>&1 || ! docker info >/dev/null 2>&1; then
    echo "docker-smoke: docker unavailable; skipped" >&2
    exit 0
fi
if ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
    if ! docker pull "$IMAGE" >/dev/null 2>&1; then
        echo "docker-smoke: cannot obtain image $IMAGE; skipped" >&2
        exit 0
    fi
fi

# --- install --apply against a throwaway non-root agenthub container --------
docker volume create "$HUB_VOLUME" >/dev/null
docker run --rm -v "$HUB_VOLUME:/v" "$IMAGE" chown 10001:10001 /v >/dev/null
docker run -d --name "$HUB_CONTAINER" --user 10001:10001 \
    -v "$HUB_VOLUME:/var/lib/agenthub/files" "$IMAGE" sleep 300 >/dev/null
if AGENTHUB_CONTAINER="$HUB_CONTAINER" \
    "$SCRIPT" install --apply >"$TMP/install.log" 2>&1; then
    ok "install --apply docker exec/cp body"
else
    bad "install --apply docker exec/cp body"
fi
for name in fault-scoping joint-diagnosis report-draft knowledge-qa; do
    if docker exec "$HUB_CONTAINER" test -r "/var/lib/agenthub/files/agentskill/skills/$name/SKILL.md"; then
        ok "install --apply $name readable by container user"
    else
        bad "install --apply $name readable by container user"
    fi
done

# --- small mock agenthub for container-side pull ----------------------------
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')"
HUB="http://127.0.0.1:$PORT"
python3 - "$ROOT" "$PORT" >"$TMP/server.log" 2>&1 <<'PY' &
import hashlib, http.server, json, os, sys, urllib.parse
root, port = sys.argv[1], int(sys.argv[2])
names = sorted(os.listdir(os.path.join(root, "skills")))

def rows():
    out = []
    for name in names:
        raw = open(os.path.join(root, "skills", name, "SKILL.md"), "rb").read()
        out.append({"name": name, "id": "skill-" + name, "version": "1.0.0",
                    "content": raw.decode("utf-8"), "bytes": len(raw),
                    "sha256": hashlib.sha256(raw).hexdigest()})
    return out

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
        qs = urllib.parse.parse_qs(u.query)
        if u.path == "/api/resources":
            kind = (qs.get("kind") or [""])[0]
            if kind == "skill":
                rs = rows()
                self.send_json(200, {"resources": [
                    {"name": r["name"], "id": r["id"], "version": r["version"]}
                    for r in rs], "total": len(rs)})
            else:
                self.send_json(200, {"resources": [], "total": 0})
            return
        if u.path.startswith("/api/resources/") and u.path.endswith("/manual"):
            rid = u.path.split("/")[3]
            row = next((r for r in rows() if r["id"] == rid), None)
            if row is None:
                self.send_json(404, {"error": "no manual"})
                return
            self.send_json(200, {"resource_id": rid, "name": row["name"],
                                 "version": row["version"], "content": row["content"],
                                 "bytes": row["bytes"], "sha256": row["sha256"]})
            return
        if u.path == "/api/registry-sources":
            self.send_json(200, {"sources": [{"id": "src-1", "namespace": "agentskill",
                                              "name": "agentskill", "last_sync_count": 4}]})
            return
        self.send_json(404, {"error": "not found"})

http.server.ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
PY
SERVER_PID=$!
for _ in $(seq 1 50); do
    if curl -sf "$HUB/api/registry-sources" >/dev/null 2>&1; then break; fi
    sleep 0.1
done

docker volume create "$AGENT_VOLUME" >/dev/null
docker run -d --name "$AGENT_CONTAINER" --user 10001:10001 \
    -v "$AGENT_VOLUME:/app/.aria/skills" "$IMAGE" sleep 300 >/dev/null
if AGENTHUB_URL="$HUB" AGENTHUB_API_KEY=smoke-key AGENT_CONTAINER="$AGENT_CONTAINER" \
    "$SCRIPT" pull --apply >"$TMP/pull.log" 2>&1; then
    ok "pull --apply container write + root chmod body"
else
    bad "pull --apply container write + root chmod body"
fi
for name in fault-scoping joint-diagnosis report-draft knowledge-qa; do
    if docker exec "$AGENT_CONTAINER" sh -c \
        "test -r /app/.aria/skills/$name/SKILL.md && \
         test \"\$(stat -c %a /app/.aria/skills/$name)\" = 755 && \
         test \"\$(stat -c %a /app/.aria/skills/$name/SKILL.md)\" = 644"; then
        ok "pull --apply $name container-readable with 0755/0644"
    else
        bad "pull --apply $name container-readable with 0755/0644"
    fi
done
if docker exec "$AGENT_CONTAINER" test -r /app/.aria/skills/.agenthub-skills.json; then
    ok "pull --apply manifest container-readable"
else
    bad "pull --apply manifest container-readable"
fi
if AGENTHUB_URL="$HUB" AGENTHUB_API_KEY=smoke-key AGENT_CONTAINER="$AGENT_CONTAINER" \
    "$SCRIPT" pull --apply >"$TMP/pull2.log" 2>&1 && \
    grep -qF "no skill changed" "$TMP/pull2.log"; then
    ok "second container pull reads manifest and is idempotent"
else
    bad "second container pull reads manifest and is idempotent"
fi

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
