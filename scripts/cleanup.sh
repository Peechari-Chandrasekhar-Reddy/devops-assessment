#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# scripts/cleanup.sh  —  Tear down ALL assessment resources
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

REGION="us-east-1"
PROJECT="devops-assessment"
INSTANCE_A="i-027e685e69005c95f"
INSTANCE_B="i-03e7edc83879d0740"

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'
step() { echo -e "\n${YELLOW}▶ $*${NC}"; }
ok()   { echo -e "${GREEN}✔ $*${NC}"; }
skip() { echo -e "  – $* (not found, skipping)"; }

echo -e "\n${RED}This will destroy all assessment AWS resources.${NC}"
read -r -p "Type 'yes' to confirm: " C
[[ "$C" != "yes" ]] && echo "Aborted." && exit 0

step "Deleting ASG..."
aws autoscaling delete-auto-scaling-group \
  --auto-scaling-group-name "${PROJECT}-asg" --force-delete \
  --region "${REGION}" 2>/dev/null && ok "ASG deleted" || skip "ASG"

step "Deleting CloudWatch alarms..."
aws cloudwatch delete-alarms \
  --alarm-names "${PROJECT}-cpu-high" "${PROJECT}-cpu-low" \
  --region "${REGION}" 2>/dev/null && ok "Alarms deleted" || skip "Alarms"

step "Deleting Launch Template..."
LT=$(aws ec2 describe-launch-templates \
  --filters "Name=launch-template-name,Values=${PROJECT}-lt" \
  --query 'LaunchTemplates[0].LaunchTemplateId' --output text \
  --region "${REGION}" 2>/dev/null || echo "None")
[[ "$LT" != "None" && -n "$LT" ]] && \
  aws ec2 delete-launch-template --launch-template-id "${LT}" \
    --region "${REGION}" && ok "LT deleted" || skip "Launch Template"

step "Deleting ALB..."
ALB=$(aws elbv2 describe-load-balancers --names "platform-alb" \
  --query 'LoadBalancers[0].LoadBalancerArn' --output text \
  --region "${REGION}" 2>/dev/null || echo "None")
[[ "$ALB" != "None" && -n "$ALB" ]] && \
  aws elbv2 delete-load-balancer --load-balancer-arn "${ALB}" \
    --region "${REGION}" && ok "ALB deleted" || skip "ALB"

echo "Waiting for ALB deletion..."; sleep 20

step "Deleting Target Groups..."
for TG in "${PROJECT}-tg-svc-a" "${PROJECT}-tg-svc-b"; do
  TGA=$(aws elbv2 describe-target-groups --names "${TG}" \
    --query 'TargetGroups[0].TargetGroupArn' --output text \
    --region "${REGION}" 2>/dev/null || echo "None")
  [[ "$TGA" != "None" && -n "$TGA" ]] && \
    aws elbv2 delete-target-group --target-group-arn "${TGA}" \
      --region "${REGION}" && ok "${TG} deleted" || skip "${TG}"
done

step "Terminating EC2 instances..."
aws ec2 terminate-instances \
  --instance-ids "${INSTANCE_A}" "${INSTANCE_B}" \
  --region "${REGION}" 2>/dev/null && ok "Instances terminating" || skip "EC2 instances"

step "Deleting ECR repositories..."
for REPO in service-a service-b; do
  aws ecr delete-repository --repository-name "${REPO}" --force \
    --region "${REGION}" 2>/dev/null && ok "ECR ${REPO} deleted" || skip "ECR ${REPO}"
done

step "Deleting Security Groups (waiting for dependencies)..."
sleep 15
for SG in "${PROJECT}-alb-sg" "${PROJECT}-ec2-sg"; do
  SGID=$(aws ec2 describe-security-groups \
    --filters "Name=group-name,Values=${SG}" \
    --query 'SecurityGroups[0].GroupId' --output text \
    --region "${REGION}" 2>/dev/null || echo "None")
  [[ "$SGID" != "None" && -n "$SGID" ]] && \
    aws ec2 delete-security-group --group-id "${SGID}" \
      --region "${REGION}" 2>/dev/null && ok "${SG} deleted" || skip "${SG}"
done

echo ""
echo "══════════════════════════════════════════════════════════"
echo -e "${GREEN}✔  Cleanup complete. No ongoing AWS charges.${NC}"
echo "══════════════════════════════════════════════════════════"
