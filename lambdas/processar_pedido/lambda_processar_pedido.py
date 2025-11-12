import json
import logging
import os
from typing import Any, Dict, List, Optional

import boto3
from botocore.exceptions import ClientError

LOGGER = logging.getLogger()
LOGGER.setLevel(logging.INFO)

AWS_REGION = os.getenv("AWS_REGION", "us-east-1")
LOCALSTACK_ENDPOINT = os.getenv("LOCALSTACK_ENDPOINT")
PEDIDOS_TABLE = os.getenv("PEDIDOS_TABLE", "Pedidos")
COMPROVANTES_BUCKET = os.getenv("COMPROVANTES_BUCKET", "comprovantes-pedidos")

_boto_args: Dict[str, Any] = {"region_name": AWS_REGION}
if LOCALSTACK_ENDPOINT:
    _boto_args["endpoint_url"] = LOCALSTACK_ENDPOINT

dynamodb = boto3.resource("dynamodb", **_boto_args)
s3 = boto3.client("s3", **_boto_args)
_pedidos_table = dynamodb.Table(PEDIDOS_TABLE)


class ValidationError(Exception):
    """Erro ao interpretar o conteudo enviado via SQS."""


def lambda_handler(event: Dict[str, Any], _context: Any) -> None:
    records: Optional[List[Dict[str, Any]]] = None
    if isinstance(event, dict):
        records = event.get("Records")

    if not records:
        LOGGER.warning("Evento recebido sem registros: %s", event)
        return

    for record in records:
        try:
            pedido_id = _extrair_pedido_id(record)
            pedido = _buscar_pedido(pedido_id)

            if not pedido:
                LOGGER.warning("Pedido %s nao encontrado no DynamoDB.", pedido_id)
                continue

            pdf_bytes = _gerar_pdf_simulado(pedido)
            _enviar_para_s3(pedido_id, pdf_bytes)
            _atualizar_status(pedido_id)

            LOGGER.info("Pedido %s processado com sucesso.", pedido_id)
        except ValidationError as exc:
            LOGGER.warning("Registro invalido recebido via SQS: %s", exc)
        except ClientError as exc:
            LOGGER.error("Erro ao interagir com servicos AWS: %s", exc, exc_info=True)
            raise


def _extrair_pedido_id(record: Dict[str, Any]) -> str:
    body = record.get("body")
    if not body:
        raise ValidationError("Mensagem SQS sem conteudo.")

    pedido_id: Optional[str] = None
    try:
        payload = json.loads(body)
        if isinstance(payload, dict):
            pedido_id = payload.get("pedido_id") or payload.get("id")
    except json.JSONDecodeError:
        pedido_id = body

    if not pedido_id:
        raise ValidationError("Mensagem nao contem o campo 'pedido_id'.")
    return pedido_id


def _buscar_pedido(pedido_id: str) -> Optional[Dict[str, Any]]:
    response = _pedidos_table.get_item(Key={"id": pedido_id})
    return response.get("Item")


def _gerar_pdf_simulado(pedido: Dict[str, Any]) -> bytes:
    """Gera um pseudo-PDF em formato texto para ambiente local."""
    itens = pedido.get("itens") or []
    itens_formatados = (
        ", ".join(str(item) for item in itens) if isinstance(itens, list) else str(itens)
    )

    linhas: List[str] = [
        "Comprovante de Pedido (simulado)",
        f"ID: {pedido.get('id')}",
        f"Cliente: {pedido.get('cliente', '-')}",
        f"Itens: {itens_formatados}",
        f"Mesa: {pedido.get('mesa', '-')}",
        f"Status: {pedido.get('status', '-')}",
    ]
    return "\n".join(linhas).encode("utf-8")


def _enviar_para_s3(pedido_id: str, pdf_bytes: bytes) -> None:
    s3.put_object(
        Bucket=COMPROVANTES_BUCKET,
        Key=f"{pedido_id}.pdf",
        Body=pdf_bytes,
        ContentType="application/pdf",
    )


def _atualizar_status(pedido_id: str) -> None:
    _pedidos_table.update_item(
        Key={"id": pedido_id},
        UpdateExpression="SET #s = :status",
        ExpressionAttributeNames={"#s": "status"},
        ExpressionAttributeValues={":status": "processado"},
    )
