#!/usr/bin/env bash
# Render a Kustomize overlay and validate it with kubeconform and Checkov.
# Exit codes: 0 = passed, 10 = validation/policy check failed, 2 = usage/tool error.
set -euo pipefail

usage() {
    cat <<'EOF'
Usage: bash ci/validate-gitops-overlay.sh [--expected-image IMAGE_REF] OVERLAY_DIR [REPORT_DIR]

Renders OVERLAY_DIR with kustomize, verifies the rendered manifest contains
IMAGE_REF when supplied, validates schemas with kubeconform (including CRD
schemas for Argo Rollouts), and scans with Checkov before allowing GitOps commit/push.

Optional environment variables:
  KUBECONFORM_CRD_CATALOG       Schema template URL for CRDs
                                (default: Datree CRDs-catalog for Argo Rollouts/CD;
                                 set to empty string to disable remote CRD lookup)
  KUBECONFORM_LOCAL_SCHEMA_DIR  Optional local CRD schema directory
  KUBECONFORM_KUBERNETES_VERSION Optional Kubernetes version for kubeconform
  CHECKOV_CONFIG_FILE           Explicit Checkov config file; otherwise auto-detects
                                .checkov.yaml or .checkov.yml at the GitOps repo root
EOF
}

EXPECTED_IMAGE=''
while (( $# > 0 )); do
    case "$1" in
        --help|-h)
            usage
            exit 0
            ;;
        --expected-image)
            (( $# >= 2 )) || { echo 'ERROR: --expected-image requires a value.' >&2; exit 2; }
            EXPECTED_IMAGE="$2"
            shift 2
            ;;
        -*)
            echo "ERROR: unknown option: $1" >&2
            exit 2
            ;;
        *)
            break
            ;;
    esac
done

if (( $# < 1 || $# > 2 )); then
    echo 'ERROR: expected OVERLAY_DIR and optional REPORT_DIR; use --help.' >&2
    exit 2
fi

OVERLAY_DIR="$1"
if [[ ! -d "$OVERLAY_DIR" ]]; then
    echo "ERROR: overlay directory not found: $OVERLAY_DIR" >&2
    exit 2
fi
OVERLAY_DIR="$(cd -- "$OVERLAY_DIR" && pwd)"

if (( $# == 2 )); then
    REPORT_DIR="$2"
else
    PROJECT_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
    REPORT_DIR="$PROJECT_ROOT/target/security-reports/gitops"
fi
mkdir -p "$REPORT_DIR"
REPORT_DIR="$(cd -- "$REPORT_DIR" && pwd)"

for tool in kustomize kubeconform checkov python3; do
    command -v "$tool" >/dev/null || { echo "ERROR: missing required tool: $tool" >&2; exit 2; }
done

RENDERED_YAML="$REPORT_DIR/rendered-overlay.yaml"
KUBECONFORM_REPORT="$REPORT_DIR/kubeconform-report.json"
CHECKOV_REPORT="$REPORT_DIR/checkov-report.json"
SUMMARY_JSON="$REPORT_DIR/validation-summary.json"

# Clear previous artifacts so a failed step cannot reuse stale results.
rm -f -- "$RENDERED_YAML" "$KUBECONFORM_REPORT" "$CHECKOV_REPORT" "$SUMMARY_JSON"

# Resolve GitOps repository root (for auto-detecting .checkov.yaml or schemas/).
GITOPS_ROOT="$OVERLAY_DIR"
if command -v git >/dev/null && git -C "$OVERLAY_DIR" rev-parse --show-toplevel >/dev/null 2>&1; then
    GITOPS_ROOT="$(git -C "$OVERLAY_DIR" rev-parse --show-toplevel)"
fi

echo "1/3 Rendering Kustomize overlay: $OVERLAY_DIR"
if ! kustomize build "$OVERLAY_DIR" > "$RENDERED_YAML"; then
    echo 'ERROR: kustomize build failed.' >&2
    rm -f -- "$RENDERED_YAML"
    exit 10
fi
if [[ ! -s "$RENDERED_YAML" ]]; then
    echo 'ERROR: kustomize build produced empty output.' >&2
    exit 10
fi

IMAGE_VERIFIED='skipped'
if [[ -n "$EXPECTED_IMAGE" ]]; then
    if python3 - "$RENDERED_YAML" "$EXPECTED_IMAGE" <<'PY'
import sys
from pathlib import Path

rendered = Path(sys.argv[1]).read_text(encoding="utf-8")
expected = sys.argv[2]
matched = any(
    line.strip() in (f"image: {expected}", f"image: '{expected}'", f'image: "{expected}"')
    for line in rendered.splitlines()
)
sys.exit(0 if matched else 1)
PY
    then
        IMAGE_VERIFIED='passed'
        echo "Verified expected image in rendered overlay: $EXPECTED_IMAGE"
    else
        IMAGE_VERIFIED='failed'
        python3 - "$SUMMARY_JSON" "$OVERLAY_DIR" "$EXPECTED_IMAGE" <<'PY'
import datetime as dt
import json
import sys
from pathlib import Path

summary = {
    "evaluated_at": dt.datetime.now(dt.timezone.utc).isoformat(),
    "overlay_dir": sys.argv[2],
    "expected_image": sys.argv[3],
    "image_verified": "failed",
    "kubeconform_exit_code": None,
    "checkov_exit_code": None,
    "checkov_config": None,
    "status": "failed",
    "error": "rendered overlay does not contain expected image",
}
Path(sys.argv[1]).write_text(json.dumps(summary, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
PY
        echo "ERROR: rendered overlay does not contain expected image: $EXPECTED_IMAGE" >&2
        echo 'Hint: if the workload uses Argo Rollouts (kind: Rollout), ensure kustomization.yaml configures rollout-transform.yaml.' >&2
        exit 10
    fi
fi

# 2/3 Schema validation with kubeconform (strict, with CRD catalog for Argo Rollouts).
CRD_CATALOG="${KUBECONFORM_CRD_CATALOG-https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json}"
kubeconform_args=(-strict -summary -output json -schema-location default)

LOCAL_SCHEMA_DIR="${KUBECONFORM_LOCAL_SCHEMA_DIR:-}"
if [[ -z "$LOCAL_SCHEMA_DIR" && -d "$GITOPS_ROOT/schemas" ]]; then
    LOCAL_SCHEMA_DIR="$GITOPS_ROOT/schemas"
fi
if [[ -n "$LOCAL_SCHEMA_DIR" ]]; then
    kubeconform_args+=(-schema-location "$LOCAL_SCHEMA_DIR/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json")
fi
if [[ -n "$CRD_CATALOG" ]]; then
    kubeconform_args+=(-schema-location "$CRD_CATALOG")
fi
if [[ -n "${KUBECONFORM_KUBERNETES_VERSION:-}" ]]; then
    kubeconform_args+=(-kubernetes-version "$KUBECONFORM_KUBERNETES_VERSION")
fi
kubeconform_args+=("$RENDERED_YAML")

echo "2/3 Validating Kubernetes/CRD schemas with kubeconform..."
kubeconform_status=0
kubeconform "${kubeconform_args[@]}" > "$KUBECONFORM_REPORT" || kubeconform_status=$?
echo "kubeconform finished (exit=${kubeconform_status}); report: $KUBECONFORM_REPORT"

# 3/3 Security & misconfiguration scan with Checkov.
CHECKOV_CONFIG="${CHECKOV_CONFIG_FILE:-}"
if [[ -z "$CHECKOV_CONFIG" ]]; then
    if [[ -f "$GITOPS_ROOT/.checkov.yaml" ]]; then
        CHECKOV_CONFIG="$GITOPS_ROOT/.checkov.yaml"
    elif [[ -f "$GITOPS_ROOT/.checkov.yml" ]]; then
        CHECKOV_CONFIG="$GITOPS_ROOT/.checkov.yml"
    fi
fi

checkov_args=()
if [[ -n "$CHECKOV_CONFIG" ]]; then
    [[ -f "$CHECKOV_CONFIG" ]] || { echo "ERROR: Checkov config not found: $CHECKOV_CONFIG" >&2; exit 2; }
    checkov_args+=(--config-file "$CHECKOV_CONFIG")
    echo "Using Checkov config: $CHECKOV_CONFIG"
fi
checkov_args+=(
    -f "$RENDERED_YAML"
    --framework kubernetes
    --compact
    -o cli
    -o json
    --output-file-path "console,$CHECKOV_REPORT"
)

echo "3/3 Scanning rendered overlay with Checkov..."
checkov_status=0
checkov "${checkov_args[@]}" || checkov_status=$?
echo "Checkov finished (exit=${checkov_status}); report: $CHECKOV_REPORT"

overall_status='passed'
if (( kubeconform_status != 0 || checkov_status != 0 )); then
    overall_status='failed'
fi

python3 - "$SUMMARY_JSON" "$OVERLAY_DIR" "$EXPECTED_IMAGE" "$IMAGE_VERIFIED" \
    "$kubeconform_status" "$checkov_status" "$CHECKOV_CONFIG" "$overall_status" <<'PY'
import datetime as dt
import json
import sys
from pathlib import Path

summary = {
    "evaluated_at": dt.datetime.now(dt.timezone.utc).isoformat(),
    "overlay_dir": sys.argv[2],
    "expected_image": sys.argv[3] or None,
    "image_verified": sys.argv[4],
    "kubeconform_exit_code": int(sys.argv[5]),
    "checkov_exit_code": int(sys.argv[6]),
    "checkov_config": sys.argv[7] or None,
    "status": sys.argv[8],
}
Path(sys.argv[1]).write_text(json.dumps(summary, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
PY

if [[ "$overall_status" != 'passed' ]]; then
    echo "ERROR: GitOps overlay validation failed (kubeconform=${kubeconform_status}, checkov=${checkov_status}). Blocking commit/push." >&2
    exit 10
fi

echo "GitOps overlay validation PASSED (kubeconform=0, checkov=0)."
