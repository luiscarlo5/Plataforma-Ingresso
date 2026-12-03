#!/bin/bash
# user-data da EC2 (roda como root, só no primeiro boot). O criar-ec2.sh troca os __MARCADORES__.
# Log da execução: /var/log/cloud-init-output.log
set -euxo pipefail

REPO_URL="__REPO_URL__"
BRANCH="__BRANCH__"
PUBLIC_IP="__PUBLIC_IP__"
KIND_VERSION="v0.24.0"
KUBECTL_VERSION="v1.31.2"
export DEBIAN_FRONTEND=noninteractive

# Swap de 4 GB: folga para o build das imagens e para o Compose + kind rodarem juntos
if [ ! -f /swapfile ]; then
  fallocate -l 4G /swapfile && chmod 600 /swapfile && mkswap /swapfile && swapon /swapfile
  echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi

apt-get update
apt-get install -y git python3 curl ca-certificates openssl

# Docker Engine + plugin compose
curl -fsSL https://get.docker.com | sh
usermod -aG docker ubuntu

# kind e kubectl
curl -fsSLo /usr/local/bin/kind "https://kind.sigs.k8s.io/dl/${KIND_VERSION}/kind-linux-amd64"
curl -fsSLo /usr/local/bin/kubectl "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/amd64/kubectl"
chmod +x /usr/local/bin/kind /usr/local/bin/kubectl

# Código da aplicação
git clone --branch "$BRANCH" "$REPO_URL" /opt/arena
chown -R ubuntu:ubuntu /opt/arena

# Sobe tudo como o usuário ubuntu (kubeconfig em /home/ubuntu/.kube, igual a quem entrar por SSH)
sudo -u ubuntu -H env PUBLIC_IP="$PUBLIC_IP" bash /opt/arena/infra/aws/deploy.sh
