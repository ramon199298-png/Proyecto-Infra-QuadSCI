#!/usr/bin/env bash
# Called from terraform_data.build: start the CodeBuild project and wait for it.
set -euo pipefail

: "${PROJECT:?}" "${REGION:?}" "${IMAGE_TAG:?}"

BUILD_ID=$(aws codebuild start-build \
  --region "$REGION" \
  --project-name "$PROJECT" \
  --environment-variables-override "name=IMAGE_TAG,value=$IMAGE_TAG,type=PLAINTEXT" \
  --query 'build.id' --output text)

echo "Started CodeBuild build $BUILD_ID (image tag $IMAGE_TAG)"

while true; do
  STATUS=$(aws codebuild batch-get-builds --region "$REGION" --ids "$BUILD_ID" \
    --query 'builds[0].buildStatus' --output text)
  case "$STATUS" in
    SUCCEEDED)
      echo "Build succeeded"
      exit 0
      ;;
    IN_PROGRESS)
      sleep 10
      ;;
    *)
      echo "Build ended with status $STATUS. Logs: CloudWatch log group of project $PROJECT" >&2
      exit 1
      ;;
  esac
done
