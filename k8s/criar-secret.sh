#!/usr/bin/env bash
# Cria (ou atualiza) o Secret "app-secrets" do namespace "arena" a partir do .env.
#
# Por que não usar direto "kubectl create secret --from-env-file=.env"? O kubectl lê cada linha ao pé da letra:
# um comentário no fim da linha (CHAVE=valor   # nota) ou aspas (CHAVE="valor") viram parte do valor.
# O Docker Compose ignora os dois, então o mesmo .env funcionava no Compose e quebrava no cluster
# (ex.: AWS_SESSION_TOKEN com comentário no fim = assinatura inválida no DynamoDB).
# Aqui o .env é lido com as mesmas regras do Compose antes de virar Secret.
#
# Uso: ./k8s/criar-secret.sh [caminho do .env]   (padrão: .env na raiz do repositório)
# Pode rodar quantas vezes quiser (apply). Depois de mudar o .env: rode de novo e
# reinicie os pods com "kubectl -n arena rollout restart deployment".
set -euo pipefail
ENV_FILE="${1:-$(dirname "$0")/../.env}"
NS="${NAMESPACE:-arena}"

[ -f "$ENV_FILE" ] || { echo "Arquivo $ENV_FILE não encontrado (cp .env.example .env)."; exit 1; }

# Linux/macOS: python3. Windows (Git Bash): o "python3" costuma ser só o atalho da Microsoft Store, então usa "python".
if python3 -c '' >/dev/null 2>&1; then PY=python3; else PY=python; fi

# Normaliza: ignora linhas vazias e comentários, tira "export ", aspas e comentário no fim de valores sem aspas.
normalizar() {
  "$PY" - "$ENV_FILE" <<'PY'
import re, sys
for line in open(sys.argv[1], encoding="utf-8"):
    line = line.strip()
    if not line or line.startswith("#") or "=" not in line:
        continue
    key, value = line.split("=", 1)
    key = key.removeprefix("export ").strip()
    value = value.strip()
    if value[:1] in ('"', "'") and value[0] in value[1:]:
        value = value[1:value.index(value[0], 1)]
    else:
        value = re.split(r"\s+#", value, maxsplit=1)[0].strip()
    print(f"{key}={value}")
PY
}

kubectl create namespace "$NS" --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl -n "$NS" create secret generic app-secrets --from-env-file=<(normalizar) --dry-run=client -o yaml \
  | kubectl apply -f -
echo "Secret app-secrets pronto no namespace $NS ($(normalizar | wc -l) chaves)."
