#!/bin/bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LAMBDA_DIR="${REPO_ROOT}/lambdas"
DIST_DIR="${REPO_ROOT}/dist"
mkdir -p "${DIST_DIR}"

AWS_REGION_VALUE=${AWS_REGION:-us-east-1}
TABLE_NAME=${PEDIDOS_TABLE:-Pedidos}
QUEUE_NAME=${PEDIDOS_QUEUE:-FilaPedidos}
BUCKET_NAME=${COMPROVANTES_BUCKET:-comprovantes-pedidos}
LOCALSTACK_LAMBDA_ENDPOINT=${LOCALSTACK_LAMBDA_ENDPOINT:-http://localstack:4566}
RUNTIME=${LAMBDA_RUNTIME:-python3.9}
ROLE_ARN=${LAMBDA_ROLE_ARN:-arn:aws:iam::000000000000:role/local-role}

echo "1) Provisionando recursos basicos..."
bash "${REPO_ROOT}/scripts/setup_recursos.sh"

package_lambda() {
  local lambda_name="$1"
  local source_dir="${LAMBDA_DIR}/${lambda_name}"
  local zip_path="${DIST_DIR}/${lambda_name}.zip"

  if [ ! -d "${source_dir}" ]; then
    echo "Diretorio ${source_dir} nao encontrado." >&2
    exit 1
  fi

  rm -f "${zip_path}"
  (cd "${source_dir}" && zip -r -q "${zip_path}" .)
  echo "${zip_path}"
}

echo "2) Empacotando funcoes Lambda..."
CRIAR_ZIP=$(package_lambda "criar_pedido")
PROCESSAR_ZIP=$(package_lambda "processar_pedido")

COMMON_ENV="Variables={AWS_REGION=${AWS_REGION_VALUE},PEDIDOS_TABLE=${TABLE_NAME},PEDIDOS_QUEUE=${QUEUE_NAME},COMPROVANTES_BUCKET=${BUCKET_NAME},LOCALSTACK_ENDPOINT=${LOCALSTACK_LAMBDA_ENDPOINT}}"

deploy_lambda() {
  local function_name="$1"
  local handler="$2"
  local zip_file="$3"

  if awslocal lambda get-function --function-name "${function_name}" >/dev/null 2>&1; then
    awslocal lambda update-function-code \
      --function-name "${function_name}" \
      --zip-file "fileb://${zip_file}"

    awslocal lambda update-function-configuration \
      --function-name "${function_name}" \
      --handler "${handler}" \
      --runtime "${RUNTIME}" \
      --environment "${COMMON_ENV}"
  else
    awslocal lambda create-function \
      --function-name "${function_name}" \
      --runtime "${RUNTIME}" \
      --handler "${handler}" \
      --zip-file "fileb://${zip_file}" \
      --role "${ROLE_ARN}" \
      --environment "${COMMON_ENV}"
  fi
}

echo "3) Publicando funcoes..."
deploy_lambda "CriarPedido" "lambda_criar_pedido.lambda_handler" "${CRIAR_ZIP}"
deploy_lambda "ProcessarPedido" "lambda_processar_pedido.lambda_handler" "${PROCESSAR_ZIP}"

echo "4) Garantindo gatilho SQS -> ProcessarPedido..."
QUEUE_URL=$(awslocal sqs get-queue-url --queue-name "${QUEUE_NAME}" --query 'QueueUrl' --output text)
QUEUE_ARN=$(awslocal sqs get-queue-attributes --queue-url "${QUEUE_URL}" --attribute-names QueueArn --query 'Attributes.QueueArn' --output text)
MAPPING_ID=$(awslocal lambda list-event-source-mappings \
  --function-name ProcessarPedido \
  --query "EventSourceMappings[?EventSourceArn=='${QUEUE_ARN}'].UUID" \
  --output text)

if [ -z "${MAPPING_ID}" ] || [ "${MAPPING_ID}" = "None" ]; then
  awslocal lambda create-event-source-mapping \
    --function-name ProcessarPedido \
    --event-source-arn "${QUEUE_ARN}" \
    --batch-size 1
else
  echo "Mapping existente (${MAPPING_ID}), nenhuma acao necessaria."
fi

echo "5) Configurando API Gateway..."
API_ID=$(awslocal apigateway get-rest-apis --query "items[?name=='PedidosAPI'].id | [0]" --output text)
if [ -z "${API_ID}" ] || [ "${API_ID}" = "None" ]; then
  API_ID=$(awslocal apigateway create-rest-api --name "PedidosAPI" --query 'id' --output text)
fi

ROOT_ID=$(awslocal apigateway get-resources --rest-api-id "${API_ID}" --query "items[?path=='/'].id | [0]" --output text)
RESOURCE_ID=$(awslocal apigateway get-resources --rest-api-id "${API_ID}" --query "items[?path=='/pedidos'].id | [0]" --output text)
if [ -z "${RESOURCE_ID}" ] || [ "${RESOURCE_ID}" = "None" ]; then
  RESOURCE_ID=$(awslocal apigateway create-resource \
    --rest-api-id "${API_ID}" \
    --parent-id "${ROOT_ID}" \
    --path-part pedidos \
    --query 'id' --output text)
fi

if ! awslocal apigateway get-method --rest-api-id "${API_ID}" --resource-id "${RESOURCE_ID}" --http-method POST >/dev/null 2>&1; then
  awslocal apigateway put-method \
    --rest-api-id "${API_ID}" \
    --resource-id "${RESOURCE_ID}" \
    --http-method POST \
    --authorization-type "NONE"
fi

awslocal apigateway put-integration \
  --rest-api-id "${API_ID}" \
  --resource-id "${RESOURCE_ID}" \
  --http-method POST \
  --type AWS_PROXY \
  --integration-http-method POST \
  --uri arn:aws:apigateway:${AWS_REGION_VALUE}:lambda:path/2015-03-31/functions/arn:aws:lambda:${AWS_REGION_VALUE}:000000000000:function:CriarPedido/invocations

POLICY_JSON=$(awslocal lambda get-policy --function-name CriarPedido 2>/dev/null || true)
if ! grep -q "apigateway-pedidos" <<< "${POLICY_JSON}"; then
  awslocal lambda add-permission \
    --function-name CriarPedido \
    --statement-id apigateway-pedidos \
    --action lambda:InvokeFunction \
    --principal apigateway.amazonaws.com \
    --source-arn arn:aws:execute-api:${AWS_REGION_VALUE}:000000000000:${API_ID}/*/POST/pedidos
fi

DEPLOYMENT_ID=$(awslocal apigateway create-deployment \
  --rest-api-id "${API_ID}" \
  --stage-name dev \
  --query 'id' --output text)

ENDPOINT="http://localhost:4566/restapis/${API_ID}/dev/_user_request_/pedidos"

echo "Deploy finalizado."
echo "API ID: ${API_ID} (deployment ${DEPLOYMENT_ID})"
echo "Endpoint POST /pedidos: ${ENDPOINT}"
