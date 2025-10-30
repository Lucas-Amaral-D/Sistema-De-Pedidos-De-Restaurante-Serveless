import json
import uuid
import boto3

dynamodb = boto3.resource('dynamodb', endpoint_url='http://host.docker.internal:4566')
sqs = boto3.client('sqs', endpoint_url='http://host.docker.internal:4566')

def lambda_handler(event, context):
    body = json.loads(event['body'])
    pedido_id = str(uuid.uuid4())

    item = {
        'id': pedido_id,
        'cliente': body['cliente'],
        'itens': body['itens'],
        'mesa': body['mesa'],
        'status': 'recebido'
    }

    table = dynamodb.Table('Pedidos')
    table.put_item(Item=item)

    queue_url = sqs.get_queue_url(QueueName='FilaPedidos')['QueueUrl']
    sqs.send_message(QueueUrl=queue_url, MessageBody=pedido_id)

    return {
        'statusCode': 200,
        'body': json.dumps({'id': pedido_id})
    }

