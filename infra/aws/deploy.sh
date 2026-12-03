#!/usr/bin/env bash
# Sobe (ou atualiza) a aplicação NA EC2: Docker Compose na porta 8080 e Kubernetes (kind) na 30080,
# os dois usando os mesmos bancos (modo banco-compose) e o DynamoDB REAL da AWS via IAM Role.
# Pode rodar quantas vezes quiser. Para publicar código novo:  cd /opt/arena && git pull && bash infra/aws/deploy.sh
set -euo pipefail
cd "$(dirname "$0")/../.."

# Metadados da instância (IMDSv2)
imds() {
  local token
  token=$(curl -sfX PUT http://169.254.169.254/latest/api/token -H 'X-aws-ec2-metadata-token-ttl-seconds: 60')
  curl -sf -H "X-aws-ec2-metadata-token: $token" "http://169.254.169.254/latest/meta-data/$1"
}
PUBLIC_IP="${PUBLIC_IP:-$(imds public-ipv4)}"
REGION="$(imds placement/region)"

# .env só na primeira vez: senhas aleatórias e auditoria no DynamoDB da AWS, SEM chaves
# (o SDK usa o IAM Role LabInstanceProfile e renova as credenciais sozinho).
if [ ! -f .env ]; then
  echo "==> Gerando .env (senhas aleatórias)"
  senha() { openssl rand -hex 16; }
  cat > .env <<EOF
POSTGRES_USER=postgres
POSTGRES_PASSWORD=$(senha)
POSTGRES_DB=stadiumdb
RABBITMQ_USER=stadium
RABBITMQ_PASSWORD=$(senha)
MINIO_ROOT_USER=stadium
MINIO_ROOT_PASSWORD=$(senha)
MINIO_BUCKET=stadium-files
DYNAMODB_ENDPOINT=
DYNAMODB_TABLE_NAME=stadium-audit-logs
AWS_REGION=$REGION
ADMIN_PASSWORD=$(senha)
JWT_SECRET=$(openssl rand -hex 32)
APP_PUBLIC_URL=http://$PUBLIC_IP:8080
PORT=3000
EOF
  # E-mail por SMTP (opcional): SMTP_USER=... SMTP_PASS=... bash infra/aws/deploy.sh  (ou edite o .env depois)
  if [ -n "${SMTP_USER:-}" ] && [ -n "${SMTP_PASS:-}" ]; then
    printf 'SMTP_HOST=%s
SMTP_PORT=%s
SMTP_USER=%s
SMTP_PASS=%s
SMTP_FROM=%s
' \n      "${SMTP_HOST:-smtp.gmail.com}" "${SMTP_PORT:-465}" "$SMTP_USER" "$SMTP_PASS" "${SMTP_FROM:-Arena Castelão <$SMTP_USER>}" >> .env
  fi
  chmod 600 .env
fi

echo "==> Docker Compose (porta 8080)"
docker compose up --build -d --wait

echo "==> Kubernetes com kind (porta 30080)"
kind get clusters 2>/dev/null | grep -qx arena || kind create cluster --config k8s/kind-config.yaml
kind load docker-image lojaarenacastelao-backend:latest lojaarenacastelao-frontend:latest --name arena
bash k8s/banco-compose/conectar-ao-compose.sh
bash k8s/criar-secret.sh
kubectl apply -f k8s/base -f k8s/banco-compose
# A tag :latest não muda: o restart faz os pods pegarem a imagem recém-carregada e o Secret atualizado
kubectl -n arena rollout restart deployment
for d in backend worker frontend; do kubectl -n arena rollout status "deployment/$d" --timeout=300s; done

cat <<EOF

No ar:
  Docker Compose : http://$PUBLIC_IP:8080
  Kubernetes     : http://$PUBLIC_IP:30080
  Admin          : http://$PUBLIC_IP:8080/admin  (senha: grep ADMIN_PASSWORD $(pwd)/.env)
EOF
