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

parse_engine_id() {
    python3 -c '
import json, sys
data = json.load(sys.stdin)
engines = data.get("reasoningEngines") or []
if engines:
    name = engines[0].get("name", "")
    parts = name.split("/")
    if len(parts) >= 6:
        print(parts[5])
'
}

fetch_engine_id() {
    if [ "${DRY_RUN}" = "true" ]; then
        echo "${ENGINE_ID:-}"
        return 0
    fi
    local token encoded_filter url
    token="$(gcloud auth print-access-token)"
    encoded_filter="$(python3 -c 'import urllib.parse, sys; print(urllib.parse.quote(f"displayName=\"{sys.argv[1]}\""))' "${AGENT_DISPLAY_NAME}")"
    url="https://aiplatform.googleapis.com/v1beta1/projects/${PROJECT_ID}/locations/${REGION}/reasoningEngines?filter=${encoded_filter}"
    curl -fsSL \
        "${url}" \
        --header "Authorization: Bearer ${token}" \
        --header 'Accept: application/json' | parse_engine_id
}

deploy_agent() {
    local engine_id
    engine_id="$(fetch_engine_id)"
    echo "Deploying Agent '${AGENT_DISPLAY_NAME}' to ${PROJECT_ID} @ ${REGION} (ENGINE=${engine_id:-<new>})..."

    if [ "${DRY_RUN}" != "true" ]; then
        gcloud storage buckets describe "${BUCKET}" --project="${PROJECT_ID}" --format='value(name)' >/dev/null 2>&1 || \
            gcloud storage buckets create "${BUCKET}" --project="${PROJECT_ID}" --location="${REGION}"
    else
        echo "[dry-run] ensure bucket ${BUCKET} exists in ${PROJECT_ID}"
    fi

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
