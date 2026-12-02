"""Offline unit tests for ci/ scripts using mock tools and a local HTTP server."""
import http.server
import json
import os
import shutil
import subprocess
import tempfile
import threading
import unittest
from pathlib import Path


@unittest.skipUnless(os.name == "posix" and shutil.which("bash"), "requires Linux/WSL Bash")
class ValidateGitopsOverlayTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="mosquizto ci ")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.ci_dir = Path(__file__).resolve().parents[1]
        self.script = self.ci_dir / "validate-gitops-overlay.sh"
        self.bin_dir = self.root / "bin"
        self.bin_dir.mkdir()

        self.gitops_repo = self.root / "gitops-repo"
        self.overlay = self.gitops_repo / "overlays" / "eks"
        self.overlay.mkdir(parents=True)
        (self.overlay / "kustomization.yaml").write_text("apiVersion: kustomize.config.k8s.io/v1beta1\nkind: Kustomization\n")
        subprocess.run(["git", "init", "-q", str(self.gitops_repo)], check=True)

        self.report_dir = self.root / "reports"
        self.rendered_yaml = (
            "apiVersion: argoproj.io/v1alpha1\n"
            "kind: Rollout\n"
            "metadata:\n"
            "  name: mosquizto-backend\n"
            "spec:\n"
            "  template:\n"
            "    spec:\n"
            "      containers:\n"
            "        - name: mosquizto-backend\n"
            "          image: 821278618825.dkr.ecr.us-east-1.amazonaws.com/mosquizto-backend@sha256:"
            + "a" * 64
            + "\n"
        )
        (self.root / "mock-rendered.yaml").write_text(self.rendered_yaml)

        self.env = dict(
            os.environ,
            PATH=str(self.bin_dir) + os.pathsep + os.environ["PATH"],
            MOCK_ROOT=str(self.root),
            PYTHONDONTWRITEBYTECODE="1",
        )

        self.command(
            "kustomize",
            """#!/usr/bin/env bash
set -eu
[[ ${MOCK_KUSTOMIZE_EXIT:-0} == 0 ]] || exit "$MOCK_KUSTOMIZE_EXIT"
cat "$MOCK_ROOT/mock-rendered.yaml"
""",
        )
        self.command(
            "kubeconform",
            """#!/usr/bin/env bash
set -eu
printf '%s\\n' "$@" > "$MOCK_ROOT/kubeconform-args.txt"
printf '{"resources": [], "summary": {"valid": 1, "invalid": 0, "errors": 0, "skipped": 0}}\\n'
exit "${MOCK_KUBECONFORM_EXIT:-0}"
""",
        )
        self.command(
            "checkov",
            """#!/usr/bin/env bash
set -eu
printf '%s\\n' "$@" > "$MOCK_ROOT/checkov-args.txt"
prev=''
for arg in "$@"; do
    if [[ $prev == --output-file-path ]]; then
        json_out="${arg#*,}"
        mkdir -p "$(dirname "$json_out")"
        printf '{"summary": {"passed": 10, "failed": 0}}\\n' > "$json_out"
    fi
    prev="$arg"
done
echo "checkov mock cli summary"
exit "${MOCK_CHECKOV_EXIT:-0}"
""",
        )

    def command(self, name, script):
        path = self.bin_dir / name
        path.write_text(script)
        path.chmod(0o700)

    def run_validate(self, *args, **extra_env):
        return subprocess.run(
            ["bash", str(self.script), *args],
            cwd="/tmp",
            env=dict(self.env, **extra_env),
            capture_output=True,
            text=True,
        )

    def test_happy_path_auto_detects_checkov_config_and_crd_catalog(self):
        cfg = self.gitops_repo / ".checkov.yaml"
        cfg.write_text("framework:\n  - kubernetes\n")
        expected_image = "821278618825.dkr.ecr.us-east-1.amazonaws.com/mosquizto-backend@sha256:" + "a" * 64

        result = self.run_validate("--expected-image", expected_image, str(self.overlay), str(self.report_dir))
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

        kc_args = (self.root / "kubeconform-args.txt").read_text()
        self.assertIn("-strict", kc_args)
        self.assertIn("datreeio/CRDs-catalog", kc_args)

        ckv_args = (self.root / "checkov-args.txt").read_text()
        self.assertIn("--config-file", ckv_args)
        self.assertIn(str(cfg.resolve()), ckv_args)
        self.assertIn("--framework", ckv_args)
        self.assertIn("kubernetes", ckv_args)

        summary = json.loads((self.report_dir / "validation-summary.json").read_text())
        self.assertEqual(summary["status"], "passed")
        self.assertEqual(summary["image_verified"], "passed")
        self.assertEqual(summary["kubeconform_exit_code"], 0)
        self.assertEqual(summary["checkov_exit_code"], 0)
        self.assertTrue((self.report_dir / "kubeconform-report.json").is_file())
        self.assertTrue((self.report_dir / "checkov-report.json").is_file())
        self.assertTrue((self.report_dir / "rendered-overlay.yaml").is_file())

    def test_missing_expected_image_fails_closed(self):
        wrong_image = "821278618825.dkr.ecr.us-east-1.amazonaws.com/mosquizto-backend@sha256:" + "b" * 64
        result = self.run_validate("--expected-image", wrong_image, str(self.overlay), str(self.report_dir))
        self.assertEqual(result.returncode, 10, result.stdout + result.stderr)
        summary = json.loads((self.report_dir / "validation-summary.json").read_text())
        self.assertEqual(summary["status"], "failed")
        self.assertEqual(summary["image_verified"], "failed")

    def test_kubeconform_failure_blocks_and_still_runs_checkov(self):
        result = self.run_validate(str(self.overlay), str(self.report_dir), MOCK_KUBECONFORM_EXIT="1")
        self.assertEqual(result.returncode, 10, result.stdout + result.stderr)
        summary = json.loads((self.report_dir / "validation-summary.json").read_text())
        self.assertEqual(summary["status"], "failed")
        self.assertEqual(summary["kubeconform_exit_code"], 1)
        self.assertEqual(summary["checkov_exit_code"], 0)
        self.assertTrue((self.report_dir / "checkov-report.json").is_file())

    def test_checkov_failure_blocks_commit_push(self):
        result = self.run_validate(str(self.overlay), str(self.report_dir), MOCK_CHECKOV_EXIT="1")
        self.assertEqual(result.returncode, 10, result.stdout + result.stderr)
        summary = json.loads((self.report_dir / "validation-summary.json").read_text())
        self.assertEqual(summary["status"], "failed")
        self.assertEqual(summary["kubeconform_exit_code"], 0)
        self.assertEqual(summary["checkov_exit_code"], 1)

    def test_kustomize_failure_stops_immediately(self):
        result = self.run_validate(str(self.overlay), str(self.report_dir), MOCK_KUSTOMIZE_EXIT="1")
        self.assertEqual(result.returncode, 10, result.stdout + result.stderr)
        self.assertFalse((self.report_dir / "rendered-overlay.yaml").exists())

    def test_invalid_arguments_return_usage_error(self):
        self.assertEqual(self.run_validate().returncode, 2)
        self.assertEqual(self.run_validate(str(self.root / "nonexistent")).returncode, 2)


class _MockBackendHandler(http.server.BaseHTTPRequestHandler):
    state = {}

    def log_message(self, format, *args):
        return

    def _send(self, code, payload, content_type="application/json"):
        body = payload if isinstance(payload, bytes) else json.dumps(payload).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        auth = self.headers.get("Authorization", "")
        if self.path == "/v3/api-docs":
            code = self.state.get("openapi_code", 200)
            self._send(code, {"openapi": "3.0.1", "paths": {"/auth/login": {}}})
        elif self.path == "/swagger-ui/index.html":
            self._send(200, b"<html>Swagger UI</html>", content_type="text/html")
        elif self.path.startswith("/collection/public"):
            if auth == "Bearer secret-jwt-token-value":
                self._send(200, {"status": 200, "message": "Success", "data": {"items": []}})
            else:
                code = self.state.get("unauth_code", 401)
                self._send(code, {"status": code, "code": "UNAUTHORIZED"})
        elif self.path.startswith("/collection/search"):
            if auth == "Bearer secret-jwt-token-value":
                self._send(200, {"status": 200, "message": "Success", "data": {"hits": []}})
            else:
                self._send(401, {"status": 401, "code": "UNAUTHORIZED"})
        elif self.path.startswith("/recommendation/collections"):
            if auth == "Bearer secret-jwt-token-value":
                self._send(200, {"status": 200, "message": "Recommended collection", "data": {"items": []}})
            else:
                self._send(401, {"status": 401, "code": "UNAUTHORIZED"})
        else:
            self._send(404, {"status": 404, "code": "NOT_FOUND"})

    def do_POST(self):
        if self.path == "/auth/login":
            length = int(self.headers.get("Content-Length", "0"))
            body = json.loads(self.rfile.read(length).decode("utf-8"))
            if body.get("username") == "demo_user" and body.get("password") == "super-secret-pass":
                self._send(
                    200,
                    {
                        "status": 200,
                        "message": "Login successfully",
                        "data": {
                            "user_id": 1,
                            "access_token": "secret-jwt-token-value",
                            "refresh_token": "secret-refresh-token",
                        },
                    },
                )
            else:
                self._send(401, {"status": 401, "code": "INVALID_CREDENTIALS"})
        else:
            self._send(404, {"status": 404})


@unittest.skipUnless(os.name == "posix" and shutil.which("bash"), "requires Linux/WSL Bash")
class SmokeTestScriptTests(unittest.TestCase):
    def setUp(self):
        self.ci_dir = Path(__file__).resolve().parents[1]
        self.script = self.ci_dir / "smoke-test.sh"
        self.askpass = self.ci_dir / "git-askpass.sh"
        _MockBackendHandler.state = {"openapi_code": 200, "unauth_code": 401}
        self.server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), _MockBackendHandler)
        self.port = self.server.server_address[1]
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.addCleanup(self.server.shutdown)
        self.addCleanup(self.server.server_close)
        self.base_url = f"http://127.0.0.1:{self.port}"

    def run_smoke(self, *args, **extra_env):
        env = {k: v for k, v in os.environ.items() if not k.startswith("SMOKE_")}
        env.update(extra_env)
        return subprocess.run(["bash", str(self.script), *args], capture_output=True, text=True, env=env)

    def test_unauthenticated_smoke_passes(self):
        result = self.run_smoke(self.base_url)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("Smoke test PASSED.", result.stdout)

    def test_authenticated_full_smoke_passes_without_leaking_secrets(self):
        result = self.run_smoke(
            self.base_url,
            "--with-search",
            "--with-recommendation",
            SMOKE_USERNAME="demo_user",
            SMOKE_PASSWORD="super-secret-pass",
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        combined = result.stdout + result.stderr
        self.assertNotIn("super-secret-pass", combined)
        self.assertNotIn("secret-jwt-token-value", combined)
        self.assertIn("GET /collection/search (Meilisearch) -> 200", result.stdout)
        self.assertIn("GET /recommendation/collections (Qdrant/ONNX) -> 200", result.stdout)

    def test_unprotected_endpoint_or_bad_login_fails(self):
        _MockBackendHandler.state["unauth_code"] = 200
        self.assertEqual(self.run_smoke(self.base_url).returncode, 1)

        _MockBackendHandler.state["unauth_code"] = 401
        bad_login = self.run_smoke(self.base_url, SMOKE_USERNAME="demo_user", SMOKE_PASSWORD="wrong")
        self.assertEqual(bad_login.returncode, 1)

    def test_search_flag_requires_credentials(self):
        result = self.run_smoke(self.base_url, "--with-search")
        self.assertEqual(result.returncode, 2)

    def test_git_askpass_contract(self):
        env = dict(os.environ, GITHUB_PAT="test-pat-123")
        u = subprocess.run(["bash", str(self.askpass), "Username for 'https://github.com':"], capture_output=True, text=True, env=env)
        p = subprocess.run(["bash", str(self.askpass), "Password for 'https://github.com':"], capture_output=True, text=True, env=env)
        self.assertEqual(u.returncode, 0)
        self.assertEqual(u.stdout.strip(), "x-access-token")
        self.assertEqual(p.returncode, 0)
        self.assertEqual(p.stdout.strip(), "test-pat-123")


if __name__ == "__main__":
    unittest.main()
