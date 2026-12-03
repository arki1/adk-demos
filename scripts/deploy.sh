#!/usr/bin/env bash
set -euo pipefail

# Deployment script for ADK Product Designer (Agent Engine + Cloud Run).
# Resolves the monthly GCP project automatically using the template
# bill-arki1-<yy>-<mm> (e.g. bill-arki1-26-12) unless PROJECT_ID is set.

usage() {
    cat <<EOF
Deployment script. Use: $0 [OPTIONS] <agent | frontend | all>

Options:
  -p, --project ID   Override target GCP project (default: bill-arki1-<yy>-<mm>)
  -r, --region REG   Override GCP region (default: us-central1)
      --dry-run      Print resolved configuration and commands without deploying
  -h, --help         Show this help message
EOF
}

DRY_RUN="${DRY_RUN:-false}"
TARGET=""

while [ $# -gt 0 ]; do
    case "$1" in
        -p|--project)
            PROJECT_ID="${2:?Missing value for --project}"
            shift 2
            ;;
        -r|--region)
            REGION="${2:?Missing value for --region}"
            shift 2
            ;;
        --dry-run)
            DRY_RUN="true"
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        agent|front|frontend|all)
            if [ -n "${TARGET}" ]; then
                echo "Error: multiple targets specified ('${TARGET}' and '$1')." >&2
                exit 1
            fi
            TARGET="$1"
            shift
            ;;
        *)
            echo "Unknown argument: $1" >&2
            usage >&2
            exit 1
            ;;
    esac
done

if [ -z "${TARGET}" ]; then
    usage >&2
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${ROOT_DIR}"

# Prefer local virtualenv if available and not already on PATH.
if [ -x "${ROOT_DIR}/.env/bin/adk" ] && ! command -v adk >/dev/null 2>&1; then
    export PATH="${ROOT_DIR}/.env/bin:${PATH}"
fi

find_python() {
    local candidate
    for candidate in \
        "$(command -v python3 2>/dev/null || true)" \
        "${ROOT_DIR}/.env/bin/python3" \
        "/usr/lib/google-cloud-sdk/platform/bundledpythonunix/bin/python3" \
        "/usr/local/google-cloud-sdk/platform/bundledpythonunix/bin/python3"; do
        if [ -n "${candidate}" ] && [ -x "${candidate}" ]; then
            echo "${candidate}"
            return 0
        fi
    done
    echo "Error: python3 interpreter not found." >&2
    return 1
}

PYTHON_BIN="$(find_python)"

resolve_monthly_project_id() {
    local prefix="${PROJECT_PREFIX:-bill-arki1}"
    local suffix="${PROJECT_YY_MM:-$(date -u +%y-%m)}"
    echo "${prefix}-${suffix}"
}

export PROJECT_ID="${PROJECT_ID:-$(resolve_monthly_project_id)}"
export REGION="${REGION:-us-central1}"
export BUCKET="${BUCKET:-gs://${PROJECT_ID}-adk}"
export AGENT_DISPLAY_NAME="${AGENT_DISPLAY_NAME:-Product Designer}"
export SERVICE_NAME="${SERVICE_NAME:-product-designer}"

run_cmd() {
    if [ "${DRY_RUN}" = "true" ]; then
        printf '[dry-run]'
        printf ' %q' "$@"
        printf '\n'
    else
        "$@"
    fi
}

get_access_token() {
    if command -v gcloud >/dev/null 2>&1; then
        gcloud auth print-access-token
        return 0
    fi
    "${PYTHON_BIN}" -c '
import google.auth
from google.auth.transport.requests import Request
creds, _ = google.auth.default(scopes=["https://www.googleapis.com/auth/cloud-platform"])
creds.refresh(Request())
print(creds.token)
'
}

fetch_engine_id() {
    if [ "${DRY_RUN}" = "true" ]; then
        echo "${ENGINE_ID:-}"
        return 0
    fi
    local token
    token="$(get_access_token)"
    "${PYTHON_BIN}" -c '
import json, sys, urllib.parse, urllib.request
project, region, display_name, token = sys.argv[1:5]
flt = urllib.parse.quote(f"displayName=\"{display_name}\"")
url = f"https://aiplatform.googleapis.com/v1beta1/projects/{project}/locations/{region}/reasoningEngines?filter={flt}"
req = urllib.request.Request(url, headers={
    "Authorization": f"Bearer {token}",
    "Accept": "application/json",
})
with urllib.request.urlopen(req, timeout=30) as resp:
    data = json.load(resp)
engines = data.get("reasoningEngines") or []
if engines:
    parts = engines[0].get("name", "").split("/")
    if len(parts) >= 6:
        print(parts[5])
' "${PROJECT_ID}" "${REGION}" "${AGENT_DISPLAY_NAME}" "${token}"
}

ensure_staging_bucket() {
    if [ "${DRY_RUN}" = "true" ]; then
        echo "[dry-run] ensure bucket ${BUCKET} exists in ${PROJECT_ID}"
        return 0
    fi
    if command -v gcloud >/dev/null 2>&1; then
        gcloud storage buckets describe "${BUCKET}" --project="${PROJECT_ID}" --format='value(name)' >/dev/null 2>&1 || \
            gcloud storage buckets create "${BUCKET}" --project="${PROJECT_ID}" --location="${REGION}"
        return 0
    fi
    "${PYTHON_BIN}" -c '
import sys
from google.cloud import storage
from google.api_core.exceptions import NotFound
project, region, bucket_uri = sys.argv[1:4]
bucket_name = bucket_uri.removeprefix("gs://")
client = storage.Client(project=project)
try:
    client.get_bucket(bucket_name)
except NotFound:
    client.create_bucket(bucket_name, location=region)
' "${PROJECT_ID}" "${REGION}" "${BUCKET}"
}

deploy_agent() {
    local engine_id
    engine_id="$(fetch_engine_id)"
    echo "Deploying Agent '${AGENT_DISPLAY_NAME}' to ${PROJECT_ID} @ ${REGION} (ENGINE=${engine_id:-<new>})..."

    ensure_staging_bucket

    export OTEL_INSTRUMENTATION_GENAI_CAPTURE_MESSAGE_CONTENT="SPAN_AND_EVENT"

    local cmd=(
        adk deploy agent_engine
        --project="${PROJECT_ID}"
        --region="${REGION}"
        --otel_to_cloud
        --display_name="${AGENT_DISPLAY_NAME}"
    )
    if [ -n "${engine_id}" ]; then
        cmd+=(--agent_engine_id="${engine_id}")
    fi
    cmd+=(./agents/product_designer)

    run_cmd "${cmd[@]}"
}

deploy_frontend() {
    local engine_id
    engine_id="$(fetch_engine_id)"
    if [ -z "${engine_id}" ] && [ "${DRY_RUN}" != "true" ]; then
        echo "Error: Reasoning Engine '${AGENT_DISPLAY_NAME}' not found in ${PROJECT_ID} (${REGION}). Deploy the agent first." >&2
        exit 1
    fi

    echo "Deploying frontend '${SERVICE_NAME}' to ${PROJECT_ID} @ ${REGION} (ENGINE=${engine_id:-<dry-run>})..."
    run_cmd gcloud run deploy "${SERVICE_NAME}" \
        --project="${PROJECT_ID}" \
        --source=./cmd/app \
        --allow-unauthenticated \
        --region="${REGION}" \
        --max-instances=1 \
        --memory=2Gi \
        --cpu=2 \
        --set-env-vars="PROJECT_ID=${PROJECT_ID},REGION=${REGION},ENGINE_ID=${engine_id}" \
        --set-build-env-vars="GOOGLE_ENTRYPOINT=gunicorn -b :8080 --workers 1 --threads 8 --timeout 0 app:app"
}

echo "Target project: ${PROJECT_ID} (region: ${REGION})"

case "${TARGET}" in
    agent)
        deploy_agent
        ;;
    front|frontend)
        deploy_frontend
        ;;
    all)
        deploy_agent
        deploy_frontend
        ;;
esac
