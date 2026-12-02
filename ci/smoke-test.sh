#!/usr/bin/env bash
# Read-only smoke test for Mosquizto backend (local Docker, preview Service, or active Service).
# Exit codes: 0 = all requested checks passed, 1 = smoke check failed, 2 = usage/config error.
set -euo pipefail

usage() {
    cat <<'EOF'
Usage: bash ci/smoke-test.sh BASE_URL [OPTIONS]

Verifies that mosquizto-backend starts up and serves key read-only endpoints
before promoting an Argo Rollouts preview revision to active.

Note: spring-boot-starter-actuator is not included in pom.xml, so /actuator/health
is not available; readiness and startup checks use GET /v3/api-docs.

Options:
  --wait-seconds N        Wait up to N seconds for GET /v3/api-docs to return 200 (default: 0)
  --timeout N             Per-request HTTP timeout in seconds (default: 10)
  --with-search           Also check GET /collection/search (requires SMOKE_USERNAME & SMOKE_PASSWORD)
  --with-recommendation   Also check GET /recommendation/collections (requires SMOKE_USERNAME & SMOKE_PASSWORD)
  --help, -h              Show this help message

Optional environment variables (for authenticated read-only checks):
  SMOKE_USERNAME          Demo username (never pass password in CLI arguments)
  SMOKE_PASSWORD          Demo password (Note: POST /auth/login is rate-limited to 10 req/60s)
  SMOKE_SEARCH_QUERY      Query parameter for --with-search (default: a)
EOF
}

if (( $# == 0 )); then
    echo 'ERROR: supply BASE_URL (e.g. http://localhost:8080); use --help.' >&2
    exit 2
fi

BASE_URL=''
WAIT_SECONDS='0'
HTTP_TIMEOUT='10'
WITH_SEARCH='false'
WITH_RECOMMENDATION='false'

while (( $# > 0 )); do
    case "$1" in
        --help|-h)
            usage
            exit 0
            ;;
        --wait-seconds)
            (( $# >= 2 )) || { echo 'ERROR: --wait-seconds requires an integer.' >&2; exit 2; }
            WAIT_SECONDS="$2"
            shift 2
            ;;
        --timeout)
            (( $# >= 2 )) || { echo 'ERROR: --timeout requires a positive integer.' >&2; exit 2; }
            HTTP_TIMEOUT="$2"
            shift 2
            ;;
        --with-search)
            WITH_SEARCH='true'
            shift
            ;;
        --with-recommendation)
            WITH_RECOMMENDATION='true'
            shift
            ;;
        -*)
            echo "ERROR: unknown option: $1" >&2
            exit 2
            ;;
        *)
            if [[ -n "$BASE_URL" ]]; then
                echo "ERROR: unexpected extra argument: $1" >&2
                exit 2
            fi
            BASE_URL="$1"
            shift
            ;;
    esac
done

if [[ -z "$BASE_URL" ]]; then
    echo 'ERROR: BASE_URL is required; use --help.' >&2
    exit 2
fi
if [[ ! "$BASE_URL" =~ ^https?:// ]]; then
    echo 'ERROR: BASE_URL must start with http:// or https://.' >&2
    exit 2
fi
if [[ ! "$WAIT_SECONDS" =~ ^[0-9]+$ ]]; then
    echo 'ERROR: --wait-seconds must be a non-negative integer.' >&2
    exit 2
fi
if [[ ! "$HTTP_TIMEOUT" =~ ^[1-9][0-9]*$ ]]; then
    echo 'ERROR: --timeout must be a positive integer.' >&2
    exit 2
fi

command -v python3 >/dev/null || { echo 'ERROR: python3 is required.' >&2; exit 2; }

if [[ ( -n "${SMOKE_USERNAME:-}" && -z "${SMOKE_PASSWORD:-}" ) || ( -z "${SMOKE_USERNAME:-}" && -n "${SMOKE_PASSWORD:-}" ) ]]; then
    echo 'ERROR: set both SMOKE_USERNAME and SMOKE_PASSWORD, or leave both unset.' >&2
    exit 2
fi

if [[ ( "$WITH_SEARCH" == 'true' || "$WITH_RECOMMENDATION" == 'true' ) && -z "${SMOKE_USERNAME:-}" ]]; then
    echo 'ERROR: --with-search and --with-recommendation require SMOKE_USERNAME and SMOKE_PASSWORD.' >&2
    exit 2
fi

python3 - "$BASE_URL" "$WAIT_SECONDS" "$HTTP_TIMEOUT" "$WITH_SEARCH" "$WITH_RECOMMENDATION" <<'PY'
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

base_url = sys.argv[1].rstrip("/")
wait_seconds = int(sys.argv[2])
timeout = int(sys.argv[3])
with_search = sys.argv[4] == "true"
with_recommendation = sys.argv[5] == "true"
username = os.environ.get("SMOKE_USERNAME", "")
password = os.environ.get("SMOKE_PASSWORD", "")
search_query = os.environ.get("SMOKE_SEARCH_QUERY", "a")


def http_request(method, path, headers=None, json_body=None):
    url = base_url + path
    req_headers = dict(headers or {})
    data = None
    if json_body is not None:
        data = json.dumps(json_body).encode("utf-8")
        req_headers.setdefault("Content-Type", "application/json")
    request = urllib.request.Request(url, data=data, headers=req_headers, method=method)
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            return response.status, response.read().decode("utf-8", errors="replace")
    except urllib.error.HTTPError as err:
        body = err.read().decode("utf-8", errors="replace") if err.fp else ""
        return err.code, body
    except (urllib.error.URLError, TimeoutError, OSError) as err:
        return None, str(err)


def fail(message):
    print(f"[FAIL] {message}", file=sys.stderr)
    sys.exit(1)


def ok(message):
    print(f"[PASS] {message}")


# 1. Wait for readiness and verify GET /v3/api-docs
deadline = time.monotonic() + wait_seconds
status, body = None, ""
while True:
    status, body = http_request("GET", "/v3/api-docs")
    if status == 200:
        break
    if time.monotonic() >= deadline:
        fail(f"GET /v3/api-docs did not return HTTP 200 (last status={status}, detail={body[:200]})")
    time.sleep(2)

try:
    openapi_doc = json.loads(body)
except json.JSONDecodeError as err:
    fail(f"GET /v3/api-docs did not return valid JSON: {err}")

if not isinstance(openapi_doc, dict) or not openapi_doc.get("openapi") or not isinstance(openapi_doc.get("paths"), dict) or not openapi_doc["paths"]:
    fail("GET /v3/api-docs JSON is missing 'openapi' version or non-empty 'paths'")
ok(f"GET /v3/api-docs -> 200 (OpenAPI {openapi_doc['openapi']}, {len(openapi_doc['paths'])} paths)")

# 2. Verify Swagger UI page
status, body = http_request("GET", "/swagger-ui/index.html")
if status != 200:
    fail(f"GET /swagger-ui/index.html expected 200, got {status}")
ok("GET /swagger-ui/index.html -> 200")

# 3. Verify Spring Security rejects unauthenticated access to protected API
status, body = http_request("GET", "/collection/public")
if status != 401:
    fail(f"Unauthenticated GET /collection/public expected 401, got {status}")
try:
    unauth_payload = json.loads(body)
except json.JSONDecodeError:
    unauth_payload = {}
if unauth_payload.get("code") != "UNAUTHORIZED":
    fail(f"Unauthenticated GET /collection/public expected code=UNAUTHORIZED, got {unauth_payload.get('code')!r}")
ok("GET /collection/public (unauthenticated) -> 401 UNAUTHORIZED")

# 4. Optional authenticated read-only checks (PostgreSQL, Redis, JWT, Meilisearch, Qdrant)
if username and password:
    status, body = http_request("POST", "/auth/login", json_body={"username": username, "password": password})
    if status != 200:
        fail(f"POST /auth/login expected 200, got {status}")
    try:
        login_payload = json.loads(body)
    except json.JSONDecodeError as err:
        fail(f"POST /auth/login did not return valid JSON: {err}")
    token = (login_payload.get("data") or {}).get("access_token")
    if login_payload.get("status") != 200 or not isinstance(token, str) or not token:
        fail("POST /auth/login response missing status=200 or data.access_token")
    ok("POST /auth/login -> 200 (JWT issued; token redacted)")

    auth_headers = {"Authorization": f"Bearer {token}"}

    status, body = http_request("GET", "/collection/public?page=1&size=5", headers=auth_headers)
    if status != 200:
        fail(f"Authenticated GET /collection/public expected 200, got {status}")
    try:
        pub_payload = json.loads(body)
    except json.JSONDecodeError as err:
        fail(f"GET /collection/public did not return valid JSON: {err}")
    if pub_payload.get("status") != 200:
        fail(f"GET /collection/public payload status expected 200, got {pub_payload.get('status')!r}")
    ok("GET /collection/public?page=1&size=5 (authenticated) -> 200")

    if with_search:
        q = urllib.parse.quote(search_query, safe="")
        status, body = http_request("GET", f"/collection/search?q={q}&page=1&size=5", headers=auth_headers)
        if status != 200:
            fail(f"GET /collection/search expected 200, got {status}")
        ok("GET /collection/search (Meilisearch) -> 200")

    if with_recommendation:
        status, body = http_request("GET", "/recommendation/collections?page=0&size=5", headers=auth_headers)
        if status != 200:
            fail(f"GET /recommendation/collections expected 200, got {status}")
        ok("GET /recommendation/collections (Qdrant/ONNX) -> 200")
else:
    print("[INFO] Skipping authenticated checks (set SMOKE_USERNAME and SMOKE_PASSWORD to enable).")

print("Smoke test PASSED.")
PY
