#!/usr/bin/env bash
# Apaga tudo o que o criar-ec2.sh criou (instância, Elastic IP e Security Group) para parar de gastar o crédito do lab.
# Rode no terminal do Learner Lab: bash infra/aws/apagar-ec2.sh
# A tabela do DynamoDB (stadium-audit-logs) NÃO é apagada; para apagar:
#   aws dynamodb delete-table --table-name stadium-audit-logs
set -euo pipefail
NAME=arena-castelao

ids=$(aws ec2 describe-instances \
  --filters "Name=tag:Name,Values=$NAME" "Name=instance-state-name,Values=pending,running,stopping,stopped" \
  --query 'Reservations[].Instances[].InstanceId' --output text)
if [ -n "$ids" ]; then
  echo "==> Terminando $ids"
  aws ec2 terminate-instances --instance-ids $ids >/dev/null
  aws ec2 wait instance-terminated --instance-ids $ids
fi

for alloc in $(aws ec2 describe-addresses --filters "Name=tag:Name,Values=$NAME" --query 'Addresses[].AllocationId' --output text); do
  echo "==> Liberando Elastic IP $alloc"
  aws ec2 release-address --allocation-id "$alloc"
done

for sg in $(aws ec2 describe-security-groups --filters "Name=group-name,Values=$NAME-sg" --query 'SecurityGroups[].GroupId' --output text); do
  echo "==> Apagando Security Group $sg"
  aws ec2 delete-security-group --group-id "$sg"
done
echo "Feito."
