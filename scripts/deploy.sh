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
    if [ x"null" == x"$ID" ] ; then echo "" ; else echo $ID ; fi
}
export ENGINE_ID="$(fetch_engine_id)"

case $1 in
    "agent")
        echo "Deploying the Agent to ${PROJECT_ID} @ ${REGION} (ENGINE=${ENGINE_ID})..."

        gcloud storage buckets describe "${BUCKET}" --format='value(name)' 2>/dev/null >&1 ||\
            gcloud storage buckets create "${BUCKET}"

        export OTEL_INSTRUMENTATION_GENAI_CAPTURE_MESSAGE_CONTENT="SPAN_AND_EVENT"

        adk deploy agent_engine \
            --project=${PROJECT_ID} \
            --region=${REGION} \
            --agent_engine_id=${ENGINE_ID} \
            --trace_to_cloud \
            --otel_to_cloud \
            --display_name="Product Designer" \
            ./agents/product_designer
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
