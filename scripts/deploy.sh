#!/bin/bash

set -e

echo "📦 Criando recursos no LocalStack..."

# DynamoDB
awslocal dynamodb create-table \
  --table-name Pedidos \
  --attribute-definitions AttributeName=id,AttributeType=S \
  --key-schema AttributeName=id,KeyType=HASH \
  --provisioned-throughput ReadCapacityUnits=5,WriteCapacityUnits=5

# SQS
awslocal sqs create-queue --queue-name FilaPedidos

# S3
awslocal s3 mb s3://comprovantes-pedidos

echo "🚀 Empacotando Lambdas..."

cd lambdas/criar_pedido
zip -r ../criar_pedido.zip .
cd ../processar_pedido
zip -r ../processar_pedido.zip .
cd ../..

echo "🧠 Criando funções Lambda..."

awslocal lambda create-function \
  --function-name CriarPedido \
  --runtime python3.9 \
  --handler lambda_criar_pedido.lambda_handler \
  --zip-file fileb://lambdas/criar_pedido.zip \
  --role arn:aws:iam::000000000000:role/fake-role

awslocal lambda create-function \
  --function-name ProcessarPedido \
  --runtime python3.9 \
  --handler lambda_processar_pedido.lambda_handler \
  --zip-file fileb://lambdas/processar_pedido.zip \
  --role arn:aws:iam::000000000000:role/fake-role

echo "🌐 Criando API Gateway..."

API_ID=$(awslocal apigateway create-rest-api --name "PedidosAPI" --query 'id' --output text)
ROOT_ID=$(awslocal apigateway get-resources --rest-api-id $API_ID --query 'items[0].id' --output text)
RESOURCE_ID=$(awslocal apigateway create-resource --rest-api-id $API_ID --parent-id $ROOT_ID --path-part pedidos --query 'id' --output text)

awslocal apigateway put-method \
  --rest-api-id $API_ID \
  --resource-id $RESOURCE_ID \
  --http-method POST \
  --authorization-type "NONE"

awslocal apigateway put-integration \
  --rest-api-id $API_ID \
  --resource-id $RESOURCE_ID \
  --http-method POST \
  --type AWS_PROXY \
  --integration-http-method POST \
  --uri arn:aws:apigateway:us-east-1:lambda:path/2015-03-31/functions/arn:aws:lambda:us-east-1:000000000000:function:CriarPedido/invocations

awslocal lambda add-permission \
  --function-name CriarPedido \
  --statement-id apigateway-test \
  --action lambda:InvokeFunction \
  --principal apigateway.amazonaws.com \
  --source-arn arn:aws:execute-api:us-east-1:000000000000:$API_ID/*/POST/pedidos

awslocal apigateway create-deployment \
  --rest-api-id $API_ID \
  --stage-name dev

echo "✅ Deploy concluído!"
echo "📬 Endpoint de pedidos: http://localhost:4566/restapis/$API_ID/dev/_user_request_/pedidos"
