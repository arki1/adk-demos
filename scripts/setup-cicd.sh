#!/usr/bin/env bash
set -euo pipefail

# Idempotent bootstrap for CI/CD permissions and Workload Identity Federation
# targeting the monthly bill-arki1-<yy>-<mm> project (e.g., bill-arki1-26-12).

GITHUB_REPO="${GITHUB_REPO:-arki1/adk-demos}"
SA_NAME="${SA_NAME:-github-cicd}"
WIF_POOL="${WIF_POOL:-github-actions}"
WIF_PROVIDER="${WIF_PROVIDER:-github}"
SYNC_GITHUB="false"
PROJECT_ID="${PROJECT_ID:-}"

usage() {
    cat <<EOF
Usage: $0 [OPTIONS] [PROJECT_ID]

Configures IAM permissions, APIs, and GitHub OIDC Workload Identity Federation
for the target monthly project (defaults to bill-arki1-<yy>-<mm>).

Options:
  --repo OWNER/REPO   GitHub repository (default: ${GITHUB_REPO})
  --sync-github       Update GitHub Actions variables via 'gh variable set'
  -h, --help          Show this help message
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --repo)
            GITHUB_REPO="${2:?Missing value for --repo}"
            shift 2
            ;;
        --sync-github)
            SYNC_GITHUB="true"
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        -*)
            echo "Unknown option: $1" >&2
            usage >&2
            exit 1
            ;;
        *)
            PROJECT_ID="$1"
            shift
            ;;
    esac
done

PROJECT_ID="${PROJECT_ID:-bill-arki1-$(date -u +%y-%m)}"
PROJECT_NUMBER="$(gcloud projects describe "${PROJECT_ID}" --format='value(projectNumber)')"
DEPLOYER_SA="${SA_NAME}@${PROJECT_ID}.iam.gserviceaccount.com"
CLOUDBUILD_SA="${PROJECT_NUMBER}@cloudbuild.gserviceaccount.com"
COMPUTE_SA="${PROJECT_NUMBER}-compute@developer.gserviceaccount.com"

echo "==> Configuring CI/CD on project ${PROJECT_ID} (#${PROJECT_NUMBER}) for ${GITHUB_REPO}"

gcloud services enable \
    --project="${PROJECT_ID}" \
    aiplatform.googleapis.com \
    artifactregistry.googleapis.com \
    cloudbuild.googleapis.com \
    iam.googleapis.com \
    iamcredentials.googleapis.com \
    run.googleapis.com \
    serviceusage.googleapis.com \
    storage.googleapis.com

# Create GitHub Actions deployer Service Account if absent.
if ! gcloud iam service-accounts describe "${DEPLOYER_SA}" --project="${PROJECT_ID}" >/dev/null 2>&1; then
    gcloud iam service-accounts create "${SA_NAME}" \
        --project="${PROJECT_ID}" \
        --display-name="GitHub Actions Cloud Build Trigger"
fi

# Grant roles needed to submit and monitor Cloud Build builds.
for role in \
    roles/cloudbuild.builds.editor \
    roles/iam.serviceAccountUser \
    roles/logging.viewer \
    roles/serviceusage.serviceUsageConsumer \
    roles/storage.admin; do
    gcloud projects add-iam-policy-binding "${PROJECT_ID}" \
        --member="serviceAccount:${DEPLOYER_SA}" \
        --role="${role}" \
        --condition=None \
        --quiet >/dev/null
done

# Grant roles needed by Cloud Build steps to deploy Agent Engine & Cloud Run.
for sa in "${CLOUDBUILD_SA}" "${COMPUTE_SA}"; do
    for role in \
        roles/aiplatform.admin \
        roles/artifactregistry.writer \
        roles/iam.serviceAccountUser \
        roles/logging.logWriter \
        roles/run.admin \
        roles/serviceusage.serviceUsageConsumer \
        roles/storage.admin; do
        gcloud projects add-iam-policy-binding "${PROJECT_ID}" \
            --member="serviceAccount:${sa}" \
            --role="${role}" \
            --condition=None \
            --quiet >/dev/null
    done
done

# Create Workload Identity Pool and OIDC Provider for GitHub Actions.
if ! gcloud iam workload-identity-pools describe "${WIF_POOL}" \
    --project="${PROJECT_ID}" --location="global" >/dev/null 2>&1; then
    gcloud iam workload-identity-pools create "${WIF_POOL}" \
        --project="${PROJECT_ID}" \
        --location="global" \
        --display-name="GitHub Actions Pool"
fi

if ! gcloud iam workload-identity-pools providers describe "${WIF_PROVIDER}" \
    --project="${PROJECT_ID}" \
    --location="global" \
    --workload-identity-pool="${WIF_POOL}" >/dev/null 2>&1; then
    gcloud iam workload-identity-pools providers create-oidc "${WIF_PROVIDER}" \
        --project="${PROJECT_ID}" \
        --location="global" \
        --workload-identity-pool="${WIF_POOL}" \
        --display-name="GitHub Actions OIDC" \
        --issuer-uri="https://token.actions.githubusercontent.com" \
        --attribute-mapping="google.subject=assertion.sub,attribute.actor=assertion.actor,attribute.repository=assertion.repository,attribute.repository_owner=assertion.repository_owner" \
        --attribute-condition="assertion.repository == '${GITHUB_REPO}'"
fi

WIF_POOL_RESOURCE="projects/${PROJECT_NUMBER}/locations/global/workloadIdentityPools/${WIF_POOL}"
WIF_PROVIDER_RESOURCE=""
for _ in 1 2 3 4 5; do
    if WIF_PROVIDER_RESOURCE="$(gcloud iam workload-identity-pools providers describe "${WIF_PROVIDER}" \
        --project="${PROJECT_ID}" \
        --location="global" \
        --workload-identity-pool="${WIF_POOL}" \
        --format='value(name)' 2>/dev/null)" && [ -n "${WIF_PROVIDER_RESOURCE}" ]; then
        break
    fi
    sleep 2
done
if [ -z "${WIF_PROVIDER_RESOURCE}" ]; then
    echo "Error: timed out waiting for WIF provider '${WIF_PROVIDER}'." >&2
    exit 1
fi

gcloud iam service-accounts add-iam-policy-binding "${DEPLOYER_SA}" \
    --project="${PROJECT_ID}" \
    --role="roles/iam.workloadIdentityUser" \
    --member="principalSet://iam.googleapis.com/${WIF_POOL_RESOURCE}/attribute.repository/${GITHUB_REPO}" \
    --quiet >/dev/null

echo
echo "Setup complete!"
echo "  GCP_WIF_PROVIDER=${WIF_PROVIDER_RESOURCE}"
echo "  GCP_SERVICE_ACCOUNT=${DEPLOYER_SA}"

if [ "${SYNC_GITHUB}" = "true" ]; then
    echo "==> Syncing GitHub Actions variables on ${GITHUB_REPO}..."
    gh variable set GCP_WIF_PROVIDER --repo "${GITHUB_REPO}" --body "${WIF_PROVIDER_RESOURCE}"
    gh variable set GCP_SERVICE_ACCOUNT --repo "${GITHUB_REPO}" --body "${DEPLOYER_SA}"
    echo "GitHub variables updated."
fi
