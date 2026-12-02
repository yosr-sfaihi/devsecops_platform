#!/usr/bin/env bash
# Thin wrapper: AWS CLI against LocalStack with throw-away credentials.
exec env AWS_ACCESS_KEY_ID=test AWS_SECRET_ACCESS_KEY=test AWS_DEFAULT_REGION="${AWS_DEFAULT_REGION:-eu-west-3}" \
  aws --endpoint-url "${LOCALSTACK_ENDPOINT:-http://localhost:4566}" "$@"
