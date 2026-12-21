#!/usr/bin/env bash
#
# Integration test for .github/scripts/prune-rpn-tags.sh against a local mock
# of the Docker Hub API (python3 http.server). Covers retention, pagination,
# auth failure, delete failure and the KEEP guard. Needs bash, curl, jq,
# python3; no network or Docker.
#
# Usage: scripts/test-prune.sh

# No -e: each case captures and checks its own exit code.
set -uo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
pruner="${root}/.github/scripts/prune-rpn-tags.sh"
work="$(mktemp -d)"
server_pid=""
# shellcheck disable=SC2317,SC2329  # invoked via trap
cleanup() {
  if [[ -n "$server_pid" ]]; then
    kill "$server_pid" 2>/dev/null || true
  fi
  rm -rf "$work"
}
trap cleanup EXIT

cat > "${work}/mock.py" <<'PY'
import json, os, sys
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import urlparse, parse_qs

state_dir = sys.argv[1]
def cfg(name, default=""):
    p = os.path.join(state_dir, name)
    return open(p).read().strip() if os.path.exists(p) else default

class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def send(self, code, body=None):
        data = json.dumps(body or {}).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)
    def do_POST(self):
        self.rfile.read(int(self.headers.get("Content-Length", 0)))
        if cfg("login") == "fail":
            return self.send(401, {"detail": "bad credentials"})
        self.send(200, {"token": "tok"})
    def do_GET(self):
        u = urlparse(self.path)
        if cfg("list_auth") == "required" and self.headers.get("Authorization") != "Bearer tok":
            return self.send(401)
        tags = json.load(open(os.path.join(state_dir, "tags.json")))
        page = int(parse_qs(u.query).get("page", ["1"])[0])
        size = 2
        chunk = tags[(page - 1) * size: page * size]
        nxt = None
        if page * size < len(tags):
            nxt = "http://%s%s?page_size=2&name=rpn-&page=%d" % (self.headers["Host"], u.path, page + 1)
        self.send(200, {"results": chunk, "next": nxt})
    def do_DELETE(self):
        tag = self.path.rstrip("/").rsplit("/", 1)[-1]
        with open(os.path.join(state_dir, "deleted"), "a") as f:
            f.write(tag + "\n")
        if self.headers.get("Authorization") != "Bearer tok" or cfg("delete") == "fail":
            return self.send(403)
        self.send(204)

HTTPServer(("127.0.0.1", int(sys.argv[2])), H).serve_forever()
PY

port="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
state="${work}/state"
mkdir -p "$state"
python3 "${work}/mock.py" "$state" "$port" &
server_pid=$!
for _ in $(seq 50); do
  curl -s -o /dev/null "http://127.0.0.1:${port}/" -X POST -d '{}' && break
  sleep 0.1
done

fail=0
check() {
  local name="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then
    printf 'ok   %s\n' "$name"
  else
    printf 'FAIL %s\n  want: %q\n  got:  %q\n' "$name" "$expected" "$actual"
    fail=1
  fi
}

# reset <tag-count> : tags rpn-01 (oldest) .. rpn-NN (newest), plus a non-rpn tag
reset() {
  rm -f "${state:?}"/*
  python3 - "$1" > "${state}/tags.json" <<'PY'
import json, sys
n = int(sys.argv[1])
tags = [{"name": "rpn-%02d" % i, "last_updated": "2026-01-%02dT00:00:00Z" % i} for i in range(1, n + 1)]
tags.reverse()  # Docker Hub lists newest first
tags.insert(1, {"name": "latest", "last_updated": "2026-02-01T00:00:00Z"})
print(json.dumps(tags))
PY
}

run() {
  IMAGE=me/img DOCKERHUB_USERNAME=u DOCKERHUB_TOKEN=p \
    HUB_API="http://127.0.0.1:${port}" KEEP_RPN_TAGS="$1" \
    bash "$pruner" > "${work}/out" 2>&1
}
deleted() { sort "${state}/deleted" 2>/dev/null | tr '\n' ' '; }

# Retention across pages: 5 rpn tags, keep 2 -> delete the 3 oldest only.
reset 5
run 2; rc=$?
check "retention exit code" 0 "$rc"
check "retention deletes oldest" "rpn-01 rpn-02 rpn-03 " "$(deleted)"

# Under the retention window nothing is deleted.
reset 3
run 10; rc=$?
check "under window exit code" 0 "$rc"
check "under window deletes nothing" "" "$(deleted)"

# Unauthenticated listing refused -> falls back to the bearer token.
reset 4
echo required > "${state}/list_auth"
run 3; rc=$?
check "auth fallback exit code" 0 "$rc"
check "auth fallback deletes oldest" "rpn-01 " "$(deleted)"

# Login failure -> skip without error.
reset 4
echo fail > "${state}/login"
run 1; rc=$?
check "login failure exit code" 0 "$rc"
check "login failure deletes nothing" "" "$(deleted)"

# Delete refused -> warn and exit 1 (the workflow step is continue-on-error).
reset 3
echo fail > "${state}/delete"
run 1; rc=$?
check "delete failure exit code" 1 "$rc"
grep -q 'lack delete scope' "${work}/out" && msg=yes || msg=no
check "delete failure warns" yes "$msg"

# KEEP=0 and junk values are refused before any API call.
for keep in 0 -1 abc; do
  reset 3
  run "$keep"; rc=$?
  check "KEEP=${keep} refused" "1 " "${rc} $(deleted)"
done

exit "$fail"
