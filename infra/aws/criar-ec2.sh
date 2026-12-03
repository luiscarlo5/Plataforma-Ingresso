#!/usr/bin/env bash
# Cria a EC2 que publica a Loja Arena Castelão na internet (AWS Academy Learner Lab).
# Rode no TERMINAL DO LEARNER LAB (o AWS CLI dele já vem com as credenciais do lab):
#
#   git clone https://github.com/luiscarlo5/Plataforma-Ingresso.git && cd Plataforma-Ingresso
#   bash infra/aws/criar-ec2.sh
#
# O que ele cria (tudo com a tag Name=arena-castelao, para o apagar-ec2.sh achar depois):
#   - Security Group: 22 (SSH), 8080 (Docker Compose) e 30080 (NodePort do Kubernetes) abertas;
#   - Elastic IP: o endereço não muda quando o lab para e religa a instância;
#   - EC2 Ubuntu 24.04 com o IAM Role do lab (LabInstanceProfile), chave "vockey" e 30 GB de disco.
#     O user-data instala Docker, kind e kubectl e roda o infra/aws/deploy.sh (leva uns 10 minutos).
#
# Variáveis opcionais: INSTANCE_TYPE (padrão t3.large), BRANCH (main), REPO_URL (o origin deste clone),
# SSH_CIDR (padrão 0.0.0.0/0; ex.: SSH_CIDR=200.1.2.3/32 para liberar o SSH só para o seu IP).
set -euo pipefail

NAME=arena-castelao
DIR="$(cd "$(dirname "$0")" && pwd)"
TYPE="${INSTANCE_TYPE:-t3.large}"
BRANCH="${BRANCH:-main}"
REPO_URL="${REPO_URL:-$(git -C "$DIR" remote get-url origin)}"
SSH_CIDR="${SSH_CIDR:-0.0.0.0/0}"

existente=$(aws ec2 describe-instances \
  --filters "Name=tag:Name,Values=$NAME" "Name=instance-state-name,Values=pending,running,stopping,stopped" \
  --query 'Reservations[].Instances[].InstanceId' --output text)
if [ -n "$existente" ]; then
  echo "Já existe uma instância $NAME ($existente). Apague antes com: bash infra/aws/apagar-ec2.sh"
  exit 1
fi

echo "==> Security Group"
VPC_ID=$(aws ec2 describe-vpcs --filters Name=is-default,Values=true --query 'Vpcs[0].VpcId' --output text)
SG_ID=$(aws ec2 describe-security-groups --filters "Name=group-name,Values=$NAME-sg" "Name=vpc-id,Values=$VPC_ID" \
  --query 'SecurityGroups[0].GroupId' --output text)
if [ "$SG_ID" = "None" ]; then
  SG_ID=$(aws ec2 create-security-group --group-name "$NAME-sg" --vpc-id "$VPC_ID" \
    --description "Loja Arena Castelao: SSH, Compose 8080, Kubernetes NodePort 30080" --query GroupId --output text)
  aws ec2 authorize-security-group-ingress --group-id "$SG_ID" --protocol tcp --port 22 --cidr "$SSH_CIDR" >/dev/null
  for porta in 8080 30080; do
    aws ec2 authorize-security-group-ingress --group-id "$SG_ID" --protocol tcp --port "$porta" --cidr 0.0.0.0/0 >/dev/null
  done
fi
echo "    $SG_ID"

echo "==> Elastic IP"
ALLOC_ID=$(aws ec2 describe-addresses --filters "Name=tag:Name,Values=$NAME" --query 'Addresses[0].AllocationId' --output text)
if [ "$ALLOC_ID" = "None" ]; then
  # Tag em comando separado: o AWS CLI v1 antigo do terminal do lab não aceita --tag-specifications aqui
  ALLOC_ID=$(aws ec2 allocate-address --domain vpc --query AllocationId --output text)
  aws ec2 create-tags --resources "$ALLOC_ID" --tags "Key=Name,Value=$NAME"
fi
PUBLIC_IP=$(aws ec2 describe-addresses --allocation-ids "$ALLOC_ID" --query 'Addresses[0].PublicIp' --output text)
echo "    $PUBLIC_IP"

echo "==> AMI Ubuntu 24.04"
AMI_ID=$(aws ec2 describe-images --owners 099720109477 \
  --filters 'Name=name,Values=ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*' 'Name=state,Values=available' \
  --query 'sort_by(Images,&CreationDate)[-1].ImageId' --output text)
echo "    $AMI_ID"

# user-data com o repositório, a branch e o IP público já preenchidos
USER_DATA=$(mktemp)
sed -e "s|__REPO_URL__|$REPO_URL|" -e "s|__BRANCH__|$BRANCH|" -e "s|__PUBLIC_IP__|$PUBLIC_IP|" \
  "$DIR/user-data.sh" > "$USER_DATA"

echo "==> EC2 $TYPE"
# HttpPutResponseHopLimit=3: o IAM Role (via IMDSv2) precisa chegar até os containers e até os pods do kind
# (pod -> nó do kind -> host), cada um conta como um salto.
INSTANCE_ID=$(aws ec2 run-instances \
  --image-id "$AMI_ID" --instance-type "$TYPE" --key-name vockey \
  --iam-instance-profile Name=LabInstanceProfile \
  --security-group-ids "$SG_ID" \
  --block-device-mappings 'DeviceName=/dev/sda1,Ebs={VolumeSize=30,VolumeType=gp3,DeleteOnTermination=true}' \
  --metadata-options 'HttpEndpoint=enabled,HttpTokens=required,HttpPutResponseHopLimit=3' \
  --user-data "file://$USER_DATA" \
  --tag-specifications "ResourceType=instance,Tags=[{Key=Name,Value=$NAME}]" \
  --query 'Instances[0].InstanceId' --output text)
rm -f "$USER_DATA"
echo "    $INSTANCE_ID (aguardando ficar running...)"
aws ec2 wait instance-running --instance-ids "$INSTANCE_ID"
aws ec2 associate-address --instance-id "$INSTANCE_ID" --allocation-id "$ALLOC_ID" >/dev/null

cat <<EOF

Pronto. A instância está instalando tudo (uns 10 minutos). Depois acesse:
  Docker Compose : http://$PUBLIC_IP:8080
  Kubernetes     : http://$PUBLIC_IP:30080
  Admin          : http://$PUBLIC_IP:8080/admin   (senha: no SSH, "grep ADMIN_PASSWORD /opt/arena/.env")

Acompanhar a instalação (SSH com a chave do lab: AWS Details -> Download PEM):
  ssh -i labsuser.pem ubuntu@$PUBLIC_IP 'tail -f /var/log/cloud-init-output.log'
EOF
