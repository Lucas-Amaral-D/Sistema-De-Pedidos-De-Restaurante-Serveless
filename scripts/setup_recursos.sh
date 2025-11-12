#!/bin/bash
set -euo pipefail

TABLE_NAME=${PEDIDOS_TABLE:-Pedidos}
QUEUE_NAME=${PEDIDOS_QUEUE:-FilaPedidos}
BUCKET_NAME=${COMPROVANTES_BUCKET:-comprovantes-pedidos}

echo "[Setup] Garantindo tabela DynamoDB '${TABLE_NAME}'..."
if ! awslocal dynamodb describe-table --table-name "${TABLE_NAME}" >/dev/null 2>&1; then
  awslocal dynamodb create-table \
    --table-name "${TABLE_NAME}" \
    --attribute-definitions AttributeName=id,AttributeType=S \
    --key-schema AttributeName=id,KeyType=HASH \
    --billing-mode PAY_PER_REQUEST
else
  echo "[Setup] Tabela ja existe, seguindo..."
fi

echo "[Setup] Garantindo fila SQS '${QUEUE_NAME}'..."
if ! awslocal sqs get-queue-url --queue-name "${QUEUE_NAME}" >/dev/null 2>&1; then
  awslocal sqs create-queue --queue-name "${QUEUE_NAME}"
else
  echo "[Setup] Fila ja existe, seguindo..."
fi

echo "[Setup] Garantindo bucket S3 's3://${BUCKET_NAME}'..."
if ! awslocal s3 ls "s3://${BUCKET_NAME}" >/dev/null 2>&1; then
  awslocal s3 mb "s3://${BUCKET_NAME}"
else
  echo "[Setup] Bucket ja existe, seguindo..."
fi
