import base64
import binascii
import json
import logging
import os
import uuid
from typing import Any, Dict, List, Optional

import boto3
from botocore.exceptions import ClientError

LOGGER = logging.getLogger()
LOGGER.setLevel(logging.INFO)

AWS_REGION = os.getenv("AWS_REGION", "us-east-1")
LOCALSTACK_ENDPOINT = os.getenv("LOCALSTACK_ENDPOINT")
PEDIDOS_TABLE = os.getenv("PEDIDOS_TABLE", "Pedidos")
PEDIDOS_QUEUE = os.getenv("PEDIDOS_QUEUE", "FilaPedidos")

_boto_args: Dict[str, Any] = {"region_name": AWS_REGION}
if LOCALSTACK_ENDPOINT:
    _boto_args["endpoint_url"] = LOCALSTACK_ENDPOINT

dynamodb = boto3.resource("dynamodb", **_boto_args)
sqs = boto3.client("sqs", **_boto_args)
_QUEUE_URL: Optional[str] = None


class ValidationError(Exception):
    """Erro de validacao da requisicao."""


def lambda_handler(event: Dict[str, Any], _context: Any) -> Dict[str, Any]:
    LOGGER.info("Evento recebido: %s", json.dumps(event))

    try:
        payload = _load_payload(event)
        pedido = _montar_pedido(payload)
        _salvar_pedido(pedido)
        _enfileirar_pedido(pedido["id"])
    except ValidationError as exc:
        LOGGER.warning("Falha de validacao: %s", exc)
        return _response(400, {"erro": str(exc)})
    except ClientError as exc:
        LOGGER.error("Erro ao acessar AWS: %s", exc, exc_info=True)
        return _response(500, {"erro": "Falha ao persistir pedido"})

    LOGGER.info("Pedido %s criado com sucesso", pedido["id"])
    return _response(201, {"id": pedido["id"], "status": pedido["status"]})


def _load_payload(event: Dict[str, Any]) -> Dict[str, Any]:
    """Normaliza o corpo recebido via API Gateway ou testes locais."""
    raw_body: Any = event
    if isinstance(event, dict):
        raw_body = event.get("body") if "body" in event else event
        if isinstance(raw_body, str) and event.get("isBase64Encoded"):
            try:
                decoded = base64.b64decode(raw_body.encode("utf-8"))
            except binascii.Error as exc:
                raise ValidationError("Falha ao decodificar corpo base64") from exc
            raw_body = decoded.decode("utf-8")

    if raw_body in (None, ""):
        raw_body = "{}"

    if isinstance(raw_body, str):
        try:
            return json.loads(raw_body)
        except json.JSONDecodeError as exc:
            raise ValidationError("Corpo da requisicao nao esta em JSON valido") from exc

    if isinstance(raw_body, dict):
        return raw_body

    raise ValidationError("Formato de requisicao nao suportado")


def _montar_pedido(payload: Dict[str, Any]) -> Dict[str, Any]:
    cliente = payload.get("cliente")
    itens = payload.get("itens")
    mesa = payload.get("mesa")

    if not isinstance(cliente, str) or not cliente.strip():
        raise ValidationError("Campo 'cliente' eh obrigatorio e deve ser texto.")

    if not isinstance(itens, list) or not itens:
        raise ValidationError("Campo 'itens' deve ser uma lista com ao menos um item.")

    itens_formatados: List[str] = []
    for item in itens:
        if not isinstance(item, str) or not item.strip():
            raise ValidationError("Todos os itens devem ser textos nao vazios.")
        itens_formatados.append(item.strip())

    if isinstance(mesa, str) and mesa.isdigit():
        mesa = int(mesa)

    if not isinstance(mesa, int) or mesa <= 0:
        raise ValidationError("Campo 'mesa' deve ser um numero inteiro positivo.")

    pedido_id = str(uuid.uuid4())
    return {
        "id": pedido_id,
        "cliente": cliente.strip(),
        "itens": itens_formatados,
        "mesa": mesa,
        "status": "recebido",
    }


def _salvar_pedido(pedido: Dict[str, Any]) -> None:
    table = dynamodb.Table(PEDIDOS_TABLE)
    table.put_item(Item=pedido)


def _enfileirar_pedido(pedido_id: str) -> None:
    global _QUEUE_URL
    if not _QUEUE_URL:
        response = sqs.get_queue_url(QueueName=PEDIDOS_QUEUE)
        _QUEUE_URL = response["QueueUrl"]

    sqs.send_message(
        QueueUrl=_QUEUE_URL,
        MessageBody=json.dumps({"pedido_id": pedido_id}),
    )


def _response(status_code: int, body: Dict[str, Any]) -> Dict[str, Any]:
    return {"statusCode": status_code, "body": json.dumps(body)}
