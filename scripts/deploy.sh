#!/usr/bin/env bash

if [ $# -lt 1 ] ; then
    echo "Deployment script. Use $0 [agent | frontend]"
    exit 1
fi

export PROJECT_ID="$(gcloud config get project)"
export BUCKET="gs://${PROJECT_ID}-adk"
export REGION="us-central1"

function fetch_engine_id() {
    ID=$(curl \
        "https://aiplatform.googleapis.com/v1beta1/projects/${PROJECT_ID}/locations/${REGION}/reasoningEngines?filter=displayName%3D%22Product%20Designer%22" \
        --header "Authorization: Bearer $(gcloud auth print-access-token)" \
        --header 'Accept: application/json' \
        --silent \
        --compressed | jq -r '.reasoningEngines[0].name' | cut -f 6 -d '/')
    echo $ID
}
export ENGINE_ID="$(fetch_engine_id)"

function log() { echo "[deploy.sh] $@" ; }

case $1 in
    "agent")
        log "Deploying the Agent ..."

        log "Using storage bucket ${BUCKET} as staging"
        gcloud storage buckets describe "${BUCKET}" --format='value(name)' 2>&1 >/dev/null ||\
            gcloud storage buckets create "${BUCKET}"

        if [ x"" == x"${ENGINE_ID}" -o x"null" == x"${ENGINE_ID}" ] ; then
            log "Creating a new agent"
	    export EXTRA_ARG=""
        else
            log "Updating agent ${ENGINE_ID}"
	    export EXTRA_ARG="--agent_engine_id=${ENGINE_ID}"
        fi

        pushd agents
        adk deploy agent_engine \
            --project=${PROJECT_ID} \
            --region=${REGION} \
            --staging_bucket=${BUCKET} \
            --trace_to_cloud \
            --display_name="Product Designer" \
            ${EXTRA_ARG} \
            ./product_designer
        popd
    ;;
    "front"|"frontend")
        echo "Deploying the front-end ..."
        gcloud run deploy \
            --source=./cmd/app \
            --allow-unauthenticated \
            --region=${REGION} \
            --max-instances=1 \
            --memory=2Gi \
            --cpu=2 \
            --set-env-vars="PROJECT_ID=${PROJECT_ID},REGION=${REGION},ENGINE_ID=${ENGINE_ID}" \
            --set-build-env-vars="GOOGLE_ENTRYPOINT=gunicorn -b :8080 --workers 1 --threads 8 --timeout 0 app:app" \
            product-designer
    ;;
esac
