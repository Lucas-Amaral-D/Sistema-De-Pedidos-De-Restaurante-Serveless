import boto3

dynamodb = boto3.resource('dynamodb', endpoint_url='http://localhost:4566')
s3 = boto3.client('s3', endpoint_url='http://localhost:4566')

def lambda_handler(event, context):
    for record in event['Records']:
        pedido_id = record['body']

        # Buscar pedido no DynamoDB
        table = dynamodb.Table('Pedidos')
        response = table.get_item(Key={'id': pedido_id})
        pedido = response.get('Item')

        if not pedido:
            print(f"Pedido {pedido_id} não encontrado.")
            continue

        # Simular geração de comprovante em PDF (texto simples)
        comprovante = (
            f"Comprovante de Pedido\n"
            f"ID: {pedido_id}\n"
            f"Cliente: {pedido['cliente']}\n"
            f"Itens: {', '.join(pedido['itens'])}\n"
            f"Mesa: {pedido['mesa']}\n"
            f"Status: {pedido['status']}\n"
        )

        # Salvar no S3
        s3.put_object(
            Bucket='comprovantes-pedidos',
            Key=f"{pedido_id}.pdf",
            Body=comprovante.encode('utf-8'),
            ContentType='application/pdf'
        )

        # Atualizar status no DynamoDB
        table.update_item(
            Key={'id': pedido_id},
            UpdateExpression='SET #s = :val',
            ExpressionAttributeNames={'#s': 'status'},
            ExpressionAttributeValues={':val': 'processado'}
        )

        print(f"Pedido {pedido_id} processado com sucesso.")

