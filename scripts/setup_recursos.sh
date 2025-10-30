#!/bin/bash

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
