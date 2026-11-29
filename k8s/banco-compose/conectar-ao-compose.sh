#!/usr/bin/env bash
# Liga o nó do kind (container "arena-control-plane") à rede interna do docker compose, para os pods
# alcançarem o PostgreSQL, Redis, RabbitMQ, MinIO e DynamoDB do Compose. Rode de novo depois de
# "docker compose down" (a rede é recriada) ou de recriar o cluster. Pode rodar quantas vezes quiser.
set -euo pipefail
NODE="${KIND_NODE:-arena-control-plane}"
NET="${COMPOSE_NET:-lojaarenacastelao_backend-net}"

docker network inspect "$NET" >/dev/null 2>&1 || { echo "Rede $NET não existe: suba o compose antes (docker compose up -d)."; exit 1; }
docker inspect "$NODE" >/dev/null 2>&1 || { echo "Nó $NODE não existe: crie o cluster antes (kind create cluster --config k8s/kind-config.yaml)."; exit 1; }

if docker inspect -f '{{json .NetworkSettings.Networks}}' "$NODE" | grep -q "\"$NET\""; then
  echo "O nó $NODE já está na rede $NET."
else
  docker network connect "$NET" "$NODE"
  echo "Nó $NODE ligado à rede $NET."
fi
