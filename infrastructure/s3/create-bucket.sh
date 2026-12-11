#!/usr/bin/env bash
# Create the private S3 bucket that stores videos and thumbnails (idempotent).
#
#   infrastructure/s3/create-bucket.sh
#   infrastructure/s3/create-bucket.sh --cors-origin http://<alb-dns-name>
#
# The bucket stays fully private: uploads go through adminService and playback/thumbnails are
# proxied by streamingService, both using the pod's IAM role. CORS is only needed for the
# pre-signed browser upload endpoints of adminService (not used by the current UI).
#
# Cost: S3 standard storage is billed per GB-month plus requests; a few test videos cost cents.

source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/common.sh"
load_config
require_aws

CORS_ORIGIN=""
while [ $# -gt 0 ]; do
  case "$1" in
    --cors-origin) CORS_ORIGIN="${2%/}"; shift 2 ;;
    *) die "Unknown option: $1" ;;
  esac
done

if aws s3api head-bucket --bucket "$S3_BUCKET" >/dev/null 2>&1; then
  log "Bucket $S3_BUCKET already exists"
else
  log "Creating bucket $S3_BUCKET in $AWS_REGION"
  if [ "$AWS_REGION" = "us-east-1" ]; then
    aws s3api create-bucket --bucket "$S3_BUCKET" >/dev/null
  else
    aws s3api create-bucket --bucket "$S3_BUCKET" \
      --create-bucket-configuration "LocationConstraint=$AWS_REGION" >/dev/null
  fi
fi

log "Blocking all public access"
aws s3api put-public-access-block --bucket "$S3_BUCKET" --public-access-block-configuration \
  "BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true"

log "Enabling default encryption (SSE-S3)"
aws s3api put-bucket-encryption --bucket "$S3_BUCKET" --server-side-encryption-configuration \
  '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"},"BucketKeyEnabled":true}]}'

log "Tagging and adding a lifecycle rule for abandoned multipart uploads"
aws s3api put-bucket-tagging --bucket "$S3_BUCKET" \
  --tagging "TagSet=[{Key=Project,Value=$PROJECT_NAME},{Key=ManagedBy,Value=script}]"
aws s3api put-bucket-lifecycle-configuration --bucket "$S3_BUCKET" \
  --lifecycle-configuration file://infrastructure/s3/lifecycle.json >/dev/null

if [ -n "$CORS_ORIGIN" ]; then
  log "Allowing browser uploads from $CORS_ORIGIN (CORS)"
  mkdir -p "$WORK_DIR"
  sed "s|\${ALLOWED_ORIGIN}|$CORS_ORIGIN|g" infrastructure/s3/cors.json.tpl > "$WORK_DIR/cors.json"
  aws s3api put-bucket-cors --bucket "$S3_BUCKET" --cors-configuration "file://$WORK_DIR/cors.json"
  rm -f "$WORK_DIR/cors.json"
else
  log "No --cors-origin given: CORS left unchanged (not needed for the upload flow used by the UI)"
fi

ok "Bucket ready: s3://$S3_BUCKET"